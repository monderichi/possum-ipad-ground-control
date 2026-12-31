// Setup › Claude access: the switch for the read-only MCP server (App/ClaudeAccess) and what it shares.
// Apple SwiftUI documentation; `claude mcp add` syntax from the Claude Code MCP documentation.

import SwiftUI
import UIKit

struct ClaudeAccessPage: View {
    @EnvironmentObject private var access: ClaudeAccessController
    @AppStorage("claudeAccess.consent.v1") private var consented = false
    @State private var askConsent = false
    @State private var copied: String?

    private let refresh = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    var body: some View {
        SetupForm {
            switchSection
            if access.isOn { connectionSection }
            Section("What Claude can read") {
                Text("Vehicle status and position, the vehicle's messages, parameters, the mission, fence and rally points, recent telemetry, the flight logs stored by this app (with a summary of each) and the drone check report.")
                Text("It can only read. It can never arm, move or command the vehicle, change a parameter or a mission, or change this app.")
                Text("Link addresses, camera addresses and passwords, API keys and the access code are never part of an answer.")
            }
            .font(.footnote)
            Section("Good to know") {
                Text("The connection is plain HTTP without encryption. Use it only on a Wi-Fi you trust, or through a VPN.")
                Text("What Claude reads is sent to Anthropic through your own Claude account, including positions and logs.")
                Text("It works only while Possum Pilot is on screen. It is off again after the app is closed.")
                Text("Possum Pilot is not affiliated with Anthropic.")
            }
            .font(.footnote)
        }
        .onAppear { access.refreshAddresses() }
        .onReceive(refresh) { _ in
            if access.isOn { access.refreshAddresses() }
        }
        .alert("Let Claude read this app?", isPresented: $askConsent) {
            Button("Cancel", role: .cancel) {}
            Button("Allow and switch on") {
                consented = true
                access.setOn(true)
            }
        } message: {
            Text("Anyone on your network who has the access code can read vehicle data, positions and flight logs. What Claude reads goes to Anthropic through your Claude account. Nothing can be controlled or changed.")
        }
    }

    private var switchSection: some View {
        Section {
            Toggle("Claude access (read only)", isOn: Binding(get: { access.isOn }, set: { on in
                if on && !consented { askConsent = true } else { access.setOn(on) }
            }))
            .accessibilityIdentifier("claude.toggle")
            LabeledContent("State") {
                Text(verbatim: !access.isOn ? "Off" : access.isListening ? "On" : "Starting")
                    .accessibilityIdentifier("claude.state")
            }
            if let problem = access.problem {
                Text(verbatim: problem).font(.footnote).foregroundColor(.red)
            }
        }
    }

    @ViewBuilder
    private var connectionSection: some View {
        Section("Connection") {
            if access.addresses.isEmpty {
                Text("No network address. Join a Wi-Fi or switch on your VPN.").foregroundColor(.secondary)
            }
            ForEach(access.addresses) { a in
                LabeledContent(a.label) {
                    Text(verbatim: a.address).textSelection(.enabled).accessibilityIdentifier("claude.address")
                }
            }
            LabeledContent("Port") { Text(verbatim: String(access.port)).accessibilityIdentifier("claude.port") }
            LabeledContent("Access code") {
                Text(verbatim: access.code).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    .accessibilityIdentifier("claude.code")
            }
            Button("New code") { access.newCode() }
                .accessibilityIdentifier("claude.newCode")
            Button("Delete code and switch off", role: .destructive) {
                access.deleteCode()
                consented = false
            }
            .accessibilityIdentifier("claude.deleteCode")
            LabeledContent("Requests") {
                Text(verbatim: "\(access.requestCount)" + (access.lastRequest.map {
                    ", last at " + $0.formatted(date: .omitted, time: .standard)
                } ?? "")).accessibilityIdentifier("claude.requests")
            }
        }
        Section("On your computer, in a terminal") {
            ForEach(access.addresses) { a in
                let command = "claude mcp add --transport http possum http://\(a.address):\(access.port)/mcp --header \"Authorization: Bearer \(access.code)\""
                Text(verbatim: command).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                    .accessibilityIdentifier("claude.command")
                Button(copied == command ? "Copied" : "Copy command (\(a.label))") {
                    UIPasteboard.general.string = command
                    copied = command
                }
            }
            Text("A new code stops the old one: remove the server with claude mcp remove possum and add it again.")
                .font(.footnote).foregroundColor(.secondary)
        }
    }
}
