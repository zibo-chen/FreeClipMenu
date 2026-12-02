import XCTest
@testable import FreeClipCore

final class LidEventDetectorTests: XCTestCase {
    private let peripheral = UUID()

    // Observed prefixes with synthetic bytes for the remaining payload.
    private let open = Data([0x01, 0x02, 0x0B, 0xFF, 0x0D, 0x03, 0x00, 0x01, 0x73]
                            + Array(repeating: 0, count: 14))
    private let close = Data([0x01, 0x01, 0x00, 0x02, 0xC7, 0x03, 0x00, 0x01, 0x73]
                             + Array(repeating: 0, count: 4))
    private let pairing = Data([0x01, 0x01, 0x01, 0x02, 0xC7, 0x03, 0x00, 0x01, 0x73]
                               + Array(repeating: 0, count: 11))
    private let normal = Data([0x01, 0x02, 0x03, 0xFF, 0x0C, 0x01, 0x00, 0x01, 0x73]
                              + Array(repeating: 0, count: 11))
    private let standby = Data([0x01, 0x02, 0x00, 0xFF, 0x08, 0x00, 0x00, 0x01, 0x73]
                               + Array(repeating: 0, count: 8))

    func testDetectsCollectorOpenAdvertisement() {
        var detector = LidEventDetector()
        XCTAssertEqual(detector.record(open, from: peripheral, at: 0), .opened)
    }

    func testDetectsCollectorCloseAdvertisement() {
        var detector = LidEventDetector()
        var otherModel = close
        otherModel[8] = 0x67
        XCTAssertNil(detector.record(otherModel, from: peripheral, at: 0))
        XCTAssertEqual(detector.record(close, from: peripheral, at: 1), .closed)
        XCTAssertNil(detector.record(close, from: peripheral, at: 2))
    }

    func testIgnoresOtherModelsAndAdvertisementFormats() {
        var detector = LidEventDetector()
        var regular = open
        regular[8] = 0x67
        var pairing = open
        pairing[0] = 0
        pairing[1] = 0x10
        pairing.append(0)
        XCTAssertNil(detector.record(regular, from: peripheral, at: 0))
        XCTAssertNil(detector.record(Data(open.prefix(17)), from: peripheral, at: 1))
        XCTAssertNil(detector.record(pairing, from: peripheral, at: 2))
        XCTAssertEqual(detector.record(open, from: peripheral, at: 3), .opened)
    }

    func testBroadcastBurstOnlyTriggersOnceAndNextOpenCanTrigger() {
        var detector = LidEventDetector()
        XCTAssertEqual(detector.record(open, from: peripheral, at: 0), .opened)
        for time in 1...5 {
            XCTAssertNil(detector.record(open, from: peripheral, at: Double(time)))
        }
        XCTAssertEqual(detector.record(close, from: peripheral, at: 6), .closed)
        XCTAssertEqual(detector.record(open, from: peripheral, at: 8), .opened)
    }

    func testFastCloseInTheSameOpeningBurstIsDeliveredOnTheFirstPacket() {
        var detector = LidEventDetector()
        XCTAssertEqual(detector.record(open, from: peripheral, at: 0), .opened)
        XCTAssertEqual(detector.record(close, from: peripheral, at: 0.2), .closed)
        XCTAssertNil(detector.record(close, from: peripheral, at: 0.3))
        XCTAssertEqual(detector.record(open, from: peripheral, at: 0.5), .opened)
    }

    func testPairingRecoveryMasksRecordedCloseLookalikesUntilNormalStatusResumes() {
        var detector = LidEventDetector()
        // Times are relative to the last pairing advertisement in the Mac's BLE capture.
        XCTAssertNil(detector.record(pairing, from: peripheral, at: 0))
        XCTAssertNil(detector.record(normal, from: peripheral, at: 0.045))
        XCTAssertNil(detector.record(close, from: peripheral, at: 0.252))
        XCTAssertNil(detector.record(close, from: peripheral, at: 3.296))
        XCTAssertEqual(detector.record(open, from: peripheral, at: 26.632), .opened)
        XCTAssertNil(detector.record(close, from: peripheral, at: 27.832))
        XCTAssertNil(detector.record(close, from: peripheral, at: 28.744))
        XCTAssertNil(detector.record(normal, from: peripheral, at: 28.753))
        XCTAssertNil(detector.record(close, from: peripheral, at: 30.540))
        XCTAssertNil(detector.record(normal, from: peripheral, at: 31.745))
        XCTAssertNil(detector.record(close, from: peripheral, at: 32.088))
        XCTAssertNil(detector.record(normal, from: peripheral, at: 32.956))
        XCTAssertNil(detector.record(normal, from: peripheral, at: 34.749))
        XCTAssertEqual(detector.record(close, from: peripheral, at: 41.523), .closed)
    }

    func testPairingRecoveryDoesNotSuppressAnotherPeripheral() {
        var detector = LidEventDetector()
        let another = UUID()
        XCTAssertNil(detector.record(pairing, from: another, at: 0))
        XCTAssertEqual(detector.record(open, from: peripheral, at: 0.1), .opened)
        XCTAssertEqual(detector.record(close, from: peripheral, at: 0.2), .closed)
    }

    func testRapidReopenUsesStatusPacketWhileClassicLinkStaysConnected() {
        var detector = LidEventDetector()
        // Relative timings from a close/reopen sequence captured without a Classic disconnect.
        XCTAssertNil(detector.record(normal, from: peripheral, at: 0))
        XCTAssertEqual(detector.record(close, from: peripheral, at: 0.9), .closed)
        XCTAssertNil(detector.record(normal, from: peripheral, at: 2.415))
        XCTAssertNil(detector.confirmReopen(from: peripheral, at: 2.8))
        XCTAssertEqual(detector.confirmReopen(from: peripheral, at: 2.915), .opened)
        XCTAssertNil(detector.record(normal, from: peripheral, at: 5.416))
        XCTAssertEqual(detector.record(close, from: peripheral, at: 7.209), .closed)
        XCTAssertNil(detector.record(normal, from: peripheral, at: 10.808))
        XCTAssertEqual(detector.confirmReopen(from: peripheral, at: 11.308), .opened)
        XCTAssertEqual(detector.record(close, from: peripheral, at: 15.310), .closed)
    }

    func testStatusRequiresARecentCloseFromTheSamePeripheral() {
        var detector = LidEventDetector()
        let another = UUID()
        XCTAssertEqual(detector.record(close, from: peripheral, at: 0), .closed)
        XCTAssertNil(detector.record(normal, from: another, at: 0.1))
        XCTAssertNil(detector.record(normal, from: peripheral, at: 12))
    }

    func testAnUnrelatedPeripheralDoesNotDiscardPendingReopenEvidence() {
        var detector = LidEventDetector()
        XCTAssertEqual(detector.record(close, from: peripheral, at: 0), .closed)
        XCTAssertEqual(detector.record(open, from: UUID(), at: 2.5), .opened)
        XCTAssertNil(detector.record(normal, from: peripheral, at: 3.6))
        XCTAssertEqual(detector.confirmReopen(from: peripheral, at: 4.1), .opened)
    }

    func testPairingClearsPreviousCloseEvidenceForStatusPackets() {
        var detector = LidEventDetector()
        XCTAssertEqual(detector.record(close, from: peripheral, at: 0), .closed)
        XCTAssertNil(detector.record(pairing, from: peripheral, at: 0.1))
        XCTAssertNil(detector.record(normal, from: peripheral, at: 2.2))
        XCTAssertNil(detector.record(normal, from: peripheral, at: 2.4))
    }

    func testAlternatingCloseAndStatusPacketsDoNotReopenThePanel() {
        var detector = LidEventDetector()
        XCTAssertEqual(detector.record(open, from: peripheral, at: 0), .opened)
        XCTAssertEqual(detector.record(close, from: peripheral, at: 1), .closed)
        XCTAssertNil(detector.record(normal, from: peripheral, at: 1.301))
        XCTAssertNotNil(detector.reopenDeadline(for: peripheral))
        XCTAssertNil(detector.record(close, from: peripheral, at: 1.306))
        for (statusTime, closeTime) in [(1.881, 1.897), (2.205, 2.243)] {
            XCTAssertNil(detector.record(normal, from: peripheral, at: statusTime))
            XCTAssertNil(detector.record(close, from: peripheral, at: closeTime))
            XCTAssertNil(detector.reopenDeadline(for: peripheral))
            XCTAssertNil(detector.confirmReopen(from: peripheral, at: statusTime + 0.5))
        }
        XCTAssertNil(detector.record(normal, from: peripheral, at: 3.735))
        XCTAssertNil(detector.reopenDeadline(for: peripheral))
        XCTAssertNil(detector.record(standby, from: peripheral, at: 7.389))
        XCTAssertNil(detector.record(normal, from: peripheral, at: 7.393))
        XCTAssertNil(detector.reopenDeadline(for: peripheral))
    }

    func testStandbyCancelsOrBlocksOverlappingStatusAndExplicitOpenStillWins() {
        var detector = LidEventDetector()
        XCTAssertEqual(detector.record(close, from: peripheral, at: 0), .closed)
        XCTAssertNil(detector.record(normal, from: peripheral, at: 0.3))
        XCTAssertNil(detector.record(standby, from: peripheral, at: 0.5))
        XCTAssertNil(detector.record(normal, from: peripheral, at: 0.503))
        XCTAssertNil(detector.reopenDeadline(for: peripheral))
        XCTAssertNil(detector.confirmReopen(from: peripheral, at: 0.8))
        XCTAssertEqual(detector.record(open, from: peripheral, at: 0.81), .opened)
    }

    func testSingleEarStandbyBlocksStatusUntilDedicatedOpen() {
        var detector = LidEventDetector()
        var singleStandby = Data(standby.dropLast())
        singleStandby[3] = 0x7F
        XCTAssertEqual(detector.record(close, from: peripheral, at: 0), .closed)
        XCTAssertNil(detector.record(singleStandby, from: peripheral, at: 0.2))
        XCTAssertNil(detector.record(normal, from: peripheral, at: 1))
        XCTAssertNil(detector.reopenDeadline(for: peripheral))
        XCTAssertNil(detector.record(standby, from: peripheral, at: 1.2))
        XCTAssertNil(detector.record(normal, from: peripheral, at: 1.5))
        XCTAssertNil(detector.confirmReopen(from: peripheral, at: 2))
        XCTAssertEqual(detector.record(open, from: peripheral, at: 2.1), .opened)
    }

    func testLaterStandbyCannotRearmAConflictingCloseEpisode() {
        var detector = LidEventDetector()
        // The case kept advertising ordinary status after the burst of conflicting packets.
        XCTAssertEqual(detector.record(close, from: peripheral, at: 0), .closed)
        XCTAssertNil(detector.record(normal, from: peripheral, at: 0.1))
        XCTAssertNil(detector.record(close, from: peripheral, at: 0.11))
        XCTAssertEqual(detector.record(close, from: peripheral, at: 6), .closed)
        XCTAssertNil(detector.record(standby, from: peripheral, at: 7))
        XCTAssertNil(detector.record(close, from: peripheral, at: 7.001))
        XCTAssertNil(detector.record(normal, from: peripheral, at: 7.633))
        XCTAssertNil(detector.confirmReopen(from: peripheral, at: 8.2))
    }

    func testRepeatedStatusDoesNotDelayConfirmationAndDedicatedOpenCancelsIt() throws {
        var detector = LidEventDetector()
        XCTAssertEqual(detector.record(close, from: peripheral, at: 0), .closed)
        XCTAssertNil(detector.record(normal, from: peripheral, at: 0.2))
        let deadline = try XCTUnwrap(detector.reopenDeadline(for: peripheral))
        XCTAssertNil(detector.record(normal, from: peripheral, at: 0.5))
        XCTAssertEqual(detector.reopenDeadline(for: peripheral), deadline)
        XCTAssertEqual(detector.record(open, from: peripheral, at: 0.6), .opened)
        XCTAssertNil(detector.confirmReopen(from: peripheral, at: deadline))
    }
}
