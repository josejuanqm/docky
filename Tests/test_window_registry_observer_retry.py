#!/usr/bin/env python3
"""Run registry lifecycle methods with a virtual queue and AX doubles.

Run: python3 Tests/test_window_registry_observer_retry.py
No Xcode test target or dependencies are needed. These checks exercise the
production method bodies; they do not launch, resize, or terminate applications.
"""

from pathlib import Path
import re
import subprocess
import tempfile


source = (Path(__file__).resolve().parents[1] / "Docky/Services/WindowRegistry.swift").read_text()


def method(name):
    start = source.index(f"    private func {name}(")
    opening = source.index("{", start)
    depth = 1
    end = opening + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end].replace("private func", "func", 1)


names = re.findall(r"kAX\w+Notification", method("installObserver"))
delays = re.search(r"private let observerRetryDelays: \[TimeInterval\] = (\[[^\n]+\])", source)[1]
harness = r'''
import Foundation
typealias CFString = String
enum AXError { case success, cannotComplete, notificationUnsupported, notificationAlreadyRegistered, apiDisabled }
final class AXObserver {
    var subscriptions: Set<String> = []
}
final class NSRunningApplication {
    let processIdentifier: Int32
    var isTerminated = false
    var track = true
    init(_ pid: Int32) { processIdentifier = pid }
}
final class DispatchWorkItem {
    let body: () -> Void
    var cancelled = false
    init(block: @escaping () -> Void) { body = block }
    func cancel() { cancelled = true }
    func perform() { if !cancelled { body() } }
}
extension Double { static func now() -> Double { DispatchQueue.main.now } }
enum DispatchQueue {
    static let main = Queue()
    final class Queue {
        var now = 0.0
        var jobs: [(Double, DispatchWorkItem)] = []
        func asyncAfter(deadline: Double, execute: DispatchWorkItem) { jobs.append((deadline, execute)) }
        func next() {
            jobs.sort { $0.0 < $1.0 }
            let (time, job) = jobs.removeFirst()
            now = time
            job.perform()
        }
        func drain() { while !jobs.isEmpty { next() } }
        func reset() { jobs = []; now = 0 }
    }
}
final class Center { func removeObserver(_ value: Int) {} }
enum NSWorkspace { static let shared = Workspace(); final class Workspace { let notificationCenter = Center() } }
enum Mode { case commonModes }
func CFRunLoopGetMain() -> Int { 0 }
func AXObserverGetRunLoopSource(_ observer: AXObserver) -> AXObserver { observer }
func CFRunLoopAddSource(_ loop: Int, _ source: AXObserver, _ mode: Mode) {}
func CFRunLoopRemoveSource(_ loop: Int, _ source: AXObserver, _ mode: Mode) {}
let axObserverCallback = 0
var createResult = AXError.success
var subscribeResult = AXError.success
var transientNames: Set<String> = []
var createCalls = 0
var subscribeCalls = 0
func AXUIElementCreateApplication(_ pid: Int32) -> Int32 { pid }
func AXObserverCreate(_ pid: Int32, _ callback: Int, _ observer: inout AXObserver?) -> AXError {
    createCalls += 1
    if createResult == .success { observer = AXObserver() }
    return createResult
}
func AXObserverAddNotification(_ observer: AXObserver, _ element: Int32, _ name: String, _ context: UnsafeMutableRawPointer) -> AXError {
    subscribeCalls += 1
    if transientNames.contains(name) { return .cannotComplete }
    if subscribeResult != .success { return subscribeResult }
    return observer.subscriptions.insert(name).inserted ? .success : .notificationAlreadyRegistered
}
__NAMES__
final class Registry {
    var observationsActive = true
    var applicationObservers: [Int32: AXObserver] = [:]
    var observerRetries: [Int32: DispatchWorkItem] = [:]
    let observerRetryDelays: [TimeInterval] = __DELAYS__
    var observedWindowClosures: [Int32: Set<Int>] = [:]
    var workspaceObservers: [Int] = []
    var windows: [Int] = []
    var syncs: [Int32] = []
    func shouldTrack(_ app: NSRunningApplication) -> Bool { app.track }
    func syncWindows(for pid: Int32) { syncs.append(pid) }
__METHODS__
}
var checks = 0
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    precondition(condition(), message)
    checks += 1
}
func setup() -> (Registry, NSRunningApplication) {
    DispatchQueue.main.reset()
    createResult = .success; subscribeResult = .success; transientNames = []
    createCalls = 0; subscribeCalls = 0
    return (Registry(), NSRunningApplication(100))
}
do {
    let (r, app) = setup()
    r.installObserver(for: app)
    check(createCalls == 1 && r.applicationObservers.count == 1, "native observer installed immediately")
    check(r.observerRetries.isEmpty && DispatchQueue.main.jobs.isEmpty, "ready native app has no timer")
    r.installObserver(for: app)
    check(createCalls == 1 && subscribeCalls == 12, "duplicate install does not resubscribe")
}
do {
    let (r, app) = setup()
    subscribeResult = .cannotComplete
    r.installObserver(for: app)
    check(r.observerRetries.count == 1, "AWT launch failure schedules recovery")
    let observer = r.applicationObservers[100]!
    r.installObserver(for: app)
    check(DispatchQueue.main.jobs.count == 1, "pending attempts are deduplicated")
    subscribeResult = .success
    DispatchQueue.main.next()
    check(r.applicationObservers[100] === observer && createCalls == 1, "reuse same observer")
    check(observer.subscriptions.count == 12, "late AWT subscriptions recovered")
    check(r.syncs == [100], "recover window created before subscriptions")
    check(r.observerRetries.isEmpty && DispatchQueue.main.jobs.isEmpty, "stop retrying as soon as ready")
}
do {
    let (r, app) = setup()
    transientNames = [kAXWindowCreatedNotification]
    r.installObserver(for: app)
    check(r.applicationObservers[100]!.subscriptions.count == 11, "retain successful subscriptions")
    transientNames = []
    DispatchQueue.main.drain()
    check(r.applicationObservers[100]!.subscriptions.count == 12, "already-registered subscriptions are harmless")
}
do {
    let (r, app) = setup()
    subscribeResult = .cannotComplete
    r.installObserver(for: app)
    DispatchQueue.main.drain()
    check(subscribeCalls == 12 * 6 && r.syncs.count == 5, "strictly bounded attempts")
    check(abs(DispatchQueue.main.now - 3.85) < 0.001, "bounded backoff duration")
    check(r.observerRetries.isEmpty, "no persistent polling")
}
do {
    let (r, app) = setup()
    createResult = .cannotComplete
    r.installObserver(for: app)
    createResult = .success
    DispatchQueue.main.drain()
    check(createCalls == 2 && r.applicationObservers.count == 1, "transient observer creation failure recovers")
}
for failure in [AXError.notificationUnsupported, .apiDisabled] {
    let (r, app) = setup()
    subscribeResult = failure
    r.installObserver(for: app)
    check(DispatchQueue.main.jobs.isEmpty, "permanent subscription failure is not polled")
}
do {
    let (r, app) = setup()
    subscribeResult = .cannotComplete
    r.installObserver(for: app)
    r.removeObserver(for: 100)
    DispatchQueue.main.drain()
    check(r.applicationObservers.isEmpty && r.syncs.isEmpty, "termination cancels retry")
    let replacement = NSRunningApplication(100)
    subscribeResult = .success
    r.installObserver(for: replacement)
    check(r.applicationObservers.count == 1 && createCalls == 2, "PID replacement gets a new observer")
}
do {
    let (r, app) = setup()
    subscribeResult = .cannotComplete
    r.installObserver(for: app)
    app.isTerminated = true
    DispatchQueue.main.drain()
    check(r.syncs.isEmpty && r.observerRetries.isEmpty, "terminated process cannot be retried")
}
do {
    let (r, app) = setup()
    subscribeResult = .cannotComplete
    r.installObserver(for: app)
    r.stopObserving()
    DispatchQueue.main.drain()
    check(!r.observationsActive && r.applicationObservers.isEmpty && r.observerRetries.isEmpty && r.syncs.isEmpty, "permission loss cancels pending work")
}
do {
    let (r, app) = setup()
    app.track = false
    r.installObserver(for: app)
    check(createCalls == 0 && r.observerRetries.isEmpty, "existing app filtering preserved")
}
do {
    let (r, first) = setup()
    let second = NSRunningApplication(200)
    subscribeResult = .cannotComplete
    r.installObserver(for: first); r.installObserver(for: second)
    check(r.observerRetries.count == 2, "independent pending apps")
    subscribeResult = .success
    DispatchQueue.main.drain()
    check(Set(r.syncs) == [100, 200] && r.applicationObservers.count == 2, "multiple apps recover independently")
}
print("PASS: \(checks) registry observer recovery checks")
'''
harness = harness.replace("__NAMES__", "\n".join(f'let {name} = "{name}"' for name in names))
harness = harness.replace("__DELAYS__", delays)
harness = harness.replace("__METHODS__", "\n".join(method(name) for name in (
    "installObserver", "retryObserver", "removeObserver", "stopObserving")))
with tempfile.TemporaryDirectory(prefix="docky-observer-tests-") as temp:
    test = Path(temp) / "main.swift"
    test.write_text(harness)
    subprocess.run(["swift", str(test)], check=True)
