// Setup › Backups & diff: parameter snapshots, what differs from the vehicle now, and restoring those values.
// Clean-room implementation from docs/cleanroom/Screen-SetupBackupsPage.md; see docs/CLEANROOM_LOG.md.

import MAVLinkKit
import SwiftUI

/// A saved file, read once. The counts are those of the last time the list was built.
private struct Snapshot: Identifiable {
    let url: URL
    let values: [String: Float]
    let meta: [String: String]
    var changes: [ParameterStore.Difference] = []
    var unknown = 0
    var mismatch: [String] = []

    var id: URL { url }
    var name: String { url.deletingPathExtension().lastPathComponent }
    var isAuto: Bool { ParameterStore.isAutoBackup(url) }

    var vehicleText: String {
        if meta["fw"] == nil, meta["sysid"] == nil, meta["frame_class"] == nil { return "No vehicle information in this file" }
        return "\(meta["fw"] ?? "?") · system \(meta["sysid"] ?? "?") · frame class \(meta["frame_class"] ?? "?")"
    }

    var warning: String? {
        mismatch.isEmpty ? nil : "From a different vehicle: \(mismatch.joined(separator: ", "))."
    }
}

private struct DiffSheet: Identifiable {
    let snapshot: Snapshot
    var id: URL { snapshot.url }
}

struct BackupsPage: View {
    @EnvironmentObject private var params: ParameterStore
    @EnvironmentObject private var vehicle: VehicleModel
    @Environment(\.gcsTheme) private var theme

    @State private var snapshots: [Snapshot] = []
    @State private var note: String?
    @State private var sheet: DiffSheet?
    @State private var question: Snapshot?
    @State private var generation = 0

    /// Restoring needs a complete download, otherwise the comparison and the automatic snapshot are incomplete.
    private var complete: Bool {
        if case .complete = params.downloadState { return true }
        return false
    }

    var body: some View {
        Form {
            Section {
                Text("Backups & diff").font(.headline).accessibilityIdentifier("setup.backups")
                Text("Before every bulk write the app saves a full copy of the parameters. The newest "
                     + "\(ParameterStore.maxAutoBackups) automatic copies are kept.")
                    .font(.footnote).foregroundColor(theme.muted)
                Button {
                    takeSnapshot()
                } label: { Label("Take a snapshot", systemImage: "camera") }
                    .disabled(params.params.isEmpty)
                if !complete {
                    Text("Download all parameters to compare and restore.").foregroundColor(theme.amberText)
                }
                if let note { Text(verbatim: note) }
                if let banner = params.banner {
                    Text(verbatim: banner).font(.footnote).foregroundColor(theme.muted)
                }
            }
            Section("Snapshots, newest first") {
                if snapshots.isEmpty {
                    Text("No snapshots yet.").foregroundColor(theme.muted)
                }
                ForEach(snapshots) { row($0) }
            }
        }
        .onAppear { reload() }
        .onChange(of: complete) { _ in reload() }
        .onChange(of: params.metadata.count) { _ in reload() }
        .sheet(item: $sheet) { item in
            BackupDiffView(name: item.snapshot.name, changes: item.snapshot.changes)
        }
        // A String, not a localised key: no grouping separator in the number (BUG-036).
        .alert("Restore " + String(question?.changes.count ?? 0) + " values?",
               isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }),
               presenting: question) { snapshot in
            Button("Restore " + String(snapshot.changes.count) + " values", role: .destructive) { restore(snapshot) }
            Button("Cancel", role: .cancel) {}
        } message: { snapshot in
            Text(verbatim: questionText(snapshot))
        }
    }

    private func row(_ s: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: s.name).font(.system(size: 14, weight: .bold))
                Spacer()
                Text(s.isAuto ? "Automatic" : "Manual")
                    .font(.system(size: 10, weight: .heavy)).foregroundColor(theme.skyText)
                    .lineLimit(1).fixedSize()
            }
            Text(verbatim: s.vehicleText).font(.caption).foregroundColor(theme.muted)
            if let warning = s.warning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundColor(theme.amberText)
            }
            Text(verbatim: countText(s)).font(.caption)
            HStack(spacing: 8) {
                Button("Show differences") { sheet = DiffSheet(snapshot: compared(s)) }
                    .buttonStyle(GCSButtonStyle())
                    .disabled(!complete || s.changes.isEmpty)
                Button("Restore") { ask(s) }
                    .buttonStyle(GCSButtonStyle(.danger))
                    .disabled(!complete || s.changes.isEmpty || vehicle.armed || params.params.isEmpty)
            }
            .fixedSize()
        }
        .padding(.vertical, 2)
    }

    private func countText(_ s: Snapshot) -> String {
        var text = "\(s.values.count) parameters"
        if complete {
            text += " · \(s.changes.count) would be restored"
            if s.unknown > 0 { text += " · \(s.unknown) not on this vehicle" }
        }
        return text
    }

    // MARK: list

    private func reload() {
        generation += 1
        let wanted = generation
        let files = params.savedFiles()
        let store = params
        // Dozens of files of some 30 KB each: read them off the main thread.
        DispatchQueue.global(qos: .userInitiated).async {
            let read: [Snapshot] = files.compactMap { url in
                guard let values = store.readSnapshot(url) else { return nil }
                return Snapshot(url: url, values: values, meta: store.readSnapshotMeta(url))
            }
            DispatchQueue.main.async {
                guard wanted == generation else { return }
                snapshots = read.map { compared($0) }
            }
        }
    }

    /// The snapshot against the vehicle as it is now: only what a restore would write (P-07, NT-02, NT-06).
    private func compared(_ s: Snapshot) -> Snapshot {
        var out = s
        let diff = params.differences(from: s.values)
        out.changes = diff.changes.filter { params.isRestorable($0.name) }
        out.unknown = diff.unknown.count
        out.mismatch = mismatch(s.meta)
        return out
    }

    /// A difference counts only when both sides are known.
    private func mismatch(_ meta: [String: String]) -> [String] {
        var out: [String] = []
        func check(_ label: String, _ file: String?, _ now: String?) {
            if let file, let now, file != now { out.append("\(label) \(file) (now \(now))") }
        }
        // P-09: finiteInt gives nil for NaN or huge values from the vehicle.
        let sysid = finiteInt(ParamFile.systemID { params.params[$0]?.value })
        let frame = finiteInt(params.params["FRAME_CLASS"]?.value)
        check("firmware", meta["fw"], params.firmware)
        check("system ID", meta["sysid"], sysid.map { String($0) })
        check("frame class", meta["frame_class"], frame.map { String($0) })
        return out
    }

    // MARK: actions

    private func takeSnapshot() {
        do {
            let url = try params.save(note: "Snapshot made by hand")
            note = "Saved \(url.lastPathComponent)."
        } catch {
            note = "Not saved: \(error.localizedDescription)"
        }
        reload()
    }

    private func ask(_ s: Snapshot) {
        // The vehicle's values may have changed since the list was built.
        let now = compared(s)
        if let i = snapshots.firstIndex(where: { $0.id == s.id }) { snapshots[i] = now }
        if now.changes.isEmpty {
            note = "Nothing to restore: the vehicle already has these values."
        } else {
            question = now
        }
    }

    private func questionText(_ s: Snapshot) -> String {
        var text = "\(s.changes.count) values will be written from \(s.name) (\(s.vehicleText))."
        if let warning = s.warning {
            text += "\n\n\(warning) Settings of another airframe can make this one unflyable."
        }
        text += "\n\nSystem and device IDs, counters and read-only values are skipped. Some values need a reboot."
        return text
    }

    private func restore(_ s: Snapshot) {
        // P-11: the vehicle can be armed from the transmitter while the question is open.
        guard !vehicle.armed else {
            note = "Nothing was restored: the vehicle is armed."
            return
        }
        guard complete else {
            note = "Nothing was restored: the parameter download is not complete."
            return
        }
        let values = Dictionary(s.changes.map { ($0.name, $0.file) }, uniquingKeysWith: { a, _ in a })
        let before = Set(params.savedFiles().filter { ParameterStore.isAutoBackup($0) })
        guard params.setMany(values, reason: "restore") else {
            // Armed, or replay and demo (FA-02): the store knows which.
            note = "Nothing was restored. \(params.banner ?? "")"
            return
        }
        // A failed backup does not stop the store's write, so only a file that exists is mentioned.
        let backup = params.savedFiles().first { ParameterStore.isAutoBackup($0) && !before.contains($0) }
        note = "Restoring \(values.count) values from \(s.name). Failures are reported as they arrive. "
            + (backup.map { "The values from before are in \($0.lastPathComponent)." }
               ?? "No backup of the values from before was saved.")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { reload() }
    }
}

private struct BackupDiffView: View {
    let name: String
    let changes: [ParameterStore.Difference]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Vehicle now → \(name)") {
                    ForEach(changes) { d in
                        HStack {
                            Text(verbatim: d.name).font(.system(.body, design: .monospaced)).fixedSize()
                            Spacer()
                            Text(verbatim: "\(ParamFile.formatValue(d.current)) → \(ParamFile.formatValue(d.file))")
                                .monospacedDigit()
                        }
                    }
                }
            }
            .gcsFormStyle()
            .navigationTitle("Differences")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}
