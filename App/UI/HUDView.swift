// The primary flight display: attitude, heading, speeds, height, state and warnings. Clean-room implementation from docs/cleanroom/Screen-HUDView.md; see docs/CLEANROOM_LOG.md.

import SwiftUI

/// Pure drawing: it gets numbers and flags and owns no state, so it redraws only when an input changes (BUG-037).
struct HUDView: View {
    var roll: Double
    var pitch: Double
    var heading: Double
    var airspeed: Double
    var groundspeed: Double
    var altitude: Double
    var climbRate: Double
    var armed: Bool
    var mode: String
    var linkAlive: Bool
    var attitudeStale: Bool = false
    var isSub: Bool = false
    var depth: Double = 0
    var leakDetected: Bool = false
    var warning: String? = nil
    var warningCritical: Bool = false
    /// False until a vehicle was heard: "DISARMED" would be a claim about an aircraft nobody has seen.
    var vehicleSeen: Bool = true
    var cornerRadius: CGFloat = 14
    /// A live camera picture lies behind: no sky, no ground, nothing opaque but small plates.
    var overVideo: Bool = false

    private static let tapeHeight: CGFloat = 22
    private static let columnWidth: CGFloat = 72
    private static let edge: CGFloat = 6

    /// Denser over the drawn horizon, so that its line does not run through the names on the plates.
    private var plate: Color { Color.black.opacity(overVideo ? 0.6 : 0.8) }
    private var attitudeKnown: Bool { roll.isFinite && pitch.isFinite }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Canvas { context, size in draw(context, size) }
                    .accessibilityElement()
                    .accessibilityLabel(horizonLabel)
                // Real views, not canvas text: VoiceOver and the UI tests must find them (TEST-031).
                banners
                    // Between the value boxes, and above the camera chip and button in the bottom corners.
                    .frame(width: max(120, min(geo.size.width - 2 * (Self.columnWidth + Self.edge + 4), 320)))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 34)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private var horizonLabel: String {
        func whole(_ v: Double) -> Int { v.isFinite ? Int(min(max(v, -1_000_000), 1_000_000).rounded()) : 0 }
        return "Artificial horizon: roll \(whole(roll)), pitch \(whole(pitch)), heading \(whole(heading))"
    }

    // MARK: banners

    private var banners: some View {
        VStack(spacing: 2) {
            // BUG-001: after a failed link the old attitude, mode and arm state look live.
            if !linkAlive {
                banner("NO HEARTBEAT", critical: true, id: "banner.noHeartbeat", label: "NO HEARTBEAT")
            } else if attitudeStale || !attitudeKnown {
                // Heartbeats can arrive without ATTITUDE; a frozen level horizon must never pass as live.
                banner("NO ATTITUDE DATA", critical: false, id: "banner.noAttitude", label: "NO ATTITUDE DATA")
            }
            if let warning, !warning.isEmpty {
                // BUG-008: visible also with speech off.
                banner(warning, critical: warningCritical, id: "banner.warning", label: warning)
            }
            if leakDetected {
                banner("LEAK DETECTED", critical: true, id: "hud.leak", label: "LEAK DETECTED")
            }
        }
    }

    private func banner(_ text: String, critical: Bool, id: String, label: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 11, weight: .heavy))
            .multilineTextAlignment(.center)
            .lineLimit(3)
            .minimumScaleFactor(0.6)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundColor(critical ? .white : .black)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 5).fill(critical ? GCSAccent.redDeep : GCSAccent.amber))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.white.opacity(0.8), lineWidth: 1))
            .accessibilityLabel(label)
            .accessibilityIdentifier(id)
    }

    // MARK: drawing

    private struct Layout {
        let width: CGFloat
        let height: CGFloat
        let center: CGPoint
        /// Bank scale radius; the pitch ladder stays inside it.
        let radius: CGFloat
        let pointsPerDegree: CGFloat

        init(_ size: CGSize) {
            width = min(max(size.width, 1), 4000)
            height = min(max(size.height, 1), 4000)
            let top = HUDView.tapeHeight + 1
            center = CGPoint(x: width / 2, y: top + (height - top) * 0.48)
            let room = (width / 2 - HUDView.columnWidth - HUDView.edge - 8) / 0.866
            radius = max(24, min(center.y - HUDView.tapeHeight - 10, room))
            pointsPerDegree = radius / 25
        }
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        let layout = Layout(size)
        let whole = Path(CGRect(origin: .zero, size: size))
        if overVideo {
            context.fill(whole, with: .color(Color.black.opacity(0.15)))
        } else {
            context.fill(whole, with: .color(Color(hex: 0x374151)))
        }
        if attitudeKnown {
            drawHorizon(context, layout)
            drawLadder(context, layout)
            drawBank(context, layout)
        }
        drawAircraft(context, layout)
        drawTape(context, layout)
        drawState(context, layout)
        drawValues(context, layout)
        if !linkAlive { context.fill(whole, with: .color(Color.black.opacity(0.25))) }
    }

    private var rollAngle: Angle { .degrees(-roll.truncatingRemainder(dividingBy: 360)) }
    private var boundedPitch: CGFloat { CGFloat(min(max(pitch, -180), 180)) }

    /// A context whose origin is the aircraft symbol, turned with the horizon.
    private func banked(_ context: GraphicsContext, _ layout: Layout) -> GraphicsContext {
        var c = context
        c.translateBy(x: layout.center.x, y: layout.center.y)
        c.rotate(by: rollAngle)
        return c
    }

    private func drawHorizon(_ context: GraphicsContext, _ layout: Layout) {
        var c = context
        c.clip(to: Path(CGRect(x: 0, y: Self.tapeHeight, width: layout.width, height: layout.height)))
        c = banked(c, layout)
        let big = 4 * (layout.width + layout.height)
        let line = min(max(boundedPitch * layout.pointsPerDegree, -big / 2), big / 2)
        if !overVideo {
            c.fill(Path(CGRect(x: -big, y: line - big, width: 2 * big, height: big)), with: .color(Color(hex: 0x2B7BC4)))
            c.fill(Path(CGRect(x: -big, y: line, width: 2 * big, height: big)), with: .color(Color(hex: 0x7A5230)))
        }
        stroke(c, from: CGPoint(x: -big, y: line), to: CGPoint(x: big, y: line), width: 2)
    }

    /// White line on a darker one, readable over any picture.
    private func stroke(_ c: GraphicsContext, from a: CGPoint, to b: CGPoint, width: CGFloat, dashed: Bool = false) {
        var path = Path()
        path.move(to: a)
        path.addLine(to: b)
        let dash: [CGFloat] = dashed ? [4, 3] : []
        c.stroke(path, with: .color(Color.black.opacity(0.55)), style: StrokeStyle(lineWidth: width + 2, dash: dash))
        c.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: width, dash: dash))
    }

    private func drawLadder(_ context: GraphicsContext, _ layout: Layout) {
        // A round window inside the bank scale: the ladder then never runs into the state chips, boxes or tape.
        let window = layout.radius - 10
        var c = context
        c.clip(to: Path(ellipseIn: CGRect(x: layout.center.x - window, y: layout.center.y - window,
                                          width: 2 * window, height: 2 * window)))
        c = banked(c, layout)
        for step in -18...18 where step != 0 {
            let degrees = step * 5
            let y = (boundedPitch - CGFloat(degrees)) * layout.pointsPerDegree
            if abs(y) > window { continue }
            let major = degrees % 10 == 0
            let half: CGFloat = major ? 13 : 7
            // Nose-down rungs are dashed, and their numbers carry the minus sign.
            stroke(c, from: CGPoint(x: -half, y: y), to: CGPoint(x: half, y: y), width: 1.5, dashed: degrees < 0)
            guard major else { continue }
            let label = c.resolve(Text(verbatim: "\(degrees)").font(.system(size: 9, weight: .bold)).foregroundColor(.white))
            let size = label.measure(in: CGSize(width: 100, height: 40))
            let x = half + 3 + size.width / 2
            // A number cut by the window edge would read as another number.
            guard hypot(x + size.width / 2, abs(y) + size.height / 2) <= window else { continue }
            for side: CGFloat in [-x, x] {
                var shadow = c
                shadow.addFilter(.shadow(color: .black, radius: 1.5))
                shadow.draw(label, at: CGPoint(x: side, y: y))
            }
        }
    }

    private func drawBank(_ context: GraphicsContext, _ layout: Layout) {
        let r = layout.radius
        func point(_ degrees: Double, _ radius: CGFloat) -> CGPoint {
            let a = (degrees - 90) * .pi / 180
            return CGPoint(x: layout.center.x + radius * CGFloat(cos(a)), y: layout.center.y + radius * CGFloat(sin(a)))
        }
        var arc = Path()
        arc.addArc(center: layout.center, radius: r, startAngle: .degrees(-150), endAngle: .degrees(-30), clockwise: false)
        context.stroke(arc, with: .color(Color.black.opacity(0.5)), lineWidth: 3)
        context.stroke(arc, with: .color(.white), lineWidth: 1.2)
        for tick in [-60.0, -45, -30, -20, -10, 0, 10, 20, 30, 45, 60] {
            let long = tick == 0 || abs(tick) == 30 || abs(tick) == 60
            stroke(context, from: point(tick, r), to: point(tick, r + (long ? 6 : 3.5)), width: long ? 1.8 : 1)
        }
        // Sky pointer: it turns with the horizon and keeps pointing straight up from it.
        let c = banked(context, layout)
        var pointer = Path()
        pointer.move(to: CGPoint(x: 0, y: -r + 1))
        pointer.addLine(to: CGPoint(x: -5, y: -r + 9))
        pointer.addLine(to: CGPoint(x: 5, y: -r + 9))
        pointer.closeSubpath()
        c.stroke(pointer, with: .color(.black), lineWidth: 2)
        c.fill(pointer, with: .color(.white))
    }

    private func drawAircraft(_ context: GraphicsContext, _ layout: Layout) {
        let x = layout.center.x
        let y = layout.center.y
        var wings = Path()
        for side: CGFloat in [-1, 1] {
            wings.move(to: CGPoint(x: x + side * 36, y: y))
            wings.addLine(to: CGPoint(x: x + side * 13, y: y))
            wings.addLine(to: CGPoint(x: x + side * 13, y: y + 6))
        }
        let dot = Path(ellipseIn: CGRect(x: x - 2.5, y: y - 2.5, width: 5, height: 5))
        context.stroke(wings, with: .color(.black), style: StrokeStyle(lineWidth: 5.5, lineCap: .round, lineJoin: .round))
        context.stroke(wings, with: .color(Color(hex: 0xFFD400)), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        context.stroke(dot, with: .color(.black), lineWidth: 2)
        context.fill(dot, with: .color(Color(hex: 0xFFD400)))
    }

    private func drawTape(_ context: GraphicsContext, _ layout: Layout) {
        let width = layout.width
        let middle = width / 2
        context.fill(Path(CGRect(x: 0, y: 0, width: width, height: Self.tapeHeight)), with: .color(plate))
        var readout = "\u{2014}"
        let box = CGRect(x: middle - 22, y: 1, width: 44, height: Self.tapeHeight - 2)
        if heading.isFinite {
            var h = heading.truncatingRemainder(dividingBy: 360)
            if h < 0 { h += 360 }
            readout = String(format: "%03d", Int(h.rounded()) % 360)
            let perDegree: CGFloat = 2.2
            let span = Double(middle / perDegree)
            let first = Int(((h - span) / 5).rounded(.down))
            let last = Int(((h + span) / 5).rounded(.up))
            let names = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
            for k in first...last {
                let degrees = k * 5
                let x = middle + CGFloat(Double(degrees) - h) * perDegree
                let around = ((degrees % 360) + 360) % 360
                let tall: CGFloat = around % 15 == 0 ? 6 : 3
                var tick = Path()
                tick.move(to: CGPoint(x: x, y: Self.tapeHeight))
                tick.addLine(to: CGPoint(x: x, y: Self.tapeHeight - tall))
                context.stroke(tick, with: .color(Color.white.opacity(0.8)), lineWidth: 1)
                guard around % 45 == 0 else { continue }
                let label = context.resolve(Text(verbatim: names[around / 45]).font(.system(size: 11, weight: .heavy))
                    .foregroundColor(.white))
                let size = label.measure(in: CGSize(width: 100, height: 40))
                // Only whole labels: a cut "NE" reads as "E".
                let inside = x - size.width / 2 >= 3 && x + size.width / 2 <= width - 3
                let besideBox = x + size.width / 2 < box.minX - 1 || x - size.width / 2 > box.maxX + 1
                if inside && besideBox { context.draw(label, at: CGPoint(x: x, y: 9)) }
            }
        }
        context.fill(Path(roundedRect: box, cornerRadius: 4), with: .color(.black))
        context.stroke(Path(roundedRect: box, cornerRadius: 4), with: .color(.white), lineWidth: 1)
        text(context, readout, size: 13, maxWidth: box.width - 4, at: CGPoint(x: box.midX, y: box.midY))
    }

    /// Text that shrinks, then loses its end, to stay on its plate.
    private func text(_ context: GraphicsContext, _ string: String, size: CGFloat, color: Color = .white,
                      maxWidth: CGFloat, at point: CGPoint, anchor: UnitPoint = .center) {
        func resolve(_ s: String, _ points: CGFloat) -> (GraphicsContext.ResolvedText, CGFloat) {
            let t = context.resolve(Text(verbatim: s).font(.system(size: points, weight: .heavy).monospacedDigit())
                .foregroundColor(color))
            return (t, t.measure(in: CGSize(width: 2000, height: 100)).width)
        }
        var smaller = size
        var (drawn, width) = resolve(string, smaller)
        // Text widths do not scale exactly with the point size, so step down until it fits.
        while width > maxWidth && smaller > 8 {
            smaller = max(8, smaller - 0.5)
            (drawn, width) = resolve(string, smaller)
        }
        if width > maxWidth {
            var kept = min(string.count, 24)
            while width > maxWidth && kept > 1 {
                kept -= 1
                (drawn, width) = resolve(String(string.prefix(kept)) + "\u{2026}", smaller)
            }
        }
        context.draw(drawn, at: point, anchor: anchor)
    }

    private func drawState(_ context: GraphicsContext, _ layout: Layout) {
        let size = CGSize(width: Self.columnWidth, height: 18)
        let y = Self.tapeHeight + 4
        let left = CGRect(origin: CGPoint(x: Self.edge, y: y), size: size)
        let right = CGRect(origin: CGPoint(x: layout.width - Self.edge - size.width, y: y), size: size)
        let leftPath = Path(roundedRect: left, cornerRadius: 5)
        let rightPath = Path(roundedRect: right, cornerRadius: 5)

        let state: String
        let tint: Color
        if !vehicleSeen {
            (state, tint) = ("NO VEHICLE", Color(hex: 0xCBD5E1))
        } else if armed {
            (state, tint) = ("ARMED", .white)
        } else {
            (state, tint) = ("DISARMED", GCSAccent.greenLight)
        }
        let alarming = vehicleSeen && armed
        context.fill(leftPath, with: .color(alarming ? GCSAccent.redDeep : plate))
        context.stroke(leftPath, with: .color(alarming ? Color.white : tint.opacity(0.7)), lineWidth: 1)
        text(context, state, size: 11, color: tint, maxWidth: size.width - 6, at: CGPoint(x: left.midX, y: left.midY))

        context.fill(rightPath, with: .color(plate))
        context.stroke(rightPath, with: .color(GCSAccent.skyLight.opacity(0.7)), lineWidth: 1)
        text(context, mode, size: 11, color: GCSAccent.skyLight, maxWidth: size.width - 6,
             at: CGPoint(x: right.midX, y: right.midY))
    }

    private func drawValues(_ context: GraphicsContext, _ layout: Layout) {
        let upper = layout.center.y - 37
        let lower = layout.center.y - 6
        let leftX = Self.edge
        let rightX = layout.width - Self.edge - Self.columnWidth
        box(context, "GROUND m/s", TelemetryText.number(groundspeed, decimals: 1), 16, x: leftX, y: upper)
        box(context, "AIR m/s", TelemetryText.number(airspeed, decimals: 1), 13, x: leftX, y: lower)
        // ArduSub depth is positive down; shown as height so that a sub out of the water does not look submerged.
        let height = isSub ? -depth : altitude
        box(context, isSub ? "DEPTH m" : "ALT m", TelemetryText.number(height, decimals: 1), 16, x: rightX, y: upper)
        box(context, "V/S m/s", TelemetryText.number(climbRate, decimals: 1, signed: true), 13, x: rightX, y: lower)
    }

    private func box(_ context: GraphicsContext, _ name: String, _ value: String, _ points: CGFloat, x: CGFloat, y: CGFloat) {
        let rect = CGRect(x: x, y: y, width: Self.columnWidth, height: 28)
        context.fill(Path(roundedRect: rect, cornerRadius: 5), with: .color(plate))
        text(context, name, size: 8, color: Color(hex: 0xCBD5E1), maxWidth: rect.width - 8,
             at: CGPoint(x: rect.midX, y: rect.minY + 6))
        text(context, value, size: points, maxWidth: rect.width - 6, at: CGPoint(x: rect.midX, y: rect.minY + 18.5))
    }
}
