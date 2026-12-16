import AppKit
import KilldeerCore
import SwiftUI

struct InstanceRow: Identifiable {
    enum ID: Hashable {
        case process(ProcessIdentity)
        case orphans(String)
    }

    enum Source {
        case chrome(ChromeInstance)
        case agent(AgentInstance)
    }

    let id: ID
    let name: String
    let detail: String
    let pid: pid_t?
    let cpu: Double
    let memory: UInt64
    let source: Source

    init(chrome instance: ChromeInstance) {
        id = instance.browser.map { .process($0.identity) } ?? .orphans(instance.id)
        name = instance.displayName
        let profile = instance.isOrphaned ? "Orphaned helpers" : instance.profileDescription
        detail = instance.isHeadless ? "\(profile) · Headless" : profile
        pid = instance.browser?.identity.pid
        cpu = instance.totalCPUPercent
        memory = instance.totalResidentMemoryBytes
        source = .chrome(instance)
    }

    init(agent instance: AgentInstance) {
        id = .process(instance.root.identity)
        name = instance.kind.displayName
        detail = instance.directoryName ?? instance.launchedBy ?? "—"
        pid = instance.root.identity.pid
        cpu = instance.totalCPUPercent
        memory = instance.totalResidentMemoryBytes
        source = .agent(instance)
    }
}

struct InstanceTable: View {
    let title: String
    let rows: [InstanceRow]
    let isWorking: Bool
    let terminate: (ProcessSnapshot) -> Void

    @State private var expanded: InstanceRow.ID?
    @State private var pending: InstanceProcess?
    @State private var selectedProcess: ProcessIdentity?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionTitle(title: title, count: rows.count)
            Table(rows) {
                TableColumn("Name") { row in Text(row.name).help(row.name) }
                TableColumn("Profile / Session") { row in Text(row.detail).help(row.detail) }
                TableColumn("PID") { row in Text(row.pid.map(String.init) ?? "—").monospacedDigit() }
                    .width(48)
                TableColumn("CPU %") { row in Text(percent(row.cpu)).monospacedDigit() }
                    .width(53)
                TableColumn("RAM") { row in Text(ChromeFormatting.memory(row.memory)).monospacedDigit() }
                    .width(68)
                TableColumn("Details") { row in
                    Button {
                        expanded = expanded == row.id ? nil : row.id
                        selectedProcess = nil
                    } label: {
                        Image(systemName: expanded == row.id ? "chevron.down" : "chevron.right")
                    }
                    .buttonStyle(.borderless)
                    .help("Show or hide instance details")
                    .accessibilityLabel(expanded == row.id ? "Hide details for \(row.name)" : "Show details for \(row.name)")
                }
                .width(45)
            }
            .overlay {
                if rows.isEmpty { Text("No instances detected").foregroundStyle(.secondary).allowsHitTesting(false) }
            }
            .frame(height: 143)

            if let row = rows.first(where: { $0.id == expanded }) {
                details(for: row)
            }
        }
        .alert("Terminate process?", isPresented: Binding(
            get: { pending != nil },
            set: { if !$0 { pending = nil } }
        ), presenting: pending) { process in
            Button("Terminate", role: .destructive) { terminate(process.snapshot) }
            Button("Cancel", role: .cancel) {}
        } message: { process in
            Text("\(process.snapshot.name) · PID \(process.id.pid)")
        }
    }

    @ViewBuilder
    private func details(for row: InstanceRow) -> some View {
        switch row.source {
        case .chrome(let instance):
            VStack(alignment: .leading, spacing: 7) {
                instanceHeading(row, context: instance.userDataDirectory,
                                launchedBy: instance.launchedBy, startedAt: instance.startTime)
                ForEach(instance.claudeInChromeDevices, id: \.profileDirectory) { device in
                    HStack(alignment: .firstTextBaseline) {
                        Text(device.menuText)
                            .font(.caption)
                            .textSelection(.enabled)
                        Spacer()
                        Button("Copy Claude in Chrome ID", systemImage: "doc.on.doc") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(device.deviceID, forType: .string)
                        }
                        .labelStyle(.iconOnly)
                        .help("Copy Claude in Chrome ID")
                    }
                }
                // A running browser shuts down its own helpers. For an orphan
                // group, each helper can be terminated separately.
                let processes = instance.browser.map { [$0] } ?? instance.helpers
                processDetails(processes.map {
                    InstanceProcess(snapshot: $0.snapshot, name: $0.role.displayName, cpu: $0.cpuPercent)
                })
            }
            .padding(10)
            .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
        case .agent(let instance):
            VStack(alignment: .leading, spacing: 7) {
                instanceHeading(row, context: instance.workingDirectory,
                                launchedBy: instance.launchedBy, startedAt: instance.startTime)
                processDetails(instance.allProcesses.map {
                    InstanceProcess(snapshot: $0.snapshot, name: $0.displayName, cpu: $0.cpuPercent)
                })
            }
            .padding(10)
            .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func instanceHeading(
        _ row: InstanceRow, context: String?, launchedBy: String?, startedAt: Date?
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(row.name).font(.subheadline.weight(.semibold))
            if let context {
                Text(context).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            let details = [
                launchedBy.map { "Launched by \($0)" },
                startedAt.map { "Started \(ChromeFormatting.relativeTime($0))" }
            ].compactMap { $0 }
            if !details.isEmpty {
                Text(details.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func processDetails(_ processes: [InstanceProcess]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Table(processes, selection: $selectedProcess) {
                TableColumn("Process") { process in
                    Text(process.name).help(process.snapshot.executablePath)
                }
                TableColumn("PID") { process in Text(String(process.id.pid)).monospacedDigit() }.width(48)
                TableColumn("CPU %") { process in Text(percent(process.cpu)).monospacedDigit() }.width(53)
                TableColumn("RAM") { process in
                    Text(ChromeFormatting.memory(process.snapshot.residentMemoryBytes)).monospacedDigit()
                }.width(68)
            }
            .frame(height: processes.count == 1 ? 60 : 132)
            let target = processes.count == 1 ? processes.first : processes.first { $0.id == selectedProcess }
            if let path = target?.snapshot.executablePath, !path.isEmpty {
                Text(path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Button("Terminate…") { pending = target }
                .disabled(isWorking || target == nil)
        }
    }

    private struct InstanceProcess: Identifiable {
        let snapshot: ProcessSnapshot
        let name: String
        let cpu: Double

        var id: ProcessIdentity { snapshot.identity }
    }
}

struct ProcessTable: View {
    let processes: [ProcessFinding]
    let isWorking: Bool
    let terminate: (ProcessFinding) -> Void
    @State private var order = [KeyPathComparator(\Row.cpu, order: .reverse)]
    @State private var selection: ProcessIdentity?
    @State private var pending: ProcessFinding?

    private struct Row: Identifiable {
        let finding: ProcessFinding
        var id: ProcessIdentity { finding.process.identity }
        var name: String { finding.process.name }
        var pid: pid_t { id.pid }
        var cpu: Double { finding.cpuPercent }
        var memory: UInt64 { finding.process.residentMemoryBytes }
        var memoryPercent: Double { Double(memory) / Double(ProcessInfo.processInfo.physicalMemory) * 100 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                SectionTitle(title: "All Processes", count: processes.count)
                Spacer()
                Button("Terminate…") {
                    pending = processes.first { $0.process.identity == selection }
                }
                .disabled(isWorking || !processes.contains { $0.process.identity == selection })
            }
            let rows = processes.map { Row(finding: $0) }
                .sorted(using: order + [KeyPathComparator(\Row.pid)])
            Table(rows, selection: $selection, sortOrder: $order) {
                TableColumn("Process", value: \.name) { row in
                    Text(row.name)
                        .foregroundStyle(row.finding.isRunaway ? Color.orange : .primary)
                        .help(row.finding.process.executablePath)
                }
                TableColumn("PID", value: \.pid) { row in Text(String(row.pid)).monospacedDigit() }
                    .width(min: 53, ideal: 70)
                TableColumn("CPU %", value: \.cpu) { row in Text(percent(row.cpu)).monospacedDigit() }
                    .width(min: 60, ideal: 88)
                TableColumn("RAM", value: \.memory) { row in Text(ChromeFormatting.memory(row.memory)).monospacedDigit() }
                    .width(min: 62, ideal: 96)
                TableColumn("RAM %", value: \.memoryPercent) { row in Text(percent(row.memoryPercent)).monospacedDigit() }
                    .width(min: 60, ideal: 88)
            }
            .frame(height: 350)
        }
        .alert("Terminate process?", isPresented: Binding(
            get: { pending != nil },
            set: { if !$0 { pending = nil } }
        ), presenting: pending) { finding in
            Button("Terminate", role: .destructive) { terminate(finding) }
            Button("Cancel", role: .cancel) {}
        } message: { finding in
            Text("\(finding.process.name) · PID \(finding.process.identity.pid)")
        }
    }
}

private struct SectionTitle: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.headline)
            Text(count.formatted()).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
        }
    }
}

private func percent(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(1)))
}
