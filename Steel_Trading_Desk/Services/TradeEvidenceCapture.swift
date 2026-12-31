#if os(macOS)
import AppKit

// MARK: - TradeEvidenceCapture
//
// Grabs a screenshot of the desk at the moment a trade is entered so there's
// a real record to check against if something goes wrong. Uses the window's
// own view-rendering (bitmapImageRepForCachingDisplay), not screen capture --
// that avoids the macOS Screen Recording permission prompt entirely, since
// this only ever needs the app's own already-rendered content, not the
// screen. Paired 1:1 with a JournalEntry via `idempotencyKey` as the shared
// filename key, so no schema change was needed on JournalEntry itself.

enum TradeEvidenceCapture {
    static func captureAndSave(idempotencyKey: String) {
        guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }),
              let contentView = window.contentView else { return }

        let bounds = contentView.bounds
        guard bounds.width > 0, bounds.height > 0,
              let rep = contentView.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        contentView.cacheDisplay(in: bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }

        let directory = evidenceDirectory()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: screenshotURL(for: idempotencyKey))
    }

    /// General-purpose desk screenshot (toolbar camera button): saves a crisp
    /// timestamped PNG to `~/Pictures/Steel Trading Desk` and copies the image
    /// to the clipboard for instant pasting.
    @MainActor
    @discardableResult
    static func captureDeskSnapshot() -> URL? {
        guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }),
              let contentView = window.contentView else { return nil }

        let bounds = contentView.bounds
        guard bounds.width > 0, bounds.height > 0,
              let rep = contentView.bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        contentView.cacheDisplay(in: bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return nil }

        let dir = deskSnapshotsDirectory()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        formatter.timeZone = StrategySpec.easternTimeZone
        let filename = "Steel-Desk-\(formatter.string(from: Date()))-ET.png"
        let url = dir.appendingPathComponent(filename)

        do {
            try data.write(to: url)
            if let image = NSImage(data: data) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([image])
            }
            return url
        } catch {
            return nil
        }
    }

    static func deskSnapshotsDirectory() -> URL {
        let base = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures")
        return base.appendingPathComponent("Steel Trading Desk", isDirectory: true)
    }

    static func screenshotURL(for idempotencyKey: String) -> URL {
        evidenceDirectory().appendingPathComponent("\(idempotencyKey).png")
    }

    static func screenshotExists(for idempotencyKey: String) -> Bool {
        FileManager.default.fileExists(atPath: screenshotURL(for: idempotencyKey).path)
    }

    private static func evidenceDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("Steel Trading Desk", isDirectory: true)
            .appendingPathComponent("TradeEvidence", isDirectory: true)
    }
}
#endif
