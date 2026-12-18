import Foundation

/// Bytes received and sent: a cumulative counter as the kernel keeps it.
public struct ByteCounts: Equatable, Sendable {
    public var received: UInt64
    public var sent: UInt64

    public init(received: UInt64, sent: UInt64) {
        self.received = received
        self.sent = sent
    }
}

/// Bytes a second in each direction.
public struct NetworkRate: Equatable, Sendable {
    public var receivedPerSecond: Double
    public var sentPerSecond: Double

    public init(receivedPerSecond: Double, sentPerSecond: Double) {
        self.receivedPerSecond = receivedPerSecond
        self.sentPerSecond = sentPerSecond
    }

    /// The traffic between two sets of counters taken `seconds` apart, each
    /// keyed by the interface or route it belongs to.
    ///
    /// Keys and directions are matched one by one rather than the totals
    /// subtracted: a route rebuilt when Wi-Fi reconnects starts again from
    /// zero, and in a total that drop would cancel out traffic on every other
    /// route. A counter that went backwards, or a key in only one set, is left
    /// out of this poll, unless `wrapsAt` says the counter is that many bits
    /// wide and so came round past its top. nil when nothing could be
    /// compared, so that a graph breaks rather than drawing zero traffic that
    /// was never measured.
    public static func between(
        _ first: [String: ByteCounts], _ second: [String: ByteCounts], seconds: Double, wrapsAt: UInt64? = nil
    ) -> NetworkRate? {
        guard seconds.isFinite, seconds > 0 else { return nil }
        var received: UInt64 = 0
        var sent: UInt64 = 0
        var compared = false
        func growth(_ before: UInt64, _ now: UInt64) -> UInt64? {
            if now >= before { return now - before }
            guard let wrapsAt, before < wrapsAt, now < wrapsAt else { return nil }
            // A wrap brings a counter that was near the top back near zero.
            // An interface that was removed and made again under the same
            // name between two polls also starts low, but its old counter
            // need not have been near the top, and taken as a wrap it would
            // read as gigabytes; only a growth under half the width is taken.
            let growth = wrapsAt - before + now
            return growth < wrapsAt / 2 ? growth : nil
        }
        for (key, now) in second {
            guard let before = first[key] else { continue }
            if let delta = growth(before.received, now.received) {
                received &+= delta
                compared = true
            }
            if let delta = growth(before.sent, now.sent) {
                sent &+= delta
                compared = true
            }
        }
        guard compared else { return nil }
        return NetworkRate(receivedPerSecond: Double(received) / seconds, sentPerSecond: Double(sent) / seconds)
    }
}

/// Which network interfaces carry traffic of their own.
public enum NetworkInterfaces {
    /// Loopback never leaves the Mac. Tunnels (`utun`, `ipsec`, `ppp`, `gif`,
    /// `stf`) carry traffic that the physical interface under them carries
    /// again, encrypted, and bridges and the virtual machine interfaces carry
    /// traffic that their member interfaces also count; counting any of them
    /// would count the same bytes twice.
    private static let excludedPrefixes = [
        "lo", "utun", "ipsec", "ppp", "gif", "stf", "bridge", "vmenet", "pktap", "anpi", "XHC",
    ]

    public static func countsTraffic(_ name: String) -> Bool {
        !name.isEmpty && !excludedPrefixes.contains { name.hasPrefix($0) }
    }
}

/// The counters of every network interface, from the routing socket's
/// interface list.
public enum InterfaceTraffic {
    /// Where the counters come round to zero. The `RTM_IFINFO2` messages have
    /// 64-bit fields, but for an app that is not part of macOS the kernel
    /// rounds the figures to kilobytes and cuts them to 32 bits, so they wrap
    /// every 4 GiB. `NetworkRate.between` undoes one wrap between two polls
    /// when less than 2 GiB went through; more than that through one
    /// interface between two polls is lost.
    public static let wrapsAt: UInt64 = 1 << 32

    /// Keyed by interface name, for the interfaces `NetworkInterfaces`
    /// counts. nil when the kernel refused the request.
    public static func sample() -> [String: ByteCounts]? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var buffer: [UInt8] = []
        var length = 0
        // An interface can appear between asking for the size and reading.
        var attempts = 0
        while true {
            attempts += 1
            guard sysctl(&mib, UInt32(mib.count), nil, &length, nil, 0) == 0, length > 0 else { return nil }
            length += length / 4
            buffer = [UInt8](repeating: 0, count: length)
            if sysctl(&mib, UInt32(mib.count), &buffer, &length, nil, 0) == 0 { break }
            guard errno == ENOMEM, attempts < 3 else { return nil }
        }

        var counts: [String: ByteCounts] = [:]
        buffer.withUnsafeBytes { raw in
            var offset = 0
            let headerSize = MemoryLayout<if_msghdr>.size
            while offset + headerSize <= length {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                let messageLength = Int(header.ifm_msglen)
                guard messageLength > 0, offset + messageLength <= length else { break }
                if Int32(header.ifm_type) == RTM_IFINFO2, messageLength >= MemoryLayout<if_msghdr2>.size {
                    let message = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    if if_indextoname(UInt32(message.ifm_index), &name) != nil {
                        let interface = String(cString: name)
                        if NetworkInterfaces.countsTraffic(interface) {
                            counts[interface] = ByteCounts(received: message.ifm_data.ifi_ibytes,
                                                           sent: message.ifm_data.ifi_obytes)
                        }
                    }
                }
                offset += messageLength
            }
        }
        return counts
    }
}

/// Traffic split into the local network and the internet by the route it
/// took.
///
/// macOS keeps byte counters on every route, and the counters of the
/// per-destination routes it clones are added into the route they were cloned
/// from. So the routes through a gateway, the default route above all, hold
/// the internet, and the routes straight onto the link, the interface's own
/// subnets, hold everything that stayed on the local network. Only `nettop`
/// reports these counters; there is no public API for them. They are 64 bits
/// wide, so a counter that goes backwards was reset, not wrapped.
public struct RouteTraffic: Equatable, Sendable {
    /// Keyed by route, as `nettop` names it.
    public var internet: [String: ByteCounts]
    public var lan: [String: ByteCounts]

    public init(internet: [String: ByteCounts] = [:], lan: [String: ByteCounts] = [:]) {
        self.internet = internet
        self.lan = lan
    }

    /// The routes out of `nettop -m route` CSV output, or nil when the header
    /// is not there to say which column holds what: the format is not
    /// documented, and a guess at moved columns would draw someone else's
    /// figures.
    ///
    /// A route reads `destination -> interface [-> gateway]`. The default
    /// routes and the network routes (with a prefix length) through a gateway
    /// are the internet; the network routes with no gateway are the local
    /// network. Only the interfaces that `NetworkInterfaces` counts are read,
    /// and host routes are skipped, their traffic being in their parent's
    /// counters already.
    public static func parse(nettopCSV output: String) -> RouteTraffic? {
        let lines = output.split(whereSeparator: \.isNewline)
        guard let headerIndex = lines.firstIndex(where: { $0.contains("bytes_in") }) else { return nil }
        let header = lines[headerIndex].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard let routeColumn = header.firstIndex(of: ""),
              let inColumn = header.firstIndex(of: "bytes_in"),
              let outColumn = header.firstIndex(of: "bytes_out")
        else { return nil }

        var traffic = RouteTraffic()
        for line in lines[lines.index(after: headerIndex)...] {
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count > max(routeColumn, inColumn, outColumn),
                  let received = UInt64(fields[inColumn]), let sent = UInt64(fields[outColumn])
            else { continue }
            let route = String(fields[routeColumn])
            let parts = route.components(separatedBy: " -> ")
            guard parts.count >= 2, NetworkInterfaces.countsTraffic(parts[1]) else { continue }
            let counts = ByteCounts(received: received, sent: sent)
            if parts[0] == "default" || (parts[0].contains("/") && parts.count > 2) {
                traffic.internet[route] = counts
            } else if parts[0].contains("/") {
                traffic.lan[route] = counts
            }
        }
        return traffic
    }

    /// Runs `nettop` once. Takes a fraction of a second of CPU, more on a
    /// machine with many routes, so the caller decides how often.
    public static func sample(timeout: TimeInterval = 5) -> RouteTraffic? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        process.arguments = ["-m", "route", "-L", "1", "-n", "-x", "-J", "bytes_in,bytes_out"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let deadline = DispatchWorkItem { [process] in
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        deadline.cancel()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { return nil }
        return parse(nettopCSV: String(decoding: data, as: UTF8.self))
    }
}

/// Network rates on the ten steps of the other meters.
public enum NetworkMeter {
    /// The scale is logarithmic: a link idles at a few kilobytes a second and
    /// a download runs at tens of megabytes, and a linear scale would leave
    /// everything but the download at the bottom.
    public static let floor = 1_000.0
    public static let ceiling = 1_000_000_000.0

    /// 0 below a kilobyte a second, 100 at a gigabyte, in even steps of the
    /// logarithm between.
    public static func percent(forBytesPerSecond rate: Double) -> Double {
        guard rate.isFinite, rate > floor else { return 0 }
        return min(100, log10(rate / floor) / log10(ceiling / floor) * 100)
    }

    /// Decimal units, as network speeds are written.
    public static func format(_ bytesPerSecond: Double) -> String {
        let rate = bytesPerSecond.isFinite ? max(0, bytesPerSecond) : 0
        switch rate {
        case ..<1_000: return String(format: "%.0f B/s", rate)
        case ..<1_000_000: return String(format: "%.1f KB/s", rate / 1_000)
        case ..<1_000_000_000: return String(format: "%.1f MB/s", rate / 1_000_000)
        default: return String(format: "%.2f GB/s", rate / 1_000_000_000)
        }
    }
}

/// The run queue averaged over one, five and fifteen minutes.
public struct LoadAverage: Equatable, Sendable {
    public var one: Double
    public var five: Double
    public var fifteen: Double
    /// Cores the load is shared between.
    public var cores: Int

    public init(one: Double, five: Double, fifteen: Double, cores: Int) {
        self.one = one
        self.five = five
        self.fifteen = fifteen
        self.cores = cores
    }

    /// The one-minute figure against the number of cores: a load of 8 is
    /// full on an 8-core Mac and half on a 16-core one. Above 100 when more
    /// is waiting than the cores can run.
    public var percentOfCores: Double {
        cores > 0 ? one / Double(cores) * 100 : 0
    }

    public static func sample() -> LoadAverage? {
        var values = [Double](repeating: 0, count: 3)
        guard getloadavg(&values, 3) == 3 else { return nil }
        return LoadAverage(one: values[0], five: values[1], fifteen: values[2],
                           cores: ProcessInfo.processInfo.activeProcessorCount)
    }
}
