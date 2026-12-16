import Charts
import KilldeerCore
import SwiftUI

struct DashboardView: View {
    @ObservedObject var monitor: ProcessMonitor
    let settings: MeterSettings
    let chat: AgentChat
    let agentSettings: AgentSettings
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
            Button("Settings", systemImage: "gearshape") {
                SettingsWindow.show(settings: settings, monitor: monitor, agentSettings: agentSettings)
            }
            .fixedSize()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 13)
    }

    private var graphs: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                historyCards
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                historyCards
            }
        }
    }

    private var historyCards: some View {
        ForEach(MeterParameter.allCases, id: \.self) { parameter in
            HistoryCard(parameter: parameter, history: monitor.history,
                        temperatureAvailable: monitor.temperatureAvailable)
                .frame(minWidth: 165)
        }
    }

    private var chromeTable: some View {
        InstanceTable(title: "Chrome Instances", rows: chromeRows, currentRows: { chromeRows },
                      isWorking: monitor.isWorking, terminate: monitor.killProcess)
    }

    private var agentTable: some View {
        InstanceTable(title: "AI Agents", rows: agentRows, currentRows: { agentRows },
                      isWorking: monitor.isWorking, terminate: monitor.killProcess)
    }

    private var chromeRows: [InstanceRow] { monitor.chromeInstances.map(InstanceRow.init(chrome:)) }
    private var agentRows: [InstanceRow] { monitor.agentInstances.map(InstanceRow.init(agent:)) }
}

private struct HistoryCard: View {
    let parameter: MeterParameter
    let history: LoadHistory
    let temperatureAvailable: Bool

    private struct Point: Identifiable {
        let id: Int
        let time: Date
        let value: Double
        let segment: Int
    }

    private var color: Color {
        switch parameter {
        case .cpu: .blue
        case .temperature: .orange
        case .memory: .teal
        case .swap: .purple
        }
    }

    private var unit: String {
        switch parameter {
        case .cpu, .memory: "%"
        case .temperature: "°C"
        case .swap: "GiB"
        }
    }

    private func value(_ reading: SystemReadings) -> Double? {
        switch parameter {
        case .cpu: reading.cpuPercent
        case .temperature: reading.temperatureCelsius
        case .memory: reading.memory?.percent
        case .swap: reading.swap.map { Double($0.usedBytes) / 1_073_741_824 }
        }
    }

    var body: some View {
        var segment = 0
        let points: [Point] = zip(history.dates, history.readings).enumerated().compactMap { index, sample in
            guard let value = value(sample.1) else {
                segment += 1
                return nil
            }
            return Point(id: index, time: sample.0, value: value, segment: segment)
        }
        let latest = history.readings.last.flatMap(value)
        let lastDate = history.dates.last ?? .now
        let firstDate = min(history.dates.min() ?? lastDate, lastDate.addingTimeInterval(-1))
        let upper = max(history.dates.max() ?? lastDate, lastDate)

        VStack(alignment: .leading, spacing: 7) {
            Text(parameter.displayName).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            Text(latest.map { "\($0.formatted(.number.precision(.fractionLength(1)))) \(unit)" } ?? "—")
                .font(.title2.weight(.semibold).monospacedDigit())
            Group {
                if points.isEmpty {
                    Text(parameter == .temperature && !temperatureAvailable ? "Sensor unavailable" : "Waiting for readings")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                } else {
                    Chart(points) { point in
                        LineMark(x: .value("Time", point.time), y: .value(unit, point.value),
                                 series: .value("Segment", point.segment))
                        .foregroundStyle(color)
                        PointMark(x: .value("Time", point.time), y: .value(unit, point.value))
                            .foregroundStyle(color)
                            .symbolSize(10)
                    }
                    .chartXScale(domain: firstDate...upper)
                    .chartYScale(domain: parameter == .swap ? 0...max(1, ceil(points.map(\.value).max() ?? 0))
                                 : min(0, points.map(\.value).min() ?? 0)...max(100, points.map(\.value).max() ?? 0))
                    .chartXAxis {
                        AxisMarks(values: firstDate == upper ? [upper] : [firstDate, upper]) {
                            AxisGridLine()
                            AxisValueLabel(format: .dateTime.hour().minute().second())
                        }
                    }
                    .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) }
                }
            }
            .frame(height: 92)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary) }
    }
}

private extension CGFloat {
    func clamped(to bounds: ClosedRange<CGFloat>) -> CGFloat {
        Swift.min(Swift.max(self, bounds.lowerBound), bounds.upperBound)
    }
}
