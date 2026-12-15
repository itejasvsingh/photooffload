import Foundation

@MainActor
final class DriveManager: ObservableObject {
    @Published private(set) var status = DriveStatus()
    @Published var isPickingFolder = false

    private let bookmarkKey = "SSDFolderBookmark"
    private let ledgerFileName = ".photooffload_ledger.jsonl"

    /// Tracks whether the current security-scoped access was started by `prepareForBackup()`
    /// vs. the ambient access from `startAccessing()`/`restoreBookmark()`. Only the former
    /// should be balanced by `finishBackup()`.
    private var backupOwnsAccess = false

    var ledgerURL: URL? {
        status.folderURL?.appendingPathComponent(ledgerFileName)
    }

    init() {
        restoreBookmark()
    }

    func pickFolder() {
        isPickingFolder = true
    }

    func handlePickedFolder(_ url: URL?) {
        isPickingFolder = false
        guard let url = url else { return }

        stopAccessing()
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        do {
            let bookmarkData = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            UserDefaults.standard.set(bookmarkData, forKey: bookmarkKey)
            status.folderURL = url
            status.errorMessage = nil
            startAccessing()
            updateFreeSpace()
        } catch {
            status.errorMessage = "Failed to save folder access: \(error.localizedDescription)"
            status.folderURL = nil
            status.isConnected = false
        }
    }

    /// Called when the app becomes active again (e.g. after plugging the SSD in).
    func refresh() {
        stopAccessing()
        restoreBookmark()
    }

    func restoreBookmark() {
        guard let bookmarkData = UserDefaults.standard.data(forKey: bookmarkKey) else { return }

        var isStale = false
        do {
            let url = try URL(resolvingBookmarkData: bookmarkData, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale)
            status.folderURL = url
            startAccessing()
            if isStale, status.isConnected,
               let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
                UserDefaults.standard.set(fresh, forKey: bookmarkKey)
            }
            updateFreeSpace()
        } catch {
            // Keep the saved bookmark: the SSD may simply be unplugged right now.
            status.folderURL = nil
            status.isConnected = false
            status.errorMessage = "SSD not found. Plug it in, or choose the folder again."
        }
    }

    func startAccessing() {
        guard let url = status.folderURL else { return }
        let ok = url.startAccessingSecurityScopedResource()
        status.isConnected = ok && FileManager.default.isReadableFile(atPath: url.path)
        status.errorMessage = status.isConnected ? nil : "Cannot read the SSD folder. Check that the drive is plugged in."
    }

    func stopAccessing() {
        status.folderURL?.stopAccessingSecurityScopedResource()
        status.isConnected = false
    }

    func updateFreeSpace() {
        guard let url = status.folderURL else {
            status.freeSpace = nil
            return
        }
        let values = try? url.resourceValues(forKeys: [
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey
        ])
        let important = values?.volumeAvailableCapacityForImportantUsage ?? 0
        let plain = Int64(values?.volumeAvailableCapacity ?? 0)
        let best = important > 0 ? important : plain
        status.freeSpace = best > 0 ? best : nil
    }

    func formatFreeSpace() -> String {
        guard let bytes = status.freeSpace else { return "Unknown" }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useGB, .useMB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    func prepareForBackup() -> Bool {
        guard let url = status.folderURL else { return false }

        // If we already have ambient access from startAccessing()/restoreBookmark(),
        // don't stack another startAccessingSecurityScopedResource() call — just verify
        // the existing access is still valid.
        if status.isConnected {
            guard FileManager.default.isReadableFile(atPath: url.path) else {
                status.isConnected = false
                status.errorMessage = "Lost access to the drive. Plug it in and reopen the app."
                return false
            }
            return true
        }

        // No ambient access held — start a fresh one that this backup run owns.
        let ok = url.startAccessingSecurityScopedResource()
        guard ok, FileManager.default.isReadableFile(atPath: url.path) else {
            if ok { url.stopAccessingSecurityScopedResource() }
            status.isConnected = false
            status.errorMessage = "Lost access to the drive. Plug it in and reopen the app."
            return false
        }
        status.isConnected = true
        backupOwnsAccess = true
        return true
    }

    func finishBackup() {
        updateFreeSpace()
        // Only stop the security-scoped resource if this backup run started its own access.
        // If we were using the ambient access from startAccessing(), leave it alone.
        if backupOwnsAccess {
            status.folderURL?.stopAccessingSecurityScopedResource()
            status.isConnected = false
            backupOwnsAccess = false
        }
    }
}