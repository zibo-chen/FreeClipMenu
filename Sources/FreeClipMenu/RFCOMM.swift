import AppKit
@preconcurrency import IOBluetooth
import FreeClipCore

enum BluetoothFailure: LocalizedError {
    case noDevice, noService, openFailed, closed, timeout, sendFailed, busy

    var errorDescription: String? {
        switch self {
        case .noDevice: return "请在系统蓝牙设置中连接耳机。"
        case .noService: return "耳机没有提供可用的控制通道。"
        case .openFailed: return "无法打开耳机控制通道。"
        case .closed: return "耳机控制通道已断开。"
        case .timeout: return "耳机没有及时回复。"
        case .sendFailed: return "未能发送耳机指令。"
        case .busy: return "耳机正在处理上一条指令。"
        }
    }
}

@MainActor
protocol HeadphoneSession: Wire {
    var onFrame: ((Frame) -> Void)? { get set }
    var onDisconnect: (() -> Void)? { get set }
    var onDeviceConnected: ((Bool) -> Void)? { get set }
    func setConnectionMonitoring(_ enabled: Bool)
    func connect(collectorOnly: Bool) async throws
    func disconnect()
}

@MainActor
final class RFCOMM: NSObject, HeadphoneSession, IOBluetoothRFCOMMChannelDelegate {
    var onFrame: ((Frame) -> Void)?
    var onDisconnect: (() -> Void)?
    var onDeviceConnected: ((Bool) -> Void)?

    private var connectNotification: IOBluetoothUserNotification?
    private var notifiedDevice: IOBluetoothDevice?
    private var channel: IOBluetoothRFCOMMChannel?
    private var decoder = StreamDecoder()
    private var opening: CheckedContinuation<Void, Error>?
    private var openTimer: Task<Void, Never>?
    private var reading: (query: Query, writeID: UInt, continuation: CheckedContinuation<Frame, Error>)?
    private var readTimer: Task<Void, Never>?
    private struct PendingWrite {
        let data: NSMutableData
        var completion: CheckedContinuation<Void, Error>?
    }

    private var writes: [UInt: PendingWrite] = [:]
    private var writeTimer: Task<Void, Never>?
    private var controlWriteID: UInt?
    private var nextWriteID: UInt = 1

    func setConnectionMonitoring(_ enabled: Bool) {
        if enabled {
            guard connectNotification == nil else { return }
            connectNotification = IOBluetoothDevice.register(
                forConnectNotifications: self, selector: #selector(deviceConnected(_:device:))
            )
        } else {
            let notification = connectNotification
            connectNotification = nil
            notifiedDevice = nil
            notification?.unregister()
        }
    }

    @objc nonisolated private func deviceConnected(_ notification: IOBluetoothUserNotification,
                                                  device: IOBluetoothDevice) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.connectNotification === notification,
                  Self.isFreeClip(device), device.isPaired() else { return }
            self.notifiedDevice = device
            self.onDeviceConnected?(Self.isCollector(device))
        }
    }

    func connect(collectorOnly: Bool) async throws {
        if channel?.isOpen() == true { return }
        guard opening == nil else { throw BluetoothFailure.busy }
        let candidate = notifiedDevice
        notifiedDevice = nil
        let device = if let candidate, candidate.isConnected(), !collectorOnly || Self.isCollector(candidate) {
            candidate
        } else {
            Self.connectedHeadphone(collectorOnly: collectorOnly)
        }
        guard let device else { throw BluetoothFailure.noDevice }
        guard hasControlService(device) else { throw BluetoothFailure.noService }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            opening = continuation
            var candidate: IOBluetoothRFCOMMChannel?
            let result = device.openRFCOMMChannelAsync(&candidate, withChannelID: 1, delegate: self)
            guard result == kIOReturnSuccess, let candidate else {
                finishOpening(.failure(BluetoothFailure.openFailed))
                return
            }
            channel = candidate
            openTimer = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                self?.finishOpening(.failure(BluetoothFailure.openFailed))
                self?.disconnect()
            }
        }
    }

    func disconnect() {
        let old = channel
        channel = nil
        if let old {
            _ = old.setDelegate(nil)
            _ = old.close()
        }
        decoder = StreamDecoder()
        finishOpening(.failure(BluetoothFailure.closed))
        finishReading(.failure(BluetoothFailure.closed))
        writeTimer?.cancel()
        writeTimer = nil
        controlWriteID = nil
        for write in writes.values { write.completion?.resume(throwing: BluetoothFailure.closed) }
        writes.removeAll()
    }

    func send(_ frame: Frame) async throws {
        guard controlWriteID == nil else { throw BluetoothFailure.busy }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            do {
                let id = try enqueue(frame, completion: continuation)
                controlWriteID = id
                writeTimer = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    guard let self, self.controlWriteID == id, let pending = self.writes[id]?.completion else { return }
                    self.controlWriteID = nil
                    self.writeTimer = nil
                    self.writes[id]?.completion = nil
                    pending.resume(throwing: BluetoothFailure.timeout)
                }
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    func request(_ query: Query) async throws -> Frame {
        guard reading == nil else { throw BluetoothFailure.busy }
        return try await withCheckedThrowingContinuation { continuation in
            do {
                let id = try enqueue(query.frame)
                reading = (query, id, continuation)
            } catch {
                continuation.resume(throwing: error)
                return
            }
            readTimer = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(1400)) } catch { return }
                self?.finishReading(.failure(BluetoothFailure.timeout))
            }
        }
    }

    private func enqueue(_ frame: Frame, completion: CheckedContinuation<Void, Error>? = nil) throws -> UInt {
        guard let channel, channel.isOpen() else { throw BluetoothFailure.closed }
        let data = NSMutableData(data: Data(frame.encoded))
        let id = nextWriteID
        nextWriteID += 1
        writes[id] = PendingWrite(data: data, completion: completion)
        let status = channel.writeAsync(data.mutableBytes, length: UInt16(data.length),
                                        refcon: UnsafeMutableRawPointer(bitPattern: id))
        if status != kIOReturnSuccess {
            writes[id] = nil
            throw BluetoothFailure.sendFailed
        }
        return id
    }

    private func finishOpening(_ result: Result<Void, Error>) {
        openTimer?.cancel()
        openTimer = nil
        let continuation = opening
        opening = nil
        continuation?.resume(with: result)
    }

    private func finishReading(_ result: Result<Frame, Error>) {
        readTimer?.cancel()
        readTimer = nil
        let continuation = reading?.continuation
        reading = nil
        continuation?.resume(with: result)
    }

    nonisolated func rfcommChannelOpenComplete(_ channel: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        let identity = channel.map(ObjectIdentifier.init)
        DispatchQueue.main.async { [weak self] in
            guard let self, let active = self.channel, ObjectIdentifier(active) == identity else { return }
            if error == kIOReturnSuccess {
                self.finishOpening(.success(()))
            } else {
                self.finishOpening(.failure(BluetoothFailure.openFailed))
                self.disconnect()
            }
        }
    }

    nonisolated func rfcommChannelClosed(_ channel: IOBluetoothRFCOMMChannel!) {
        let identity = channel.map(ObjectIdentifier.init)
        DispatchQueue.main.async { [weak self] in
            guard let self, let active = self.channel, ObjectIdentifier(active) == identity else { return }
            let wasOpening = self.opening != nil
            self.channel = nil
            self.disconnect()
            if !wasOpening { self.onDisconnect?() }
        }
    }

    nonisolated func rfcommChannelData(_ channel: IOBluetoothRFCOMMChannel!, data pointer: UnsafeMutableRawPointer!, length: Int) {
        guard let pointer, length > 0 else { return }
        let bytes = Array(UnsafeBufferPointer(start: pointer.assumingMemoryBound(to: UInt8.self), count: length))
        let identity = channel.map(ObjectIdentifier.init)
        DispatchQueue.main.async { [weak self] in
            guard let self, let active = self.channel, ObjectIdentifier(active) == identity else { return }
            for frame in self.decoder.append(bytes) {
                if frame.command == 0x0127 { self.onFrame?(frame) }
                if self.reading?.query.matches(frame) == true {
                    self.finishReading(.success(frame))
                }
            }
        }
    }

    nonisolated func rfcommChannelWriteComplete(_ channel: IOBluetoothRFCOMMChannel!,
                                                refcon: UnsafeMutableRawPointer!, status error: IOReturn) {
        let id = refcon.map { UInt(bitPattern: $0) }
        let identity = channel.map(ObjectIdentifier.init)
        DispatchQueue.main.async { [weak self] in
            guard let id, let self, let active = self.channel, ObjectIdentifier(active) == identity,
                  let write = self.writes.removeValue(forKey: id) else { return }
            if let completion = write.completion {
                self.controlWriteID = nil
                self.writeTimer?.cancel()
                self.writeTimer = nil
                if error == kIOReturnSuccess { completion.resume() }
                else { completion.resume(throwing: BluetoothFailure.sendFailed) }
            } else if error != kIOReturnSuccess, self.reading?.writeID == id {
                self.finishReading(.failure(BluetoothFailure.sendFailed))
            }
        }
    }

    static func hasPairedCollector() -> Bool {
        pairedHeadphones().contains(where: isCollector)
    }

    private static func connectedHeadphone(collectorOnly: Bool) -> IOBluetoothDevice? {
        var fallback: IOBluetoothDevice?
        for device in pairedHeadphones() where device.isConnected() {
            if isCollector(device) { return device }
            if !collectorOnly && fallback == nil { fallback = device }
        }
        return fallback
    }

    private static func pairedHeadphones() -> [IOBluetoothDevice] {
        (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []).filter(isFreeClip)
    }

    private static func isFreeClip(_ device: IOBluetoothDevice) -> Bool {
        (device.name ?? device.nameOrAddress ?? "").localizedCaseInsensitiveContains("FreeClip 2")
    }

    private static func isCollector(_ device: IOBluetoothDevice) -> Bool {
        (device.name ?? device.nameOrAddress ?? "").contains("典藏版")
    }

    private func hasControlService(_ device: IOBluetoothDevice) -> Bool {
        (device.services as? [IOBluetoothSDPServiceRecord] ?? []).contains { service in
            var id: BluetoothRFCOMMChannelID = 0
            guard service.getRFCOMMChannelID(&id) == kIOReturnSuccess, id == 1 else { return false }
            let name = service.getServiceName()
            return name == "Private COM" || name == "Serial Port"
        }
    }
}
