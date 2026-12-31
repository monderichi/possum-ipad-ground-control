// Camera feed on the Fly screen: the flight display with the live picture behind the horizon, and the sheet that adds the camera.

import MAVLinkKit
import SwiftUI
import UIKit

/// The flight display canvas with the camera behind it. Without a live picture the drawn sky and ground are back.
struct CameraHUD: View {
    @ObservedObject private var feed = CameraFeed.shared
    @State private var showSettings = false

    var body: some View {
        ZStack {
            Color.black
            if feed.isOn {
                VideoSurface(layer: feed.renderer.layer)
                    .opacity(feed.state == .live ? 1 : 0)
                    .accessibilityHidden(true)
            }
            HUDCardBody(overVideo: feed.state == .live)
        }
        .overlay(alignment: .bottomLeading) { status.padding(8) }
        .overlay(alignment: .bottomTrailing) { button.padding(6) }
        .onAppear { feed.setVisible(true) }
        .onDisappear { feed.setVisible(false) }
        .sheet(isPresented: $showSettings) { CameraSettingsSheet() }
    }

    @ViewBuilder private var status: some View {
        switch feed.state {
        case .off: EmptyView()
        case .live: chip("CAMERA", GCSAccent.green, "Camera live")
        case .connecting: chip("CONNECTING", GCSAccent.amber, "Camera connecting")
        case .problem(let text): chip("NO VIDEO", GCSAccent.red, "No video. \(text)")
        }
    }

    private func chip(_ text: String, _ color: Color, _ spoken: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.system(size: 10, weight: .heavy)).foregroundColor(.white)
        }
        .padding(.horizontal, 7).padding(.vertical, 4)
        .background(Capsule().fill(Color.black.opacity(0.6)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityIdentifier("hud.cameraStatus")
    }

    private var button: some View {
        Button { showSettings = true } label: {
            Image(systemName: feed.isOn ? "video.fill" : "video.badge.plus")
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 44, height: 36)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.black.opacity(0.6)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(feed.isOn ? "Camera settings" : "Add camera")
        .accessibilityIdentifier("hud.camera")
    }
}

/// Hosts the renderer's layer, so hiding and showing the display does not start the stream again.
private struct VideoSurface: UIViewRepresentable {
    let layer: CALayer

    final class Host: UIView {
        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.sublayers?.forEach { $0.frame = bounds }
            CATransaction.commit()
        }
    }

    func makeUIView(context: Context) -> Host {
        let v = Host()
        v.isUserInteractionEnabled = false
        v.clipsToBounds = true
        v.layer.addSublayer(layer)
        return v
    }

    func updateUIView(_ v: Host, context: Context) {
        if layer.superlayer !== v.layer { v.layer.addSublayer(layer) }
        v.setNeedsLayout()
    }
}

/// "Add camera": where the picture comes from, and whether it arrives.
struct CameraSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var feed = CameraFeed.shared
    @State private var source = CameraFeed.shared.source
    @State private var address = CameraFeed.shared.address
    @State private var user = CameraFeed.shared.user
    @State private var password = CameraFeed.shared.password
    @State private var port = String(CameraFeed.shared.port)
    @FocusState private var field: Field?
    @State private var announcedCount = 0
    @State private var keyboardShown = 0

    private enum Field: Hashable { case address, user, password, port }
    private struct Follow: Equatable { let field: Field?, announced: Int, keyboard: Int }

    /// Factory addresses, from ArduPilot's camera pages and the makers' guides.
    private static let presets: [(name: String, address: String)] = [
        ("SIYI A8 mini, ZR10", "rtsp://192.168.144.25:8554/main.264"),
        ("SIYI ZT6", "rtsp://192.168.144.25:8554/video1"),
        ("Herelink hotspot", "rtsp://192.168.43.1:8554/fpv_stream")
    ]

    /// The Pi that passes on the telemetry often has the camera too: the address typed for the link is enough. Not for ExpressLRS
    /// (that host is the backpack) and Bluetooth.
    private static var companionAddress: String? {
        let d = UserDefaults.standard
        switch d.string(forKey: "link.kind").flatMap(LinkKind.init(rawValue:)) {
        case .cellular4G: return CameraAddress.companion(host: d.string(forKey: "link.4g.host") ?? "")
        case .tcp, .udpConnect: return CameraAddress.companion(host: d.string(forKey: "link.host") ?? "")
        default: return nil
        }
    }

    /// Another camera must not be offered the login of this one.
    private func take(_ new: String) {
        if CameraAddress.host(new) != CameraAddress.host(address) { (user, password) = ("", "") }
        address = new
    }

    private func connect() {
        feed.apply(source: source, address: address, user: user, password: password, port: Int(port) ?? 0)
        (address, user, password) = (feed.address, feed.user, feed.password)
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    Section {
                        Toggle("Show the camera behind the horizon", isOn: Binding(get: { feed.isOn }, set: { feed.setOn($0) }))
                            .accessibilityIdentifier("camera.on")
                    } footer: {
                        Text("Network video arrives late. Keep the aircraft in sight and don't steer by this picture alone. If the picture stops, the drawn horizon comes back.")
                    }
                    AnnouncedCameras(count: $announcedCount) { place in
                        switch place {
                        case .address(let a): 
                            source = .network
                            take(a)
                        case .udpPort(let p): (source, port) = (.udp, String(p))
                        case .unsupported: return
                        }
                        connect()
                    }
                    Section {
                        if let a = Self.companionAddress { // first, so nobody has to scroll for it
                            Button {
                                source = .network
                                take(a)
                                connect()
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Raspberry Pi on the drone")
                                    Text(a).font(.caption).foregroundColor(.secondary)
                                }
                            }
                            .accessibilityIdentifier("camera.companion")
                        }
                        Picker("Source", selection: $source) {
                            ForEach(CameraSource.allCases.filter { $0 != .usb || CameraSource.usbSupported }) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("camera.source")
                        if source == .udp {
                            HStack {
                                Text("Port on this iPad")
                                Spacer()
                                TextField("5600", text: $port).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                                    .frame(width: 90).focused($field, equals: .port).accessibilityIdentifier("camera.port")
                            }
                            .id(Field.port)
                            HStack {
                                Text("Send the video to")
                                Spacer()
                                Text(WiFiAddress.current ?? "not on Wi-Fi").foregroundColor(.secondary).textSelection(.enabled)
                            }
                        }
                        if source == .network {
                            TextField("rtsp://192.168.1.10:554/live", text: $address)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .submitLabel(.go).onSubmit { if canConnect { connect() } }
                                .focused($field, equals: .address).id(Field.address)
                                .accessibilityLabel("Camera address")
                                .accessibilityIdentifier("camera.address")
                            TextField("User name (if the camera asks for one)", text: $user)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .submitLabel(.next).onSubmit { field = .password }
                                .focused($field, equals: .user).id(Field.user)
                                .accessibilityIdentifier("camera.user")
                            SecureField("Password", text: $password)
                                .submitLabel(.go).onSubmit { if canConnect { connect() } }
                                .focused($field, equals: .password).id(Field.password)
                                .accessibilityIdentifier("camera.password")
                        }
                        if source == .network {
                            Menu("Common addresses") {
                                ForEach(Self.presets, id: \.name) { p in
                                    Button("\(p.name) · \(p.address)") { take(p.address) }
                                }
                            }
                            .accessibilityIdentifier("camera.presets")
                        }
                    } header: {
                        Text("Camera")
                    } footer: {
                        if source == .udp {
                            Text("For video links and companion computers that send H.264 or H.265 as RTP, like the UDP sources of QGroundControl. Set them to send to this iPad's address; broadcast and multicast don't reach it.")
                        } else if source == .network {
                            Text("Works with RTSP cameras (H.264 or H.265) and MJPEG over http. Prefer RTSP: MJPEG has no clock, so the app can't tell when it is running late. The iPad must be on the camera's network, or in the same VPN when the drone is on 4G. While it is on the ExpressLRS hotspot it can't reach a camera on another Wi-Fi; a USB receiver works there.")
                        } else {
                            Text("For FPV receivers and capture sticks that work as a standard USB camera (UVC). iPadOS asks once for camera access; the iPad's own cameras are never used.")
                        }
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { // always in sight, also with the keyboard up
                    statusRow.padding(.horizontal, 24).padding(.vertical, 12).background(.bar)
                }
                // A camera the drone announces while someone types adds rows above and would push the field behind the keyboard.
                // The visible part is known once the keyboard is up, and that can take a while.
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in keyboardShown += 1 }
                .task(id: Follow(field: field, announced: announcedCount, keyboard: keyboardShown)) {
                    guard let field else { return }
                    for wait: UInt64 in [100, 400] { // rows that just arrived are laid out a moment later
                        try? await Task.sleep(nanoseconds: wait * 1_000_000)
                        guard !Task.isCancelled else { return }
                        withAnimation { proxy.scrollTo(field, anchor: .center) }
                    }
                }
            }
            .navigationTitle("Camera")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private var canConnect: Bool { source != .network || !address.trimmingCharacters(in: .whitespaces).isEmpty }

    private var statusRow: some View {
        let (text, color): (String, Color) = {
            switch feed.state {
            case .off: return ("Off", .secondary)
            case .connecting: return ("Connecting…", GCSAccent.amber)
            case .live: return ("Live", GCSAccent.green)
            case .problem(let t): return (t, GCSAccent.red)
            }
        }()
        return HStack(spacing: 16) {
            Text("Status")
            Text(text).foregroundColor(color)
                .accessibilityIdentifier("camera.status")
            Spacer()
            Button("Connect") { connect() }
                .buttonStyle(.borderedProminent)
                .disabled(!canConnect)
                .accessibilityIdentifier("camera.connect")
        }
    }
}

/// Streams the vehicle announces over MAVLink. Its own view: it follows the vehicle, and the rest of the sheet must not (BUG-040).
/// Nothing connects by itself; the address comes from the radio link, so the pilot sees it and taps it.
private struct AnnouncedCameras: View {
    @EnvironmentObject private var vehicle: VehicleModel
    @EnvironmentObject private var commands: CommandCenter
    @Binding var count: Int
    let use: (AnnouncedVideo.Place) -> Void

    var body: some View {
        Section {
            ForEach(vehicle.announcedVideos) { video in
                Button { use(video.place) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(video.name)
                        Text(detail(video.place)).font(.caption).foregroundColor(.secondary)
                    }
                }
                .disabled(!usable(video.place))
                .accessibilityIdentifier("camera.announced")
            }
            Button(vehicle.announcedVideos.isEmpty ? "Ask the vehicle for its camera" : "Ask again") { commands.requestVideoStreams() }
                .disabled(!vehicle.heartbeatAlive)
                .accessibilityIdentifier("camera.ask")
        } header: {
            Text("From the vehicle")
        } footer: {
            if vehicle.announcedVideos.isEmpty { Text("Works when the autopilot or the camera announces its video over MAVLink.") }
        }
        .onChange(of: vehicle.announcedVideos.count) { count = $0 }
        .onAppear { if vehicle.heartbeatAlive, vehicle.announcedVideos.isEmpty { commands.requestVideoStreams() } }
    }

    private func usable(_ place: AnnouncedVideo.Place) -> Bool { if case .unsupported = place { return false } else { return true } }

    private func detail(_ place: AnnouncedVideo.Place) -> String {
        switch place {
        case .address(let a): return a
        case .udpPort(let p): return "UDP port \(p)"
        case .unsupported(let why): return why
        }
    }
}
