import Foundation

/// The charts the dashboard can show, each of which the settings window turns
/// on or off.
public enum DashboardGraph: String, CaseIterable, Sendable {
    case cpu
    case cores
    case loadAverage = "load-average"
    case temperature
    case memory
    case swap
    case network
    case internet
    case lan

    public var displayName: String {
        switch self {
        case .cpu: return "CPU"
        case .cores: return "CPU per Core"
        case .loadAverage: return "Load Average"
        case .temperature: return "Temperature"
        case .memory: return "Memory"
        case .swap: return "Swap"
        case .network: return "Network"
        case .internet: return "Internet"
        case .lan: return "LAN"
        }
    }

    /// Whether the chart needs the per-route counters, which cost a `nettop`
    /// run to read.
    public var needsRouteTraffic: Bool { self == .internet || self == .lan }

    /// The hidden charts are stored rather than the shown ones, so that a
    /// chart added in a later version appears without the user turning it on.
    public static let hiddenDefaultsKey = "hiddenDashboardGraphs"

    /// The stored names this build knows.
    public static func parseHidden(_ stored: [String]?) -> Set<DashboardGraph> {
        Set((stored ?? []).compactMap(DashboardGraph.init(rawValue:)))
    }
}
