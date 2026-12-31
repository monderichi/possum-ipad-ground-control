// LIC-07/08: the only non-Apple map layer is a tile server the user has a licence for. This section sets it up
// (Planner settings and Map › Offline maps), and MapAttributionLabel shows its attribution on Fly and Plan.

import SwiftUI

struct CustomTileServerSection: View {
    @ObservedObject private var server = CustomTileServer.shared

    var body: some View {
        Section {
            TextField("https://tiles.example.com/{z}/{x}/{y}.jpg?key={key}", text: $server.urlTemplate)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .font(.system(.callout, design: .monospaced))
                .accessibilityIdentifier("tiles.custom.template")
            TextField("Attribution (e.g. Imagery © Provider)", text: $server.attribution)
                .accessibilityIdentifier("tiles.custom.attribution")
            SecureField("API key (optional, replaces {key})", text: $server.apiKey)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Stepper("Highest zoom: \(server.maxZoom)", value: $server.maxZoom, in: 10...22)
            Toggle("I have the right to cache these tiles", isOn: $server.mayCache)
                .accessibilityIdentifier("tiles.custom.mayCache")
            if let p = server.problem {
                Label(p, systemImage: "exclamationmark.triangle").font(.caption).foregroundColor(.orange)
            } else {
                Label("Ready: choose \"\(TileSource.custom.rawValue)\" in the map's layer menu.", systemImage: "checkmark.circle")
                    .font(.caption).foregroundColor(.green)
            }
        } header: {
            Text("Custom tile server (licensed)")
        } footer: {
            Text("Built-in maps are Apple Maps. To use other imagery, enter the tile URL of a provider you have an account or licence with: {z}, {x} and {y} are filled in, {key} is replaced by the API key. The attribution is shown on the map. Only turn on caching if your licence allows storing tiles on a device; then tiles you view are kept on this iPad and you can save areas for use without internet. You are responsible for following your provider's terms.")
        }
    }
}

/// The custom server's attribution, drawn on the map (Apple Maps draws its own "Legal" link).
struct MapAttributionLabel: View {
    let source: TileSource

    var body: some View {
        if let a = source.attribution {
            Text(a).font(.system(size: 11)).foregroundColor(Color(hex: 0xCBD5E1))
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(hex: 0x0A101A, opacity: 0.72)))
                .allowsHitTesting(false)
                .accessibilityIdentifier("map.attribution")
        }
    }
}
