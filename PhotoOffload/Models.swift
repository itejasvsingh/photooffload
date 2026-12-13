import Foundation
import Photos

struct LedgerEntry: Codable, Hashable {
    let originalFilename: String
    let creationDateMs: Int64
    let fileSize: Int64
    let localIdentifier: String
    let backedUpAt: Date
    let folderName: String
    let fileNumber: Int
    
    var key: String {
        "\(originalFilename)|\(creationDateMs)|\(fileSize)"
    }
}

struct BackupResult {
    let totalItems: Int
    let copied: Int
    let skipped: Int
    let failed: [(asset: PHAsset, error: String)]
    let bytesCopied: Int64
}

struct DriveStatus {
    var folderURL: URL?
    var freeSpace: Int64?
    var isConnected: Bool = false
    var errorMessage: String?
}

struct AppSettings {
    var deleteAfterBackup: Bool = false
    var includeEditedVersions: Bool = false
}

struct AssetGroup {
    let date: Date
    let folderName: String
    let assets: [PHAsset]
}

enum BackupError: LocalizedError {
    case driveNotConnected
    case permissionDenied
    case assetNotFound
    case iCloudDownloadFailed
    case writeFailed(String)
    case verificationFailed
    case stopped
    
    var errorDescription: String? {
        switch self {
        case .driveNotConnected: return "External drive not connected"
        case .permissionDenied: return "Permission denied accessing photos"
        case .assetNotFound: return "Asset not found in library"
        case .iCloudDownloadFailed: return "Failed to download from iCloud"
        case .writeFailed(let msg): return "Write failed: \(msg)"
        case .verificationFailed: return "File verification failed"
        case .stopped: return "Backup stopped by user"
        }
    }
}