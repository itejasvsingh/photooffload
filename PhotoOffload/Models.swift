import Foundation
import Photos

// MARK: - Ledger

struct LedgerEntry: Codable, Hashable {
    let originalFilename: String
    let creationDateMs: Int64
    let fileSize: Int64
    let localIdentifier: String
    let backedUpAt: Date
    let folderName: String
    let fileNumber: Int
    
    var key: String {
        BackupNaming.ledgerKey(originalFilename: originalFilename, creationDateMs: creationDateMs)
    }
}

// MARK: - Results

struct FailedItem: Identifiable {
    let id: String
    let name: String
    let reason: String
}

struct BackupResult {
    let totalItems: Int
    let copied: Int
    let skipped: Int
    let failed: [FailedItem]
    let bytesCopied: Int64
}

struct DriveStatus {
    var folderURL: URL?
    var freeSpace: Int64?
    var isConnected: Bool = false
    var errorMessage: String?
}

struct AssetGroup {
    let date: Date
    let folderName: String
    var assets: [PHAsset]
}

enum BackupError: LocalizedError {
    case driveNotConnected
    case permissionDenied
    case assetNotFound
    case writeFailed(String)
    case verificationFailed
    case noSpace
    
    var errorDescription: String? {
        switch self {
        case .driveNotConnected: return "External drive not connected"
        case .permissionDenied: return "Permission denied accessing photos"
        case .assetNotFound: return "Original file not found in library"
        case .writeFailed(let msg): return "Write failed: \(msg)"
        case .verificationFailed: return "File verification failed"
        case .noSpace: return "Not enough free space on the drive"
        }
    }
}

@MainActor
final class AppSettings: ObservableObject {
    private enum Keys {
        static let deleteAfterBackup = "PhotoOffload.deleteAfterBackup"
        static let includeEditedVersions = "PhotoOffload.includeEditedVersions"
        static let manualSelectionMode = "PhotoOffload.manualSelectionMode"
    }

    @Published var deleteAfterBackup: Bool {
        didSet { UserDefaults.standard.set(deleteAfterBackup, forKey: Keys.deleteAfterBackup) }
    }

    @Published var includeEditedVersions: Bool {
        didSet { UserDefaults.standard.set(includeEditedVersions, forKey: Keys.includeEditedVersions) }
    }
    
    @Published var manualSelectionMode: Bool {
        didSet { UserDefaults.standard.set(manualSelectionMode, forKey: Keys.manualSelectionMode) }
    }

    init() {
        deleteAfterBackup = UserDefaults.standard.bool(forKey: Keys.deleteAfterBackup)
        includeEditedVersions = UserDefaults.standard.bool(forKey: Keys.includeEditedVersions)
        manualSelectionMode = UserDefaults.standard.bool(forKey: Keys.manualSelectionMode)
    }
}

// MARK: - Naming (pure functions, unit tested)

enum BackupNaming {
    static let monthNames = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    static let shortMonthNames = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]

    static func ledgerKey(originalFilename: String, creationDateMs: Int64) -> String {
        return originalFilename + "|" + String(creationDateMs)
    }

    static func creationMs(_ date: Date) -> Int64 {
        return Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    static func folderName(for date: Date, timeZone: TimeZone = .current) -> String {
        let c = components(date, timeZone)
        let year = c.year ?? 1970
        let month = c.month ?? 1
        return String(year) + "/" + monthNames[(month - 1)]
    }

    static func datePrefix(for date: Date, timeZone: TimeZone = .current) -> String {
        let c = components(date, timeZone)
        let day = c.day ?? 1
        let month = c.month ?? 1
        return String(format: "%02d%@", day, shortMonthNames[(month - 1)])
    }

    static func fileName(datePrefix: String, number: Int, suffix: String = "", ext: String) -> String {
        let base = datePrefix + " - " + String(format: "%03d", number) + suffix
        return ext.isEmpty ? base : base + "." + ext
    }

    static func existingNumber(inFileName name: String) -> Int? {
        let regex = try! NSRegularExpression(pattern: "^.* - (\\d{3,})(?:_edited)?\\.\\w+$")
        let range = NSRange(location: 0, length: name.utf16.count)
        if let match = regex.firstMatch(in: name, options: [], range: range),
           let range = Range(match.range(at: 1), in: name) {
            return Int(name[range])
        }
        return nil
    }

    private static func components(_ date: Date, _ timeZone: TimeZone) -> DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.dateComponents([.year, .month, .day], from: date)
    }
}

// MARK: - Ledger file format

enum LedgerCoding {
    static func line(for entry: LedgerEntry) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard var data = try? encoder.encode(entry) else { return nil }
        data.append(0x0A)
        return data
    }

    static func entries(from data: Data) -> [LedgerEntry] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return data.split(separator: 0x0A).compactMap { try? decoder.decode(LedgerEntry.self, from: Data($0)) }
    }
}

// MARK: - Photo library helpers

enum PhotoLibrary {
    static func fetchAllAssets() -> [PHAsset] {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        options.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d", PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        let result = PHAsset.fetchAssets(with: options)
        var assets: [PHAsset] = []
        assets.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in assets.append(asset) }
        return assets
    }

    static func creationDate(of asset: PHAsset) -> Date {
        return asset.creationDate ?? Date(timeIntervalSince1970: 0)
    }

    static func primaryResource(of asset: PHAsset) -> PHAssetResource? {
        return PHAssetResource.assetResources(for: asset).first { $0.type == .photo || $0.type == .video }
    }
}

struct ScanResult {
    let pending: [PHAsset]
    let libraryCount: Int
}

struct BackupOutcome {
    let entry: LedgerEntry
    let bytes: Int64
}

struct FailedItem: Identifiable {
    let id: String
    let name: String
    let reason: String
}
