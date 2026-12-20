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
        // Arrange
        let helper = helper(pid: 20, parent: 999, app: Self.chrome, helperName: "Google Chrome Helper (Renderer)")

        // Act
        let result = ProcessDetector().findings(previous: [helper], current: [helper], elapsed: 1)

        // Assert
        XCTAssertTrue(result[0].isOrphanHelper)
        XCTAssertFalse(result[0].isRunaway)
        XCTAssertEqual(result[0].reasons, ["Google Chrome helper has no connected Google Chrome ancestor"])
    }

    func testConnectedChromeHelperIsNotOrphan() {
        // Arrange
        let browser = main(pid: 30, parent: 1, app: Self.chrome)
        let helper = helper(pid: 31, parent: 30, app: Self.chrome, helperName: "Google Chrome Helper (Renderer)")

        // Act
        let result = ProcessDetector().findings(previous: [browser, helper], current: [browser, helper], elapsed: 1)

        // Assert
        XCTAssertEqual(result.filter(\.isOrphanHelper).map(\.process.identity.pid), [])
    }

    func testChromeForTestingHelperUnderItsBrowserIsNotOrphan() {
        // Arrange
        let app = "/Users/u/Library/Caches/ms-playwright/chromium-1/chrome-mac/Google Chrome for Testing.app"
        let browser = main(pid: 30, parent: 1, app: app)
        let helper = helper(pid: 31, parent: 30, app: app, helperName: "Google Chrome for Testing Helper (Renderer)")

        // Act
        let result = ProcessDetector().findings(previous: [browser, helper], current: [browser, helper], elapsed: 1)

        // Assert
        XCTAssertEqual(result.filter(\.isOrphanHelper).map(\.process.identity.pid), [])
    }

    func testElectronHelperWhoseApplicationIsGoneIsOrphan() {
        // Arrange
        let editor = "/Applications/Visual Studio Code.app"
        let helper = helper(pid: 40, parent: 1, app: editor, helperName: "Code Helper (Renderer)")

        // Act
        let result = ProcessDetector().findings(previous: [helper], current: [helper], elapsed: 1)

        // Assert
        XCTAssertTrue(result[0].isOrphanHelper)
        XCTAssertEqual(result[0].reasons, ["Visual Studio Code helper has no connected Visual Studio Code ancestor"])
    }

    func testHelperStartedByAnotherHelperOfTheRunningApplicationIsNotOrphan() {
        // Arrange
        let editor = "/Applications/Visual Studio Code.app"
        let app = main(pid: 50, parent: 1, app: editor)
        let host = helper(pid: 51, parent: 50, app: editor, helperName: "Code Helper (Plugin)")
        let worker = helper(pid: 52, parent: 51, app: editor, helperName: "Code Helper")

        // Act
        let result = ProcessDetector().findings(previous: [app, host, worker], current: [app, host, worker], elapsed: 1)

        // Assert
        XCTAssertEqual(result.filter(\.isOrphanHelper).map(\.process.identity.pid), [])
    }

    func testHelperOfACrashedInstanceIsOrphanWhileAnotherInstanceRuns() {
        // Arrange
        let running = main(pid: 60, parent: 1, app: Self.chrome)
        let itsHelper = helper(pid: 61, parent: 60, app: Self.chrome, helperName: "Google Chrome Helper")
        let stray = helper(pid: 62, parent: 1, app: Self.chrome, helperName: "Google Chrome Helper (GPU)")
        let all = [running, itsHelper, stray]

        // Act
        let result = ProcessDetector().findings(previous: all, current: all, elapsed: 1)

        // Assert
        XCTAssertEqual(result.filter(\.isOrphanHelper).map(\.process.identity.pid), [62])
    }

    func testHelpersOfAGoneApplicationStayOrphanedUnderEachOther() {
        // Arrange
        let editor = "/Applications/Visual Studio Code.app"
        let host = helper(pid: 65, parent: 1, app: editor, helperName: "Code Helper (Plugin)")
        let worker = helper(pid: 66, parent: 65, app: editor, helperName: "Code Helper")

        // Act
        let result = ProcessDetector().findings(previous: [host, worker], current: [host, worker], elapsed: 1)

        // Assert
        XCTAssertEqual(result.filter(\.isOrphanHelper).map(\.process.identity.pid).sorted(), [65, 66])
    }

    func testApplicationStartedThroughASymlinkOrARelativePathKeepsItsHelpersConnected() {
        // Arrange
        let throughLink = snapshot(pid: 70, parent: 1, name: "Chromium", cpu: 0, path: "/opt/homebrew/bin/chromium", args: ["chromium"])
        let linkHelper = helper(pid: 71, parent: 70, app: "/opt/homebrew/Caskroom/chromium/Chromium.app", helperName: "Chromium Helper")
        let relative = snapshot(pid: 72, parent: 1, name: "Electron", cpu: 0,
                                path: "node_modules/electron/dist/Electron.app/Contents/MacOS/Electron", args: ["electron", "."])
        let relativeHelper = helper(pid: 73, parent: 72, app: "/Users/u/src/x/node_modules/electron/dist/Electron.app", helperName: "Electron Helper")
        let all = [throughLink, linkHelper, relative, relativeHelper]

        // Act
        let result = ProcessDetector().findings(previous: all, current: all, elapsed: 1)

        // Assert
        XCTAssertEqual(result.filter(\.isOrphanHelper).map(\.process.identity.pid), [])
    }

    func testParentWhoseArgumentsCouldNotBeReadKeepsAHelperConnected() {
        // Arrange
        let unreadable = snapshot(pid: 74, parent: 1, name: "Google Chrome", cpu: 0)
        let helper = helper(pid: 75, parent: 74, app: Self.chrome, helperName: "Google Chrome Helper")

        // Act
        let result = ProcessDetector().findings(previous: [unreadable, helper], current: [unreadable, helper], elapsed: 1)

        // Assert
        XCTAssertEqual(result.filter(\.isOrphanHelper).map(\.process.identity.pid), [])
    }

    func testLastTypeSwitchDecidesWhetherAProcessIsAHelper() {
        // Arrange
        let mainPath = Self.chrome + "/Contents/MacOS/Google Chrome"
        let browser = snapshot(pid: 76, parent: 1, name: "Google Chrome", cpu: 0, path: mainPath,
                               args: [mainPath, "--type=renderer", "--type="])
        let helper = helper(pid: 77, parent: 76, app: Self.chrome, helperName: "Google Chrome Helper")

        // Act
        let result = ProcessDetector().findings(previous: [browser, helper], current: [browser, helper], elapsed: 1)

        // Assert
        XCTAssertEqual(result.filter(\.isOrphanHelper).map(\.process.identity.pid), [])
    }

    func testTypeSwitchIsReadAsChromiumReadsIt() {
        // Arrange
        let forms: [[String]] = [
            ["x", "--", "--type=renderer"],
            ["x", "--type=renderer", "--type"],
            ["x", "--type=renderer", "-type="],
            ["x", "--type= "],
            ["x", "--type=renderer", "--type=gpu-process"],
            ["x", "-type=utility"],
            ["x", "--type=renderer", " --type="],
            ["x", " -- ", "--type=renderer"],
            ["x", "--type=\n"]
        ]

        // Act
        let types = forms.map { ProcessSnapshot.processType(in: $0) }

        // Assert
        XCTAssertEqual(types, [nil, "", "", "", "gpu-process", "utility", "", nil, ""])
    }

    func testApplicationsOwnExecutableIsNeverAHelper() {
        // Arrange
        let mainPath = "/Applications/Brave Browser.app/Contents/MacOS/Brave Browser"
        let browser = snapshot(pid: 78, parent: 1, name: "Brave Browser", cpu: 0, path: mainPath,
                               args: [mainPath, "--type=renderer"])
        let helper = helper(pid: 79, parent: 78, app: "/Applications/Brave Browser.app", helperName: "Brave Browser Helper")

        // Act
        let result = ProcessDetector().findings(previous: [browser, helper], current: [browser, helper], elapsed: 1)

        // Assert
        XCTAssertEqual(result.filter(\.isOrphanHelper).map(\.process.identity.pid), [])
    }

    func testApplicationsOwnExecutableStartedByARelativePathIsNeverAHelper() {
        // Arrange
        let relative = "Google Chrome.app/Contents/MacOS/Google Chrome"
        let browser = snapshot(pid: 100, parent: 1, name: "Google Chrome", cpu: 0, path: relative,
                               args: [relative, "--type=renderer"])
        let helper = helper(pid: 101, parent: 100, app: Self.chrome, helperName: "Google Chrome Helper")

        // Act
        let result = ProcessDetector().findings(previous: [browser, helper], current: [browser, helper], elapsed: 1)

        // Assert
        XCTAssertEqual(result.filter(\.isOrphanHelper).map(\.process.identity.pid), [])
    }

    func testOnlyANestedBundlesExecutableCanBeAHelper() {
        // Arrange
        let paths = [
            "/A.app/Contents/Frameworks/A Helper.app/Contents/MacOS/A Helper",
            "/A.app/Contents/MacOS/A",
            "/A.app/Contents/Resources/tool",
            "/A.app/Contents/Frameworks/A Helper.app/Contents/Resources/tool",
            "/usr/local/bin/tool",
            "A.app/Contents/Frameworks/A Helper.app/Contents/MacOS/A Helper",
            "/Users/u/telemetry.app/build/Telemetry.app/Contents/MacOS/Telemetry"
        ]

        // Act
        let nested = paths.map(ProcessSnapshot.isNestedBundleExecutable)

        // Assert
        XCTAssertEqual(nested, [true, false, false, false, false, false, false])
    }

    func testHelperIsJudgedByTheResolvedPathNotTheOneExecWasGiven() {
        // Arrange
        let resolved = "/Applications/Telemetry.app/Contents/MacOS/Telemetry"
        let tool = snapshot(pid: 110, parent: 1, name: "Telemetry", cpu: 0,
                            path: "/Applications/Telemetry.app/Contents/Frameworks/X.app/../../MacOS/Telemetry",
                            image: resolved, args: ["telemetry", "--type=json"])
        let child = snapshot(pid: 111, parent: 110, name: "Telemetry", cpu: 0,
                             path: "/Applications/Telemetry.app/Contents/./MacOS/Telemetry", image: resolved,
                             args: ["telemetry", "--type=json"])

        // Act
        let result = ProcessDetector().findings(previous: [tool, child], current: [tool, child], elapsed: 1)

        // Assert
        XCTAssertEqual(result.filter(\.isOrphanHelper).map(\.process.identity.pid), [])
    }

    func testHelperWhoseResolvedPathCouldNotBeReadIsNotCalledOrphaned() {
        // Arrange
        let path = Self.chrome + "/Contents/Frameworks/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"
        let helper = snapshot(pid: 112, parent: 1, name: "Google Chrome Helper", cpu: 0, path: path, image: "",
                              args: [path, "--type=renderer"])

        // Act
        let result = ProcessDetector().findings(previous: [helper], current: [helper], elapsed: 1)

        // Assert
        XCTAssertFalse(result[0].isOrphanHelper)
    }

    func testHelperBeyondTheWalksReachIsNotCalledOrphaned() {
        // Arrange
        let editor = "/Applications/Visual Studio Code.app"
        let app = main(pid: 100, parent: 1, app: editor)
        let chain = (101...133).map { helper(pid: pid_t($0), parent: pid_t($0 - 1), app: editor, helperName: "Code Helper") }
        let all = [app] + chain

        // Act
        let result = ProcessDetector().findings(previous: all, current: all, elapsed: 1)

        // Assert
        XCTAssertEqual(result.filter(\.isOrphanHelper).map(\.process.identity.pid), [])
    }

    func testHelpersWhoseParentsLoopAreNotCalledOrphaned() {
        // Arrange
        let editor = "/Applications/Visual Studio Code.app"
        let first = helper(pid: 140, parent: 141, app: editor, helperName: "Code Helper")
        let second = helper(pid: 141, parent: 140, app: editor, helperName: "Code Helper")

        // Act
        let result = ProcessDetector().findings(previous: [first, second], current: [first, second], elapsed: 1)

        // Assert
        XCTAssertEqual(result.filter(\.isOrphanHelper).map(\.process.identity.pid), [])
    }

    func testProcessesReParentedToLaunchdOnPurposeAreNotOrphans() {
        // Arrange
        let loginItem = snapshot(
            pid: 80, parent: 1, name: "Karabiner-Core-Service", cpu: 0,
            path: "/Applications/Karabiner-Elements.app/Contents/Helpers/Karabiner-Core-Service.app/Contents/MacOS/Karabiner-Core-Service"
        )
        let crashpadPath = Self.chrome + "/Contents/Frameworks/Google Chrome Framework.framework/Helpers/chrome_crashpad_handler"
        let crashpad = snapshot(
            pid: 81, parent: 1, name: "chrome_crashpad_handler", cpu: 0, path: crashpadPath,
            args: [crashpadPath, "--monitor-self-annotation=ptype=crashpad-handler", "--database=/tmp/Crashpad"]
        )
        let bareTool = snapshot(pid: 82, parent: 1, name: "tool", cpu: 0, path: "/usr/local/bin/tool", args: ["tool", "--type=json"])

        // Act
        let result = ProcessDetector().findings(previous: [loginItem, crashpad, bareTool], current: [loginItem, crashpad, bareTool], elapsed: 1)

        // Assert
        XCTAssertEqual(result.filter(\.isOrphanHelper).map(\.process.identity.pid), [])
    }

    func testEmptyTypeSwitchDoesNotMakeAHelper() {
        // Arrange
        let path = Self.chrome + "/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"
        let process = snapshot(pid: 90, parent: 1, name: "Google Chrome Helper", cpu: 0, path: path, args: [path, "--type="])

        // Act
        let result = ProcessDetector().findings(previous: [process], current: [process], elapsed: 1)

        // Assert
        XCTAssertFalse(result[0].isOrphanHelper)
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
        // Arrange
        let theirs = snapshot(pid: 43, parent: 1, name: "Google Chrome", cpu: 0,
                              path: Self.chrome + "/Contents/MacOS/Google Chrome", readThroughPS: true)
        let helper = helper(pid: 42, parent: 43, app: Self.chrome, helperName: "Google Chrome Helper (Renderer)")

        // Act
        let result = ProcessDetector().findings(previous: [theirs, helper], current: [theirs, helper], elapsed: 1)

        // Assert
        XCTAssertTrue(result.first { $0.process.identity.pid == 42 }!.isOrphanHelper)
    }

    func testAnotherUsersChromeHelperIsNotCalledOrphaned() {
        // Arrange
        let path = Self.chrome + "/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"
        let helper = snapshot(pid: 20, parent: 999, name: "Google Chrome Helper", cpu: 0, path: path, readThroughPS: true)

        // Act
        let result = ProcessDetector().findings(previous: [helper], current: [helper], elapsed: 1)

        // Assert
        XCTAssertFalse(result[0].isOrphanHelper)
    }

    func testOrphanScopeSelectsByApplication() {
        // Arrange
        let editor = "/Applications/Visual Studio Code.app"
        let beta = "/Applications/Google Chrome Beta.app"
        let strays = [
            helper(pid: 1, parent: 1, app: Self.chrome, helperName: "Google Chrome Helper"),
            helper(pid: 2, parent: 1, app: beta, helperName: "Google Chrome Beta Helper"),
            helper(pid: 3, parent: 1, app: editor, helperName: "Code Helper")
        ]
        let running = main(pid: 4, parent: 1, app: editor)
        let findings = ProcessDetector().findings(previous: strays + [running], current: strays + [running], elapsed: 1)

        // Act
        let all = OrphanHelperScope.all.select(findings).map(\.process.identity.pid).sorted()
        let byName = OrphanHelperScope.app("visual studio").select(findings).map(\.process.identity.pid)
        let browsers = OrphanHelperScope.chromiumBrowsers.select(findings).map(\.process.identity.pid).sorted()

        // Assert
        XCTAssertEqual(all, [1, 2, 3])
        XCTAssertEqual(byName, [3])
        XCTAssertEqual(browsers, [1, 2])
    }

    func testCleanOptionsThatWouldWidenTheSelectionAreRefused() {
        // Arrange
        let refused: [(String, [String])] = [
            ("clean-orphans", ["--app"]),
            ("clean-orphans", ["--app", "--yes"]),
            ("clean-orphans", ["--app", "Code", "--app", "Slack"]),
            ("clean-orphans", ["--app="]),
            ("clean-orphans", ["--app", " "]),
            ("clean-orphans", ["--ap", "Code", "--yes"]),
            ("clean-orphans", ["--help", "--yes"]),
            ("clean-orphans", ["--interval"]),
            ("clean-chrome", ["--app", "Code"]),
            ("clean-chrome", ["stray"])
        ]

        // Act
        let parsed = refused.map { OrphanHelperScope(command: $0.0, options: $0.1) }

        // Assert
        XCTAssertEqual(parsed, Array(repeating: nil, count: refused.count))
    }

    func testCleanOptionsAreRead() {
        // Arrange
        let accepted: [(String, [String], OrphanHelperScope)] = [
            ("clean-orphans", [], .all),
            ("clean-orphans", ["--yes", "--interval", "2", "--cpu", "50"], .all),
            ("clean-orphans", ["--app", "Visual Studio", "--yes"], .app("Visual Studio")),
            ("clean-orphans", ["--app=Slack"], .app("Slack")),
            ("clean-chrome", ["--yes"], .chromiumBrowsers)
        ]

        // Act
        let parsed = accepted.map { OrphanHelperScope(command: $0.0, options: $0.1) }

        // Assert
        XCTAssertEqual(parsed, accepted.map(\.2))
    }

    func testOrphanScopeNamesTheApplicationFromTheResolvedPath() {
        // Arrange
        let image = "/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper.app/Contents/MacOS/Code Helper"
        let stray = snapshot(pid: 5, parent: 1, name: "Code Helper", cpu: 0, path: "/tmp/Google Chrome.app/Contents/MacOS/shortcut",
                             image: image, args: ["shortcut", "--type=renderer"])
        let findings = ProcessDetector().findings(previous: [stray], current: [stray], elapsed: 1)

        // Act
        let byCode = OrphanHelperScope.app("Visual Studio Code").select(findings).map(\.process.identity.pid)
        let byLinkName = OrphanHelperScope.app("Google Chrome").select(findings).map(\.process.identity.pid)
        let browsers = OrphanHelperScope.chromiumBrowsers.select(findings).map(\.process.identity.pid)

        // Assert
        XCTAssertEqual(byCode, [5])
        XCTAssertEqual(byLinkName, [])
        XCTAssertEqual(browsers, [])
    }

    private static let chrome = "/Applications/Google Chrome.app"

    private func main(pid: pid_t, parent: pid_t, app: String) -> ProcessSnapshot {
        let name = URL(fileURLWithPath: app).deletingPathExtension().lastPathComponent
        let path = app + "/Contents/MacOS/" + name
        return snapshot(pid: pid, parent: parent, name: name, cpu: 0, path: path, args: [path])
    }

    private func helper(pid: pid_t, parent: pid_t, app: String, helperName: String) -> ProcessSnapshot {
        let path = app + "/Contents/Frameworks/Helpers/\(helperName).app/Contents/MacOS/\(helperName)"
        return snapshot(pid: pid, parent: parent, name: helperName, cpu: 0, path: path, args: [path, "--type=renderer"])
    }

    private func snapshot(
        pid: pid_t, parent: pid_t, name: String, cpu: UInt64, path: String = "", image: String? = nil, args: [String] = [],
        readThroughPS: Bool = false, sampledAt: TimeInterval = 0
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(pid: pid, startTime: Date(timeIntervalSince1970: 100)),
            parentPID: parent, name: name, executablePath: path, imagePath: image, arguments: args, totalCPUTimeNanoseconds: cpu,
            canTerminate: !readThroughPS, isReadThroughPS: readThroughPS, sampledAt: sampledAt
        )
    }
}
