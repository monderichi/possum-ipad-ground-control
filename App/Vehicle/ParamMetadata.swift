// Clean-room reimplementation from docs/cleanroom/App-ParamMetadata.md and public sources (Foundation docs: Codable, FileManager, NotificationCenter, NSLock; ArduPilot apm.pdef.json documentation format); see docs/CLEANROOM_LOG.md

import Foundation
import MAVLinkKit

struct ParamMeta: Decodable {
    struct Option: Decodable, Hashable, Identifiable {
        let code: Double
        let label: String
        var id: Double { return code }

        init(code: Double, label: String) {
            self.code = code
            self.label = label
        }

        init(from decoder: Decoder) throws {
            var container = try decoder.unkeyedContainer()
            let c = try container.decode(Double.self)
            let l = try container.decode(String.self)
            if !container.isAtEnd {
                throw DecodingError.dataCorruptedError(in: container,
                                                       debugDescription: "Option must be a two-element array")
            }
            self.code = c
            self.label = l
        }
    }

    let n: String?
    let d: String?
    let u: String?
    let r: [Double]?
    let i: Double?
    let v: [Option]?
    let b: [Option]?
    let rb: Int?
    let ro: Int?
    let a: Int?

    init(n: String? = nil, d: String? = nil, u: String? = nil, r: [Double]? = nil, i: Double? = nil,
         v: [Option]? = nil, b: [Option]? = nil, rb: Int? = nil, ro: Int? = nil, a: Int? = nil) {
        self.n = n
        self.d = d
        self.u = u
        self.r = r
        self.i = i
        self.v = v
        self.b = b
        self.rb = rb
        self.ro = ro
        self.a = a
    }

    var displayName: String { return n ?? "" }
    var summary: String { return d ?? "" }
    var units: String? { return u }

    var range: ClosedRange<Double>? {
        guard let r = r, r.count == 2 else { return nil }
        if r[0] <= r[1] { return r[0]...r[1] }
        return nil
    }

    var increment: Double? { return i }
    var values: [Option] { return v ?? [] }
    var bits: [Option] { return b ?? [] }
    var rebootRequired: Bool { return rb == 1 }
    var readOnly: Bool { return ro == 1 }
    var advanced: Bool { return a == 1 }

    func label(for value: Float) -> String? {
        let x = Double(value)
        for option in values {
            if option.code == x { return option.label }
        }
        return nil
    }
}

enum ParamMetadataRepository {
    static let didChange = Notification.Name("ParamMetadataRepository.didChange")
    static var directoryOverride: URL?

    private static let lock = NSLock()
    private static var cache: [String: [String: ParamMeta]] = [:]

    static var directory: URL {
        var dir: URL
        if let o = directoryOverride {
            dir = o
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            dir = base.appendingPathComponent("ParamDocs", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
        return dir
    }

    static func fileURL(firmware: String) -> URL {
        return directory.appendingPathComponent("\(firmware).pdef.json")
    }

    static func firmwareName(vehicleType: UInt8) -> String? {
        guard let type = MAVType(rawValue: vehicleType) else { return nil }
        switch type.firmware {
        case .copter: return "ArduCopter"
        case .plane: return "ArduPlane"
        case .rover: return "ArduRover"
        case .sub: return "ArduSub"
        case .tracker: return "AntennaTracker"
        case .other: return nil
        }
    }

    static func load(firmware: String) -> [String: ParamMeta] {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cache[firmware] { return cached }
        let url = fileURL(firmware: firmware)
        guard let data = try? Data(contentsOf: url) else { return [:] }
        guard let converted = try? ParamDocsConverter.convert(data) else { return [:] }
        cache[firmware] = converted
        return converted
    }

    @discardableResult
    static func install(firmware: String, data: Data) throws -> Int {
        let converted = try ParamDocsConverter.convert(data)
        let url = fileURL(firmware: firmware)
        lock.lock()
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            lock.unlock()
            throw error
        }
        cache[firmware] = converted
        lock.unlock()
        NotificationCenter.default.post(name: didChange, object: firmware)
        return converted.count
    }

    static func remove(firmware: String) {
        let url = fileURL(firmware: firmware)
        lock.lock()
        try? FileManager.default.removeItem(at: url)
        cache[firmware] = nil
        lock.unlock()
        NotificationCenter.default.post(name: didChange, object: firmware)
    }

    static func isDownloaded(firmware: String) -> Bool {
        return FileManager.default.fileExists(atPath: fileURL(firmware: firmware).path)
    }
}
