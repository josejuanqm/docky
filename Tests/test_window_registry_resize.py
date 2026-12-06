#!/usr/bin/env python3
"""Exercise the production resize transaction with AX doubles (macOS + Swift).

Run: python3 Tests/test_window_registry_resize.py
No real windows or permissions are changed.
"""
from pathlib import Path
import subprocess
import tempfile

source = (Path(__file__).resolve().parents[1] / "Docky/Services/WindowRegistry.swift").read_text()
start = source.index("    func resize(_ window:")
opening = source.index("{", start)
end, depth = opening + 1, 1
while depth:
    depth += (source[end] == "{") - (source[end] == "}")
    end += 1
# The logger double uses ordinary string interpolation.
method = source[start:end].replace(", privacy: .public", "")
harness = r'''
import Foundation
import CoreGraphics
typealias CFString = String
typealias CFTypeRef = AnyObject
let kAXSizeAttribute = "size", kAXPositionAttribute = "position"
let kCFBooleanFalse = NSNumber(value:false), kCFBooleanTrue = NSNumber(value:true)
enum AXError: Int32 { case success = 0, cannotComplete = -1 }
enum ValueType { case cgPoint, cgSize }
final class AXValue: NSObject {
    var point: CGPoint?; var size: CGSize?
}
func AXValueCreate(_ type: ValueType, _ value: inout CGPoint) -> AXValue? {
    let result = AXValue(); result.point = value; return result
}
func AXValueCreate(_ type: ValueType, _ value: inout CGSize) -> AXValue? {
    let result = AXValue(); result.size = value; return result
}
final class Element {
    var frame = CGRect(x:0,y:30,width:2560,height:1050)
    var enhanced = false
    var responsive = true
    var readablePosition = true
    var failSize = false
    var failPosition = false
    var failDisable = false
    var clampOnOldScreen = false
}
struct AppWindow { let element: Element; let processIdentifier: Int32 = 100 }
enum Permission { case granted, missing }
final class PermissionsService {
    static let shared = PermissionsService()
    var accessibility = Permission.granted
}
let application = Element()
var writes: [String] = []
func AXUIElementCreateApplication(_ pid: Int32) -> Element { application }
func AXUIElementCopyAttributeValue(_ e: Element, _ key: String, _ value: inout CFTypeRef?) -> AXError {
    value = NSNumber(value:e.enhanced); return .success
}
@discardableResult
func AXUIElementSetAttributeValue(_ e: Element, _ key: String, _ value: AnyObject) -> AXError {
    if key == "AXEnhancedUserInterface" {
        let enabled = (value as! NSNumber).boolValue
        writes.append(enabled ? "enhanced:on" : "enhanced:off")
        if !enabled && e.failDisable { return .cannotComplete }
        e.enhanced = enabled; return .success
    }
    writes.append(key)
    let value = value as! AXValue
    if key == kAXPositionAttribute {
        if e.failPosition { return .cannotComplete }
        e.frame.origin = value.point!
    } else {
        if e.failSize { return .cannotComplete }
        var size = value.size!
        if e.clampOnOldScreen && e.frame.minX == 0 { size.width = min(1000,size.width) }
        e.frame.size = size
    }
    return .success
}
struct Logger { func error(_ value: String) {} }
final class Registry {
    static let logger = Logger()
    func liveElement(for window: AppWindow) -> Element? { window.element.responsive ? window.element : nil }
    func pointAttribute(_ key: String, of e: Element) -> CGPoint? { e.readablePosition ? e.frame.origin : nil }
__METHOD__
}
let registry = Registry()
var checks = 0
func check(_ value: @autoclosure () -> Bool, _ message: String) {
    precondition(value(),message); checks += 1
}
func setup() -> AppWindow {
    writes = []; application.enhanced = false; application.failDisable = false
    PermissionsService.shared.accessibility = .granted
    return AppWindow(element:Element())
}
let target = CGRect(x:0,y:30,width:2560,height:966)
do {
    let w = setup()
    check(registry.resize(w,to:target),"size-only transaction succeeds")
    check(writes == ["size"],"unchanged origin requires one size write and no position write")
    check(w.element.frame == target,"requested size is applied")
}
do {
    let w = setup(); w.element.clampOnOldScreen = true
    let moved = CGRect(x:2560,y:124,width:1496,height:850)
    check(registry.resize(w,to:moved),"cross-display transaction succeeds")
    check(writes == ["size","position","size"] && w.element.frame == moved,"retain shrink/move/reapply for a real move")
}
do {
    let w = setup(); w.element.readablePosition = false
    check(registry.resize(w,to:target) && writes == ["size","position","size"],"unknown origin retains existing fallback")
}
do {
    let w = setup(); w.element.failSize = true
    check(!registry.resize(w,to:target) && writes == ["size"],"failed size-only transaction is not reported as successful")
}
for fail in [false,true] {
    let w = setup(); application.enhanced = true; w.element.failSize = fail
    _ = registry.resize(w,to:target)
    check(application.enhanced && writes == ["enhanced:off","size","enhanced:on"],"restore existing Enhanced UI state after success or failure")
}
do {
    let w = setup(); application.enhanced = true; application.failDisable = true
    _ = registry.resize(w,to:target)
    check(application.enhanced && writes == ["enhanced:off","size"],"do not restore a setting we could not disable")
}
do {
    let w = setup(); PermissionsService.shared.accessibility = .missing
    check(!registry.resize(w,to:target) && writes.isEmpty,"permission gate is unchanged")
}
do {
    let w = setup(); w.element.responsive = false
    check(!registry.resize(w,to:target) && writes.isEmpty,"stale window is not changed")
}
print("PASS: \(checks) resize transaction checks")
'''.replace("__METHOD__", method)
with tempfile.TemporaryDirectory(prefix="docky-resize-tests-") as temp:
    test = Path(temp) / "main.swift"
    test.write_text(harness)
    subprocess.run(["swift", str(test)], check=True)
