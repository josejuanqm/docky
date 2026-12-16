import AppKit
import Darwin

final class DockyPreferences {
    static let shared = DockyPreferences()
    func effectiveAppIconOverrideURL(forBundleIdentifier: String) -> URL? { nil }
    func appIconOverridePadding(forBundleIdentifier: String) -> CGFloat { 0 }
}
// Controlled handler resolution; never installs or registers an application.
final class NSWorkspace {
    static let shared = NSWorkspace()
    var handler: URL?
    var resolutions = 0
    lazy var fallback = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
        NSColor.blue.setFill(); rect.fill(); return true
    }
    func urlForApplication(toOpen url: URL) -> URL? { resolutions += 1; return handler }
    func urlForApplication(withBundleIdentifier identifier: String) -> URL? { handler }
    func icon(forFile path: String) -> NSImage { fallback }
}
@main enum FileIconResolutionTests {
    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else { fputs("FAIL: \(message)\n", stderr); exit(1) }
    }
    static func main() throws {
        let parent = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let root = parent.appendingPathComponent("document-icon-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let bundle = root.appendingPathComponent("FixtureViewer.bundle", isDirectory: true)
        let resources = bundle.appendingPathComponent("Contents/Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": "test.docky.document-icons", "CFBundlePackageType": "APPL",
            "CFBundleDocumentTypes": [["CFBundleTypeExtensions": ["md"], "CFBundleTypeIconFile": "Document.png"]]]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: bundle.appendingPathComponent("Contents/Info.plist"))
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 512, pixelsHigh: 512,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 512 * 4, bitsPerPixel: 32)!
        for y in 0..<512 { for x in 0..<512 {
            let offset = y * bitmap.bytesPerRow + x * 4
            bitmap.bitmapData![offset] = UInt8(x % 256)
            bitmap.bitmapData![offset + 1] = UInt8(y % 256)
            bitmap.bitmapData![offset + 2] = (x / 3 + y / 3) % 2 == 0 ? 255 : 0
            bitmap.bitmapData![offset + 3] = 255
        } }
        let icon = resources.appendingPathComponent("Document.png")
        try bitmap.representation(using: .png, properties: [:])!.write(to: icon)
        let document = root.appendingPathComponent("sample.md")
        try Data("Synthetic document fixture".utf8).write(to: document)
        NSWorkspace.shared.handler = bundle
        let actual = IconCacheService.shared.icon(forFileURL: document)
        let expected = NSImage(contentsOf: icon)!
        let a = pixels(actual), b = pixels(expected)
        let error = zip(a, b).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(a.count * 255)
        expect(error < 0.005, "original high-resolution document resource must survive normalization")
        let lookups = NSWorkspace.shared.resolutions
        expect(IconCacheService.shared.icon(forFileURL: document) === actual, "cached icon identity")
        expect(NSWorkspace.shared.resolutions == lookups, "cached reads must not resolve the handler again")
        let custom = root.appendingPathComponent("custom.md")
        try Data().write(to: custom)
        var finderInfo = [UInt8](repeating: 0, count: 32); finderInfo[8] = 0x04
        expect(setxattr(custom.path, "com.apple.FinderInfo", &finderInfo, finderInfo.count, 0, 0) == 0, "custom-icon flag fixture")
        expect(IconCacheService.shared.icon(forFileURL: custom) === NSWorkspace.shared.fallback, "custom icons must preserve workspace images")
        expect(NSWorkspace.shared.resolutions == lookups, "custom icons must bypass document resources")
        expect(IconCacheService.shared.icon(forFileURL: root) === NSWorkspace.shared.fallback, "folder icons must preserve workspace images")
        let missing = root.appendingPathComponent("missing.md"); try Data().write(to: missing)
        NSWorkspace.shared.handler = nil
        expect(IconCacheService.shared.icon(forFileURL: missing) === NSWorkspace.shared.fallback, "missing-handler fallback")
        print("PASS: synthetic high-resolution resource, cache, custom-icon flag, folder and fallback")
    }
    static func pixels(_ image: NSImage) -> [UInt8] {
        let side = 512
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: side * 4, bitsPerPixel: 32)!
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return Array(UnsafeBufferPointer(start: bitmap.bitmapData!, count: side * side * 4))
    }
}
