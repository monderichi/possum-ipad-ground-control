// Values that are safe to put into JSON (RFC 8259 has no NaN or Infinity: they become null).

import Foundation

enum MCPJSON {
    static func number(_ x: Double?) -> Any {
        guard let x, x.isFinite else { return NSNull() }
        return x
    }

    /// The shortest decimal form of a Float, so 0.1 does not turn into 0.100000001490116.
    static func number(_ x: Float?) -> Any {
        guard let x, x.isFinite else { return NSNull() }
        return Double("\(x)") ?? Double(x)
    }

    static func rounded(_ x: Double?, _ decimals: Int) -> Any {
        guard let x, x.isFinite else { return NSNull() }
        let f = pow(10.0, Double(decimals))
        let y = (x * f).rounded() / f
        return y.isFinite ? y : x
    }

    static func value(_ x: Any?) -> Any { x ?? NSNull() }

    static func time(_ date: Date?) -> Any {
        guard let date else { return NSNull() }
        return ISO8601DateFormatter().string(from: date)
    }

    /// Replaces every non-finite number, and writes doubles in their shortest form.
    static func clean(_ value: Any) -> Any {
        if let d = value as? [String: Any] { return d.mapValues { clean($0) } }
        if let a = value as? [Any] { return a.map { clean($0) } }
        if type(of: value) == Double.self || type(of: value) == Float.self {
            let x = (value as? Double) ?? Double((value as? Float) ?? 0)
            guard x.isFinite else { return NSNull() }
            if x == 0 { return 0 }
            return abs(x) > 1e-90 && abs(x) < 1e90 ? NSDecimalNumber(string: "\(x)", locale: Locale(identifier: "en_US_POSIX")) : x
        }
        if let n = value as? NSNumber, !n.doubleValue.isFinite { return NSNull() }
        return value
    }

    static func data(_ value: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: clean(value), options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]))
            ?? Data("null".utf8)
    }

    static func string(_ value: Any) -> String { String(decoding: data(value), as: UTF8.self) }
}
