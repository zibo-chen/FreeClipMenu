import AppKit
import SwiftUI
import FreeClipCore
import os

let menuPerformance = OSSignposter(subsystem: "local.freeclip.menu", category: "Performance")

@main
struct FreeClipApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = MenuDelegate(arguments: CommandLine.arguments)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
private final class MenuDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private static let lidPopupKey = "lidPopupEnabled"
    private let model: MenuModel
    private let preferences = AppPreferences()
    private let lidMonitor: LidMonitor?
    private let showOnLaunch: Bool
    private let startsInSettings: Bool
    private let capturePath: String?
    private let reportPath: String?
    private var item: NSStatusItem?
    private var appearanceObservation: NSKeyValueObservation?
    private lazy var popover: NSPopover = {
        let hosting = NSHostingController(rootView: Panel(model: model, preferences: preferences))
        hosting.sizingOptions = [.preferredContentSize]
        let panel = NSPopover()
        panel.behavior = .transient
        // AppKit otherwise animates every content-size change as Bluetooth results arrive.
        panel.animates = false
        panel.delegate = self
        panel.contentViewController = hosting
        panel.appearance = panelAppearance
        return panel
    }()
    private var automaticPopoverPeripheral: UUID?
    private var presentation = 0
    private var evidenceDeadline: Task<Void, Never>?
    private var evidenceSaved = false

    init(arguments: [String]) {
        let disconnectedDemo = arguments.contains("--demo-disconnected")
        let demo = arguments.contains("--demo")
        let reportPath = Self.argument(after: "--report", in: arguments)
        lidMonitor = demo || disconnectedDemo ? nil : LidMonitor()
        model = MenuModel(session: demo || disconnectedDemo ? DemoSession(available: !disconnectedDemo) : RFCOMM(),
                          readOnly: arguments.contains("--read-only"), diagnosticRead: reportPath != nil)
        showOnLaunch = arguments.contains("--show")
        startsInSettings = showOnLaunch && arguments.contains("--settings")
        capturePath = Self.argument(after: "--capture", in: arguments)
        self.reportPath = reportPath
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        preferences.onAppearanceChange = { [weak self] in self?.updatePanelAppearance() }
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { self?.updatePanelAppearance() }
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.item = item
        if let button = item.button {
            let image = NSImage(systemSymbolName: "headphones", accessibilityDescription: "FreeClip Menu")
            image?.isTemplate = true
            button.image = image
            button.imagePosition = .imageOnly
            button.toolTip = "FreeClip Menu"
            button.setAccessibilityLabel("FreeClip Menu")
            button.target = self
            button.action = #selector(togglePopover)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        lidMonitor?.onEvent = { [weak self] event, peripheral in
            guard let self else { return }
            switch event {
            case .opened:
                menuPerformance.emitEvent("Lid opened")
                if RFCOMM.hasPairedCollector() { showPopover(openedPeripheral: peripheral) }
            case .closed:
                if automaticPopoverPeripheral == peripheral {
                    menuPerformance.emitEvent("Closing popover for lid")
                    popover.close()
                }
            }
        }
        model.onConnectionLost = { [weak self] in
            guard let self, automaticPopoverPeripheral != nil else { return }
            popover.close()
        }
        if capturePath != nil || reportPath != nil {
            model.onSettled = { [weak self] in self?.scheduleEvidence() }
        }
        if UserDefaults.standard.bool(forKey: Self.lidPopupKey) {
            lidMonitor?.start()
        }
        if showOnLaunch {
            DispatchQueue.main.async { [weak self] in
                self?.showPopover()
            }
        }
    }

    @objc private func togglePopover(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let bottom = sender.isFlipped ? sender.bounds.maxY : sender.bounds.minY
            statusMenu().popUp(positioning: nil, at: NSPoint(x: sender.bounds.minX, y: bottom), in: sender)
        } else if popover.isShown {
            popover.performClose(sender)
        } else {
            showPopover()
        }
    }

    private func statusMenu() -> NSMenu {
        let strings = preferences.strings
        let menu = NSMenu()
        menu.appearance = panelAppearance
        menu.addItem(preferenceMenu(strings("外观"), selection: preferences.appearance.rawValue,
                                    options: AppAppearance.allCases.map { ($0.rawValue, strings($0.title)) },
                                    action: #selector(selectAppearance(_:))))
        menu.addItem(preferenceMenu(strings("界面语言"), selection: preferences.language.rawValue,
                                    options: AppLanguage.allCases.map { ($0.rawValue, $0.title(in: strings)) },
                                    action: #selector(selectLanguage(_:))))
        menu.addItem(.separator())
        if lidMonitor != nil {
            let lidPopup = NSMenuItem(title: strings("开盖自动弹窗"), action: #selector(toggleLidPopup), keyEquivalent: "")
            lidPopup.target = self
            lidPopup.state = UserDefaults.standard.bool(forKey: Self.lidPopupKey) ? .on : .off
            menu.addItem(lidPopup)
        }
        let quit = NSMenuItem(title: strings("退出 FreeClip Menu"), action: #selector(NSApplication.terminate(_:)),
                              keyEquivalent: "")
        quit.target = NSApp
        menu.addItem(quit)
        return menu
    }

    private var panelAppearance: NSAppearance {
        // A menu-bar popover needs an explicit appearance to follow the system reliably.
        preferences.appearance.native ?? NSApp.effectiveAppearance
    }

    private func updatePanelAppearance() {
        popover.appearance = panelAppearance
    }

    private func preferenceMenu(_ title: String, selection: String, options: [(String, String)],
                                action: Selector) -> NSMenuItem {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: title)
        for (value, title) in options {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = value
            item.state = value == selection ? .on : .off
            submenu.addItem(item)
        }
        parent.submenu = submenu
        return parent
    }

    @objc private func selectAppearance(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String, let appearance = AppAppearance(rawValue: value) else { return }
        preferences.appearance = appearance
    }

    @objc private func selectLanguage(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String, let language = AppLanguage(rawValue: value) else { return }
        preferences.language = language
    }

    @objc private func toggleLidPopup() {
        let enabled = !UserDefaults.standard.bool(forKey: Self.lidPopupKey)
        UserDefaults.standard.set(enabled, forKey: Self.lidPopupKey)
        if enabled {
            lidMonitor?.start()
        } else {
            lidMonitor?.stop()
            if automaticPopoverPeripheral != nil { popover.close() }
        }
    }

    private func showPopover(openedPeripheral: UUID? = nil) {
        guard let button = item?.button else { return }
        let waitForReconnect = openedPeripheral != nil
        if popover.isShown {
            if waitForReconnect && !model.connected {
                model.show(waitForReconnect: true)
            }
            return
        }
        presentation += 1
        let ticket = presentation
        automaticPopoverPeripheral = openedPeripheral
        evidenceSaved = false
        menuPerformance.emitEvent("Popover requested")
        model.show(page: startsInSettings && !waitForReconnect ? .sound : .overview,
                   waitForReconnect: waitForReconnect)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        if !waitForReconnect { popover.contentViewController?.view.window?.makeKey() }
        if !evidenceSaved && (capturePath != nil || reportPath != nil) {
            evidenceDeadline = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                self?.saveEvidence(for: ticket)
            }
        }
    }

    func popoverDidShow(_ notification: Notification) {
        menuPerformance.emitEvent("Popover shown")
        if capturePath != nil || reportPath != nil { scheduleEvidence() }
    }

    func popoverDidClose(_ notification: Notification) {
        guard notification.object as? NSPopover === popover else { return }
        menuPerformance.emitEvent("Popover closed")
        evidenceDeadline?.cancel()
        evidenceDeadline = nil
        let manuallyOpened = automaticPopoverPeripheral == nil
        automaticPopoverPeripheral = nil
        model.dismiss(keepConnection: manuallyOpened)
    }

    private func scheduleEvidence() {
        guard popover.isShown, !model.busy, !evidenceSaved else { return }
        let ticket = presentation
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.model.busy else { return }
            self.saveEvidence(for: ticket)
        }
    }

    private func saveEvidence(for ticket: Int) {
        guard ticket == presentation, popover.isShown, !evidenceSaved else { return }
        evidenceSaved = true
        evidenceDeadline?.cancel()
        evidenceDeadline = nil
        if let capturePath, let view = popover.contentViewController?.view {
            view.layoutSubtreeIfNeeded()
            if let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: image)
                try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: capturePath))
            }
        }
        if let reportPath {
            let report: [String: Any] = [
                "connected": model.connected, "readOnly": model.readOnly,
                "model": model.state.model as Any? ?? NSNull(),
                "firmware": model.state.firmware as Any? ?? NSNull(),
                "battery": model.state.battery.map { $0?.percent as Any? ?? NSNull() },
                "batteryCharging": model.state.battery.map { $0?.charging as Any? ?? NSNull() },
                "earbudsInCase": model.state.battery.prefix(2).map { $0?.inCase as Any? ?? NSNull() },
                "eq": model.state[.eq] as Any? ?? NSNull(),
                "spatial": model.state[.spatialMode] as Any? ?? NSNull(),
                "spatialScene": model.state[.spatialScene] as Any? ?? NSNull(),
                "adaptive": model.state[.adaptive] as Any? ?? NSNull(),
                "spatialControlEnabled": model.canControl(.spatialMode),
                "lowLatency": model.state[.lowLatency] as Any? ?? NSNull(),
                "missingReads": model.missingReads,
                "deviceControlsEnabled": model.canControl(.eq),
                "automaticPopup": automaticPopoverPeripheral != nil,
                "popoverShown": popover.isShown,
                "error": model.error.map { preferences.strings($0) } as Any? ?? NSNull()
            ]
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: reportPath))
            }
        }
    }

    private static func argument(after name: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }
}
