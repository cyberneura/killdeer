import Darwin
import XCTest
@testable import KilldeerCore

final class BuildDateTests: XCTestCase {
    func testBuildLinePadsDateAndTimeAndOmitsSeconds() {
        var local = tm()
        local.tm_year = 126
        local.tm_mon = 0
        local.tm_mday = 3
        local.tm_hour = 9
        local.tm_min = 4
        local.tm_sec = 59

        XCTAssertEqual(BuildDate.line(local, zone: "JST"), "(2026-01-03 09:04 JST)")
    }

    func testLocalBuildLineEndsInAZoneName() throws {
        let line = try XCTUnwrap(BuildDate.localText(epochSeconds: 1_800_000_000))
        XCTAssertNotNil(line.range(of: #"^\(\d{4}-\d{2}-\d{2} \d{2}:\d{2} \S+\)$"#, options: .regularExpression))
    }
}
