// Camera feed behind the horizon (Fly screen). `CameraFeed` keeps the settings, runs one `VideoSession` while the flight display
// is on screen, reconnects, and says whether the picture is live.
//
// Safety rule: a picture older than `staleAfter` is not shown. The flight display then goes back to the drawn horizon, so a frozen
// picture can never be taken for the live view.
//
// It publishes only when the state changes, never per picture (BUG-037).

import Foundation
import MAVLinkKit
import Security
import UIKit

enum CameraSource: String, CaseIterable, Identifiable {
    case network, udp, usb
    var id: String { rawValue }
    var title: String {
        switch self {
        case .network: return "Address"
        case .udp: return "UDP"
        case .usb: return "USB receiver"
        }
    }
    static var usbSupported: Bool { if #available(iOS 17.0, macCatalyst 17.0, *) { return true } else { return false } }
}

enum CameraState: Equatable {
    case off, connecting, live
    case problem(String)
}

final class CameraFeed: ObservableObject {
    static let shared = CameraFeed()

    static let staleAfter: Double = 2
    private static let restartAfter: Double = 8

    private enum Key { static let on = "camera.on", source = "camera.source", address = "camera.address", user = "camera.user",
                              port = "camera.port" }

    @Published private(set) var state = CameraState.off
    @Published private(set) var isOn: Bool
    @Published private(set) var source: CameraSource
    @Published private(set) var address: String
    @Published private(set) var user: String
    /// Port on which the iPad waits for UDP video.
    @Published private(set) var port: Int
    private(set) var password: String

    let renderer = VideoRenderer()

    private var session: VideoSession?
    private var sessionStart = DispatchTime.now()
    private var retryAt: DispatchTime?
    private var visible = false
    private var inBackground = false
    private var timer: Timer?

    private init() {
        let d = UserDefaults.standard
        isOn = d.bool(forKey: Key.on)
        source = CameraSource(rawValue: d.string(forKey: Key.source) ?? "") ?? .network
        address = d.string(forKey: Key.address) ?? ""
        user = d.string(forKey: Key.user) ?? ""
        password = CameraPassword.load()
        port = d.object(forKey: Key.port) == nil ? 5600 : d.integer(forKey: Key.port) // 5600: what video links and QGC use
        let c = NotificationCenter.default
        c.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.inBackground = true
            self?.update()
        }
        c.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.inBackground = false
            self?.update()
        }
    }

    // MARK: Settings

    func setOn(_ on: Bool) {
        isOn = on
        UserDefaults.standard.set(on, forKey: Key.on)
        restart()
    }

    /// Applies what the pilot typed. A user name and password inside the address are moved to their own fields.
    func apply(source: CameraSource, address: String, user: String, password: String, port: Int) {
        var (address, user, password) = (address.trimmingCharacters(in: .whitespacesAndNewlines), user, password)
        if !address.isEmpty, !address.contains("://") { address = "rtsp://" + address }
        let typed = CameraAddress.split(address)
        address = typed.address
        // Another host, and the saved password was left as it was: it belongs to the other camera.
        if source == .network, !self.address.isEmpty, password == self.password,
           CameraAddress.host(address) != CameraAddress.host(self.address) {
            password = ""
            if user == self.user { user = "" }
        }
        if let u = typed.user { (user, password) = (u, typed.password ?? password) }
        (self.source, self.address, self.user, self.password) = (source, address, user, password)
        self.port = port
        let d = UserDefaults.standard
        d.set(source.rawValue, forKey: Key.source)
        d.set(address, forKey: Key.address)
        d.set(user, forKey: Key.user)
        d.set(port, forKey: Key.port)
        CameraPassword.save(password)
        setOn(true)
    }

    // MARK: Running

    /// The flight display came on screen or left it. Nothing is received while nobody can see it.
    func setVisible(_ v: Bool) {
        visible = v
        update()
    }

    private var shouldRun: Bool { isOn && visible && !inBackground }

    private func restart() {
        close()
        update()
    }

    private func update() {
        guard shouldRun else {
            close()
            return
        }
        guard timer == nil else { return }
        open()
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.check() }
        RunLoop.main.add(t, forMode: .common) // also while the map is being dragged
        timer = t
    }

    private func close() {
        timer?.invalidate()
        timer = nil
        retryAt = nil
        session?.stop()
        session = nil
        set(.off)
    }

    private func open() {
        session?.stop()
        session = nil
        retryAt = nil
        sessionStart = .now()
        switch makeSession() {
        case .success(let s):
            session = s
            if case .problem = state {} else { set(.connecting) } // keep the reason on screen while trying again
            s.start()
        case .failure(let e):
            set(.problem(e.text))
        }
    }

    private struct Refusal: Error { let text: String }

    private func makeSession() -> Result<VideoSession, Refusal> {
        if source == .usb {
            if #available(iOS 17.0, macCatalyst 17.0, *) { return .success(USBVideoSession(renderer: renderer)) }
            return .failure(Refusal(text: "USB receivers need iPadOS 17 or later."))
        }
        if source == .udp {
            guard let p = UInt16(exactly: port), p >= 1024 else { return .failure(Refusal(text: "The port must be between 1024 and 65535.")) }
            // Sharing a port would take telemetry away from the vehicle link.
            let taken = ["link.port", "link.localPort", "link.4g.port"].map { UserDefaults.standard.integer(forKey: $0) }
            guard !(14540...14560).contains(port), !taken.contains(port) else {
                return .failure(Refusal(text: "Port \(port) is used for telemetry. Choose another one; 5600 is usual."))
            }
            return .success(UDPVideoSession(port: p, renderer: renderer))
        }
        guard !address.isEmpty else { return .failure(Refusal(text: "Enter the camera's address.")) }
        let bad = Refusal(text: "This is not a camera address. Use rtsp://… or http://…")
        guard var parts = URLComponents(string: address), parts.host?.isEmpty == false else { return .failure(bad) }
        switch parts.scheme?.lowercased() {
        case "rtsp":
            if !user.isEmpty {
                parts.user = user
                parts.password = password
            }
            guard let text = parts.string, let client = RTSPClient(url: text) else { return .failure(bad) }
            return .success(RTSPVideoSession(client: client, renderer: renderer))
        case "http", "https":
            guard let url = parts.url else { return .failure(bad) }
            return .success(MJPEGVideoSession(url: url, user: user, password: password, renderer: renderer))
        default:
            return .failure(bad)
        }
    }

    private static func seconds(since t: DispatchTime) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds &- t.uptimeNanoseconds) / 1_000_000_000
    }

    private func check() {
        if let retryAt {
            if DispatchTime.now() >= retryAt { open() }
            return
        }
        guard let session else { return }
        let r = session.report.snapshot
        if let text = r.problem {
            set(.problem(text))
            session.stop()
            self.session = nil
            if !r.isFinal { retryAt = .now() + 3 }
            return
        }
        if renderer.cannotDecode {
            set(.problem("This iPad can't decode the camera's video. Try H.264 with a lower resolution."))
            session.stop()
            self.session = nil
            retryAt = .now() + 30
            return
        }
        let age = Self.seconds(since: r.lastPicture ?? sessionStart)
        if let late = r.lastLate, Self.seconds(since: late) < Self.staleAfter, age >= Self.staleAfter / 2 {
            set(.problem("The video arrives too late. The connection is too slow: lower the camera's bitrate."))
            if age > 6, !session.waitsForCamera { open() } // a new connection drops what has piled up
            return
        }
        if r.lastPicture != nil, age < Self.staleAfter, renderer.layer.status != .failed {
            set(.live)
        } else if session.waitsForCamera {
            if age > Self.staleAfter { set(.problem(r.lastPicture == nil ? session.silentText : "The picture stopped.")) }
        } else if age > Self.restartAfter {
            set(.problem(r.lastPicture == nil ? session.silentText : "The picture stopped."))
            open()
        } else if r.lastPicture != nil {
            set(.problem("The picture stopped."))
        }
    }

    private func set(_ s: CameraState) { if s != state { state = s } }
}

/// The camera's password, in the Keychain of this iPad.
private enum CameraPassword {
    static func load() -> String { SecretStore.load(service: "camera", account: "password") }
    static func save(_ s: String) { SecretStore.save(s, service: "camera", account: "password") }
}
