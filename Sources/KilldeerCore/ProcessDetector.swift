import Foundation

public struct ProcessDetector: Sendable {
    public let configuration: DetectionConfiguration

    public init(configuration: DetectionConfiguration = .init()) {
        self.configuration = configuration
    }

    public func sample(using enumerator: ProcessEnumerator = .init()) throws -> [ProcessFinding] {
        let first = try enumerator.snapshots()
        Thread.sleep(forTimeInterval: configuration.sampleInterval)
        let second = try enumerator.snapshots()
        return findings(previous: first, current: Self.measurable(second, since: first), elapsed: configuration.sampleInterval)
    }

    public func sampleAsync(using enumerator: ProcessEnumerator = .init()) async throws -> [ProcessFinding] {
        try Task.checkCancellation()
        let first = try enumerator.snapshots()
        try await Task.sleep(for: .seconds(configuration.sampleInterval))
        let second = try enumerator.snapshots()
        try Task.checkCancellation()
        return findings(previous: first, current: Self.measurable(second, since: first), elapsed: configuration.sampleInterval)
    }

    /// With no `ps` figures in the first snapshot (it failed), the second's
    /// have nothing to compare with. Shown, they would read as idle however
    /// busy the process is. A single snapshot used only for membership keeps
    /// them, since no CPU figure is read from it.
    static func measurable(_ current: [ProcessSnapshot], since previous: [ProcessSnapshot]) -> [ProcessSnapshot] {
        previous.contains(where: \.isReadThroughPS) ? current : current.filter { !$0.isReadThroughPS }
    }

    public func findings(previous: [ProcessSnapshot], current: [ProcessSnapshot], elapsed: TimeInterval) -> [ProcessFinding] {
        let prior = Dictionary(uniqueKeysWithValues: previous.map { ($0.identity, $0) })
        // Another user's processes stay out of the ancestry, as they did when
        // they were not listed: an application of theirs must not count as
        // the parent that keeps a helper of this user connected.
        let byPID = Dictionary(uniqueKeysWithValues: current.filter { !$0.isReadThroughPS }.map { ($0.identity.pid, $0) })

        return current.map { process in
            // A reading from the other source is no baseline: `ps` rounds
            // down to hundredths of a second, and the two are read apart.
            // Nor is a pair where only one reading has a time: the scan
            // stalled around the other, and any interval put in its place
            // can be off by the whole stall. The process reads as idle for
            // this scan rather than as busy as a guess makes it.
            let previous = prior[process.identity].flatMap { previous -> ProcessSnapshot? in
                guard previous.isReadThroughPS == process.isReadThroughPS,
                      (previous.sampledAt > 0) == (process.sampledAt > 0)
                else { return nil }
                return previous
            }
            let oldCPU = previous?.totalCPUTimeNanoseconds ?? process.totalCPUTimeNanoseconds
            let delta = process.totalCPUTimeNanoseconds >= oldCPU ? process.totalCPUTimeNanoseconds - oldCPU : 0
            // Two known times that are not in order leave no time to divide
            // by, which reads as 0% below.
            // Snapshots made without times divide by the sample interval.
            var seconds = elapsed
            if let previous, previous.sampledAt > 0, process.sampledAt > 0 {
                seconds = process.sampledAt - previous.sampledAt
            }
            let cpu = seconds > 0 ? Double(delta) / (seconds * 1_000_000_000) * 100 : 0
            let orphan = isDisconnectedHelper(process, byPID: byPID)
            var score = 0
            var reasons: [String] = []
            // Another user's process is listed but never called a runaway. It
            // cannot be terminated from here, and its figure is approximate:
            // when `ps` read it within the run is unknown, so a slow start
            // under load stretches or squeezes the interval.
            if !process.isReadThroughPS, cpu >= configuration.cpuThresholdPercent {
                score += 50
                reasons.append(String(format: "CPU %.1f%% >= %.1f%%", cpu, configuration.cpuThresholdPercent))
            }
            if orphan {
                score += 40
                let app = process.appName ?? "application"
                reasons.append("\(app) helper has no connected \(app) ancestor")
            }
            if orphan, cpu >= max(10, configuration.cpuThresholdPercent / 4) {
                score += 20
                reasons.append("orphan helper is actively consuming CPU")
            }
            return ProcessFinding(process: process, cpuPercent: cpu, isOrphanHelper: orphan, score: score, reasons: reasons)
        }
        .sorted { ($0.score, $0.cpuPercent) > ($1.score, $1.cpuPercent) }
    }

    /// A helper is orphaned when only helpers stand between it and launchd.
    /// macOS hands every process whose parent dies to launchd, so a helper of
    /// a crashed instance ends up there even while another instance runs.
    ///
    /// Any process that is not a helper keeps it connected, whichever
    /// application it belongs to. Its path cannot be matched against the
    /// helper's: the kernel keeps the path as it was passed to exec, so an
    /// application started through a symlink or a relative path names a
    /// different bundle from the absolute one it starts its helpers with, and
    /// a parent whose arguments could not be read has no path at all.
    /// `clean-orphans` terminates every process judged here, so anything
    /// uncertain counts as connected, a walk that gave up included.
    ///
    /// A process read through `ps` belongs to someone else and comes without
    /// arguments, so whether it is a disconnected helper cannot be told.
    private func isDisconnectedHelper(_ process: ProcessSnapshot, byPID: [pid_t: ProcessSnapshot]) -> Bool {
        guard !process.isReadThroughPS, process.isAppHelper else { return false }
        if case .ended = ProcessAncestry.search(from: process, byPID: byPID, matching: { !$0.isAppHelper }) {
            return true
        }
        return false
    }
}
