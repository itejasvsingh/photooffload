import Foundation
import Photos

@MainActor
final class LedgerManager: ObservableObject {
    @Published private(set) var entries: [LedgerEntry] = []
    @Published private(set) var isLoading = false
    
    private let localLedgerKey = "LocalPhotoOffloadLedger"
    private let driveManager: DriveManager
    
    init(driveManager: DriveManager) {
        self.driveManager = driveManager
        loadLocalLedger()
    }
    
    func loadAll() async {
        isLoading = true
        defer { isLoading = false }
        
        loadLocalLedger()
        await mergeDriveLedger()
    }
    
    private func loadLocalLedger() {
        guard let data = UserDefaults.standard.data(forKey: localLedgerKey) else { return }
        do {
            entries = try JSONDecoder().decode([LedgerEntry].self, from: data)
        } catch {
            entries = []
        }
    }
    
    private func mergeDriveLedger() async {
        guard let ledgerURL = driveManager.ledgerURL else { return }
        
        let success = driveManager.status.folderURL?.startAccessingSecurityScopedResource() ?? false
        defer { driveManager.status.folderURL?.stopAccessingSecurityScopedResource() }
        
        guard success, FileManager.default.fileExists(atPath: ledgerURL.path) else { return }
        
        do {
            let data = try Data(contentsOf: ledgerURL)
            let driveEntries = try JSONDecoder().decode([LedgerEntry].self, from: data)
            
            var merged = entries
            for entry in driveEntries {
                if !merged.contains(where: { $0.key == entry.key }) {
                    merged.append(entry)
                }
            }
            entries = merged
            saveLocalLedger()
        } catch {
            // Ignore drive ledger errors
        }
    }
    
    func addEntry(_ entry: LedgerEntry) {
        entries.append(entry)
        saveLocalLedger()
    }
    
    func addEntries(_ newEntries: [LedgerEntry]) {
        entries.append(contentsOf: newEntries)
        saveLocalLedger()
    }
    
    private func saveLocalLedger() {
        do {
            let data = try JSONEncoder().encode(entries)
            UserDefaults.standard.set(data, forKey: localLedgerKey)
        } catch {
            // Ignore save errors
        }
    }
    
    func saveToDrive() async {
        guard let ledgerURL = driveManager.ledgerURL else { return }
        
        let success = driveManager.status.folderURL?.startAccessingSecurityScopedResource() ?? false
        defer { driveManager.status.folderURL?.stopAccessingSecurityScopedResource() }
        
        guard success else { return }
        
        do {
            let data = try JSONEncoder().encode(entries)
            try data.write(to: ledgerURL, options: .atomic)
        } catch {
            // Ignore drive save errors
        }
    }
    
    func isBackedUp(localIdentifier: String) -> Bool {
        entries.contains { $0.localIdentifier == localIdentifier }
    }
    
    func isBackedUp(key: String) -> Bool {
        entries.contains { $0.key == key }
    }
    
    func getNewItemsCount(from assets: [PHAsset]) -> (count: Int, totalSize: Int64) {
        var count = 0
        var totalSize: Int64 = 0
        
        for asset in assets {
            let key = makeKey(for: asset)
            if !isBackedUp(key: key) {
                count += 1
                if let resource = PHAssetResource.assetResources(for: asset).first {
                    totalSize += resource.value(forKey: "fileSize") as? Int64 ?? 0
                }
            }
        }
        return (count, totalSize)
    }
    
    func makeKey(for asset: PHAsset) -> String {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let primaryResource = resources.first(where: { $0.type == .photo || $0.type == .video }) else {
            return ""
        }
        let originalFilename = primaryResource.originalFilename
        let creationDate = asset.creationDate ?? Date()
        let creationMs = Int64(creationDate.timeIntervalSince1970 * 1000)
        let fileSize = primaryResource.value(forKey: "fileSize") as? Int64 ?? 0
        
        return "\(originalFilename)|\(creationMs)|\(fileSize)"
    }
}