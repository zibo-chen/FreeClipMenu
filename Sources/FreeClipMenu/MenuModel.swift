import Foundation
import Observation
import FreeClipCore

enum MenuPage {
    case overview, sound, gestures, device

    var queries: [Query] {
        switch self {
        case .overview: return [.battery, .identity, .eq, .spatial, .lowLatency]
        case .sound: return [.identity, .spatial, .adaptive, .noisy, .quality]
        case .gestures: return [.identity, .doubleTap, .tripleTap, .swipe, .longPress]
        case .device: return [.identity, .wear, .drop, .head, .dual, .caseSound, .language]
        }
    }
}

struct DeviceIdentity: Equatable {
    let model: String?
    let hardware: String?
    let firmware: String?

    init(_ state: DeviceState = DeviceState()) {
        model = state.model
        hardware = state.hardware
        firmware = state.firmware
    }
}

@MainActor
@Observable
private final class DisplayedSettings {
    var values: [Setting: UInt8] = [:]
}

@MainActor
@Observable
final class MenuModel {
    @ObservationIgnored private(set) var state = DeviceState()
    private(set) var batteryLevels: [BatteryLevel?] = [nil, nil, nil]
    private(set) var identity = DeviceIdentity()
    private(set) var supportedLanguages: String?
    private var eqChoices = Setting.eq.choices
    private(set) var page: MenuPage = .overview
    private(set) var connected = false
    private(set) var waitingForReconnect = false
    private(set) var status = "正在连接…"
    private(set) var error: String?
    let readOnly: Bool

    var busy: Bool { loading || writing || waitingForReconnect }
    var missingReads: Int { missing.intersection(diagnosticRead ? Query.allCases : page.queries).count }

    private var loading = false
    private var writing = false
    private var missing: Set<Query> = []
    @ObservationIgnored private let session: any HeadphoneSession
    @ObservationIgnored private let diagnosticRead: Bool
    @ObservationIgnored private let reconnectWindow: Duration
    @ObservationIgnored private let idleConnectionWindow: Duration
    @ObservationIgnored private let displayedSettings = Dictionary(uniqueKeysWithValues:
        Query.allCases.filter { !Setting.settings(for: $0).isEmpty }.map { ($0, DisplayedSettings()) }
    )
    @ObservationIgnored private var attempted: Set<Query> = []
    @ObservationIgnored private var pendingControl: (setting: Setting, value: UInt8)?
    @ObservationIgnored private var operation: Task<Void, Never>?
    @ObservationIgnored private var reconnectDeadline: Task<Void, Never>?
    @ObservationIgnored private var idleDisconnect: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var presented = false
    @ObservationIgnored private var automaticPresentation = false
    @ObservationIgnored private var keepConnectionWhileHidden = false
    @ObservationIgnored private var deviceConnectedWhileLoading = false
    @ObservationIgnored var onConnectionLost: (() -> Void)?
    @ObservationIgnored var onSettled: (() -> Void)?

    init(session: any HeadphoneSession, readOnly: Bool, diagnosticRead: Bool = false,
         reconnectWindow: Duration = .seconds(8), idleConnectionWindow: Duration = .seconds(8)) {
        self.session = session
        self.readOnly = readOnly
        self.diagnosticRead = diagnosticRead
        self.reconnectWindow = reconnectWindow
        self.idleConnectionWindow = idleConnectionWindow
        session.onFrame = { [weak self] frame in self?.apply(frame) }
        session.onDisconnect = { [weak self] in self?.connectionLost() }
        session.onDeviceConnected = { [weak self] collector in self?.deviceConnected(collector: collector) }
    }

    func show(page: MenuPage = .overview, waitForReconnect: Bool = false) {
        if !presented {
            cancelIdleDisconnect()
            keepConnectionWhileHidden = false
            if waitForReconnect && connected && identity.model?.hasSuffix("000173") != true {
                resetConnection()
            }
            presented = true
            self.page = page
            automaticPresentation = waitForReconnect
            if connected {
                // Keep the last values on screen while refreshing what the user can see.
                invalidateReads(for: page)
            }
        }
        if waitForReconnect && !connected && !waitingForReconnect {
            waitingForReconnect = true
            reconnectDeadline = Task { [weak self, reconnectWindow] in
                do { try await Task.sleep(for: reconnectWindow) } catch { return }
                self?.reconnectTimedOut()
            }
        }
        load()
    }

    func selectPage(_ page: MenuPage) {
        guard self.page != page else { return }
        self.page = page
        menuPerformance.emitEvent("Page selected")
        if connected { load() }
    }

    func refresh() {
        guard presented, !busy else { return }
        invalidateReads(for: page)
        load()
    }

    private func invalidateReads(for page: MenuPage) {
        attempted.subtract(page.queries)
    }

    private var nextQuery: Query? {
        page.queries.first(where: { !attempted.contains($0) })
            ?? (diagnosticRead ? Query.allCases.first(where: { !attempted.contains($0) }) : nil)
    }

    private var collectorOnly: Bool { automaticPresentation || waitingForReconnect }

    private func load() {
        guard presented, operation == nil, !connected || pendingControl != nil || nextQuery != nil else { return }
        loading = true
        error = nil
        if !connected { status = "正在连接…" }
        let token = generation
        operation = Task { [weak self] in
            guard let self else { return }
            defer { self.finish(token) }
            do {
                try Task.checkCancellation()
                if !self.connected {
                    self.session.setConnectionMonitoring(true)
                    menuPerformance.emitEvent("Opening control channel")
                    try await self.session.connect(collectorOnly: self.collectorOnly)
                    try Task.checkCancellation()
                    self.stopWaitingForReconnect()
                    self.connected = true
                    self.status = "已连接"
                    menuPerformance.emitEvent("Control channel ready")
                }
                while true {
                    try Task.checkCancellation()
                    if let control = self.pendingControl {
                        self.pendingControl = nil
                        if self.supportsControl(control.setting) {
                            try await self.confirmControl(control.setting, to: control.value)
                            try Task.checkCancellation()
                        }
                        self.writing = false
                        continue
                    }
                    guard self.presented, let query = self.nextQuery else { break }
                    do {
                        let reply = try await self.session.request(query)
                        try Task.checkCancellation()
                        self.apply(reply)
                        if self.missing.contains(query) { self.missing.remove(query) }
                    } catch BluetoothFailure.timeout {
                        try Task.checkCancellation()
                        self.missing.insert(query)
                    }
                    self.attempted.insert(query)
                }
            } catch is CancellationError {
                return
            } catch BluetoothFailure.noDevice where self.waitingForReconnect {
                // A system connection notification or the one-shot deadline will resume the flow.
            } catch {
                guard self.generation == token else { return }
                self.stopWaitingForReconnect()
                self.clearDeviceState()
                self.session.disconnect()
                self.status = "未连接"
                self.error = error.localizedDescription
            }
        }
    }

    private func deviceConnected(collector: Bool) {
        guard presented, !connected, !collectorOnly || collector else { return }
        menuPerformance.emitEvent("Bluetooth connection received")
        if operation == nil { load() }
        else { deviceConnectedWhileLoading = true }
    }

    func dismiss(keepConnection: Bool = false) {
        presented = false
        keepConnectionWhileHidden = keepConnection && connected
        session.setConnectionMonitoring(false)
        if !writing { settleWhileHidden() }
    }

    private func settleWhileHidden() {
        guard keepConnectionWhileHidden && connected else {
            resetConnection()
            return
        }
        guard idleDisconnect == nil else { return }
        idleDisconnect = Task { [weak self, idleConnectionWindow] in
            do { try await Task.sleep(for: idleConnectionWindow) } catch { return }
            guard let self, !self.presented else { return }
            self.resetConnection()
        }
    }

    private func cancelIdleDisconnect() {
        idleDisconnect?.cancel()
        idleDisconnect = nil
    }

    private func stopWaitingForReconnect() {
        reconnectDeadline?.cancel()
        reconnectDeadline = nil
        waitingForReconnect = false
    }

    private func reconnectTimedOut() {
        guard waitingForReconnect else { return }
        resetConnection()
        status = "未连接"
        error = BluetoothFailure.noDevice.localizedDescription
        onConnectionLost?()
        if presented { onSettled?() }
    }

    private func clearDeviceState() {
        connected = false
        attempted.removeAll()
        missing.removeAll()
        state = DeviceState()
        publish(.battery)
        publish(.identity)
        publish(.language)
        publish(.eq)
        for group in displayedSettings.values where !group.values.isEmpty { group.values = [:] }
    }

    private func resetConnection() {
        generation += 1
        operation?.cancel()
        operation = nil
        loading = false
        writing = false
        pendingControl = nil
        deviceConnectedWhileLoading = false
        keepConnectionWhileHidden = false
        cancelIdleDisconnect()
        stopWaitingForReconnect()
        clearDeviceState()
        session.disconnect()
    }

    private func apply(_ frame: Frame) {
        if let query = state.apply(frame) { publish(query) }
    }

    private func publish(_ query: Query) {
        switch query {
        case .battery:
            if batteryLevels != state.battery {
                if batteryLevels.allSatisfy({ $0 == nil }) { menuPerformance.emitEvent("First battery state") }
                batteryLevels = state.battery
            }
        case .identity:
            let updated = DeviceIdentity(state)
            if identity != updated { identity = updated }
        case .language:
            if supportedLanguages != state.supportedLanguages { supportedLanguages = state.supportedLanguages }
        case .eq:
            let choices = Setting.eq.choices
            let updated = state.eqChoices.map { ids in choices.filter { ids.contains($0.id) } } ?? choices
            if eqChoices != updated { eqChoices = updated }
        default: break
        }
        if let group = displayedSettings[query] {
            var updated: [Setting: UInt8] = [:]
            for setting in Setting.settings(for: query) { updated[setting] = state[setting] }
            if group.values != updated { group.values = updated }
        }
    }

    func value(for setting: Setting) -> UInt8? {
        displayedSettings[setting.query]?.values[setting]
    }

    func choices(for setting: Setting) -> [Choice] {
        setting == .eq ? eqChoices : setting.choices
    }

    func canControl(_ setting: Setting) -> Bool {
        !writing && supportsControl(setting)
    }

    private func supportsControl(_ setting: Setting) -> Bool {
        connected && !readOnly && setting.isWritable &&
            !missing.contains(.identity) && !missing.contains(setting.query) &&
            identity.model?.hasSuffix("000173") == true && value(for: setting) != nil &&
            !choices(for: setting).isEmpty
    }

    func set(_ setting: Setting, to value: UInt8) {
        guard presented, canControl(setting), state[setting] != value,
              choices(for: setting).contains(where: { $0.id == value }) else { return }
        error = nil
        writing = true
        pendingControl = (setting, value)
        load()
    }

    private func confirmControl(_ setting: Setting, to value: UInt8) async throws {
        guard state[setting] != value else { return }
        let client = SettingsClient(wire: session, readOnly: readOnly)
        let response: Frame
        do {
            response = try await client.apply(setting, value: value)
        } catch ControlError.unconfirmed(let observed) {
            try Task.checkCancellation()
            error = ControlError.unconfirmed(observed).localizedDescription
            response = observed
        } catch {
            try Task.checkCancellation()
            let observed = try? await session.request(setting.query)
            try Task.checkCancellation()
            self.error = observed.flatMap(setting.value(in:)) == value ? nil : error.localizedDescription
            guard let observed else { return }
            response = observed
        }
        try Task.checkCancellation()
        apply(response)
        attempted.insert(setting.query)
        missing.remove(setting.query)
    }

    private func finish(_ token: Int) {
        guard generation == token else { return }
        operation = nil
        loading = false
        writing = false
        pendingControl = nil
        guard presented else { settleWhileHidden(); return }
        let retry = deviceConnectedWhileLoading && !connected
        deviceConnectedWhileLoading = false
        if retry || (connected && nextQuery != nil) { load() }
        else if !busy { onSettled?() }
    }

    private func connectionLost() {
        resetConnection()
        status = "已断开"
        error = nil
        onConnectionLost?()
        if presented {
            session.setConnectionMonitoring(true)
            onSettled?()
        }
    }
}
