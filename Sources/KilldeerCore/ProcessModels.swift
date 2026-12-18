import Foundation

public struct ProcessIdentity: Hashable, Sendable {
    public let pid: pid_t
    public let startTime: Date

    public init(pid: pid_t, startTime: Date) {
        self.pid = pid
        self.startTime = startTime
    }
}

public struct ProcessSnapshot: Sendable {
    public let identity: ProcessIdentity
    public let parentPID: pid_t
    public let name: String
    /// The file the kernel recorded as executed, which is not `arguments[0]`:
    /// that is only what the parent chose to pass. Identification reads this.
    public let executablePath: String
    public let arguments: [String]
    public let totalCPUTimeNanoseconds: UInt64
    public let residentMemoryBytes: UInt64
    /// The user the process runs as (its effective user).
    public let userID: uid_t
    /// Whether this app is allowed to signal it. Decided from the real and
    /// saved users, as `kill(2)` does, so a setuid tool the user started
    /// counts as theirs even though it runs as root.
    public let canTerminate: Bool
    /// Killdeer could not read the process itself, as with another user's
    /// process, so the CPU time and memory came from `ps`. The CPU time is in
    /// hundredths of a second and the arguments are unknown.
    public let isReadThroughPS: Bool
    /// `ProcessInfo.systemUptime` when the CPU time was read, or 0 if unknown.
    /// The two sources are read at different moments, so each process's CPU
    /// percentage divides by the time between its own two readings.
    public let sampledAt: TimeInterval

    public init(
        identity: ProcessIdentity,
        parentPID: pid_t,
        name: String,
        executablePath: String = "",
        arguments: [String],
        totalCPUTimeNanoseconds: UInt64,
        residentMemoryBytes: UInt64 = 0,
        userID: uid_t = getuid(),
        canTerminate: Bool = true,
        isReadThroughPS: Bool = false,
        sampledAt: TimeInterval = 0
    ) {
        self.identity = identity
        self.parentPID = parentPID
        self.name = name
        self.executablePath = executablePath
        self.arguments = arguments
        self.totalCPUTimeNanoseconds = totalCPUTimeNanoseconds
        self.residentMemoryBytes = residentMemoryBytes
        self.userID = userID
        self.canTerminate = canTerminate
        self.isReadThroughPS = isReadThroughPS
        self.sampledAt = sampledAt
    }
}

public struct ProcessFinding: Sendable {
    public let process: ProcessSnapshot
    public let cpuPercent: Double
    public let isOrphanChromeHelper: Bool
    public let score: Int
    public let reasons: [String]

    public var isRunaway: Bool { score >= 50 }

    public init(
        process: ProcessSnapshot,
        cpuPercent: Double,
        isOrphanChromeHelper: Bool,
        score: Int,
        reasons: [String]
    ) {
        self.process = process
        self.cpuPercent = cpuPercent
        self.isOrphanChromeHelper = isOrphanChromeHelper
        self.score = score
        self.reasons = reasons
    }
}

public struct DetectionConfiguration: Sendable {
    public var cpuThresholdPercent: Double
    public var sampleInterval: TimeInterval

    public init(cpuThresholdPercent: Double = 80, sampleInterval: TimeInterval = 1) {
        self.cpuThresholdPercent = cpuThresholdPercent
        self.sampleInterval = sampleInterval
    }
}

public enum KilldeerError: Error, LocalizedError {
    case sysctlFailed(String, Int32)
    case processDisappeared(pid_t)
    case processRecycled(pid_t)
    case signalFailed(pid_t, Int32, Int32)

    public var errorDescription: String? {
        switch self {
        case let .sysctlFailed(operation, code):
            return "\(operation) failed: \(String(cString: strerror(code)))"
        case let .processDisappeared(pid): return "process \(pid) no longer exists"
        case let .processRecycled(pid): return "PID \(pid) was recycled; refusing to signal it"
        case let .signalFailed(pid, signal, code):
            return "signal \(signal) to PID \(pid) failed: \(String(cString: strerror(code)))"
        }
    }
}
