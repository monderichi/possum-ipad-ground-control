// Clean-room reimplementation from public specifications (mavlink.io "Serialization", "MAVLink 2", "Message Signing",
// "Packet loss"; MAV_COMP_ID values from the MIT common.xml; docs/cleanroom/MAVLinkFraming.md); see
// docs/CLEANROOM_LOG.md. Not derived from Mission Planner.

import Foundation

public enum MAVLinkConstants {
    public static let stxV1: UInt8 = 0xFE
    public static let stxV2: UInt8 = 0xFD
    /// STX through msgid.
    public static let headerLengthV1: Int = 6
    /// STX through msgid (3 bytes).
    public static let headerLengthV2: Int = 10
    public static let signatureLength: Int = 13
    public static let incompatFlagSigned: UInt8 = 0x01
}

/// One received MAVLink frame. Created by the framer only.
public struct MAVLinkPacket: Equatable {
    public enum Version: UInt8 { case v1 = 1, v2 = 2 }

    public let version: Version
    public let sequence: UInt8
    public let systemID: UInt8
    public let componentID: UInt8
    public let messageID: UInt32
    public let incompatFlags: UInt8
    public let compatFlags: UInt8
    /// Payload exactly as received (MAVLink 2 senders may have truncated trailing zeros).
    public let payload: [UInt8]
    /// The 13 signature bytes when the frame is signed (not verified).
    public let signature: [UInt8]?
    /// The whole frame, STX through CRC (and signature).
    public let raw: [UInt8]

    public var info: MAVMessageInfo? { MAVLinkMessages.info(for: messageID) }

    public var name: String { info?.name ?? "UNKNOWN_\(messageID)" }

    public var isSigned: Bool { signature != nil }

    public func decode() -> MAVLinkMessage? {
        MAVLinkMessages.decode(id: messageID, payload: payload)
    }

    public func decode<M: MAVLinkMessage>(_ type: M.Type) -> M? {
        guard messageID == M.mavInfo.id else { return nil }
        return M(payload: MAVLinkPayloadReader(payload, length: M.mavInfo.length))
    }
}

public enum MAVLinkFraming {
    public enum FrameResult {
        case needMoreData
        case invalid(FrameError)
        case frame(MAVLinkPacket, length: Int)
    }

    public enum FrameError: Equatable {
        case notStartByte
        case badCRC
        case unknownMessage(UInt32)
    }

    /// Decides whether a complete, valid frame starts exactly at `start`.
    public static func frame(in buf: [UInt8], at start: Int) -> FrameResult {
        guard start >= 0, start < buf.count else { return .needMoreData }
        let stx = buf[start]
        let isV2: Bool
        switch stx {
        case MAVLinkConstants.stxV2: isV2 = true
        case MAVLinkConstants.stxV1: isV2 = false
        default: return .invalid(.notStartByte)
        }
        let available = buf.count - start
        guard available >= 2 else { return .needMoreData }
        let len = Int(buf[start + 1])
        let header = isV2 ? MAVLinkConstants.headerLengthV2 : MAVLinkConstants.headerLengthV1
        guard available >= header else { return .needMoreData }

        let incompat: UInt8 = isV2 ? buf[start + 2] : 0
        let compat: UInt8 = isV2 ? buf[start + 3] : 0
        let signed = isV2 && (incompat & MAVLinkConstants.incompatFlagSigned) != 0
        let crcAt = start + header + len
        let total = header + len + 2 + (signed ? MAVLinkConstants.signatureLength : 0)
        guard available >= total else { return .needMoreData }

        let seq, sys, comp: UInt8
        let msgID: UInt32
        if isV2 {
            seq = buf[start + 4]
            sys = buf[start + 5]
            comp = buf[start + 6]
            msgID = UInt32(buf[start + 7]) | UInt32(buf[start + 8]) << 8 | UInt32(buf[start + 9]) << 16
        } else {
            seq = buf[start + 2]
            sys = buf[start + 3]
            comp = buf[start + 4]
            msgID = UInt32(buf[start + 5])
        }
        guard let info = MAVLinkMessages.info(for: msgID) else { return .invalid(.unknownMessage(msgID)) }

        let crc = X25CRC.accumulate(info.crcExtra, X25CRC.calculate(buf[(start + 1)..<crcAt]))
        let got = UInt16(buf[crcAt]) | UInt16(buf[crcAt + 1]) << 8
        guard crc == got else { return .invalid(.badCRC) }

        let payload = Array(buf[(start + header)..<crcAt])
        let signature: [UInt8]? = signed ? Array(buf[(crcAt + 2)..<(start + total)]) : nil
        let packet = MAVLinkPacket(version: isV2 ? .v2 : .v1, sequence: seq, systemID: sys, componentID: comp,
                                   messageID: msgID, incompatFlags: incompat, compatFlags: compat,
                                   payload: payload, signature: signature,
                                   raw: Array(buf[start..<(start + total)]))
        return .frame(packet, length: total)
    }

    /// Unsigned MAVLink 2 frame; trailing zero bytes of the payload are dropped (at least one byte is kept).
    public static func encodeV2(messageID: UInt32, crcExtra: UInt8, payload: [UInt8],
                                sequence: UInt8, systemID: UInt8, componentID: UInt8) -> [UInt8] {
        var n = payload.count
        while n > 1 && payload[n - 1] == 0 { n -= 1 }
        if payload.isEmpty { n = 1 }
        var out = [UInt8]()
        out.reserveCapacity(MAVLinkConstants.headerLengthV2 + n + 2)
        out += [MAVLinkConstants.stxV2, UInt8(truncatingIfNeeded: n), 0, 0, sequence, systemID, componentID,
                UInt8(truncatingIfNeeded: messageID), UInt8(truncatingIfNeeded: messageID >> 8),
                UInt8(truncatingIfNeeded: messageID >> 16)]
        if payload.isEmpty {
            out.append(0)
        } else {
            out += payload[0..<n]
        }
        appendCRC(&out, crcExtra: crcExtra)
        return out
    }

    /// MAVLink 1 frame with the payload as given (untruncated); nil if the id or payload does not fit MAVLink 1.
    public static func encodeV1(messageID: UInt32, crcExtra: UInt8, payload: [UInt8],
                                sequence: UInt8, systemID: UInt8, componentID: UInt8) -> [UInt8]? {
        guard messageID < 256, payload.count <= 255 else { return nil }
        var out = [UInt8]()
        out.reserveCapacity(MAVLinkConstants.headerLengthV1 + payload.count + 2)
        out += [MAVLinkConstants.stxV1, UInt8(payload.count), sequence, systemID, componentID, UInt8(messageID)]
        out += payload
        appendCRC(&out, crcExtra: crcExtra)
        return out
    }

    public static func encode<M: MAVLinkMessage>(_ message: M, version: MAVLinkPacket.Version = .v2,
                                                 sequence: UInt8, systemID: UInt8, componentID: UInt8) -> [UInt8] {
        encode(payload: message.payloadBytes(), info: M.mavInfo, version: version,
               sequence: sequence, systemID: systemID, componentID: componentID)
    }

    static func encode(payload: [UInt8], info: MAVMessageInfo, version: MAVLinkPacket.Version,
                       sequence: UInt8, systemID: UInt8, componentID: UInt8) -> [UInt8] {
        if version == .v1, let v1 = encodeV1(messageID: info.id, crcExtra: info.crcExtra, payload: payload,
                                            sequence: sequence, systemID: systemID, componentID: componentID) {
            return v1
        }
        return encodeV2(messageID: info.id, crcExtra: info.crcExtra, payload: payload,
                        sequence: sequence, systemID: systemID, componentID: componentID)
    }

    /// CRC over everything after STX, plus CRC_EXTRA, appended little-endian.
    private static func appendCRC(_ out: inout [UInt8], crcExtra: UInt8) {
        let crc = X25CRC.accumulate(crcExtra, X25CRC.calculate(out[1...]))
        out.append(UInt8(truncatingIfNeeded: crc))
        out.append(UInt8(truncatingIfNeeded: crc >> 8))
    }
}

/// Streaming parser: feed bytes in any chunking, get the completed packets in stream order.
public final class MAVLinkParser {
    public struct Stats: Equatable {
        public var packetsReceived: Int = 0
        public var crcErrors: Int = 0
        public var unknownMessages: Int = 0
        public var bytesDiscarded: Int = 0
        public var packetsLost: Int = 0
        public init() {}
    }

    public private(set) var stats = Stats()

    private var buffer: [UInt8] = []
    private var position = 0

    private struct SourceState {
        var last: UInt8
        var missing: Set<UInt8> = []
    }
    private var sources: [UInt16: SourceState] = [:]

    /// Gaps of at most this many sequence numbers count as skipped packets; larger ones are late/duplicates.
    private static let maxForwardGap = 127
    /// More remembered missing sequence numbers than this means a long outage: forget them.
    private static let missingWindow = 128
    /// Compact the buffer once this many consumed bytes precede unconsumed data.
    private static let compactThreshold = 4096

    public init() {}

    public func reset() {
        buffer = []
        position = 0
        sources = [:]
        stats = Stats()
    }

    public func parse(_ data: Data) -> [MAVLinkPacket] {
        parse([UInt8](data))
    }

    public func parse(_ bytes: [UInt8]) -> [MAVLinkPacket] {
        buffer += bytes
        var out: [MAVLinkPacket] = []
        scan: while position < buffer.count {
            switch MAVLinkFraming.frame(in: buffer, at: position) {
            case .needMoreData:
                break scan
            case .invalid(let error):
                switch error {
                case .badCRC: stats.crcErrors += 1
                case .unknownMessage: stats.unknownMessages += 1
                case .notStartByte: break
                }
                stats.bytesDiscarded += 1
                position += 1
            case .frame(let packet, let length):
                stats.packetsReceived += 1
                track(packet)
                out.append(packet)
                position += length
            }
        }
        if position >= buffer.count {
            buffer.removeAll(keepingCapacity: true)
            position = 0
        } else if position > Self.compactThreshold {
            buffer.removeSubrange(0..<position)
            position = 0
        }
        return out
    }

    private func track(_ packet: MAVLinkPacket) {
        let key = UInt16(packet.systemID) << 8 | UInt16(packet.componentID)
        let seq = packet.sequence
        guard var state = sources[key] else {
            sources[key] = SourceState(last: seq)
            return
        }
        let gap = Int(seq &- (state.last &+ 1))
        if gap == 0 {
            state.last = seq
        } else if gap <= Self.maxForwardGap {
            stats.packetsLost += gap
            for i in 1...gap { state.missing.insert(state.last &+ UInt8(i)) }
            if state.missing.count > Self.missingWindow { state.missing.removeAll() }
            state.last = seq
        } else if state.missing.remove(seq) != nil, stats.packetsLost > 0 {
            stats.packetsLost -= 1
        }
        sources[key] = state
    }
}

/// Packs outgoing messages with this GCS's identity and a wrapping sequence number.
public final class MAVLinkSender {
    public var systemID: UInt8
    public var componentID: UInt8
    public var version: MAVLinkPacket.Version
    public private(set) var nextSequence: UInt8 = 0

    private let lock = NSLock()

    /// This ground station: system 255, component 190 (MAV_COMP_ID_MISSIONPLANNER in common.xml).
    public static let stationSystemID: UInt8 = 255
    public static let stationComponentID: UInt8 = 190

    public init(systemID: UInt8 = MAVLinkSender.stationSystemID, componentID: UInt8 = MAVLinkSender.stationComponentID, version: MAVLinkPacket.Version = .v2) {
        self.systemID = systemID
        self.componentID = componentID
        self.version = version
    }

    /// Returns the next sequence number and advances it (255 wraps to 0). Thread-safe.
    public func takeSequence() -> UInt8 {
        lock.lock()
        defer { lock.unlock() }
        let s = nextSequence
        nextSequence = s &+ 1
        return s
    }

    public func pack<M: MAVLinkMessage>(_ message: M) -> [UInt8] {
        let seq = takeSequence()
        return MAVLinkFraming.encode(message, version: version, sequence: seq,
                                     systemID: systemID, componentID: componentID)
    }
}

extension MAVLinkSender {
    /// Same as `pack(_:)` for a message whose concrete type is only known at runtime.
    public func pack(any message: MAVLinkMessage) -> [UInt8] {
        let seq = takeSequence()
        return MAVLinkFraming.encode(payload: message.payloadBytes(), info: message.mavInfo, version: version,
                                     sequence: seq, systemID: systemID, componentID: componentID)
    }
}
