// Camera feed: the three kinds of source. Each session is used once: `start`, `stop`, then thrown away.
// Protocol work (RTSP, RTP, MJPEG) is in MAVLinkKit/VideoStream.swift, where it is unit-tested.

import AVFoundation
import Foundation
import MAVLinkKit
import Network

/// What a session has achieved so far. Written on the session's queue, read by `CameraFeed` on the main thread.
final class VideoReport {
    struct Snapshot {
        var lastPicture: DispatchTime?
        /// The last picture that came too late to be shown as live.
        var lastLate: DispatchTime?
        var problem: String?
        /// Trying again can't help (wrong password, no permission): wait until the pilot changes something.
        var isFinal = false
    }

    private let lock = NSLock()
    private var value = Snapshot()

    var snapshot: Snapshot { lock.lock(); defer { lock.unlock() }; return value }

    func picture() { lock.lock(); value.lastPicture = .now(); lock.unlock() }

    /// Shows an RTP picture and counts it, unless it is old: then the drawn horizon has to come back.
    func show(_ unit: VideoAccessUnit, _ renderer: VideoRenderer, _ ticket: Int, _ meter: inout VideoDelayMeter) {
        let late = meter.delay(stamp: unit.timestamp, arrival: Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000)
        let shown = renderer.show(unit, ticket: ticket)
        if late > CameraFeed.staleAfter {
            lock.lock(); value.lastLate = .now(); lock.unlock()
        } else if shown {
            picture()
        }
    }

    func fail(_ text: String, final: Bool = false) {
        lock.lock()
        if value.problem == nil { value.problem = text; value.isFinal = final } // the first problem is the cause
        lock.unlock()
    }
}

protocol VideoSession: AnyObject {
    var report: VideoReport { get }
    /// Said when everything is set up but no picture comes.
    var silentText: String { get }
    /// True for a source that waits for the camera: starting again would not help and could miss the start of the stream.
    var waitsForCamera: Bool { get }
    func start()
    func stop()
}

extension VideoSession {
    var silentText: String { "Connected, but no picture arrives." }
    var waitsForCamera: Bool { false }
}

// MARK: - RTSP (H.264 / H.265)

final class RTSPVideoSession: VideoSession {
    let report = VideoReport()
    private let queue = DispatchQueue(label: "video.rtsp", qos: .userInitiated)
    private let renderer: VideoRenderer
    private var client: RTSPClient
    private var ticket = 0
    private var delay = VideoDelayMeter()
    private var connection: NWConnection?
    private var keepAlive: DispatchSourceTimer?

    init(client: RTSPClient, renderer: VideoRenderer) {
        self.client = client
        self.renderer = renderer
    }

    func start() { queue.async { self.open() } }

    func stop() {
        queue.async {
            // Lets the camera free its slot; many allow only one or two viewers.
            if let bye = self.client.teardown(), let c = self.connection {
                c.send(content: bye, completion: .contentProcessed { _ in c.cancel() })
                // On a network that is gone the goodbye never leaves, and neither would the connection.
                self.queue.asyncAfter(deadline: .now() + 1) { c.forceCancel() }
            } else {
                self.connection?.cancel()
            }
            self.connection = nil
            self.keepAlive?.cancel()
            self.keepAlive = nil
        }
    }

    private func show(_ unit: VideoAccessUnit) { report.show(unit, renderer, ticket, &delay) }

    private func open() {
        ticket = renderer.begin()
        guard let port = NWEndpoint.Port(rawValue: client.port) else { return report.fail("The port in the address is not valid.", final: true) }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 6
        let c = NWConnection(host: NWEndpoint.Host(client.host), port: port, using: NWParameters(tls: nil, tcp: tcp))
        connection = c
        let place = "\(client.host):\(client.port)"
        c.stateUpdateHandler = { [weak self, weak c] state in
            guard let self, let c, self.connection === c else { return }
            switch state {
            case .ready:
                c.send(content: self.client.start(), completion: .contentProcessed { _ in })
                self.receive(c)
            case .waiting, .failed:
                self.report.fail("No answer from \(place). Check the address, the Wi-Fi, and that Settings › Possum Pilot allows Local Network.")
            default: break
            }
        }
        c.start(queue: queue)

        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 20, repeating: 20)
        t.setEventHandler { [weak self] in
            guard let self, let data = self.client.keepAlive() else { return }
            self.connection?.send(content: data, completion: .contentProcessed { _ in })
        }
        t.resume()
        keepAlive = t
    }

    private func receive(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, done, error in
            guard let self, self.connection === c else { return }
            if let data, !data.isEmpty {
                for event in self.client.receive(data) {
                    switch event {
                    case .send(let reply): c.send(content: reply, completion: .contentProcessed { _ in })
                    case .playing: break
                    case .picture(let unit): self.show(unit)
                    case .failed(let text):
                        self.report.fail(text, final: text.contains("password"))
                        return
                    }
                }
            }
            if done || error != nil { return self.report.fail("The camera closed the connection.") }
            self.receive(c)
        }
    }
}

// MARK: - RTP over UDP (the camera or video link sends to this iPad)

final class UDPVideoSession: VideoSession {
    let report = VideoReport()
    let waitsForCamera = true
    let silentText: String
    private let queue = DispatchQueue(label: "video.udp", qos: .userInitiated)
    private let renderer: VideoRenderer
    private let port: UInt16
    private var listener: NWListener?
    private var sender: NWConnection?
    private var rtp = RTPAutoDepacketizer()
    private var ticket = 0
    private var delay = VideoDelayMeter()

    init(port: UInt16, renderer: VideoRenderer) {
        self.port = port
        self.renderer = renderer
        silentText = "Waiting for video on port \(port). Set the camera or video link to send to \(WiFiAddress.current ?? "this iPad's IP address")."
    }

    func start() {
        queue.async {
            self.ticket = self.renderer.begin()
            let parameters = NWParameters.udp // no address reuse: a port that telemetry has open must stay telemetry's
            guard let p = NWEndpoint.Port(rawValue: self.port), let l = try? NWListener(using: parameters, on: p) else {
                return self.report.fail("Port \(self.port) can't be opened.")
            }
            self.listener = l
            l.stateUpdateHandler = { [weak self] state in
                if case .failed = state, let self { self.report.fail("Port \(self.port) can't be opened. Is another app using it?") }
            }
            l.newConnectionHandler = { [weak self] c in
                guard let self else { return c.cancel() }
                self.sender?.cancel() // the camera started again from another port
                self.sender = c
                self.rtp = RTPAutoDepacketizer()
                self.delay = VideoDelayMeter()
                c.start(queue: self.queue)
                self.receive(c)
            }
            l.start(queue: self.queue)
        }
    }

    func stop() {
        queue.async {
            self.listener?.cancel()
            self.listener = nil
            self.sender?.cancel()
            self.sender = nil
        }
    }

    private func show(_ unit: VideoAccessUnit) { report.show(unit, renderer, ticket, &delay) }

    private func receive(_ c: NWConnection) {
        c.receiveMessage { [weak self] data, _, _, error in
            guard let self, self.sender === c else { return }
            if let data {
                self.rtp.push(data).forEach(self.show)
            }
            if error == nil { self.receive(c) }
        }
    }
}

/// This iPad's address on the Wi-Fi, to type into a camera.
enum WiFiAddress {
    static var current: String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var next = list
        while let entry = next {
            next = entry.pointee.ifa_next
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  String(cString: entry.pointee.ifa_name) == "en0" else { continue }
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 {
                return String(cString: text)
            }
        }
        return nil
    }
}

// MARK: - MJPEG over HTTP

final class MJPEGVideoSession: NSObject, VideoSession, URLSessionDataDelegate {
    let report = VideoReport()
    private let url: URL
    private let credential: URLCredential?
    private let renderer: VideoRenderer
    private let queue = OperationQueue()
    private var parser = MJPEGParser()
    private var ticket = 0
    private var session: URLSession?

    /// `url` without credentials.
    init(url: URL, user: String, password: String, renderer: VideoRenderer) {
        self.url = url
        self.renderer = renderer
        credential = user.isEmpty ? nil : URLCredential(user: user, password: password, persistence: .forSession)
        super.init()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
    }

    func start() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 7 * 24 * 3600 // the "download" lasts as long as the flight
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpAdditionalHeaders = ["User-Agent": "PossumPilot"]
        let s = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
        session = s
        queue.addOperation { self.ticket = self.renderer.begin() }
        s.dataTask(with: url).resume()
    }

    func stop() {
        session?.invalidateAndCancel() // also ends the session's hold on this object
        session = nil
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 200 // the parts of a stream have no status of their own
        switch code {
        case 200..<300: completionHandler(.allow)
        case 401, 403:
            report.fail(credential == nil ? "The camera needs a user name and password." : "The camera refused the user name or password.", final: true)
            completionHandler(.cancel)
        default:
            report.fail(code == 404 ? "The camera answered 404 (stream not found). Check the address." : "The camera answered with error \(code).")
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        // Only the newest picture counts when several arrive together.
        if let newest = parser.push(data).last, renderer.show(jpeg: newest, ticket: ticket) { report.picture() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let method = challenge.protectionSpace.authenticationMethod
        guard method == NSURLAuthenticationMethodHTTPBasic || method == NSURLAuthenticationMethodHTTPDigest else {
            return completionHandler(.performDefaultHandling, nil)
        }
        // Only for the camera that was typed in, never for a host it redirects to.
        let space = challenge.protectionSpace
        let own = space.host.lowercased() == url.host?.lowercased() && space.port == url.port ?? (url.scheme == "https" ? 443 : 80)
        if let credential, own, challenge.previousFailureCount == 0 {
            completionHandler(.useCredential, credential)
        } else {
            completionHandler(.performDefaultHandling, nil) // ends in the 401 above
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard (error as? URLError)?.code != .cancelled else { return }
        if (error as? URLError)?.code == .appTransportSecurityRequiresSecureConnection {
            report.fail("iPadOS allows http:// only for cameras on the local network. Use https:// for this one.", final: true)
        } else {
            report.fail(error == nil ? "The camera closed the connection." : "No answer from \(url.host ?? "the camera"). Check the address and the Wi-Fi.")
        }
    }
}

// MARK: - USB video receiver (UVC), iPadOS 17 and later

@available(iOS 17.0, macCatalyst 17.0, *)
final class USBVideoSession: NSObject, VideoSession, AVCaptureVideoDataOutputSampleBufferDelegate {
    let report = VideoReport()
    private let queue = DispatchQueue(label: "video.usb", qos: .userInitiated)
    private let renderer: VideoRenderer
    private let capture = AVCaptureSession()
    private var stopped = false // queue only
    private var ticket = 0

    init(renderer: VideoRenderer) { self.renderer = renderer }

    func start() {
        AVCaptureDevice.requestAccess(for: .video) { granted in
            self.queue.async {
                guard !self.stopped else { return }
                granted ? self.open() : self.report.fail("Allow the camera for Possum Pilot in Settings to use a USB receiver.", final: true)
            }
        }
    }

    func stop() {
        queue.async {
            self.stopped = true
            if self.capture.isRunning { self.capture.stopRunning() }
        }
    }

    private func open() {
        ticket = renderer.begin()
        // Only plugged-in devices: the iPad's own cameras are never opened.
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified)
        guard let device = found.devices.first else { return report.fail("No USB video receiver found. Plug it into the iPad.") }
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        guard let input = try? AVCaptureDeviceInput(device: device), capture.canAddInput(input), capture.canAddOutput(output) else {
            return report.fail("\(device.localizedName) can't be opened.")
        }
        capture.addInput(input)
        capture.addOutput(output)
        capture.startRunning()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !stopped else { return }
        if renderer.show(sampleBuffer, ticket: ticket) { report.picture() }
    }
}
