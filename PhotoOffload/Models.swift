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

@MainActor
final class AppSettings: ObservableObject {
    @Published var deleteAfterBackup: Bool = false
    @Published var includeEditedVersions: Bool = false
    
    private let defaultsKey = "PhotoOffloadAppSettings"
    
    init() {
        load()
    }
    
    func load() {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey) else { return }
        do {
            let decoded = try JSONDecoder().decode(SettingsData.self, from: data)
            deleteAfterBackup = decoded.deleteAfterBackup
            includeEditedVersions = decoded.includeEditedVersions
        } catch {
            // Ignore decode errors, use defaults
        }
    }
    
    func save() {
        let data = SettingsData(deleteAfterBackup: deleteAfterBackup, includeEditedVersions: includeEditedVersions)
        do {
            let encoded = try JSONEncoder().encode(data)
            UserDefaults.standard.set(encoded, forKey: defaultsKey)
        } catch {
            // Ignore save errors
        }
    }
    
    private struct SettingsData: Codable {
        let deleteAfterBackup: Bool
        let includeEditedVersions: Bool
    }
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