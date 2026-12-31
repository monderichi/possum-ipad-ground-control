// The sheets of the Parameters screen: edit one value, pick a saved file, compare a file with the vehicle.
// Clean-room implementation from docs/cleanroom/Screen-ParamEditViews.md; see docs/CLEANROOM_LOG.md.

import MAVLinkKit
import SwiftUI

/// A value as text: whole numbers in full, without decimals, exponent or grouping separator (BUG-036).
private func paramText(_ value: Float) -> String {
    if value.isFinite, value == value.rounded(), abs(value) < 1e18 { return String(Int64(value)) }
    return ParamFile.formatValue(value)
}

private struct ParamArmedWarning: View {
    let message: String
    @Environment(\.gcsTheme) private var theme

    var body: some View {
        Section {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.headline).foregroundColor(theme.redText)
        }
    }
}

// MARK: - Editor

struct ParamEditView: View {
    let param: ParamEntry

    @EnvironmentObject private var store: ParameterStore
    @EnvironmentObject private var vehicle: VehicleModel
    @Environment(\.gcsTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    @State private var text: String
    @State private var shownValue: Float
    @State private var outOfRange: Float?
    @State private var note: String?

    init(param: ParamEntry) {
        self.param = param
        _text = State(initialValue: paramText(param.value))
        _shownValue = State(initialValue: param.value)
    }

    private var entry: ParamEntry { store.params[param.name] ?? param }
    private var meta: ParamMeta? { store.metadata[param.name] }

    /// The typed number; comma or point, finite only (BUG-020: a non-finite PARAM_SET only times out).
    private var typed: Float? {
        guard let d = DecimalDraft.parse(text) else { return nil }
        let f = Float(d)
        return f.isFinite ? f : nil
    }

    private var canWrite: Bool {
        guard let value = typed, !vehicle.armed, store.isAttached, meta?.readOnly != true else { return false }
        return !ParameterSession.same(entry.value, value, isInteger: entry.isInteger)
    }

    var body: some View {
        NavigationStack {
            Form {
                if vehicle.armed {
                    ParamArmedWarning(message: "The vehicle is armed. Disarm it to write parameters.")
                }
                valueSection
                if let meta, !meta.values.isEmpty { optionSection(meta.values) }
                if let meta, !meta.bits.isEmpty { bitSection(meta.bits) }
                descriptionSection
            }
            .gcsFormStyle()
            .navigationTitle(param.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        store.refresh(param.name)
                    } label: { Label("Read again", systemImage: "arrow.clockwise") }
                        .disabled(!store.isAttached)
                }
            }
            // By bit pattern: NaN is never equal to itself and would count as a change on every redraw (P-09).
            .onChange(of: entry.value.bitPattern) { bits in
                let value = Float(bitPattern: bits)
                // Follow the vehicle only while the pilot has not typed something else.
                if text == paramText(shownValue) { text = paramText(value) }
                shownValue = value
            }
            .alert("Outside the normal range", isPresented: Binding(get: { outOfRange != nil },
                                                                   set: { if !$0 { outOfRange = nil } }),
                   presenting: outOfRange) { value in
                Button("Write anyway", role: .destructive) { write(value) }
                Button("Cancel", role: .cancel) {}
            } message: { value in
                Text(verbatim: "\(param.name) = \(paramText(value)). The normal range is \(rangeText ?? "unknown").")
            }
        }
    }

    private var rangeText: String? {
        meta?.range.map { "\(paramText(Float($0.lowerBound))) to \(paramText(Float($0.upperBound)))" }
    }

    /// Compared as Float, so that a value at a limit like 0.1 does not count as outside.
    private func isOutOfRange(_ value: Float) -> Bool {
        guard let range = meta?.range else { return false }
        return value < Float(range.lowerBound) || value > Float(range.upperBound)
    }

    private var valueSection: some View {
        Section("Value") {
            LabeledContent("On the vehicle") {
                Text(verbatim: [paramText(entry.value), meta?.units ?? ""].filter { !$0.isEmpty }.joined(separator: " "))
                    .monospacedDigit()
            }
            if let label = meta?.label(for: entry.value) {
                LabeledContent("Meaning") { Text(verbatim: label) }
            }
            HStack {
                Text("New value")
                TextField("Value", text: $text)
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.trailing)
                if let step = meta?.increment, step.isFinite, step > 0 {
                    Stepper("Step", onIncrement: { nudge(by: step, up: true) },
                            onDecrement: { nudge(by: step, up: false) })
                        .labelsHidden()
                }
            }
            if typed == nil {
                Text("This is not a number.").foregroundColor(theme.redText)
            } else if let value = typed, isOutOfRange(value) {
                Text(verbatim: "Outside the normal range (\(rangeText ?? "")).").foregroundColor(theme.amberText)
            }
            if store.pendingNames.contains(param.name) {
                HStack {
                    ProgressView()
                    Text("Waiting for the vehicle's answer…")
                }
            }
            if let note { Text(note).foregroundColor(theme.redText) }
            Button {
                guard let value = typed else { return }
                if isOutOfRange(value) { outOfRange = value } else { write(value) }
            } label: { Label("Write to vehicle", systemImage: "square.and.arrow.up") }
                .disabled(!canWrite)
        }
    }

    private func optionSection(_ options: [ParamMeta.Option]) -> some View {
        let value = typed
        let listed = options.contains { Float($0.code) == value }
        return Section("Options") {
            if let value, !listed {
                optionRow("Custom value: \(paramText(value))", selected: true) {}
            }
            // By position: the codes come from a downloaded file and may repeat.
            ForEach(Array(options.enumerated()), id: \.offset) { item in
                let code = Float(item.element.code)
                optionRow("\(paramText(code)): \(item.element.label)", selected: code == value) {
                    text = paramText(code)
                }
            }
        }
    }

    private func optionRow(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(verbatim: title).foregroundColor(theme.text)
                Spacer()
                if selected { Image(systemName: "checkmark") }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The typed value as a set of 32 bits, or nil when switching a bit would silently drop others.
    private var mask: UInt32? {
        guard let d = DecimalDraft.parse(text), d >= 0, d <= Double(UInt32.max), d == d.rounded() else { return nil }
        return UInt32(d)
    }

    private func bitSection(_ bits: [ParamMeta.Option]) -> some View {
        let mask = self.mask
        return Section("Bits") {
            if mask == nil {
                Text("This value is not a whole number from 0 to 4294967295, so the switches are off. Edit the number above.")
                    .font(.footnote).foregroundColor(theme.amberText)
            }
            ForEach(Array(bits.enumerated()), id: \.offset) { item in
                bitRow(item.element, mask: mask)
            }
        }
    }

    private func bitRow(_ bit: ParamMeta.Option, mask: UInt32?) -> some View {
        // FA-04: bit numbers from a downloaded file are not trusted.
        let number: Int? = bit.code >= 0 && bit.code <= 31 && bit.code == bit.code.rounded() ? Int(bit.code) : nil
        let flag: UInt32 = number.map { UInt32(1) << $0 } ?? 0
        let isOn = Binding<Bool>(
            get: { (mask ?? 0) & flag != 0 },
            set: { on in
                guard let mask, flag != 0 else { return }
                text = String(on ? mask | flag : mask & ~flag)
            })
        return Toggle(isOn: isOn) {
            Text(verbatim: number.map { "\($0): \(bit.label)" } ?? bit.label)
        }
        .disabled(mask == nil || number == nil)
    }

    private var descriptionSection: some View {
        Section("Description") {
            if let meta {
                if !meta.displayName.isEmpty { Text(verbatim: meta.displayName).font(.headline) }
                if !meta.summary.isEmpty { Text(verbatim: meta.summary) }
                if let units = meta.units, !units.isEmpty { LabeledContent("Units", value: units) }
                if let range = rangeText { LabeledContent("Range", value: range) }
                if let step = meta.increment, step.isFinite {
                    LabeledContent("Increment", value: paramText(Float(step)))
                }
                if meta.rebootRequired { Label("Takes effect after a reboot", systemImage: "power") }
                if meta.readOnly { Label("Read only", systemImage: "lock") }
                ParamDocsAttribution()
            } else if store.metadata.isEmpty {
                Text("No parameter descriptions on this iPad. Download them on the Parameters screen or in Planner settings.")
                    .foregroundColor(theme.muted)
            } else {
                Text("This parameter has no description.").foregroundColor(theme.muted)
            }
        }
    }

    /// The next multiple of the increment from the typed value (or the vehicle's).
    private func nudge(by step: Double, up: Bool) {
        let base = Double(typed ?? entry.value)
        guard base.isFinite else { return }
        let steps = base / step
        // A Float value sits a little beside the multiple it stands for.
        let slack = max(1e-6, abs(steps) * 2e-7)
        let next = up ? (steps + slack).rounded(.down) + 1 : (steps - slack).rounded(.up) - 1
        let result = Float(next * step)
        if result.isFinite { text = paramText(result) }
    }

    private func write(_ value: Float) {
        // P-11: the vehicle can be armed from the transmitter while the question is open.
        guard !vehicle.armed else {
            note = "Not written: the vehicle is armed. Disarm first."
            return
        }
        guard store.isAttached, meta?.readOnly != true else {
            note = "Not written: there is no link to the vehicle."
            return
        }
        store.set(param.name, value)
        dismiss()
    }
}

// MARK: - File picker

struct ParamFilePicker: View {
    let files: [URL]
    let onPick: (URL) -> Void
    let onBrowse: () -> Void
    var title = "Load parameters"
    var folderName = "params"
    var fileKind = ".param"

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Saved on this iPad, newest first") {
                    if files.isEmpty {
                        Text("The folder \(folderName) of Possum Pilot has no \(fileKind) files.").foregroundColor(.secondary)
                    }
                    ForEach(files, id: \.self) { url in
                        Button {
                            onPick(url)
                        } label: {
                            Text(verbatim: url.lastPathComponent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                    }
                }
                Section {
                    Button(action: onBrowse) {
                        Label("Browse Files…", systemImage: "folder")
                    }
                }
            }
            .gcsFormStyle()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Compare

struct ParamCompareView: View {
    let fileName: String
    let values: [String: Float]

    @EnvironmentObject private var store: ParameterStore
    @EnvironmentObject private var vehicle: VehicleModel
    @Environment(\.gcsTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    @State private var ticked: Set<String> = []
    @State private var ticksSet = false
    @State private var refused: String?

    var body: some View {
        let diff = store.differences(from: values)
        let selected = diff.changes.filter { ticked.contains($0.name) }
        return NavigationStack {
            Form {
                if vehicle.armed {
                    ParamArmedWarning(message: "The vehicle is armed. Disarm it to write parameters.")
                }
                if let refused {
                    Section { Text(verbatim: refused).foregroundColor(theme.redText) }
                }
                summary(diff)
                if !diff.changes.isEmpty {
                    Section("Differences (vehicle → file)") {
                        ForEach(diff.changes) { row($0) }
                    }
                }
            }
            .gcsFormStyle()
            .navigationTitle("Compare")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        write(selected)
                    } label: { Text(verbatim: "Write \(selected.count)") }
                        .disabled(vehicle.armed || selected.isEmpty)
                }
            }
            .onAppear {
                // Once only: later store updates must not undo the pilot's choices.
                guard !ticksSet else { return }
                ticksSet = true
                ticked = Set(diff.changes.map { $0.name }.filter { store.isRestorable($0) })
            }
        }
    }

    private func summary(_ diff: (changes: [ParameterStore.Difference], unknown: [String])) -> some View {
        Section {
            Text(verbatim: fileName).font(.headline)
            Text(verbatim: "\(values.count) parameters in the file, \(diff.changes.count) differ from the vehicle.")
            if !diff.unknown.isEmpty {
                let names = diff.unknown.prefix(8).joined(separator: ", ")
                Text(verbatim: "\(diff.unknown.count) are unknown to this vehicle and will be skipped: \(names)"
                     + (diff.unknown.count > 8 ? ", …" : ""))
                    .foregroundColor(theme.muted)
            }
            if diff.changes.contains(where: { !store.isRestorable($0.name) }) {
                Text("System ID, device IDs, counters and read-only values start unticked: they belong to one vehicle. "
                     + "Another vehicle's values can cut the link or hide the compass.")
                    .font(.footnote).foregroundColor(theme.amberText)
            }
        }
    }

    private func row(_ d: ParameterStore.Difference) -> some View {
        let on = ticked.contains(d.name)
        return Button {
            if on { ticked.remove(d.name) } else { ticked.insert(d.name) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                Text(verbatim: d.name).font(.system(.body, design: .monospaced)).foregroundColor(theme.text).fixedSize()
                if store.metadata[d.name]?.rebootRequired == true {
                    Image(systemName: "power").foregroundColor(theme.amberText).accessibilityLabel("Reboot needed")
                }
                Spacer()
                Text(verbatim: "\(paramText(d.current)) → \(paramText(d.file))").monospacedDigit().foregroundColor(theme.text)
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func write(_ selected: [ParameterStore.Difference]) {
        let changes = Dictionary(selected.map { ($0.name, $0.file) }, uniquingKeysWith: { a, _ in a })
        // The store refuses when armed (P-11) or in replay and demo, and gives the reason in the banner.
        if store.setMany(changes, reason: "load") {
            dismiss()
        } else {
            refused = store.banner ?? "Nothing was written."
        }
    }
}
