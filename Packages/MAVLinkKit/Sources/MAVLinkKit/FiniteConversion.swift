import Foundation

// P-09: `Int(Float)` / `UInt32(Float)` trap on NaN, infinity and out-of-range values, and PARAM_VALUE is not filtered
// for finiteness. These helpers return nil instead, so a bad value from the vehicle can never crash the app.

/// The rounded value as an Int, or nil when `f` is nil, NaN, infinite or outside the Int32 range.
public func finiteInt(_ f: Float?) -> Int? {
    guard let f, f.isFinite else { return nil }
    let r = f.rounded()
    guard r >= Float(Int32.min), r <= Float(Int32.max) else { return nil }
    return Int(r)
}

/// The rounded value as a UInt32, or nil when `f` is nil, NaN, infinite, negative or above UInt32.max.
public func finiteUInt32(_ f: Float?) -> UInt32? {
    guard let f, f.isFinite else { return nil }
    let r = f.rounded()
    // Float(UInt32.max) rounds up to 2^32, so compare with < to exclude it.
    guard r >= 0, r < 4294967296.0 else { return nil }
    return UInt32(r)
}
