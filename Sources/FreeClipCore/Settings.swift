import Foundation

public struct Choice: Identifiable, Hashable {
    public let id: UInt8
    public let title: String
    init(_ id: UInt8, _ title: String) {
        self.id = id
        self.title = title
    }
}

public enum Setting: CaseIterable, Hashable {
    case eq, spatialMode, spatialScene, lowLatency
    case wear, adaptive, adaptiveSensitivity, drop, head, nod, shake, noisy, dual, caseSound
    case doubleLeft, doubleRight, tripleLeft, tripleRight, swipeLeft, swipeRight, longLeft, longRight
    case quality

    private static let choicesBySetting = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.makeChoices()) })
    private static let byQuery = Dictionary(grouping: allCases, by: \.query)

    public static func settings(for query: Query) -> [Setting] { byQuery[query, default: []] }

    public var query: Query {
        switch self {
        case .eq: return .eq
        case .spatialMode, .spatialScene: return .spatial
        case .lowLatency: return .lowLatency
        case .wear: return .wear
        case .adaptive, .adaptiveSensitivity: return .adaptive
        case .drop: return .drop
        case .head, .nod, .shake: return .head
        case .noisy: return .noisy
        case .dual: return .dual
        case .caseSound: return .caseSound
        case .doubleLeft, .doubleRight: return .doubleTap
        case .tripleLeft, .tripleRight: return .tripleTap
        case .swipeLeft, .swipeRight: return .swipe
        case .longLeft, .longRight: return .longPress
        case .quality: return .quality
        }
    }

    public var choices: [Choice] { Self.choicesBySetting[self, default: []] }
    public var isWritable: Bool { self != .quality }

    private func makeChoices() -> [Choice] {
        switch self {
        case .eq: return [.init(1, "默认"), .init(0x0A, "运动"), .init(3, "高音"), .init(9, "人声")]
        case .spatialMode: return [.init(0, "关闭"), .init(1, "头部跟踪"), .init(2, "固定")]
        case .spatialScene: return [.init(0, "默认"), .init(1, "有声剧场"), .init(2, "电影院"), .init(3, "音乐厅")]
        case .adaptiveSensitivity: return [.init(0, "低"), .init(1, "默认"), .init(2, "高")]
        case .nod, .shake: return [.init(0, "无"), .init(1, "接听来电"), .init(2, "拒接来电")]
        case .doubleLeft, .doubleRight:
            return [.init(1, "播放／暂停"), .init(2, "下一首"), .init(7, "切换空间音频"),
                    .init(0, "唤醒语音助手"), .init(0xFF, "无")]
        case .tripleLeft, .tripleRight: return [.init(2, "下一首"), .init(7, "上一首"), .init(0xFF, "无")]
        case .swipeLeft, .swipeRight: return [.init(0, "调节音量"), .init(0xFF, "无")]
        case .longLeft, .longRight: return [.init(0, "唤醒语音助手"), .init(0xFF, "无")]
        case .quality: return [.init(0, "连接优先"), .init(1, "音质优先")]
        default: return [.init(0, "关闭"), .init(1, "开启")]
        }
    }

    public func label(for value: UInt8?) -> String {
        guard let value else { return "未读取" }
        return choices.first(where: { $0.id == value })?.title ?? String(format: "未知 (0x%02X)", value)
    }

    public func value(in reply: Frame) -> UInt8? {
        guard query.matches(reply) else { return nil }
        return value(inFields: reply.fields)
    }

    fileprivate func value(inFields fields: [UInt8: [UInt8]]) -> UInt8? {
        let tag: UInt8
        switch self {
        case .wear, .noisy, .dual, .doubleLeft, .tripleLeft, .swipeLeft, .longLeft: tag = 1
        case .nod, .spatialScene, .adaptiveSensitivity: tag = 3
        case .shake: tag = 4
        default: tag = 2
        }
        guard let field = fields[tag], field.count == 1 else { return nil }
        return field[0]
    }

    public func write(_ value: UInt8) -> Frame? {
        guard choices.contains(where: { $0.id == value }) else { return nil }
        switch self {
        case .eq: return command(0x2B49, 1, value)
        case .spatialMode: return feature(0x18, 2, value)
        case .spatialScene: return feature(0x18, 3, value)
        case .lowLatency: return command(0x2B6C, 1, value)
        case .wear: return command(0x2B10, 1, value)
        case .adaptive: return feature(0x02, 2, value)
        case .adaptiveSensitivity: return feature(0x02, 3, value)
        case .drop: return feature(0x07, 2, value)
        case .head: return feature(0x0B, 2, value)
        case .nod: return feature(0x0B, 3, value)
        case .shake: return feature(0x0B, 4, value)
        case .noisy: return command(0x2B87, 1, value)
        case .dual: return command(0x2B2E, 1, value)
        case .caseSound: return command(0x2BB1, 1, value)
        case .doubleLeft, .doubleRight: return command(0x011F, self == .doubleLeft ? 1 : 2, value)
        case .tripleLeft, .tripleRight: return command(0x0125, self == .tripleLeft ? 1 : 2, value)
        case .swipeLeft, .swipeRight: return command(0x2B1E, self == .swipeLeft ? 1 : 2, value)
        case .longLeft, .longRight: return command(0x2B16, self == .longLeft ? 1 : 2, value)
        case .quality: return nil
        }
    }

    private func command(_ id: UInt16, _ tag: UInt8, _ value: UInt8) -> Frame {
        Frame(command: id, tlv: [(tag, [value])])
    }

    private func feature(_ selector: UInt8, _ tag: UInt8, _ value: UInt8) -> Frame {
        Frame(command: 0x2BB4, tlv: [(1, [selector]), (tag, [value])])
    }
}

public struct BatteryLevel: Equatable {
    public let percent: Int?
    public let charging: Bool?
    public let inCase: Bool?

    init(percent: Int?, charging: Bool?, inCase: Bool? = nil) {
        self.percent = percent
        self.charging = charging
        self.inCase = inCase
    }
}

public struct DeviceState: Equatable {
    public private(set) var model: String?
    public private(set) var hardware: String?
    public private(set) var firmware: String?
    public private(set) var color: UInt8?
    public private(set) var supportedLanguages: String?
    public private(set) var battery: [BatteryLevel?] = [nil, nil, nil]
    public private(set) var eqChoices: [UInt8]?
    private var values: [Setting: UInt8] = [:]

    public init() {}

    public subscript(setting: Setting) -> UInt8? { values[setting] }

    @discardableResult
    public mutating func apply(_ reply: Frame) -> Query? {
        let fields = reply.fields
        var presetsChanged = false
        switch reply.command {
        case 0x0107:
            let updated = (string(fields[0x0A]) ?? model, string(fields[0x03]) ?? hardware,
                           string(fields[0x07]) ?? firmware, fields[0x19]?.first ?? color)
            guard (model, hardware, firmware, color) != updated else { return nil }
            (model, hardware, firmware, color) = updated
            return .identity
        case 0x0108, 0x0127:
            guard let levels = fields[2] else { return nil }
            let updated = (0..<3).map { index -> BatteryLevel? in
                let isEarbud = index < 2
                let charging = fields[3]?.dropFirst(index).first.map { $0 != 0 }
                let inCase = isEarbud ? fields[5]?.dropFirst(index).first.flatMap { state in
                    state <= 1 ? state == 1 : nil
                } : nil
                // FreeClip 2 can report 0 for an unavailable earbud level. The case can report a real 0%.
                let percent = levels.dropFirst(index).first.flatMap { level -> Int? in
                    guard level <= 100, !isEarbud || level > 0 else { return nil }
                    return Int(level)
                }
                guard percent != nil || charging == true || inCase == true else { return nil }
                return BatteryLevel(percent: percent, charging: charging, inCase: inCase)
            }
            guard battery != updated else { return nil }
            battery = updated
            return .battery
        case 0x2B4A:
            if let presets = fields[3], !presets.isEmpty, eqChoices != presets {
                eqChoices = presets
                presetsChanged = true
            }
        case 0x0C02:
            guard let languages = string(fields[3]), supportedLanguages != languages else { return nil }
            supportedLanguages = languages
            return .language
        default: break
        }
        if let query = Query.matching(command: reply.command, fields: fields) {
            var changed = presetsChanged
            for setting in Setting.settings(for: query) {
                if let value = setting.value(inFields: fields), values[setting] != value {
                    values[setting] = value
                    changed = true
                }
            }
            return changed ? query : nil
        }
        // A preset list can arrive without the selected EQ value.
        return presetsChanged ? .eq : nil
    }

    private func string(_ bytes: [UInt8]?) -> String? {
        guard let bytes, !bytes.isEmpty else { return nil }
        return String(bytes: bytes.prefix(while: { $0 != 0 }), encoding: .utf8)
    }
}

@MainActor
public protocol Wire: AnyObject {
    func send(_ frame: Frame) async throws
    func request(_ query: Query) async throws -> Frame
}

public enum ControlError: LocalizedError {
    case readOnly, unsupported
    case unconfirmed(Frame)
    public var errorDescription: String? {
        switch self {
        case .readOnly: return "当前以只读模式运行。"
        case .unsupported: return "这项操作在当前设备上不可用。"
        case .unconfirmed: return "耳机没有确认新设置。"
        }
    }
}

@MainActor
public struct SettingsClient {
    private let wire: any Wire
    private let readOnly: Bool

    public init(wire: any Wire, readOnly: Bool = false) {
        self.wire = wire
        self.readOnly = readOnly
    }

    public func apply(_ setting: Setting, value: UInt8) async throws -> Frame {
        guard !readOnly else { throw ControlError.readOnly }
        guard let frame = setting.write(value) else { throw ControlError.unsupported }
        try await wire.send(frame)
        let settleBy = ContinuousClock.now + .milliseconds(220)
        try Task.checkCancellation()
        let immediate = try await wire.request(setting.query)
        if setting.value(in: immediate) == value { return immediate }

        // Write completion confirms transmission. An immediate read can still return the old value.
        try await ContinuousClock().sleep(until: settleBy)
        let confirmed = try await wire.request(setting.query)
        guard setting.value(in: confirmed) == value else { throw ControlError.unconfirmed(confirmed) }
        return confirmed
    }
}
