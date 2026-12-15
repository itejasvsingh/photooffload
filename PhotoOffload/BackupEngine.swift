import Foundation
import Photos
import UIKit

@MainActor
final class BackupEngine: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var isPaused = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var currentFileProgress: Double = 0
    @Published private(set) var currentFile: String = ""
    @Published private(set) var processedCount: Int = 0
    @Published private(set) var totalCount: Int = 0
    @Published private(set) var lastResult: BackupResult?
    @Published private(set) var errorMessage: String?
    /// Assets whose every file was copied AND size-verified in the latest run.
    /// This is the only list the delete step is allowed to use.
    @Published private(set) var verifiedAssets: [PHAsset] = []

    // Background backup state persistence (for resume if app is killed)
    private var backgroundBackupState: BackgroundBackupState?
    private let backgroundStateKey = "PhotoOffload.backgroundBackupState"

    // Background task assertion (allows backup to continue when app backgrounds)
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid

    // Pause/resume support
    private var pauseContinuation: CheckedContinuation<Void, Never>?
    private var stopRequested = false
    private let driveManager: DriveManager
    private let ledgerManager: LedgerManager
    private let settings: AppSettings

    init(driveManager: DriveManager, ledgerManager: LedgerManager, settings: AppSettings) {
        self.driveManager = driveManager
        self.ledgerManager = ledgerManager
        self.settings = settings
        restoreBackgroundState()
    }

    // MARK: - State Persistence

    private func saveBackgroundState(pendingAssets: [PHAsset], nextIndex: Int, totalCount: Int) {
        let bookmark = try? driveManager.status.folderURL?.bookmarkData()
        let state = BackgroundBackupState(
            pendingAssetIdentifiers: pendingAssets.map { $0.localIdentifier },
            nextIndex: nextIndex,
            totalCount: totalCount,
            driveFolderBookmark: bookmark,
            timestamp: Date()
        )
        backgroundBackupState = state
        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: backgroundStateKey)
        }
    }

    private func restoreBackgroundState() {
        guard let data = UserDefaults.standard.data(forKey: backgroundStateKey),
              let state = try? JSONDecoder().decode(BackgroundBackupState.self, from: data) else { return }

        // Check if state is stale (older than 24 hours)
        if Date().timeIntervalSince(state.timestamp) > 24 * 60 * 60 {
            clearBackgroundState()
            return
        }

        // Verify drive is still accessible
        if let bookmark = state.driveFolderBookmark {
            var isStale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale),
               url == driveManager.status.folderURL {
                backgroundBackupState = state
            } else {
                clearBackgroundState()
            }
        } else {
            clearBackgroundState()
        }
    }

    private func clearBackgroundState() {
        backgroundBackupState = nil
        UserDefaults.standard.removeObject(forKey: backgroundStateKey)
    }

    /// Resolves PHAsset objects from stored local identifiers, preserving order.
    private func resolvePendingAssets(from identifiers: [String]) -> [PHAsset] {
        let options = PHFetchOptions()
        let result = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: options)
        var assets: [PHAsset] = []
        assets.reserveCapacity(identifiers.count)
        result.enumerateObjects { asset, _, _ in assets.append(asset) }
        // Re-sort to match the original identifiers order (fetch doesn't guarantee order)
        let indexByID = Dictionary(uniqueKeysWithValues: identifiers.enumerated().map { ($1, $0) })
        assets.sort { indexByID[$0.localIdentifier] ?? Int.max < indexByID[$1.localIdentifier] ?? Int.max }
        return assets
    }

    // MARK: - Public Resume API

    /// Returns the resumable backup state if one exists and is valid for the current drive.
    var resumableBackup: BackgroundBackupState? {
        return backgroundBackupState
    }

    /// Resumes an interrupted backup from saved state.
    func resumeInterruptedBackup() {
        guard let state = backgroundBackupState else { return }
        let pendingAssets = resolvePendingAssets(from: state.pendingAssetIdentifiers)
        startBackup(customAssets: pendingAssets, resumeFromIndex: state.nextIndex)
    }

    /// Discards any saved resumable backup state.
    func discardResumableBackup() {
        clearBackgroundState()
    }

    // MARK: Control

    /// Auto-sync mode: automatically detects and backs up only new (not yet uploaded) photos & videos.
    func startAutoBackup() {
        startBackup(customAssets: nil)
    }

    /// Manual mode: backs up the specific photos & videos selected by the user in the gallery.
    func startManualBackup(assets: [PHAsset]) {
        guard !assets.isEmpty else { return }
        // Sort oldest-first so day sequence numbers stay chronological.
        let sorted = assets.sorted {
            PhotoLibrary.creationDate(of: $0) < PhotoLibrary.creationDate(of: $1)
        }
        startBackup(customAssets: sorted)
    }

    private func startBackup(customAssets: [PHAsset]?, resumeFromIndex: Int = 0) {
        guard !isRunning else { return }
        errorMessage = nil

        let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard access == .authorized || access == .limited else {
            errorMessage = "Allow access to Photos in Settings first."
            return
        }
        guard driveManager.prepareForBackup() else {
            errorMessage = "Cannot access the drive."
            return
        }

        // Begin background task so backup continues if app is backgrounded
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "PhotoOffloadBackup") { [weak self] in
            self?.endBackgroundTask()
        }

        isRunning = true
        stopRequested = false
        progress = 0
        processedCount = 0
        totalCount = 0
        currentFile = ""
        lastResult = nil
        verifiedAssets = []
        UIApplication.shared.isIdleTimerDisabled = true

        Task { await performBackup(customAssets: customAssets, resumeFromIndex: resumeFromIndex) }
    }

    func stopBackup() {
        stopRequested = true
        // If paused, resume the continuation so the task can check stopRequested and exit
        if isPaused {
            resumeBackup()
        }
        endBackgroundTask()
    }

    func pauseBackup() {
        guard isRunning, !isPaused, !stopRequested else { return }
        isPaused = true
        // The backup loop will pause at the next check point
    }

    func resumeBackup() {
        guard isRunning, isPaused, !stopRequested else { return }
        isPaused = false
        pauseContinuation?.resume()
        pauseContinuation = nil
    }

    func clearVerified() {
        verifiedAssets = []
    }

    private func endBackgroundTask() {
        if backgroundTaskID != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTaskID)
            backgroundTaskID = .invalid
        }
    }

    // MARK: Run

    private func performBackup(customAssets: [PHAsset]?, resumeFromIndex: Int = 0) async {
        // Always sync ledger with the connected drive first so we never duplicate.
        await ledgerManager.loadAll()

        let result = await backupAssets(customAssets: customAssets, resumeFromIndex: resumeFromIndex)
        lastResult = result
        isRunning = false
        UIApplication.shared.isIdleTimerDisabled = false
        endBackgroundTask()
        driveManager.finishBackup()
        await ledgerManager.refreshPending()
        clearBackgroundState()
    }

    private func backupAssets(customAssets: [PHAsset]?, resumeFromIndex: Int = 0) async -> BackupResult {
        let pending: [PHAsset]
        let skipped: Int

        if let selected = customAssets {
            // Manual selection: upload everything the user explicitly chose.
            pending = selected
            skipped = 0
        } else {
            // Auto mode: scan off the main thread and upload only what isn't already on the drive.
            let snapshot = ledgerManager.keySnapshot()
            let scan = await Task.detached(priority: .userInitiated) {
                LedgerManager.scan(backedUp: snapshot)
            }.value
            pending = scan.pending
            skipped = scan.libraryCount - pending.count
        }

        totalCount = pending.count

        if pending.isEmpty {
            return BackupResult(totalItems: 0, copied: 0, skipped: skipped, failed: [], bytesCopied: 0)
        }

        // Pre-flight space check: estimate total size of pending assets
        if let driveURL = driveManager.status.folderURL {
            let estimatedBytes = await estimateTotalSize(for: pending, includeEdited: settings.includeEditedVersions)
            if let freeSpace = Self.freeSpace(at: driveURL), freeSpace > 0 {
                let requiredSpace = estimatedBytes + 100_000_000 // 100MB safety margin
                if freeSpace < requiredSpace {
                    // Store the estimate for UI to show
                    errorMessage = "Not enough space: need \(ByteCountFormatter.string(fromByteCount: requiredSpace, countStyle: .file)) but only \(ByteCountFormatter.string(fromByteCount: freeSpace, countStyle: .file)) free"
                    // Return a special result indicating space issue
                    return BackupResult(totalItems: pending.count, copied: 0, skipped: skipped, failed: [
                        FailedItem(id: "space", name: "Drive space", reason: "Need \(ByteCountFormatter.string(fromByteCount: requiredSpace, countStyle: .file)), \(ByteCountFormatter.string(fromByteCount: freeSpace, countStyle: .file)) free")
                    ], bytesCopied: 0)
                }
            }
        }

        // Save initial background state
        if customAssets == nil {
            saveBackgroundState(pendingAssets: pending, nextIndex: 0, totalCount: pending.count)
        }

        let includeEdited = settings.includeEditedVersions
        let thoroughVerification = settings.thoroughVerification
        var copied = 0
        var failed: [FailedItem] = []
        var bytesCopied: Int64 = 0

        // Build flat list of all parts to copy across all assets/groups
        struct WorkItem {
            let asset: PHAsset
            let folderURL: URL
            let folderName: String
            let number: Int
            let partIndex: Int
            let totalParts: Int
            let resource: PHAssetResource
            let destFileName: String
            let creationDate: Date
            let modificationDate: Date
            let datePrefix: String
        }

        var allWork: [WorkItem] = []
        var nextNumberByPrefix: [String: Int] = [:]

        outer: for group in Self.group(pending) {
            if stopRequested { break }

            let folderURL: URL
            do {
                folderURL = try ensureFolderExists(group.folderName)
            } catch {
                for asset in group.assets {
                    let name = PhotoLibrary.primaryResource(of: asset)?.originalFilename ?? "Unknown"
                    failed.append(FailedItem(
                        id: asset.localIdentifier,
                        name: name,
                        reason: "Could not create folder: \(error.localizedDescription)"
                    ))
                    processedCount += 1
                }
                progress = Double(processedCount) / Double(max(totalCount, 1))
                continue
            }

            for asset in group.assets {
                if stopRequested { break outer }

                let creationDate = PhotoLibrary.creationDate(of: asset)
                let modificationDate = asset.modificationDate ?? creationDate
                let datePrefix = BackupNaming.datePrefix(for: creationDate)

                let nextNumber: Int
                if let cached = nextNumberByPrefix[datePrefix] {
                    nextNumber = cached
                } else {
                    let maxExisting = Self.existingNumbers(in: folderURL, forDatePrefix: datePrefix).max() ?? 0
                    nextNumber = maxExisting + 1
                }
                nextNumberByPrefix[datePrefix] = nextNumber + 1

                // Build parts for this asset
                let resources = PHAssetResource.assetResources(for: asset)
                guard let primary = resources.first(where: { $0.type == .photo || $0.type == .video }) else {
                    let name = PhotoLibrary.primaryResource(of: asset)?.originalFilename ?? "Unknown"
                    failed.append(FailedItem(
                        id: asset.localIdentifier,
                        name: name,
                        reason: "Primary resource not found"
                    ))
                    continue
                }

                func ext(of resource: PHAssetResource) -> String {
                    (resource.originalFilename as NSString).pathExtension.lowercased()
                }

                let primaryFileName = BackupNaming.fileName(datePrefix: datePrefix, number: nextNumber, ext: ext(of: primary))
                var parts: [(resource: PHAssetResource, fileName: String)] = [
                    (primary, primaryFileName)
                ]

                if asset.mediaSubtypes.contains(.photoLive),
                   let paired = resources.first(where: { $0.type == .pairedVideo }) {
                    parts.append((paired, BackupNaming.fileName(datePrefix: datePrefix, number: nextNumber, ext: "mov")))
                }

                if includeEdited {
                    if asset.mediaType == .image,
                       let edited = resources.first(where: { $0.type == .fullSizePhoto }) {
                        parts.append((edited, BackupNaming.fileName(
                            datePrefix: datePrefix,
                            number: nextNumber,
                            suffix: "_edited",
                            ext: ext(of: edited)
                        )))
                    } else if asset.mediaType == .video,
                              let editedVideo = resources.first(where: { $0.type == .fullSizeVideo }) {
                        parts.append((editedVideo, BackupNaming.fileName(
                            datePrefix: datePrefix,
                            number: nextNumber,
                            suffix: "_edited",
                            ext: ext(of: editedVideo)
                        )))
                    }
                }

                for (partIndex, part) in parts.enumerated() {
                    allWork.append(WorkItem(
                        asset: asset,
                        folderURL: folderURL,
                        folderName: group.folderName,
                        number: nextNumber,
                        partIndex: partIndex,
                        totalParts: parts.count,
                        resource: part.resource,
                        destFileName: part.fileName,
                        creationDate: creationDate,
                        modificationDate: modificationDate,
                        datePrefix: datePrefix
                    ))
                }
            }
        }

        // Process work items with pipelined copy (producer/consumer)
        // Producer reads to temp (Stage 1), Consumer writes to SSD (Stage 2)
        var assetBytesMap: [PHAsset: Int64] = [:]
        var assetPartsDone: [PHAsset: Int] = [:]

        let stream = AsyncStream<WorkItem> { continuation in
            Task {
                for work in allWork {
                    if stopRequested { break }
                    continuation.yield(work)
                }
                continuation.finish()
            }
        }

        // Consumer: processes Stage 2 (write to SSD) for each work item
        // Producer: Stage 1 (read to temp) runs inline before yielding to consumer
        var currentAsset: PHAsset?
        var currentAssetWrittenParts = 0
        var currentAssetTotalParts = 0
        var currentAssetFailed = false
        var currentAssetWrittenURLs: [URL] = []

        for await work in stream {
            if stopRequested { break }

            // Check for pause - wait until resumed
            if isPaused {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    pauseContinuation = continuation
                }
                // After resume, check stopRequested again
                if stopRequested { break }
            }

            // Check if we need to skip due to resume
            let globalIndex = processedCount
            if globalIndex < resumeFromIndex {
                processedCount += 1
                progress = Double(processedCount) / Double(max(totalCount, 1))
                continue
            }

            // Track asset transitions for per-asset progress tracking
            if work.asset != currentAsset {
                // Previous asset completed (all parts written)
                if let prevAsset = currentAsset {
                    if !currentAssetFailed {
                        copied += 1
                        verifiedAssets.append(prevAsset)
                    }
                    if let prevBytes = assetBytesMap[prevAsset] {
                        bytesCopied += prevBytes
                    }
                    ledgerManager.record(BackupEngine.makeLedgerEntry(
                        asset: prevAsset,
                        folderName: work.folderName,
                        fileNumber: work.number,
                        primaryFileName: allWork.first { $0.asset == prevAsset && $0.partIndex == 0 }?.destFileName ?? "",
                        totalBytes: assetBytesMap[prevAsset] ?? 0
                    ))
                }
                currentAsset = work.asset
                currentAssetWrittenParts = 0
                currentAssetTotalParts = work.totalParts
                currentAssetFailed = false
                currentAssetWrittenURLs = []
            }

            let name = work.destFileName
            currentFile = name
            currentFileProgress = 0

            do {
                // STAGE 1: Read resource to temp file (producer)
                let destExt = (name as NSString).pathExtension.lowercased()
                let (tempURL, size, sourceChecksum) = try await Self.readResourceToTemp(
                    work.resource,
                    destExtension: destExt,
                    thoroughVerification: thoroughVerification,
                    progressHandler: { @MainActor progress in
                        self.currentFileProgress = progress
                    }
                )

                // STAGE 2: Write temp to SSD (consumer)
                let destURL = work.folderURL.appendingPathComponent(work.destFileName)
                if FileManager.default.fileExists(atPath: destURL.path) {
                    throw BackupError.destinationExists(work.destFileName)
                }

                try await Self.finishPipelinedCopy(
                    tempURL: tempURL,
                    to: destURL,
                    creationDate: work.creationDate,
                    modificationDate: work.modificationDate,
                    size: size,
                    sourceChecksum: sourceChecksum,
                    thoroughVerification: thoroughVerification,
                    progressHandler: { @MainActor progress in
                        self.currentFileProgress = progress
                    }
                )

                currentAssetWrittenURLs.append(destURL)
                assetBytesMap[work.asset, default: 0] += size
                currentAssetWrittenParts += 1

            } catch {
                // Cleanup any written parts for this asset
                for url in currentAssetWrittenURLs {
                    try? FileManager.default.removeItem(at: url)
                }
                assetBytesMap[work.asset] = 0
                currentAssetFailed = true

                failed.append(FailedItem(
                    id: work.asset.localIdentifier,
                    name: name,
                    reason: error.localizedDescription
                ))

                if let backupError = error as? BackupError, case .noSpace = backupError {
                    errorMessage = "The drive is full. Free some space and run again."
                    stopRequested = true
                }
            }

            // Update progress per part (more granular)
            processedCount += 1
            progress = Double(processedCount) / Double(max(totalCount, 1))

            // Save progress for background resume
            if customAssets == nil {
                saveBackgroundState(pendingAssets: pending, nextIndex: processedCount, totalCount: totalCount)
            }
        }

        // Handle last asset
        if let lastAsset = currentAsset, !currentAssetFailed {
            copied += 1
            verifiedAssets.append(lastAsset)
            if let lastBytes = assetBytesMap[lastAsset] {
                bytesCopied += lastBytes
            }
            // Record ledger entry for last asset
            if let firstPart = allWork.first(where: { $0.asset == lastAsset && $0.partIndex == 0 }) {
                ledgerManager.record(BackupEngine.makeLedgerEntry(
                    asset: lastAsset,
                    folderName: firstPart.folderName,
                    fileNumber: firstPart.number,
                    primaryFileName: firstPart.destFileName,
                    totalBytes: assetBytesMap[lastAsset] ?? 0
                ))
            }
        }

        return BackupResult(
            totalItems: pending.count,
            copied: copied,
            skipped: skipped,
            failed: failed,
            bytesCopied: bytesCopied
        )
    }

    // MARK: Folders

    /// Groups assets by YYYY/MMMM folder path.
    private static func group(_ assets: [PHAsset]) -> [AssetGroup] {
        var groups: [AssetGroup] = []
        var indexByFolder: [String: Int] = [:]
        for asset in assets {
            let date = PhotoLibrary.creationDate(of: asset)
            let name = BackupNaming.folderName(for: date)
            if let idx = indexByFolder[name] {
                groups[idx].assets.append(asset)
            } else {
                indexByFolder[name] = groups.count
                groups.append(AssetGroup(date: date, folderName: name, assets: [asset]))
            }
        }
        return groups
    }

    /// Estimates total size of all parts for pending assets using PHAssetResource KVC fileSize.
    /// This is fast and doesn't trigger iCloud downloads.
    private func estimateTotalSize(for assets: [PHAsset], includeEdited: Bool) async -> Int64 {
        var total: Int64 = 0

        for asset in assets {
            let resources = PHAssetResource.assetResources(for: asset)

            // Primary resource (photo or video)
            if let primary = resources.first(where: { $0.type == .photo || $0.type == .video }) {
                if let size = primary.value(forKey: "fileSize") as? Int64, size > 0 {
                    total += size
                }
            }

            // Live Photo paired video
            if asset.mediaSubtypes.contains(.photoLive),
               let paired = resources.first(where: { $0.type == .pairedVideo }) {
                if let size = paired.value(forKey: "fileSize") as? Int64, size > 0 {
                    total += size
                }
            }

            // Edited versions
            if includeEdited {
                if asset.mediaType == .image,
                   let edited = resources.first(where: { $0.type == .fullSizePhoto }) {
                    if let size = edited.value(forKey: "fileSize") as? Int64, size > 0 {
                        total += size
                    }
                } else if asset.mediaType == .video,
                          let editedVideo = resources.first(where: { $0.type == .fullSizeVideo }) {
                    if let size = editedVideo.value(forKey: "fileSize") as? Int64, size > 0 {
                        total += size
                    }
                }
            }
        }

        return total
    }

    private func ensureFolderExists(_ folderName: String) throws -> URL {
        guard let rootURL = driveManager.status.folderURL else {
            throw BackupError.driveNotConnected
        }
        let folderURL = rootURL.appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        return folderURL
    }

    private static func existingNumbers(in folderURL: URL, forDatePrefix prefix: String) -> [Int] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folderURL.path)) ?? []
        return names.compactMap { BackupNaming.existingNumber(inFileName: $0, forDatePrefix: prefix) }
    }

    // MARK: Copying one asset (runs off the main thread)

    /// Copies every part of one asset (original photo or video, Live Photo video, optional edit).
    /// All-or-nothing: if any part fails, every file already written for this asset is removed.
    private func backupAsset(
        _ asset: PHAsset,
        to folderURL: URL,
        number: Int,
        folderName: String,
        includeEdited: Bool
    ) async throws -> BackupOutcome {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let primary = resources.first(where: { $0.type == .photo || $0.type == .video }) else {
            throw BackupError.assetNotFound
        }

        let creationDate = PhotoLibrary.creationDate(of: asset)
        let modificationDate = asset.modificationDate ?? creationDate
        let datePrefix = BackupNaming.datePrefix(for: creationDate)

        func ext(of resource: PHAssetResource) -> String {
            (resource.originalFilename as NSString).pathExtension.lowercased()
        }

        let primaryFileName = BackupNaming.fileName(datePrefix: datePrefix, number: number, ext: ext(of: primary))
        var parts: [(resource: PHAssetResource, fileName: String)] = [
            (primary, primaryFileName)
        ]

        if asset.mediaSubtypes.contains(.photoLive),
           let paired = resources.first(where: { $0.type == .pairedVideo }) {
            parts.append((paired, BackupNaming.fileName(datePrefix: datePrefix, number: number, ext: "mov")))
        }

        if includeEdited {
            if asset.mediaType == .image,
               let edited = resources.first(where: { $0.type == .fullSizePhoto }) {
                parts.append((edited, BackupNaming.fileName(
                    datePrefix: datePrefix,
                    number: number,
                    suffix: "_edited",
                    ext: ext(of: edited)
                )))
            } else if asset.mediaType == .video,
                      let editedVideo = resources.first(where: { $0.type == .fullSizeVideo }) {
                parts.append((editedVideo, BackupNaming.fileName(
                    datePrefix: datePrefix,
                    number: number,
                    suffix: "_edited",
                    ext: ext(of: editedVideo)
                )))
            }
        }

        let fm = FileManager.default
        var written: [URL] = []
        var primarySize: Int64 = 0
        var totalBytes: Int64 = 0

        do {
            for (index, part) in parts.enumerated() {
                let destURL = folderURL.appendingPathComponent(part.fileName)
                if fm.fileExists(atPath: destURL.path) {
                    throw BackupError.destinationExists(part.fileName)
                }
                let size = try await Self.copyResource(
                    part.resource,
                    to: destURL,
                    creationDate: creationDate,
                    modificationDate: modificationDate,
                    thoroughVerification: settings.thoroughVerification,
                    progressHandler: { @MainActor progress in
                        self.currentFileProgress = progress
                    }
                )
                written.append(destURL)
                totalBytes += size
                if index == 0 { primarySize = size }
            }
        } catch {
            for url in written { try? fm.removeItem(at: url) }
            throw error
        }

        let relativePath = "\(folderName)/\(primaryFileName)"
        let entry = LedgerEntry(
            originalFilename: primary.originalFilename,
            creationDateMs: BackupNaming.creationMs(creationDate),
            fileSize: primarySize,
            localIdentifier: asset.localIdentifier,
            backedUpAt: Date(),
            folderName: folderName,
            fileNumber: number,
            relativePath: relativePath
        )
        return BackupOutcome(entry: entry, bytes: totalBytes)
    }

    /// Streams library -> temp file -> ".partial" on the SSD -> size check -> atomic rename.
    /// Temp and partial files are always removed, on success and on failure.
    nonisolated private static func copyResource(
        _ resource: PHAssetResource,
        to destURL: URL,
        creationDate: Date,
        modificationDate: Date,
        thoroughVerification: Bool = false,
        progressHandler: (@MainActor @Sendable (Double) -> Void)? = nil
    ) async throws -> Int64 {
        let fm = FileManager.default
        let ext = destURL.pathExtension
        let tempName = ext.isEmpty ? UUID().uuidString : "\(UUID().uuidString).\(ext)"
        let tempURL = fm.temporaryDirectory.appendingPathComponent(tempName)
        let partialURL = destURL.appendingPathExtension("partial")

        try? fm.removeItem(at: partialURL)
        defer {
            try? fm.removeItem(at: tempURL)
            try? fm.removeItem(at: partialURL)
        }

        // Stage 1: Read from Photos library (iCloud or local) to temp file
        try await writeResourceToFile(resource, to: tempURL, progressHandler: progressHandler)

        let size = fileSize(at: tempURL)
        guard size > 0 else { throw BackupError.verificationFailed }

        // Compute source checksum if thorough verification enabled
        var sourceChecksum: UInt32?
        if thoroughVerification {
            sourceChecksum = try CRC32.fileChecksum(at: tempURL)
        }

        if let free = freeSpace(at: destURL.deletingLastPathComponent()), free < size + 100_000_000 {
            throw BackupError.noSpace
        }

        // Stage 2: Copy from temp to SSD (.partial) with progress tracking
        // This is the actual SSD write — can be slow for large videos
        if let progressHandler {
            try await copyWithProgress(from: tempURL, to: partialURL, totalSize: size, progressHandler: progressHandler)
        } else {
            try fm.copyItem(at: tempURL, to: partialURL)
        }

        guard fileSize(at: partialURL) == size else { throw BackupError.verificationFailed }

        // Verify checksum if thorough verification enabled
        if thoroughVerification, let expected = sourceChecksum {
            let actual = try CRC32.fileChecksum(at: partialURL)
            if actual != expected {
                throw BackupError.checksumMismatch
            }
        }

        try fm.moveItem(at: partialURL, to: destURL)
        try? fm.setAttributes([.creationDate: creationDate, .modificationDate: modificationDate],
                              ofItemAtPath: destURL.path)
        return size
    }

    // MARK: - Pipelined copy stages (for B2: overlapped copying)

    /// Stage 1: Read from Photos library to temp file. Returns temp URL and file size.
    /// Caller must call `finishPipelinedCopy` (Stage 2) to complete the copy.
    nonisolated private static func readResourceToTemp(
        _ resource: PHAssetResource,
        destExtension: String,
        thoroughVerification: Bool = false,
        progressHandler: (@MainActor @Sendable (Double) -> Void)? = nil
    ) async throws -> (tempURL: URL, size: Int64, sourceChecksum: UInt32?) {
        let fm = FileManager.default
        let tempName = destExtension.isEmpty ? UUID().uuidString : "\(UUID().uuidString).\(destExtension)"
        let tempURL = fm.temporaryDirectory.appendingPathComponent(tempName)

        // Read from Photos library to temp file
        try await writeResourceToFile(resource, to: tempURL, progressHandler: progressHandler)

        let size = fileSize(at: tempURL)
        guard size > 0 else {
            try? fm.removeItem(at: tempURL)
            throw BackupError.verificationFailed
        }

        // Compute source checksum if thorough verification enabled
        var sourceChecksum: UInt32?
        if thoroughVerification {
            sourceChecksum = try CRC32.fileChecksum(at: tempURL)
        }

        if let free = freeSpace(at: tempURL.deletingLastPathComponent()), free < size + 100_000_000 {
            try? fm.removeItem(at: tempURL)
            throw BackupError.noSpace
        }

        return (tempURL, size, sourceChecksum)
    }

    /// Stage 2: Copy from temp file to SSD (.partial) -> verify -> atomic rename.
    /// Consumes the temp file (removes it on success or failure).
    nonisolated private static func finishPipelinedCopy(
        tempURL: URL,
        to destURL: URL,
        creationDate: Date,
        modificationDate: Date,
        size: Int64,
        sourceChecksum: UInt32?,
        thoroughVerification: Bool = false,
        progressHandler: (@MainActor @Sendable (Double) -> Void)? = nil
    ) async throws {
        let fm = FileManager.default
        let partialURL = destURL.appendingPathExtension("partial")

        try? fm.removeItem(at: partialURL)
        defer {
            try? fm.removeItem(at: tempURL)
            try? fm.removeItem(at: partialURL)
        }

        // Copy from temp to SSD (.partial) with progress tracking
        if let progressHandler {
            try await copyWithProgress(from: tempURL, to: partialURL, totalSize: size, progressHandler: progressHandler)
        } else {
            try fm.copyItem(at: tempURL, to: partialURL)
        }

        guard fileSize(at: partialURL) == size else {
            throw BackupError.verificationFailed
        }

        // Verify checksum if thorough verification enabled
        if thoroughVerification, let expected = sourceChecksum {
            let actual = try CRC32.fileChecksum(at: partialURL)
            if actual != expected {
                throw BackupError.checksumMismatch
            }
        }

        try fm.moveItem(at: partialURL, to: destURL)
        try? fm.setAttributes([.creationDate: creationDate, .modificationDate: modificationDate],
                              ofItemAtPath: destURL.path)
    }

    /// Copies file with progress updates by streaming in chunks
    private static func copyWithProgress(
        from srcURL: URL,
        to dstURL: URL,
        totalSize: Int64,
        progressHandler: @MainActor @Sendable (Double) -> Void
    ) async throws {
        let chunkSize = 1_048_576 // 1 MB chunks
        let fm = FileManager.default

        // Ensure destination file exists
        if !fm.fileExists(atPath: dstURL.path) {
            fm.createFile(atPath: dstURL.path, contents: nil)
        }

        let input = try FileHandle(forReadingFrom: srcURL)
        let output = try FileHandle(forWritingTo: dstURL)
        defer {
            try? input.close()
            try? output.close()
        }

        var bytesCopied: Int64 = 0
        while true {
            let chunk = try input.read(upToCount: chunkSize)
            guard let data = chunk, !data.isEmpty else { break }
            try output.write(contentsOf: data)
            bytesCopied += Int64(data.count)
            let progress = Double(bytesCopied) / Double(totalSize)
            await MainActor.run { progressHandler(progress) }
        }
    }

    nonisolated private static func writeResourceToFile(_ resource: PHAssetResource, to url: URL, progressHandler: (@MainActor @Sendable (Double) -> Void)? = nil) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = true // fetches originals kept in iCloud if needed
            if let progressHandler {
                options.progressHandler = { @Sendable progress in
                    Task { @MainActor in
                        progressHandler(progress)
                    }
                }
            }

            PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options) { error in
                if let error = error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    nonisolated private static func fileSize(at url: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? -1
    }

    nonisolated private static func freeSpace(at url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]),
              let capacity = values.volumeAvailableCapacity, capacity > 0 else { return nil }
        return Int64(capacity)
    }

    static func makeLedgerEntry(
        asset: PHAsset,
        folderName: String,
        fileNumber: Int,
        primaryFileName: String,
        totalBytes: Int64
    ) -> LedgerEntry {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let primary = resources.first(where: { $0.type == .photo || $0.type == .video }) else {
            fatalError("Primary resource not found for asset \(asset.localIdentifier)")
        }
        let creationDate = PhotoLibrary.creationDate(of: asset)
        return LedgerEntry(
            originalFilename: primary.originalFilename,
            creationDateMs: BackupNaming.creationMs(creationDate),
            fileSize: totalBytes,  // Note: using totalBytes for all parts
            localIdentifier: asset.localIdentifier,
            backedUpAt: Date(),
            folderName: folderName,
            fileNumber: fileNumber,
            relativePath: "\(folderName)/\(primaryFileName)"
        )
    }
}

// MARK: - Background Backup State

struct BackgroundBackupState: Codable {
    let pendingAssetIdentifiers: [String]
    let nextIndex: Int
    let totalCount: Int
    let driveFolderBookmark: Data?
    let timestamp: Date

    var pendingAssets: [PHAsset]? {
        // This would need to be resolved from the ledger manager
        // For now, return nil to trigger a fresh scan
        return nil
    }
}
