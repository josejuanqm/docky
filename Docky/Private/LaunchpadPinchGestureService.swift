import AppKit
import Combine

/// AppKit's global gesture events don't expose individual fingers. Reading
/// MultitouchSupport contact frames is needed to distinguish a four-finger
/// pinch from ordinary two-finger zooming in another app. Missing private
/// symbols disable this optional gesture; keyboard and tile launch still work.
@MainActor
final class LaunchpadPinchGestureService {
    static let shared = LaunchpadPinchGestureService()

    private typealias FrameCallback = @convention(c) (
        UnsafeRawPointer?, UnsafeRawPointer?, Int32, Double, Int32
    ) -> Int32

    private struct Framework {
        typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
        typealias Register = @convention(c) (UnsafeRawPointer, FrameCallback) -> Void
        typealias Start = @convention(c) (UnsafeRawPointer, Int32) -> Int32
        typealias Stop = @convention(c) (UnsafeRawPointer) -> Int32

        let handle: UnsafeMutableRawPointer
        let createList: CreateList
        let register: Register
        let unregister: Register
        let start: Start
        let stop: Stop

        init?() {
            let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
            guard let handle = dlopen(path, RTLD_LAZY) else { return nil }
            guard let createList = dlsym(handle, "MTDeviceCreateList"),
                  let register = dlsym(handle, "MTRegisterContactFrameCallback"),
                  let unregister = dlsym(handle, "MTUnregisterContactFrameCallback"),
                  let start = dlsym(handle, "MTDeviceStart"),
                  let stop = dlsym(handle, "MTDeviceStop") else {
                dlclose(handle)
                return nil
            }
            self.handle = handle
            self.createList = unsafeBitCast(createList, to: CreateList.self)
            self.register = unsafeBitCast(register, to: Register.self)
            self.unregister = unsafeBitCast(unregister, to: Register.self)
            self.start = unsafeBitCast(start, to: Start.self)
            self.stop = unsafeBitCast(stop, to: Stop.self)
        }
    }

    private var framework: Framework?
    // The array owns the device references until callbacks have been removed.
    private var deviceList: CFArray?
    private var recognizers: [UInt: FourFingerPinchRecognizer] = [:]
    private var cancellables: Set<AnyCancellable> = []

    private init() {
        updateMonitoring()
        observeChanges { [weak self] in
            _ = DockyPreferences.shared.enablesLaunchpadOverlay
            _ = DockyPreferences.shared.enablesLaunchpadPinchGesture
            self?.updateMonitoring()
        }
        .store(in: &cancellables)

        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.stopMonitoring()
                self?.updateMonitoring()
            }
            .store(in: &cancellables)
    }

    private func updateMonitoring() {
        guard DockyPreferences.shared.enablesLaunchpadOverlay,
              DockyPreferences.shared.enablesLaunchpadPinchGesture else {
            stopMonitoring()
            return
        }
        guard deviceList == nil else { return }
        if framework == nil { framework = Framework() }
        guard let framework, let devices = framework.createList()?.takeRetainedValue() else { return }
        deviceList = devices
        for index in 0..<CFArrayGetCount(devices) {
            guard let device = CFArrayGetValueAtIndex(devices, index) else { continue }
            framework.register(device, Self.frameCallback)
            _ = framework.start(device, 0)
        }
    }

    private func stopMonitoring() {
        if let framework, let deviceList {
            for index in 0..<CFArrayGetCount(deviceList) {
                guard let device = CFArrayGetValueAtIndex(deviceList, index) else { continue }
                _ = framework.stop(device)
                framework.unregister(device, Self.frameCallback)
            }
        }
        deviceList = nil
        recognizers.removeAll()
    }

    // The classic contact ABI has 96-byte records: identity at 16, state at
    // 20, normalized x/y at 32/36. Copy values before leaving the device thread.
    // Returning zero is essential: a nonzero callback return can suppress the
    // system's own gestures on recent macOS versions.
    private nonisolated static let frameCallback: FrameCallback = { device, touches, count, timestamp, _ in
        guard let device, count >= 0, count <= 16 else { return 0 }
        var contacts: [Int32: CGPoint] = [:]
        if let touches {
            for index in 0..<Int(count) {
                let touch = touches.advanced(by: index * 96)
                let state = touch.loadUnaligned(fromByteOffset: 20, as: Int32.self)
                guard state == 3 || state == 4 else { continue }
                let id = touch.loadUnaligned(fromByteOffset: 16, as: Int32.self)
                let x = touch.loadUnaligned(fromByteOffset: 32, as: Float.self)
                let y = touch.loadUnaligned(fromByteOffset: 36, as: Float.self)
                guard x.isFinite, y.isFinite else { continue }
                contacts[id] = CGPoint(x: Double(x), y: Double(y))
            }
        }
        let deviceID = UInt(bitPattern: device)
        let snapshot = contacts
        Task { @MainActor in
            let service = LaunchpadPinchGestureService.shared
            guard service.deviceList != nil,
                  DockyPreferences.shared.enablesLaunchpadOverlay,
                  DockyPreferences.shared.enablesLaunchpadPinchGesture else { return }
            if service.recognizers[deviceID, default: FourFingerPinchRecognizer()]
                .update(contacts: snapshot, timestamp: timestamp) {
                LaunchpadOverlayService.shared.present()
            }
        }
        return 0
    }
}

/// One inward pinch per contact sequence. Tracking identities and spread
/// rejects four-finger swipes, two-finger zooms, and a fifth finger/palm.
nonisolated struct FourFingerPinchRecognizer {
    private var identities: Set<Int32> = []
    private var initialSpread: CGFloat?
    private var startedAt: Double = 0
    private var hasTriggered = false

    mutating func update(contacts: [Int32: CGPoint], timestamp: Double) -> Bool {
        guard !contacts.isEmpty else {
            self = FourFingerPinchRecognizer()
            return false
        }
        if contacts.count > 4 || (contacts.count != 4 && initialSpread != nil) { hasTriggered = true }
        guard contacts.count == 4, !hasTriggered, timestamp.isFinite else { return false }
        let ids = Set(contacts.keys)
        let center = contacts.values.reduce(CGPoint.zero) { sum, point in
            CGPoint(x: sum.x + point.x / 4, y: sum.y + point.y / 4)
        }
        let spread = contacts.values.reduce(CGFloat.zero) { sum, point in
            sum + hypot(point.x - center.x, point.y - center.y) / 4
        }
        guard let initialSpread else {
            guard spread >= 0.08 else { return false }
            identities = ids
            self.initialSpread = spread
            startedAt = timestamp
            return false
        }
        guard ids == identities, timestamp >= startedAt, timestamp - startedAt <= 1.5 else {
            hasTriggered = true
            return false
        }
        guard spread <= initialSpread * 0.7, initialSpread - spread >= 0.04 else { return false }
        hasTriggered = true
        return true
    }
}
