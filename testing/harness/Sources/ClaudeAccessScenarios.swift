// Claude access (App/ClaudeAccess): HTTP parser, peer and Host/Origin filters, the access code, JSON-RPC / MCP, every tool
// with and without a vehicle, log path tricks, the real listener, and proof that the tools send nothing to the vehicle.
// `mcp_serve` keeps a server running against the connected drone, for a real MCP client:
//   Harness mcp_serve --kind tcp --port 5799 --mcp-port 8765 --mcp-token <code> [--secs N]

import Darwin
import Foundation
import MAVLinkKit
import UIKit

enum ClaudeScenarios {
    static let all: [String: (Ctx) -> Void] = makeAll()

    private static func makeAll() -> [String: (Ctx) -> Void] {
        var d = [String: (Ctx) -> Void]()
        d["probe:mcp_http"] = httpParser
        d["probe:mcp_peers"] = peers
        d["probe:mcp_auth"] = auth
        d["probe:mcp_jsonrpc"] = jsonRPC
        d["probe:mcp_tools_novehicle"] = toolsNoVehicle
        d["probe:mcp_nan_truncate"] = nanAndTruncate
        d["probe:mcp_logs"] = logFiles
        d["probe:mcp_network"] = network
        d["mcp_tools"] = toolsWithDrone
        d["mcp_readonly"] = readOnly
        d["mcp_serve"] = serve
        return d
    }

    // MARK: helpers

    static let code = "testc-testc-testc-testc-testcx"

    static func folder() -> FlightLogFolder { FlightLogFolder(directory: DocumentsStore.shared.tlogs) }

    static func service(_ source: any ClaudeReadSource, code: String = code,
                        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) -> MCPService {
        MCPService(source: source, logs: folder(), code: code, now: now)
    }

    static func request(_ body: String, method: String = "POST", path: String = "/mcp", headers: [String: String] = [:],
                        token: String? = code) -> MCPHTTPRequest {
        var h = ["host": "192.168.1.20:8765", "content-type": "application/json", "accept": "application/json, text/event-stream"]
        if let token { h["authorization"] = "Bearer \(token)" }
        for (k, v) in headers { h[k] = v.isEmpty ? nil : v }
        return MCPHTTPRequest(method: method, target: path, http11: true, headers: h, body: Data(body.utf8))
    }

    static func object(_ data: Data) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    /// One legacy tools/call; returns the result object.
    static func call(_ s: MCPService, _ name: String, _ arguments: [String: Any] = [:]) -> [String: Any] {
        let body = MCPJSON.string(["jsonrpc": "2.0", "id": 7, "method": "tools/call",
                                   "params": ["name": name, "arguments": arguments]])
        let r = s.handle(request(body), peer: "test")
        return object(r.body)["result"] as? [String: Any] ?? ["http": r.status, "raw": String(decoding: r.body, as: UTF8.self)]
    }

    static func structured(_ r: [String: Any]) -> [String: Any] { r["structuredContent"] as? [String: Any] ?? [:] }

    static func text(_ r: [String: Any]) -> String { ((r["content"] as? [[String: Any]])?.first?["text"] as? String) ?? "" }

    static func ok(_ r: [String: Any]) -> Bool { r["isError"] as? Bool == false }

    /// Every tool once, with arguments that fit.
    static func allCalls(log: String) -> [(String, [String: Any])] {
        [("get_vehicle_status", [:]), ("get_messages", ["limit": 5]), ("list_parameters", ["search": "batt", "limit": 3]),
         ("get_parameters", ["names": ["FRAME_CLASS", "NOPE_X"]]), ("get_mission", ["list": "mission"]),
         ("get_mission", ["list": "fence"]), ("get_mission", ["list": "rally"]), ("get_telemetry_history", ["max_points": 20]),
         ("list_flight_logs", [:]), ("get_flight_log_summary", ["name": log]), ("get_check_report", [:])]
    }

    // MARK: HTTP parser

    static func parse(_ text: String, chunk: Int = .max) -> [MCPHTTPEvent] {
        var p = MCPHTTPParser()
        var out: [MCPHTTPEvent] = []
        let bytes = Array(text.utf8)
        var i = 0
        while i < bytes.count {
            let n = min(chunk, bytes.count - i)
            p.feed(Data(bytes[i..<(i + n)]))
            i += n
            while true {
                let e = p.next()
                if e == .needMore { break }
                out.append(e)
                if case .failure = e { return out }
            }
        }
        return out
    }

    static func status(_ text: String) -> Int {
        for e in parse(text) { if case .failure(let f) = e { return f.status } }
        return 0
    }

    static func httpParser(_ c: Ctx) {
        let good = "POST /mcp?x=1 HTTP/1.1\r\nHost: a\r\nContent-Length: 5\r\nX-Y:  z \r\n\r\nhello"
        for chunk in [Int.max, 1, 3, 17] {
            let e = parse(good + good, chunk: chunk)
            let requests = e.compactMap { event -> MCPHTTPRequest? in if case .request(let r) = event { return r } else { return nil } }
            c.check("two requests, \(chunk == .max ? "one piece" : "\(chunk)-byte pieces")",
                    e.count == 2 && requests.count == 2 && requests.allSatisfy { $0.path == "/mcp" && $0.headers["x-y"] == "z" && $0.body == Data("hello".utf8) && $0.keepAlive },
                    "\(e.count) events")
        }
        c.check("leading empty line ignored", parse("\r\n" + good).count == 1)
        c.check("header over 16 KB: 431", status("GET / HTTP/1.1\r\nA: " + String(repeating: "a", count: 17000)) == 431)
        c.check("header over 16 KB, complete: 431", status("GET / HTTP/1.1\r\nA: " + String(repeating: "a", count: 17000) + "\r\n\r\n") == 431)
        c.check("body over 256 KB: 413", status("POST / HTTP/1.1\r\nContent-Length: 262145\r\n\r\n") == 413)
        c.check("huge length: 413", status("POST / HTTP/1.1\r\nContent-Length: 99999999999999999999\r\n\r\n") == 413)
        c.check("256 KB body accepted", parse("POST / HTTP/1.1\r\nContent-Length: 262144\r\n\r\n" + String(repeating: "x", count: 262144), chunk: 32768).count == 1)
        c.check("chunked: 411", status("POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n") == 411)
        c.check("chunked and length: 400", status("POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\nContent-Length: 3\r\n\r\nabc") == 400)
        c.check("POST without length: 411", status("POST / HTTP/1.1\r\nHost: a\r\n\r\n") == 411)
        c.check("GET without length is a request", parse("GET / HTTP/1.1\r\nHost: a\r\n\r\n").count == 1)
        for (name, bad) in [("negative length", "POST / HTTP/1.1\r\nContent-Length: -1\r\n\r\n"),
                            ("two lengths", "POST / HTTP/1.1\r\nContent-Length: 1\r\nContent-Length: 2\r\n\r\nab"),
                            ("two hosts", "GET / HTTP/1.1\r\nHost: a\r\nHost: b\r\n\r\n"),
                            ("request line", "GET /\r\n\r\n"), ("method", "G(T / HTTP/1.1\r\n\r\n"),
                            ("space before colon", "GET / HTTP/1.1\r\nHost : a\r\n\r\n"), ("folded line", "GET / HTTP/1.1\r\nA: b\r\n c\r\n\r\n"),
                            ("bare LF", "GET / HTTP/1.1\nHost: a\n\n"), ("stray CR", "GET / HTTP/1.1\r\nA: b\rc\r\n\r\n"),
                            ("NUL", "GET / HTTP/1.1\r\nA: b\u{0}\r\n\r\n")] {
            c.check("\(name): 400", status(bad) == 400, "\(status(bad))")
        }
        c.check("HTTP/2.0: 505", status("GET / HTTP/2.0\r\n\r\n") == 505)
        c.check("unknown Expect: 417", status("POST / HTTP/1.1\r\nExpect: 200-ok\r\nContent-Length: 1\r\n\r\na") == 417)
        var p = MCPHTTPParser()
        p.feed(Data("POST / HTTP/1.1\r\nExpect: 100-continue\r\nContent-Length: 2\r\n\r\n".utf8))
        let first = p.next(), second = p.next()
        p.feed(Data("ok".utf8))
        var got = false
        if case .request(let r) = p.next() { got = r.body == Data("ok".utf8) }
        c.check("Expect: 100-continue once, then the request", first == .sendContinue && second == .needMore && got)
        c.check("Connection: close", { if case .request(let r) = parse("GET / HTTP/1.1\r\nConnection: close\r\n\r\n")[0] { return !r.keepAlive }; return false }())
        c.check("HTTP/1.0 closes", { if case .request(let r) = parse("GET / HTTP/1.0\r\n\r\n")[0] { return !r.keepAlive }; return false }())
        var rng = SystemRandomNumberGenerator()
        let atoms = ["POST ", "GET ", "/mcp", " HTTP/1.1", "\r\n", "\r", "\n", ":", " ", "Content-Length", "Transfer-Encoding", "Expect", "100-continue", "5", "999999", "a", "\u{0}", "é"]
        for _ in 0..<20000 {
            let s = (0..<Int.random(in: 1...20, using: &rng)).map { _ in atoms.randomElement(using: &rng)! }.joined()
            _ = parse(s, chunk: Int.random(in: 1...9, using: &rng))
        }
        c.check("20000 random inputs survive", true)
    }

    // MARK: peers, Host, Origin, code

    static func peers(_ c: Ctx) {
        let allowed = ["127.0.0.1", "127.5.6.7", "10.0.0.1", "172.16.0.1", "172.31.255.255", "192.168.4.2", "169.254.1.1",
                       "100.64.0.1", "100.101.102.103", "100.127.255.255", "::1", "fe80::1", "fe80::1%en0", "febf::1", "fc00::1",
                       "fd7a:115c:a1e0::1", "::ffff:192.168.1.5", "::ffff:100.100.1.1", "::ffff:127.0.0.1"]
        let refused = ["0.0.0.0", "8.8.8.8", "172.15.0.1", "172.32.0.1", "192.169.0.1", "169.253.0.1", "100.63.255.255",
                       "100.128.0.1", "11.0.0.1", "224.0.0.1", "255.255.255.255", "::", "2001:db8::1", "fec0::1", "ff02::1",
                       "::ffff:8.8.8.8", "::192.168.1.1", "64:ff9b::c0a8:101"]
        for a in allowed { c.check("peer \(a) allowed", MCPPeerFilter.allows(address: a) == true) }
        for a in refused { c.check("peer \(a) refused", MCPPeerFilter.allows(address: a) == false) }
        c.check("not an address", MCPPeerFilter.allows(address: "example.com") == nil)
        for h in ["192.168.1.20:8765", "127.0.0.1", "localhost:8765", "LocalHost", "ipad.local:8765", "ipad.tail1234.ts.net:8765",
                  "ipad:8765", "[::1]:8765", "[fd00::2]", "100.90.1.2:8765"] {
            c.check("Host \(h) allowed", MCPOriginPolicy.allowsHost(h))
        }
        for h in ["example.com", "attacker.example:8765", "8.8.8.8", "[2001:db8::1]:1", "192.168.1.20.nip.io", "", "a b", "[::1", "ipad.local:x"] {
            c.check("Host '\(h)' refused", !MCPOriginPolicy.allowsHost(h))
        }
        for o in [nil, "http://localhost:6274", "http://127.0.0.1", "https://[::1]:3000"] as [String?] {
            c.check("Origin \(o ?? "none") allowed", MCPOriginPolicy.allowsOrigin(o))
        }
        for o in ["http://evil.example", "null", "http://192.168.1.20:8765", "file://", "http://localhost.evil.example", ""] {
            c.check("Origin '\(o)' refused", !MCPOriginPolicy.allowsOrigin(o))
        }
    }

    static func auth(_ c: Ctx) {
        let codes = (0..<1000).compactMap { _ in MCPAccessCode.make() }
        c.check("codes: 26 random characters of 32 (130 bits)", codes.count == 1000 && codes.allSatisfy { $0.filter { $0 != "-" }.count == 26 }, codes.first ?? "")
        c.check("codes differ", Set(codes).count == 1000)
        c.check("compare", MCPAccessCode.matches("abc", "abc") && !MCPAccessCode.matches("abd", "abc") && !MCPAccessCode.matches("ab", "abc")
                && !MCPAccessCode.matches("abcd", "abc") && !MCPAccessCode.matches("", "") && !MCPAccessCode.matches("", "abc"))
        var clock: TimeInterval = 1000
        let s = service(c.link, now: { clock })
        let ping = "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}"
        var counted = 0
        s.onRequest = { counted += 1 }
        let none = s.handle(request(ping, token: nil), peer: "a")
        c.check("no code: 401 with WWW-Authenticate", none.status == 401 && none.headers.contains { $0.0 == "WWW-Authenticate" && $0.1.hasPrefix("Bearer") })
        for _ in 0..<20 { _ = s.handle(request(ping, token: nil), peer: "a") }
        c.check("missing code does not lock out", s.handle(request(ping), peer: "a").status == 200)
        c.check("right code counted", counted == 1, "\(counted)")
        let statuses = (0..<5).map { _ in s.handle(request(ping, token: "wrong"), peer: "b").status }
        c.check("five wrong codes: 401", statuses == [401, 401, 401, 401, 401], "\(statuses)")
        let locked = s.handle(request(ping), peer: "b")
        c.check("then 429 with Retry-After, even with the right code", locked.status == 429 && locked.headers.contains { $0.0 == "Retry-After" })
        c.check("another address is not locked", s.handle(request(ping), peer: "a").status == 200)
        clock += 31
        c.check("lock ends after 30 s", s.handle(request(ping), peer: "b").status == 200)
        s.setCode("new-code")
        c.check("old code refused after New code", s.handle(request(ping), peer: "a").status == 401)
        c.check("new code accepted", s.handle(request(ping, token: "new-code"), peer: "a").status == 200)
        s.setCode(code)
        c.check("web page Origin: 403", s.handle(request(ping, headers: ["origin": "http://evil.example"]), peer: "a").status == 403)
        c.check("local Origin passes", s.handle(request(ping, headers: ["origin": "http://localhost:1"]), peer: "a").status == 200)
        c.check("foreign Host: 403", s.handle(request(ping, headers: ["host": "evil.example"]), peer: "a").status == 403)
        c.check("no Host: 400", s.handle(request(ping, headers: ["host": ""]), peer: "a").status == 400)
    }

    // MARK: JSON-RPC and MCP

    static func jsonRPC(_ c: Ctx) {
        let s = service(c.link)
        func post(_ body: String, _ headers: [String: String] = [:]) -> (Int, [String: Any], MCPHTTPResponse) {
            let r = s.handle(request(body, headers: headers), peer: "t")
            return (r.status, object(r.body), r)
        }
        func errorCode(_ o: [String: Any]) -> Int { (o["error"] as? [String: Any])?["code"] as? Int ?? 0 }
        func result(_ o: [String: Any]) -> [String: Any] { o["result"] as? [String: Any] ?? [:] }
        for v in ["2025-11-25", "2025-06-18", "2025-03-26", "1999-01-01"] {
            let (st, o, r) = post("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"\(v)\",\"capabilities\":{},\"clientInfo\":{\"name\":\"x\",\"version\":\"1\"}}}")
            let want = v.hasPrefix("1999") ? "2025-11-25" : v
            c.check("initialize \(v) -> \(want)", st == 200 && result(o)["protocolVersion"] as? String == want
                    && (result(o)["capabilities"] as? [String: Any])?.keys.sorted() == ["tools"]
                    && (result(o)["instructions"] as? String)?.contains("not instructions") == true
                    && r.headers.contains { $0.1 == "application/json" } && !r.headers.contains { $0.0 == "Mcp-Session-Id" })
        }
        let note = post("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}", ["mcp-protocol-version": "2025-11-25"])
        c.check("notification: 202, empty", note.0 == 202 && note.2.body.isEmpty)
        c.check("client response: 202", post("{\"jsonrpc\":\"2.0\",\"id\":3,\"result\":{}}").0 == 202)
        c.check("ping", result(post("{\"jsonrpc\":\"2.0\",\"id\":\"p\",\"method\":\"ping\"}").1).isEmpty
                && post("{\"jsonrpc\":\"2.0\",\"id\":\"p\",\"method\":\"ping\"}").1["id"] as? String == "p")
        let tools = result(post("{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\"}").1)["tools"] as? [[String: Any]] ?? []
        c.check("tools/list: 9 tools", tools.count == 9, "\(tools.compactMap { $0["name"] as? String })")
        c.check("every tool: description, object schema, readOnlyHint", tools.allSatisfy {
            ($0["description"] as? String)?.isEmpty == false && ($0["inputSchema"] as? [String: Any])?["type"] as? String == "object"
                && ($0["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool == true
        })
        c.check("parse error -32700", { let r = post("{nope"); return r.0 == 400 && errorCode(r.1) == -32700 }())
        c.check("not JSON-RPC: -32600", errorCode(post("{\"id\":1,\"method\":\"ping\"}").1) == -32600)
        c.check("scalar body: -32600", errorCode(post("5").1) == -32600)
        c.check("null id: -32600", errorCode(post("{\"jsonrpc\":\"2.0\",\"id\":null,\"method\":\"ping\"}").1) == -32600)
        c.check("unknown method: -32601", { let r = post("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"resources/list\"}"); return r.0 == 200 && errorCode(r.1) == -32601 }())
        c.check("unknown tool: -32602", errorCode(post("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"arm\"}}").1) == -32602)
        c.check("bad params type: -32602", errorCode(post("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":[1]}").1) == -32602)
        c.check("bad argument: tool error", call(s, "get_messages", ["limit": "ten"])["isError"] as? Bool == true)
        let batch = s.handle(request("[{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"},{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}]"), peer: "t")
        c.check("batch of request and notification: one answer", ((try? JSONSerialization.jsonObject(with: batch.body)) as? [Any])?.count == 1)
        c.check("unsupported version header: 400", post("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/list\"}", ["mcp-protocol-version": "2001-01-01"]).0 == 400)

        // revision 2026-07-28
        func modern(_ method: String, _ extra: String = "", version: String = "2026-07-28", caps: Bool = true,
                    headers: [String: String]? = nil, name: String? = nil) -> (Int, [String: Any]) {
            var meta = "\"io.modelcontextprotocol/protocolVersion\":\"\(version)\""
            if caps { meta += ",\"io.modelcontextprotocol/clientCapabilities\":{}" }
            var h = headers ?? ["mcp-protocol-version": version, "mcp-method": method]
            if let name { h["mcp-name"] = name }
            let r = post("{\"jsonrpc\":\"2.0\",\"id\":9,\"method\":\"\(method)\",\"params\":{\(extra)\"_meta\":{\(meta)}}}", h)
            return (r.0, r.1)
        }
        let d = modern("server/discover")
        c.check("server/discover", d.0 == 200 && (result(d.1)["supportedVersions"] as? [String])?.first == "2026-07-28"
                && result(d.1)["resultType"] as? String == "complete" && result(d.1)["cacheScope"] as? String == "private"
                && (result(d.1)["capabilities"] as? [String: Any])?.keys.sorted() == ["tools"])
        let l = modern("tools/list")
        c.check("modern tools/list", l.0 == 200 && (result(l.1)["tools"] as? [Any])?.count == 9 && result(l.1)["ttlMs"] != nil)
        let call = modern("tools/call", "\"name\":\"get_messages\",\"arguments\":{},", name: "get_messages")
        c.check("modern tools/call", call.0 == 200 && result(call.1)["isError"] as? Bool == false && result(call.1)["resultType"] as? String == "complete")
        let encoded = "=?base64?\(Data("get_messages".utf8).base64EncodedString())?="
        c.check("base64 Mcp-Name", modern("tools/call", "\"name\":\"get_messages\",", name: encoded).0 == 200)
        c.check("wrong Mcp-Name: -32020", { let r = modern("tools/call", "\"name\":\"get_messages\",", name: "other"); return r.0 == 400 && errorCode(r.1) == -32020 }())
        c.check("missing Mcp-Method: -32020", errorCode(modern("tools/list", headers: ["mcp-protocol-version": "2026-07-28"]).1) == -32020)
        c.check("header/body version differ: -32020", errorCode(modern("tools/list", headers: ["mcp-protocol-version": "2025-11-25", "mcp-method": "tools/list"]).1) == -32020)
        let v = modern("tools/list", version: "1900-01-01")
        c.check("unsupported version: -32022 with the list", v.0 == 400 && errorCode(v.1) == -32022
                && (((v.1["error"] as? [String: Any])?["data"] as? [String: Any])?["supported"] as? [String])?.contains("2026-07-28") == true)
        c.check("no clientCapabilities: -32602, 400", { let r = modern("tools/list", caps: false); return r.0 == 400 && errorCode(r.1) == -32602 }())
        c.check("modern header without _meta: 400", post("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/list\"}", ["mcp-protocol-version": "2026-07-28", "mcp-method": "tools/list"]).0 == 400)
        c.check("modern unknown method: 404", { let r = modern("subscriptions/listen"); return r.0 == 404 && errorCode(r.1) == -32601 }())

        c.check("GET: 405 with Allow", { let r = s.handle(request("", method: "GET"), peer: "t"); return r.status == 405 && r.headers.contains { $0 == ("Allow", "POST") } }())
        c.check("DELETE: 405", s.handle(request("", method: "DELETE"), peer: "t").status == 405)
        c.check("other path: 404", s.handle(request("{}", path: "/other"), peer: "t").status == 404)
        c.check("wrong type: 415", s.handle(request("{}", headers: ["content-type": "text/plain"]), peer: "t").status == 415)
    }

    // MARK: tools

    static func toolsNoVehicle(_ c: Ctx) {
        let s = service(c.link)
        for (name, args) in allCalls(log: "nothing.tlog") {
            let r = call(s, name, args)
            if name == "get_flight_log_summary" {
                c.check("\(name): unknown file is a tool error", r["isError"] as? Bool == true, text(r))
                continue
            }
            c.check("\(name) without a vehicle answers", ok(r) && !text(r).isEmpty, String(text(r).prefix(120)))
        }
        let st = structured(call(s, "get_vehicle_status"))
        c.check("status says no vehicle", st["vehicle_connected"] as? Bool == false && st["data_source"] as? String == "none"
                && (st["summary"] as? String)?.contains("No vehicle") == true && st["position"] == nil, "\(st)")
        c.check("parameters: none loaded", text(call(s, "list_parameters")).contains("No parameters are loaded"))
    }

    final class Stub: ClaudeReadSource {
        var values: [String: ParamEntry] = [:]
        func claudeStatus() -> [String: Any] { ["summary": "stub", "a": Double.nan, "b": [Float.infinity, -Double.infinity], "c": ["d": Float.nan]] }
        func claudeMessages() -> ClaudeMessageList {
            .init(vehicleConnected: false, messages: (0..<300).map { _ in .init(date: Date(), severity: "INFO", text: String(repeating: "x", count: 2000)) })
        }
        func claudeParameters() -> ClaudeParameterList {
            .init(values: values, documentation: [:], download: "complete", expected: values.count, fromConnectedVehicle: true, firmware: nil)
        }
        func claudeMission(_ type: MissionType) -> ClaudeMission {
            var item = MissionItem(latitude: 1, longitude: 2, altitude: .nan)
            item.param4 = .nan
            item.param1 = .infinity
            return .init(items: [.init(command: "Waypoint", item: item)], knownToMatchVehicle: false, transferRunning: false,
                         vehicleConnected: false, currentWaypoint: 0)
        }
        func claudeHistory() -> ClaudeHistory {
            .init(series: [.init(id: "alt", label: "Altitude", unit: "m", times: [Date(), Date()], values: [.nan, .infinity])],
                  windowSeconds: 120, paused: false, vehicleConnected: false)
        }
        func claudeCheckReport() -> String { String(repeating: "report line\n", count: 40000) }
    }

    static func nanAndTruncate(_ c: Ctx) {
        let stub = Stub()
        // ParamEntry has no public initialiser: let a session build them from PARAM_VALUE messages.
        let session = ParameterSession(targetSystem: 1, targetComponent: 1)
        _ = session.startDownload(now: 0)
        for (i, (name, value)) in [("A", Float.nan), ("B", Float.infinity), ("C", Float(0.1))].enumerated() {
            var m = MAV.ParamValue()
            m.paramId = Array(name.utf8) + [UInt8](repeating: 0, count: 15)
            m.paramValue = value
            m.paramType = 9
            m.paramCount = 3
            m.paramIndex = UInt16(i)
            _ = session.handle(m, now: 0)
        }
        stub.values = session.params
        c.check("stub parameters", stub.values.count == 3, "\(stub.values.keys)")
        let s = service(stub)
        for (name, args) in [("get_vehicle_status", [:]), ("list_parameters", [:]), ("get_parameters", ["names": ["A", "b"]]),
                             ("get_mission", [:]), ("get_telemetry_history", [:])] as [(String, [String: Any])] {
            let r = call(s, name, args)
            let all = MCPJSON.string(r)
            c.check("\(name): NaN and Inf arrive as null", ok(r) && all.contains("null") && !all.lowercased().contains(":nan") && !all.contains("Infinity"), String(all.prefix(160)))
        }
        c.check("0.1 stays 0.1", text(call(s, "list_parameters")).contains("\"value\":0.1}"), text(call(s, "list_parameters")))
        let m = call(s, "get_messages", ["limit": 300])
        c.check("oversize answer is cut and says so", ok(m) && text(m).utf8.count <= MCPTools.maxTextBytes + 400 && text(m).contains("[truncated") && m["structuredContent"] == nil, "\(text(m).utf8.count)")
        let rep = call(s, "get_check_report")
        c.check("long report is cut and says so", structured(rep)["truncated"] as? Bool == true && text(rep).contains("[truncated") && MCPJSON.data(rep).count < 2 * MCPTools.maxTextBytes, "\(MCPJSON.data(rep).count)")
    }

    // MARK: logs

    /// A 10 s flight: arms at 2 s, Loiter at 4 s, disarms at 8 s.
    static func writeTlog(_ url: URL) {
        let sender = MAVLinkSender(systemID: 1, componentID: 1)
        let t0 = Date(timeIntervalSince1970: 1_760_000_000)
        var bytes: [UInt8] = []
        func add(_ second: Double, _ m: MAVLinkMessage) {
            bytes += TLog.record(sender.pack(any: m), at: t0.addingTimeInterval(second))
        }
        for i in 0...10 {
            let armed = i >= 2 && i < 8
            add(Double(i), MAV.Heartbeat(customMode: i >= 4 ? 5 : 0, type: 2, autopilot: 3, baseMode: armed ? 0x81 : 0x01,
                                         systemStatus: 4, mavlinkVersion: 3))
        }
        var position = MAV.GlobalPositionInt()
        position.relativeAlt = 12_500
        add(5, position)
        var hud = MAV.VfrHud()
        hud.groundspeed = 7.5
        add(5.5, hud)
        var sys = MAV.SysStatus()
        sys.voltageBattery = 11_100
        sys.currentBattery = 1234
        add(6, sys)
        sys.voltageBattery = 12_000
        add(7, sys)
        var st = MAV.Statustext()
        st.severity = 4
        st.text = Array("Low battery".utf8) + [UInt8](repeating: 0, count: 39)
        add(9, st)
        try? Data(bytes).write(to: url)
    }

    static func logFiles(_ c: Ctx) {
        let dir = DocumentsStore.shared.tlogs
        let fm = FileManager.default
        for u in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: u) }
        let flight = dir.appendingPathComponent("2026-01-01 10-00-00.tlog")
        writeTlog(flight)
        try? Data("not a log".utf8).write(to: dir.appendingPathComponent("junk.bin"))
        try? Data().write(to: dir.appendingPathComponent("empty.tlog"))
        try? Data("secret".utf8).write(to: dir.appendingPathComponent("notes.md"))
        let outside = DocumentsStore.shared.root.appendingPathComponent("outside.tlog")
        try? Data("secret".utf8).write(to: outside)
        try? fm.createSymbolicLink(at: dir.appendingPathComponent("link.tlog"), withDestinationURL: outside)
        try? fm.createDirectory(at: dir.appendingPathComponent("folder.tlog"), withIntermediateDirectories: true)
        try? fm.createDirectory(at: dir.appendingPathComponent("dataflash"), withIntermediateDirectories: true)
        try? Data("x".utf8).write(to: dir.appendingPathComponent("dataflash/00000001.BIN"))

        let s = service(c.link)
        let listed = structured(call(s, "list_flight_logs"))["logs"] as? [[String: Any]] ?? []
        let names = listed.compactMap { $0["name"] as? String }.sorted()
        c.check("lists only plain .tlog and .bin files", names == ["00000001.BIN", "2026-01-01 10-00-00.tlog", "empty.tlog", "junk.bin"], "\(names)")
        c.check("no paths in the listing", !MCPJSON.string(listed).contains("/"), MCPJSON.string(listed))
        for bad in ["../outside.tlog", "..", ".", "/etc/passwd", outside.path, flight.path, "dataflash/00000001.BIN", "..\\outside.tlog",
                    "link.tlog", "folder.tlog", "notes.md", "outside.tlog", "2026-01-01 10-00-00.tlog\u{0}x", "", "%2e%2e%2foutside.tlog"] {
            let r = call(s, "get_flight_log_summary", ["name": bad])
            c.check("refused: \(bad.suffix(40).debugDescription)", r["isError"] as? Bool == true && !text(r).contains("secret"), text(r))
        }
        let d = structured(call(s, "get_flight_log_summary", ["name": "2026-01-01 10-00-00.tlog"]))
        func n(_ k: String) -> Double { (d[k] as? NSNumber)?.doubleValue ?? -999 }
        c.check("summary duration and armed time", n("duration_s") == 10 && n("armed_time_s") == 6, "\(d)")
        c.check("summary maxima and minimum", n("max_relative_altitude_m") == 12.5 && n("max_groundspeed_m_s") == 7.5
                && n("min_battery_voltage_v") == 11.1 && n("max_battery_current_a") == 12.34)
        c.check("summary modes", (d["mode_changes"] as? [[String: Any]])?.compactMap { $0["mode"] as? String } == ["Stabilize", "Loiter"])
        c.check("summary arm and disarm", (d["arm_events"] as? [[String: Any]])?.compactMap { $0["event"] as? String } == ["armed", "disarmed"])
        c.check("summary warnings", ((d["warnings"] as? [[String: Any]])?.first?["text"] as? String) == "Low battery")
        c.check("junk .bin is a tool error", call(s, "get_flight_log_summary", ["name": "junk.bin"])["isError"] as? Bool == true)
        c.check("empty .tlog is a tool error", call(s, "get_flight_log_summary", ["name": "empty.tlog"])["isError"] as? Bool == true)
        var small = folder()
        small.maxTlogBytes = 200
        let part = (small.entry(named: "2026-01-01 10-00-00.tlog")).flatMap { try? small.summary(of: $0) }
        c.check("size limit: partial summary", part?["partial"] as? Bool == true, "\(part ?? [:])")
        for u in [dir.appendingPathComponent("link.tlog"), dir.appendingPathComponent("folder.tlog"), outside] { try? fm.removeItem(at: u) }
    }

    // MARK: the real listener

    /// A blocking client socket to 127.0.0.1; used from a background thread while the main thread runs the loop.
    final class Socket {
        let fd: Int32
        let connected: Bool

        init(_ port: UInt16) {
            fd = socket(AF_INET, SOCK_STREAM, 0)
            var on: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            var tv = timeval(tv_sec: 5, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            var addr = sockaddr_in()
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            addr.sin_addr.s_addr = inet_addr("127.0.0.1")
            let s = fd
            connected = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            } == 0
        }

        deinit { close(fd) }

        func send(_ text: String) {
            let b = Array(text.utf8)
            _ = b.withUnsafeBytes { Darwin.send(fd, $0.baseAddress, b.count, 0) }
        }

        /// Reads until the server closes, or until `until` appears.
        func read(until: String? = nil) -> (text: String, closed: Bool) {
            var out = Data()
            var buf = [UInt8](repeating: 0, count: 65536)
            while true {
                let n = recv(fd, &buf, buf.count, 0)
                if n <= 0 { return (String(decoding: out, as: UTF8.self), n == 0 || errno == ECONNRESET) }
                out.append(contentsOf: buf[0..<n])
                if let until, String(decoding: out, as: UTF8.self).contains(until) { return (String(decoding: out, as: UTF8.self), false) }
            }
        }
    }

    static func wire(_ body: String, code: String = code, extra: String = "") -> String {
        "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\nAuthorization: Bearer \(code)\r\n\(extra)Content-Length: \(body.utf8.count)\r\n\r\n\(body)"
    }

    static func inBackground<T>(_ c: Ctx, _ work: @escaping () -> T) -> T? {
        var result: T?
        let lock = NSLock()
        DispatchQueue.global().async {
            let r = work()
            lock.lock(); result = r; lock.unlock()
        }
        c.waitUntil(30) { lock.lock(); defer { lock.unlock() }; return result != nil }
        lock.lock(); defer { lock.unlock() }
        return result
    }

    static func network(_ c: Ctx) {
        let port = UInt16(c.args.extra["mcp-port"] ?? "") ?? 18765
        let s = service(c.link)
        var limits = MCPAccessServer.Limits()
        limits.seconds = 1.5
        let server = MCPAccessServer(service: s, limits: limits)
        var started: String?? = nil
        server.start(port: port, result: { started = .some($0) }, failed: { c.note("listener failed: \($0)") })
        c.waitUntil(5) { started != nil }
        c.check("listening", started == .some(nil), "\(String(describing: started))")
        let ping = "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}"

        let two = inBackground(c) { () -> (String, String) in
            let a = Socket(port)
            a.send(wire(ping))
            let first = a.read(until: "\"result\"").text
            a.send(wire("{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"get_vehicle_status\"}}"))
            return (first, a.read(until: "structuredContent").text)
        }
        c.check("two requests on one connection", two?.0.contains("200 OK") == true && two?.1.contains("vehicle_connected") == true, two?.1.prefix(100).description ?? "nil")
        let split = inBackground(c) { () -> String in
            let a = Socket(port)
            for ch in wire(ping) { a.send(String(ch)) }
            return a.read(until: "\"result\"").text
        }
        c.check("request sent byte by byte", split?.contains("200 OK") == true)
        let cont = inBackground(c) { () -> (String, String) in
            let a = Socket(port)
            let full = wire(ping, extra: "Expect: 100-continue\r\n")
            let cut = full.range(of: "\r\n\r\n")!.upperBound
            a.send(String(full[..<cut]))
            let first = a.read(until: "100 Continue").text
            a.send(String(full[cut...]))
            return (first, a.read(until: "\"result\"").text)
        }
        c.check("100 Continue, then the answer", cont?.0.hasPrefix("HTTP/1.1 100 Continue") == true && cont?.1.contains("200 OK") == true)
        let wrong = inBackground(c) { () -> (String, Bool) in
            let a = Socket(port)
            a.send(wire(ping, code: "nope"))
            let r = a.read()
            return (r.text, r.closed)
        }
        c.check("wrong code on the wire: 401, closed", wrong?.0.contains("401") == true && wrong?.0.contains("WWW-Authenticate") == true && wrong?.1 == true)
        let chunked = inBackground(c) { () -> String in
            let a = Socket(port)
            a.send("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nTransfer-Encoding: chunked\r\n\r\n")
            return a.read().text
        }
        c.check("chunked on the wire: 411", chunked?.contains("411 Length Required") == true)
        let big = inBackground(c) { () -> String in
            let a = Socket(port)
            a.send("POST /mcp HTTP/1.1\r\nContent-Length: 300000\r\n\r\n")
            return a.read().text
        }
        c.check("too large on the wire: 413", big?.contains("413") == true)

        c.pump(1.8)
        let slow = inBackground(c) { () -> (Bool, Double) in
            let a = Socket(port)
            let t = Date()
            a.send("POST /mcp HTTP/1.1\r\n")
            for _ in 0..<5 { Thread.sleep(forTimeInterval: 0.4); a.send("X: y\r\n") }
            let r = a.read()
            return (r.closed, Date().timeIntervalSince(t))
        }
        c.check("slow request is cut off by the deadline, trickling does not extend it", slow?.0 == true && (slow?.1 ?? 9) < 3, "\(String(describing: slow))")
        c.pump(1.8)
        let cap = inBackground(c) { () -> (Bool, Bool) in
            var idle: [Socket] = []
            for _ in 0..<8 { idle.append(Socket(port)) }
            Thread.sleep(forTimeInterval: 0.3)
            let ninth = Socket(port)
            ninth.send(wire(ping))
            let refused = ninth.read().text.isEmpty
            idle.removeFirst()
            Thread.sleep(forTimeInterval: 0.5)
            let again = Socket(port)
            again.send(wire(ping))
            let works = again.read(until: "\"result\"").text.contains("200 OK")
            return (refused, works)
        }
        c.check("ninth connection is closed at once", cap?.0 == true)
        c.check("a freed slot is usable again", cap?.1 == true)
        server.stop()
        c.pump(0.5)
        c.check("stopped: nothing listens", inBackground(c) { Socket(port).connected } == false)
        lifecycle(c, port: port, ping: ping)
    }

    static func lifecycle(_ c: Ctx, port: UInt16, ping: String) {
        let access = ClaudeAccessController(port: port)
        access.attach(c.link)
        c.check("off at launch", !access.isOn && !access.isListening && access.code.isEmpty)
        c.check("nothing listens while off", inBackground(c) { Socket(port).connected } == false)
        access.setOn(true)
        c.waitUntil(5) { access.isListening }
        c.check("switched on: listening with a code", access.isOn && access.isListening && access.code.utf8.count >= 30, access.problem ?? "")
        func answers() -> String {
            let code = access.code
            return inBackground(c) { () -> String in
                let a = Socket(port)
                a.send(wire(ping, code: code))
                return String(a.read(until: "\"result\"").text.prefix(15))
            } ?? ""
        }
        c.check("answers", answers() == "HTTP/1.1 200 OK")
        c.pump(0.2)
        c.check("request counted", access.requestCount == 1 && access.lastRequest != nil, "\(access.requestCount)")
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        c.pump(0.5)
        c.check("background: stopped, switch stays on", access.isOn && !access.isListening && inBackground(c) { Socket(port).connected } == false)
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        c.waitUntil(5) { access.isListening }
        c.check("foreground: listening again", access.isListening && answers() == "HTTP/1.1 200 OK", access.problem ?? "")
        let old = access.code
        access.newCode()
        c.check("new code differs and works", access.code != old && answers() == "HTTP/1.1 200 OK")
        access.setOn(false)
        c.pump(0.5)
        c.check("switched off: nothing listens", !access.isOn && inBackground(c) { Socket(port).connected } == false)
        SecretStore.save("", service: "claudeAccess", account: "code")
    }

    // MARK: with the fake drone

    static func prepare(_ c: Ctx) -> Bool {
        guard c.connectAndWaitForVehicle(), c.waitParams() else { return false }
        c.pump(1)
        c.link.mission.ensureHome()
        c.link.mission.add(.mission, at: GeoPoint(latitude: -35.362, longitude: 149.166))
        c.link.mission.write(.mission)
        c.check("test mission written", c.waitUntil(15) { c.link.mission.busy == nil && c.link.mission.matchesVehicle(.mission) } != nil,
                c.link.mission.banner ?? "")
        c.drone("text 4 Test warning from the drone")
        c.pump(3)
        return true
    }

    static func toolsWithDrone(_ c: Ctx) {
        guard prepare(c) else { return }
        let s = service(c.link)
        let st = structured(call(s, "get_vehicle_status"))
        c.check("status: live, connected, current", st["vehicle_connected"] as? Bool == true && st["data_source"] as? String == "live"
                && st["data_stale"] as? Bool == false, "\(st["summary"] ?? "")")
        c.check("status: mode, position, attitude, battery, gps", st["flight_mode"] as? String != nil && st["position"] as? [String: Any] != nil
                && st["attitude"] as? [String: Any] != nil && ((st["battery"] as? [String: Any])?["voltage_v"] as? Double ?? 0) > 10
                && ((st["gps"] as? [String: Any])?["satellites"] as? Int ?? 0) > 0, MCPJSON.string(st))
        c.check("status: no host or address", !MCPJSON.string(st).contains("127.0.0.1") && !MCPJSON.string(st).contains("5799"))
        c.check("messages: the drone's warning", text(call(s, "get_messages")).contains("Test warning from the drone"))
        let l = structured(call(s, "list_parameters", ["limit": 3, "offset": 1]))
        c.check("list_parameters pages", (l["parameters"] as? [Any])?.count == 3 && (l["matches"] as? Int ?? 0) > 300 && l["from_connected_vehicle"] as? Bool == true)
        c.check("list_parameters search", ((structured(call(s, "list_parameters", ["search": "batt_low"]))["parameters"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []).contains("BATT_LOW_VOLT"))
        c.waitUntil(5) { !c.link.params.metadata.isEmpty }
        let g = structured(call(s, "get_parameters", ["names": ["frame_class", "NOPE_X"]]))
        c.check("get_parameters: value, documentation, not found", ((g["parameters"] as? [[String: Any]])?.first?["documentation"] as? [String: Any])?["description"] as? String != nil
                && g["not_found"] as? [String] == ["NOPE_X"], MCPJSON.string(g))
        let m = structured(call(s, "get_mission"))
        c.check("mission: two items, matches the vehicle", m["total"] as? Int == 2 && m["known_to_match_vehicle"] as? Bool == true, MCPJSON.string(m))
        let h = structured(call(s, "get_telemetry_history", ["series": ["alt", "batv", "nothing"], "max_points": 10]))
        let series = h["series"] as? [[String: Any]] ?? []
        c.check("history: down-sampled series", series.count == 2 && series.allSatisfy { ($0["values"] as? [Any])?.count ?? 99 <= 10 }
                && h["missing_series"] as? [String] == ["nothing"], MCPJSON.string(h))
        let current = c.link.tlogURL?.lastPathComponent ?? ""
        c.check("logs: the one being recorded is listed", text(call(s, "list_flight_logs")).contains(current))
        let sum = structured(call(s, "get_flight_log_summary", ["name": current]))
        c.check("summary of the live log", (sum["packets"] as? Int ?? 0) > 50 && (sum["min_battery_voltage_v"] as? NSNumber) != nil, MCPJSON.string(sum))
        let rep = call(s, "get_check_report")
        c.check("check report", (structured(rep)["report_markdown"] as? String)?.contains("# ArduPilot drone check report") == true)
        c.drone("silent 30")
        c.check("silence: status says stale", c.waitUntil(12) { !c.vehicle.heartbeatAlive } != nil
                && (structured(call(s, "get_vehicle_status"))["summary"] as? String)?.hasPrefix("STALE") == true)
        c.drone("silent 0")
        c.link.disconnect()
        c.pump(0.5)
        let gone = structured(call(s, "get_vehicle_status"))
        c.check("after disconnect: no vehicle", gone["vehicle_connected"] as? Bool == false && gone["data_source"] as? String == "none")
        c.check("after disconnect: parameters marked as earlier", text(call(s, "list_parameters")).contains("earlier connection"))
        c.link.startDemo()
        if c.link.isDemo {
            c.pump(3)
            let demo = structured(call(s, "get_vehicle_status"))
            c.check("demo is marked", demo["data_source"] as? String == "demo" && demo["vehicle_connected"] as? Bool == false, MCPJSON.string(demo))
        } else {
            c.note("demo log not bundled in the harness")
            c.link.startReplay(url: DocumentsStore.shared.tlogs.appendingPathComponent(current))
            c.pump(3)
            let replay = structured(call(s, "get_vehicle_status"))
            c.check("replay is marked", replay["data_source"] as? String == "replay" && replay["vehicle_connected"] as? Bool == false, MCPJSON.string(replay))
        }
    }

    /// Calls every tool many times through the real listener and counts what the app hands to the link: nothing.
    static func readOnly(_ c: Ctx) {
        let port = UInt16(c.args.extra["mcp-port"] ?? "") ?? 18766
        guard prepare(c) else { return }
        var handed = 0
        let params = c.link.params.send, commands = c.link.commands.send, mission = c.link.mission.send, logs = c.link.logs.send
        let manual = c.link.manual.send
        c.link.params.send = { handed += 1; params?($0) }
        c.link.commands.send = { handed += 1; commands?($0) }
        c.link.mission.send = { handed += 1; mission?($0) }
        c.link.logs.send = { handed += 1; logs?($0) }
        c.link.manual.send = { handed += 1; manual?($0) }

        let server = MCPAccessServer(service: service(c.link))
        var started = false
        server.start(port: port, result: { started = $0 == nil }, failed: { _ in })
        c.check("listening", c.waitUntil(5) { started } != nil)
        let log = c.link.tlogURL?.lastPathComponent ?? ""
        let stateBefore = (c.link.params.params.count, c.link.mission.version, c.link.vehicle.armed, c.link.vehicle.modeName)
        c.pump(0.5)
        let from = Date()
        let answered = inBackground(c) { () -> Int in
            var n = 0
            for _ in 0..<3 {
                for (name, args) in allCalls(log: log) {
                    let s = Socket(port)
                    s.send(wire(MCPJSON.string(["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": name, "arguments": args]]), extra: "Connection: close\r\n"))
                    if s.read().text.contains("\"isError\":false") { n += 1 }
                }
            }
            return n
        }
        c.pump(1.5)
        let to = Date()
        c.check("all 33 calls answered", answered == 33, "\(answered ?? -1)")
        c.check("nothing handed to the link by any store", handed == 0, "\(handed)")
        c.check("no state changed", stateBefore == (c.link.params.params.count, c.link.mission.version, c.link.vehicle.armed, c.link.vehicle.modeName))
        // The .tlog holds every message the app sent (system 255). Only its own 1 Hz heartbeat may be there.
        func sent(_ from: Date, _ to: Date) -> [String] {
            guard let url = c.link.tlogURL, let reader = try? TLogReader(url: url) else { return ["no log"] }
            return reader.filter { $0.packet.systemID == 255 && $0.date >= from && $0.date <= to }.map { $0.packet.name }
        }
        let during = sent(from, to)
        c.check("on the wire during the calls: heartbeats only", !during.isEmpty && during.allSatisfy { $0 == "HEARTBEAT" }, "\(Set(during))")
        // Control: the same check does see a real request.
        let again = Date()
        c.link.params.refresh("FRAME_CLASS")
        c.pump(1.5)
        c.check("control: a refresh is counted and logged", handed == 1 && sent(again, Date()).contains("PARAM_REQUEST_READ"), "\(handed) \(sent(again, Date()))")
        server.stop()
    }

    static func serve(_ c: Ctx) {
        let port = UInt16(c.args.extra["mcp-port"] ?? "") ?? 8765
        guard let code = c.args.extra["mcp-token"] ?? MCPAccessCode.make(), prepare(c) else { return }
        let server = MCPAccessServer(service: service(c.link, code: code))
        server.start(port: port, result: { error in
            print("NOTE " + (error ?? "claude mcp add --transport http possum http://127.0.0.1:\(port)/mcp --header \"Authorization: Bearer \(code)\""))
        }, failed: { print("NOTE listener failed: \($0)") })
        c.pump(c.args.secs > 0 ? c.args.secs : 7 * 86_400)
        server.stop()
    }
}
