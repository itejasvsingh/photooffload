import XCTest
import Foundation
@testable import PhotoOffload

final class PhotoOffloadTests: XCTestCase {
    private let utc = TimeZone(secondsFromGMT: 0)!

    private func makeDate(year: Int, month: Int, day: Int) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = utc
        return cal.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    func testFolderNameYearAndMonth() {
        let dec2026 = makeDate(year: 2026, month: 12, day: 1)
        XCTAssertEqual(BackupNaming.folderName(for: dec2026, timeZone: utc), "2026/December")

        let jan2025 = makeDate(year: 2025, month: 1, day: 15)
        XCTAssertEqual(BackupNaming.folderName(for: jan2025, timeZone: utc), "2025/January")
    }

    func testDatePrefixDDMMM() {
        let dec1 = makeDate(year: 2026, month: 12, day: 1)
        XCTAssertEqual(BackupNaming.datePrefix(for: dec1, timeZone: utc), "01DEC")

        let jul24 = makeDate(year: 2026, month: 7, day: 24)
        XCTAssertEqual(BackupNaming.datePrefix(for: jul24, timeZone: utc), "24JUL")
    }

    func testFileNamingFirstAndSubsequentOnSameDay() {
        XCTAssertEqual(BackupNaming.fileName(datePrefix: "01DEC", number: 1, ext: "heic"), "01DEC.heic")
        XCTAssertEqual(BackupNaming.fileName(datePrefix: "01DEC", number: 2, ext: "mov"), "01DEC_02.mov")
        XCTAssertEqual(BackupNaming.fileName(datePrefix: "01DEC", number: 10, ext: "jpg"), "01DEC_10.jpg")
    }

    func testEditedAndLivePhotoNaming() {
        XCTAssertEqual(
            BackupNaming.fileName(datePrefix: "01DEC", number: 1, suffix: "_edited", ext: "heic"),
            "01DEC_edited.heic"
        )
        XCTAssertEqual(
            BackupNaming.fileName(datePrefix: "01DEC", number: 2, suffix: "_edited", ext: "mov"),
            "01DEC_02_edited.mov"
        )
    }

    func testExistingNumberParsing() {
        XCTAssertEqual(BackupNaming.existingNumber(inFileName: "01DEC.heic", forDatePrefix: "01DEC"), 1)
        XCTAssertEqual(BackupNaming.existingNumber(inFileName: "01DEC_edited.heic", forDatePrefix: "01DEC"), 1)
        XCTAssertEqual(BackupNaming.existingNumber(inFileName: "01DEC_02.mov", forDatePrefix: "01DEC"), 2)
        XCTAssertEqual(BackupNaming.existingNumber(inFileName: "01DEC_02_edited.heic", forDatePrefix: "01DEC"), 2)
        XCTAssertEqual(BackupNaming.existingNumber(inFileName: "01DEC - 005.jpg", forDatePrefix: "01DEC"), 5)
        XCTAssertNil(BackupNaming.existingNumber(inFileName: "02DEC.heic", forDatePrefix: "01DEC"))
    }

    func testLedgerKeyConsistency() {
        let key1 = BackupNaming.ledgerKey(originalFilename: "IMG_1234.HEIC", creationDateMs: 1704067200000, fileSize: 123456)
        let key2 = BackupNaming.ledgerKey(originalFilename: "IMG_1234.HEIC", creationDateMs: 1704067200000, fileSize: 123456)
        XCTAssertEqual(key1, key2)
        XCTAssertEqual(key1, "IMG_1234.HEIC|1704067200000|123456")
    }

    func testLedgerKeyDifferentFileSize() {
        let key1 = BackupNaming.ledgerKey(originalFilename: "IMG_1234.HEIC", creationDateMs: 1704067200000, fileSize: 1000)
        let key2 = BackupNaming.ledgerKey(originalFilename: "IMG_1234.HEIC", creationDateMs: 1704067200000, fileSize: 2000)
        XCTAssertNotEqual(key1, key2)
    }
}
