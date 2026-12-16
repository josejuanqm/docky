import AppKit
import ApplicationServices
import Combine
import CoreLocation

// Only OS boundaries and storage are substituted. The real permission service
// and the refresh calls extracted from the real launch/onboarding code run.
enum Checks {
    static var calls: [String] = []
    static var allowed = true
    static func read(_ name: String) -> Bool { calls.append(name); return allowed }
}
final class FileManager {
    static let `default` = FileManager()
    let homeDirectoryForCurrentUser = URL(fileURLWithPath: "/permission-fixture")
    func contentsOfDirectory(atPath path: String) throws -> [String] {
        precondition(path == "/permission-fixture/Library/Containers/com.apple.stocks")
        if !Checks.read("FDA") { throw CocoaError(.fileReadNoPermission) }
        return []
    }
}
final class UserDefaults {
    static let standard = UserDefaults()
    private var values: [String: Any] = [:]
    func string(forKey key: String) -> String? { values[key] as? String }
    func stringArray(forKey key: String) -> [String]? { values[key] as? [String] }
    func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
    func removeObject(forKey key: String) { values[key] = nil }
}
final class NSWorkspace {
    static let shared = NSWorkspace()
    func open(_ url: URL) { fatalError("Regression must never open System Settings") }
}
final class NSAlert {
    var messageText = ""
    var informativeText = ""
    func addButton(withTitle title: String) {}
    func runModal() -> NSApplication.ModalResponse { fatalError("Regression must never show a dialog") }
}
func AXIsProcessTrusted() -> Bool { Checks.read("AX") }
func AXIsProcessTrustedWithOptions(_ options: CFDictionary?) -> Bool { fatalError("Unexpected AX request") }
func CGPreflightScreenCaptureAccess() -> Bool { Checks.read("screen") }
func CGRequestScreenCaptureAccess() -> Bool { fatalError("Unexpected screen request") }
final class AppleScriptService {
    static let shared = AppleScriptService()
    func requestFinderAutomationPermission() async -> Bool { fatalError("Unexpected Finder request") }
    func requestSystemEventsAutomationPermission() async -> Bool { fatalError("Unexpected System Events request") }
}
final class WeatherService: ObservableObject {
    static let shared = WeatherService()
    @Published var authorizationStatus: CLAuthorizationStatus = .notDetermined
    var hasLocationAuthorization: Bool { authorizationStatus == .authorizedAlways }
    var defersAuthorization = false
    func refreshAuthorizationStatus() {
        let allowed = Checks.read("location")
        if !defersAuthorization { authorizationStatus = allowed ? .authorizedAlways : .denied }
    }
    func requestAccess() async -> Bool { fatalError("Unexpected location request") }
}
final class CalendarService {
    static let shared = CalendarService()
    var permissionStatus: PermissionStatus = .notDetermined
    func refreshAuthorizationStatus() { permissionStatus = Checks.read("calendar") ? .granted : .denied }
    func requestAccess() async -> Bool { fatalError("Unexpected calendar request") }
}
final class RemindersService {
    static let shared = RemindersService()
    var permissionStatus: PermissionStatus = .notDetermined
    func refreshAuthorizationStatus() { permissionStatus = Checks.read("reminders") ? .granted : .denied }
    func requestAccess() async -> Bool { fatalError("Unexpected reminders request") }
}

@main enum PermissionRefreshTests {
    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else { fputs("FAIL: \(message); checks=\(Checks.calls)\n", stderr); exit(1) }
    }
    static func settle(until ready: @escaping @MainActor () -> Bool) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(1))
        while !ready() {
            expect(ContinuousClock.now < deadline, "asynchronous authorization update was not published")
            await Task.yield()
        }
    }
    static func main() async {
        if CommandLine.arguments[1] == "delayed-location" { WeatherService.shared.defersAuthorization = true }
        let service = PermissionsService.shared
        if CommandLine.arguments[1] == "startup" {
            realLaunchRefreshCalls()
            expect(Checks.calls == ["FDA", "AX", "screen", "location", "calendar", "reminders"], "startup must check each native permission once")
        } else if CommandLine.arguments[1] == "onboarding" {
            let expected: [Permission: [String]] = [.userFolders: ["FDA"], .accessibility: ["AX"], .screenCapture: ["screen"], .location: ["location"], .calendar: ["calendar"], .reminders: ["reminders"]]
            for permission in Permission.allCases {
                Checks.calls = []
                realOnboardingRefreshCall(permission)
                expect(Checks.calls == expected[permission, default: []], "polling \(permission) must not query other native permissions")
            }
        } else if CommandLine.arguments[1] == "status" {
            Checks.allowed = false
            service.refresh()
            for permission in [Permission.userFolders, .accessibility, .screenCapture, .location, .calendar, .reminders] {
                expect(service.status(for: permission) == .denied, "denied permissions must never become fake granted")
            }
            service.updateFinderAutomation(status: .granted)
            service.updateSystemEventsAutomation(status: .granted)
            Checks.allowed = true
            Checks.calls = []
            service.refresh()
            expect(service.allGranted, "explicit full refresh must retain all real checks and successful automation results")
            expect(Checks.calls.count == 6, "explicit full refresh must check all native permissions")
            service.clearAutomationStatus(for: .finderAutomation)
            expect(service.finderAutomation == .notDetermined, "clearing automation history must preserve undecided status")
        } else if CommandLine.arguments[1] == "lifecycle" {
            service.updateFinderAutomation(status: .granted)
            let view = OnboardingLifecycleFixture()
            view.isRequesting = true
            Checks.calls = []
            view.advance()
            expect(view.currentIndex == 0 && !view.isDismissing, "pending request must not advance")
            view.skipCurrentStep()
            expect(!service.hasSkippedPermission(.finderAutomation), "pending request must not be recorded as skipped")
            view.advanceIfReady()
            view.refreshCurrentStep()
            expect(view.currentIndex == 0 && Checks.calls.isEmpty, "pending request must not refresh or auto-advance")
            view.isRequesting = false
            view.advanceIfReady()
            expect(view.currentIndex == 1, "navigation resumes after request completion")
            view.refreshCurrentStep()
            expect(Checks.calls == ["screen"], "resumed step still uses its real status check")
            view.advanceIfReady()
            view.advanceIfReady()
            expect(view.isDismissing && view.completed == 1, "completion happens once")
            let skipped = OnboardingLifecycleFixture()
            skipped.skipCurrentStep()
            expect(skipped.currentIndex == 1 && service.hasSkippedPermission(.finderAutomation), "explicit skip remains available while idle")
        } else if CommandLine.arguments[1] == "delayed-location" {
            expect(service.location == .notDetermined, "native status may be undecided during manager initialization")
            Checks.calls = []
            WeatherService.shared.authorizationStatus = .authorizedAlways
            await settle { service.location == .granted }
            expect(Checks.calls.isEmpty, "native status events must not query any permission again")
            WeatherService.shared.authorizationStatus = .denied
            await settle { service.location == .denied }
            expect(service.locationGrantMethod == nil && Checks.calls.isEmpty, "revocation must clear the method without another preflight")
        } else { fatalError("Unknown case") }
        print("PASS:", CommandLine.arguments[1])
    }
}
