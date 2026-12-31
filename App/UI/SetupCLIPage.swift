// Design source: gui.md §5.2 `cli` ("Field CLI Terminal", Betaflight/SpeedyBee CLI look).
// Everything here goes through PARAM_REQUEST_READ / PARAM_SET (mavlink.io, Parameter Protocol).
// This is a LOCAL terminal on the iPad, not a shell on the flight controller: it only reads the downloaded parameter
// list and the live telemetry model, and `set` uses ParameterStore.set (confirmed write with retries).

import MAVLinkKit
import SwiftUI
import UIKit

struct FieldCLIPage: View {
    @EnvironmentObject var params: ParameterStore
    @EnvironmentObject var vehicle: VehicleModel
    @ObservedObject private var pilot = PilotSettings.shared // P-08

    struct Line: Identifiable {
        let id: Int
        let text: String
        let isInput: Bool
    }

    private struct Follow: Equatable {
        let line: Int?
        let compact: Bool
    }

    @State private var lines: [Line] = []
    @State private var nextID = 0
    @State private var input = ""
    @FocusState private var focused: Bool

    private static let maxLines = 5000
    private static let end = "end"
    private let quick = ["help", "status", "version", "diff", "dump"]

    var body: some View {
        // With the keyboard up an iPad mini has about 175 pt left: the output gets it, not the title and the quick buttons.
        GeometryReader { geo in page(compact: geo.size.height < 260) }
    }

    private func page(compact: Bool) -> some View {
        VStack(spacing: 0) {
            if !compact {
                HStack {
                    Text("Field CLI").font(.headline).accessibilityIdentifier("setup.cli")
                    Text("local terminal, not a vehicle shell").font(.caption).foregroundColor(.secondary)
                    Spacer()
                    Button {
                        UIPasteboard.general.string = lines.map { $0.text }.joined(separator: "\n")
                    } label: { Label("Copy output", systemImage: "doc.on.doc") }
                        .disabled(lines.isEmpty)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(quick, id: \.self) { c in
                            Button(c) { run(c) }.buttonStyle(.bordered)
                        }
                        Button("get ...") { input = "get "; focused = true }.buttonStyle(.bordered)
                        Button("set ...") { input = "set "; focused = true }.buttonStyle(.bordered)
                        Button("clear") { run("clear") }.buttonStyle(.bordered)
                    }
                    .padding(.horizontal, 12)
                }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        LazyVStack(alignment: .leading, spacing: 1) {
                            ForEach(lines) { l in
                                Text(l.text)
                                    .font(.system(.footnote, design: .monospaced))
                                    .foregroundColor(l.isInput ? GCSAccent.greenLight : Color(hex: 0xCBD5E1))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id(l.id)
                            }
                        }
                        .padding(10)
                        Color.clear.frame(height: 1).id(Self.end)
                    }
                }
                .background(Color.black.opacity(0.85))
                .cornerRadius(8)
                .padding(.horizontal, 12).padding(.vertical, compact ? 4 : 12)
                // To a marker below the lazy rows: `scrollTo` a row that is not laid out yet can do nothing. Again when the
                // layout is done, because the height of lazy rows is an estimate at first. The keyboard changes the height too.
                .task(id: Follow(line: lines.last?.id, compact: compact)) {
                    for wait: UInt64 in [0, 100, 300] {
                        try? await Task.sleep(nanoseconds: wait * 1_000_000)
                        guard !Task.isCancelled else { return }
                        proxy.scrollTo(Self.end, anchor: .bottom)
                    }
                }
            }
            HStack {
                Text("#").font(.system(.body, design: .monospaced)).foregroundColor(.secondary)
                TextField("help", text: $input)
                    .font(.system(.body, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .focused($focused)
                    .submitLabel(.send)
                    .onSubmit { let c = input; input = ""; run(c); focused = true }
                    .accessibilityIdentifier("cli.input")
                Button("Send") { let c = input; input = ""; run(c) }
                    .buttonStyle(.borderedProminent)
                    .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 12).padding(.bottom, compact ? 4 : 12)
        }
        .onAppear { if lines.isEmpty { out("Field CLI. Type help for the commands.") } }
    }

    // MARK: output

    private func out(_ text: String) { out([text]) }

    private func out(_ texts: [String], input isInput: Bool = false) {
        var add: [Line] = []
        for t in texts {
            add.append(Line(id: nextID, text: t, isInput: isInput))
            nextID += 1
        }
        lines += add
        if lines.count > Self.maxLines { lines.removeFirst(lines.count - Self.maxLines) }
    }

    private func fmt(_ v: Float) -> String { ParamFile.formatValue(v) }

    // MARK: commands

    private func run(_ raw: String) {
        let cmdLine = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmdLine.isEmpty else { return }
        if cmdLine.lowercased() == "clear" { lines = []; return }
        out(["# " + cmdLine], input: true)
        // NT-08: iOS turns a double space into ". " (smart punctuation), so "set  X  360" arrives as "set. X. 360".
        // Command words and parameter names never end in ".", so drop one trailing "." from every token but the last.
        var parts = cmdLine.split(separator: " ", omittingEmptySubsequences: true).map { String($0) }
        for i in parts.indices.dropLast() where parts[i].count > 1 && parts[i].hasSuffix(".") { parts[i].removeLast() }
        let cmd = (parts.first ?? "").lowercased()
        switch cmd {
        case "help": help()
        case "status": status()
        case "version": version()
        case "get": get(Array(parts.dropFirst()))
        case "set": set(parts.joined(separator: " ")) // NT-08: normalised tokens
        case "diff": diff()
        case "dump": dump()
        case "save", "tasks", "ports", "safehome", "resource", "defaults", "bl", "exit":
            out("'\(cmd)' is not supported over MAVLink. Parameters are written immediately by set; use the Parameters screen to reboot.")
        default:
            out("Unknown command '\(cmd)'. Type help.")
        }
    }

    private func help() {
        out([
            "help             this list",
            "status           firmware, mode, armed, GPS, battery",
            "version          app and firmware",
            "get <prefix>     parameters whose name starts with the prefix",
            "set NAME VALUE   write one parameter (also: set NAME = VALUE); refused while armed",
            "diff             parameters changed from defaults",
            "dump             every parameter as NAME = value",
            "clear            clear the screen",
        ])
    }

    private func status() {
        guard vehicle.systemID != nil else { out("No vehicle connected."); return }
        let bat = vehicle.batteryVoltage > 0
            ? String(format: "%.2f V", vehicle.batteryVoltage) + (vehicle.batteryRemaining >= 0 ? ", \(vehicle.batteryRemaining) %" : "")
            : "n/a"
        out([
            "firmware : \(vehicle.vehicleTypeName)",
            "mode     : \(vehicle.modeName)",
            "armed    : \(vehicle.armed ? "YES" : "no")",
            "gps      : \(vehicle.gpsFixName), \(vehicle.satellites) sats, hdop \(String(format: "%.1f", vehicle.hdop))",
            "battery  : \(bat)",
            "params   : \(params.params.count) downloaded",
        ])
    }

    private func version() {
        let info = Bundle.main.infoDictionary
        let v = info?["CFBundleShortVersionString"] as? String ?? "?"
        let b = info?["CFBundleVersion"] as? String ?? "?"
        out("Possum Pilot \(v) (build \(b))")
        out(vehicle.systemID != nil ? "Vehicle: \(vehicle.vehicleTypeName), sysid \(vehicle.systemID ?? 0)" : "Vehicle: not connected")
    }

    private func get(_ args: [String]) {
        guard let first = args.first else { out("usage: get <prefix>"); return }
        guard !params.params.isEmpty else { out("No parameters downloaded yet."); return }
        let prefix = first.uppercased()
        let names = params.params.keys.filter { $0.hasPrefix(prefix) }.sorted()
        if names.isEmpty { out("No parameter starts with \(prefix)."); return }
        out(names.prefix(300).map { "\($0) = \(fmt(params.params[$0]?.value ?? 0))" })
        if names.count > 300 { out("... \(names.count - 300) more. Use a longer prefix.") }
    }

    private func set(_ cmdLine: String) {
        // "set NAME VALUE", "set NAME = VALUE", "set NAME=VALUE"
        let body = cmdLine.dropFirst(3).replacingOccurrences(of: "=", with: " ")
        let t = body.split(separator: " ", omittingEmptySubsequences: true).map { String($0) }
        guard t.count == 2 else { out("usage: set NAME VALUE"); return }
        let name = t[0].uppercased()
        // P-08: Novice mode locks parameter writes on the Params screen; the CLI must not get around that.
        if pilot.novice { out("Refused: Switch to Pro to write parameters."); return }
        if vehicle.armed { out("Refused: the vehicle is armed. Disarm before writing parameters."); return }
        guard params.isAttached, !params.params.isEmpty else { out("Refused: no parameters downloaded."); return }
        guard let cur = params.params[name] else { out("Unknown parameter \(name)."); return }
        guard let v = Float(t[1].replacingOccurrences(of: ",", with: ".")), v.isFinite else {
            out("Refused: '\(t[1])' is not a finite number."); return
        }
        // UI G11 (after LIC-03): parameter descriptions are no longer bundled. Without them the CLI cannot range-check, so a
        // one-line typo (5000 instead of 500) would go straight to the vehicle: refuse and point to the download / editor.
        if params.metadata.isEmpty {
            out("Refused: no parameter descriptions on this iPad, so ranges can't be checked. Download them (Params › Download parameter descriptions) or use the Params editor.")
            return
        }
        if let r = params.metadata[name]?.range, Double(v) < r.lowerBound || Double(v) > r.upperBound {
            out("Refused: \(fmt(v)) is outside the range \(fmt(Float(r.lowerBound))) ... \(fmt(Float(r.upperBound))).")
            return
        }
        params.set(name, v)
        out("\(name): \(fmt(cur.value)) -> \(fmt(v)) sent. The vehicle confirms in the Parameters banner.")
    }

    private func diff() {
        // The bundled metadata has no default values, so there is nothing to compare against.
        out("diff is not available: the parameter metadata has no default values. Use Backups & diff to compare with a snapshot.")
    }

    private func dump() {
        guard !params.params.isEmpty else { out("No parameters downloaded yet."); return }
        let names = params.params.keys.sorted()
        out(names.map { "\($0) = \(fmt(params.params[$0]?.value ?? 0))" })
        out("# \(names.count) parameters")
    }
}
