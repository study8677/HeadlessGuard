import Foundation
import XCTest
@testable import HeadlessGuardKit

final class ProcessSnapshotTests: XCTestCase {
    private let parser = ProcessSnapshotParser()
    private let row = " 501 42 1 42 S+ 123.5 4096 02-08:02:06 /Example App --flag  value"

    func testCompleteRowPreservesCommandAndUnits() throws {
        let process = try XCTUnwrap(parser.parseLine(row))
        XCTAssertEqual(process.commandLine, "/Example App --flag  value")
        XCTAssertEqual(process.cpuPercent, 123.5)
        XCTAssertEqual(process.residentBytes, 4_194_304)
        XCTAssertEqual(process.elapsedSeconds, 201_726)
        XCTAssertEqual(try parser.completeSnapshot(row + "\n"), [process])
    }

    func testRejectsPartialAndAmbiguousSnapshots() {
        for output in ["", row + "\ninvalid", row + "\n" + row] {
            XCTAssertThrowsError(try parser.completeSnapshot(output))
        }
        XCTAssertEqual(parser.parse("bad\n" + row).count, 1)
    }

    func testBadFieldsDoNotTrapOrBecomeZeroAge() {
        for age in ["1::3", "aa:11", "01:60", "0-24:00:00", "1-2-3", "\(Int.max)-00:00:00"] {
            XCTAssertNil(parser.parseLine(row.replacingOccurrences(of: "02-08:02:06", with: age)), age)
        }
        for (field, replacement) in [("4096", "\(UInt64.max)"), ("123.5", "nan"), ("123.5", "inf"),
                                     ("123.5", "-1"), ("501", "-1"), ("42", "2147483648")] {
            XCTAssertNil(parser.parseLine(row.replacingOccurrences(of: field, with: replacement)))
        }
        XCTAssertEqual(ProcessSnapshotParser.parseElapsed("00:00"), 0)
        XCTAssertEqual(ProcessSnapshotParser.parseElapsed("99:59"), 5999)
        XCTAssertEqual(ProcessSnapshotParser.parseElapsed("1-23:59:59"), 172799)
    }

    func testFormattingBoundaries() {
        XCTAssertEqual(GuardFormatting.duration(59), "59s")
        XCTAssertEqual(GuardFormatting.duration(60), "1m")
        XCTAssertEqual(GuardFormatting.duration(3600), "1h 0m")
        XCTAssertEqual(GuardFormatting.duration(86400), "1d 0h")
        XCTAssertEqual(GuardFormatting.addingBytes(.max, 1), .max)
        XCTAssertFalse(GuardFormatting.bytes(.max).isEmpty)
    }
}
