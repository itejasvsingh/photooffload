import Foundation
import Photos

struct ScanResult {
    let pending: [PHAsset]
    let libraryCount: Int
}

/// Remembers which library items are already on the SSD.
/// Stored as append-only JSON Lines, both inside the app and on the SSD
/// (hidden file), so a weekly reinstall of the app does not lose the history.
@MainActor
final class LedgerManager: ObservableObject {
    @Published private(set) var isLoading = false
    @Published private(set) var isScanning = false
    @Published private(set) var pendingCount: Int?
    @Published private(set) var backedUpCount = 0

    private var keys = Set<String>()
    private let driveManager: DriveManager
    private let localURL: URL

    init(driveManager: DriveManager) {
        self.driveManager = driveManager
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        self.localURL = base.appendingPathComponent("ledger.jsonl")
        mergeEntries(from: localURL, copyToLocal: false)
    }

    // MARK: Loading

    func loadAll() async {
        isLoading = true
        defer { isLoading = false }
        mergeEntries(from: localURL, copyToLocal: false)
        mergeDriveLedger()
    }

    private func mergeDriveLedger() {
        guard let folder = driveManager.status.folderURL, let url = driveManager.ledgerURL else { return }
        let accessing = folder.startAccessingSecurityScopedResource()
        defer { if accessing { folder.stopAccessingSecurityScopedResource() } }
        guard accessing else { return }
        mergeEntries(from: url, copyToLocal: true)
    }

    private func mergeEntries(from url: URL, copyToLocal: Bool) {
        guard let data = try? Data(contentsOf: url) else { return }
        for entry in LedgerCoding.entries(from: data) where keys.insert(entry.key).inserted {
            if copyToLocal { Self.append(entry, to: localURL) }
        }
        backedUpCount = keys.count
    }

    // MARK: Recording

    /// Called right after each verified copy, so a crash or app kill never loses progress.
    func record(_ entry: LedgerEntry) {
        guard keys.insert(entry.key).inserted else { return }
        backedUpCount = keys.count
        Self.append(entry, to: localURL)

        if let folder = driveManager.status.folderURL, let url = driveManager.ledgerURL {
            let accessing = folder.startAccessingSecurityScopedResource()
            Self.append(entry, to: url)
            if accessing { folder.stopAccessingSecurityScopedResource() }
        }
    }

    nonisolated private static func append(_ entry: LedgerEntry, to url: URL) {
        guard let line = LedgerCoding.line(for: entry) else { return }
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            fm.createFile(atPath: url.path, contents: line)
            return
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: line)
    }

    // MARK: Scanning

    func keySnapshot() -> Set<String> { keys }

    nonisolated static func makeKey(for asset: PHAsset) -> String? {
        guard let primary = PhotoLibrary.primaryResource(of: asset) else { return nil }
        let ms = BackupNaming.creationMs(PhotoLibrary.creationDate(of: asset))
        return BackupNaming.ledgerKey(originalFilename: primary.originalFilename, creationDateMs: ms)
    }

    /// Runs off the main thread. Library order (oldest first) is preserved.
    nonisolated static func scan(backedUp: Set<String>) -> ScanResult {
        let all = PhotoLibrary.fetchAllAssets()
        var pending: [PHAsset] = []
        for asset in all {
            guard let key = makeKey(for: asset) else { continue }
            if !backedUp.contains(key) { pending.append(asset) }
        }
        return ScanResult(pending: pending, libraryCount: all.count)
    }

    /// Refreshes the "new items" number shown on the main screen.
    func refreshPending() async {
        guard !isScanning else { return }
        isScanning = true
        let snapshot = keys
        let result = await Task.detached(priority: .userInitiated) {
            LedgerManager.scan(backedUp: snapshot)
        }.value
        pendingCount = result.pending.count
        isScanning = false
    }
}