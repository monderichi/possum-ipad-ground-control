// Connection sheet: link type, address, backup link, demo flight and replay.

import SwiftUI
import UniformTypeIdentifiers

struct ConnectView: View {
    @EnvironmentObject var link: LinkManager
    @EnvironmentObject var vehicle: VehicleModel
    /// BUG-013: an action that would drop the link to an ARMED vehicle, waiting for confirmation.
    @State private var confirmArmed: (title: String, action: () -> Void)?
    @Environment(\.dismiss) private var dismiss
    // gui.md / prototype `.panel` sheet: theme colours from the shared design system (App/UI/Theme.swift).
    @Environment(\.gcsTheme) private var theme
    @StateObject private var scanner = BLEScanner()
    @State private var showLogImporter = false
    @State private var logs: [URL] = []

    @AppStorage("link.kind") private var kindRaw = LinkKind.udpListen.rawValue
    @AppStorage("link.host") private var host = "192.168.4.1"
    @AppStorage("link.port") private var portText = "14550"
    @AppStorage("link.localPort") private var localPortText = "14550"
    @AppStorage("link.ble") private var bleIDText = ""
    @AppStorage("link.4g.host") private var cellHost = ""
    /// The host the warning is about: follows `cellHost` once typing pauses, so the row does not come and go at every key.
    @State private var checkedHost = ""
    @AppStorage("link.4g.port") private var cellPortText = "5760"
    @AppStorage("link.4g.udp") private var cellUseUDP = false
    @AppStorage("link.4g.backup") private var cellBackup = false
    @AppStorage("link.4g.backup.host") private var backupHost = "10.0.0.1"
    @AppStorage("link.4g.backup.port") private var backupPortText = "14555"
    @AppStorage("link.4g.backup.localPort") private var backupLocalPortText = "14550"
    @State private var copiedRouterConfig = false

    private var kind: LinkKind { LinkKind(rawValue: kindRaw) ?? .udpListen }

    /// BUG-024: out-of-range ports used to fall back to the default silently.
    private var portError: String? {
        guard kind != .ble else { return nil }
        if kind == .cellular4G {
            if cellHost.trimmingCharacters(in: .whitespaces).isEmpty { return "Enter drone VPN IP or relay hostname" }
            if (UInt16(cellPortText.trimmingCharacters(in: .whitespaces)) ?? 0) == 0 { return "Port must be 1–65535" }
            if cellBackup {
                if backupHost.trimmingCharacters(in: .whitespaces).isEmpty { return "Enter the backpack IP of the backup" }
                if backupLink == nil { return "Backup ports must be 1–65535" }
            }
            return nil
        }
        if (UInt16(portText.trimmingCharacters(in: .whitespaces)) ?? 0) == 0 { return "Port must be 1–65535" }
        if kind == .udpConnect || kind == .elrs,
           (UInt16(localPortText.trimmingCharacters(in: .whitespaces)) ?? 0) == 0 { return "iPad port must be 1–65535" }
        return nil
    }

    private var backupLink: BackupLink? {
        guard let port = UInt16(backupPortText.trimmingCharacters(in: .whitespaces)), port != 0,
              let localPort = UInt16(backupLocalPortText.trimmingCharacters(in: .whitespaces)), localPort != 0 else { return nil }
        return BackupLink(host: backupHost.trimmingCharacters(in: .whitespaces), port: port, localPort: localPort)
    }

    /// BUG-013: Disconnect, Reconnect and Replay drop the live link; ask first when the vehicle is armed.
    private func guarded(_ title: String, _ action: @escaping () -> Void) {
        if vehicle.armed && vehicle.heartbeatAlive { confirmArmed = (title, action) } else { action() }
    }

    var body: some View {
        NavigationStack {
            Form {
                // AR-02: App Review (and anyone without a vehicle) can try the whole app on a recorded simulator flight.
                Section {
                    Button {
                        guarded("Demo") { link.startDemo(); dismiss() }
                    } label: {
                        Label("Try the demo: recorded simulator flight", systemImage: "play.circle.fill")
                    }
                    .disabled(LinkManager.demoFlightURL == nil)
                    .accessibilityIdentifier("connect.demo")
                } footer: {
                    Text("No vehicle at hand? This replays a recorded ArduPilot simulator flight (takeoff, mission, return and landing). Nothing is sent to any vehicle.")
                }
                Section {
                    Picker("Connection", selection: $kindRaw) {
                        ForEach(LinkKind.allCases) { k in Text(k.rawValue).tag(k.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: kindRaw) { _ in
                        if kind != .cellular4G {
                            portText = "\(kind.defaultPort)"
                        }
                        if kind == .elrs {
                            host = "10.0.0.1"
                            localPortText = "14550"
                        }
                        if kind == .ble { scanner.start() } else { scanner.stop() }
                    }
                } footer: {
                    Text(kind.help)
                }

                switch kind {
                case .udpListen:
                    Section("Local port") {
                        TextField("14550", text: $portText).keyboardType(.numberPad)
                    }
                case .udpConnect, .tcp:
                    Section {
                        TextField("Host or IP", text: $host)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("Port", text: $portText).keyboardType(.numberPad)
                        if kind == .udpConnect {
                            LabeledContent("iPad port") {
                                TextField("14550", text: $localPortText).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                            }
                        }
                    } header: {
                        Text("Remote")
                    } footer: {
                        // gui.md §8: TCP hints
                        if kind == .tcp {
                            Text("ESP32 Wi-Fi bridge: 192.168.4.1 port 5761. Simulator (SITL) on this Mac: 127.0.0.1 port 5760.")
                        }
                    }
                case .elrs:
                    Section {
                        TextField("Backpack IP", text: $host)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        LabeledContent("Backpack port") {
                            TextField("14555", text: $portText).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                        }
                        LabeledContent("iPad port") {
                            TextField("14550", text: $localPortText).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                        }
                    } header: {
                        Text("ExpressLRS backpack")
                    } footer: {
                        VStack(alignment: .leading, spacing: 6) {
                        if let info = link.backpackInfo {
                            Text("Read from the backpack: \(info.summary). These ports are used automatically.")
                        } else {
                            Text("On Connect the app reads the real ports from http://\(host)/mavlink and uses them. The fields above are only used if that page can't be read.")
                        }
                        // gui.md §8: ELRS Wi-Fi is bench-only
                        Text("Bench use recommended: on some setups the radio link (RC) pauses while the backpack Wi-Fi is active. Do not rely on it in flight.").foregroundColor(.orange)
                        }
                    }
                case .cellular4G:
                    Section {
                        Picker("Transport", selection: $cellUseUDP) {
                            Text("TCP (Recommended)").tag(false)
                            Text("UDP (NAT Keepalive)").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: cellUseUDP) { udp in
                            if cellPortText == "5760" && udp { cellPortText = "14550" }
                            else if cellPortText == "14550" && !udp { cellPortText = "5760" }
                        }
                        TextField("VPN IP or hostname (e.g. 100.x.y.z)", text: $cellHost)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        LabeledContent("Remote port") {
                            TextField(cellUseUDP ? "14550" : "5760", text: $cellPortText)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                        }
                        // P-02: warn (never block) when the host doesn't look like a VPN / private address.
                        if !checkedHost.trimmingCharacters(in: .whitespaces).isEmpty,
                           !Self.looksLikeVPNOrPrivateHost(checkedHost) {
                            Label("This host does not look like a VPN or private address. MAVLink has no encryption or authentication: anyone who can reach this port can control the vehicle. Use Tailscale, ZeroTier or WireGuard.",
                                  systemImage: "exclamationmark.triangle.fill")
                                .font(.caption).foregroundColor(.red)
                        }
                        Button {
                            UIPasteboard.general.string = Self.mavlinkRouterTemplate
                            copiedRouterConfig = true
                        } label: {
                            Label(copiedRouterConfig ? "Copied mavlink-router config" : "Copy RPi mavlink-router config",
                                  systemImage: copiedRouterConfig ? "checkmark.circle.fill" : "doc.on.doc")
                        }
                    } header: {
                        Text("4G / LTE Internet Telemetry (ArduPilot)")
                    } footer: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Join both the iPad and the drone's 4G companion computer (e.g. RPi 5 running mavlink-router) to a VPN: Tailscale, ZeroTier or WireGuard. Cellular stream rates (4 Hz HUD) are used automatically. If no heartbeat arrives for 8 s the TCP connection is restarted (at most every 10 s); a dead link is also detected by TCP keepalive within about 11 s.")
                            Text("Security: MAVLink has no encryption or authentication. Run it only inside a VPN and never expose port 5760 / 14550 on the cellular interface or the internet.").foregroundColor(.red)
                            Text("Safety: 4G latency fluctuates during tower handovers. Keep an RC radio link as primary control and enable GCS failsafe (FS_GCS_ENABLE / COM_DL_LOSS_T).").foregroundColor(.orange)
                        }
                    }
                    Section {
                        Toggle("ExpressLRS takes over when 4G fails", isOn: $cellBackup)
                            .accessibilityIdentifier("connect.backup")
                        if cellBackup {
                            if link.backupStatus != .off {
                                LabeledContent("Backup link", value: link.backupStatus.text)
                            }
                            LabeledContent("Backpack IP") {
                                TextField("10.0.0.1", text: $backupHost)
                                    .keyboardType(.URL)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .multilineTextAlignment(.trailing)
                            }
                            LabeledContent("Backpack port") {
                                TextField("14555", text: $backupPortText).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                            }
                            LabeledContent("iPad port") {
                                TextField("14550", text: $backupLocalPortText).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                            }
                        }
                    } header: {
                        Text("Backup link")
                    } footer: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("After 4 s without a heartbeat over 4G, or when two tries of a command stay without an answer, commands and telemetry go over the ExpressLRS backpack. When 4G has been steady for 10 s the app goes back to it.")
                            if cellBackup {
                                Text("Needs an iPad with its own mobile data: its Wi-Fi is joined to the backpack's hotspot. The flight controller needs both links: the companion computer and an ExpressLRS receiver in MAVLink mode. The ports are read from the backpack when it answers.")
                                Text("Give every vehicle its own system ID (MAV_SYSID, before ArduPilot 4.7 SYSID_THISMAV): two with the factory setting 1 look alike. The app compares the board IDs and does not use a backup that leads to another vehicle. \"Not verified\" means that no board ID came back: then only the mode and armed state are compared.").foregroundColor(.orange)
                                Text("It only helps within the range of your radio. On some setups the radio link (RC) pauses while the backpack Wi-Fi is active: test this on the bench, propellers off, before you fly.").foregroundColor(.orange)
                            }
                        }
                    }
                case .ble:
                    Section {
                        if scanner.devices.isEmpty {
                            Text(scanner.status).foregroundColor(.secondary)
                        }
                        ForEach(scanner.devices) { d in
                            Button {
                                bleIDText = d.id.uuidString
                            } label: {
                                HStack {
                                    Text(d.name)
                                    Spacer()
                                    Text("\(d.rssi) dBm").foregroundColor(.secondary)
                                    if bleIDText == d.id.uuidString {
                                        Image(systemName: "checkmark").foregroundColor(.accentColor)
                                    }
                                }
                            }
                        }
                    } header: {
                        Text("Bluetooth LE devices")
                    } footer: {
                        Text("Shows devices advertising the Nordic UART (6E400001…) or HM-10 (FFE0) service. Drone not in the list? Modules with only classic Bluetooth (SPP), as built into some flight controllers, work with Android and Windows but not with iPad apps. Use ExpressLRS or a Wi-Fi bridge instead.")
                    }
                }

                Section {
                    Toggle("Record telemetry log (.tlog)", isOn: $link.recordTLog)
                } footer: {
                    Text("Logs are saved to Files › On My iPad › Possum Pilot › logs.")
                }

                Section {
                    // review 1: also while a link is failed/retrying (TCP and UDP reopen every 2 s until Disconnect)
                    if link.state != .disconnected || link.isReplaying {
                        Button("Disconnect", role: .destructive) {
                            guarded("Disconnect") { link.disconnect() }
                        }
                    }
                    Button {
                        let go = {
                            let targetHost = (kind == .cellular4G ? cellHost : host).trimmingCharacters(in: .whitespaces)
                            let targetPortText = (kind == .cellular4G ? cellPortText : portText).trimmingCharacters(in: .whitespaces)
                            link.connect(kind: kind, host: targetHost,
                                         port: UInt16(targetPortText) ?? kind.defaultPort,
                                         localPort: UInt16(localPortText.trimmingCharacters(in: .whitespaces)) ?? 14550,
                                         bleDevice: UUID(uuidString: bleIDText),
                                         useUDP: kind == .cellular4G ? cellUseUDP : false,
                                         backup: kind == .cellular4G && cellBackup ? backupLink : nil)
                            dismiss()
                        }
                        if link.state.isActive { guarded("Reconnect", go) } else { go() }
                    } label: {
                        Text(link.state.isActive ? "Reconnect" : "Connect").frame(maxWidth: .infinity) // prototype `.btn-primary`
                    }
                    .buttonStyle(GCSButtonStyle(.primary))
                    .listRowBackground(Color.clear)
                    .disabled(portError != nil || (kind == .ble && UUID(uuidString: bleIDText) == nil)) // BUG-024
                    .accessibilityIdentifier("connect.button") // TEST-031
                    if let e = portError { Text(e).font(.caption).foregroundColor(.red) }
                }

                Section {
                    if logs.isEmpty {
                        Text("No recorded logs yet.").foregroundColor(.secondary)
                    }
                    ForEach(logs.prefix(8), id: \.self) { url in
                        Button {
                            guarded("Replay") { link.startReplay(url: url); dismiss() } // BUG-013
                        } label: {
                            Label(url.lastPathComponent, systemImage: "play.rectangle")
                        }
                    }
                    Button { showLogImporter = true } label: { Label("Open a .tlog from Files…", systemImage: "folder") }
                } header: {
                    Text("Replay a telemetry log")
                } footer: {
                    Text("Plays a .tlog through the HUD and map. Nothing is sent to any vehicle.")
                }
            }
            .fileImporter(isPresented: $showLogImporter, allowedContentTypes: [.item]) { result in
                if case .success(let url) = result {
                    guarded("Replay") { link.startReplay(url: url); dismiss() } // BUG-013
                }
            }
            .alert("Vehicle is ARMED", isPresented: Binding(get: { confirmArmed != nil }, set: { if !$0 { confirmArmed = nil } })) {
                Button(confirmArmed?.title ?? "Continue", role: .destructive) { confirmArmed?.action(); confirmArmed = nil }
                Button("Cancel", role: .cancel) { confirmArmed = nil }
            } message: {
                Text("\(confirmArmed?.title ?? "This") drops the live link to an armed vehicle. You will lose telemetry and control from this iPad.")
            }
            .scrollContentBackground(.hidden)
            .background(theme.bg.ignoresSafeArea())
            .tint(GCSAccent.sky)
            .navigationTitle("Connect")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .onAppear { if kind == .ble { scanner.start() } }
            .onDisappear { scanner.stop() }
            .onAppear { checkedHost = cellHost }
            // Not in `body`: the sheet is drawn again many times a second while a link runs, and this reads the disk.
            .onAppear { logs = DocumentsStore.shared.tlogFiles() }
            .onChange(of: link.state == .disconnected) { _ in logs = DocumentsStore.shared.tlogFiles() }
            .task(id: cellHost) {
                try? await Task.sleep(nanoseconds: 600_000_000)
                if !Task.isCancelled { checkedHost = cellHost }
            }
        }
    }

    /// P-02: heuristic for the 4G host warning: Tailscale CGNAT 100.64.0.0/10, RFC1918, IPv6 ULA / link-local,
    /// loopback, `.ts.net` and `.local` names count as VPN/private. Anything else gets a warning (not a block).
    static func looksLikeVPNOrPrivateHost(_ raw: String) -> Bool {
        var h = raw.trimmingCharacters(in: .whitespaces).lowercased()
        if h.hasPrefix("[") && h.hasSuffix("]") { h = String(h.dropFirst().dropLast()) }
        if h.hasSuffix(".ts.net") || h.hasSuffix(".local") || h == "localhost" { return true }
        let parts = h.split(separator: ".", omittingEmptySubsequences: false).compactMap { Int($0) }
        if parts.count == 4, h.split(separator: ".").count == 4, parts.allSatisfy({ (0...255).contains($0) }) {
            let a = parts[0], b = parts[1]
            return a == 10 || a == 127 || (a == 100 && (64...127).contains(b))
                || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168)
        }
        if h.contains(":") { // IPv6 literal
            return h == "::1" || h.hasPrefix("fc") || h.hasPrefix("fd") || h.hasPrefix("fe80")
        }
        return false
    }

    /// Standard ArduPilot companion-computer `mavlink-router` config for 4G/LTE over a VPN.
    /// P-02: MAVLink is unauthenticated, so the TCP/UDP server must only be reachable through the VPN interface.
    /// P-03: the UDP endpoint is a server endpoint: the app's UDP socket is connected to drone:14550 and
    /// mavlink-router replies to the last sender, which matches that socket.
    private static let mavlinkRouterTemplate = """
    # /etc/mavlink-router/main.conf (RPi 5 + 4G/LTE -> Possum Pilot over a VPN)
    # !! SECURITY: MAVLink has no encryption or authentication. Anyone who can reach these ports can
    # !! arm, change mode and write parameters. Port 5760 / 14550 must NEVER be reachable on the
    # !! cellular (LTE) interface or the internet. Use the firewall rules below BEFORE starting the router.
    [General]
    TcpServerPort=5760
    ReportStats=false

    # Pi 5: /dev/ttyAMA0. Pi 4 and older: /dev/serial0. Baud = the flight controller's SERIALx_BAUD (921 = 921600).
    [UartEndpoint fc]
    Device=/dev/ttyAMA0
    Baud=921600

    # UDP mode in the app ("UDP (NAT Keepalive)", port 14550): the iPad sends first, the router answers it.
    [UdpEndpoint gcs]
    Mode=Server
    Address=0.0.0.0
    Port=14550

    # --- Firewall (run once on the RPi; Tailscale shown, pick ONE VPN) ---
    # sudo apt install ufw
    # sudo ufw default deny incoming
    # sudo ufw allow in on tailscale0 to any port 22 proto tcp   # keep SSH reachable over the VPN
    # sudo ufw allow in on tailscale0 to any port 5760 proto tcp
    # sudo ufw allow in on tailscale0 to any port 14550 proto udp
    # sudo ufw allow in on tailscale0 to any port 8554 proto tcp   # camera (tools/pi_camera.sh)
    # ZeroTier instead (interface names start with zt):
    # sudo ufw allow in on zt+ to any port 5760 proto tcp
    # sudo ufw allow in on zt+ to any port 14550 proto udp
    # WireGuard instead: use your wg interface name (e.g. wg0).
    # sudo ufw enable
    # Check from OUTSIDE the VPN (e.g. over mobile data): ports 5760 and 14550 must be closed.
    """
}
