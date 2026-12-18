import Foundation

/// A figure the menu bar picture can show.
public enum MeterParameter: String, CaseIterable, Sendable {
    case cpu
    case temperature
    case memory
    case swap
    case loadAverage = "load-average"
    case busiestCore = "busiest-core"
    case networkIn = "network-in"
    case networkOut = "network-out"
    case internetIn = "internet-in"
    case internetOut = "internet-out"
    case lanIn = "lan-in"
    case lanOut = "lan-out"

    public var displayName: String {
        switch self {
        case .cpu: return "CPU"
        case .temperature: return "Temperature"
        case .memory: return "Memory"
        case .swap: return "Swap"
        case .loadAverage: return "Load Average"
        case .busiestCore: return "Busiest Core"
        case .networkIn: return "Network In"
        case .networkOut: return "Network Out"
        case .internetIn: return "Internet In"
        case .internetOut: return "Internet Out"
        case .lanIn: return "LAN In"
        case .lanOut: return "LAN Out"
        }
    }

    /// One line on what the figure is, for the settings window.
    public var summary: String {
        let scale = "on a log scale from 1 KB/s to 1 GB/s"
        switch self {
        case .cpu: return "Use of all cores together"
        case .temperature:
            return "Hottest chip sensor, \(Int(TemperatureMeter.range.lowerBound)) to \(Int(TemperatureMeter.range.upperBound)) °C"
        case .memory: return "Memory used, of the installed RAM"
        case .swap: return "Swap used, against the size of the RAM"
        case .loadAverage: return "One-minute load average, against the number of cores"
        case .busiestCore: return "Use of the single busiest core"
        case .networkIn: return "Received on every interface, \(scale)"
        case .networkOut: return "Sent on every interface, \(scale)"
        case .internetIn: return "Received through the default route, \(scale)"
        case .internetOut: return "Sent through the default route, \(scale)"
        case .lanIn: return "Received from the local network, \(scale)"
        case .lanOut: return "Sent to the local network, \(scale)"
        }
    }

    /// Whether the figure is the CPU's, which the per-core styles draw already.
    public var isCPU: Bool { self == .cpu || self == .busiestCore }

    /// Whether the figure needs the per-route counters, which cost a `nettop`
    /// run to read.
    public var needsRouteTraffic: Bool {
        switch self {
        case .internetIn, .internetOut, .lanIn, .lanOut: return true
        default: return false
        }
    }
}

/// The order the parameters are offered to a style in. A style has room for
/// one, two or a few of them and takes them from the front.
public enum MeterParameterOrder {
    /// The CPU and the temperature lead because they are what moves when a
    /// process runs away. Memory and swap climb slowly and sit high on a
    /// healthy Mac, so a one-figure picture drawn from them hardly changes.
    /// The figures added later follow, so that an order stored before they
    /// existed keeps its pictures.
    public static let `default`: [MeterParameter] = [
        .cpu, .temperature, .memory, .swap, .loadAverage, .busiestCore,
        .networkIn, .networkOut, .internetIn, .internetOut, .lanIn, .lanOut,
    ]

    /// The key the order is stored under in the user defaults, as raw values.
    public static let defaultsKey = "meterParameterOrder"

    /// The stored order made whole: names this build does not know and
    /// repeats are dropped, and whatever is missing follows in the default
    /// order, so that a value written by another build cannot hide a
    /// parameter.
    public static func parse(_ stored: [String]?) -> [MeterParameter] {
        var order: [MeterParameter] = []
        for parameter in (stored ?? []).compactMap(MeterParameter.init(rawValue:)) where !order.contains(parameter) {
            order.append(parameter)
        }
        return order + `default`.filter { !order.contains($0) }
    }

    /// `order` with `parameter` moved `offset` places, stopping at the ends.
    public static func moving(
        _ parameter: MeterParameter, by offset: Int, in order: [MeterParameter]
    ) -> [MeterParameter] {
        guard let index = order.firstIndex(of: parameter) else { return order }
        let target = min(max(0, index + offset), order.count - 1)
        guard target != index else { return order }
        var moved = order
        moved.remove(at: index)
        moved.insert(parameter, at: target)
        return moved
    }

    /// `order` with `chosen` put in the place `current` has, and `current` in
    /// the place `chosen` had: picking a figure for one part of a picture
    /// moves the figure that was there to wherever the chosen one came from,
    /// so that no other part changes.
    public static func assigning(
        _ chosen: MeterParameter, replacing current: MeterParameter, in order: [MeterParameter]
    ) -> [MeterParameter] {
        guard chosen != current,
              let chosenIndex = order.firstIndex(of: chosen),
              let currentIndex = order.firstIndex(of: current)
        else { return order }
        var assigned = order
        assigned.swapAt(chosenIndex, currentIndex)
        return assigned
    }

    /// The order the styles draw from. A Mac with no readable sensor never
    /// has a temperature, so the styles pass over it rather than spend their
    /// one place on a gauge that stays empty.
    public static func drawable(_ order: [MeterParameter], temperatureAvailable: Bool) -> [MeterParameter] {
        temperatureAvailable ? order : order.filter { $0 != .temperature }
    }
}

/// One parameter's place in a style's picture.
public struct MeterSlot: Equatable, Sendable {
    public let parameter: MeterParameter
    /// The part of the picture, as the menu names it beside the figure: there
    /// is no room in 18pt to label the picture itself.
    public let part: String
    /// The per-core styles draw the cores whatever the order says, so their
    /// tiles and bars cannot be given another figure.
    public let isFixed: Bool

    public init(_ parameter: MeterParameter, part: String, isFixed: Bool = false) {
        self.parameter = parameter
        self.part = part
        self.isFixed = isFixed
    }
}

extension MeterStyle {
    /// Which parameters the style shows and where, for `order` with the
    /// highest priority first.
    ///
    /// The two per-core styles are pictures of the cores, which only the CPU
    /// has, so the order does not move them; the heatmap's side meter takes
    /// the first parameter that is not the CPU or one of its cores, the tiles
    /// being those already.
    public func slots(order: [MeterParameter], historyRows: Int = HistoryGraph.defaultRows) -> [MeterSlot] {
        let parts: [String]
        switch self {
        case .birdWithGauge: parts = ["gauge"]
        case .flappingBird: parts = ["wing beat"]
        case .moonPhase: parts = ["moon"]
        case .weather: parts = ["weather"]
        case .ringGauge: parts = ["outer ring", "inner ring"]
        case .coffeeCup: parts = ["coffee", "steam"]
        case .coreBars:
            return [MeterSlot(.cpu, part: "bars", isFixed: true)]
        case .coreHeatmap:
            let side = order.first { !$0.isCPU }.map { MeterSlot($0, part: "side meter") }
            return [MeterSlot(.cpu, part: "tiles", isFixed: true)] + (side.map { [$0] } ?? [])
        case .historyGraph:
            parts = HistoryGraph.rowNames(count: min(HistoryGraph.clampedRows(historyRows), order.count))
        }
        return zip(order, parts).map { MeterSlot($0, part: $1) }
    }

    /// The figures the settings window offers for `slot`, out of `order`.
    public func choices(for slot: MeterSlot, order: [MeterParameter]) -> [MeterParameter] {
        if slot.isFixed { return [slot.parameter] }
        return usesCores ? order.filter { !$0.isCPU } : order
    }
}

/// One poll's figures for every parameter. nil where there was no reading.
public struct SystemReadings: Equatable, Sendable {
    public var cpuPercent: Double?
    public var temperatureCelsius: Double?
    public var memory: MemoryUsage?
    public var swap: SwapUsage?
    public var loadAverage: LoadAverage?
    /// The use of each core, in core order.
    public var corePercents: [Double]?
    /// Every interface that `NetworkInterfaces` counts.
    public var network: NetworkRate?
    /// Through the default routes.
    public var internet: NetworkRate?
    /// Through the local network's routes.
    public var lan: NetworkRate?

    public init(
        cpuPercent: Double? = nil, temperatureCelsius: Double? = nil,
        memory: MemoryUsage? = nil, swap: SwapUsage? = nil,
        loadAverage: LoadAverage? = nil, corePercents: [Double]? = nil,
        network: NetworkRate? = nil, internet: NetworkRate? = nil, lan: NetworkRate? = nil
    ) {
        self.cpuPercent = cpuPercent
        self.temperatureCelsius = temperatureCelsius
        self.memory = memory
        self.swap = swap
        self.loadAverage = loadAverage
        self.corePercents = corePercents
        self.network = network
        self.internet = internet
        self.lan = lan
    }

    /// The busiest core and its use, the core counted from 1 as Activity
    /// Monitor does.
    public var busiestCore: (core: Int, percent: Double)? {
        guard let corePercents, let index = corePercents.indices.max(by: { corePercents[$0] < corePercents[$1] })
        else { return nil }
        return (index + 1, corePercents[index])
    }

    /// The rate of a network parameter; nil for the others.
    public func rate(of parameter: MeterParameter) -> Double? {
        switch parameter {
        case .networkIn: return network?.receivedPerSecond
        case .networkOut: return network?.sentPerSecond
        case .internetIn: return internet?.receivedPerSecond
        case .internetOut: return internet?.sentPerSecond
        case .lanIn: return lan?.receivedPerSecond
        case .lanOut: return lan?.sentPerSecond
        default: return nil
        }
    }

    /// 0 through `steps`, or nil without a reading, so that a picture can
    /// tell "nothing to show" from "at the bottom of the scale".
    public func level(of parameter: MeterParameter, steps: Int = CPUMeter.steps) -> Int? {
        switch parameter {
        case .cpu: return cpuPercent.map { CPUMeter.level(forPercent: $0, steps: steps) }
        case .temperature: return TemperatureMeter.level(forCelsius: temperatureCelsius, steps: steps)
        case .memory: return memory.map { CPUMeter.level(forPercent: $0.percent, steps: steps) }
        case .swap: return swap.map { CPUMeter.level(forPercent: $0.percentOfMemory, steps: steps) }
        case .loadAverage: return loadAverage.map { CPUMeter.level(forPercent: $0.percentOfCores, steps: steps) }
        case .busiestCore: return busiestCore.map { CPUMeter.level(forPercent: $0.percent, steps: steps) }
        case .networkIn, .networkOut, .internetIn, .internetOut, .lanIn, .lanOut:
            return rate(of: parameter).map {
                CPUMeter.level(forPercent: NetworkMeter.percent(forBytesPerSecond: $0), steps: steps)
            }
        }
    }
}

/// The levels one picture is drawn from, already sorted into the picture's
/// parts by the parameter order.
public struct MeterLevels: Hashable, Sendable {
    /// The first slot's level. 0 for the per-core styles and the history
    /// graph, which do not draw it, so that it does not change their pictures'
    /// cache keys.
    public var primary: Int
    /// The second slot's level; nil for a style with one slot, and when that
    /// slot has no reading.
    public var secondary: Int?
    /// One row of `HistoryGraph` levels per slot, top row first; empty for
    /// every style but the history graph.
    public var history: [[Int?]]

    public init(primary: Int = 0, secondary: Int? = nil, history: [[Int?]] = []) {
        self.primary = primary
        self.secondary = secondary
        self.history = history
    }

    public init(style: MeterStyle, slots: [MeterSlot], readings: SystemReadings, history: LoadHistory) {
        if style.usesHistory {
            self.init(history: slots.map {
                HistoryGraph.levels(history, parameter: $0.parameter, rows: slots.count)
            })
            return
        }
        let first = slots.first.flatMap { readings.level(of: $0.parameter) }
        self.init(
            primary: style.usesCores ? 0 : first ?? 0,
            secondary: slots.dropFirst().first.flatMap { readings.level(of: $0.parameter) }
        )
    }
}

/// The menu's line for each parameter.
public enum ParameterLine {
    /// One line per parameter of `order`, in that order, each naming the part
    /// of the picture it is drawn in when it is in the picture at all.
    public static func lines(order: [MeterParameter], slots: [MeterSlot], readings: SystemReadings) -> [String] {
        order.map { parameter in
            text(parameter, readings: readings, part: slots.first { $0.parameter == parameter }?.part)
        }
    }

    /// A dash stands in for a missing reading rather than the line being
    /// dropped: a line that comes and goes moves every menu item below it.
    public static func text(_ parameter: MeterParameter, readings: SystemReadings, part: String? = nil) -> String {
        var line = parameter.displayName + " " + (figure(parameter, readings: readings) ?? "—")
        if let part { line += " — " + part }
        return line
    }

    private static func figure(_ parameter: MeterParameter, readings: SystemReadings) -> String? {
        switch parameter {
        case .cpu:
            return readings.cpuPercent.map { String(format: "%.1f%%", $0) }
        case .temperature:
            return readings.temperatureCelsius.map { String(format: "%.1f °C", $0) }
        case .memory:
            return readings.memory.map {
                String(format: "%.1f%% (%@ of %@ GB)", $0.percent, gigabytes($0.usedBytes), gigabytes($0.totalBytes, trimmed: true))
            }
        case .swap:
            // The amount first: a share of the RAM is this app's own scale,
            // and the size on disk is what every other tool reports.
            return readings.swap.map {
                String(format: "%@ (%.0f%% of RAM)", ChromeFormatting.memory($0.usedBytes), $0.percentOfMemory)
            }
        case .loadAverage:
            return readings.loadAverage.map { String(format: "%.2f, %.2f, %.2f", $0.one, $0.five, $0.fifteen) }
        case .busiestCore:
            return readings.busiestCore.map { String(format: "%.1f%% (core %d)", $0.percent, $0.core) }
        case .networkIn, .networkOut, .internetIn, .internetOut, .lanIn, .lanOut:
            return readings.rate(of: parameter).map(NetworkMeter.format)
        }
    }

    /// `trimmed` drops the decimal from a whole number, for the installed
    /// RAM, which always is one.
    private static func gigabytes(_ bytes: UInt64, trimmed: Bool = false) -> String {
        let value = Double(bytes) / 1_073_741_824
        if trimmed, abs(value - value.rounded()) < 0.05 { return String(format: "%.0f", value) }
        return String(format: "%.1f", value)
    }

    /// The figures in words, for VoiceOver on the menu bar item.
    public static func spoken(order: [MeterParameter], readings: SystemReadings) -> [String] {
        order.compactMap { parameter in
            switch parameter {
            case .cpu: return readings.cpuPercent.map { String(format: "CPU %.0f%%", $0) }
            case .temperature: return readings.temperatureCelsius.map { String(format: "%.0f degrees Celsius", $0) }
            case .memory: return readings.memory.map { String(format: "memory %.0f%%", $0.percent) }
            case .swap: return readings.swap.map { String(format: "swap %.0f%% of memory", $0.percentOfMemory) }
            case .loadAverage: return readings.loadAverage.map { String(format: "load average %.1f", $0.one) }
            case .busiestCore: return readings.busiestCore.map { String(format: "busiest core %.0f%%", $0.percent) }
            case .networkIn, .networkOut, .internetIn, .internetOut, .lanIn, .lanOut:
                return readings.rate(of: parameter).map { "\(parameter.displayName) \(NetworkMeter.format($0))" }
            }
        }
    }
}
