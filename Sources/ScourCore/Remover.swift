import Foundation
import AppKit
import os

/// The only code path in the app that removes files. Everything goes to the Trash
/// (recoverable) after passing `SafePath`. Root-owned items fall back to Finder, which
/// shows the standard macOS administrator prompt — Scour itself never runs as root.
public enum Remover {
    static let log = Logger(subsystem: "com.local.scour", category: "remover")

    public struct Report: Sendable {
        public var removed: [URL] = []
        public var failed: [(url: URL, reason: String)] = []
        public var bytes: Int64 = 0
        public init() {}
        public var summary: String {
            var s = "Moved \(removed.count) item\(removed.count == 1 ? "" : "s") (\(Fmt.bytes(bytes))) to the Trash."
            if !failed.isEmpty { s += " \(failed.count) could not be removed." }
            return s
        }
    }

    /// - Parameter sizes: optional pre-computed sizes (avoids re-walking big trees).
    public static func trash(_ urls: [URL], sizes: [URL: Int64] = [:], allowAdminPrompt: Bool = true) -> Report {
        var report = Report()
        var needsAdmin: [URL] = []
        let fm = FileManager.default

        // Deduplicate and drop children whose ancestor is also being removed.
        let unique = Array(Set(urls.map { $0.standardizedFileURL })).sorted { $0.path.count < $1.path.count }
        var chosen: [URL] = []
        for u in unique where !chosen.contains(where: { u.path.hasPrefix($0.path + "/") }) {
            chosen.append(u)
        }

        for url in chosen {
            if case .denied(let why) = SafePath.check(url) {
                report.failed.append((url, why))
                log.notice("Denied removal: \(why, privacy: .public)")
                continue
            }
            guard fm.fileExists(atPath: url.path) || isSymlink(url) else { continue }
            let size = sizes[url] ?? DiskSize.allocated(url)
            do {
                try fm.trashItem(at: url, resultingItemURL: nil)
                report.removed.append(url); report.bytes += size
            } catch let e as NSError where isPermission(e) {
                needsAdmin.append(url)
            } catch {
                report.failed.append((url, error.localizedDescription))
            }
        }

        guard !needsAdmin.isEmpty else { return report }
        guard allowAdminPrompt else {
            for u in needsAdmin { report.failed.append((u, "Requires administrator privileges")) }
            return report
        }
        let sizesBefore = Dictionary(uniqueKeysWithValues: needsAdmin.map { ($0, sizes[$0] ?? DiskSize.allocated($0)) })
        let finderError = finderDelete(needsAdmin)
        for u in needsAdmin {
            if fm.fileExists(atPath: u.path) || isSymlink(u) {
                report.failed.append((u, finderError ?? "Permission denied"))
            } else {
                report.removed.append(u); report.bytes += sizesBefore[u] ?? 0
            }
        }
        return report
    }

    static func isSymlink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
    }

    static func isPermission(_ e: NSError) -> Bool {
        if e.domain == NSCocoaErrorDomain && (e.code == NSFileWriteNoPermissionError || e.code == NSFileReadNoPermissionError) { return true }
        if let u = e.userInfo[NSUnderlyingErrorKey] as? NSError, u.domain == NSPOSIXErrorDomain,
           u.code == Int(EPERM) || u.code == Int(EACCES) { return true }
        return e.domain == NSPOSIXErrorDomain && (e.code == Int(EPERM) || e.code == Int(EACCES))
    }

    private static func fourCC(_ s: String) -> FourCharCode {
        s.utf8.reduce(0) { ($0 << 8) | FourCharCode($1) }
    }

    /// Sends Finder a raw `core/delo` Apple Event with typed file-URL descriptors.
    /// No AppleScript source is compiled, so paths cannot inject script code.
    static func finderDelete(_ urls: [URL]) -> String? {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder")
        let event = NSAppleEventDescriptor(eventClass: fourCC("core"), eventID: fourCC("delo"),
                                           targetDescriptor: target, returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        let list = NSAppleEventDescriptor.list()
        for (i, u) in urls.enumerated() {
            list.insert(NSAppleEventDescriptor(fileURL: u), at: i + 1)
        }
        event.setParam(list, forKeyword: fourCC("----"))
        do {
            _ = try event.sendEvent(options: [.waitForReply, .canInteract], timeout: 180)
            return nil
        } catch {
            log.error("Finder delete failed: \(error.localizedDescription, privacy: .public)")
            let ns = error as NSError
            if ns.code == -1743 { return "Scour is not allowed to control Finder (System Settings › Privacy & Security › Automation)." }
            if ns.code == -128 { return "Cancelled by user." }
            return "Finder could not remove the item (\(ns.code))."
        }
    }

    /// Empties the Trash through Finder (`fndr/empt`), the same as Finder ▸ Empty Trash. Returns an error message or nil.
    public static func emptyTrash() -> String? {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder")
        let event = NSAppleEventDescriptor(eventClass: fourCC("fndr"), eventID: fourCC("empt"),
                                           targetDescriptor: target, returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        do {
            _ = try event.sendEvent(options: [.waitForReply, .canInteract], timeout: 300)
            return nil
        } catch {
            let ns = error as NSError
            if ns.code == -1743 { return "Scour is not allowed to control Finder (System Settings › Privacy & Security › Automation)." }
            if ns.code == -128 { return "Cancelled by user." }
            return "Finder could not empty the Trash (\(ns.code))."
        }
    }
}
