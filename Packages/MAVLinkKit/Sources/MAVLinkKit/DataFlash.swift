// Clean-room reimplementation from public specifications (ArduPilot developer docs "Onboard Logging" / DataFlash log
// format https://ardupilot.org/dev/docs/code-overview-adding-a-new-log-message.html and
// https://ardupilot.org/dev/docs/common-logs.html; ArduPilot wiki "Downloading and Analyzing Data Logs"
// https://ardupilot.org/copter/docs/common-downloading-and-analyzing-data-logs-in-mission-planner.html;
// ardupilotmega.xml COPTER_MODE at ArduPilot/mavlink commit 288b907c384a892c8519bfe271682424b1e1a3a0;
// docs/cleanroom/DataFlash.md); see docs/CLEANROOM_LOG.md. Not derived from Mission Planner.

import Foundation

public enum DataFlashError: Error, CustomStringConvertible {
    case noRecords

    public var description: String {
        switch self {
        case .noRecords: return "No DataFlash records found (is this a .bin log?)"
        }
    }
}

/// A parsed ArduPilot DataFlash (.bin) log: columnar numeric series per message name, plus the mode changes,
/// parameters and text messages found in it.
public struct DataFlashLog {
    public struct Format {
        public let type: UInt8
        public let length: Int          // total record length incl. the 3 header bytes
        public let name: String
        public let format: String
        public let columns: [String]    // all labels, incl. string/array ones
    }

    public struct MessageSeries {
        public let name: String
        public internal(set) var columns: [String]
        public internal(set) var values: [[Double]]
        public internal(set) var count: Int
        public internal(set) var timeColumn: Int?
    }

    public struct ModeChange {
        public let time: Double
        public let mode: Int
        public let name: String
    }

    public struct TextMessage {
        public let time: Double
        public let text: String
    }

    public let formats: [UInt8: Format]
    public let messages: [String: MessageSeries]
    public let modeChanges: [ModeChange]
    public let parameters: [String: Double]
    public let texts: [TextMessage]
    public let recordCount: Int
    public let skippedBytes: Int
    public let startTime: Double
    public let endTime: Double

    // MARK: Accessors

    public var messageNames: [String] { messages.keys.sorted() }

    public func count(of message: String) -> Int { messages[message]?.count ?? 0 }

    public func columns(of message: String) -> [String] {
        guard let s = messages[message] else { return [] }
        var out: [String] = []
        out.reserveCapacity(s.columns.count)
        for (i, c) in s.columns.enumerated() where i != s.timeColumn { out.append(c) }
        return out
    }

    public func values(message: String, column: String) -> (t: [Double], v: [Double]) {
        guard let s = messages[message], let ci = s.columns.firstIndex(of: column), ci < s.values.count else {
            return ([], [])
        }
        let v = s.values[ci]
        let t: [Double]
        if let tc = s.timeColumn, tc < s.values.count {
            t = s.values[tc].map { $0 * 1e-6 }
        } else {
            t = (0..<v.count).map { Double($0) }
        }
        return (t, v)
    }

    // MARK: Downsampling

    /// Min/max decimation for plotting: at most `max(2, maxPoints)` points, time order kept, spikes kept.
    public static func downsample(t: [Double], v: [Double], maxPoints: Int) -> (t: [Double], v: [Double]) {
        let n = Swift.min(t.count, v.count)
        let limit = Swift.max(2, maxPoints)
        if n <= limit { return (Array(t.prefix(n)), Array(v.prefix(n))) }
        let buckets = limit / 2
        var ot: [Double] = [], ov: [Double] = []
        ot.reserveCapacity(limit); ov.reserveCapacity(limit)
        for b in 0..<buckets {
            let lo = b * n / buckets
            let hi = (b + 1) * n / buckets
            if lo >= hi { continue }
            var iMin = lo, iMax = lo
            var i = lo + 1
            while i < hi {
                if v[i] < v[iMin] { iMin = i }
                if v[i] > v[iMax] { iMax = i }
                i += 1
            }
            if iMin == iMax {
                ot.append(t[iMin]); ov.append(v[iMin])
            } else {
                let a = Swift.min(iMin, iMax), c = Swift.max(iMin, iMax)
                ot.append(t[a]); ov.append(v[a])
                ot.append(t[c]); ov.append(v[c])
            }
        }
        return (ot, ov)
    }

    // MARK: Copter mode names (DataFlash MODE records)

    public static func copterModeName(_ m: Int) -> String {
        switch m {
        case 0: return "Stabilize"
        case 1: return "Acro"
        case 2: return "AltHold"
        case 3: return "Auto"
        case 4: return "Guided"
        case 5: return "Loiter"
        case 6: return "RTL"
        case 7: return "Circle"
        case 9: return "Land"
        case 11: return "Drift"
        case 13: return "Sport"
        case 14: return "Flip"
        case 15: return "AutoTune"
        case 16: return "PosHold"
        case 17: return "Brake"
        case 18: return "Throw"
        case 19: return "Avoid_ADSB"
        case 20: return "Guided_NoGPS"
        case 21: return "Smart_RTL"
        case 22: return "FlowHold"
        case 23: return "Follow"
        case 24: return "ZigZag"
        case 25: return "SystemID"
        case 26: return "Heli_Autorotate"
        case 27: return "Auto RTL"
        default: return "Mode \(m)"
        }
    }

    // MARK: Parsing

    private static let head0: UInt8 = 0xA3
    private static let head1: UInt8 = 0x95
    private static let fmtType: UInt8 = 128
    private static let fmtLength = 89

    /// How one format character is read.
    private enum Kind {
        case i8, u8, i16, u16, i32, u32, f32, f64, i64, u64
        case string      // n, N, Z
        case skip        // a (int16[32])
    }

    private struct Field {
        let kind: Kind
        let offset: Int     // from the start of the record (header included)
        let size: Int
        let scale: Double   // 1 = no scale
        let column: Int     // index among numeric columns, or -1
    }

    /// Layout of the fields of a format string, or nil if a character is unsupported.
    private static func layout(_ format: String) -> (fields: [Field], end: Int, numeric: Int)? {
        var fields: [Field] = []
        var off = 3
        var numeric = 0
        for ch in format.unicodeScalars {
            let kind: Kind, size: Int
            var scale = 1.0
            switch ch {
            case "b": kind = .i8; size = 1
            case "B", "M": kind = .u8; size = 1
            case "h": kind = .i16; size = 2
            case "H": kind = .u16; size = 2
            case "i": kind = .i32; size = 4
            case "I": kind = .u32; size = 4
            case "f": kind = .f32; size = 4
            case "d": kind = .f64; size = 8
            case "q": kind = .i64; size = 8
            case "Q": kind = .u64; size = 8
            case "c": kind = .i16; size = 2; scale = 0.01
            case "C": kind = .u16; size = 2; scale = 0.01
            case "e": kind = .i32; size = 4; scale = 0.01
            case "E": kind = .u32; size = 4; scale = 0.01
            case "L": kind = .i32; size = 4; scale = 1e-7
            case "n": kind = .string; size = 4
            case "N": kind = .string; size = 16
            case "Z": kind = .string; size = 64
            case "a": kind = .skip; size = 64
            default: return nil
            }
            let isNumeric = kind != .string && kind != .skip
            fields.append(Field(kind: kind, offset: off, size: size, scale: scale, column: isNumeric ? numeric : -1))
            if isNumeric { numeric += 1 }
            off += size
        }
        return (fields, off, numeric)
    }

    /// A message decoder built from an accepted FMT record, with its columnar storage.
    private final class Decoder {
        let type: UInt8
        let name: String
        let format: String
        let length: Int
        let fields: [Field]
        let numericFields: [Field]
        let numericLabels: [String]
        let timeColumn: Int?
        let modeColumn: Int?
        let valueColumn: Int?
        let textField: Field?
        let special: Special
        var values: [[Double]]
        var count = 0

        enum Special { case none, parm, msg, mode }

        init(type: UInt8, name: String, format: String, length: Int, fields: [Field], labels: [String]) {
            self.type = type
            self.name = name
            self.format = format
            self.length = length
            self.fields = fields
            var nf: [Field] = [], nl: [String] = []
            var text: Field?
            for (i, f) in fields.enumerated() {
                if f.column >= 0 {
                    nf.append(f); nl.append(labels[i])
                } else if f.kind == .string, text == nil, labels[i] == "Name" || labels[i] == "Message" {
                    text = f
                }
            }
            numericFields = nf
            numericLabels = nl
            textField = text
            timeColumn = nl.firstIndex(of: "TimeUS")
            modeColumn = nl.firstIndex(of: "Mode") ?? nl.firstIndex(of: "ModeNum")
            valueColumn = nl.lastIndex(of: "Value")
            switch name {
            case "PARM": special = .parm
            case "MSG": special = .msg
            case "MODE": special = .mode
            default: special = .none
            }
            values = Array(repeating: [], count: nf.count)
        }
    }

    public static func parse(_ data: Data, maxRecords: Int = 5_000_000) throws -> DataFlashLog {
        var formats: [UInt8: Format] = [:]
        var active = [Decoder?](repeating: nil, count: 256)
        var accepted: [Decoder] = []
        var modeRaw: [(time: Double, mode: Int)] = []
        var parameters: [String: Double] = [:]
        var texts: [TextMessage] = []
        var records = 0
        var skipped = 0

        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let total = raw.count
            var pos = 0

            @inline(__always) func readString(_ off: Int, _ size: Int) -> String {
                var end = off
                let limit = off + size
                while end < limit, raw[end] != 0 { end += 1 }
                return String(decoding: UnsafeRawBufferPointer(rebasing: raw[off..<end]), as: UTF8.self)
            }

            @inline(__always) func readNumber(_ f: Field, _ base: Int) -> Double {
                let o = base + f.offset
                let x: Double
                switch f.kind {
                case .i8: x = Double(Int8(bitPattern: raw[o]))
                case .u8: x = Double(raw[o])
                case .i16: x = Double(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: o, as: Int16.self)))
                case .u16: x = Double(UInt16(littleEndian: raw.loadUnaligned(fromByteOffset: o, as: UInt16.self)))
                case .i32: x = Double(Int32(littleEndian: raw.loadUnaligned(fromByteOffset: o, as: Int32.self)))
                case .u32: x = Double(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: o, as: UInt32.self)))
                case .f32:
                    let bits = UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: o, as: UInt32.self))
                    x = Double(Float(bitPattern: bits))
                case .f64:
                    let bits = UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: o, as: UInt64.self))
                    x = Double(bitPattern: bits)
                case .i64: x = Double(Int64(littleEndian: raw.loadUnaligned(fromByteOffset: o, as: Int64.self)))
                case .u64: x = Double(UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: o, as: UInt64.self)))
                case .string, .skip: x = 0
                }
                return f.scale == 1 ? x : x * f.scale
            }

            while total - pos >= 3 && records < maxRecords {
                guard raw[pos] == head0, raw[pos + 1] == head1 else {
                    pos += 1; skipped += 1
                    continue
                }
                let type = raw[pos + 2]

                if type == fmtType {
                    if total - pos < fmtLength { break }
                    let fType = raw[pos + 3]
                    let fLength = Int(raw[pos + 4])
                    if fType != fmtType && fLength >= 3 {
                        let name = readString(pos + 5, 4)
                        let format = readString(pos + 9, 16)
                        let labelText = readString(pos + 25, 64)
                        if let existing = active[Int(fType)], existing.name == name, existing.format == format {
                            // Same definition repeated: keep the decoder and its data.
                        } else if let lay = layout(format), lay.end == fLength {
                            let split = labelText.isEmpty
                                ? [] : labelText.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
                            var labels: [String] = []
                            labels.reserveCapacity(lay.fields.count)
                            for i in 0..<lay.fields.count { labels.append(i < split.count ? split[i] : "col\(i)") }
                            let dec = Decoder(type: fType, name: name, format: format, length: fLength,
                                              fields: lay.fields, labels: labels)
                            active[Int(fType)] = dec
                            accepted.append(dec)
                            formats[fType] = Format(type: fType, length: fLength, name: name, format: format,
                                                    columns: labels)
                        }
                    }
                    records += 1
                    pos += fmtLength
                    continue
                }

                guard let dec = active[Int(type)] else {
                    pos += 1; skipped += 1
                    continue
                }
                if total - pos < dec.length { break }

                let base = pos
                for (ci, f) in dec.numericFields.enumerated() {
                    dec.values[ci].append(readNumber(f, base))
                }
                dec.count += 1
                records += 1

                switch dec.special {
                case .none:
                    break
                case .parm:
                    if let tf = dec.textField, let vc = dec.valueColumn {
                        let name = readString(base + tf.offset, tf.size)
                        parameters[name] = dec.values[vc][dec.count - 1]
                    }
                case .msg:
                    if let tf = dec.textField {
                        let text = readString(base + tf.offset, tf.size)
                        let time = dec.timeColumn.map { dec.values[$0][dec.count - 1] * 1e-6 } ?? 0
                        texts.append(TextMessage(time: time, text: text))
                    }
                case .mode:
                    if let tc = dec.timeColumn, let mc = dec.modeColumn {
                        let m = dec.values[mc][dec.count - 1]
                        if m.isFinite, m > -9.0e15, m < 9.0e15 {
                            modeRaw.append((dec.values[tc][dec.count - 1] * 1e-6, Int(m)))
                        }
                    }
                }
                pos += dec.length
            }
        }

        if records == 0 { throw DataFlashError.noRecords }

        var messages: [String: MessageSeries] = [:]
        var start = 0.0, end = 0.0, contributed = false
        for dec in accepted where dec.count > 0 {
            if let existing = messages[dec.name], existing.count >= dec.count { continue }
            messages[dec.name] = MessageSeries(name: dec.name, columns: dec.numericLabels, values: dec.values,
                                               count: dec.count, timeColumn: dec.timeColumn)
            if let tc = dec.timeColumn, let first = dec.values[tc].first, let last = dec.values[tc].last {
                if contributed {
                    start = Swift.min(start, first * 1e-6)
                    end = Swift.max(end, last * 1e-6)
                } else {
                    start = first * 1e-6; end = last * 1e-6; contributed = true
                }
            }
        }

        let modeChanges = modeRaw.map { ModeChange(time: $0.time, mode: $0.mode, name: copterModeName($0.mode)) }
        return DataFlashLog(formats: formats, messages: messages, modeChanges: modeChanges, parameters: parameters,
                            texts: texts, recordCount: records, skippedBytes: skipped, startTime: start, endTime: end)
    }
}
