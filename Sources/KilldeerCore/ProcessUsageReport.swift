import Darwin
import Foundation

/// The CPU time and resident memory of every process, as `/bin/ps` reports them.
///
/// `proc_pidinfo` refuses the processes of other users (root daemons,
/// WindowServer). `ps` is setuid root, so it can read them. It costs a launch
/// and reports CPU time in hundredths of a second, so `ProcessEnumerator`
/// asks it only for the processes it could not read itself.
public enum ProcessUsageReport {
    public struct Usage: Equatable, Sendable {
        public let cpuNanoseconds: UInt64
        public let residentBytes: UInt64

        public init(cpuNanoseconds: UInt64, residentBytes: UInt64) {
            self.cpuNanoseconds = cpuNanoseconds
            self.residentBytes = residentBytes
        }
    }

    /// `-A` rather than `-p` with a list: with a list `ps` looks each PID up
    /// on its own, which took longer than reading every process at once.
    /// The command path is left out because `comm` costs `ps` a read of every
    /// argument vector; `proc_pidpath` answers for any process.
    public static func sample(timeout: TimeInterval = 3) -> [pid_t: Usage]? {
        // The decimal point in `time` follows the locale.
        guard let data = ExternalCommand.output(
            of: "/bin/ps", arguments: ["-A", "-o", "pid=,rss=,time="], environment: ["LC_ALL": "C"],
            timeout: timeout
        ) else { return nil }
        return parse(String(decoding: data, as: UTF8.self))
    }

    /// Reads lines of `pid rss time`, RSS in KiB. A line that does not read
    /// is skipped rather than failing the rest.
    public static func parse(_ text: String) -> [pid_t: Usage] {
        var usage: [pid_t: Usage] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.count == 3,
                  let pid = pid_t(fields[0]), pid > 0,
                  let kibibytes = UInt64(fields[1]),
                  let cpu = cpuNanoseconds(fields[2])
            else { continue }
            let (bytes, overflow) = kibibytes.multipliedReportingOverflow(by: 1024)
            guard !overflow else { continue }
            usage[pid] = Usage(cpuNanoseconds: cpu, residentBytes: bytes)
        }
        return usage
    }

    /// macOS `ps` writes `minutes:seconds.hundredths` with the minutes
    /// unbounded (`201:29.12`). Hours and days (`[dd-]hh:mm:ss.cc`), as other
    /// systems write them, are read too.
    static func cpuNanoseconds(_ field: Substring) -> UInt64? {
        // Nine digits a part keeps every step below the arithmetic's limit,
        // which would otherwise trap.
        func number(_ text: Substring, digits: ClosedRange<Int> = 1...9) -> UInt64? {
            guard digits.contains(text.count), text.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            return UInt64(text)
        }
        var rest = field
        var days: UInt64 = 0
        if let dash = rest.firstIndex(of: "-") {
            guard let value = number(rest[..<dash]) else { return nil }
            days = value
            rest = rest[rest.index(after: dash)...]
        }
        let parts = rest.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count), let last = parts.last else { return nil }
        // Days come only in front of hours.
        if rest.startIndex != field.startIndex, parts.count != 3 { return nil }
        let secondParts = last.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(secondParts.count),
              let seconds = number(secondParts[0], digits: 2...2), seconds < 60
        else { return nil }
        var hundredths: UInt64 = 0
        if secondParts.count == 2 {
            guard let value = number(secondParts[1], digits: 2...2) else { return nil }
            hundredths = value
        }
        var minutes: UInt64 = 0
        var hours: UInt64 = 0
        if parts.count == 3 {
            guard let h = number(parts[0]), let m = number(parts[1], digits: 2...2), m < 60 else { return nil }
            hours = h
            minutes = m
        } else {
            guard let m = number(parts[0]) else { return nil }
            minutes = m
        }
        let totalSeconds = ((days * 24 + hours) * 60 + minutes) * 60 + seconds
        let (whole, overflow) = totalSeconds.multipliedReportingOverflow(by: 1_000_000_000)
        guard !overflow else { return nil }
        let (total, sumOverflow) = whole.addingReportingOverflow(hundredths * 10_000_000)
        return sumOverflow ? nil : total
    }
}
