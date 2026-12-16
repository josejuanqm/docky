import AppKit
import Combine
import Observation

// Replace only OS signals and storage at this test boundary. The production
// engine, trigger matching and observation bridge are compiled unchanged.
struct DockProfile {
    let id: String
    var dateCreated = Date(timeIntervalSince1970: 100)
    var triggers: [ProfileTrigger] = []
}
@Observable final class ProfileService {
    static let shared = ProfileService()
    var profiles: [DockProfile] = []
    var activeProfileID = "base"
    func setActiveProfile(id: String) { activeProfileID = id }
}
final class NSRunningApplication {
    static let identifiers: [Int32: String] = [101: "test.one", 102: "test.two", 103: "test.overlay"]
    let bundleIdentifier: String?
    init(_ identifier: String) { bundleIdentifier = identifier }
    init?(processIdentifier: Int32) {
        guard let value = Self.identifiers[processIdentifier] else { return nil }
        bundleIdentifier = value
    }
}
final class NSWorkspace {
    static let shared = NSWorkspace()
    static let didActivateApplicationNotification = Notification.Name("test.activate")
    static let activeSpaceDidChangeNotification = Notification.Name("test.space")
    static let applicationUserInfoKey = "application"
    let notificationCenter = NotificationCenter()
    var frontmostApplication: NSRunningApplication? = NSRunningApplication("test.two")
}
enum WindowQuerySpy { static var count = 0 }
func CGWindowListCopyWindowInfo(_ options: CGWindowListOption, _ window: CGWindowID) -> CFArray? {
    WindowQuerySpy.count += 1
    precondition(options == [.optionOnScreenOnly, .excludeDesktopElements])
    return [
        [kCGWindowOwnerPID as String: NSNumber(value: Int32(101)), kCGWindowLayer as String: NSNumber(value: 0)],
        [kCGWindowOwnerPID as String: NSNumber(value: Int32(102)), kCGWindowLayer as String: NSNumber(value: 0)],
        [kCGWindowOwnerPID as String: NSNumber(value: Int32(103)), kCGWindowLayer as String: NSNumber(value: 3)]
    ] as CFArray
}

@main enum ProfileTriggerWindowQueryTests {
    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else { fputs("FAIL: \(message)\n", stderr); exit(1) }
    }
    static func settle(until condition: @escaping @MainActor () -> Bool) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(1))
        while !condition() {
            expect(ContinuousClock.now < deadline, "configuration observation did not complete")
            await Task.yield()
        }
    }
    static func activate() {
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification,
            object: nil, userInfo: [NSWorkspace.applicationUserInfoKey: NSRunningApplication("test.two")])
    }
    static func changeSpace() {
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    }
    static func snapshot(_ engine: ProfileTriggerEngine) -> Set<String> {
        Mirror(reflecting: engine).children.first { $0.label == "currentSpaceApps" }!.value as! Set<String>
    }
    static func main() async {
        let service = ProfileService.shared
        let engine = ProfileTriggerEngine.shared
        service.profiles = [DockProfile(id: "base")]
        let mode = CommandLine.arguments[1]
        if mode == "empty" {
            engine.start(); activate(); changeSpace()
            expect(WindowQuerySpy.count == 0, "original empty-rule profile must never query windows")
        } else if mode == "time-and-frontmost" {
            service.profiles += [DockProfile(id: "time", triggers: [
                .timeOfDay(TimeOfDayTrigger(startMinuteOfDay: 0, endMinuteOfDay: 720, weekdays: Set(1...7))),
                .timeOfDay(TimeOfDayTrigger(startMinuteOfDay: 720, endMinuteOfDay: 0, weekdays: Set(1...7)))]),
                DockProfile(id: "front", triggers: [.frontmostApp(FrontmostAppTrigger(bundleIdentifier: "test.two"))])]
            engine.start(); activate(); changeSpace()
            expect(WindowQuerySpy.count == 0, "time and frontmost rules do not require a window list")
            expect(service.activeProfileID == "front", "frontmost specificity must still beat time")
        } else if mode == "space" {
            service.profiles += [
                DockProfile(id: "spaceOne", triggers: [.space(SpaceTrigger(bundleIdentifier: "test.one"))]),
                DockProfile(id: "spaceTwo", dateCreated: Date(timeIntervalSince1970: 200), triggers: [.space(SpaceTrigger(bundleIdentifier: "test.two"))]),
                DockProfile(id: "overlay", dateCreated: Date(timeIntervalSince1970: 0), triggers: [.space(SpaceTrigger(bundleIdentifier: "test.overlay"))])]
            engine.start()
            expect(WindowQuerySpy.count == 1, "inactive space profile needs one initial real snapshot")
            expect(snapshot(engine) == ["test.one", "test.two"], "preserve all normal-layer apps on the active space")
            expect(service.activeProfileID == "spaceOne", "full snapshot and tie order must be preserved")
            activate(); changeSpace()
            expect(WindowQuerySpy.count == 3, "one snapshot per relevant signal")
        } else if mode == "configuration" {
            engine.start()
            expect(WindowQuerySpy.count == 0, "empty initial configuration")
            service.profiles.append(DockProfile(id: "space", triggers: [.space(SpaceTrigger(bundleIdentifier: "test.one"))]))
            await settle { WindowQuerySpy.count == 1 }
            expect(service.activeProfileID == "space", "first added rule is evaluated without an OS event")
            service.profiles[1].triggers = []
            await settle { snapshot(engine).isEmpty }
            activate(); changeSpace()
            expect(WindowQuerySpy.count == 1, "removing the last space rule stops queries")
            service.profiles[1].triggers = [.space(SpaceTrigger(bundleIdentifier: "test.two"))]
            await settle { WindowQuerySpy.count == 2 }
            service.profiles.removeLast()
            await settle { snapshot(engine).isEmpty }
            changeSpace()
            expect(WindowQuerySpy.count == 2, "deleting the space profile stops queries")
        } else if mode == "lifecycle" {
            service.profiles.append(DockProfile(id: "space", triggers: [.space(SpaceTrigger(bundleIdentifier: "test.one"))]))
            engine.start(); engine.start(); activate()
            expect(WindowQuerySpy.count == 3, "repeated start must not duplicate event subscriptions")
            engine.stop(); activate(); changeSpace()
            expect(WindowQuerySpy.count == 3, "stopped engine must not query windows")
            service.profiles[1].triggers = []
            engine.start(); activate(); changeSpace()
            expect(WindowQuerySpy.count == 3, "restart with no space rule must stay idle")
        } else { fatalError("Unknown test mode") }
        engine.stop()
        print("PASS:", mode)
    }
}
