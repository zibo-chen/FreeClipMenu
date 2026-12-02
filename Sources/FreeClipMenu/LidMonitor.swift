import CoreBluetooth
import FreeClipCore

@MainActor
final class LidMonitor {
    private var scanner: LidScanner?
    private var generation = 0
    var onEvent: ((LidEvent, UUID) -> Void)?

    func start() {
        guard scanner == nil else { return }
        generation += 1
        let token = generation
        let scanner = LidScanner { [weak self] event, peripheral in
            if event == .closed { menuPerformance.emitEvent("Lid close advertisement") }
            DispatchQueue.main.async {
                guard let self, self.scanner != nil, self.generation == token else { return }
                self.onEvent?(event, peripheral)
            }
        }
        self.scanner = scanner
        scanner.start()
    }

    func stop() {
        let old = scanner
        scanner = nil
        old?.stop()
    }
}

// The manager and detector are confined to the scan queue.
private final class LidScanner: NSObject, CBCentralManagerDelegate, @unchecked Sendable {
    private static let service = CBUUID(string: "FDEE")
    private let queue = DispatchQueue(label: "local.freeclip.menu.lid-scan")
    private let onEvent: @Sendable (LidEvent, UUID) -> Void
    private var manager: CBCentralManager?
    private var detector = LidEventDetector()
    private var reopenConfirmations: [UUID: (deadline: TimeInterval, work: DispatchWorkItem)] = [:]

    init(onEvent: @escaping @Sendable (LidEvent, UUID) -> Void) {
        self.onEvent = onEvent
    }

    func start() {
        queue.async { self.manager = CBCentralManager(delegate: self, queue: self.queue) }
    }

    func stop() {
        queue.async {
            self.manager?.stopScan()
            self.manager = nil
            self.resetDetector()
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === manager else { return }
        guard central.state == .poweredOn else {
            resetDetector()
            return
        }
        // The captured FDEE packets contained service data without a service UUID list.
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard central === manager,
              let services = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data],
              let data = services[Self.service]
        else { return }
        let identifier = peripheral.identifier
        let now = ProcessInfo.processInfo.systemUptime
        if let event = detector.record(data, from: identifier, at: now) { onEvent(event, identifier) }
        scheduleReopen(for: identifier, now: now)
    }

    private func scheduleReopen(for peripheral: UUID, now: TimeInterval) {
        let deadline = detector.reopenDeadline(for: peripheral)
        guard reopenConfirmations[peripheral]?.deadline != deadline else { return }
        reopenConfirmations.removeValue(forKey: peripheral)?.work.cancel()
        guard let deadline else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.reopenConfirmations[peripheral]?.deadline == deadline else { return }
            self.reopenConfirmations.removeValue(forKey: peripheral)
            let now = ProcessInfo.processInfo.systemUptime
            if let event = self.detector.confirmReopen(from: peripheral, at: now) {
                self.onEvent(event, peripheral)
            }
            self.scheduleReopen(for: peripheral, now: now)
        }
        reopenConfirmations[peripheral] = (deadline, work)
        queue.asyncAfter(deadline: .now() + max(0, deadline - now), execute: work)
    }

    private func resetDetector() {
        for confirmation in reopenConfirmations.values { confirmation.work.cancel() }
        reopenConfirmations.removeAll()
        detector = LidEventDetector()
    }
}
