// Live graph of chosen telemetry values in the Graph drawer; display only. Clean-room implementation from docs/cleanroom/Screen-GraphView.md; see docs/CLEANROOM_LOG.md.

import Charts
import SwiftUI

struct GraphView: View {
    @Environment(\.gcsTheme) private var theme
    @EnvironmentObject var history: TelemetryHistory
    @State private var normalise = false

    private static let colors: [Color] = [
        Color(hex: 0x0EA5E9), Color(hex: 0xF59E0B), Color(hex: 0x10B981),
        Color(hex: 0xEF4444), Color(hex: 0xA855F7), Color(hex: 0xEC4899),
    ]

    private struct Point: Identifiable {
        let id: Int
        let age: Double
        let value: Double
        /// Changes at a skipped sample, so the line has a gap there.
        let segment: Int
    }

    private struct Series: Identifiable {
        let id: String
        let name: String
        let color: Color
        let points: [Point]
        let latest: String
    }

    var body: some View {
        let series = makeSeries()
        VStack(spacing: 6) {
            controls
            if series.allSatisfy({ $0.points.isEmpty }) {
                Text(history.selected.isEmpty ? "No series chosen" : "Waiting for data\u{2026}")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(theme.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                chart(series)
            }
            legend(series)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func makeSeries() -> [Series] {
        let selected = history.selected
        let samples = selected.map { history.samples(for: $0) }
        // "Now" is the newest sample, not the clock: a paused picture must stand still when redrawn.
        let now = samples.compactMap { $0.last?.time }.max() ?? Date()
        return selected.enumerated().compactMap { index, id -> Series? in
            guard let def = TelemetryCatalogue.def(id) else { return nil }
            let name = def.unit.isEmpty ? def.label : "\(def.label) (\(def.unit))"
            let raw = samples[index]
            return Series(id: id, name: name, color: Self.colors[index % Self.colors.count],
                          points: points(raw, now: now),
                          latest: raw.last.map { TelemetryText.number($0.value, decimals: 1) } ?? "\u{2014}")
        }
    }

    private func points(_ raw: [TelemetrySample], now: Date) -> [Point] {
        // BUG-003: non-finite (or absurdly large) values never reach the chart or the scaling.
        func usable(_ v: Double) -> Bool { v.isFinite && abs(v) < 1e12 }
        var low = Double.greatestFiniteMagnitude
        var high = -Double.greatestFiniteMagnitude
        for s in raw where usable(s.value) {
            low = min(low, s.value)
            high = max(high, s.value)
        }
        let step = max(1, raw.count / 300)
        var result: [Point] = []
        var segment = 0
        for (i, s) in raw.enumerated() {
            guard usable(s.value) else {
                segment += 1
                continue
            }
            guard (raw.count - 1 - i) % step == 0 else { continue }
            var value = s.value
            if normalise { value = high > low ? (s.value - low) / (high - low) : 0.5 }
            result.append(Point(id: s.id, age: s.time.timeIntervalSince(now), value: value, segment: segment))
        }
        return result
    }

    private func chart(_ series: [Series]) -> some View {
        Chart {
            ForEach(series) { s in
                ForEach(s.points) { p in
                    LineMark(x: .value("Seconds", p.age), y: .value("Value", p.value),
                             series: .value("Line", "\(s.id) \(p.segment)"))
                        .foregroundStyle(s.color)
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                }
            }
        }
        .chartXScale(domain: -TelemetryHistory.windowSeconds...0)
        .chartXAxis {
            AxisMarks(values: [-120.0, -90, -60, -30, 0]) { mark in
                AxisGridLine().foregroundStyle(theme.border)
                AxisValueLabel(anchor: mark.as(Double.self) == 0 ? .topTrailing : .top) {
                    if let age = mark.as(Double.self) {
                        Text(verbatim: age == 0 ? "now" : "\(Int(age)) s").foregroundColor(theme.muted)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks { _ in
                AxisGridLine().foregroundStyle(theme.border)
                AxisValueLabel().foregroundStyle(theme.muted)
            }
        }
        .chartLegend(.hidden)
        .frame(maxWidth: .infinity, minHeight: 40, maxHeight: .infinity)
    }

    private func legend(_ series: [Series]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(series) { s in
                    HStack(spacing: 4) {
                        Circle().fill(s.color).frame(width: 8, height: 8)
                        Text(verbatim: "\(s.name) \(s.latest)")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundColor(theme.text)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .frame(height: 16)
    }

    private var controls: some View {
        // Two rows in a narrow drawer.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                seriesMenu
                normaliseSwitch
                Spacer(minLength: 0)
                iconButtons
            }
            VStack(spacing: 4) {
                HStack(spacing: 8) {
                    seriesMenu
                    Spacer(minLength: 0)
                    iconButtons
                }
                normaliseSwitch
            }
        }
    }

    private var seriesMenu: some View {
        let selected = history.selected
        // BUG-040: the chart redraws 5 times a second; the open menu must not.
        return Steady(key: [selected, theme.isDark]) {
            Menu {
                Section("\(selected.count) of \(TelemetryHistory.maxSelected) series (maximum)") {
                    ForEach(TelemetryCatalogue.all) { def in
                        Button {
                            history.toggle(def.id)
                        } label: {
                            let name = def.unit.isEmpty ? def.label : "\(def.label) (\(def.unit))"
                            if selected.contains(def.id) {
                                Label(name, systemImage: "checkmark")
                            } else {
                                Text(verbatim: name)
                            }
                        }
                        .disabled(!selected.contains(def.id) && selected.count >= TelemetryHistory.maxSelected)
                    }
                }
            } label: {
                Text(verbatim: "Series \(selected.count)/\(TelemetryHistory.maxSelected)")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(theme.text)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .gcsCard(radius: 10)
                    .contentShape(Rectangle())
            }
        }
        .equatable()
    }

    private var normaliseSwitch: some View {
        Toggle(isOn: $normalise) {
            Text("Normalise").font(.system(size: 12, weight: .semibold))
        }
        .fixedSize()
    }

    private var iconButtons: some View {
        HStack(spacing: 6) {
            Button {
                history.paused.toggle()
            } label: {
                Image(systemName: history.paused ? "play.fill" : "pause.fill").frame(width: 14)
            }
            .buttonStyle(GCSButtonStyle(history.paused ? .primary : .normal))
            .accessibilityLabel(history.paused ? "Resume" : "Pause")
            Button {
                history.clear()
            } label: {
                Image(systemName: "trash").frame(width: 14)
            }
            .buttonStyle(GCSButtonStyle())
            .accessibilityLabel("Clear graph")
        }
    }
}
