// One on-screen stick for manual control. Clean-room implementation from docs/cleanroom/Screen-ControlView.md; see docs/CLEANROOM_LOG.md.

import SwiftUI

struct JoystickPad: View {
    @Binding var value: CGPoint
    let title: String
    var size: CGFloat = 150

    @Environment(\.gcsTheme) private var theme
    // Resets by itself when the touch ends or is cancelled (a cancelled gesture calls no onEnded).
    @GestureState private var touching = false

    private var knob: CGFloat { max(0, size * 0.32) }
    private var travel: CGFloat { max(1, (size - knob) / 2) }

    var body: some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.7)
                .frame(width: size, height: 28)
            pad
        }
        // Without this the last deflection would be sent on with nobody touching the stick.
        .onDisappear { value = .zero }
    }

    private var pad: some View {
        ZStack {
            Circle().fill(theme.input)
            Circle().stroke(theme.border, lineWidth: 1)
            Rectangle().fill(theme.border).frame(width: 1, height: size * 0.8)
            Rectangle().fill(theme.border).frame(width: size * 0.8, height: 1)
            Circle()
                .fill(touching ? GCSAccent.sky : theme.muted)
                .frame(width: knob, height: knob)
                .offset(x: value.x * travel, y: -value.y * travel)
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        // Minimum distance 0 and high priority: the value follows from the first touch and the drawer does not scroll.
        .highPriorityGesture(
            DragGesture(minimumDistance: 0)
                .updating($touching) { _, state, _ in state = true }
                .onChanged { value = deflection($0.location) }
                .onEnded { _ in value = .zero }
        )
        .onChange(of: touching) { down in
            if !down { value = .zero }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue("right \(percent(value.x)) percent, up \(percent(value.y)) percent")
    }

    /// x to the right and y up, within the unit circle, always finite.
    private func deflection(_ point: CGPoint) -> CGPoint {
        var x = (point.x - size / 2) / travel
        var y = (size / 2 - point.y) / travel
        let length = (x * x + y * y).squareRoot()
        guard length.isFinite else { return .zero }
        if length > 1 {
            x /= length
            y /= length
        }
        return CGPoint(x: x, y: y)
    }

    private func percent(_ v: CGFloat) -> String {
        String(format: "%.0f", Double(v) * 100)
    }
}
