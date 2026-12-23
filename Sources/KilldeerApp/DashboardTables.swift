import AppKit
import KilldeerCore
import SwiftUI

struct InstanceRow: Identifiable {
    enum ID: Hashable, Sendable {
        case chrome(ProcessIdentity)
        case agent(ProcessIdentity)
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

    fileprivate var sortablePID: pid_t { pid ?? 0 }

    fileprivate var terminationTargets: [InstanceProcess] {
        switch source {
        case .chrome(let instance):
            // Browsers shut down their own helpers. Orphaned helpers are separate targets.
            (instance.browser.map { [$0] } ?? instance.helpers).map {
                InstanceProcess(snapshot: $0.snapshot, name: $0.role.displayName, cpu: $0.cpuPercent)
            }
        case .agent(let instance):
            instance.allProcesses.map {
                InstanceProcess(snapshot: $0.snapshot, name: $0.displayName, cpu: $0.cpuPercent)
            }
        }
    }

    /// Also asked again just before signalling, so a process this app may not
    /// signal, such as a root child an agent started through sudo, is never
    /// a target.
    func containsTerminationTarget(_ identity: ProcessIdentity) -> Bool {
        terminationTargets.contains { $0.id == identity && $0.snapshot.canTerminate }
    }

    init(chrome instance: ChromeInstance) {
        id = instance.browser.map { .chrome($0.identity) } ?? .orphans(instance.id)
        name = instance.displayName
        let profile = instance.isOrphaned ? "Orphaned helpers" : instance.profileDescription
        detail = instance.isHeadless ? "\(profile) · Headless" : profile
        pid = instance.browser?.identity.pid
        cpu = instance.totalCPUPercent
        memory = instance.totalResidentMemoryBytes
        source = .chrome(instance)
    }

    init(agent instance: AgentInstance) {
        id = .agent(instance.root.identity)
        name = instance.kind.displayName
        detail = instance.directoryName ?? instance.launchedBy ?? "—"
        pid = instance.root.identity.pid
        cpu = instance.totalCPUPercent
        memory = instance.totalResidentMemoryBytes
        source = .agent(instance)
    }
}

private struct InstanceProcess: Identifiable {
    let snapshot: ProcessSnapshot
    let name: String
    let cpu: Double

    var id: ProcessIdentity { snapshot.identity }
}

struct InstanceTable: View {
    static let defaultSortOrder = [KeyPathComparator(\InstanceRow.cpu, order: .reverse)]

    let title: String
    let rows: [InstanceRow]
    @Binding var sortOrder: [KeyPathComparator<InstanceRow>]
    let isWorking: Bool
    let terminate: (ProcessIdentity, InstanceRow.ID) -> Void

    @State private var hoveredRows: [InstanceRow]?
    @State private var isHovering = false
    @State private var expanded: InstanceRow.ID?
    @State private var pending: (instance: InstanceRow.ID, process: InstanceProcess)?
    @State private var selectedProcess: ProcessIdentity?

    var body: some View {
        let displayedRows = (hoveredRows ?? rows).sorted(using: sortOrder)
        VStack(alignment: .leading, spacing: 7) {
            SectionTitle(title: title, count: displayedRows.count)
            Table(displayedRows, sortOrder: $sortOrder) {
                TableColumn("Name", value: \.name) { row in Text(row.name).help(row.name) }
                TableColumn("Profile / Session", value: \.detail) { row in Text(row.detail).help(row.detail) }
                TableColumn("PID", value: \.sortablePID) { row in Text(row.pid.map(String.init) ?? "—").monospacedDigit() }
                    .width(48)
                TableColumn("CPU %", value: \.cpu) { row in Text(percent(row.cpu)).monospacedDigit() }
                    .width(53)
                TableColumn("RAM", value: \.memory) { row in Text(ChromeFormatting.memory(row.memory)).monospacedDigit() }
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
                if displayedRows.isEmpty {
                    Text("No instances detected").foregroundStyle(.secondary).allowsHitTesting(false)
                }
            }
            .frame(height: 143)

            if let row = displayedRows.first(where: { $0.id == expanded }) {
                details(for: row)
            }
        }
        .onHover { hovering in
            isHovering = hovering
            hoveredRows = hovering && !rows.isEmpty ? rows : nil
        }
        .onChange(of: rows.isEmpty) { _, isEmpty in
            if isHovering, hoveredRows == nil, !isEmpty { hoveredRows = rows }
        }
        .onDisappear {
            isHovering = false
            hoveredRows = nil
        }
        .alert("Terminate process?", isPresented: Binding(
            get: { pending != nil },
            set: { if !$0 { pending = nil } }
        ), presenting: pending) { target in
            Button("Terminate", role: .destructive) {
                terminate(target.process.id, target.instance)
            }
            Button("Cancel", role: .cancel) {}
        } message: { target in
            Text("\(target.process.snapshot.name) · PID \(target.process.id.pid)")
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
                processDetails(row.terminationTargets, instance: row.id)
            }
            .padding(10)
            .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
        case .agent(let instance):
            VStack(alignment: .leading, spacing: 7) {
                instanceHeading(row, context: instance.workingDirectory,
                                launchedBy: instance.launchedBy, startedAt: instance.startTime)
                processDetails(row.terminationTargets, instance: row.id)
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

    private func processDetails(_ processes: [InstanceProcess], instance: InstanceRow.ID) -> some View {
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
            let liveRow = rows.first { $0.id == instance }
            let canTerminate = target.map { liveRow?.containsTerminationTarget($0.id) ?? false } ?? false
            Button("Terminate…") {
                if let target { pending = (instance, target) }
            }
            .disabled(isWorking || !canTerminate)
        }
    }
}

struct ProcessTable: View {
    let processes: [ProcessFinding]
    let currentProcesses: () -> [ProcessFinding]
    let isWorking: Bool
    let terminate: (ProcessFinding) -> Void

    private enum Layout: String, CaseIterable {
        case flat = "Flat"
        case tree = "Tree"
    }

    @State private var hoveredProcesses: [ProcessFinding]?
    @State private var isHovering = false
    @State private var layout: Layout = .flat
    @State private var search = ""
    @State private var collapsed: Set<ProcessIdentity> = []
    @State private var order = [KeyPathComparator(\Row.cpu, order: .reverse)]
    @State private var selection: ProcessIdentity?
    @State private var pending: ProcessFinding?

    private struct Row: Identifiable {
        let finding: ProcessFinding
        var depth = 0
        var hasChildren = false
        var id: ProcessIdentity { finding.process.identity }
        var name: String { finding.process.name }
        var pid: pid_t { id.pid }
        var cpu: Double { finding.cpuPercent }
        var memory: UInt64 { finding.process.residentMemoryBytes }
        var memoryPercent: Double { Double(memory) / Double(ProcessInfo.processInfo.physicalMemory) * 100 }
    }

    var body: some View {
        let displayedProcesses = hoveredProcesses ?? processes
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = query.isEmpty ? nil : Set(displayedProcesses.lazy.filter {
            ProcessList.matches($0.process, query: query)
        }.map(\.process.identity))
        let rows = displayRows(displayedProcesses, matching: matching)
        let target = rows.first { $0.id == selection }?.id
        let live = target.flatMap { id in processes.first { $0.process.identity == id } }
        let canTerminate = live?.process.canTerminate ?? false

        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                SectionTitle(title: "All Processes", count: matching?.count ?? displayedProcesses.count)
                    .fixedSize()
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    TextField("Search…", text: $search)
                        .textFieldStyle(.plain)
                        .accessibilityLabel("Search processes")
                        .help("Search by process name, PID, or executable path")
                    if !search.isEmpty {
                        Button("Clear search", systemImage: "xmark.circle.fill") { search = "" }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                    }
                }
                .padding(6)
                .frame(maxWidth: .infinity)
                .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 5))
                Picker("Process layout", selection: $layout) {
                    ForEach(Layout.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Button("Terminate") { pending = currentProcesses().first { $0.process.identity == target } }
                    .disabled(isWorking || !canTerminate)
                    .help(live.flatMap { finding in
                        finding.process.canTerminate ? nil
                            : "Owned by \(UserNames.shared.displayName(for: finding.process.userID)); Killdeer cannot terminate it"
                    } ?? "Terminate the selected process")
                    .fixedSize()
            }
            Table(rows, selection: $selection, sortOrder: $order) {
                TableColumn("Process", value: \.name) { row in
                    processCell(row, matching: matching)
                }
                .width(min: 155, ideal: 220)
                TableColumn("PID", value: \.pid) { row in Text(String(row.pid)).monospacedDigit() }
                    .width(min: 53, ideal: 64, max: 75)
                TableColumn("CPU %", value: \.cpu) { row in Text(percent(row.cpu)).monospacedDigit() }
                    .width(min: 60, ideal: 68, max: 76)
                TableColumn("RAM", value: \.memory) { row in Text(ChromeFormatting.memory(row.memory)).monospacedDigit() }
                    .width(min: 62, ideal: 78, max: 92)
                TableColumn("RAM %", value: \.memoryPercent) { row in Text(percent(row.memoryPercent)).monospacedDigit() }
                    .width(min: 60, ideal: 68, max: 76)
            }
            .overlay {
                if rows.isEmpty {
                    Text(matching == nil ? "No processes sampled" : "No matching processes")
                        .foregroundStyle(.secondary)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: 350)
        }
        .onHover { hovering in
            isHovering = hovering
            hoveredProcesses = hovering && !displayedProcesses.isEmpty ? displayedProcesses : nil
        }
        .onChange(of: processes.isEmpty) { _, isEmpty in
            if isHovering, hoveredProcesses == nil, !isEmpty { hoveredProcesses = processes }
        }
        .onDisappear {
            isHovering = false
            hoveredProcesses = nil
        }
        .alert("Terminate process?", isPresented: Binding(
            get: { pending != nil },
            set: { if !$0 { pending = nil } }
        ), presenting: pending) { finding in
            Button("Terminate", role: .destructive) {
                if let current = currentProcesses().first(where: { $0.process.identity == finding.process.identity }),
                   current.process.canTerminate {
                    terminate(current)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { finding in
            Text("\(finding.process.name) · PID \(finding.process.identity.pid)")
        }
    }

    private func displayRows(_ processes: [ProcessFinding], matching: Set<ProcessIdentity>?) -> [Row] {
        let candidates = layout == .tree ? processes : processes.filter { matching?.contains($0.process.identity) ?? true }
        let sorted = candidates.map { Row(finding: $0) }.sorted(using: order + [KeyPathComparator(\Row.pid)])
        if layout == .flat { return sorted }
        return ProcessList.tree(sorted.map(\.finding), matching: matching, collapsed: collapsed).map {
            Row(finding: $0.finding, depth: $0.depth, hasChildren: $0.hasChildren)
        }
    }

    private func processCell(_ row: Row, matching: Set<ProcessIdentity>?) -> some View {
        HStack(spacing: 3) {
            if layout == .tree {
                if row.hasChildren, matching == nil {
                    let isCollapsed = collapsed.contains(row.id)
                    Button {
                        if isCollapsed { collapsed.remove(row.id) } else { collapsed.insert(row.id) }
                    } label: {
                        Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .frame(width: 14)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(isCollapsed ? "Expand \(row.name)" : "Collapse \(row.name)")
                } else {
                    Color.clear.frame(width: 14, height: 1).accessibilityHidden(true)
                }
            }
            let isMatch = matching?.contains(row.id) ?? true
            Text(row.name)
                .foregroundStyle(isMatch ? (row.finding.isRunaway ? Color.orange : .primary) : .secondary)
                .help([row.name, row.finding.process.executablePath, "User: \(UserNames.shared.displayName(for: row.finding.process.userID))"]
                    .filter { !$0.isEmpty }.joined(separator: "\n"))
        }
        .padding(.leading, CGFloat(min(row.depth, 12)) * 12)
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
