import Charts
import KilldeerCore
import SwiftUI

struct DashboardView: View {
    static let defaultHeight: CGFloat = 900

    @ObservedObject var monitor: ProcessMonitor
    @ObservedObject var dashboardSettings: DashboardSettings
    let chat: AgentChat
    let agentSettings: AgentSettings
    @State private var chromeSortOrder = InstanceTable.defaultSortOrder
    @State private var agentSortOrder = InstanceTable.defaultSortOrder
    @State private var showsChat = false
    @State private var chatWidth: CGFloat?
    @GestureState private var chatDrag: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            GeometryReader { geometry in
                let available = max(0, geometry.size.width - 8)
                let maximum = available - min(480, available * 2 / 3)
                let minimum = min(260, maximum)
                let defaultWidth = geometry.size.width / 3
                let base = (chatWidth ?? defaultWidth).clamped(to: minimum...maximum)
                let visible = (base - chatDrag).clamped(to: minimum...maximum)

                HStack(spacing: 0) {
                    readingsPane
                    if showsChat {
                        chatDivider(width: visible, base: base, bounds: minimum...maximum)
                        AgentPane(chat: chat, settings: agentSettings, hasLoadSample: monitor.processScanDate != nil) {
                            showsChat = false
                        }
                        .frame(width: visible)
                    }
                }
            }
        }
        .background(.background)
    }

    private var readingsPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                graphs
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 14) {
                        chromeTable.frame(minWidth: 340)
                        agentTable.frame(minWidth: 340)
                    }
                    VStack(spacing: 14) {
                        chromeTable
                        agentTable
                    }
                }
                ProcessTable(processes: monitor.processes, currentProcesses: { monitor.processes },
                             isWorking: monitor.isWorking,
                             terminate: monitor.killProcess)
            }
            .padding(18)
        }
        .frame(maxWidth: .infinity)
    }

    private func chatDivider(width: CGFloat, base: CGFloat, bounds: ClosedRange<CGFloat>) -> some View {
        ZStack {
            Rectangle()
                .fill(.quaternary)
                .frame(width: 1)
                .frame(maxHeight: .infinity)
            Capsule()
                .fill(.secondary)
                .frame(width: 3, height: 22)
        }
        .frame(width: 8)
        .contentShape(Rectangle())
        .gesture(DragGesture(coordinateSpace: .global)
            .updating($chatDrag) { value, translation, _ in translation = value.translation.width }
            .onEnded { value in chatWidth = (base - value.translation.width).clamped(to: bounds) }
        )
        .accessibilityLabel("Chat pane width")
        .accessibilityValue("\(Int(width)) points")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: chatWidth = (width + 24).clamped(to: bounds)
            case .decrement: chatWidth = (width - 24).clamped(to: bounds)
            @unknown default: break
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("System Monitor").font(.title2.weight(.semibold))
                Text([monitor.statusText, monitor.strain.menuText].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(monitor.isWarning ? Color.orange : .secondary)
                    .lineLimit(2)
            }
            Spacer()
            Button("Scan Now", systemImage: "arrow.clockwise", action: monitor.scanNow)
                .disabled(monitor.isScanning || monitor.isWorking)
            Button("AI Agent", systemImage: "sidebar.right") {
                showsChat.toggle()
            }
            .buttonStyle(.borderedProminent)
            .accessibilityValue(showsChat ? "Open" : "Closed")
            Button("Settings", systemImage: "gearshape", action: SettingsWindow.show)
            .fixedSize()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 13)
    }

    @ViewBuilder
    private var graphs: some View {
        let shown = dashboardSettings.visibleGraphs
        if !shown.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], spacing: 12) {
                ForEach(shown, id: \.self) { graph in
                    if graph == .cores {
                        CoreHeatmapCard(history: monitor.history)
                    } else {
                        HistoryCard(spec: GraphSpec(graph, temperatureAvailable: monitor.temperatureAvailable),
                                    history: monitor.history)
                    }
                }
            }
        }
    }

    private var chromeTable: some View {
        InstanceTable(title: "Chrome Instances", rows: monitor.chromeInstances.map(InstanceRow.init(chrome:)),
                      sortOrder: $chromeSortOrder, isWorking: monitor.isWorking, terminate: monitor.killInstanceProcess)
    }

    private var agentTable: some View {
        InstanceTable(title: "AI Agents", rows: monitor.agentInstances.map(InstanceRow.init(agent:)),
                      sortOrder: $agentSortOrder, isWorking: monitor.isWorking, terminate: monitor.killInstanceProcess)
    }
}

/// What one chart draws: one line per series, on a scale of its own.
private struct GraphSpec {
    struct Series {
        let name: String
        let color: Color
        let value: (SystemReadings) -> Double?
    }

    let title: String
    let series: [Series]
    let format: (Double) -> String
    /// The vertical scale for the values on screen.
    let domain: ([Double]) -> ClosedRange<Double>
    let emptyText: String
    /// A line under the figure, for what does not fit in the chart.
    var detail: (SystemReadings) -> String? = { _ in nil }

    init(title: String, series: [Series], format: @escaping (Double) -> String,
         domain: @escaping ([Double]) -> ClosedRange<Double>, emptyText: String = "Waiting for readings",
         detail: @escaping (SystemReadings) -> String? = { _ in nil }) {
        self.title = title
        self.series = series
        self.format = format
        self.domain = domain
        self.emptyText = emptyText
        self.detail = detail
    }

    private static func percentDomain(_ values: [Double]) -> ClosedRange<Double> {
        min(0, values.min() ?? 0)...max(100, values.max() ?? 0)
    }

    private static func rateDomain(_ values: [Double]) -> ClosedRange<Double> {
        0...max(10_000, (values.max() ?? 0) * 1.1)
    }

    private static func rates(_ received: @escaping (SystemReadings) -> NetworkRate?) -> [Series] {
        [Series(name: "In", color: .green, value: { received($0)?.receivedPerSecond }),
         Series(name: "Out", color: .pink, value: { received($0)?.sentPerSecond })]
    }

    init(_ graph: DashboardGraph, temperatureAvailable: Bool) {
        let percent: (Double) -> String = { "\($0.formatted(.number.precision(.fractionLength(1)))) %" }
        switch graph {
        case .cpu:
            self.init(title: graph.displayName, series: [Series(name: "CPU", color: .blue, value: \.cpuPercent)],
                      format: percent, domain: Self.percentDomain)
        case .loadAverage:
            self.init(title: graph.displayName,
                      series: [Series(name: "1 min", color: .indigo, value: { $0.loadAverage?.one })],
                      format: { $0.formatted(.number.precision(.fractionLength(2))) },
                      domain: { 0...max(1, ($0.max() ?? 0) * 1.1) },
                      detail: { reading in
                          reading.loadAverage.map {
                              String(format: "5 min %.2f · 15 min %.2f · %d cores", $0.five, $0.fifteen, $0.cores)
                          }
                      })
        case .temperature:
            self.init(title: graph.displayName,
                      series: [Series(name: "Temperature", color: .orange, value: \.temperatureCelsius)],
                      format: { "\($0.formatted(.number.precision(.fractionLength(1)))) °C" },
                      domain: Self.percentDomain,
                      emptyText: temperatureAvailable ? "Waiting for readings" : "Sensor unavailable")
        case .memory:
            self.init(title: graph.displayName, series: [Series(name: "Memory", color: .teal, value: { $0.memory?.percent })],
                      format: percent, domain: Self.percentDomain)
        case .swap:
            self.init(title: graph.displayName,
                      series: [Series(name: "Swap", color: .purple,
                                      value: { $0.swap.map { Double($0.usedBytes) / 1_073_741_824 } })],
                      format: { "\($0.formatted(.number.precision(.fractionLength(1)))) GiB" },
                      domain: { 0...max(1, ceil($0.max() ?? 0)) })
        case .network:
            self.init(title: graph.displayName, series: Self.rates(\.network), format: NetworkMeter.format,
                      domain: Self.rateDomain)
        case .internet:
            self.init(title: graph.displayName, series: Self.rates(\.internet), format: NetworkMeter.format,
                      domain: Self.rateDomain, emptyText: "Read every 5 seconds or more")
        case .lan:
            self.init(title: graph.displayName, series: Self.rates(\.lan), format: NetworkMeter.format,
                      domain: Self.rateDomain, emptyText: "Read every 5 seconds or more")
        case .cores:
            self.init(title: graph.displayName, series: [], format: percent, domain: Self.percentDomain)
        }
    }
}

private struct GraphCardFrame<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary) }
    }
}

private struct HistoryCard: View {
    let spec: GraphSpec
    let history: LoadHistory

    private struct Point: Identifiable {
        let id: String
        let time: Date
        let value: Double
        /// The series and the unbroken run of readings within it, so that a
        /// missing reading breaks the line.
        let line: String
        let color: Color
    }

    private var points: [Point] {
        spec.series.flatMap { series in
            var segment = 0
            return zip(history.dates, history.readings).enumerated().compactMap { index, sample -> Point? in
                guard let value = series.value(sample.1) else {
                    segment += 1
                    return nil
                }
                return Point(id: "\(series.name)-\(index)", time: sample.0, value: value,
                             line: "\(series.name)-\(segment)", color: series.color)
            }
        }
    }

    var body: some View {
        let points = points
        let latest = history.readings.last
        let lastDate = history.dates.last ?? .now
        let firstDate = min(history.dates.min() ?? lastDate, lastDate.addingTimeInterval(-1))
        let upper = max(history.dates.max() ?? lastDate, lastDate)

        GraphCardFrame(title: spec.title) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                ForEach(spec.series, id: \.name) { series in
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        if spec.series.count > 1 {
                            Text(series.name).font(.caption.weight(.semibold)).foregroundStyle(series.color)
                        }
                        Text(latest.flatMap(series.value).map(spec.format) ?? "—")
                            .font(.title2.weight(.semibold).monospacedDigit())
                    }
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            // A blank line where a chart has no detail, so that the cards in
            // a row of the grid line up.
            Text(latest.flatMap(spec.detail) ?? " ")
                .font(.caption)
                .foregroundStyle(.secondary)
            Group {
                if points.isEmpty {
                    Text(spec.emptyText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                } else {
                    Chart(points) { point in
                        LineMark(x: .value("Time", point.time), y: .value("Value", point.value),
                                 series: .value("Line", point.line))
                        .foregroundStyle(point.color)
                        PointMark(x: .value("Time", point.time), y: .value("Value", point.value))
                            .foregroundStyle(point.color)
                            .symbolSize(10)
                    }
                    .chartXScale(domain: firstDate...upper)
                    .chartYScale(domain: spec.domain(points.map(\.value)))
                    .chartXAxis {
                        AxisMarks(values: firstDate == upper ? [upper] : [firstDate, upper]) {
                            AxisGridLine()
                            AxisValueLabel(format: .dateTime.hour().minute().second())
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                            AxisGridLine()
                            AxisValueLabel { if let number = value.as(Double.self) { Text(spec.format(number)) } }
                        }
                    }
                }
            }
            .frame(height: 92)
        }
    }
}

/// One row per core and one column per reading, the brighter the busier.
private struct CoreHeatmapCard: View {
    let history: LoadHistory

    private struct Cell: Identifiable {
        let id: Int
        let column: Int
        let core: Int
        let percent: Double
    }

    var body: some View {
        let readings = Array(history.readings.suffix(LoadHistory.capacity))
        let offset = LoadHistory.capacity - readings.count
        let cores = readings.compactMap { $0.corePercents?.count }.max() ?? 0
        let cells: [Cell] = readings.enumerated().flatMap { column, reading in
            (reading.corePercents ?? []).enumerated().map { core, percent in
                Cell(id: column * 1_000 + core, column: column + offset, core: core, percent: percent)
            }
        }
        let busiest = history.readings.last?.busiestCore

        GraphCardFrame(title: DashboardGraph.cores.displayName) {
            Text(busiest.map { "\($0.percent.formatted(.number.precision(.fractionLength(1)))) %" } ?? "—")
                .font(.title2.weight(.semibold).monospacedDigit())
            Text(busiest.map { "Busiest: core \($0.core) of \(cores)" } ?? " ")
                .font(.caption)
                .foregroundStyle(.secondary)
            Group {
                if cells.isEmpty {
                    Text("Waiting for readings")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                } else {
                    Chart(cells) { cell in
                        RectangleMark(xStart: .value("Reading", cell.column), xEnd: .value("Reading", cell.column + 1),
                                      yStart: .value("Core", cell.core), yEnd: .value("Core", cell.core + 1))
                        .foregroundStyle(Color.blue.opacity(0.08 + 0.92 * min(max(cell.percent, 0), 100) / 100))
                    }
                    .chartXScale(domain: 0...LoadHistory.capacity)
                    .chartYScale(domain: 0...max(1, cores))
                    .chartXAxis(.hidden)
                    .chartYAxis {
                        AxisMarks(position: .leading, values: [0, max(1, cores)]) { value in
                            AxisValueLabel { if let core = value.as(Int.self) { Text(core == 0 ? "1" : "\(core)") } }
                        }
                    }
                    .accessibilityLabel("Use of each core over the last \(readings.count) readings")
                }
            }
            .frame(height: 92)
        }
    }
}

private extension CGFloat {
    func clamped(to bounds: ClosedRange<CGFloat>) -> CGFloat {
        Swift.min(Swift.max(self, bounds.lowerBound), bounds.upperBound)
    }
}
