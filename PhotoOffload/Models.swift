import Foundation
import Photos

// MARK: - Ledger

struct LedgerEntry: Codable, Hashable, Identifiable {
    let originalFilename: String
    let creationDateMs: Int64
    let fileSize: Int64
    let localIdentifier: String
    let backedUpAt: Date
    let folderName: String
    let fileNumber: Int
    /// Relative path from the drive root (e.g. "2026/December/01DEC.heic").
    /// Optional so entries written by earlier versions still decode cleanly.
    let relativePath: String?

    var id: String { localIdentifier }

    init(
        originalFilename: String,
        creationDateMs: Int64,
        fileSize: Int64,
        localIdentifier: String,
        backedUpAt: Date,
        folderName: String,
        fileNumber: Int,
        relativePath: String? = nil
    ) {
        self.originalFilename = originalFilename
        self.creationDateMs = creationDateMs
        self.fileSize = fileSize
        self.localIdentifier = localIdentifier
        self.backedUpAt = backedUpAt
        self.folderName = folderName
        self.fileNumber = fileNumber
        self.relativePath = relativePath
    }

    var key: String {
        BackupNaming.ledgerKey(originalFilename: originalFilename, creationDateMs: creationDateMs, fileSize: fileSize)
    }
}

// MARK: - Results & Models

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

struct ScanResult {
    let allAssets: [PHAsset]
    let pending: [PHAsset]
    let uploaded: [PHAsset]
    let uploadedKeys: Set<String>

    var libraryCount: Int { allAssets.count }
    var pendingPhotosCount: Int { pending.filter { $0.mediaType == .image }.count }
    var pendingVideosCount: Int { pending.filter { $0.mediaType == .video }.count }
}

struct BackupOutcome {
    let entry: LedgerEntry
    let bytes: Int64
}

enum BackupError: LocalizedError {
    case driveNotConnected
    case permissionDenied
    case assetNotFound
    case writeFailed(String)
    case destinationExists(String)
    case verificationFailed
    case checksumMismatch
    case noSpace

    var errorDescription: String? {
        switch self {
        case .driveNotConnected: return "External drive not connected"
        case .permissionDenied: return "Permission denied accessing photos"
        case .assetNotFound: return "Original file not found in library"
        case .writeFailed(let msg): return "Write failed: \(msg)"
        case .destinationExists(let fileName): return "File already exists on drive: \(fileName)"
        case .verificationFailed: return "File verification failed"
        case .checksumMismatch: return "File checksum mismatch — data may be corrupted"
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
        static let manualSelectionMode = "PhotoOffload.manualSelectionMode"
        static let thoroughVerification = "PhotoOffload.thoroughVerification"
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

    @Published var thoroughVerification: Bool {
        didSet { UserDefaults.standard.set(thoroughVerification, forKey: Keys.thoroughVerification) }
    }

    init() {
        deleteAfterBackup = UserDefaults.standard.bool(forKey: Keys.deleteAfterBackup)
        includeEditedVersions = UserDefaults.standard.bool(forKey: Keys.includeEditedVersions)
        manualSelectionMode = UserDefaults.standard.bool(forKey: Keys.manualSelectionMode)
        thoroughVerification = UserDefaults.standard.bool(forKey: Keys.thoroughVerification)
    }
}

// MARK: - Naming (YYYY / Month / DDMMM)

enum BackupNaming {
    static let monthNames = [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December"
    ]
    static let shortMonthNames = [
        "JAN", "FEB", "MAR", "APR", "MAY", "JUN",
        "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"
    ]

    static func ledgerKey(originalFilename: String, creationDateMs: Int64, fileSize: Int64) -> String {
        return "\(originalFilename)|\(creationDateMs)|\(fileSize)"
    }

    static func creationMs(_ date: Date) -> Int64 {
        return Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    /// Two-level folder path: Year / Full Month Name (e.g. "2026/December")
    static func folderName(for date: Date, timeZone: TimeZone = .current) -> String {
        let c = components(date, timeZone)
        let year = c.year ?? 1970
        let month = max(1, min(12, c.month ?? 1))
        return "\(year)/\(monthNames[month - 1])"
    }

    /// File date stem in uppercase DDMMM format (e.g. "01DEC")
    static func datePrefix(for date: Date, timeZone: TimeZone = .current) -> String {
        let c = components(date, timeZone)
        let day = max(1, min(31, c.day ?? 1))
        let month = max(1, min(12, c.month ?? 1))
        return String(format: "%02d%@", day, shortMonthNames[month - 1])
    }

    /// Formats the filename using DDMMM rules:
    /// - 1st file on that day: `01DEC.heic` (or `01DEC_edited.heic`)
    /// - 2nd+ file on that day: `01DEC_02.heic`, `01DEC_03.mov` (prevents overwriting)
    static func fileName(datePrefix: String, number: Int, suffix: String = "", ext: String) -> String {
        let indexPart = number <= 1 ? "" : String(format: "_%02d", number)
        let base = "\(datePrefix)\(indexPart)\(suffix)"
        return ext.isEmpty ? base : "\(base).\(ext)"
    }

    /// Extracts the sequence number for a specific DDMMM prefix inside a month folder.
    /// Recognizes:
    /// - `01DEC.heic` / `01DEC_edited.heic` -> 1
    /// - `01DEC_02.mov` / `01DEC_02_edited.heic` -> 2
    /// - Legacy `01DEC - 003.heic` -> 3
    static func existingNumber(inFileName name: String, forDatePrefix prefix: String) -> Int? {
        let stem = (name as NSString).deletingPathExtension
        let cleaned = stem.hasSuffix("_edited")
            ? String(stem.dropLast("_edited".count))
            : stem

        let upperCleaned = cleaned.uppercased()
        let upperPrefix = prefix.uppercased()

        if upperCleaned == upperPrefix {
            return 1
        }
        if upperCleaned.hasPrefix(upperPrefix + "_") {
            let remainder = upperCleaned.dropFirst(upperPrefix.count + 1)
            if let num = Int(remainder), num >= 1 {
                return num
            }
        }
        if upperCleaned.hasPrefix(upperPrefix + " - ") {
            let remainder = upperCleaned.dropFirst(upperPrefix.count + 3)
            if let num = Int(remainder), num >= 1 {
                return num
            }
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
    /// Fetches both Photos and Videos sorted chronologically (oldest first for backup).
    static func fetchAllAssets(newestFirst: Bool = false) -> [PHAsset] {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: !newestFirst)]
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

    static func creationDate(of asset: PHAsset) -> Date {
        return asset.creationDate ?? Date(timeIntervalSince1970: 0)
    }

    static func primaryResource(of asset: PHAsset) -> PHAssetResource? {
        return PHAssetResource.assetResources(for: asset).first { $0.type == .photo || $0.type == .video }
    }
}

// MARK: - Checksum utility (CRC32 via zlib)

import zlib

/// Streaming CRC32 computation for file verification.
/// Uses zlib's crc32 which is fast and available in the iOS SDK.
struct CRC32 {
    private var value: UInt32 = 0

    mutating func update(with data: Data) {
        value = data.withUnsafeBytes { bytes in
            let ptr = bytes.bindMemory(to: UInt8.self).baseAddress
            return UInt32(crc32(uLong(value), ptr, uInt(data.count)))
        }
    }

    var checksum: UInt32 {
        return value
    }

    /// Convenience: compute CRC32 of an entire file in chunks.
    static func fileChecksum(at url: URL, chunkSize: Int = 1_048_576) throws -> UInt32 {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        var crc = CRC32()
        while true {
            let chunk = try handle.read(upToCount: chunkSize)
            guard let data = chunk, !data.isEmpty else { break }
            crc.update(with: data)
        }
        return crc.checksum
    }
}
