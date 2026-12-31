// Every MAVLink message on the link with rate, count and decoded fields; read-only. Clean-room implementation from docs/cleanroom/Screen-InspectorView.md; see docs/CLEANROOM_LOG.md.

import MAVLinkKit
import SwiftUI

struct InspectorView: View {
    @EnvironmentObject var inspector: MessageInspector
    @Environment(\.gcsTheme) private var theme

    @State private var search = ""
    @State private var open: Set<String> = []

    private struct Group: Identifiable {
        let id: String
        var entries: [InspectorEntry]
    }

    /// The entries arrive sorted by sender, so consecutive ones form a group.
    private var groups: [Group] {
        let wanted = search.trimmingCharacters(in: .whitespacesAndNewlines)
        var out: [Group] = []
        for entry in inspector.entries where wanted.isEmpty || entry.name.localizedCaseInsensitiveContains(wanted) {
            if out.last?.id == entry.source {
                out[out.count - 1].entries.append(entry)
            } else {
                out.append(Group(id: entry.source, entries: [entry]))
            }
        }
        return out
    }

    var body: some View {
        let shown = groups
        List {
            if inspector.entries.isEmpty {
                Text("No messages received yet.").foregroundColor(theme.muted)
            } else if shown.isEmpty {
                Text("No message name matches the search.").foregroundColor(theme.muted)
            }
            ForEach(shown) { group in
                Section("System / component \(group.id)") {
                    ForEach(group.entries) { row($0) }
                }
            }
        }
        .gcsFormStyle()
        .searchable(text: $search, prompt: "Message name")
        .navigationTitle("MAVLink Inspector")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("Clear") { inspector.clear() }
            }
        }
    }

    private func toggle(_ id: String) {
        if open.contains(id) { open.remove(id) } else { open.insert(id) }
    }

    // Not a Button: the message name has to stay a text of its own for VoiceOver and the UI test.
    private func row(_ entry: InspectorEntry) -> some View {
        let expanded = open.contains(entry.id)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 11))
                    .foregroundColor(theme.muted)
                    // The action sits here, because it makes its element a button and the name has to stay a text.
                    .accessibilityLabel(expanded ? "Hide fields of \(entry.name)" : "Show fields of \(entry.name)")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { toggle(entry.id) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: entry.name)
                        .font(.system(size: 13, weight: .bold).monospaced())
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(verbatim: "#\(entry.msgID)").font(.system(size: 11)).foregroundColor(theme.muted)
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(verbatim: String(format: "%.1f Hz", entry.rate)).font(.system(size: 13).monospacedDigit())
                    Text(verbatim: "\(entry.count) received").font(.system(size: 11).monospacedDigit()).foregroundColor(theme.muted)
                }
                .fixedSize()
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle()) // BUG-042: the whole row
            .onTapGesture { toggle(entry.id) }
            if expanded { fields(entry) } // only open rows are decoded
        }
    }

    @ViewBuilder private func fields(_ entry: InspectorEntry) -> some View {
        if let message = entry.lastPacket?.decode() {
            let list = MessageField.list(message)
            VStack(alignment: .leading, spacing: 3) {
                ForEach(list) { field in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: field.name).foregroundColor(theme.muted)
                        Spacer(minLength: 6)
                        Text(verbatim: field.value).multilineTextAlignment(.trailing).textSelection(.enabled)
                    }
                    .font(.system(size: 12).monospaced())
                }
            }
            .padding(.leading, 18)
        } else {
            Text("No decoder for this message.").font(.system(size: 12)).foregroundColor(theme.muted).padding(.leading, 18)
        }
    }
}

/// One decoded field as text. Nothing is converted to an integer: packets can hold anything.
private struct MessageField: Identifiable {
    let id: Int
    let name: String
    let value: String

    private static let shownElements = 12

    static func list(_ message: MAVLinkMessage) -> [MessageField] {
        Mirror(reflecting: message).children.enumerated().map { index, child in
            let name = child.label ?? "field \(index)"
            return MessageField(id: index, name: name, value: format(child.value, name: name))
        }
    }

    private static func format(_ value: Any, name: String) -> String {
        if let bytes = value as? [UInt8], let text = text(bytes, name: name) { return "\"\(text)\"" }
        let mirror = Mirror(reflecting: value)
        guard mirror.displayStyle == .collection else { return number(value) }
        var out = mirror.children.prefix(shownElements).map { number($0.value) }.joined(separator: ", ")
        let more = mirror.children.count - shownElements
        if more > 0 { out += " (+\(more) more)" }
        return "[\(out)]"
    }

    private static func number(_ value: Any) -> String {
        if let f = value as? Float { return f.isFinite ? String(format: "%.5g", Double(f)) : "\(f)" }
        if let d = value as? Double { return d.isFinite ? String(format: "%.5g", d) : "\(d)" }
        return String(describing: value)
    }

    /// The bytes as text, when the field's name says so and all up to the first NUL is printable ASCII.
    private static func text(_ bytes: [UInt8], name: String) -> String? {
        let lower = name.lowercased()
        guard ["text", "name", "id", "callsign"].contains(where: { lower.contains($0) }) else { return nil }
        let head = bytes.prefix { $0 != 0 }
        guard head.allSatisfy({ $0 >= 32 && $0 < 127 }) else { return nil }
        if head.isEmpty, bytes.contains(where: { $0 != 0 }) { return nil }
        return MAVString.decode(bytes)
    }
}
