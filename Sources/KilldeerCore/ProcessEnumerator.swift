import AppKit
import Darwin
import Foundation

public struct ProcessEnumerator: Sendable {
    public init() {}

    public func snapshots() throws -> [ProcessSnapshot] {
        let processes = try kernelProcesses()
        let appNames = Dictionary(
            uniqueKeysWithValues: NSWorkspace.shared.runningApplications.compactMap { app in
                app.localizedName.map { (app.processIdentifier, $0) }
            }
        )

        var snapshots: [ProcessSnapshot] = []
        var unread: [kinfo_proc] = []
        for entry in processes {
            let pid = entry.kp_proc.p_pid
            // kernel_task. Not even `ps` reports its CPU time to this app.
            // A zombie has exited and only waits for its parent; listing it
            // would offer a termination that cannot take effect.
            guard pid > 0, !Self.isZombie(entry) else { continue }
            guard let details = details(for: pid) else {
                unread.append(entry)
                continue
            }
            let name = appNames[pid] ?? processName(pid: pid) ?? details.arguments.first.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "(unknown)"
            snapshots.append(ProcessSnapshot(
                identity: ProcessIdentity(pid: pid, startTime: details.startTime),
                parentPID: details.parentPID,
                name: name,
                executablePath: details.executablePath,
                imagePath: executablePath(pid: pid) ?? "",
                arguments: details.arguments,
                totalCPUTimeNanoseconds: details.cpuNanoseconds,
                residentMemoryBytes: details.residentBytes,
                userID: entry.kp_eproc.e_ucred.cr_uid,
                canTerminate: Self.canSignal(entry),
                sampledAt: details.sampledAt
            ))
        }

        // Without `ps` these stay out: a row of 0% would tell the load
        // adviser that the process is idle.
        guard !unread.isEmpty else { return snapshots }
        // `ps` gathers every process before it prints any, so its start is
        // nearer the readings than its end, which formatting and the pipe
        // can push back.
        let sampledAt = ProcessInfo.processInfo.systemUptime
        guard let usage = ProcessUsageReport.sample() else { return snapshots }
        for entry in unread {
            let pid = entry.kp_proc.p_pid
            let startTime = Self.startTime(entry)
            // `ps` names a process by PID alone. One that exited and gave its
            // PID to another since the process list was read would lend its
            // start time, parent and user to the other's figures.
            guard let figures = usage[pid], let current = ProcessLookup.kernelEntry(pid),
                  !Self.isZombie(current), Self.startTime(current) == startTime
            else { continue }
            let path = executablePath(pid: pid)
            let name = appNames[pid] ?? processName(pid: pid)
                ?? path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? Self.shortName(entry)
            snapshots.append(ProcessSnapshot(
                identity: ProcessIdentity(pid: pid, startTime: startTime),
                parentPID: current.kp_eproc.e_ppid,
                name: name,
                executablePath: path ?? "",
                imagePath: path ?? "",
                arguments: [],
                totalCPUTimeNanoseconds: figures.cpuNanoseconds,
                residentMemoryBytes: figures.residentBytes,
                userID: current.kp_eproc.e_ucred.cr_uid,
                canTerminate: Self.canSignal(current),
                isReadThroughPS: true,
                sampledAt: sampledAt
            ))
        }
        return snapshots
    }

    /// Read from the kernel's process table rather than `proc_pidinfo`, so
    /// that it answers for another user's process too. The start time there
    /// is the same field `proc_pidinfo` reports. A zombie has no identity,
    /// as `proc_pidinfo` gives it none either: a signal cannot end it.
    /// PID 0 is kernel_task here, but to `kill(2)` it means the caller's own
    /// process group, so it never has an identity.
    public func identity(for pid: pid_t) -> ProcessIdentity? {
        guard pid > 0, let entry = ProcessLookup.kernelEntry(pid), !Self.isZombie(entry) else { return nil }
        return ProcessIdentity(pid: pid, startTime: Self.startTime(entry))
    }

    /// The rule `kill(2)` applies: root may signal anything, anyone else a
    /// process whose real or saved user is their real or effective user.
    /// macOS can refuse more than this (pid 1, some of the user's own system
    /// agents); `kill` reports that as a failure. Asking `kill(pid, 0)` of
    /// every process instead would show security software a burst of signal
    /// checks at each scan.
    static func canSignal(
        targetRealUID: uid_t, targetSavedUID: uid_t,
        senderRealUID: uid_t = getuid(), senderEffectiveUID: uid_t = geteuid()
    ) -> Bool {
        senderEffectiveUID == 0
            || [senderRealUID, senderEffectiveUID].contains { $0 == targetRealUID || $0 == targetSavedUID }
    }

    /// launchd refuses every signal, root's included.
    private static func canSignal(_ entry: kinfo_proc) -> Bool {
        entry.kp_proc.p_pid != 1
            && canSignal(targetRealUID: entry.kp_eproc.e_pcred.p_ruid, targetSavedUID: entry.kp_eproc.e_pcred.p_svuid)
    }

    private static func isZombie(_ entry: kinfo_proc) -> Bool {
        Int32(entry.kp_proc.p_stat) == SZOMB
    }

    private static func startTime(_ entry: kinfo_proc) -> Date {
        let start = entry.kp_proc.p_starttime
        return Date(timeIntervalSince1970: TimeInterval(start.tv_sec) + TimeInterval(start.tv_usec) / 1_000_000)
    }

    private static func shortName(_ entry: kinfo_proc) -> String {
        let name = ProcessLookup.shortName(of: entry)
        return name.isEmpty ? "(unknown)" : name
    }

    private func executablePath(pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    /// When a reading taken between `before` and `after` happened, or 0 if
    /// the scan was held up around it for long enough that nobody can say.
    /// With a 0 on one side the CPU figure is not measured for that scan.
    static func readingTime(before: TimeInterval, after: TimeInterval) -> TimeInterval {
        after - before <= 0.05 ? (before + after) / 2 : 0
    }

    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    /// `proc_taskinfo` counts CPU time in Mach ticks, not nanoseconds. On
    /// Apple silicon a tick is 125/3 ns, so read as nanoseconds the figure
    /// comes out at a forty-first of the truth. Intel's ticks are nanoseconds.
    static func nanoseconds(fromTicks ticks: UInt64, numer: UInt32, denom: UInt32) -> UInt64 {
        guard denom > 0 else { return ticks }
        let product = ticks.multipliedFullWidth(by: UInt64(numer))
        guard product.high < UInt64(denom) else { return .max }
        return UInt64(denom).dividingFullWidth(product).quotient
    }

    private func kernelProcesses() throws -> [kinfo_proc] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0 else {
            throw KilldeerError.sysctlFailed("process list sizing", errno)
        }

        // Processes can appear between calls, so leave growth room and retry ENOMEM.
        for _ in 0..<3 {
            var entries = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 32)
            var byteCount = entries.count * MemoryLayout<kinfo_proc>.stride
            let result = entries.withUnsafeMutableBytes { bytes in
                sysctl(&mib, u_int(mib.count), bytes.baseAddress, &byteCount, nil, 0)
            }
            if result == 0 {
                entries.removeSubrange(byteCount / MemoryLayout<kinfo_proc>.stride..<entries.count)
                return entries
            }
            guard errno == ENOMEM else { throw KilldeerError.sysctlFailed("process list", errno) }
            size = byteCount + 32 * MemoryLayout<kinfo_proc>.stride
        }
        throw KilldeerError.sysctlFailed("process list", ENOMEM)
    }

    private func details(for pid: pid_t) -> (startTime: Date, parentPID: pid_t, cpuNanoseconds: UInt64, residentBytes: UInt64, sampledAt: TimeInterval, executablePath: String, arguments: [String])? {
        var bsd = proc_bsdinfo()
        let bsdSize = MemoryLayout<proc_bsdinfo>.size
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, Int32(bsdSize)) == Int32(bsdSize) else { return nil }

        var task = proc_taskinfo()
        let taskSize = MemoryLayout<proc_taskinfo>.size
        let before = ProcessInfo.processInfo.systemUptime
        guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, Int32(taskSize)) == Int32(taskSize) else { return nil }
        let sampledAt = Self.readingTime(before: before, after: ProcessInfo.processInfo.systemUptime)

        let start = Date(timeIntervalSince1970: TimeInterval(bsd.pbi_start_tvsec) + TimeInterval(bsd.pbi_start_tvusec) / 1_000_000)
        let cpu = Self.nanoseconds(fromTicks: task.pti_total_user &+ task.pti_total_system,
                                   numer: Self.timebase.numer, denom: Self.timebase.denom)
        let argumentVector = processArgumentVector(pid: pid)
        return (start, pid_t(bsd.pbi_ppid), cpu, task.pti_resident_size, sampledAt, argumentVector.executablePath, argumentVector.arguments)
    }

    private func processName(pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    /// Reads a process's argument vector, keeping the kernel's own copy of the
    /// executable path separate from `argv[0]`.
    ///
    /// The two are not the same thing. `argv[0]` is whatever the parent chose
    /// to pass and can be a bare name or an outright lie, while the path the
    /// kernel records is the file that was actually executed. Anything deciding
    /// *what a process is* has to use the latter.
    ///
    /// `KERN_PROCARGS2` lays this out as the argument count, the executable
    /// path, a run of padding NULs, and then the arguments.
    private func processArgumentVector(pid: pid_t) -> (executablePath: String, arguments: [String]) {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return ("", []) }
        var data = [UInt8](repeating: 0, count: size)
        let result = data.withUnsafeMutableBytes { bytes in
            sysctl(&mib, u_int(mib.count), bytes.baseAddress, &size, nil, 0)
        }
        guard result == 0 else { return ("", []) }
        data.removeSubrange(size..<data.count)

        let argc = data.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard argc > 0 else { return ("", []) }
        var index = MemoryLayout<Int32>.size
        let pathStart = index
        while index < data.count, data[index] != 0 { index += 1 }
        let executablePath = String(bytes: data[pathStart..<index], encoding: .utf8) ?? ""
        while index < data.count, data[index] == 0 { index += 1 }

        var args: [String] = []
        while index < data.count, args.count < Int(argc) {
            let end = data[index...].firstIndex(of: 0) ?? data.endIndex
            if end > index, let value = String(bytes: data[index..<end], encoding: .utf8) { args.append(value) }
            index = end == data.endIndex ? end : end + 1
        }
        return (executablePath, args)
    }
}
