import AppKit
import KilldeerCore

@MainActor
enum StatusMenu {
    static func make(
        monitor: ProcessMonitor,
        settings: MeterSettings,
        loginItem: LoginItemController,
        updater: Updater,
        openDashboardWindow: @escaping () -> Void
    ) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        for parameter in settings.parameterOrder {
            menu.addText(ParameterLine.text(parameter, readings: monitor.readings))
        }
        if let warning = monitor.strain.menuText {
            menu.addText(warning)
        }
        if monitor.isDashboardVisible || monitor.isWorking || monitor.terminationError != nil {
            menu.addText(monitor.statusText)
        }

        if let snapshot = monitor.lastProcessScan {
            addProcessItems(to: menu, snapshot: snapshot, monitor: monitor)
        }

        menu.addItem(.separator())
        if loginItem.isAvailable {
            let toggle = menu.addAction("Start at Login") {
                loginItem.setEnabled(!loginItem.isEnabled)
            }
            toggle.state = loginItem.isEnabled ? .on : .off
            if loginItem.status == .requiresApproval {
                menu.addAction("Approve in System Settings", perform: loginItem.openSystemSettings)
            }
            if let error = loginItem.lastError { menu.addText("Start at Login failed: \(error)") }
        }
        menu.addAction("Open Dashboard Window", perform: openDashboardWindow)
        menu.addAction("Activity Monitor", perform: monitor.openActivityMonitor)
        menu.addAction("Settings", perform: SettingsWindow.show)
        menu.addAction("About Killdeer", perform: AboutWindow.show)
        menu.addAction("Third-Party Licenses", perform: LicenseWindow.show)
        if updater.isAvailable {
            menu.addAction("Check for Updates…", enabled: updater.canCheckForUpdates, perform: updater.checkForUpdates)
        }
        menu.addItem(.separator())
        menu.addAction("Quit") { NSApp.terminate(nil) }
        return menu
    }

    private static func addProcessItems(
        to menu: NSMenu, snapshot: ProcessMonitor.MenuProcessScan, monitor: ProcessMonitor
    ) {
        guard !snapshot.runaways.isEmpty || !snapshot.top.isEmpty else { return }
        menu.addItem(.separator())
        menu.addText("Last process scan · \(snapshot.date.formatted(date: .abbreviated, time: .standard))")

        let canTerminate = snapshot.permitsTermination && !monitor.isWorking
        if !snapshot.runaways.isEmpty {
            let runaways = NSMenu()
            runaways.autoenablesItems = false
            for finding in snapshot.runaways {
                let identity = finding.process.identity
                let row = runaways.addAction(processTitle(finding), enabled: canTerminate && finding.process.canTerminate) {
                    monitor.toggleSelection(identity)
                }
                row.state = monitor.selected.contains(identity) ? .on : .off
            }
            runaways.addItem(.separator())
            let confirmation = NSMenu()
            confirmation.autoenablesItems = false
            let selected = monitor.selected.count
            confirmation.addAction("Confirm Kill \(selected) Process\(selected == 1 ? "" : "es")") {
                monitor.killSelected()
            }
            runaways.addSubmenu("Kill Selected", confirmation, enabled: selected > 0 && canTerminate)
            menu.addSubmenu("Runaway Processes", runaways)
        }

        if !snapshot.top.isEmpty {
            let top = NSMenu()
            top.autoenablesItems = false
            for finding in snapshot.top {
                let details = NSMenu()
                details.autoenablesItems = false
                if !finding.process.executablePath.isEmpty {
                    details.addText(finding.process.executablePath)
                }
                details.addAction("Kill PID \(finding.process.identity.pid)",
                                  enabled: canTerminate && finding.process.canTerminate) {
                    if snapshot.permitsTermination { monitor.killProcess(finding) }
                }
                top.addSubmenu(processTitle(finding), details)
            }
            menu.addSubmenu("Top Processes", top)
        }
    }

    private static func processTitle(_ finding: ProcessFinding) -> String {
        let cpu = finding.cpuPercent.formatted(.number.precision(.fractionLength(1)))
        return "\(finding.process.name) — PID \(finding.process.identity.pid), \(cpu)% CPU"
    }
}

@MainActor
private final class StatusMenuAction: NSMenuItem {
    private let perform: () -> Void

    init(_ title: String, enabled: Bool, perform: @escaping () -> Void) {
        self.perform = perform
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        target = self
        isEnabled = enabled
    }

    required init(coder: NSCoder) {
        fatalError("StatusMenuAction does not support decoding")
    }

    @objc private func invoke() {
        perform()
    }
}

@MainActor
private extension NSMenu {
    func addText(_ text: String) {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.isEnabled = false
        addItem(item)
    }

    @discardableResult
    func addAction(_ title: String, enabled: Bool = true, perform: @escaping () -> Void) -> NSMenuItem {
        let item = StatusMenuAction(title, enabled: enabled, perform: perform)
        addItem(item)
        return item
    }

    func addSubmenu(_ title: String, _ submenu: NSMenu, enabled: Bool = true) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        item.isEnabled = enabled
        addItem(item)
    }
}
