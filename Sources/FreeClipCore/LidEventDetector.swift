import Foundation

public enum LidEvent: Equatable, Sendable {
    case opened, closed
}

public struct LidEventDetector {
    private static let collectorOpenPrefix: [UInt8] = [0x01, 0x02, 0x0B, 0xFF, 0x0D, 0x03, 0x00, 0x01, 0x73]
    private static let collectorClosePrefix: [UInt8] = [0x01, 0x01, 0x00, 0x02, 0xC7, 0x03, 0x00, 0x01, 0x73]
    private static let collectorPairingPrefix: [UInt8] = [0x01, 0x01, 0x01, 0x02, 0xC7, 0x03, 0x00, 0x01, 0x73]
    private static let collectorNormalStatusPrefix: [UInt8] = [0x01, 0x02, 0x03, 0xFF, 0x0C, 0x01, 0x00, 0x01, 0x73]
    private static let collectorStandbyPrefix: [UInt8] = [0x01, 0x02, 0x00, 0xFF, 0x08, 0x00, 0x00, 0x01, 0x73]
    private static let collectorSingleStandbyPrefix: [UInt8] = [0x01, 0x02, 0x00, 0x7F, 0x08, 0x00, 0x00, 0x01, 0x73]
    private static let burstGap: TimeInterval = 2
    private static let reopenWindow: TimeInterval = 5
    private static let reopenConfirmationDelay: TimeInterval = 0.5
    private static let overlappingStandbyGap: TimeInterval = 0.1

    private enum Reopen {
        case pending(deadline: TimeInterval)
        case suppressed
    }

    private var lastSeen: [UUID: (event: LidEvent, time: TimeInterval)] = [:]
    private var pairingActivity: [UUID: TimeInterval] = [:]
    private var reopens: [UUID: Reopen] = [:]
    private var lastStandby: [UUID: TimeInterval] = [:]

    public init() {}

    public mutating func record(_ serviceData: Data, from peripheral: UUID, at time: TimeInterval) -> LidEvent? {
        if serviceData.count == 20, serviceData.starts(with: Self.collectorPairingPrefix) {
            pairingActivity[peripheral] = time
            reopens.removeValue(forKey: peripheral)
            if lastSeen[peripheral]?.event == .closed { lastSeen.removeValue(forKey: peripheral) }
            return nil
        }
        let isStandby = serviceData.count == 17 && serviceData.starts(with: Self.collectorStandbyPrefix)
        let isSingleStandby = serviceData.count == 16 && serviceData.starts(with: Self.collectorSingleStandbyPrefix)
        if isStandby || isSingleStandby {
            if isSingleStandby || reopenDeadline(for: peripheral) != nil {
                reopens[peripheral] = .suppressed
            }
            lastStandby[peripheral] = time
            return nil
        }
        let isClose = serviceData.count == 13 && serviceData.starts(with: Self.collectorClosePrefix)
        let isNormalStatus = serviceData.count == 20 && serviceData.starts(with: Self.collectorNormalStatusPrefix)
        if let lastActivity = pairingActivity[peripheral] {
            // The captured pairing recovery emitted byte-identical close packets, even through reconnect.
            if isClose {
                pairingActivity[peripheral] = time
                return nil
            }
            if isNormalStatus {
                if time - lastActivity >= Self.burstGap { pairingActivity.removeValue(forKey: peripheral) }
                return nil
            }
        }

        if serviceData.count == 23, serviceData.starts(with: Self.collectorOpenPrefix) {
            reopens.removeValue(forKey: peripheral)
            return emit(.opened, from: peripheral, at: time)
        }
        if isClose {
            // Once a status packet and a fresh close disagree, wait for reliable lid evidence.
            if reopenDeadline(for: peripheral) != nil { reopens[peripheral] = .suppressed }
            return emit(.closed, from: peripheral, at: time)
        }
        if isNormalStatus, reopens[peripheral] == nil,
           let previous = lastSeen[peripheral], previous.event == .closed,
           time - previous.time <= Self.reopenWindow,
           lastStandby[peripheral].map({ time - $0 >= Self.overlappingStandbyGap }) ?? true {
            reopens[peripheral] = .pending(deadline: time + Self.reopenConfirmationDelay)
        }
        return nil
    }

    public func reopenDeadline(for peripheral: UUID) -> TimeInterval? {
        guard case let .pending(deadline)? = reopens[peripheral] else { return nil }
        return deadline
    }

    public mutating func confirmReopen(from peripheral: UUID, at time: TimeInterval) -> LidEvent? {
        guard let deadline = reopenDeadline(for: peripheral), time >= deadline else { return nil }
        reopens.removeValue(forKey: peripheral)
        return emit(.opened, from: peripheral, at: time)
    }

    private mutating func emit(_ event: LidEvent, from peripheral: UUID, at time: TimeInterval) -> LidEvent? {
        let previous = lastSeen.updateValue((event, time), forKey: peripheral)
        if let previous, previous.event == event, time - previous.time < Self.burstGap { return nil }
        lastSeen = lastSeen.filter { time - $0.value.time <= Self.reopenWindow }
        lastStandby = lastStandby.filter { time - $0.value <= Self.overlappingStandbyGap }
        return event
    }
}
