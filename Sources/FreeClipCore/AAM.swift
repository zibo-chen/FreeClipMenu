import Foundation

public struct Frame {
    public let command: UInt16
    public let tlv: [(UInt8, [UInt8])]

    public init(command: UInt16, tlv: [(UInt8, [UInt8])]) {
        self.command = command
        self.tlv = tlv
    }

    public var fields: [UInt8: [UInt8]] {
        Dictionary(tlv, uniquingKeysWith: { first, _ in first })
    }

    public var encoded: [UInt8] {
        let length = 3 + tlv.reduce(0) { $0 + $1.1.count + 2 }
        var data: [UInt8] = [0x5A, 0, UInt8(truncatingIfNeeded: length), UInt8(length >> 8),
                             UInt8(command >> 8), UInt8(truncatingIfNeeded: command)]
        for (tag, value) in tlv {
            data.append(contentsOf: [tag, UInt8(value.count)])
            data.append(contentsOf: value)
        }
        let crc = Self.checksum(data)
        data.append(contentsOf: [UInt8(crc >> 8), UInt8(truncatingIfNeeded: crc)])
        return data
    }

    static func checksum(_ bytes: some Sequence<UInt8>) -> UInt16 {
        var crc: UInt16 = 0
        for byte in bytes {
            crc ^= UInt16(byte) << 8
            for _ in 0..<8 {
                crc = (crc << 1) ^ ((crc & 0x8000) == 0 ? 0 : 0x1021)
            }
        }
        return crc
    }

    static func decode(_ bytes: ArraySlice<UInt8>) -> Frame? {
        let start = bytes.startIndex
        let end = bytes.endIndex - 2
        guard end - start >= 6,
              checksum(bytes[..<end]) == UInt16(bytes[end]) << 8 | UInt16(bytes[end + 1])
        else { return nil }
        var cursor = start + 6
        var tlv: [(UInt8, [UInt8])] = []
        var seen = Set<UInt8>()
        while cursor < end {
            guard cursor + 2 <= end else { return nil }
            let tag = bytes[cursor]
            let next = cursor + 2 + Int(bytes[cursor + 1])
            guard next <= end, seen.insert(tag).inserted else { return nil }
            tlv.append((tag, Array(bytes[(cursor + 2)..<next])))
            cursor = next
        }
        return Frame(command: UInt16(bytes[start + 4]) << 8 | UInt16(bytes[start + 5]), tlv: tlv)
    }
}

public struct StreamDecoder {
    private var buffer: [UInt8] = []
    public init() {}

    public mutating func append(_ bytes: [UInt8]) -> [Frame] {
        buffer.append(contentsOf: bytes)
        var frames: [Frame] = []
        var cursor = 0
        while buffer.count - cursor >= 4 {
            guard buffer[cursor] == 0x5A,
                  buffer[cursor + 1] == 0 || buffer[cursor + 3] == 0 else {
                cursor += 1
                continue
            }
            // The reserved zero byte can be at either end of the length field.
            let highByte = buffer[cursor + 1] | buffer[cursor + 3]
            let length = 5 + Int(buffer[cursor + 2]) + Int(highByte) * 256
            guard (8...4096).contains(length) else {
                cursor += 1
                continue
            }
            guard length <= buffer.count - cursor else { break }
            if let frame = Frame.decode(buffer[cursor..<(cursor + length)]) {
                frames.append(frame)
                cursor += length
            } else {
                cursor += 1
            }
        }
        if cursor > 0 { buffer.removeFirst(cursor) }
        return frames
    }
}

public enum Query: CaseIterable {
    case identity, battery, eq, spatial, lowLatency
    case doubleTap, tripleTap, swipe, longPress
    case wear, adaptive, drop, head, noisy, dual, caseSound, language, quality

    private static let frames = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.makeFrame()) })
    private static let byCommand = Dictionary(grouping: allCases, by: { $0.frame.command })

    public var frame: Frame { Self.frames[self]! }

    private func makeFrame() -> Frame {
        switch self {
        case .identity: return read(0x0107, Array(UInt8(1)...0x0C) + [0x0F, 0x18, 0x19])
        case .battery: return read(0x0108, [1, 2, 3])
        case .eq: return read(0x2B4A, [2])
        case .spatial: return feature(0x18, [2, 3])
        case .lowLatency: return read(0x2B6C, [2])
        case .doubleTap: return read(0x0120, [1, 2])
        case .tripleTap: return read(0x0126, [1, 2])
        case .swipe: return read(0x2B1F, [1, 2])
        case .longPress: return read(0x2B17, [1, 2])
        case .wear: return read(0x2B11, [1])
        case .adaptive: return feature(0x02, [2])
        case .drop: return feature(0x07, [2])
        case .head: return feature(0x0B, [])
        case .noisy: return read(0x2B88, [1])
        case .dual: return read(0x2B2F, [1])
        case .caseSound: return read(0x2BB1, [2, 3])
        case .language: return read(0x0C02, [1, 2])
        case .quality: return read(0x2BA3, [1])
        }
    }

    public func matches(_ reply: Frame) -> Bool {
        guard reply.command == frame.command else { return false }
        return matches(fields: reply.fields)
    }

    static func matching(command: UInt16, fields: [UInt8: [UInt8]]) -> Query? {
        byCommand[command]?.first { $0.matches(fields: fields) }
    }

    private func matches(fields: [UInt8: [UInt8]]) -> Bool {
        if frame.command == 0x2BB4 && fields[1] != frame.tlv.first?.1 { return false }
        switch self {
        case .identity: return !(fields[0x0A]?.isEmpty ?? true)
        case .battery: return (fields[2]?.count ?? 0) >= 2
        case .language: return fields[3] != nil
        case .doubleTap, .tripleTap, .swipe, .longPress:
            return fields[1]?.count == 1 || fields[2]?.count == 1
        case .wear, .noisy, .dual: return fields[1]?.count == 1
        default: return fields[2]?.count == 1
        }
    }

    private func read(_ command: UInt16, _ types: [UInt8]) -> Frame {
        Frame(command: command, tlv: types.map { ($0, []) })
    }

    private func feature(_ selector: UInt8, _ types: [UInt8]) -> Frame {
        Frame(command: 0x2BB4, tlv: [(1, [selector])] + types.map { ($0, []) })
    }
}
