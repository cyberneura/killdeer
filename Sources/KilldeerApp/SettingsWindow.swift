import AppKit
import KilldeerCore
import SwiftUI

/// The window behind the menu's Settings… item. Like the licenses window it
/// is an AppKit window the menu action opens, kept so that a second press
/// brings it forward rather than opening another, and holding a SwiftUI view
/// for the controls.
@MainActor
enum SettingsWindow {
    struct Environment {
        let settings: MeterSettings
        let monitor: ProcessMonitor
        let agentSettings: AgentSettings
        let dashboardSettings: DashboardSettings
        let hotKey: DashboardHotKey
    }

    /// Set once at launch, before anything can open the window.
    static var environment: Environment?
    private static var window: NSWindow?

    static func show() {
        guard let environment else { return }
        let window = self.window ?? makeWindow(environment)
        self.window = window
        // Killdeer is an LSUIElement app with no Dock icon; without activating
        // it the window opens behind whatever the user was working in.
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private static func makeWindow(_ environment: Environment) -> NSWindow {
        let content = NSHostingView(rootView: SettingsView(
            settings: environment.settings, monitor: environment.monitor, agentSettings: environment.agentSettings,
            dashboardSettings: environment.dashboardSettings, hotKey: environment.hotKey
        ))
        let available = (NSScreen.main?.visibleFrame.height ?? 800) - 60
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: min(860, available)),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Killdeer Settings"
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 460, height: 390)
        window.contentView = content
        window.center()
        return window
    }
}

struct SettingsView: View {
    @ObservedObject var settings: MeterSettings
    @ObservedObject var monitor: ProcessMonitor
    @ObservedObject var agentSettings: AgentSettings
    @ObservedObject var dashboardSettings: DashboardSettings
    @ObservedObject var hotKey: DashboardHotKey

    var body: some View {
        Form {
            Section("AI Agent") {
                Picker("Agent", selection: $agentSettings.agent) {
                    ForEach(ChatAgent.allCases) { agent in Text(agent.title).tag(agent) }
                }
                TextField("Executable path", text: $agentSettings.executablePath, prompt: Text("Automatic"))
                TextField("Model", text: $agentSettings.modelName, prompt: Text("CLI default"))
                Text("Leave fields empty to find the CLI automatically and use its default model. Changes apply to new chats.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section("Monitoring") {
                LabeledContent("Monitoring interval") {
                    TextField("", value: Binding(
                        get: { monitor.pollingInterval },
                        set: { monitor.setPollingInterval($0) }
                    ), format: .number)
                    .accessibilityLabel("Monitoring interval in seconds")
                    .frame(width: 65)
                    Text("seconds").foregroundStyle(.secondary)
                }
                Text("Choose an interval from 0.1 to 86,400 seconds. Process lists refresh while the monitor panel is open.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section("Keyboard Shortcut") {
                Toggle("Open the dashboard with a shortcut", isOn: $hotKey.isEnabled)
                LabeledContent("Shortcut") {
                    HotKeyEditor(hotKey: hotKey)
                }
                .disabled(!hotKey.isEnabled)
                if let problem = hotKey.problem {
                    Text(problem)
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
                Text("Turn modifiers on and off with their buttons, then click the key field and press the key.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section("Dashboard Graphs") {
                ForEach(DashboardGraph.allCases, id: \.self) { graph in
                    Toggle(graph.displayName, isOn: Binding(
                        get: { dashboardSettings.isShown(graph) },
                        set: { dashboardSettings.setShown(graph, $0) }
                    ))
                }
                Text("Internet and LAN figures are read with nettop at most every 5 seconds, and only while one of their graphs is on screen or the menu bar shows one of them.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section("Menu Bar") {
                // A list of rows rather than a Picker: each row carries the
                // style's own picture at the current reading, which a radio
                // group would reduce to its text.
                ForEach(MeterStyle.allCases, id: \.self) { style in
                    Button {
                        settings.style = style
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: settings.style == style ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(settings.style == style ? Color.accentColor : Color.secondary)
                            Image(nsImage: preview(style))
                                .frame(width: 48, alignment: .center)
                            Text(style.displayName)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Text(settings.style.summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                ForEach(Array(currentSlots.enumerated()), id: \.offset) { _, slot in
                    slotRow(slot)
                }
            }
            Section("Parameters") {
                // Buttons rather than drag and drop: four rows in a grouped
                // form give dragging nothing to hold on to, and a press on an
                // arrow says where the row went.
                ForEach(Array(settings.parameterOrder.enumerated()), id: \.element) { index, parameter in
                    HStack(spacing: 10) {
                        Text("\(index + 1)")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(parameter.displayName)
                            Text(caption(for: parameter))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            move(parameter, by: -1)
                        } label: {
                            Image(systemName: "chevron.up")
                        }
                        .disabled(index == 0)
                        .accessibilityLabel("Move \(parameter.displayName) up")
                        Button {
                            move(parameter, by: 1)
                        } label: {
                            Image(systemName: "chevron.down")
                        }
                        .disabled(index == settings.parameterOrder.count - 1)
                        .accessibilityLabel("Move \(parameter.displayName) down")
                    }
                    // Borderless, or a press anywhere in a form row presses
                    // the row's first button.
                    .buttonStyle(.borderless)
                }
                Text("A style shows as many of these as it has room for, starting from the top. Choosing a figure for a part of the picture above swaps it with the figure that was there.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Picker("History graph rows", selection: $settings.historyRows) {
                    ForEach(Array(HistoryGraph.rowChoices), id: \.self) { rows in
                        Text("\(rows)").tag(rows)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 460, idealWidth: 480)
    }

    /// The style's picture at the machine's current reading, as the menu bar
    /// would show it now. Not from the cache: the previews are drawn for one
    /// open window, and the cache is sized for the one picture the status
    /// item shows.
    private func preview(_ style: MeterStyle) -> NSImage {
        MeterArt.image(for: MeterFrame(style: style, monitor: monitor, settings: settings, flapFrame: 0, warning: false))
    }

    private var currentSlots: [MeterSlot] {
        settings.slots(for: settings.style, temperatureAvailable: monitor.temperatureAvailable)
    }

    /// One part of the chosen style's picture, with the figure it shows.
    @ViewBuilder
    private func slotRow(_ slot: MeterSlot) -> some View {
        let title = slot.part.prefix(1).uppercased() + slot.part.dropFirst()
        if slot.isFixed {
            LabeledContent(title) { Text("CPU, one per core") }
        } else {
            let drawable = settings.drawableOrder(temperatureAvailable: monitor.temperatureAvailable)
            Picker(title, selection: Binding(
                get: { slot.parameter },
                set: { chosen in
                    settings.parameterOrder = MeterParameterOrder.assigning(
                        chosen, replacing: slot.parameter, in: settings.parameterOrder
                    )
                }
            )) {
                ForEach(settings.style.choices(for: slot, order: drawable), id: \.self) { parameter in
                    Text(parameter.displayName).tag(parameter)
                }
            }
        }
    }

    private func caption(for parameter: MeterParameter) -> String {
        if parameter == .temperature, !monitor.temperatureAvailable {
            return "No readable sensor on this Mac, so the styles skip it"
        }
        return parameter.summary
    }

    private func move(_ parameter: MeterParameter, by offset: Int) {
        settings.parameterOrder = MeterParameterOrder.moving(parameter, by: offset, in: settings.parameterOrder)
    }
}

/// Modifier buttons and a key field. Recording a whole combination as it is
/// pressed fails for one that another app has registered, since that app gets
/// the keys first, so the modifiers are toggled by hand and only the last key
/// is pressed.
private struct HotKeyEditor: View {
    @ObservedObject var hotKey: DashboardHotKey

    var body: some View {
        HStack(spacing: 4) {
            ForEach(HotKey.Modifiers.ordered, id: \.symbol) { entry in
                let isOn = hotKey.draft.modifiers.contains(entry.modifier)
                Button {
                    var key = hotKey.draft
                    if isOn {
                        key.modifiers.remove(entry.modifier)
                    } else {
                        key.modifiers.insert(entry.modifier)
                    }
                    hotKey.propose(key)
                } label: {
                    Text(entry.symbol)
                        .frame(minWidth: 18)
                }
                .buttonStyle(.bordered)
                .tint(isOn ? .accentColor : nil)
                .background(isOn ? Color.accentColor.opacity(0.35) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .accessibilityLabel(entry.name)
                .accessibilityValue(isOn ? "On" : "Off")
            }
            Button {
                hotKey.isCapturing ? hotKey.endCapture() : hotKey.beginCapture()
            } label: {
                Text(hotKey.isCapturing ? "Press a key…" : DashboardHotKey.keyName(hotKey.draft.keyCode))
                    .frame(minWidth: 90)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("Key")
            .accessibilityHint("Click, then press the key the shortcut ends in. Escape cancels.")
        }
    }
}
