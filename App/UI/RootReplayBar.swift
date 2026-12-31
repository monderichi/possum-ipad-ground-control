// The bar under the screen while a log or the demo is played. Clean-room implementation from docs/cleanroom/Screen-RootView.md; see docs/CLEANROOM_LOG.md.

import SwiftUI

/// Its own view, so that only this observes the link for the bar's visibility (BUG-040).
struct RootReplaySlot: View {
    @ObservedObject var link: LinkManager

    var body: some View {
        if link.isReplaying {
            RootReplayBar(link: link, isDemo: link.isDemo)
        }
    }
}

struct ReplayBarHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct RootReplayBar: View {
    let link: LinkManager
    let isDemo: Bool
    @EnvironmentObject var replay: ReplayController
    @Environment(\.gcsTheme) private var theme
    /// The slider's place while it is moved.
    @State private var scrub: Double?
    @State private var dragging = false

    private static let speeds: [Double] = [0.5, 1, 2, 5, 10, 25]

    var body: some View {
        VStack(spacing: 4) {
            caption
            controls
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .foregroundColor(theme.text)
        .background(theme.bar.ignoresSafeArea(edges: [.bottom, .horizontal]))
        .overlay(Rectangle().fill(theme.border).frame(height: 1), alignment: .top)
        .background(GeometryReader { geo in
            Color.clear.preference(key: ReplayBarHeight.self, value: geo.size.height)
        })
    }

    @ViewBuilder private var caption: some View {
        if isDemo {
            // AR-02: nobody takes the recorded flight for a real one.
            Text("DEMO \u{00B7} recorded simulator flight \u{00B7} no vehicle connected")
                .font(.system(size: 11, weight: .heavy))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundColor(.black)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.orange))
                .accessibilityIdentifier("replay.demoBadge")
        } else {
            Text(replay.fileName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(theme.muted)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Button {
                replay.playPause()
            } label: {
                Image(systemName: replay.playing ? "pause.fill" : "play.fill").frame(width: 16)
            }
            .buttonStyle(GCSButtonStyle())
            .disabled(!replay.loaded)
            .accessibilityLabel(replay.playing ? "Pause replay" : "Play replay")

            time(scrub.map { $0 * replay.duration } ?? replay.elapsed)
            Slider(value: position, in: 0...1, onEditingChanged: editingChanged)
                .frame(minWidth: 60)
                .disabled(!replay.loaded)
                .accessibilityLabel("Replay position")
            time(replay.duration)
            speedMenu
            Button("Stop") { link.disconnect() }
                .buttonStyle(GCSButtonStyle(.danger))
                .fixedSize()
        }
    }

    private var position: Binding<Double> {
        Binding(
            get: { scrub ?? (replay.position.isFinite ? replay.position : 0) },
            set: { value in
                scrub = value
                // A change without a drag (VoiceOver, keyboard) seeks on the next turn; a drag seeks on release.
                DispatchQueue.main.async {
                    if !dragging { seek() }
                }
            })
    }

    private func editingChanged(_ editing: Bool) {
        dragging = editing
        if !editing { seek() }
    }

    private func seek() {
        guard let target = scrub else { return }
        scrub = nil
        replay.seek(to: target)
    }

    private func time(_ seconds: TimeInterval) -> some View {
        Text(Self.clock(seconds))
            .font(.system(size: 12, weight: .bold).monospacedDigit())
            .fixedSize()
    }

    private static func clock(_ seconds: TimeInterval) -> String {
        // Converting a non-finite or huge number to Int would close the app.
        let safe = seconds.isFinite ? min(max(seconds, 0), 359_999) : 0
        let total = Int(safe)
        return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
    }

    private var speedMenu: some View {
        Steady(key: [replay.speed, theme.isDark]) {
            Menu {
                Picker("Playback speed", selection: $replay.speed) {
                    ForEach(Self.speeds, id: \.self) { speed in
                        Text(Self.speedText(speed)).tag(speed)
                    }
                }
            } label: {
                Text(Self.speedText(replay.speed))
                    .gcsPill()
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Playback speed")
        }
        .equatable()
        .fixedSize()
    }

    private static func speedText(_ speed: Double) -> String {
        String(format: "%g\u{00D7}", speed)
    }
}
