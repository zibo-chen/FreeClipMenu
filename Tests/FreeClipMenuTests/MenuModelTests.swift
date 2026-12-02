import XCTest
import Observation
import FreeClipCore
@testable import FreeClipMenu

final class MenuModelTests: XCTestCase {
    @MainActor
    func testOpeningReadsOverviewThenLoadsOnlyFieldsForTheSelectedPage() async {
        let session = TestSession()
        let model = MenuModel(session: session, readOnly: false)

        await settle(model) { model.show() }
        XCTAssertTrue(model.connected)
        XCTAssertTrue(model.canControl(.eq))
        XCTAssertEqual(session.requests, [.battery, .identity, .eq, .spatial, .lowLatency])

        await settle(model) { model.selectPage(.gestures) }
        XCTAssertEqual(Array(session.requests.dropFirst(5)), [.doubleTap, .tripleTap, .swipe, .longPress])
        model.selectPage(.overview)
        XCTAssertFalse(model.busy)
        XCTAssertEqual(session.requests.count, 9)
    }

    @MainActor
    func testSwitchingPagesRedirectsTheNextRequestAndKeepsAnInFlightReply() async {
        let session = TestSession()
        let model = MenuModel(session: session, readOnly: false)
        session.onRequest = { query in
            if query == .battery { model.selectPage(.device) }
        }
        defer { session.onRequest = nil }

        await settle(model) { model.show() }
        XCTAssertEqual(session.requests, [.battery, .identity, .wear, .drop, .head, .dual, .caseSound, .language])
        XCTAssertNotNil(model.state.battery[0])
    }

    @MainActor
    func testAutomaticPanelWaitsForCollectorConnectionEvent() async {
        let session = TestSession()
        session.available = false
        let model = MenuModel(session: session, readOnly: true)
        let checked = expectation(description: "initial connection attempt")
        session.onConnectAttempt = { checked.fulfill() }
        model.show(waitForReconnect: true)
        await fulfillment(of: [checked], timeout: 1)
        session.onConnectAttempt = nil
        XCTAssertTrue(model.waitingForReconnect)
        XCTAssertEqual(session.connectionAttempts, [true])

        session.onDeviceConnected?(false)
        XCTAssertTrue(model.waitingForReconnect)
        session.available = true
        await settle(model) { session.onDeviceConnected?(true) }
        XCTAssertTrue(model.connected)
        XCTAssertFalse(model.waitingForReconnect)
        XCTAssertEqual(session.connectionAttempts, [true, true])
        model.dismiss()
        XCTAssertFalse(session.monitoring)
    }

    @MainActor
    func testManualPanelUpdatesOnConnectionWithoutARefreshClick() async {
        let session = TestSession()
        session.available = false
        let model = MenuModel(session: session, readOnly: false)

        await settle(model) { model.show() }
        XCTAssertFalse(model.connected)
        XCTAssertTrue(session.monitoring)
        session.available = true
        await settle(model) { session.onDeviceConnected?(false) }
        XCTAssertTrue(model.connected)

        model.dismiss()
        XCTAssertFalse(model.connected)
        XCTAssertFalse(session.monitoring)
        session.onDeviceConnected?(true)
        XCTAssertEqual(session.connectionAttempts, [false, false])
    }

    @MainActor
    func testConnectionEventDuringInitialCheckIsNotLost() async {
        let session = TestSession()
        session.available = false
        let model = MenuModel(session: session, readOnly: true)
        session.onConnectAttempt = {
            session.onConnectAttempt = nil
            session.available = true
            session.onDeviceConnected?(true)
        }

        await settle(model) { model.show(waitForReconnect: true) }
        XCTAssertTrue(model.connected)
        XCTAssertEqual(session.connectionAttempts, [true, true])
    }

    @MainActor
    func testDismissingAutoPanelDuringReconnectCancelsWaiting() async {
        let session = TestSession()
        session.available = false
        let model = MenuModel(session: session, readOnly: true, reconnectWindow: .milliseconds(100))
        let checked = expectation(description: "initial connection attempt")
        session.onConnectAttempt = { checked.fulfill() }
        let timeout = expectation(description: "dismissed panel has no pending timeout")
        timeout.isInverted = true
        model.onConnectionLost = { timeout.fulfill() }

        model.show(waitForReconnect: true)
        await fulfillment(of: [checked], timeout: 1)
        model.dismiss()
        XCTAssertFalse(model.waitingForReconnect)
        XCTAssertFalse(session.monitoring)
        session.available = true
        session.onDeviceConnected?(true)

        await fulfillment(of: [timeout], timeout: 0.15)
        XCTAssertFalse(model.connected)
        XCTAssertEqual(session.connectionAttempts, [true])
    }

    @MainActor
    func testReconnectDeadlineDoesNotPollAndRestoresManualConnectionMode() async {
        let session = TestSession()
        session.available = false
        let model = MenuModel(session: session, readOnly: false, reconnectWindow: .milliseconds(30))
        let expired = expectation(description: "reconnect window expires once")
        model.onConnectionLost = { expired.fulfill() }

        await settle(model) { model.show() }
        await settle(model) { model.show(waitForReconnect: true) }
        await fulfillment(of: [expired], timeout: 1)
        XCTAssertEqual(session.connectionAttempts, [false, true])
        XCTAssertFalse(model.waitingForReconnect)

        session.available = true
        await settle(model) { session.onDeviceConnected?(false) }
        XCTAssertTrue(model.connected)
        XCTAssertEqual(session.connectionAttempts, [false, true, false])
    }

    @MainActor
    func testChannelDisconnectionClearsReadStateAndNextConnectionReloads() async {
        let session = TestSession()
        let model = MenuModel(session: session, readOnly: true)
        await settle(model) { model.show(page: .device) }
        XCTAssertNotNil(model.state.firmware)
        let initialRequests = session.requests

        session.onDisconnect?()
        XCTAssertNil(model.state.firmware)
        XCTAssertFalse(model.connected)
        XCTAssertTrue(session.monitoring)
        await settle(model) { session.onDeviceConnected?(true) }
        XCTAssertNotNil(model.state.firmware)
        XCTAssertEqual(session.requests, initialRequests + initialRequests)
    }

    @MainActor
    func testDiagnosticsStillReadsEveryQuery() async {
        let session = TestSession()
        let model = MenuModel(session: session, readOnly: true, diagnosticRead: true)
        await settle(model) { model.show(page: .sound) }
        XCTAssertEqual(Array(session.requests.prefix(5)), [.identity, .spatial, .adaptive, .noisy, .quality])
        XCTAssertEqual(session.requests.count, Query.allCases.count)
        XCTAssertEqual(Set(session.requests), Set(Query.allCases))
    }

    @MainActor
    func testConfirmedWriteUpdatesDisplayedSetting() async {
        let session = TestSession()
        let model = MenuModel(session: session, readOnly: false)
        await settle(model) { model.show() }
        await settle(model) { model.set(.eq, to: 0x0A) }
        XCTAssertEqual(model.state[.eq], 0x0A)
        XCTAssertEqual(session.requests.count, 6)
    }

    @MainActor
    func testLostWriteAcknowledgementDoesNotShowErrorWhenReadbackConfirmsValue() async {
        let session = TestSession()
        let model = MenuModel(session: session, readOnly: false)
        await settle(model) { model.show() }

        session.sendErrorAfterDelivery = BluetoothFailure.timeout
        await settle(model) { model.set(.eq, to: 0x0A) }
        XCTAssertEqual(model.value(for: .eq), 0x0A)
        XCTAssertNil(model.error)
        XCTAssertEqual(session.sendCount, 1)
    }

    @MainActor
    func testFailedRefreshKeepsCachedValuesButSuspendsUnconfirmedControls() async {
        let session = TestSession()
        let model = MenuModel(session: session, readOnly: false)
        await settle(model) { model.show() }

        session.timeoutQueries = [.eq]
        await settle(model) { model.refresh() }
        XCTAssertEqual(model.value(for: .eq), 1)
        XCTAssertFalse(model.canControl(.eq))
        XCTAssertTrue(model.canControl(.lowLatency))
        model.set(.eq, to: 0x0A)
        XCTAssertEqual(session.sendCount, 0)

        session.timeoutQueries = [.identity]
        await settle(model) { model.refresh() }
        XCTAssertNotNil(model.identity.model)
        XCTAssertFalse(model.canControl(.eq))
        XCTAssertFalse(model.canControl(.lowLatency))

        session.timeoutQueries = []
        await settle(model) {
            model.refresh()
            XCTAssertFalse(model.canControl(.eq))
        }
        XCTAssertTrue(model.canControl(.eq))
        XCTAssertTrue(model.canControl(.lowLatency))
    }

    @MainActor
    func testAvailableControlRunsBeforeRemainingPageReads() async {
        let session = TestSession()
        let model = MenuModel(session: session, readOnly: false)
        session.onRequest = { query in
            if query == .spatial {
                XCTAssertTrue(model.canControl(.eq))
                model.set(.eq, to: 0x0A)
            }
        }
        defer { session.onRequest = nil }

        await settle(model) { model.show() }
        XCTAssertEqual(model.state[.eq], 0x0A)
        XCTAssertEqual(session.requests, [.battery, .identity, .eq, .spatial, .eq, .lowLatency])
    }

    @MainActor
    func testQueuedControlIsDiscardedIfIdentityRefreshTimesOut() async {
        let session = TestSession()
        let model = MenuModel(session: session, readOnly: false)
        await settle(model) { model.show() }

        session.timeoutQueries = [.identity]
        session.onRequest = { query in
            if query == .identity { model.set(.eq, to: 0x0A) }
        }
        defer { session.onRequest = nil }

        await settle(model) { model.refresh() }
        XCTAssertEqual(session.sendCount, 0)
        XCTAssertEqual(model.value(for: .eq), 1)
        XCTAssertFalse(model.canControl(.eq))
    }

    @MainActor
    func testTimedOutReadDoesNotBlockOtherPagesAndCanBeRefreshed() async {
        let session = TestSession()
        session.timeoutQueries = [.eq]
        let model = MenuModel(session: session, readOnly: false)

        await settle(model) { model.show() }
        XCTAssertEqual(model.missingReads, 1)
        XCTAssertTrue(model.canControl(.lowLatency))
        await settle(model) { model.selectPage(.sound) }
        XCTAssertEqual(model.missingReads, 0)
        model.selectPage(.overview)
        XCTAssertEqual(model.missingReads, 1)

        session.timeoutQueries = []
        await settle(model) { model.refresh() }
        XCTAssertEqual(model.missingReads, 0)
        XCTAssertTrue(model.canControl(.eq))
    }

    @MainActor
    func testQuickReopenKeepsDisplayedValuesAndRefreshesWithoutConnectingAgain() async {
        let session = TestSession()
        let model = MenuModel(session: session, readOnly: false)
        await settle(model) { model.show() }

        model.dismiss(keepConnection: true)
        XCTAssertFalse(session.monitoring)
        await settle(model) {
            model.show()
            XCTAssertTrue(model.connected)
            XCTAssertEqual(model.batteryLevels[0]?.percent, 82)
            XCTAssertTrue(model.canControl(.eq))
        }
        XCTAssertEqual(session.connectionAttempts, [false])
        XCTAssertEqual(session.requests.count, 10)
        model.dismiss()
    }

    @MainActor
    func testHiddenSessionExpiresAndClearsDeviceState() async {
        let session = TestSession()
        let model = MenuModel(session: session, readOnly: false, idleConnectionWindow: .milliseconds(30))
        await settle(model) { model.show() }
        let disconnected = expectation(description: "idle channel closes")
        session.onTransportClose = { disconnected.fulfill() }

        model.dismiss(keepConnection: true)
        await fulfillment(of: [disconnected], timeout: 1)
        XCTAssertFalse(model.connected)
        XCTAssertNil(model.batteryLevels[0])
        XCTAssertFalse(session.monitoring)
        XCTAssertEqual(session.connectionAttempts.count, 1)
    }

    @MainActor
    func testBatteryNotificationUpdatesOnlyBatteryObservers() async {
        let session = TestSession()
        let model = MenuModel(session: session, readOnly: false)
        await settle(model) { model.show() }
        let batteryChange = expectation(description: "battery view is invalidated")
        let settingChange = expectation(description: "EQ state is untouched")
        settingChange.isInverted = true
        withObservationTracking {
            _ = model.batteryLevels
        } onChange: {
            batteryChange.fulfill()
        }
        withObservationTracking {
            _ = model.value(for: .eq)
            _ = model.canControl(.eq)
        } onChange: {
            settingChange.fulfill()
        }

        session.onFrame?(Frame(command: 0x0127, tlv: [(2, [70, 80, 90]), (3, [0, 0, 0])]))
        await fulfillment(of: [batteryChange, settingChange], timeout: 0.06)
        XCTAssertEqual(model.batteryLevels[0]?.percent, 70)
        XCTAssertEqual(model.value(for: .eq), 1)
    }

    @MainActor
    private func settle(_ model: MenuModel, after action: () -> Void) async {
        let settled = expectation(description: "panel operation completes")
        model.onSettled = { settled.fulfill() }
        action()
        await fulfillment(of: [settled], timeout: 1)
        model.onSettled = nil
    }
}

@MainActor
private final class TestSession: HeadphoneSession {
    var onFrame: ((Frame) -> Void)?
    var onDisconnect: (() -> Void)?
    var onDeviceConnected: ((Bool) -> Void)?
    var onTransportClose: (() -> Void)?
    var onConnectAttempt: (() -> Void)?
    var onRequest: ((Query) -> Void)?
    var available = true
    var monitoring = false
    var timeoutQueries: Set<Query> = []
    var connectionAttempts: [Bool] = []
    var requests: [Query] = []
    var sendErrorAfterDelivery: BluetoothFailure?
    private(set) var sendCount = 0
    private let demo = DemoSession()

    func setConnectionMonitoring(_ enabled: Bool) { monitoring = enabled }

    func connect(collectorOnly: Bool) async throws {
        let connected = available
        connectionAttempts.append(collectorOnly)
        onConnectAttempt?()
        if !connected { throw BluetoothFailure.noDevice }
    }

    func disconnect() { onTransportClose?() }

    func send(_ frame: Frame) async throws {
        sendCount += 1
        try await demo.send(frame)
        if let sendErrorAfterDelivery { throw sendErrorAfterDelivery }
    }

    func request(_ query: Query) async throws -> Frame {
        requests.append(query)
        onRequest?(query)
        if timeoutQueries.contains(query) { throw BluetoothFailure.timeout }
        return try await demo.request(query)
    }
}
