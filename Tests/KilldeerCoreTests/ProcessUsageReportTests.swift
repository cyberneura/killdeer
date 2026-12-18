import Darwin
import Foundation
import XCTest
@testable import KilldeerCore

final class ProcessUsageReportTests: XCTestCase {
    func testParseReadsPSLinesAndSkipsOnesThatDoNotRead() {
        let output = """
            1  13424   8:46.98
          422 104592 201:29.12
          bad  1888   0:05.91
          351  1888
          352   6224   0:11,72
        """

        let usage = ProcessUsageReport.parse(output)

        XCTAssertEqual(usage.keys.sorted(), [1, 422])
        XCTAssertEqual(usage[1], .init(cpuNanoseconds: 526_980_000_000, residentBytes: 13_424 * 1024))
        XCTAssertEqual(usage[422], .init(cpuNanoseconds: 12_089_120_000_000, residentBytes: 104_592 * 1024))
    }

    func testCPUTimeReadsEveryLayoutPSWrites() {
        XCTAssertEqual(ProcessUsageReport.cpuNanoseconds("0:00.01"), 10_000_000)
        XCTAssertEqual(ProcessUsageReport.cpuNanoseconds("201:29.12"), 12_089_120_000_000)
        XCTAssertEqual(ProcessUsageReport.cpuNanoseconds("02:03:04.05"), 7_384_050_000_000)
        XCTAssertEqual(ProcessUsageReport.cpuNanoseconds("1-02:03:04.05"), 93_784_050_000_000)
        XCTAssertEqual(ProcessUsageReport.cpuNanoseconds("5:07"), 307_000_000_000)
    }

    func testCPUTimeRejectsMalformedAndOutsizedFieldsWithoutTrapping() {
        for field in ["", "12", "1:2.30", "1:60.00", "1:02.3", "0:01,50", "+1:00.00", "1:02:03:04.00",
                      "9999999999:00.00", "999999999-999999999:59:59.99", "1-2:03.04"] {
            XCTAssertNil(ProcessUsageReport.cpuNanoseconds(Substring(field)), field)
        }
    }

    func testCommandOutputIsReturnedOnSuccess() {
        let output = ExternalCommand.output(of: "/bin/echo", arguments: ["hello"], timeout: 5)

        XCTAssertEqual(output.map { String(decoding: $0, as: UTF8.self) }, "hello\n")
    }

    func testDeadlineHoldsWhenADescendantKeepsThePipeOpen() {
        let started = Date()

        let output = ExternalCommand.output(of: "/bin/sh", arguments: ["-c", "sleep 5 & exit 0"], timeout: 0.3)

        XCTAssertNil(output)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }

    func testDeadlineHoldsWhenTheCommandOutlivesItsOutput() {
        let started = Date()

        let output = ExternalCommand.output(of: "/bin/sh", arguments: ["-c", "exec 1>&-; sleep 5"], timeout: 0.3)

        XCTAssertNil(output)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }

    func testReadingHeldUpTooLongHasNoTime() {
        let quick = ProcessEnumerator.readingTime(before: 10, after: 10.002)
        let heldUp = ProcessEnumerator.readingTime(before: 10, after: 11)

        XCTAssertEqual(quick, 10.001, accuracy: 0.000_001)
        XCTAssertEqual(heldUp, 0)
    }

    func testMachTicksBecomeNanoseconds() {
        let appleSilicon = ProcessEnumerator.nanoseconds(fromTicks: 84_409_838, numer: 125, denom: 3)
        let intel = ProcessEnumerator.nanoseconds(fromTicks: 84_409_838, numer: 1, denom: 1)
        let outsized = ProcessEnumerator.nanoseconds(fromTicks: .max, numer: 125, denom: 3)

        XCTAssertEqual(appleSilicon, 3_517_076_583)
        XCTAssertEqual(intel, 84_409_838)
        XCTAssertEqual(outsized, .max)
    }

    func testOwnCPUTimeMatchesWhatTheKernelChargesThisProcess() throws {
        func charged() -> UInt64 {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            func nanoseconds(_ time: timeval) -> UInt64 { UInt64(time.tv_sec) * 1_000_000_000 + UInt64(time.tv_usec) * 1_000 }
            return nanoseconds(usage.ru_utime) + nanoseconds(usage.ru_stime)
        }
        let enumerator = ProcessEnumerator()
        let before = charged()

        let snapshot = try XCTUnwrap(try enumerator.snapshots().first { $0.identity.pid == getpid() })

        let after = charged()
        // Compared with this process's own account rather than a busy child,
        // so a loaded machine cannot starve it. Mach ticks read as
        // nanoseconds would come out at a forty-first of this on Apple silicon.
        XCTAssertGreaterThan(before, 0)
        XCTAssertGreaterThanOrEqual(snapshot.totalCPUTimeNanoseconds, before * 9 / 10)
        XCTAssertLessThanOrEqual(snapshot.totalCPUTimeNanoseconds, after * 11 / 10 + 10_000_000)
    }

    func testZombieIsNotListedAndHasNoIdentity() throws {
        var pid: pid_t = 0
        let path = "/usr/bin/true"
        let argv: [UnsafeMutablePointer<CChar>?] = [strdup(path), nil]
        defer { argv.forEach { free($0) } }
        XCTAssertEqual(posix_spawn(&pid, path, nil, nil, argv, environ), 0)
        defer { var status: Int32 = 0; waitpid(pid, &status, 0) }
        let deadline = Date().addingTimeInterval(5)
        while ProcessLookup.kernelEntry(pid).map({ Int32($0.kp_proc.p_stat) != SZOMB }) ?? true, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        try XCTSkipUnless(ProcessLookup.kernelEntry(pid).map { Int32($0.kp_proc.p_stat) == SZOMB } ?? false,
                          "the child did not become a zombie")
        let enumerator = ProcessEnumerator()

        let snapshots = try enumerator.snapshots()

        XCTAssertFalse(snapshots.contains { $0.identity.pid == pid })
        XCTAssertNil(enumerator.identity(for: pid))
    }

    func testSignalPermissionFollowsTheKillRule() {
        let me: uid_t = 501

        let own = ProcessEnumerator.canSignal(targetRealUID: me, targetSavedUID: me,
                                              senderRealUID: me, senderEffectiveUID: me)
        let rootDaemon = ProcessEnumerator.canSignal(targetRealUID: 0, targetSavedUID: 0,
                                                     senderRealUID: me, senderEffectiveUID: me)
        let windowServer = ProcessEnumerator.canSignal(targetRealUID: 88, targetSavedUID: 88,
                                                       senderRealUID: me, senderEffectiveUID: me)
        // `sudo` or `top` started by the user: effective root, real user.
        let setuidTool = ProcessEnumerator.canSignal(targetRealUID: me, targetSavedUID: 0,
                                                     senderRealUID: me, senderEffectiveUID: me)
        let asRoot = ProcessEnumerator.canSignal(targetRealUID: 88, targetSavedUID: 88,
                                                 senderRealUID: 0, senderEffectiveUID: 0)

        XCTAssertTrue(own)
        XCTAssertFalse(rootDaemon)
        XCTAssertFalse(windowServer)
        XCTAssertTrue(setuidTool)
        XCTAssertTrue(asRoot)
    }

    func testSnapshotsIncludeAnotherUsersProcessThroughPS() throws {
        try XCTSkipIf(geteuid() == 0, "root reads every process without ps")
        let enumerator = ProcessEnumerator()

        let snapshots = try enumerator.snapshots()

        let launchd = try XCTUnwrap(snapshots.first { $0.identity.pid == 1 })
        XCTAssertEqual(launchd.userID, 0)
        XCTAssertTrue(launchd.isReadThroughPS)
        XCTAssertFalse(launchd.canTerminate)
        XCTAssertEqual(launchd.executablePath, "/sbin/launchd")
        XCTAssertGreaterThan(launchd.totalCPUTimeNanoseconds, 0)
        XCTAssertGreaterThan(launchd.residentMemoryBytes, 0)
        XCTAssertEqual(enumerator.identity(for: 1), launchd.identity)
        XCTAssertFalse(snapshots.contains { $0.identity.pid == 0 })
    }

    func testPIDZeroHasNoIdentityAndIsNeverSignalled() {
        let enumerator = ProcessEnumerator()
        let group = ProcessIdentity(pid: 0, startTime: Date(timeIntervalSince1970: 0))

        let identity = enumerator.identity(for: 0)

        XCTAssertNil(identity)
        XCTAssertThrowsError(try ProcessTerminator(gracePeriod: 0).terminate(group)) { error in
            guard case KilldeerError.signalFailed(0, SIGTERM, EINVAL) = error else {
                return XCTFail("unexpected \(error)")
            }
        }
    }

    func testIdentityMatchesForOwnProcess() throws {
        let enumerator = ProcessEnumerator()
        let pid = getpid()

        let snapshot = try XCTUnwrap(try enumerator.snapshots().first { $0.identity.pid == pid })

        XCTAssertFalse(snapshot.isReadThroughPS)
        XCTAssertTrue(snapshot.canTerminate)
        XCTAssertEqual(enumerator.identity(for: pid), snapshot.identity)
    }
}

final class UserNamesTests: XCTestCase {
    func testNamesAreKnownOnlyOnceResolved() {
        let names = UserNames()
        let me = getuid()

        let before = names.cachedName(for: me)
        names.resolve([me])
        let after = names.cachedName(for: me)

        XCTAssertNil(before)
        XCTAssertEqual(after, NSUserName())
        XCTAssertEqual(names.displayName(for: 4_000_000_000), "4000000000")
    }
}

final class UserNamesSequenceTests: XCTestCase {
    func testASequenceThatReadsTheCacheDoesNotDeadlock() {
        let names = UserNames()
        let uids = AnySequence<uid_t> { () -> AnyIterator<uid_t> in
            _ = names.cachedName(for: 0)
            return AnyIterator([getuid()].makeIterator())
        }

        names.resolve(uids)

        XCTAssertEqual(names.cachedName(for: getuid()), NSUserName())
    }

    func testAnUnknownUserShowsAsANumberAndIsAskedAgainOnlyLater() {
        let names = UserNames(retryDelay: 300)
        let unknown: uid_t = 3_999_999_999

        names.resolve([unknown])
        let first = names.cachedName(for: unknown)
        let later = UserNames(retryDelay: 0)
        later.resolve([unknown])

        XCTAssertNil(first)
        XCTAssertEqual(names.displayName(for: unknown), "3999999999")
        XCTAssertNil(later.cachedName(for: unknown))
    }

    func testBackgroundResolutionFillsTheCache() {
        let names = UserNames()
        let me = getuid()

        names.resolveInBackground([me])

        let deadline = Date().addingTimeInterval(5)
        while names.cachedName(for: me) == nil, Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertEqual(names.cachedName(for: me), NSUserName())
    }
}
