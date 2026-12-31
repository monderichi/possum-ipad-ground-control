// Which map tiles cover a circle, in normalized Web Mercator units (the whole world is 0...1 on both axes).

import Foundation

public enum TileMath {
    public struct Tile: Equatable, Sendable {
        public let z: Int
        public let x: Int
        public let y: Int
    }

    public static func tiles(x: Double, y: Double, radius: Double, zooms: ClosedRange<Int>) -> [Tile] {
        var out: [Tile] = []
        for z in zooms {
            let n = 1 << z
            let size = 1.0 / Double(n)
            let x0 = max(0, Int((x - radius) / size)), x1 = min(n - 1, Int((x + radius) / size))
            let y0 = max(0, Int((y - radius) / size)), y1 = min(n - 1, Int((y + radius) / size))
            guard x0 <= x1, y0 <= y1 else { continue }
            let slack = size * 0.71 // half the tile diagonal
            for tx in x0...x1 {
                for ty in y0...y1 {
                    let cx = (Double(tx) + 0.5) * size, cy = (Double(ty) + 0.5) * size
                    if hypot(cx - x, cy - y) <= radius + slack { out.append(Tile(z: z, x: tx, y: ty)) }
                }
            }
        }
        return out
    }

    /// The area's tiles: zoom 6...maxZoom, plus one more zoom level within `detailRadius` (nil = none).
    public static func plan(x: Double, y: Double, radius: Double, detailRadius: Double?, maxZoom: Int) -> [Tile] {
        var out = tiles(x: x, y: y, radius: radius, zooms: 6...maxZoom)
        if let detailRadius, maxZoom < 19 {
            out += tiles(x: x, y: y, radius: min(radius, detailRadius), zooms: (maxZoom + 1)...(maxZoom + 1))
        }
        return out
    }

    /// `plan(...).count`, but only estimated far above `cap`, where building the list would take millions of entries.
    public static func count(x: Double, y: Double, radius: Double, detailRadius: Double?, maxZoom: Int,
                             cap: Int) -> Int {
        let perTile = radius * Double(1 << maxZoom)
        let approx = Double.pi * perTile * perTile
        if approx.isFinite && approx > Double(cap * 2) { return Int(min(approx * 1.34, 1e12)) }
        return plan(x: x, y: y, radius: radius, detailRadius: detailRadius, maxZoom: maxZoom).count
    }
}
