// Parameter descriptions on demand (LIC-03). The app ships no parameter documentation. When the user asks, it
// downloads the file ArduPilot publishes for each firmware, apm.pdef.json on autotest.ardupilot.org, keeps it
// unchanged in Application Support (ParamMetadataRepository) and turns it into ParamMeta values when it loads.
// The descriptions are © ArduPilot contributors and licensed under the GPLv3; they are never bundled with the app.

import Foundation

enum ParamDocsSource {
    static let attribution = "Descriptions © ArduPilot contributors, GPLv3, downloaded from autotest.ardupilot.org"
    static let host = "autotest.ardupilot.org"

    /// The folder name ArduPilot uses for each firmware on autotest.ardupilot.org/Parameters/.
    static func folder(firmware: String) -> String? {
        switch firmware {
        case "ArduCopter": return "ArduCopter"
        case "ArduPlane": return "ArduPlane"
        case "ArduRover": return "Rover" // redirects to APMrover2; URLSession follows it
        case "ArduSub": return "ArduSub"
        case "AntennaTracker": return "AntennaTracker"
        default: return nil
        }
    }

    static func url(firmware: String) -> URL? {
        folder(firmware: firmware).flatMap { URL(string: "https://\(host)/Parameters/\($0)/apm.pdef.json") }
    }
}

/// Reads ArduPilot's apm.pdef.json: an object of groups, each group an object of parameter name -> fields
/// (DisplayName, Description, Units, Range {low, high}, Increment, Values {code: label}, Bitmask {bit: label},
/// RebootRequired, ReadOnly, User). Numbers arrive as strings. Unknown or malformed fields are skipped.
enum ParamDocsConverter {
    enum Failure: Error, LocalizedError {
        case notJSON
        case noParameters

        var errorDescription: String? {
            switch self {
            case .notJSON: return "The downloaded file is not parameter documentation."
            case .noParameters: return "The downloaded file contains no parameters."
            }
        }
    }

    static func convert(_ data: Data) throws -> [String: ParamMeta] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.notJSON }
        var out: [String: ParamMeta] = [:]
        for case let group as [String: Any] in root.values {
            for (key, value) in group {
                guard let fields = value as? [String: Any] else { continue }
                // Some generator versions write "Vehicle:NAME"; the vehicle reports plain NAME.
                let name = key.split(separator: ":").last.map(String.init) ?? key
                guard !name.isEmpty else { continue }
                out[name] = entry(fields)
            }
        }
        guard !out.isEmpty else { throw Failure.noParameters }
        return out
    }

    static func entry(_ f: [String: Any]) -> ParamMeta {
        var range: [Double]?
        if let r = f["Range"] as? [String: Any], let lo = number(r["low"]), let hi = number(r["high"]) {
            range = [lo, hi]
        }
        let values = options(f["Values"])
        let bits = options(f["Bitmask"])
        return ParamMeta(n: text(f["DisplayName"]),
                         d: text(f["Description"]).map(collapseWhitespace),
                         u: text(f["Units"]),
                         r: range,
                         i: number(f["Increment"]),
                         v: values.isEmpty ? nil : values,
                         b: bits.isEmpty ? nil : bits,
                         rb: flag(f["RebootRequired"]) ? 1 : nil,
                         ro: flag(f["ReadOnly"]) ? 1 : nil,
                         a: (f["User"] as? String) == "Advanced" ? 1 : nil)
    }

    static func number(_ any: Any?) -> Double? {
        let d: Double?
        switch any {
        case let n as NSNumber: d = n.doubleValue
        case let s as String: d = Double(s.trimmingCharacters(in: .whitespacesAndNewlines))
        default: d = nil
        }
        guard let d, d.isFinite else { return nil }
        return d
    }

    private static func text(_ any: Any?) -> String? {
        guard let s = (any as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return s
    }

    private static func flag(_ any: Any?) -> Bool {
        if let b = any as? Bool { return b }
        return (any as? String)?.trimmingCharacters(in: .whitespaces).lowercased() == "true"
    }

    private static func collapseWhitespace(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    private static func options(_ any: Any?) -> [ParamMeta.Option] {
        guard let dict = any as? [String: Any] else { return [] }
        return dict.compactMap { key, label -> ParamMeta.Option? in
            guard let code = number(key) else { return nil }
            return ParamMeta.Option(code: code, label: "\(label)".trimmingCharacters(in: .whitespacesAndNewlines))
        }
        .sorted { $0.code < $1.code }
    }
}

/// Download state for the "Download parameter descriptions" buttons (Parameters screen, Planner settings).
final class ParamDocsStore: ObservableObject {
    static let shared = ParamDocsStore()
    static let maxBytes = 25_000_000

    @Published private(set) var downloading: Set<String> = []
    @Published private(set) var status: [String: String] = [:]
    /// Bumped after every install/remove so views re-read `isDownloaded`.
    @Published private(set) var revision = 0

    static let firmwares = ["ArduCopter", "ArduPlane", "ArduRover", "ArduSub", "AntennaTracker"]

    func isDownloaded(_ firmware: String) -> Bool { ParamMetadataRepository.isDownloaded(firmware: firmware) }

    func downloadedDate(_ firmware: String) -> Date? {
        let url = ParamMetadataRepository.fileURL(firmware: firmware)
        return (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    func download(_ firmware: String) {
        guard !downloading.contains(firmware), let url = ParamDocsSource.url(firmware: firmware) else { return }
        downloading.insert(firmware)
        status[firmware] = "Downloading…"
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: request) { data, response, error in
            let result: String
            if let error {
                result = "Download failed: \(error.localizedDescription)"
            } else if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                result = "Download failed: HTTP \(http.statusCode)"
            } else if let data, data.count <= Self.maxBytes {
                do {
                    let n = try ParamMetadataRepository.install(firmware: firmware, data: data)
                    result = "\(n) descriptions downloaded"
                } catch {
                    result = "Download failed: \(error.localizedDescription)"
                }
            } else {
                result = "Download failed: the file is empty or too large"
            }
            DispatchQueue.main.async {
                self.downloading.remove(firmware)
                self.status[firmware] = result
                self.revision += 1
            }
        }.resume()
    }

    func remove(_ firmware: String) {
        ParamMetadataRepository.remove(firmware: firmware)
        status[firmware] = "Removed"
        revision += 1
    }
}
