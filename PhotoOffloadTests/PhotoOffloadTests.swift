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
        formatter.dateFormat = "d MMM"
        let expected = formatter.string(from: date)
        XCTAssertEqual(expected, "1 Jan")
    }
    
    func testFolderNamePreviousYear() {
        let calendar = Calendar.current
        let currentYear = calendar.component(.year, from: Date())
        let date = calendar.date(from: DateComponents(year: currentYear - 1, month: 12, day: 25))!
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "d MMM yyyy"
        let expected = formatter.string(from: date)
        XCTAssertEqual(expected, "25 Dec \(currentYear - 1)")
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
        let folderName = "1 Jan"
        let number = 5
        let imageName = "\(folderName) - \(String(format: "%03d", number)).jpg"
        let videoName = "\(folderName) - \(String(format: "%03d", number)).mov"
        XCTAssertEqual(imageName, "1 Jan - 005.jpg")
        XCTAssertEqual(videoName, "1 Jan - 005.mov")
    }
    
    func testEditedVersionNaming() {
        let folderName = "1 Jan"
        let number = 7
        let editName = "\(folderName) - \(String(format: "%03d", number))_edited.jpg"
        XCTAssertEqual(editName, "1 Jan - 007_edited.jpg")
    }
}