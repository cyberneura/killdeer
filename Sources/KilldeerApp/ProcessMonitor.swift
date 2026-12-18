import AppKit
import Foundation
import KilldeerCore
import UserNotifications

/// A place the dashboard is shown in. Process scans run while any is open.
enum DashboardViewer: Hashable {
    case popover
    case window
}

@MainActor
final class ProcessMonitor: ObservableObject {
    @Published private(set) var findings: [ProcessFinding] = []
    @Published private(set) var selected: Set<ProcessIdentity> = []
    @Published private(set) var isScanning = false
    @Published private(set) var isWorking = false
    @Published private(set) var lastError: String?
    /// Kept apart from `lastError`, which every poll resets. A process the user
    /// asked to kill and which is still running has to stay on screen until
    /// they do something about it, not until the next scan a few seconds later.
    @Published private(set) var terminationError: String?
    /// The latest figure for every parameter. One value rather than a
    /// property each, so that a poll is one change to redraw for.
    @Published private(set) var readings = SystemReadings()
    /// The use of each core, in core order. Starts as one idle reading per
    /// core rather than empty, so that the per-core styles are drawn at their
    /// full width from launch instead of growing with the first sample.
    @Published private(set) var corePercents: [Double] =
        Array(repeating: 0, count: ProcessInfo.processInfo.activeProcessorCount)
    @Published private(set) var history = LoadHistory()
    /// Trouble with the whole machine rather than with one process.
    @Published private(set) var strain = SystemStrain()
    @Published private(set) var chromeInstances: [ChromeInstance] = []
    @Published private(set) var agentInstances: [AgentInstance] = []
    /// Every process returned by the last successful scan.
    @Published private(set) var processes: [ProcessFinding] = []

    struct MenuProcessScan {
        let date: Date
        let instant: ContinuousClock.Instant
        let top: [ProcessFinding]
        let runaways: [ProcessFinding]

        var permitsTermination: Bool {
            instant.duration(to: ContinuousClock().now) <= .seconds(30)
        }
    }

    /// Retain only the menu rows after the dashboard closes.
    private(set) var lastProcessScan: MenuProcessScan?

    private let detector = ProcessDetector()
    private let chromeInspector = ChromeInspector()
    private let agentInspector = AgentInspector()
    private let temperatureReader = TemperatureReader()
    /// Whether this Mac has a sensor to read at all. Fixed at launch, so that
    /// one failed read cannot reshuffle which parameter each style shows.
    let temperatureAvailable: Bool
    private var previousCPUTicks: CPUTicks?
    private var previousCoreTicks: [CPUTicks]?
    private var peggedCPU = PeggedCPUDetector()
    /// `ProcessInfo.systemUptime` at the sample `previousCPUTicks` came from.
    private var previousCPUSampleUptime: TimeInterval?
    private var thermalObserver: NSObjectProtocol?
    @Published private(set) var pollingInterval: TimeInterval
    @Published private(set) var processScanDate: Date?
    private var pollingTask: Task<Void, Never>?
    private var runningScan: Task<Void, Never>?
    /// The dashboards open now: the popover, the window, or both.
    private var dashboardViewers: Set<DashboardViewer> = []
    var isDashboardVisible: Bool { !dashboardViewers.isEmpty }
    /// Whether anything shown needs the internet and LAN figures. Asked once
    /// a poll with whether a dashboard is open; set by the app, which knows
    /// the settings.
    var wantsRouteTraffic: (_ dashboardVisible: Bool) -> Bool = { _ in false }
    private var previousInterfaces: (uptime: TimeInterval, counts: [String: ByteCounts])?
    private var previousRoutes: (uptime: TimeInterval, traffic: RouteTraffic)?
    /// Kept apart from `previousRoutes`, so that a `nettop` that keeps failing,
    /// or figures that are wanted, unwanted and wanted again, still run it only
    /// once per gap.
    private var lastRouteAttempt: TimeInterval?
    /// `nettop` costs about a tenth of a second of CPU a run, several times
    /// that on a loaded machine: run every poll at a short interval, the app
    /// that watches the CPU would become one of its users.
    private static let routeSampleGap: TimeInterval = 5
    private var knownRunawayPIDs: Set<pid_t> = []

    var hasRunaways: Bool { !findings.isEmpty }

    /// What turns the menu bar picture red.
    var isWarning: Bool { hasRunaways || strain.isWarning }

    /// One level per bar or tile for the per-core styles.
    var coreLevels: [Int] { CoreMeter.levels(forPercents: corePercents) }

    /// Spoken for the menu bar item. The meter is drawn, so without the
    /// figures here VoiceOver would announce the bird and nothing of what it
    /// shows.
    func accessibilityLabel(order: [MeterParameter]) -> String {
        ([isWarning ? "Killdeer warning" : "Killdeer"] + ParameterLine.spoken(order: order, readings: readings))
            .joined(separator: ", ")
    }

    var statusText: String {
        if isScanning { return "Scanning…" }
        if isWorking { return "Terminating processes…" }
        if let terminationError { return "Kill failed: \(terminationError)" }
        if let lastError { return "Error: \(lastError)" }
        if findings.isEmpty { return "Idle — no runaway processes" }
        return "\(findings.count) runaway process\(findings.count == 1 ? "" : "es") detected"
    }

    init() {
        pollingInterval = Self.configuredPollingInterval()
        temperatureAvailable = temperatureReader.isAvailable
        requestNotificationPermission()
        // Told rather than polled: a state that came and went between two
        // polls would otherwise never be seen.
        thermalObserver = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.updateStrain() }
        }
        updateStrain()
        startPolling()
    }

    func setPollingInterval(_ interval: TimeInterval) {
        guard let interval = Self.usableInterval(interval), interval != pollingInterval else { return }
        UserDefaults.standard.set(interval, forKey: "pollingInterval")
        pollingInterval = interval
        startPolling()
    }

    private func startPolling() {
        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            guard let self else { return }
            await self.refreshSystemStats()
            while !Task.isCancelled {
                let delay = UInt64(self.pollingInterval * 1_000_000_000)
                try? await Task.sleep(nanoseconds: delay)
                guard !Task.isCancelled else { break }
                await self.refreshSystemStats()
                guard !Task.isCancelled else { break }
                self.startScan()
            }
        }
    }

    deinit {
        pollingTask?.cancel()
        if let thermalObserver { NotificationCenter.default.removeObserver(thermalObserver) }
    }

    func scanNow() {
        terminationError = nil
        startScan()
    }

    func setDashboardVisible(_ visible: Bool, for viewer: DashboardViewer) {
        let wasVisible = isDashboardVisible
        if visible {
            dashboardViewers.insert(viewer)
        } else {
            dashboardViewers.remove(viewer)
        }
        guard isDashboardVisible != wasVisible else { return }
        if visible {
            // If the panel was reopened while cancellation was unwinding,
            // wait for that worker to release the scan slot first.
            Task {
                await runningScan?.value
                startScan()
            }
        } else {
            runningScan?.cancel()
            processScanDate = nil
            processes = []
            findings = []
            chromeInstances = []
            agentInstances = []
            lastError = nil
        }
    }

    func toggleSelection(_ identity: ProcessIdentity) {
        if selected.contains(identity) {
            selected.remove(identity)
        } else {
            selected.insert(identity)
        }
    }

    func killSelected() {
        guard let scan = lastProcessScan, scan.permitsTermination else { return }
        let targets = scan.runaways.filter(\.process.canTerminate).map(\.process.identity)
            .filter { selected.contains($0) }
        terminate(targets)
    }

    func killProcess(_ finding: ProcessFinding) {
        killProcess(finding.process)
    }

    func killProcess(_ snapshot: ProcessSnapshot) {
        terminate([snapshot.identity])
    }

    func killInstanceProcess(_ identity: ProcessIdentity, in instance: InstanceRow.ID) {
        terminate([identity], in: instance)
    }

    func openActivityMonitor() {
        // Resolved by bundle identifier rather than by path. The path has moved
        // between macOS versions, and Launch Services knows where it is now.
        guard let url = NSWorkspace.shared
            .urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor")
        else {
            lastError = "Activity Monitor could not be found"
            return
        }
        // The launch itself fails asynchronously. Without the handler a press
        // that goes nowhere looks exactly like one that worked.
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) {
            [weak self] _, error in
            guard let error else { return }
            Task { @MainActor in self?.lastError = error.localizedDescription }
        }
    }

    private func refreshSystemStats() async {
        let reader = temperatureReader
        let wantsRoutes = wantsRouteTraffic(isDashboardVisible)
        let now = ProcessInfo.processInfo.systemUptime
        let sampleRoutes = wantsRoutes && (lastRouteAttempt.map { now - $0 >= Self.routeSampleGap } ?? true)
        if sampleRoutes { lastRouteAttempt = now }
        let sample = await Task.detached {
            (date: Date(), ticks: CPULoad.sample(), uptime: ProcessInfo.processInfo.systemUptime,
             cores: CPULoad.sampleCores(), sensors: reader.readings(),
             memory: MemoryStats.sampleMemory(), swap: MemoryStats.sampleSwap(),
             load: LoadAverage.sample(), interfaces: InterfaceTraffic.sample(),
             routes: sampleRoutes ? RouteTraffic.sample() : nil,
             routeUptime: ProcessInfo.processInfo.systemUptime)
        }.value

        guard !Task.isCancelled else { return }
        var current = readings
        // This poll's own figure for the history. The CPU figure in readings
        // keeps the last good one when a sample fails, which suits the menu
        // but would put a reading into the graph that was never taken.
        var polledCPUPercent: Double?
        if let ticks = sample.ticks {
            // The first sample has nothing to subtract from, so the percentage
            // appears one poll later rather than reading 0% at launch.
            if let previous = previousCPUTicks {
                current.cpuPercent = CPULoad.percentage(from: previous, to: ticks)
                polledCPUPercent = current.cpuPercent
            }
            previousCPUTicks = ticks
        }
        // A failed sample leaves the previous ticks in place, so the next
        // figure covers the time since those, and so does this.
        let elapsed = previousCPUSampleUptime.map { sample.uptime - $0 } ?? 0
        if sample.ticks != nil { previousCPUSampleUptime = sample.uptime }
        var polledCorePercents: [Double]?
        if let cores = sample.cores {
            if let previous = previousCoreTicks,
               let percents = CPULoad.corePercentages(from: previous, to: cores) {
                corePercents = percents
                polledCorePercents = percents
            }
            previousCoreTicks = cores
        }
        current.temperatureCelsius = TemperatureSelection.representative(from: sample.sensors)
        current.memory = sample.memory
        current.swap = sample.swap
        current.loadAverage = sample.load
        current.corePercents = polledCorePercents ?? current.corePercents
        current.network = nil
        if let interfaces = sample.interfaces {
            if let previous = previousInterfaces {
                current.network = NetworkRate.between(previous.counts, interfaces,
                                                      seconds: sample.uptime - previous.uptime,
                                                      wrapsAt: InterfaceTraffic.wrapsAt)
            }
            previousInterfaces = (sample.uptime, interfaces)
        }
        if !wantsRoutes {
            // The time of the last run is kept, so that turning a chart off
            // and on again cannot run nettop sooner than the gap allows.
            previousRoutes = nil
            current.internet = nil
            current.lan = nil
        } else if sampleRoutes {
            // Between two runs the last figures stand, so that a graph at a
            // short interval steps rather than breaking at every poll.
            current.internet = nil
            current.lan = nil
            if let routes = sample.routes {
                if let previous = previousRoutes {
                    let seconds = sample.routeUptime - previous.uptime
                    current.internet = NetworkRate.between(previous.traffic.internet, routes.internet, seconds: seconds)
                    current.lan = NetworkRate.between(previous.traffic.lan, routes.lan, seconds: seconds)
                }
                previousRoutes = (sample.routeUptime, routes)
            } else {
                previousRoutes = nil
            }
        }
        readings = current
        var polled = current
        polled.cpuPercent = polledCPUPercent
        polled.corePercents = polledCorePercents
        history.append(polled, at: sample.date)

        _ = peggedCPU.update(cpuPercent: polledCPUPercent, interval: elapsed)
        updateStrain()
    }

    private func updateStrain() {
        let current = SystemStrain(
            cpuPegged: peggedCPU.isPegged,
            thermal: ThermalPressure(ProcessInfo.processInfo.thermalState)
        )
        guard current != strain else { return }
        let announcements = current.notifications(since: strain)
        strain = current
        for announcement in announcements {
            postNotification(title: announcement.title, body: announcement.body)
        }
    }

    private func refresh(reporting failure: String?) async {
        await runningScan?.value
        startScan()
        await runningScan?.value
        terminationError = failure
    }

    private func startScan() {
        guard isDashboardVisible, runningScan == nil, !isWorking else { return }
        isScanning = true
        lastError = nil
        let worker = Task.detached { [detector, chromeInspector, agentInspector] in
            let all = try await detector.sampleAsync()
            let chrome = chromeInspector.instances(from: all)
            try Task.checkCancellation()
            let agents = agentInspector.instances(from: all)
            return (all, chrome, agents)
        }
        runningScan = Task {
            defer {
                runningScan = nil
                isScanning = false
            }
            do {
                let (all, chrome, agents) = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                try Task.checkCancellation()
                chromeInstances = chrome
                agentInstances = agents
                processes = all
                // Off the scan as well: a slow directory server must not hold
                // the list back. Until a name is known the user shows as a number.
                UserNames.shared.resolveInBackground(all.map(\.process.userID))
                let sampled = all.filter(\.isRunaway)
                let currentPIDs = Set(sampled.map { $0.process.identity.pid })
                let newPIDs = currentPIDs.subtracting(knownRunawayPIDs)
                findings = sampled
                selected.formIntersection(Set(sampled.filter(\.process.canTerminate).map(\.process.identity)))
                knownRunawayPIDs = currentPIDs
                let scanDate = Date()
                lastProcessScan = MenuProcessScan(
                    date: scanDate, instant: ContinuousClock().now,
                    top: TopProcesses.select(from: all), runaways: sampled
                )
                processScanDate = scanDate
                if !newPIDs.isEmpty { postNotification(count: newPIDs.count) }
            } catch {
                if !Task.isCancelled { lastError = error.localizedDescription }
            }
        }
    }

    private func terminate(_ targets: [ProcessIdentity], in instance: InstanceRow.ID? = nil) {
        guard !targets.isEmpty, !isWorking else { return }
        isWorking = true
        lastError = nil
        terminationError = nil
        Task {
            let results = await Task.detached { [detector, chromeInspector, agentInspector] in
                let terminator = ProcessTerminator()
                var removed: Set<ProcessIdentity> = []
                var failures: [String] = []
                if let instance {
                    do {
                        // Check membership using one fresh scan. CPU deltas are irrelevant here.
                        let snapshots = try ProcessEnumerator().snapshots()
                        let findings = detector.findings(previous: [], current: snapshots, elapsed: 0)
                        let rows: [InstanceRow]
                        switch instance {
                        case .chrome, .orphans:
                            rows = chromeInspector.instances(from: findings).map(InstanceRow.init(chrome:))
                        case .agent:
                            rows = agentInspector.instances(from: findings).map(InstanceRow.init(agent:))
                        }
                        guard let row = rows.first(where: { $0.id == instance }),
                              targets.allSatisfy(row.containsTerminationTarget) else {
                            return (removed, ["The selected process no longer belongs to this instance."])
                        }
                    } catch {
                        return (removed, ["Could not verify the selected instance: \(error.localizedDescription)"])
                    }
                }
                for identity in targets {
                    do {
                        try terminator.terminate(identity)
                        removed.insert(identity)
                    } catch KilldeerError.processDisappeared, KilldeerError.processRecycled {
                        removed.insert(identity)
                    } catch {
                        failures.append(error.localizedDescription)
                    }
                }
                return (removed, failures)
            }.value
            // An earlier scan can publish a snapshot taken before termination.
            await runningScan?.value
            if let scan = lastProcessScan {
                lastProcessScan = MenuProcessScan(
                    date: scan.date, instant: scan.instant,
                    top: scan.top.filter { !results.0.contains($0.process.identity) },
                    runaways: scan.runaways.filter { !results.0.contains($0.process.identity) }
                )
            }
            selected.subtract(results.0)
            let failure = results.1.isEmpty ? nil : results.1.joined(separator: "; ")
            // A failed termination also refreshes because the process may have exited on its own.
            isWorking = false
            await refresh(reporting: failure)
        }
    }

    /// UNUserNotificationCenter raises an uncaught exception when the process
    /// is not inside an .app, which is how `swift run killdeer-app` starts it.
    /// The Info.plist linked into the executable gives it a bundle identifier
    /// but not a bundle, so the identifier is no test.
    private static let canNotify = Bundle.main.bundleURL.pathExtension == "app"

    private func requestNotificationPermission() {
        guard Self.canNotify else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func postNotification(count: Int) {
        postNotification(
            title: "Killdeer detected a runaway process",
            body: "\(count) new runaway process\(count == 1 ? "" : "es") detected. Open Killdeer to review."
        )
    }

    private func postNotification(title: String, body: String) {
        guard Self.canNotify else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    private static func configuredPollingInterval() -> TimeInterval {
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--interval"), arguments.indices.contains(index + 1),
           let raw = TimeInterval(arguments[index + 1]), let value = usableInterval(raw) {
            return value
        }
        if let raw = ProcessInfo.processInfo.environment["KILLDEER_INTERVAL"],
           let interval = TimeInterval(raw), let value = usableInterval(interval) {
            return value
        }
        return usableInterval(UserDefaults.standard.double(forKey: "pollingInterval")) ?? 10
    }

    /// At most a day. The sleep converts the interval to nanoseconds in a
    /// UInt64, which traps for infinity and for anything past about 584 years.
    private static func usableInterval(_ value: TimeInterval) -> TimeInterval? {
        guard value.isFinite, (0.1...86_400).contains(value) else { return nil }
        return value
    }
}
