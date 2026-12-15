import Foundation
import Photos

/// Tracks which library items are already on the connected SSD.
/// Uses an append-only JSON Lines ledger stored on the SSD (`.photooffload_ledger.jsonl`)
/// and mirrors it locally. When a drive is connected, entries with a recorded `relativePath`
/// are verified against the actual files on disk so deleted files are automatically detected
/// and offered for re-upload.
@MainActor
final class LedgerManager: ObservableObject {
    @Published private(set) var isLoading = false
    @Published private(set) var isScanning = false
    @Published private(set) var pendingCount: Int?
    @Published private(set) var pendingPhotosCount: Int = 0
    @Published private(set) var pendingVideosCount: Int = 0
    @Published private(set) var uploadedCount: Int = 0
    @Published private(set) var totalLibraryCount: Int = 0
    @Published private(set) var backedUpCount = 0

    /// Cached scan results (newest-first for UI gallery, oldest-first for backup).
    @Published private(set) var allAssets: [PHAsset] = []
    @Published private(set) var pendingAssets: [PHAsset] = []

    /// Verified keys currently present on the active drive (or local cache if drive is unplugged).
    private var keys = Set<String>()
    /// Also track by localIdentifier as a fast UI lookup for the gallery picker.
    private var uploadedLocalIdentifiers = Set<String>()
    /// Full ledger entries for history view (sorted by backedUpAt descending).
    @Published private(set) var entries: [LedgerEntry] = []

    /// Clears the local history entries (used by history view).
    func clearEntries() {
        entries = []
    }

    private let driveManager: DriveManager
    private let localURL: URL

    init(driveManager: DriveManager) {
        self.driveManager = driveManager
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        self.localURL = base.appendingPathComponent("ledger.jsonl")
    }

    // MARK: Loading & Drive Verification

    /// Reloads the ledger from the connected drive (if reachable) and verifies files exist on disk.
    func loadAll() async {
        isLoading = true
        defer { isLoading = false }

        let driveFolder = driveManager.status.folderURL
        let driveLedger = driveManager.ledgerURL
        let localLedger = self.localURL

        let loaded = await Task.detached(priority: .userInitiated) { () -> (Set<String>, Set<String>) in
            var verifiedKeys = Set<String>()
            var verifiedIDs = Set<String>()
            let fm = FileManager.default

            if let folder = driveFolder, let ledgerURL = driveLedger {
                let accessing = folder.startAccessingSecurityScopedResource()
                defer { if accessing { folder.stopAccessingSecurityScopedResource() } }

                if accessing && fm.isReadableFile(atPath: folder.path) {
                    // Combine entries from the drive ledger and local cache, then verify against the drive.
                    var combined: [String: LedgerEntry] = [:]
                    if let localData = try? Data(contentsOf: localLedger) {
                        for entry in LedgerCoding.entries(from: localData) {
                            combined[entry.key] = entry
                        }
                    }
                    var driveKeys = Set<String>()
                    if let driveData = try? Data(contentsOf: ledgerURL) {
                        for entry in LedgerCoding.entries(from: driveData) {
                            combined[entry.key] = entry
                            driveKeys.insert(entry.key)
                        }
                    }

                    for (key, entry) in combined {
                        let existsOnDrive: Bool
                        if let relPath = entry.relativePath, !relPath.isEmpty {
                            let fileURL = folder.appendingPathComponent(relPath)
                            existsOnDrive = fm.fileExists(atPath: fileURL.path)
                        } else {
                            // Legacy ledger entry without relativePath: trust if it came from this drive's ledger.
                            existsOnDrive = driveKeys.contains(key)
                        }

                        if existsOnDrive {
                            verifiedKeys.insert(key)
                            verifiedIDs.insert(entry.localIdentifier)
                        }
                    }
                    return (verifiedKeys, verifiedIDs)
                }
            }

            // Drive not currently connected: fall back to local ledger so user can still preview counts.
            if let localData = try? Data(contentsOf: localLedger) {
                for entry in LedgerCoding.entries(from: localData) {
                    verifiedKeys.insert(entry.key)
                    verifiedIDs.insert(entry.localIdentifier)
                }
            }
            return (verifiedKeys, verifiedIDs)
        }.value

        self.keys = loaded.0
        self.uploadedLocalIdentifiers = loaded.1
        self.backedUpCount = keys.count

        // Rebuild entries array from combined ledger (for history view)
        await rebuildEntries()
    }

    /// Rebuilds the entries array from the combined ledger (drive + local).
    private func rebuildEntries() async {
        let driveFolder = driveManager.status.folderURL
        let driveLedger = driveManager.ledgerURL
        let localLedger = self.localURL

        let combinedEntries = await Task.detached(priority: .userInitiated) { () -> [LedgerEntry] in
            var combined: [String: LedgerEntry] = [:]
            let fm = FileManager.default

            if let folder = driveFolder, let ledgerURL = driveLedger {
                let accessing = folder.startAccessingSecurityScopedResource()
                defer { if accessing { folder.stopAccessingSecurityScopedResource() } }

                if accessing && fm.isReadableFile(atPath: folder.path) {
                    var driveKeys = Set<String>()
                    if let localData = try? Data(contentsOf: localLedger) {
                        for entry in LedgerCoding.entries(from: localData) {
                            combined[entry.key] = entry
                        }
                    }
                    if let driveData = try? Data(contentsOf: ledgerURL) {
                        for entry in LedgerCoding.entries(from: driveData) {
                            combined[entry.key] = entry
                            driveKeys.insert(entry.key)
                        }
                    }

                    // Verify against drive
                    var verified: [LedgerEntry] = []
                    for (_, entry) in combined {
                        let existsOnDrive: Bool
                        if let relPath = entry.relativePath, !relPath.isEmpty {
                            let fileURL = folder.appendingPathComponent(relPath)
                            existsOnDrive = fm.fileExists(atPath: fileURL.path)
                        } else {
                            existsOnDrive = driveKeys.contains(entry.key)
                        }
                        if existsOnDrive {
                            verified.append(entry)
                        }
                    }
                    return verified
                }
            }

            // Drive not connected: return local entries
            if let localData = try? Data(contentsOf: localLedger) {
                return LedgerCoding.entries(from: localData)
            }
            return []
        }.value

        // Sort by backedUpAt descending (newest first)
        self.entries = combinedEntries.sorted { $0.backedUpAt > $1.backedUpAt }
    }

    // MARK: Recording

    /// Called right after each verified copy so a crash or app kill never loses progress.
    func record(_ entry: LedgerEntry) {
        keys.insert(entry.key)
        uploadedLocalIdentifiers.insert(entry.localIdentifier)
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

    // MARK: Lookup & Scanning

    func keySnapshot() -> Set<String> { keys }

    func isAssetUploaded(_ asset: PHAsset) -> Bool {
        if uploadedLocalIdentifiers.contains(asset.localIdentifier) {
            return true
        }
        if let key = Self.makeKey(for: asset) {
            return keys.contains(key)
        }
        return false
    }

    nonisolated static func makeKey(for asset: PHAsset) -> String? {
        guard let primary = PhotoLibrary.primaryResource(of: asset) else { return nil }
        let ms = BackupNaming.creationMs(PhotoLibrary.creationDate(of: asset))
        // Try to get file size from PHAssetResource via KVC (undocumented but works on iOS 17+)
        // Falls back to 0 if unavailable — same filename+timestamp with unknown size will still
        // produce a distinct key from ones with known size, but may collide with other unknown-size entries.
        let fileSize = (primary.value(forKey: "fileSize") as? Int64) ?? 0
        return BackupNaming.ledgerKey(originalFilename: primary.originalFilename, creationDateMs: ms, fileSize: fileSize)
    }

    /// Runs off the main thread. Library order (oldest first) is preserved.
    nonisolated static func scan(backedUp: Set<String>) -> ScanResult {
        let all = PhotoLibrary.fetchAllAssets(newestFirst: false)
        var pending: [PHAsset] = []
        var uploaded: [PHAsset] = []
        var matchedKeys = Set<String>()

        for asset in all {
            guard let key = makeKey(for: asset) else { continue }
            if backedUp.contains(key) {
                uploaded.append(asset)
                matchedKeys.insert(key)
            } else {
                pending.append(asset)
            }
        }
        return ScanResult(allAssets: all, pending: pending, uploaded: uploaded, uploadedKeys: matchedKeys)
    }

    /// Reloads the ledger (verifying against the connected drive) and refreshes all counts.
    func syncAndRefresh() async {
        await loadAll()
        await refreshPending()
    }

    /// Refreshes the "new items" and "already uploaded" counts shown on the main screen and picker.
    func refreshPending() async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false }

        let snapshot = keys
        let result = await Task.detached(priority: .userInitiated) {
            LedgerManager.scan(backedUp: snapshot)
        }.value

        self.allAssets = result.allAssets.reversed() // newest first for gallery browsing
        self.pendingAssets = result.pending
        self.pendingCount = result.pending.count
        self.pendingPhotosCount = result.pendingPhotosCount
        self.pendingVideosCount = result.pendingVideosCount
        self.uploadedCount = result.uploaded.count
        self.totalLibraryCount = result.libraryCount

        // Keep uploadedLocalIdentifiers in sync with matched library assets
        var ids = uploadedLocalIdentifiers
        for asset in result.uploaded {
            ids.insert(asset.localIdentifier)
        }
        self.uploadedLocalIdentifiers = ids
    }
}
