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
    /// The executable as `proc_pidpath` names it: absolute, with symlinks and
    /// `.` resolved, unlike `executablePath`, which keeps the form exec was
    /// given. Empty when it could not be read.
    public let imagePath: String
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
        imagePath: String? = nil,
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
        self.imagePath = imagePath ?? executablePath
        self.arguments = arguments
        self.totalCPUTimeNanoseconds = totalCPUTimeNanoseconds
        self.residentMemoryBytes = residentMemoryBytes
        self.userID = userID
        self.canTerminate = canTerminate
        self.isReadThroughPS = isReadThroughPS
        self.sampledAt = sampledAt
    }

    /// The outermost `.app` in a path. Helpers sit in bundles nested inside
    /// their application's, so this is the application a user would name,
    /// whichever vendor shipped it.
    static func outermostAppBundle(in executablePath: String) -> String? {
        var bundle = ""
        for component in executablePath.split(separator: "/") {
            bundle += "/" + component
            if component.hasSuffix(".app") { return bundle }
        }
        return nil
    }

    /// From `imagePath`, as `isAppHelper` is, so that the application a
    /// helper is cleaned under is the one it was judged a helper of.
    public var appBundlePath: String? { Self.outermostAppBundle(in: imagePath) }

    public var appName: String? {
        appBundlePath.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
    }

    /// A process an application started for part of its own work, so it has
    /// no reason to outlive that application.
    ///
    /// `--type=` is the switch every Chromium and Electron helper carries.
    /// Being in a nested bundle is not enough: login items, input methods and
    /// crash handlers live there too, and are re-parented to launchd on
    /// purpose while their application runs. None of them carries `--type=`.
    /// Only the main executable of a bundle nested inside another, as every
    /// Chromium and Electron helper is (`Foo.app/…/Foo Helper.app/Contents/
    /// MacOS/Foo Helper`). An application's own executable, a tool in its
    /// `Resources` or a bare executable may take a `--type=` switch of its
    /// own, and taking one for a helper would terminate it, and everything it
    /// runs, while it works. Read from `imagePath`, so that a symlink or a
    /// `.` in the path exec was given cannot move a process into or out of a
    /// nested bundle.
    public var isAppHelper: Bool {
        guard let type = Self.processType(in: arguments), !type.isEmpty else { return false }
        return Self.isNestedBundleExecutable(imagePath)
    }

    static func isNestedBundleExecutable(_ path: String) -> Bool {
        guard path.hasPrefix("/") else { return false }
        let components = path.split(separator: "/")
        let bundles = components.indices.filter { components[$0].hasSuffix(".app") }
        guard bundles.count >= 2 else { return false }
        let innermost = bundles[bundles.count - 1], enclosing = bundles[bundles.count - 2]
        // A directory may be named `x.app` without being a bundle, so the
        // nested bundle has to sit in the enclosing one's `Contents`.
        return components[enclosing + 1] == "Contents"
            && components.count == innermost + 4
            && components[innermost + 1] == "Contents" && components[innermost + 2] == "MacOS"
    }

    /// `--type` as Chromium reads it: each argument is trimmed first, the
    /// last `--type` wins, `-type` counts the same, nothing after `--` is a
    /// switch, and `--type` alone or `--type= ` sets it empty.
    static func processType(in arguments: [String]) -> String? {
        var type: String?
        for untrimmed in arguments.dropFirst() {
            let argument = untrimmed.trimmingCharacters(in: .whitespacesAndNewlines)
            if argument == "--" { break }
            let body: Substring
            if argument.hasPrefix("--") {
                body = argument.dropFirst(2)
            } else if argument.hasPrefix("-") {
                body = argument.dropFirst(1)
            } else {
                continue
            }
            let parts = body.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts[0] == "type" else { continue }
            type = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
        }
        return type
    }
}

public struct ProcessFinding: Sendable {
    public let process: ProcessSnapshot
    public let cpuPercent: Double
    public let isOrphanHelper: Bool
    public let score: Int
    public let reasons: [String]

    public var isRunaway: Bool { score >= 50 }

    public init(
        process: ProcessSnapshot,
        cpuPercent: Double,
        isOrphanHelper: Bool,
        score: Int,
        reasons: [String]
    ) {
        self.process = process
        self.cpuPercent = cpuPercent
        self.isOrphanHelper = isOrphanHelper
        self.score = score
        self.reasons = reasons
    }
}

/// Which orphaned helpers a clean-up command targets.
public enum OrphanHelperScope: Sendable, Equatable {
    case all
    /// Applications whose name contains this text, ignoring case.
    case app(String)
    /// The browsers `killdeer chrome` lists.
    case chromiumBrowsers

    /// Reads the options of `clean-orphans` or `clean-chrome`, or nil when
    /// they are not valid.
    ///
    /// Strict, unlike the other commands: these terminate everything they
    /// select, so an option that is misspelt or written `--app=` must not
    /// quietly widen the selection to every application.
    public init?(command: String, options: [String]) {
        var app: String?
        var index = options.startIndex
        while index < options.endIndex {
            let option = options[index]
            switch option {
            case "--yes":
                break
            case "--interval", "--cpu":
                index += 1
                guard index < options.endIndex, Double(options[index]) != nil else { return nil }
            case "--app":
                index += 1
                guard app == nil, index < options.endIndex, !options[index].hasPrefix("-") else { return nil }
                app = options[index]
            default:
                guard app == nil, option.hasPrefix("--app=") else { return nil }
                app = String(option.dropFirst("--app=".count))
            }
            index += 1
        }
        switch (command, app) {
        case ("clean-chrome", nil): self = .chromiumBrowsers
        case ("clean-orphans", nil): self = .all
        case let ("clean-orphans", app?) where !app.trimmingCharacters(in: .whitespaces).isEmpty: self = .app(app)
        default: return nil
        }
    }

    public func select(_ findings: [ProcessFinding]) -> [ProcessFinding] {
        findings.filter { finding in
            guard finding.isOrphanHelper else { return false }
            switch self {
            case .all: return true
            case let .app(query): return finding.process.appName?.localizedCaseInsensitiveContains(query) == true
            case .chromiumBrowsers: return ChromeBrowserKind.detect(executablePath: finding.process.imagePath) != nil
            }
        }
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
