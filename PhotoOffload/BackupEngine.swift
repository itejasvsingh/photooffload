import Foundation
import Photos
import UniformTypeIdentifiers

@MainActor
final class BackupEngine: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var currentFile: String = ""
    @Published private(set) var processedCount: Int = 0
    @Published private(set) var totalCount: Int = 0
    @Published private(set) var lastResult: BackupResult?
    @Published private(set) var errorMessage: String?
    
    private var stopRequested = false
    private var copiedAssets: [PHAsset] = []
    private let driveManager: DriveManager
    private let ledgerManager: LedgerManager
    private let settings: AppSettings
    
    init(driveManager: DriveManager, ledgerManager: LedgerManager, settings: AppSettings) {
        self.driveManager = driveManager
        self.ledgerManager = ledgerManager
        self.settings = settings
    }
    
    func startBackup() {
        guard !isRunning else { return }
        guard driveManager.prepareForBackup() else {
            errorMessage = "Cannot access drive"
            return
        }
        
        // Check free space
        let pendingAssets = fetchAllAssets().filter { !ledgerManager.isBackedUp(key: makeKey(for: $0)) }
        let pendingSize = pendingAssets.compactMap { asset in
            PHAssetResource.assetResources(for: asset).first?.value(forKey: "fileSize") as? Int64
        }.reduce(0, +)
        
        if let freeSpace = driveManager.status.freeSpace, freeSpace < pendingSize {
            errorMessage = "Not enough free space on drive. Need \(ByteCountFormatter.string(fromByteCount: pendingSize, countStyle: .file)), have \(driveManager.formatFreeSpace())"
            return
        }
        
        isRunning = true
        stopRequested = false
        progress = 0
        processedCount = 0
        errorMessage = nil
        copiedAssets = []
        UIApplication.shared.isIdleTimerDisabled = true
        
        Task {
            await performBackup()
        }
    }
    
    func stopBackup() {
        stopRequested = true
    }
    
    var copiedAssetsForDeletion: [PHAsset] {
        copiedAssets
    }
    
    private func performBackup() async {
        do {
            let result = await backupAllAssets()
            await MainActor.run {
                self.lastResult = result
                self.isRunning = false
                self.driveManager.finishBackup()
                UIApplication.shared.isIdleTimerDisabled = false
            }
        } catch {
            await MainActor.run {
                self.errorMessage = error.localizedDescription
                self.isRunning = false
                self.driveManager.finishBackup()
                UIApplication.shared.isIdleTimerDisabled = false
            }
        }
    }
    
    private func backupAllAssets() async -> BackupResult {
        let allAssets = fetchAllAssets()
        totalCount = allAssets.count
        
        if totalCount == 0 {
            return BackupResult(totalItems: 0, copied: 0, skipped: 0, failed: [], bytesCopied: 0)
        }
        
        let groups = groupAssetsByDate(allAssets)
        var copied = 0
        var skipped = 0
        var failed: [(PHAsset, String)] = []
        var bytesCopied: Int64 = 0
        var newEntries: [LedgerEntry] = []
        var copiedAssets: [PHAsset] = []
        
        for group in groups {
            if stopRequested { break }
            
            // Try to create folder, if it fails record failure for this group and continue
            let folderURL: URL
            do {
                folderURL = try await ensureFolderExists(group.folderName)
            } catch {
                // Record failure for all assets in this group
                for asset in group.assets {
                    if ledgerManager.isBackedUp(key: makeKey(for: asset)) {
                        skipped += 1
                        continue
                    }
                    failed.append((asset, "Failed to create folder: \(error.localizedDescription)"))
                }
                continue
            }
            
            let existingNumbers = getExistingFileNumbers(in: folderURL)
            var nextNumber = (existingNumbers.max() ?? 0) + 1
            
            for asset in group.assets {
                if stopRequested { break }
                
                await MainActor.run {
                    self.currentFile = asset.value(forKey: "filename") as? String ?? "Unknown"
                    self.processedCount += 1
                    self.progress = Double(self.processedCount) / Double(self.totalCount)
                }
                
                let key = makeKey(for: asset)
                if ledgerManager.isBackedUp(key: key) {
                    skipped += 1
                    continue
                }
                
                do {
                    let (entry, size) = try await backupAsset(asset, to: folderURL, number: nextNumber, folderName: group.folderName)
                    newEntries.append(entry)
                    copiedAssets.append(asset)
                    bytesCopied += size
                    copied += 1
                    nextNumber += 1
                    
                    // Save ledger every 25 files
                    if newEntries.count % 25 == 0 {
                        ledgerManager.addEntries(newEntries)
                        newEntries.removeAll()
                        await ledgerManager.saveToDrive()
                    }
                } catch {
                    failed.append((asset, error.localizedDescription))
                }
            }
        }
        
        // Save remaining entries
        if !newEntries.isEmpty {
            ledgerManager.addEntries(newEntries)
            await ledgerManager.saveToDrive()
        }
        
        // Save final ledger to drive
        await ledgerManager.saveToDrive()
        
        // Store copied assets for potential deletion
        self.copiedAssets = copiedAssets
        
        return BackupResult(
            totalItems: totalCount,
            copied: copiedAssets.count,
            skipped: skipped,
            failed: failed,
            bytesCopied: bytesCopied
        )
    }

    private func fetchAllAssets() -> [PHAsset] {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        options.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d", PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        
        let fetchResult = PHAsset.fetchAssets(with: options)
        var assets: [PHAsset] = []
        fetchResult.enumerateObjects { asset, _, _ in
            assets.append(asset)
        }
        return assets
    }
    
    private func groupAssetsByDate(_ assets: [PHAsset]) -> [AssetGroup] {
        let calendar = Calendar.current
        var groups: [Date: [PHAsset]] = [:]
        
        for asset in assets {
            guard let date = asset.creationDate else { continue }
            let dayStart = calendar.startOfDay(for: date)
            groups[dayStart, default: []].append(asset)
        }
        
        return groups.map { date, assets in
            AssetGroup(
                date: date,
                folderName: folderName(for: date),
                assets: assets
            )
        }.sorted { $0.date < $1.date }
    }
    
    private func folderName(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "MMMM yyyy"
        return formatter.string(from: date)
    }
    
    private func ensureFolderExists(_ folderName: String) async throws -> URL {
        guard let rootURL = driveManager.status.folderURL else {
            throw BackupError.driveNotConnected
        }
        
        let folderURL = rootURL.appendingPathComponent(folderName, isDirectory: true)
        
        if !FileManager.default.fileExists(atPath: folderURL.path) {
            try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        }
        
        return folderURL
    }
    
    private func getExistingFileNumbers(in folderURL: URL) -> [Int] {
        do {
            let contents = try FileManager.default.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: nil)
            var numbers: [Int] = []
            
            for fileURL in contents {
                let filename = fileURL.lastPathComponent
                if let match = filename.firstMatch(of: #/^.* - (\d{3})\.\w+$/#) {
                    if let num = Int(match.output.1) {
                        numbers.append(num)
                    }
                }
            }
            return numbers
        } catch {
            return []
        }
    }
    
    private func makeKey(for asset: PHAsset) -> String {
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
    
    private func backupAsset(_ asset: PHAsset, to folderURL: URL, number: Int, folderName: String) async throws -> (LedgerEntry, Int64) {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let primaryResource = resources.first(where: { $0.type == .photo || $0.type == .video }) else {
            throw BackupError.assetNotFound
        }
        
        let originalFilename = primaryResource.originalFilename
        let fileExtension = (originalFilename as NSString).pathExtension.lowercased()
        let utType = UTType(filenameExtension: fileExtension) ?? .data
        let _ = utType.preferredMIMEType ?? "application/octet-stream"
        
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.timeZone = TimeZone.current
        dateFormatter.dateFormat = "yyyy-MM-dd"
        let datePrefix = dateFormatter.string(from: asset.creationDate ?? Date())
        
        let fileName = "\(datePrefix) - \(String(format: "%03d", number)).\(fileExtension)"
        let destURL = folderURL.appendingPathComponent(fileName)
        let partialURL = destURL.appendingPathExtension("partial")
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".\(fileExtension)")
        
        var totalSize: Int64 = 0
        let creationDate = asset.creationDate ?? Date()
        
        try await writeResourceToFile(primaryResource, to: tempURL)
        
        let attrs = try FileManager.default.attributesOfItem(atPath: tempURL.path)
        totalSize = attrs[.size] as? Int64 ?? 0
        
        try FileManager.default.copyItem(at: tempURL, to: partialURL)
        
        let partialAttrs = try FileManager.default.attributesOfItem(atPath: partialURL.path)
        let partialSize = partialAttrs[.size] as? Int64 ?? 0
        
        if partialSize != totalSize {
            try? FileManager.default.removeItem(at: partialURL)
            try? FileManager.default.removeItem(at: tempURL)
            throw BackupError.verificationFailed
        }
        
        try FileManager.default.moveItem(at: partialURL, to: destURL)
        
        try preserveDates(creationDate: creationDate, modificationDate: asset.modificationDate ?? creationDate, at: destURL)
        
        // Handle Live Photo paired video
        if asset.mediaSubtypes.contains(.photoLive) {
            if let videoResource = resources.first(where: { $0.type == .pairedVideo }) {
                let videoExtension = "mov"
                let videoFileName = "\(datePrefix) - \(String(format: "%03d", number)).\(videoExtension)"
                let videoDestURL = folderURL.appendingPathComponent(videoFileName)
                let videoPartialURL = videoDestURL.appendingPathExtension("partial")
                let videoTempURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".\(videoExtension)")
                
                try await writeResourceToFile(videoResource, to: videoTempURL)
                
                let videoAttrs = try FileManager.default.attributesOfItem(atPath: videoTempURL.path)
                let videoSize = videoAttrs[.size] as? Int64 ?? 0
                
                try FileManager.default.copyItem(at: videoTempURL, to: videoPartialURL)
                
                let videoPartialAttrs = try FileManager.default.attributesOfItem(atPath: videoPartialURL.path)
                let videoPartialSize = videoPartialAttrs[.size] as? Int64 ?? 0
                
                if videoPartialSize != videoSize {
                    try? FileManager.default.removeItem(at: videoPartialURL)
                    try? FileManager.default.removeItem(at: videoTempURL)
                    throw BackupError.verificationFailed
                }
                
                try FileManager.default.moveItem(at: videoPartialURL, to: videoDestURL)
                try preserveDates(creationDate: creationDate, modificationDate: asset.modificationDate ?? creationDate, at: videoDestURL)
            }
        }
        
        // Handle edited version
        if settings.includeEditedVersions, asset.mediaType == .image {
            if let editResource = resources.first(where: { $0.type == .fullSizePhoto }) {
                let editExtension = (editResource.originalFilename as NSString).pathExtension.lowercased()
                let editFileName = "\(datePrefix) - \(String(format: "%03d", number))_edited.\(editExtension)"
                let editDestURL = folderURL.appendingPathComponent(editFileName)
                let editPartialURL = editDestURL.appendingPathExtension("partial")
                let editTempURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".\(editExtension)")
                
                try await writeResourceToFile(editResource, to: editTempURL)
                
                let editAttrs = try FileManager.default.attributesOfItem(atPath: editTempURL.path)
                let editSize = editAttrs[.size] as? Int64 ?? 0
                
                try FileManager.default.copyItem(at: editTempURL, to: editPartialURL)
                
                let editPartialAttrs = try FileManager.default.attributesOfItem(atPath: editPartialURL.path)
                let editPartialSize = editPartialAttrs[.size] as? Int64 ?? 0
                
                if editPartialSize != editSize {
                    try? FileManager.default.removeItem(at: editPartialURL)
                    try? FileManager.default.removeItem(at: editTempURL)
                    throw BackupError.verificationFailed
                }
                
                try FileManager.default.moveItem(at: editPartialURL, to: editDestURL)
                try preserveDates(creationDate: creationDate, modificationDate: asset.modificationDate ?? creationDate, at: editDestURL)
            }
        }
        
        try? FileManager.default.removeItem(at: tempURL)
        
        let entry = LedgerEntry(
            originalFilename: originalFilename,
            creationDateMs: Int64(creationDate.timeIntervalSince1970 * 1000),
            fileSize: totalSize,
            localIdentifier: asset.localIdentifier,
            backedUpAt: Date(),
            folderName: folderName,
            fileNumber: number
        )
        
        return (entry, totalSize)
    }
    
    private func writeResourceToFile(_ resource: PHAssetResource, to url: URL) async throws {
        return try await withCheckedThrowingContinuation { continuation in
            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = true
            
            PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options) { error in
                if let error = error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }
    
    private func preserveDates(creationDate: Date, modificationDate: Date, at url: URL) throws {
        var attributes: [FileAttributeKey: Any] = [
            .creationDate: creationDate,
            .modificationDate: modificationDate
        ]
        
        try FileManager.default.setAttributes(attributes, ofItemAtPath: url.path)
    }
}
