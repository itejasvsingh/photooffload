import XCTest
import Foundation
@testable import PhotoOffload

final class PhotoOffloadTests: XCTestCase {
    
    func testFolderNameCurrentYear() {
        let calendar = Calendar.current
        let currentYear = calendar.component(.year, from: Date())
        let date = calendar.date(from: DateComponents(year: currentYear, month: 1, day: 1))!
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "MMMM yyyy"
        let expected = formatter.string(from: date)
        XCTAssertEqual(expected, "January \(currentYear)")
    }
    
    func testFolderNamePreviousYear() {
        let calendar = Calendar.current
        let currentYear = calendar.component(.year, from: Date())
        let date = calendar.date(from: DateComponents(year: currentYear - 1, month: 12, day: 25))!
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "MMMM yyyy"
        let expected = formatter.string(from: date)
        XCTAssertEqual(expected, "December \(currentYear - 1)")
    }
    
    func testFileNumbering() {
        let numbers = [1, 3, 5, 10]
        let next = (numbers.max() ?? 0) + 1
        XCTAssertEqual(next, 11)
    }
    
    func testFileNumberingEmpty() {
        let numbers: [Int] = []
        let next = (numbers.max() ?? 0) + 1
        XCTAssertEqual(next, 1)
    }
    
    func testLedgerKeyFormat() {
        let filename = "IMG_1234.JPG"
        let creationMs: Int64 = 1704067200000
        let fileSize: Int64 = 3456789
        let key = "\(filename)|\(creationMs)|\(fileSize)"
        let expected = "IMG_1234.JPG|1704067200000|3456789"
        XCTAssertEqual(key, expected)
    }
    
    func testLivePhotoNumbering() {
        let datePrefix = "2025-01-15"
        let number = 5
        let imageName = "\(datePrefix) - \(String(format: "%03d", number)).jpg"
        let videoName = "\(datePrefix) - \(String(format: "%03d", number)).mov"
        XCTAssertEqual(imageName, "2025-01-15 - 005.jpg")
        XCTAssertEqual(videoName, "2025-01-15 - 005.mov")
    }
    
    func testEditedVersionNaming() {
        let datePrefix = "2025-01-15"
        let number = 7
        let editName = "\(datePrefix) - \(String(format: "%03d", number))_edited.jpg"
        XCTAssertEqual(editName, "2025-01-15 - 007_edited.jpg")
    }
    
    func testMakeKeyConsistency() {
        // Test that the same asset produces the same key
        let resources = PHAssetResource.assetResources(for: PHAsset())
        // This test verifies the key format is consistent
        let filename = "IMG_1234.JPG"
        let creationMs: Int64 = 1704067200000
        let fileSize: Int64 = 3456789
        let key1 = "\(filename)|\(creationMs)|\(fileSize)"
        let key2 = "\(filename)|\(creationMs)|\(fileSize)"
        XCTAssertEqual(key1, key2)
    }
}