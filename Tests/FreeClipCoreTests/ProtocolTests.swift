import XCTest
@testable import FreeClipCore

final class ProtocolTests: XCTestCase {
    func testValidatedReadVectors() {
        XCTAssertEqual(Query.battery.frame.encoded, bytes("5A0009000108010002000300FBB9"))
        XCTAssertEqual(Query.spatial.frame.encoded, bytes("5A000A002BB4010118020003009B3F"))
        XCTAssertEqual(Query.eq.frame.encoded, bytes("5A0005002B4A02008C46"))
    }

    func testSettingsEncodingUsesCollectorValues() {
        XCTAssertEqual(Setting.eq.write(0x0A)?.encoded, bytes("5A0006002B4901010A9E71"))
        XCTAssertNil(Setting.eq.write(2))
        XCTAssertEqual(Setting.spatialMode.write(2)?.encoded, bytes("5A0009002BB401011802010240AF"))
        XCTAssertEqual(Setting.lowLatency.write(1)?.encoded, bytes("5A0006002B6C010101A411"))
        XCTAssertNil(Setting.quality.write(1))
    }

    func testDecoderReassemblesFramesAndSkipsBadCRC() {
        let valid = bytes("5A0006002B88010100FA2B")
        var corrupt = valid
        corrupt[corrupt.count - 1] ^= 0x01
        var decoder = StreamDecoder()
        XCTAssertTrue(decoder.append([0xFF, 0x12] + Array(valid.prefix(5))).isEmpty)
        let frames = decoder.append(Array(valid.dropFirst(5)) + corrupt + valid)
        XCTAssertEqual(frames.count, 2)
        XCTAssertEqual(frames.first?.fields[1], [0])
    }

    func testDecoderSkipsLongNoiseAndKeepsAnIncompleteFrame() {
        let frame = Frame(command: 0x2B88, tlv: [(1, [0])]).encoded
        var decoder = StreamDecoder()
        XCTAssertTrue(decoder.append(Array(repeating: 0xFF, count: 8192) + Array(frame.prefix(3))).isEmpty)
        XCTAssertEqual(decoder.append(Array(frame.dropFirst(3)) + frame).map(\.command), [0x2B88, 0x2B88])
    }

    func testDecoderAcceptsBothObservedLengthLayouts() {
        let value = Array(repeating: UInt8(1), count: 251)
        let littleEndian = Frame(command: 0x0127, tlv: [(2, value), (3, [0])]).encoded
        var otherLayout = Array(littleEndian.dropLast(2))
        otherLayout.swapAt(1, 3)
        let crc = Frame.checksum(otherLayout)
        otherLayout.append(contentsOf: [UInt8(crc >> 8), UInt8(truncatingIfNeeded: crc)])

        var decoder = StreamDecoder()
        XCTAssertEqual(decoder.append(littleEndian + otherLayout).map { $0.fields[2] }, [value, value])
    }

    func testResponseSelectorAndAckAreNotState() {
        let head = Frame(command: 0x2BB4, tlv: [(1, [0x0B]), (2, [0]), (3, [1]), (4, [2])])
        XCTAssertTrue(Query.head.matches(head))
        XCTAssertFalse(Query.adaptive.matches(head))
        XCTAssertFalse(Query.lowLatency.matches(Frame(command: 0x2B6C, tlv: [(0x7F, [0, 1, 0x86, 0xA0])])))
        var state = DeviceState()
        state.apply(head)
        XCTAssertEqual(state[.nod], 1)
        XCTAssertEqual(state[.shake], 2)
        XCTAssertNil(state[.spatialMode])
    }

    func testBatteryPushAndUnknownState() {
        var state = DeviceState()
        state.apply(Frame(command: 0x0127, tlv: [(2, [82, 76, 0xFF]), (3, [0, 1, 0])]))
        XCTAssertEqual(state.battery, [BatteryLevel(percent: 82, charging: false),
                                       BatteryLevel(percent: 76, charging: true), nil])
        XCTAssertNil(state[.eq])
        state.apply(Frame(command: 0x2B4A, tlv: [(2, [0x0A]), (3, [1, 0x0A, 3, 9])]))
        XCTAssertEqual(state[.eq], 0x0A)
        XCTAssertEqual(state.eqChoices, [1, 0x0A, 3, 9])
    }

    func testIdenticalFramesDoNotReportAnotherStateChange() {
        var state = DeviceState()
        let battery = Frame(command: 0x0127, tlv: [(2, [82, 76, 78]), (3, [0, 0, 0])])
        XCTAssertEqual(state.apply(battery), .battery)
        XCTAssertNil(state.apply(battery))

        let eq = Frame(command: 0x2B4A, tlv: [(2, [1]), (3, [1, 0x0A, 3, 9])])
        XCTAssertEqual(state.apply(eq), .eq)
        XCTAssertNil(state.apply(eq))
        let optionsOnly = Frame(command: 0x2B4A, tlv: [(3, [1, 3])])
        XCTAssertEqual(state.apply(optionsOnly), .eq)
        XCTAssertEqual(state[.eq], 1)
    }

    func testUnavailableEarbudKeepsChargingOrInCaseStatus() {
        var state = DeviceState()
        state.apply(Frame(command: 0x0108, tlv: [(2, [0, 70, 76]), (3, [1, 0, 0]), (5, [1, 0])]))
        XCTAssertEqual(state.battery, [BatteryLevel(percent: nil, charging: true, inCase: true),
                                       BatteryLevel(percent: 70, charging: false, inCase: false),
                                       BatteryLevel(percent: 76, charging: false)])

        state.apply(Frame(command: 0x0127, tlv: [(2, [95, 0, 76]), (3, [0, 0, 0]), (5, [0, 1])]))
        XCTAssertEqual(state.battery, [BatteryLevel(percent: 95, charging: false, inCase: false),
                                       BatteryLevel(percent: nil, charging: false, inCase: true),
                                       BatteryLevel(percent: 76, charging: false)])
    }

    func testZeroIsUnavailableForAnEarbudAndValidForTheCase() {
        var state = DeviceState()
        state.apply(Frame(command: 0x0127, tlv: [(2, [0, 1, 0]), (3, [0, 0, 0]), (5, [0, 0])]))
        XCTAssertEqual(state.battery, [nil, BatteryLevel(percent: 1, charging: false, inCase: false),
                                       BatteryLevel(percent: 0, charging: false)])
    }

    @MainActor
    func testControlWaitsForObservedValue() async throws {
        let mock = MockWire(reply: Frame(command: 0x2B4A, tlv: [(2, [0x0A])]))
        let state = try await SettingsClient(wire: mock).apply(.eq, value: 0x0A)
        XCTAssertEqual(state.fields[2], [0x0A])
        XCTAssertEqual(mock.calls, [0x2B49, 0x2B4A])
    }

    @MainActor
    func testMismatchAndReadOnlyTransportGate() async {
        let mock = MockWire(reply: Frame(command: 0x2B4A, tlv: [(2, [1])]))
        do {
            _ = try await SettingsClient(wire: mock, readOnly: true).apply(.eq, value: 0x0A)
            XCTFail("Read-only mode sent a control")
        } catch { XCTAssertTrue(mock.calls.isEmpty) }
        do {
            _ = try await SettingsClient(wire: mock).apply(.eq, value: 0x0A)
            XCTFail("An unchanged value was confirmed")
        } catch { XCTAssertEqual(mock.calls, [0x2B49, 0x2B4A, 0x2B4A]) }
    }

    @MainActor
    func testStaleReadGetsOneConfirmationWithoutASecondWrite() async throws {
        let stale = Frame(command: 0x2B4A, tlv: [(2, [1])])
        let confirmed = Frame(command: 0x2B4A, tlv: [(2, [0x0A])])
        let mock = MockWire(reply: confirmed)
        mock.firstReply = stale
        let state = try await SettingsClient(wire: mock).apply(.eq, value: 0x0A)
        XCTAssertEqual(state.fields[2], [0x0A])
        XCTAssertEqual(mock.calls, [0x2B49, 0x2B4A, 0x2B4A])
    }

    private func bytes(_ hex: String) -> [UInt8] {
        let chars = Array(hex)
        return stride(from: 0, to: chars.count, by: 2).compactMap {
            UInt8(String(chars[$0...$0+1]), radix: 16)
        }
    }
}

@MainActor
private final class MockWire: Wire {
    let reply: Frame
    var firstReply: Frame?
    var calls: [UInt16] = []

    init(reply: Frame) { self.reply = reply }

    func send(_ frame: Frame) async throws { calls.append(frame.command) }

    func request(_ query: Query) async throws -> Frame {
        calls.append(query.frame.command)
        if let firstReply {
            self.firstReply = nil
            return firstReply
        }
        return reply
    }
}
