import Foundation
import XCTest
@testable import KilldeerCore

final class ProcessListTests: XCTestCase {
    func testSearchMatchesNamePIDAndExecutablePath() {
        let process = finding(3124, parent: 1, name: "Screen Sharing",
                              path: "/Applications/Utilities/Screen Sharing.app").process

        XCTAssertTrue(ProcessList.matches(process, query: "screen sharing"))
        XCTAssertTrue(ProcessList.matches(process, query: "3124"))
        XCTAssertTrue(ProcessList.matches(process, query: "Utilities"))
        XCTAssertFalse(ProcessList.matches(process, query: "Chrome"))
    }

    func testTreePreservesSiblingOrderAndKeepsMissingParentsAsRoots() {
        let parent = finding(10, parent: 1)
        let childA = finding(11, parent: 10)
        let childB = finding(12, parent: 10)
        let grandchild = finding(13, parent: 12)
        let orphan = finding(20, parent: 99)

        let rows = ProcessList.tree([grandchild, childB, orphan, parent, childA])

        XCTAssertEqual(rows.map(\.finding.process.identity.pid), [20, 10, 12, 13, 11])
        XCTAssertEqual(rows.map(\.depth), [0, 0, 1, 2, 1])
        XCTAssertEqual(rows.map(\.hasChildren), [false, true, true, false, false])
    }

    func testSearchShowsAncestorsEvenWhenTheyAreCollapsed() {
        let parent = finding(10, parent: 1)
        let child = finding(11, parent: 10)
        let unrelated = finding(12, parent: 10)
        let match = finding(13, parent: 11)
        let findings = [parent, child, unrelated, match]

        let unfiltered = ProcessList.tree(findings, collapsed: [parent.process.identity])
        let filtered = ProcessList.tree(findings, matching: [match.process.identity],
                                        collapsed: [parent.process.identity])

        XCTAssertEqual(unfiltered.map(\.finding.process.identity.pid), [10])
        XCTAssertEqual(filtered.map(\.finding.process.identity.pid), [10, 11, 13])
        XCTAssertTrue(ProcessList.tree(findings, matching: []).isEmpty)
    }

    func testTreeDoesNotAttachToRecycledParentPIDOrLoopOnACycle() {
        let first = finding(10, parent: 11)
        let second = finding(11, parent: 10)
        let child = finding(12, parent: 14)
        let recycled = finding(14, parent: 1, startTime: 2)

        let rows = ProcessList.tree([first, second, child, recycled])

        XCTAssertEqual(rows.map(\.finding.process.identity.pid), [12, 14, 10, 11])
        XCTAssertEqual(rows.map(\.depth), [0, 0, 0, 1])
    }

    func testTreeKeepsDescendantWithCyclicBranchWhenItSortsFirst() {
        let first = finding(10, parent: 11)
        let second = finding(11, parent: 10)
        let child = finding(12, parent: 10)
        let findings = [child, first, second]

        let rows = ProcessList.tree(findings)
        let collapsed = ProcessList.tree(findings, collapsed: [first.process.identity])

        XCTAssertEqual(rows.map(\.finding.process.identity.pid), [10, 12, 11])
        XCTAssertEqual(rows.map(\.depth), [0, 1, 1])
        XCTAssertEqual(collapsed.map(\.finding.process.identity.pid), [10])
        XCTAssertEqual(ProcessList.tree([second, child, first]).map(\.finding.process.identity.pid), [10, 11, 12])
    }

    private func finding(
        _ pid: pid_t, parent: pid_t, name: String = "Process", path: String = "", startTime: TimeInterval = 1
    ) -> ProcessFinding {
        let identity = ProcessIdentity(pid: pid, startTime: Date(timeIntervalSince1970: startTime))
        let process = ProcessSnapshot(identity: identity, parentPID: parent, name: name,
                                      executablePath: path, arguments: [], totalCPUTimeNanoseconds: 0)
        return ProcessFinding(process: process, cpuPercent: 0, isOrphanChromeHelper: false, score: 0, reasons: [])
    }
}
