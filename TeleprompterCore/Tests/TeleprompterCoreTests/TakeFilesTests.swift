import Foundation
import XCTest
@testable import TeleprompterCore

final class TakeFilesTests: XCTestCase {
    func testDayFolderIsTheLocalStartDate() throws {
        let hk = try XCTUnwrap(TimeZone(identifier: "Asia/Hong_Kong"))
        let iso = ISO8601DateFormatter()
        // 23:59 local on 7 Nov. A take started then stays in 07_11_2026 even if it runs past midnight.
        let late = try XCTUnwrap(iso.date(from: "2026-11-07T15:59:00Z"))
        XCTAssertEqual(TakeFiles.dayFolderName(for: late, timeZone: hk), "07_11_2026")
        let nextDay = try XCTUnwrap(iso.date(from: "2026-11-07T16:00:00Z"))
        XCTAssertEqual(TakeFiles.dayFolderName(for: nextDay, timeZone: hk), "08_11_2026")
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))
        XCTAssertEqual(TakeFiles.dayFolderName(for: late, timeZone: utc), "07_11_2026")
        let january = try XCTUnwrap(iso.date(from: "2027-01-03T12:00:00Z"))
        XCTAssertEqual(TakeFiles.dayFolderName(for: january, timeZone: utc), "03_01_2027")
    }

    func testNextTakeNumberIsOnePastTheHighest() {
        XCTAssertEqual(TakeFiles.nextTakeNumber(existing: []), 1)
        XCTAssertEqual(TakeFiles.nextTakeNumber(existing: ["take(1).mov", "take(1).json"]), 2)
        // A deleted take(2) is not reused.
        XCTAssertEqual(TakeFiles.nextTakeNumber(existing: ["take(1).mov", "take(3).json"]), 4)
        // A binned take(3) leaves take(1) and take(2), so the next take is take(3) again.
        XCTAssertEqual(TakeFiles.nextTakeNumber(existing: ["take(1).mov", "take(2).mov"]), 3)
        XCTAssertEqual(TakeFiles.nextTakeNumber(existing: [
            ".DS_Store", "notes.txt", "take().mov", "take(x).mov", "take(-2).mov", "take(0).mov", "Take(9).mov", "take(12)",
        ]), 13)
    }

    func testTakeNames() {
        XCTAssertEqual(TakeFiles.takeID(7), "take(7)")
        XCTAssertEqual(TakeFiles.movieName("take(7)"), "take(7).mov")
        XCTAssertEqual(TakeFiles.takeNumber(in: "take(42).mov"), 42)
        XCTAssertNil(TakeFiles.takeNumber(in: "take(4)2.mov"))
    }
}
