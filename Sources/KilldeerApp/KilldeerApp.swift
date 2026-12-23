import AppKit
import Combine
import KilldeerCore
import SwiftUI

@main
@MainActor
struct KilldeerApp {
    static func main() {
        let app = NSApplication.shared
        app.appearance = NSAppearance(named: .darkAqua)
        let delegate = KilldeerDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.mainMenu = makeMainMenu()
        withExtendedLifetime(delegate) { app.run() }
    }

    static func makeMainMenu() -> NSMenu {
        let mainMenu = NSMenu()
        let application = mainMenu.addItem(withTitle: "Killdeer", action: nil, keyEquivalent: "")
        let appMenu = NSMenu(title: "Killdeer")
        appMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        // No key equivalent: QuitConfirmation handles ⌘Q, and one that it
        // missed must not quit unasked.
        appMenu.addItem(withTitle: "Quit Killdeer", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        application.submenu = appMenu

        // An accessory app does not show this menu bar, but AppKit still
        // routes key equivalents to the focused text editor through it.
        let editItem = mainMenu.addItem(withTitle: "Edit", action: nil, keyEquivalent: "")
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: NSSelectorFromString("undo:"), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: NSSelectorFromString("redo:"), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        return mainMenu
    }
}

@MainActor
private final class KilldeerDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let monitor = ProcessMonitor()
    private let settings = MeterSettings()
    private let agentSettings = AgentSettings()
    private let dashboardSettings = DashboardSettings()
    private lazy var dashboardWindow = DashboardWindow(
        makeContent: { [unowned self] in AnyView(self.makeDashboard()) },
        visibilityChanged: { [unowned self] visible in self.monitor.setDashboardVisible(visible, for: .window) }
    )
    private lazy var hotKey = DashboardHotKey { [unowned self] in self.dashboardWindow.toggle() }
    private lazy var chat = AgentChat(monitor: monitor, settings: agentSettings)
    private let loginItem = LoginItemController()
    private let updater = Updater()
    private lazy var item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let images = MeterImageCache()
    private lazy var flap = FlapClock(monitor: monitor, settings: settings)
    private var subscriptions = Set<AnyCancellable>()
    private lazy var popover: NSPopover = {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.appearance = NSAppearance(named: .darkAqua)
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: makeDashboard())
        return popover
    }()

    private func makeDashboard() -> DashboardView {
        DashboardView(monitor: monitor, dashboardSettings: dashboardSettings, chat: chat, agentSettings: agentSettings)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        QuitConfirmation.install()
        SettingsWindow.environment = SettingsWindow.Environment(
            settings: settings, monitor: monitor, agentSettings: agentSettings,
            dashboardSettings: dashboardSettings, hotKey: hotKey
        )
        monitor.wantsRouteTraffic = { [weak self] dashboardVisible in
            self?.wantsRouteTraffic(dashboardVisible: dashboardVisible) ?? false
        }
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        for publisher in [monitor.objectWillChange, settings.objectWillChange, flap.objectWillChange] {
            publisher.receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.updateMeter() }
                .store(in: &subscriptions)
        }
        updateMeter()
    }

    /// The internet and LAN figures cost a `nettop` run, so they are read
    /// only while a chart of them is on screen or the menu bar picture shows
    /// one of them.
    private func wantsRouteTraffic(dashboardVisible: Bool) -> Bool {
        if dashboardVisible, dashboardSettings.visibleGraphs.contains(where: \.needsRouteTraffic) { return true }
        return settings.slots(for: settings.style, temperatureAvailable: monitor.temperatureAvailable)
            .contains { $0.parameter.needsRouteTraffic }
    }

    private func updateMeter() {
        let frame = MeterFrame(
            style: settings.style,
            monitor: monitor,
            settings: settings,
            flapFrame: settings.style.isAnimated ? flap.frame : 0,
            warning: monitor.isWarning
        )
        item.button?.image = images.image(for: frame)
        item.button?.setAccessibilityLabel(monitor.accessibilityLabel(
            order: settings.drawableOrder(temperatureAvailable: monitor.temperatureAvailable)
        ))
    }

    @objc private func statusItemClicked() {
        guard let button = item.button else { return }
        if let event = NSApp.currentEvent,
           event.type == .rightMouseUp || (event.type == .leftMouseUp && event.modifierFlags.contains(.control)) {
            popover.performClose(nil)
            item.menu = StatusMenu.make(monitor: monitor, settings: settings, loginItem: loginItem,
                                        updater: updater,
                                        openDashboardWindow: { [unowned self] in self.dashboardWindow.show() })
            button.performClick(nil)
            item.menu = nil
        } else if popover.isShown {
            popover.performClose(nil)
        } else {
            showDashboard()
        }
    }

    private func showDashboard() {
        guard !popover.isShown, let button = item.button else { return }
        let screen = (button.window?.screen ?? NSScreen.main)?.visibleFrame.size
            ?? NSSize(width: 1280, height: 800)
        popover.contentSize = NSSize(width: min(1400, screen.width - 32),
                                     height: min(DashboardView.defaultHeight, screen.height - 48))
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    func applicationWillTerminate(_ notification: Notification) {
        chat.stop()
    }

    func popoverDidShow(_ notification: Notification) {
        monitor.setDashboardVisible(true, for: .popover)
    }

    func popoverWillClose(_ notification: Notification) {
        monitor.setDashboardVisible(false, for: .popover)
    }
}
