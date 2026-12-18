import XCTest
@testable import KilldeerCore

final class KilldeerCoreTests: XCTestCase {
    func testHighCPUIsRunaway() {
        let process = snapshot(pid: 10, parent: 1, name: "worker", cpu: 900_000_000)
        let previous = snapshot(pid: 10, parent: 1, name: "worker", cpu: 0)
        let result = ProcessDetector().findings(previous: [previous], current: [process], elapsed: 1)
        XCTAssertTrue(result[0].isRunaway)
        XCTAssertEqual(result[0].cpuPercent, 90, accuracy: 0.01)
    }

    func testDisconnectedChromeHelperIsDetectedButNotRunawayWhenIdle() {
        let helper = snapshot(pid: 20, parent: 999, name: "Google Chrome Helper (Renderer)", cpu: 0)
        let result = ProcessDetector().findings(previous: [helper], current: [helper], elapsed: 1)
        XCTAssertTrue(result[0].isOrphanChromeHelper)
        XCTAssertFalse(result[0].isRunaway)
    }

    func testConnectedChromeHelperIsNotOrphan() {
        let browser = snapshot(pid: 30, parent: 1, name: "Google Chrome", cpu: 0, args: ["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"])
        let helper = snapshot(pid: 31, parent: 30, name: "Google Chrome Helper (Renderer)", cpu: 0, args: ["helper", "--type=renderer"])
        let result = ProcessDetector().findings(previous: [browser, helper], current: [browser, helper], elapsed: 1)
        XCTAssertFalse(result.first { $0.process.identity.pid == 31 }!.isOrphanChromeHelper)
    }

    func testCPUDividesByTheTimeBetweenTheProcesssOwnReadings() {
        let previous = snapshot(pid: 10, parent: 1, name: "worker", cpu: 0, sampledAt: 50)
        let process = snapshot(pid: 10, parent: 1, name: "worker", cpu: 1_000_000_000, sampledAt: 52)

        let result = ProcessDetector().findings(previous: [previous], current: [process], elapsed: 1)

        XCTAssertEqual(result[0].cpuPercent, 50, accuracy: 0.01)
        XCTAssertFalse(result[0].isRunaway)
    }

    func testReadingFromTheOtherSourceIsNoBaseline() {
        let precise = snapshot(pid: 10, parent: 1, name: "worker", cpu: 1_000_000_000)
        let other = snapshot(pid: 11, parent: 1, name: "daemon", cpu: 0, readThroughPS: true)
        let throughPS = snapshot(pid: 10, parent: 1, name: "worker", cpu: 4_000_000_000, readThroughPS: true)

        let result = ProcessDetector().findings(previous: [precise, other], current: [throughPS], elapsed: 1)

        XCTAssertEqual(result.map(\.process.identity.pid), [10])
        XCTAssertEqual(result[0].cpuPercent, 0)
    }

    func testAnotherUsersBusyProcessIsListedButNeverARunaway() {
        let previous = snapshot(pid: 422, parent: 1, name: "WindowServer", cpu: 0, readThroughPS: true)
        let process = snapshot(pid: 422, parent: 1, name: "WindowServer", cpu: 1_300_000_000, readThroughPS: true)

        let result = ProcessDetector().findings(previous: [previous], current: [process], elapsed: 1)

        XCTAssertEqual(result[0].cpuPercent, 130, accuracy: 0.01)
        XCTAssertFalse(result[0].isRunaway)
        XCTAssertTrue(result[0].reasons.isEmpty)
    }

    func testPSFiguresWithNoPSReadingInTheFirstSnapshotAreLeftOut() {
        let mine = snapshot(pid: 10, parent: 1, name: "worker", cpu: 0)
        let theirs = snapshot(pid: 422, parent: 1, name: "WindowServer", cpu: 5_000_000_000, readThroughPS: true)

        let failedFirst = ProcessDetector.measurable([mine, theirs], since: [mine])
        let bothRead = ProcessDetector.measurable([mine, theirs], since: [mine, theirs])

        XCTAssertEqual(failedFirst.map(\.identity.pid), [10])
        XCTAssertEqual(bothRead.map(\.identity.pid), [10, 422])
    }

    func testLoneSnapshotKeepsPSRowsForMembershipChecks() {
        let sudo = snapshot(pid: 120, parent: 110, name: "sudo", cpu: 0, readThroughPS: true)

        let result = ProcessDetector().findings(previous: [], current: [sudo], elapsed: 0)

        XCTAssertEqual(result.map(\.process.identity.pid), [120])
    }

    func testReadingWithNoTimeOnOneSideIsNotMeasured() {
        let timed = snapshot(pid: 12, parent: 1, name: "stalled", cpu: 0, sampledAt: 100)
        let stalled = snapshot(pid: 12, parent: 1, name: "stalled", cpu: 3_000_000_000, sampledAt: 0)

        let forward = ProcessDetector().findings(previous: [timed], current: [stalled], elapsed: 1)
        let backward = ProcessDetector().findings(previous: [stalled], current: [timed], elapsed: 1)

        XCTAssertEqual(forward.map(\.cpuPercent), [0])
        XCTAssertEqual(backward.map(\.cpuPercent), [0])
        XCTAssertFalse(forward[0].isRunaway)
    }

    func testReadingThatIsNotLaterIsNoBaseline() {
        let previous = snapshot(pid: 10, parent: 1, name: "worker", cpu: 0, sampledAt: 11)
        let process = snapshot(pid: 10, parent: 1, name: "worker", cpu: 1_000_000_000, sampledAt: 10)

        let result = ProcessDetector().findings(previous: [previous], current: [process], elapsed: 1)

        XCTAssertEqual(result[0].cpuPercent, 0)
    }

    func testAnotherUsersBrowserDoesNotKeepThisUsersHelperConnected() {
        let theirs = snapshot(pid: 43, parent: 1, name: "Google Chrome", cpu: 0, readThroughPS: true)
        let helper = snapshot(pid: 42, parent: 43, name: "Google Chrome Helper (Renderer)", cpu: 0,
                              args: ["helper", "--type=renderer"])

        let result = ProcessDetector().findings(previous: [theirs, helper], current: [theirs, helper], elapsed: 1)

        XCTAssertTrue(result.first { $0.process.identity.pid == 42 }!.isOrphanChromeHelper)
    }

    func testAnotherUsersChromeHelperIsNotCalledOrphaned() {
        let helper = snapshot(pid: 20, parent: 999, name: "Google Chrome Helper (Renderer)", cpu: 0, readThroughPS: true)

        let result = ProcessDetector().findings(previous: [helper], current: [helper], elapsed: 1)

        XCTAssertFalse(result[0].isOrphanChromeHelper)
    }

    private func snapshot(
        pid: pid_t, parent: pid_t, name: String, cpu: UInt64, args: [String] = [],
        readThroughPS: Bool = false, sampledAt: TimeInterval = 0
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(pid: pid, startTime: Date(timeIntervalSince1970: 100)),
            parentPID: parent, name: name, arguments: args, totalCPUTimeNanoseconds: cpu,
            canTerminate: !readThroughPS, isReadThroughPS: readThroughPS, sampledAt: sampledAt
        )
    }
}
