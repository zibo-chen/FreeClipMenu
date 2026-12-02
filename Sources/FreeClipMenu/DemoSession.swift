import FreeClipCore

@MainActor
final class DemoSession: HeadphoneSession {
    var onFrame: ((Frame) -> Void)?
    var onDisconnect: (() -> Void)?
    var onDeviceConnected: ((Bool) -> Void)?
    private let available: Bool
    private var values: [Setting: UInt8] = [
        .eq: 1, .spatialMode: 0, .spatialScene: 0, .lowLatency: 0,
        .wear: 1, .adaptive: 1, .adaptiveSensitivity: 1, .drop: 1, .head: 0,
        .nod: 1, .shake: 2, .noisy: 0, .dual: 1, .caseSound: 1,
        .doubleLeft: 1, .doubleRight: 1, .tripleLeft: 7, .tripleRight: 2,
        .swipeLeft: 0, .swipeRight: 0, .longLeft: 0, .longRight: 0, .quality: 0
    ]

    init(available: Bool = true) {
        self.available = available
    }

    func connect(collectorOnly: Bool) async throws {
        if !available { throw BluetoothFailure.noDevice }
    }
    func setConnectionMonitoring(_ enabled: Bool) {}
    func disconnect() {}

    func send(_ frame: Frame) async throws {
        for setting in Setting.allCases {
            for choice in setting.choices where setting.write(choice.id)?.encoded == frame.encoded {
                values[setting] = choice.id
                return
            }
        }
        throw ControlError.unsupported
    }

    private func field(_ tag: UInt8, _ setting: Setting) -> (UInt8, [UInt8]) {
        (tag, [values[setting] ?? 0])
    }

    func request(_ query: Query) async throws -> Frame {
        let fields: [(UInt8, [UInt8])]
        switch query {
        case .identity: fields = [(0x0A, Array("BTFT0027-000173".utf8)), (3, Array("HL1SAKM_Ver.A".utf8)),
                                  (7, Array("HarmonyOS 7.0.0.526(F003H003C01)".utf8)), (0x19, [5])]
        case .battery: fields = [(2, [82, 76, 78]), (3, [0, 0, 0])]
        case .eq: fields = [field(2, .eq), (3, [1, 0x0A, 3, 9])]
        case .spatial: fields = [(1, [0x18]), field(2, .spatialMode), field(3, .spatialScene)]
        case .lowLatency: fields = [field(2, .lowLatency)]
        case .doubleTap: fields = [field(1, .doubleLeft), field(2, .doubleRight)]
        case .tripleTap: fields = [field(1, .tripleLeft), field(2, .tripleRight)]
        case .swipe: fields = [field(1, .swipeLeft), field(2, .swipeRight)]
        case .longPress: fields = [field(1, .longLeft), field(2, .longRight)]
        case .wear: fields = [field(1, .wear)]
        case .adaptive: fields = [(1, [2]), field(2, .adaptive), field(3, .adaptiveSensitivity)]
        case .drop: fields = [(1, [7]), field(2, .drop)]
        case .head: fields = [(1, [0x0B]), field(2, .head), field(3, .nod), field(4, .shake)]
        case .noisy: fields = [field(1, .noisy)]
        case .dual: fields = [field(1, .dual)]
        case .caseSound: fields = [field(2, .caseSound)]
        case .language: fields = [(3, Array("zh-CN,en-GB".utf8))]
        case .quality: fields = [field(2, .quality)]
        }
        return Frame(command: query.frame.command, tlv: fields)
    }
}
