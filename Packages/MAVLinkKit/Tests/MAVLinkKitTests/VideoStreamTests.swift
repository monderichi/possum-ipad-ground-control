import XCTest
@testable import MAVLinkKit

final class VideoStreamTests: XCTestCase {
    private let sps = Data([0x67, 0x42, 0x00, 0x1F])
    private let pps = Data([0x68, 0xCE, 0x3C, 0x80])
    private let idr = Data([0x65, 0x88, 0x11, 0x22, 0x33, 0x44])
    private let p = Data([0x41, 0x9A, 0x55])

    private func rtp(_ seq: UInt16, _ ts: UInt32, _ payload: Data, marker: Bool = true, ssrc: UInt8 = 1) -> Data {
        var d = Data([0x80, marker ? 0xE0 : 0x60, UInt8(seq >> 8), UInt8(seq & 0xFF)])
        d.append(contentsOf: [UInt8(ts >> 24), UInt8((ts >> 16) & 0xFF), UInt8((ts >> 8) & 0xFF), UInt8(ts & 0xFF)])
        d.append(contentsOf: [0, 0, 0, ssrc])
        d.append(payload)
        return d
    }

    private func stap(_ nals: [Data]) -> Data {
        var d = Data([0x18])
        for n in nals {
            d.append(contentsOf: [UInt8(n.count >> 8), UInt8(n.count & 0xFF)])
            d.append(n)
        }
        return d
    }

    func testH264StapFuAndParameterSets() throws {
        var r = RTPDepacketizer(codec: .h264)
        XCTAssertTrue(r.push(rtp(1, 100, stap([sps, pps]), marker: false)).isEmpty)
        XCTAssertTrue(r.push(rtp(2, 100, Data([0x7C, 0x85, 0x88, 0x11]), marker: false)).isEmpty)
        let out = r.push(rtp(3, 100, Data([0x7C, 0x45, 0x22, 0x33, 0x44])))
        let u = try XCTUnwrap(out.first)
        XCTAssertEqual(u.nalUnits, [idr])
        XCTAssertEqual(u.parameterSets, [sps, pps])
        XCTAssertTrue(u.isKeyframe)
        XCTAssertEqual(u.timestamp, 100)
        // A timestamp change ends a picture that has no marker.
        XCTAssertTrue(r.push(rtp(4, 200, p, marker: false)).isEmpty)
        let next = r.push(rtp(5, 300, p))
        XCTAssertEqual(next.map { $0.timestamp }, [200, 300])
    }

    func testHeaderExtensionCsrcPaddingAndSlices() throws {
        var r = RTPDepacketizer(codec: .h264, parameterSets: [sps, pps])
        var d = Data([0xB1, 0xE0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1])   // V2, padding, extension, 1 CSRC
        d.append(contentsOf: [9, 9, 9, 9, 0xBE, 0xDE, 0, 1, 1, 2, 3, 4])
        d.append(idr)
        d.append(contentsOf: [0, 0, 3])
        var wrapped = Data([0xAA])
        wrapped.append(d)
        let u = try XCTUnwrap(r.push(wrapped.dropFirst()).first)
        XCTAssertEqual(u.nalUnits, [idr])
        var bad = rtp(2, 2, p)
        bad[0] = 0x40
        XCTAssertTrue(r.push(bad).isEmpty)
    }

    func testLossDropsUntilNextKeyframeAndDuplicatesAreIgnored() {
        var r = RTPDepacketizer(codec: .h264, parameterSets: [sps, pps])
        XCTAssertTrue(r.push(rtp(9, 1, p)).isEmpty)                 // no keyframe yet
        XCTAssertEqual(r.push(rtp(10, 2, idr)).count, 1)
        XCTAssertTrue(r.push(rtp(10, 2, idr)).isEmpty)              // duplicate
        XCTAssertTrue(r.push(rtp(8, 1, p)).isEmpty)                 // late
        XCTAssertTrue(r.push(rtp(13, 5, p)).isEmpty)                // 11 and 12 lost
        XCTAssertEqual(r.lostPackets, 2)
        XCTAssertTrue(r.push(rtp(14, 6, p)).isEmpty)
        XCTAssertEqual(r.push(rtp(15, 7, idr)).count, 1)
        XCTAssertEqual(r.push(rtp(16, 8, p)).count, 1)
    }

    func testSequenceWrapAndNewSource() {
        var r = RTPDepacketizer(codec: .h264, parameterSets: [sps, pps])
        XCTAssertEqual(r.push(rtp(65535, 1, idr)).count, 1)
        XCTAssertEqual(r.push(rtp(0, 2, p)).count, 1)
        XCTAssertEqual(r.lostPackets, 0)
        XCTAssertTrue(r.push(rtp(1, 3, p, ssrc: 2)).isEmpty)        // reset: wants a keyframe
        XCTAssertEqual(r.push(rtp(2, 4, idr, ssrc: 2)).count, 1)
    }

    func testIntraSliceAfterSPSIsAKeyframe() {
        let intra = Data([0x41, 0x88, 0x10])
        var r = RTPDepacketizer(codec: .h264, parameterSets: [sps, pps])
        XCTAssertTrue(r.push(rtp(1, 1, intra)).isEmpty)
        XCTAssertTrue(r.push(rtp(2, 2, sps)).isEmpty)
        XCTAssertEqual(r.push(rtp(3, 2, intra)).first?.isKeyframe, true)
    }

    func testTooManyNALsDropsThePicture() {
        var r = RTPDepacketizer(codec: .h264, parameterSets: [sps, pps])
        XCTAssertTrue(r.push(rtp(1, 1, stap(Array(repeating: idr, count: 1025)))).isEmpty)
        XCTAssertTrue(r.push(rtp(2, 2, p)).isEmpty)
        XCTAssertEqual(r.push(rtp(3, 3, idr)).count, 1)
    }

    func testHEVCAggregationAndFragments() throws {
        let vps = Data([0x40, 0x01, 0x0C]), s = Data([0x42, 0x01, 0x01]), q = Data([0x44, 0x01, 0xC1])
        var ap = Data([0x60, 0x01])
        for n in [vps, s, q] {
            ap.append(contentsOf: [0, UInt8(n.count)])
            ap.append(n)
        }
        var r = RTPDepacketizer(codec: .hevc)
        XCTAssertTrue(r.push(rtp(1, 1, ap, marker: false)).isEmpty)
        XCTAssertTrue(r.push(rtp(2, 1, Data([0x62, 0x01, 0x93, 0x80, 0x01]), marker: false)).isEmpty)
        let u = try XCTUnwrap(r.push(rtp(3, 1, Data([0x62, 0x01, 0x53, 0x02]))).first)
        XCTAssertEqual(u.nalUnits, [Data([0x26, 0x01, 0x80, 0x01, 0x02])])
        XCTAssertEqual(u.parameterSets, [vps, s, q])
        XCTAssertTrue(u.isKeyframe)
        XCTAssertEqual(r.push(rtp(4, 2, Data([0x02, 0x01, 0x80]))).first?.isKeyframe, false)
    }

    func testLengthPrefixed() {
        XCTAssertEqual(VideoFraming.lengthPrefixed([Data([1, 2]), Data([3])]), Data([0, 0, 0, 2, 1, 2, 0, 0, 0, 1, 3]))
    }

    // MARK: RTSP

    private func text(_ events: [RTSPEvent]) -> String {
        events.compactMap { e -> String? in
            if case .send(let d) = e { return String(decoding: d, as: UTF8.self) }
            return nil
        }.joined()
    }

    private func reply(_ cseq: Int, _ headers: [String] = [], body: String = "", status: String = "200 OK") -> Data {
        var lines = ["RTSP/1.0 \(status)", "CSeq: \(cseq)"] + headers
        if !body.isEmpty { lines.append("Content-Length: \(body.utf8.count)") }
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n" + body).utf8)
    }

    private func frame(_ channel: UInt8, _ packet: Data) -> Data {
        var d = Data([0x24, channel, UInt8(packet.count >> 8), UInt8(packet.count & 0xFF)])
        d.append(packet)
        return d
    }

    private func trickle(_ c: inout RTSPClient, _ data: Data) -> [RTSPEvent] {
        var events: [RTSPEvent] = []
        for byte in data { events += c.receive(Data([byte])) }
        return events
    }

    private var sdp: String {
        ["v=0", "s=cam", "a=control:*", "m=audio 0 RTP/AVP 0", "a=control:audio", "m=video 0 RTP/AVP 96",
         "a=rtpmap:96 H264/90000",
         "a=fmtp:96 packetization-mode=1; sprop-parameter-sets=\(sps.base64EncodedString()),\(pps.base64EncodedString())",
         "a=control:trackID=1"].joined(separator: "\r\n") + "\r\n"
    }

    func testFullDialogueOneByteAtATime() throws {
        var c = try XCTUnwrap(RTSPClient(url: "rtsp://10.0.0.5/live"))
        XCTAssertEqual(c.host, "10.0.0.5")
        XCTAssertEqual(c.port, 554)
        XCTAssertNil(c.keepAlive())
        let options = String(decoding: c.start(), as: UTF8.self)
        XCTAssertTrue(options.hasPrefix("OPTIONS rtsp://10.0.0.5/live RTSP/1.0\r\n"))
        XCTAssertTrue(options.contains("User-Agent: PossumPilot"))
        var e = trickle(&c, reply(1, ["Public: OPTIONS, DESCRIBE, GET_PARAMETER"]))
        XCTAssertTrue(text(e).hasPrefix("DESCRIBE "))
        e = trickle(&c, reply(2, ["Content-Base: rtsp://10.0.0.5/live/"], body: sdp))
        XCTAssertTrue(text(e).hasPrefix("SETUP rtsp://10.0.0.5/live/trackID=1 "))
        XCTAssertTrue(text(e).contains("RTP/AVP/TCP;unicast;interleaved=0-1"))
        e = trickle(&c, reply(3, ["Session: abc123;timeout=60", "Transport: RTP/AVP/TCP;interleaved=2-3"]))
        XCTAssertTrue(text(e).hasPrefix("PLAY rtsp://10.0.0.5/live/ "))
        XCTAssertTrue(text(e).contains("Session: abc123\r\n"))
        var stream = reply(4)
        stream.append(frame(0, rtp(1, 1, idr)))                    // wrong channel
        stream.append(frame(2, rtp(1, 2, idr)))
        stream.append(Data("GET_PARAMETER * RTSP/1.0\r\nCSeq: 77\r\n\r\n".utf8))
        stream.append(frame(2, rtp(2, 3, p)))
        e = trickle(&c, stream)
        XCTAssertEqual(e.first, .playing(.h264))
        let stamps = e.compactMap { x -> UInt32? in
            if case .picture(let u) = x { return u.timestamp }
            return nil
        }
        XCTAssertEqual(stamps, [2, 3])
        XCTAssertEqual(text(e), "RTSP/1.0 200 OK\r\nCSeq: 77\r\n\r\n")
        let alive = try XCTUnwrap(c.keepAlive())
        XCTAssertTrue(String(decoding: alive, as: UTF8.self).hasPrefix("GET_PARAMETER "))
        let bye = try XCTUnwrap(c.teardown())
        XCTAssertTrue(String(decoding: bye, as: UTF8.self).hasPrefix("TEARDOWN "))
        XCTAssertNil(c.keepAlive())
    }

    func testErrorsAndIgnoringAfterFailure() throws {
        var c = try XCTUnwrap(RTSPClient(url: "rtsp://cam:8554/x"))
        XCTAssertEqual(c.port, 8554)
        _ = c.start()
        _ = c.receive(reply(1))
        XCTAssertTrue(c.receive(reply(99, status: "404 Not Found")).isEmpty)   // wrong CSeq
        XCTAssertEqual(c.receive(reply(2, status: "404 Not Found")),
                       [.failed("The camera answered 404 (stream not found). Check the address.")])
        XCTAssertTrue(c.receive(reply(2)).isEmpty)

        var d = try XCTUnwrap(RTSPClient(url: "rtsp://cam/x"))
        _ = d.start()
        XCTAssertEqual(d.receive(reply(1, ["WWW-Authenticate: Basic realm=\"c\""], status: "401 Unauthorized")),
                       [.failed("The camera needs a user name and password.")])

        var f = try XCTUnwrap(RTSPClient(url: "rtsp://cam/x"))
        _ = f.start()
        _ = f.receive(reply(1))
        XCTAssertEqual(f.receive(reply(2, body: "v=0\r\nm=video 0 RTP/AVP 26\r\n")),
                       [.failed("The camera offers no H.264 or H.265 video.")])

        var g = try XCTUnwrap(RTSPClient(url: "rtsp://cam/x"))
        _ = g.start()
        XCTAssertEqual(g.receive(Data(repeating: 0x41, count: 70_000)).count, 1)
    }

    func testBadURLs() {
        XCTAssertNil(RTSPClient(url: "http://cam/x"))
        XCTAssertNil(RTSPClient(url: "rtsp://"))
        XCTAssertNil(RTSPClient(url: "rtsp://cam:99999/x"))
        XCTAssertNil(RTSPClient(url: "rtsp://ca m/x"))
    }

    func testSignInOnceThenFail() throws {
        var c = try XCTUnwrap(RTSPClient(url: "rtsp://admin:s3cret@cam/x"))
        let first = String(decoding: c.start(), as: UTF8.self)
        XCTAssertFalse(first.contains("admin"))
        let ask = ["WWW-Authenticate: Digest realm=\"r, 1\", nonce=\"n\", qop=\"auth\""]
        let answer = text(c.receive(reply(1, ask, status: "401 Unauthorized")))
        XCTAssertTrue(answer.contains("Authorization: Digest username=\"admin\", realm=\"r, 1\""))
        XCTAssertTrue(answer.contains("nc=00000001"))
        XCTAssertFalse(answer.contains("s3cret"))
        let again = c.receive(reply(2, ask, status: "401 Unauthorized"))
        XCTAssertEqual(again, [.failed("The camera did not accept the user name or password.")])

        var b = try XCTUnwrap(RTSPClient(url: "rtsp://a:b@cam/x"))
        _ = b.start()
        let basic = text(b.receive(reply(1, ["WWW-Authenticate: Basic realm=\"c\""], status: "401 Unauthorized")))
        XCTAssertTrue(basic.contains("Authorization: Basic YTpi\r\n"))
    }

    func testMD5AndDigestVectors() {
        XCTAssertEqual(RTSPDigest.md5(""), "d41d8cd98f00b204e9800998ecf8427e")
        XCTAssertEqual(RTSPDigest.md5("abc"), "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(RTSPDigest.md5("message digest"), "f96b697d7cb7938d525a2f31aaf161d0")
        XCTAssertEqual(RTSPDigest.md5(String(repeating: "1234567890", count: 8)), "57edf4a22be3c955ac49da2e2107b67a")
        let nonce = "dcd98b7102dd2f0e8b11d0f600bfb0c093"
        XCTAssertEqual(RTSPDigest.response(user: "Mufasa", password: "Circle Of Life", realm: "testrealm@host.com",
                                           nonce: nonce, method: "GET", uri: "/dir/index.html",
                                           qop: "auth", nc: "00000001", cnonce: "0a4f113b"),
                       "6629fae49393a05397450978507c4ef1")
        XCTAssertEqual(RTSPDigest.response(user: "Mufasa", password: "Circle Of Life", realm: "testrealm@host.com",
                                           nonce: nonce, method: "GET", uri: "/dir/index.html",
                                           qop: nil, nc: "", cnonce: ""),
                       "670fd8c2df070c60b045671b8b24ff02")
    }

    func testControlURLResolution() {
        let base = "rtsp://h:554/a/b"
        XCTAssertEqual(RTSPClient.resolve("*", base: base), base)
        XCTAssertEqual(RTSPClient.resolve(nil, base: base), base)
        XCTAssertEqual(RTSPClient.resolve("t1", base: base), "rtsp://h:554/a/b/t1")
        XCTAssertEqual(RTSPClient.resolve("t1", base: base + "/"), "rtsp://h:554/a/b/t1")
        XCTAssertEqual(RTSPClient.resolve("/z", base: base), "rtsp://h:554/z")
        XCTAssertEqual(RTSPClient.resolve("rtsp://u:p@other/t", base: base), "rtsp://other/t")
    }

    // MARK: MJPEG

    // An APP1 segment holding a whole thumbnail, then a scan with a stuffed FF and a restart marker.
    private let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE1, 0x00, 0x08, 0xFF, 0xD8, 0xFF, 0xD9, 0x00, 0x00,
                             0xFF, 0xDA, 0x00, 0x02, 0x12, 0xFF, 0x00, 0x34, 0xFF, 0xD0, 0x56, 0xFF, 0xD9])

    private func multipart(length: Bool) -> Data {
        var d = Data()
        for _ in 0..<2 {
            var head = "--frame\r\nContent-Type: image/jpeg\r\n"
            if length { head += "Content-Length: \(jpeg.count)\r\n" }
            d.append(Data((head + "\r\n").utf8))
            d.append(jpeg)
            d.append(Data("\r\n".utf8))
        }
        return d
    }

    func testMultipartWithAndWithoutLength() {
        for length in [true, false] {
            var whole = MJPEGParser()
            XCTAssertEqual(whole.push(multipart(length: length)), [jpeg, jpeg])
            var slow = MJPEGParser()
            var out: [Data] = []
            for byte in multipart(length: length) { out += slow.push(Data([byte])) }
            XCTAssertEqual(out, [jpeg, jpeg])
        }
    }

    func testOversizedImageIsDroppedThenResynchronises() {
        var m = MJPEGParser()
        var big = Data([0xFF, 0xD8, 0xFF, 0xDA, 0x00, 0x02])
        big.append(Data(repeating: 0x11, count: 8 * 1024 * 1024 + 10))
        XCTAssertTrue(m.push(big).isEmpty)
        XCTAssertEqual(m.push(jpeg), [jpeg])
    }

    // MARK: fuzz

    func testFuzzNeverTraps() throws {
        var seed: UInt64 = 0x5EED
        func random(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(n))
        }
        var samples: [Data] = [rtp(1, 1, stap([sps, pps])), rtp(2, 2, Data([0x7C, 0x85, 1, 2])),
                               rtp(3, 2, Data([0x62, 0x01, 0x93, 1])), rtp(4, 3, idr), jpeg, multipart(length: true)]
        samples += [reply(1), reply(2, body: sdp), reply(3, ["Session: 1"]), reply(4), frame(0, rtp(5, 4, idr))]
        samples.append(reply(1, ["WWW-Authenticate: Digest nonce=\"n\""], status: "401 Unauthorized"))
        var h264 = RTPDepacketizer(codec: .h264)
        var hevc = RTPDepacketizer(codec: .hevc)
        var mjpeg = MJPEGParser()
        var rtsp = try XCTUnwrap(RTSPClient(url: "rtsp://a:b@cam/x"))
        _ = rtsp.start()
        var count = 0
        for i in 0..<20000 {
            var d = samples[random(samples.count)]
            switch random(4) {
            case 0:
                d = Data((0..<random(64)).map { _ in UInt8(random(256)) })
            case 1:
                d = Data(d.prefix(random(d.count + 1)))
            default:
                for _ in 0..<(1 + random(3)) where !d.isEmpty {
                    d[d.startIndex + random(d.count)] = UInt8(random(256))
                }
            }
            count += h264.push(d).count + hevc.push(d).count + mjpeg.push(d).count
            count += rtsp.receive(d).count
            if i % 25 == 0 {
                rtsp = try XCTUnwrap(RTSPClient(url: "rtsp://a:b@cam/x"))
                _ = rtsp.start()
            }
        }
        XCTAssertGreaterThan(count, 0)
    }

    // MARK: announced streams, codec detection

    private func announced(_ type: UInt8, _ uri: String, _ name: String = "") -> AnnouncedVideo {
        func field(_ s: String, _ n: Int) -> [UInt8] { let b = Array(s.utf8.prefix(n)); return b + [UInt8](repeating: 0, count: n - b.count) }
        return AnnouncedVideo(MAV.VideoStreamInformation(resolutionH: 1280, resolutionV: 720, streamId: 1, count: 1, type: type,
                                                         name: field(name, 32), uri: field(uri, 160)), component: 100)
    }

    func testAnnouncedStreams() {
        XCTAssertEqual(announced(0, "rtsp://192.168.144.25:8554/main.264", "SIYI").place, .address("rtsp://192.168.144.25:8554/main.264"))
        XCTAssertEqual(announced(0, "rtsp://a/b", "SIYI").name, "SIYI 1280 \u{00D7} 720")
        XCTAssertEqual(announced(1, "5600").place, .udpPort(5600))
        XCTAssertEqual(announced(1, "udp://0.0.0.0:5600").place, .udpPort(5600))
        for bad in [announced(1, "99999"), announced(1, ""), announced(3, "5600"), announced(2, "tcp://1.2.3.4:5"), announced(200, "x")] {
            if case .unsupported = bad.place {} else { XCTFail("\(bad)") }
        }
    }

    func testCodecIsDetected() {
        func rtp(_ seq: UInt8, _ time: UInt8, _ nal: [UInt8], marker: Bool = false) -> Data {
            Data([0x80, marker ? 0xE0 : 0x60, 0, seq, 0, 0, 0, time, 0, 0, 0, 9] + nal)
        }
        var a = RTPAutoDepacketizer()
        XCTAssertTrue(a.push(rtp(1, 1, [0x67, 1, 2, 3])).isEmpty)
        XCTAssertTrue(a.push(rtp(2, 1, [0x68, 1, 2])).isEmpty)
        XCTAssertEqual(a.push(rtp(3, 1, [0x65, 0x88, 1], marker: true)).first?.codec, .h264)
        XCTAssertEqual(a.push(rtp(4, 2, [0x41, 0x9A, 1], marker: true)).first?.codec, .h264)
        var b = RTPAutoDepacketizer()
        XCTAssertTrue(b.push(rtp(1, 1, [0x40, 1, 2])).isEmpty)
        XCTAssertTrue(b.push(rtp(2, 1, [0x42, 1, 2])).isEmpty)
        XCTAssertTrue(b.push(rtp(3, 1, [0x44, 1, 2])).isEmpty)
        XCTAssertEqual(b.push(rtp(4, 1, [0x26, 1, 0x80], marker: true)).first?.codec, .hevc)
    }

    func testCodecChangeWithNewSender() {
        func rtp(_ seq: UInt8, _ ssrc: UInt8, _ nal: [UInt8], marker: Bool = false) -> Data {
            Data([0x80, marker ? 0xE0 : 0x60, 0, seq, 0, 0, 0, seq > 3 ? 2 : 1, 0, 0, 0, ssrc] + nal)
        }
        var a = RTPAutoDepacketizer()
        _ = a.push(rtp(1, 1, [0x67, 1, 2, 3]))
        _ = a.push(rtp(2, 1, [0x68, 1, 2]))
        XCTAssertEqual(a.push(rtp(3, 1, [0x65, 0x88, 1], marker: true)).first?.codec, .h264)
        _ = a.push(rtp(4, 2, [0x40, 1, 2]))
        _ = a.push(rtp(5, 2, [0x42, 1, 2]))
        _ = a.push(rtp(6, 2, [0x44, 1, 2]))
        XCTAssertEqual(a.push(rtp(7, 2, [0x26, 1, 0x80], marker: true)).first?.codec, .hevc)
    }

    func testDelayMeter() {
        // Steady 20 pictures a second, over the timestamp's wrap: no delay.
        var m = VideoDelayMeter()
        var stamp: UInt32 = 0xFFFF0000
        var now = 100.0
        var d = 0.0
        for _ in 0..<200 { d = m.delay(stamp: stamp, arrival: now); stamp = stamp &+ 4500; now += 0.05 }
        XCTAssertLessThan(d, 0.01)
        // The link carries only half of it: after 6 s the pictures are about 3 s late.
        for _ in 0..<60 { d = m.delay(stamp: stamp, arrival: now); stamp = stamp &+ 4500; now += 0.1 }
        XCTAssertGreaterThan(d, 2.5)
        // It catches up.
        for _ in 0..<80 { d = m.delay(stamp: stamp, arrival: now); stamp = stamp &+ 4500; now += 0.01 }
        XCTAssertLessThan(d, 0.2)
        // A new start of the camera's clock is no delay.
        stamp = 5
        XCTAssertEqual(m.delay(stamp: stamp, arrival: now), 0)
        // A clock that is 0.01 % slow, for two hours at one picture a second.
        var slow = VideoDelayMeter()
        for i in 0..<7200 { d = slow.delay(stamp: UInt32(truncatingIfNeeded: Int(Double(i) * 90_000 * 0.9999)), arrival: Double(i)) }
        XCTAssertLessThan(d, 0.5)
        // No clock at all: never called late, at any picture rate.
        var none = VideoDelayMeter()
        for i in 0..<300 { XCTAssertEqual(none.delay(stamp: 7, arrival: Double(i) * 0.1), 0) }
        // Every picture in two parts with the same stamp, over a link that is too slow: still late.
        var parts = VideoDelayMeter()
        for i in 0..<60 {
            _ = parts.delay(stamp: UInt32(i * 4500), arrival: Double(i) * 0.1)
            d = parts.delay(stamp: UInt32(i * 4500), arrival: Double(i) * 0.1 + 0.01)
        }
        XCTAssertGreaterThan(d, 2.5)
    }

    func testLoginIsTakenOutOfTheAddress() {
        for secret in ["pass", "pa#ss", "pa/ss", "pa?ss", "p@ss", "12/3", "a:b"] {
            let r = CameraAddress.split("rtsp://admin:\(secret)@192.168.1.10:554/live")
            XCTAssertEqual(r.address, "rtsp://192.168.1.10:554/live")
            XCTAssertEqual(r.user, "admin")
            XCTAssertEqual(r.password, secret)
        }
        XCTAssertEqual(CameraAddress.split("rtsp://u:a%23b@h/x").password, "a#b")
        XCTAssertEqual(CameraAddress.split("rtsp://192.168.1.10:554/live").user, nil)
        XCTAssertEqual(CameraAddress.split("rtsp://192.168.1.10:554/a@b").address, "rtsp://192.168.1.10:554/a@b")
        XCTAssertEqual(CameraAddress.split("rtsp://cam/a@b").address, "rtsp://cam/a@b")
        XCTAssertEqual(CameraAddress.split("rtsp://user@cam/x").user, "user")
        XCTAssertEqual(CameraAddress.host("rtsp://CAM:554/x"), "cam")
    }

    func testCompanionAddress() {
        XCTAssertEqual(CameraAddress.companion(host: " 100.64.1.2 "), "rtsp://100.64.1.2:8554/cam")
        XCTAssertEqual(CameraAddress.companion(host: "drone.example.ts.net"), "rtsp://drone.example.ts.net:8554/cam")
        XCTAssertEqual(CameraAddress.companion(host: "fd7a::1"), "rtsp://[fd7a::1]:8554/cam")
        XCTAssertNil(CameraAddress.companion(host: " "))
        XCTAssertNil(CameraAddress.companion(host: "a@b"))
    }
}
