import Foundation
import UniformTypeIdentifiers

@MainActor
final class DriveManager: ObservableObject {
    @Published private(set) var status = DriveStatus()
    @Published private(set) var isPickingFolder = false
    
    private let bookmarkKey = "SSDFolderBookmark"
    private let ledgerFileName = ".photooffload_ledger.json"
    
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
        
        do {
            let bookmarkData = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
            UserDefaults.standard.set(bookmarkData, forKey: bookmarkKey)
            status.folderURL = url
            status.errorMessage = nil
            startAccessing()
            updateFreeSpace()
        } catch {
            status.errorMessage = "Failed to save folder access: \(error.localizedDescription)"
            status.folderURL = nil
        }
    }
    
    func restoreBookmark() {
        guard let bookmarkData = UserDefaults.standard.data(forKey: bookmarkKey) else { return }
        
        var isStale = false
        do {
            let url = try URL(resolvingBookmarkData: bookmarkData, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &isStale)
            if isStale {
                status.errorMessage = "Folder bookmark is stale, please re-select"
                status.folderURL = nil
                UserDefaults.standard.removeObject(forKey: bookmarkKey)
                return
            }
            status.folderURL = url
            startAccessing()
            updateFreeSpace()
        } catch {
            status.errorMessage = "Failed to restore folder access: \(error.localizedDescription)"
            status.folderURL = nil
            UserDefaults.standard.removeObject(forKey: bookmarkKey)
        }
    }
    
    func startAccessing() {
        guard let url = status.folderURL else { return }
        let success = url.startAccessingSecurityScopedResource()
        status.isConnected = success
        if !success {
            status.errorMessage = "Could not access the selected folder"
        }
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
        
        do {
            let values = try url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            status.freeSpace = values.volumeAvailableCapacityForImportantUsageKey.map { Int64($0) }
        } catch {
            status.freeSpace = nil
        }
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
        let success = url.startAccessingSecurityScopedResource()
        status.isConnected = success
        if !success {
            status.errorMessage = "Lost access to drive"
        }
        return success
    }
    
    func finishBackup() {
        status.folderURL?.stopAccessingSecurityScopedResource()
        updateFreeSpace()
    }
}