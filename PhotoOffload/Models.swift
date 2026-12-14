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

    /// The ONLY way a ledger key is built. Same function is used when scanning the
    /// library and when recording a finished copy, so the two always match.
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
    /// Items that still needed backup when the run started.
    let totalItems: Int
    let copied: Int
    /// Items already in the ledger (skipped).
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

// MARK: - Settings

@MainActor
final class AppSettings: ObservableObject {
    private enum Keys {
        static let deleteAfterBackup = "PhotoOffload.deleteAfterBackup"
        static let includeEditedVersions = "PhotoOffload.includeEditedVersions"
    }

    // didSet is not called while assigning inside init, so loading does not trigger a save.
    @Published var deleteAfterBackup: Bool {
        didSet { UserDefaults.standard.set(deleteAfterBackup, forKey: Keys.deleteAfterBackup) }
    }

    @Published var includeEditedVersions: Bool {
        didSet { UserDefaults.standard.set(includeEditedVersions, forKey: Keys.includeEditedVersions) }
    }

    init() {
        deleteAfterBackup = UserDefaults.standard.bool(forKey: Keys.deleteAfterBackup)
        includeEditedVersions = UserDefaults.standard.bool(forKey: Keys.includeEditedVersions)
    }
}

// MARK: - Naming (pure functions, unit tested)

enum BackupNaming {
    private static let monthNames = [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December"
    ]

    static func ledgerKey(originalFilename: String, creationDateMs: Int64) -> String {
        "\(originalFilename)|\(creationDateMs)"
    }

    static func creationMs(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    /// Monthly folder, e.g. "December 2026".
    static func folderName(for date: Date, timeZone: TimeZone = .current) -> String {
        let c = components(date, timeZone)
        return "\(monthNames[(c.month ?? 1) - 1]) \(c.year ?? 1970)"
    }

    /// File name prefix, e.g. "2026-12-14".
    static func datePrefix(for date: Date, timeZone: TimeZone = .current) -> String {
        let c = components(date, timeZone)
        return String(format: "%04d-%02d-%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }

    /// e.g. "2026-12-14 - 007.heic" or "2026-12-14 - 007_edited.jpg".
    static func fileName(datePrefix: String, number: Int, suffix: String = "", ext: String) -> String {
        let base = "\(datePrefix) - \(String(format: "%03d", number))\(suffix)"
        return ext.isEmpty ? base : "\(base).\(ext)"
    }

    /// Reads the running number back out of a file name we created. Supports 4+ digits.
    static func existingNumber(inFileName name: String) -> Int? {
        guard let match = name.firstMatch(of: #/^.* - (\d{3,})(?:_edited)?\.\w+$/#) else { return nil }
        return Int(match.output.1)
    }

    private static func components(_ date: Date, _ timeZone: TimeZone) -> DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.dateComponents([.year, .month, .day], from: date)
    }
}

// MARK: - Ledger file format (JSON Lines: one entry per line, append-only)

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
        options.predicate = NSPredicate(
            format: "mediaType == %d OR mediaType == %d",
            PHAssetMediaType.image.rawValue,
            PHAssetMediaType.video.rawValue
        )
        let result = PHAsset.fetchAssets(with: options)
        var assets: [PHAsset] = []
        assets.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in assets.append(asset) }
        return assets
    }

    /// Stable fallback so an asset with no date always gets the same key and folder.
    static func creationDate(of asset: PHAsset) -> Date {
        asset.creationDate ?? Date(timeIntervalSince1970: 0)
    }

    static func primaryResource(of asset: PHAsset) -> PHAssetResource? {
        PHAssetResource.assetResources(for: asset).first { $0.type == .photo || $0.type == .video }
    }
}

// MARK: - Ledger Manager Types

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
