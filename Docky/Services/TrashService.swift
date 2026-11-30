//
//  TrashService.swift
//  Docky
//
//  ~/.Trash is TCC-protected: without Full Disk Access (or after a re-sign
//  invalidates the grant) both listing it and open(O_EVTONLY) fail, which
//  used to leave the tile stuck on the empty icon. stat() still works, so
//  we poll the directory's mtime and, when listing is blocked, ask Finder
//  for the item count instead.
//

import AppKit
import Combine
import Foundation

final class TrashService: ObservableObject {
    static let shared = TrashService()

    @Published private(set) var isEmpty = true

    private let trashURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true)
    private var lastModified: timespec?
    private var pollTimer: Timer?

    private init() {
        refresh()
        // ponytail: 1s stat poll; stat is a cheap syscall and works without FDA, unlike a vnode watcher.
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.refreshIfModified()
        }
    }

    deinit {
        pollTimer?.invalidate()
    }

    func refresh() {
        lastModified = modificationTime()

        if let contents = try? FileManager.default.contentsOfDirectory(
            at: trashURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            isEmpty = contents.isEmpty
            return
        }

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let count = try? AppleScriptService.shared.executeDescriptorOnScriptQueue(
                source: "tell application id \"com.apple.finder\" to count items of trash"
            )?.int32Value
            guard let count else { return }
            DispatchQueue.main.async { self?.isEmpty = count == 0 }
        }
    }

    private func refreshIfModified() {
        let current = modificationTime()
        if current?.tv_sec != lastModified?.tv_sec || current?.tv_nsec != lastModified?.tv_nsec {
            refresh()
        }
    }

    private func modificationTime() -> timespec? {
        var info = stat()
        guard stat(trashURL.path, &info) == 0 else { return nil }
        return info.st_mtimespec
    }
}
