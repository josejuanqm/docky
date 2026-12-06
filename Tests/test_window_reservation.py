#!/usr/bin/env python3
"""Test production reservation methods with a virtual queue (macOS + Swift).

Run: python3 Tests/test_window_reservation.py
No real application windows or preferences are changed.
"""
from pathlib import Path
import re
import subprocess
import tempfile

source = (Path(__file__).resolve().parents[1] / "Docky/Services/WindowReservationService.swift").read_text()
methods = source[source.index("    private func detach("):source.rfind("\n}")].replace("private func", "func")
constants = "\n".join(
    re.search(r"private let " + name + r":[^\n]+", source)[0].replace("private ", "")
    for name in ("geometrySettleInterval", "cooldownInterval", "matchTolerance", "edgeTolerance")
)
harness = r'''
import Foundation
import CoreGraphics
typealias WindowID = Int
struct AppWindow { let id: Int; let processIdentifier: Int32; let frame: CGRect? }
final class Token { func cancel() {} }
final class DispatchWorkItem {
    let body: () -> Void; var cancelled = false
    init(block: @escaping () -> Void) { body = block }
    func cancel() { cancelled = true }
    func perform() { if !cancelled { body() } }
}
extension Double { static func now() -> Double { DispatchQueue.main.now } }
enum DispatchQueue {
    static let main = Queue()
    final class Queue {
        var now = 0.0; var jobs: [(Double, DispatchWorkItem)] = []
        func asyncAfter(deadline: Double, execute: DispatchWorkItem) { jobs.append((deadline,execute)) }
        func advance(_ time: Double) {
            while let i = jobs.indices.min(by: {jobs[$0].0 < jobs[$1].0}), jobs[i].0 <= time {
                let (deadline, job) = jobs.remove(at:i); now = deadline; job.perform()
            }
            now = time
        }
        func reset() { now = 0; jobs = [] }
    }
}
struct Date: Comparable {
    let value: Double
    init() { value = DispatchQueue.main.now }
    init(_ value: Double) { self.value = value }
    func addingTimeInterval(_ interval: TimeInterval) -> Date { Date(value + interval) }
    static func < (a: Date, b: Date) -> Bool { a.value < b.value }
}
final class NSScreen: Equatable {
    static var screens: [NSScreen] = []
    let frame: CGRect; let visibleFrame: CGRect
    init(_ frame: CGRect, _ visible: CGRect) { self.frame=frame; visibleFrame=visible }
    static func == (a: NSScreen, b: NSScreen) -> Bool { a === b }
}
final class MainWindow {
    var isVisible = true; let screen: NSScreen?; let currentReservationFrame: CGRect?
    init(_ screen: NSScreen, _ frame: CGRect) { self.screen=screen; currentReservationFrame=frame }
}
final class Application { var windows: [Any] = [] }
let NSApp = Application()
final class WindowRegistry {
    static let shared = WindowRegistry()
    var windows: [AppWindow] = []
    var requests: [(Int,CGRect)] = []
    var onResize: ((AppWindow,CGRect) -> Void)?
    func resize(_ window: AppWindow, to frame: CGRect) -> Bool {
        requests.append((window.id,frame)); onResize?(window,frame); return true
    }
}
final class Reservation {
    enum DockSide { case top, bottom, left, right }
    let registry = WindowRegistry.shared
    var registrySubscription: Token? = Token()
    var geometrySubscription: Token? = Token()
    var pendingScans: [Int:DispatchWorkItem] = [:]
    var observedFrames: [Int:CGRect] = [:]
    var windowCooldowns: [Int:Date] = [:]
    var pendingTargets: [Int:CGRect] = [:]
    var stuckFrames: [Int:CGRect] = [:]
__CONSTANTS__
__METHODS__
}
var checks = 0
func check(_ result: @autoclosure () -> Bool, _ message: String) {
    precondition(result(),message); checks += 1
}
let a = NSScreen(CGRect(x:0,y:0,width:2560,height:1080),CGRect(x:0,y:0,width:2560,height:1050))
let b = NSScreen(CGRect(x:2560,y:16,width:1496,height:967),CGRect(x:2560,y:16,width:1496,height:939.5))
let dockA = MainWindow(a,CGRect(x:900,y:0,width:760,height:84))
let dockB = MainWindow(b,CGRect(x:2900,y:16,width:700,height:84))
let maxA = AppWindow(id:1,processIdentifier:-1,frame:CGRect(x:0,y:30,width:2560,height:1050))
let maxB = AppWindow(id:2,processIdentifier:-2,frame:CGRect(x:2560,y:124.5,width:1496,height:939.5))
let floating = AppWindow(id:1,processIdentifier:-1,frame:CGRect(x:500,y:150,width:1100,height:700))
let settle = Reservation().geometrySettleInterval
func setup() -> Reservation {
    DispatchQueue.main.reset(); NSScreen.screens=[a,b]; NSApp.windows=[dockA,dockB]
    WindowRegistry.shared.requests=[]; WindowRegistry.shared.windows=[]; WindowRegistry.shared.onResize=nil
    return Reservation()
}
func publish(_ r: Reservation, _ windows: [AppWindow]) {
    WindowRegistry.shared.windows=windows; r.scheduleScan(windows:windows)
}
func confirm(_ r: Reservation) {
    WindowRegistry.shared.onResize = { changed, frame in
        let latest = WindowRegistry.shared.windows.map {
            $0.id == changed.id ? AppWindow(id:$0.id,processIdentifier:$0.processIdentifier,frame:frame) : $0
        }
        // The production publisher delivers on the main queue after resize
        // returns, so the service has already recorded its pending target.
        DispatchQueue.main.asyncAfter(deadline:.now(),execute:DispatchWorkItem { publish(r,latest) })
    }
}
do {
    let r=setup(); confirm(r)
    // Geometry recorded during the native titlebar Fill animation.
    let trace: [(Double,CGRect)] = [
        (0,CGRect(x:544,y:108,width:1452,height:791)),
        (0.05,CGRect(x:228,y:63,width:2095,height:942)),
        (0.10,CGRect(x:16,y:33,width:2526,height:1042)),
        (0.15,CGRect(x:6,y:30,width:2554,height:1049)),
        (0.20,CGRect(x:0,y:30,width:2556,height:1049)),
        (0.25,maxA.frame!)
    ]
    for (time,frame) in trace {
        DispatchQueue.main.advance(time)
        publish(r,[AppWindow(id:1,processIdentifier:-1,frame:frame)])
    }
    check(WindowRegistry.shared.requests.isEmpty,"no writes during animation")
    DispatchQueue.main.advance(0.25+settle+0.01)
    check(WindowRegistry.shared.requests.count == 1 && WindowRegistry.shared.windows[0].frame?.height == 966,"one reservation after animation settles")
    check(r.pendingTargets.isEmpty,"consume acknowledgement during cooldown")
    DispatchQueue.main.advance(1); publish(r,[floating]); DispatchQueue.main.advance(1+settle+0.01)
    publish(r,[maxA]); DispatchQueue.main.advance(1+settle*2+0.02)
    check(WindowRegistry.shared.requests.count == 2,"repeated maximize is processed")
    DispatchQueue.main.advance(3)
    check(r.pendingScans.isEmpty && WindowRegistry.shared.requests.count == 2,"no recurring resize work")
}
do {
    let r=setup(); confirm(r); publish(r,[maxA])
    // AX still sends resize notifications after its frame reaches the final
    // size. WindowRegistry deliberately does not republish identical frames.
    for time in [0.10,0.20,0.30] {
        DispatchQueue.main.advance(time)
        r.scheduleScan(windows:WindowRegistry.shared.windows,geometryEvent:1)
    }
    DispatchQueue.main.advance(0.30+settle-0.01)
    check(WindowRegistry.shared.requests.isEmpty,"unchanged-frame geometry events keep native animation pending")
    DispatchQueue.main.advance(0.30+settle+0.01)
    check(WindowRegistry.shared.requests.count == 1,"reserve once after the last geometry event")
}
do {
    let r=setup(); confirm(r); publish(r,[maxA])
    // The native spring continued after AX had already reported its final
    // frame. A 150 ms quiet period reproduced the write-then-revert bug.
    DispatchQueue.main.advance(0.30)
    check(WindowRegistry.shared.requests.isEmpty,"do not write while the recorded native spring is still completing")
    DispatchQueue.main.advance(settle+0.01)
    check(WindowRegistry.shared.requests.count == 1,"apply the reservation once after the native spring")
}
do {
    let r=setup(); confirm(r)
    let target=CGRect(x:0,y:30,width:2560,height:966)
    r.pendingTargets[1]=target; r.windowCooldowns[1]=Date(0.25)
    publish(r,[AppWindow(id:1,processIdentifier:-1,frame:target)])
    check(r.pendingTargets.isEmpty,"acknowledge immediately before another gesture replaces the deferred scan")
    publish(r,[floating]); publish(r,[maxA]); DispatchQueue.main.advance(settle+0.01)
    check(WindowRegistry.shared.requests.count == 1,"an acknowledged reservation does not block a rapid subsequent maximize")
}
do {
    let r=setup(); confirm(r); publish(r,[maxA,maxB]); DispatchQueue.main.advance(settle+0.01)
    check(Set(WindowRegistry.shared.requests.map{$0.0}) == [1,2],"independent reservations on both displays")
    DispatchQueue.main.advance(settle*2+0.01)
    check(r.pendingTargets.isEmpty,"confirmations for both windows survive individual scans")
}
do {
    let r=setup(); confirm(r); publish(r,[maxA])
    for t in [0.05,0.10,0.14,0.16] {
        DispatchQueue.main.advance(t)
        let other=AppWindow(id:3,processIdentifier:-3,frame:CGRect(x:300,y:200+t*100,width:500,height:500))
        publish(r,[WindowRegistry.shared.windows[0],other])
        r.scheduleScan(windows:WindowRegistry.shared.windows,geometryEvent:3)
    }
    DispatchQueue.main.advance(settle+0.01)
    check(WindowRegistry.shared.requests.count == 1,"other windows and unchanged snapshots do not postpone a reservation")
}
do {
    let r=setup(); publish(r,[maxA]); publish(r,[]); DispatchQueue.main.advance(1)
    check(WindowRegistry.shared.requests.isEmpty && r.pendingScans.isEmpty,"closing cancels deferred work")
}
do {
    let r=setup(); publish(r,[maxA]); r.detach(); DispatchQueue.main.advance(1)
    check(WindowRegistry.shared.requests.isEmpty && r.registrySubscription == nil && r.geometrySubscription == nil,"mode or permission change cancels subscriptions and deferred work")
}
do {
    let r=setup(); publish(r,[maxA]); publish(r,[AppWindow(id:1,processIdentifier:-1,frame:nil)])
    DispatchQueue.main.advance(0.3)
    check(WindowRegistry.shared.requests.isEmpty,"unknown frame cancels stale work")
    publish(r,[maxA]); DispatchQueue.main.advance(0.3+settle+0.01)
    check(WindowRegistry.shared.requests.count == 1,"restored frame is rediscovered")
}
do {
    let r=setup(); r.scan(windows:[maxA]); DispatchQueue.main.advance(0.3)
    r.scan(windows:[maxA]); r.scan(windows:[maxA])
    check(WindowRegistry.shared.requests.count == 1 && !r.stuckFrames.isEmpty,"unaccepted frame is not repeatedly shrunk")
    r.scan(windows:[floating]); r.scan(windows:[maxA])
    check(WindowRegistry.shared.requests.count == 2,"user frame change releases refusal protection")
}
for (frame,expected) in [
    (CGRect(x:0,y:0,width:90,height:1050),CGRect(x:90,y:30,width:2470,height:1050)),
    (CGRect(x:2470,y:0,width:90,height:1050),CGRect(x:0,y:30,width:2470,height:1050)),
    (CGRect(x:900,y:960,width:760,height:90),CGRect(x:0,y:120,width:2560,height:960)),
    (CGRect(x:900,y:0,width:760,height:90),CGRect(x:0,y:30,width:2560,height:960))
] {
    let r=setup(); NSApp.windows=[MainWindow(a,frame)]; r.scan(windows:[maxA])
    check(WindowRegistry.shared.requests.last?.1 == expected,"geometry on each dock edge")
}
do {
    let r=setup(); r.scan(windows:[floating])
    check(WindowRegistry.shared.requests.isEmpty,"floating window is untouched")
}
print("PASS: \(checks) reservation scheduling and geometry checks")
'''.replace("__METHODS__", methods).replace("__CONSTANTS__", constants)
with tempfile.TemporaryDirectory(prefix="docky-reservation-tests-") as temp:
    test = Path(temp) / "main.swift"
    test.write_text(harness)
    subprocess.run(["swift", str(test)], check=True)
