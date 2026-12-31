// The raw parameter list: search, filter, download, save, load and reboot; locked in Novice mode.
// Clean-room implementation from docs/cleanroom/Screen-ParametersView.md; see docs/CLEANROOM_LOG.md.

import MAVLinkKit
import SwiftUI
import UniformTypeIdentifiers

struct ParametersView: View {
    var onOpenNovice: () -> Void = {}

    @Environment(\.gcsTheme) private var theme
    @ObservedObject private var pilot = PilotSettings.shared

    var body: some View {
        Group {
            // The browser and every sheet of it leave the hierarchy when the pilot level changes to Novice.
            if pilot.novice {
                ParamLockPanel(onOpenNovice: onOpenNovice)
            } else {
                ParamBrowser()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundColor(theme.text)
        .background(theme.bg)
    }
}

// MARK: - Novice lock

private struct ParamLockPanel: View {
    let onOpenNovice: () -> Void
    @Environment(\.gcsTheme) private var theme
    @State private var confirm = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 44, weight: .bold)).foregroundColor(theme.greenText)
                Text("Raw parameters are locked in Novice mode")
                    .font(.system(size: 18, weight: .heavy)).multilineTextAlignment(.center)
                Text("Changing them by hand can disable failsafes or reverse motors.")
                    .font(.system(size: 13)).foregroundColor(theme.muted).multilineTextAlignment(.center)
                Button("Back to Novice Academy", action: onOpenNovice)
                    .buttonStyle(GCSButtonStyle(.success))
                Button("Switch to Pro mode") { confirm = true }
                    .buttonStyle(GCSButtonStyle())
            }
            .padding(24)
            .frame(maxWidth: 440)
            .gcsCard()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("params.lock")
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .alert("Switch to Pro mode?", isPresented: $confirm) {
            Button("Show raw parameters", role: .destructive) { PilotSettings.shared.novice = false }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Pro mode shows every raw parameter and removes the beginner guard rails.")
        }
    }
}

// MARK: - Filters

private enum ParamQuickFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case tuning = "Tuning"
    case battery = "Battery"
    case fence = "Fence"
    case link = "ELRS / stream rates"
    var id: String { rawValue }

    func matches(_ name: String) -> Bool {
        switch self {
        case .all: return true
        case .tuning: return ["ATC_", "PSC_", "INS_HNTCH", "MOT_"].contains { name.hasPrefix($0) }
        case .battery: return name.hasPrefix("BATT")
        case .fence: return name.hasPrefix("FENCE_")
        case .link:
            // SR0_... up to 4.6, MAV1_... from 4.7 (BUG-034). SERVO and SRV_ are not stream rates.
            if name.hasPrefix("MAV") || name.hasPrefix("SERIAL") { return true }
            return name.hasPrefix("SR") && (name.dropFirst(2).first?.isNumber ?? false)
        }
    }
}

/// Sorted names and prefix counts, built once per parameter set rather than on every redraw.
private struct ParamIndex {
    var names: [String] = []
    var prefixes: [String] = []
    var counts: [String: Int] = [:]

    init() {}

    init(_ keys: [String]) {
        names = keys.sorted()
        for name in names { counts[Self.prefix(of: name), default: 0] += 1 }
        prefixes = counts.keys.sorted()
    }

    static func prefix(of name: String) -> String {
        String(name.prefix { $0 != "_" })
    }
}

// MARK: - Sheets

private enum ParamSheet: Identifiable {
    case editor(ParamEntry)
    case files([URL])
    case compare(String, [String: Float])

    var id: String {
        switch self {
        case .editor(let p): return "editor-\(p.name)"
        case .files: return "files"
        case .compare(let file, _): return "compare-\(file)"
        }
    }
}

/// What to do once the file picker sheet is gone: iPadOS can drop a presentation that starts while another closes.
private enum AfterPicker {
    case load(URL)
    case browse
}

private struct ParamNotice {
    let title: String
    let message: String
}

// MARK: - Normal screen

private struct ParamBrowser: View {
    @EnvironmentObject private var store: ParameterStore
    @EnvironmentObject private var commands: CommandCenter
    @Environment(\.gcsTheme) private var theme
    @Environment(\.gcsWindow) private var window

    @State private var search = ""
    @State private var quick = ParamQuickFilter.all
    @State private var chosenPrefix: String?
    @State private var index = ParamIndex()
    @State private var armed = false
    @State private var sheet: ParamSheet?
    @State private var afterPicker: AfterPicker?
    @State private var importing = false
    @State private var confirmReboot = false
    @State private var notice: ParamNotice?

    /// The chosen prefix, or nil (all) when the current vehicle has no such prefix.
    private var prefix: String? {
        chosenPrefix.flatMap { index.counts[$0] == nil ? nil : $0 }
    }

    private var filtered: [String] {
        let needle = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let prefix = self.prefix
        return index.names.filter { name in
            guard quick.matches(name) else { return false }
            if let prefix, ParamIndex.prefix(of: name) != prefix { return false }
            if needle.isEmpty || name.lowercased().contains(needle) { return true }
            guard let meta = store.metadata[name] else { return false }
            return meta.displayName.lowercased().contains(needle) || meta.summary.lowercased().contains(needle)
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            tools
            filters
            if store.isAttached {
                ParamDocsBar(firmware: store.firmware, hasDescriptions: !store.metadata.isEmpty)
            }
            messages
            content
        }
        .padding(.top, 10)
        .onReceive(store.$params) { params in
            if params.count != index.names.count { index = ParamIndex(Array(params.keys)) }
        }
        .modifier(ParamPresentations(sheet: $sheet, afterPicker: $afterPicker, importing: $importing,
                                     confirmReboot: $confirmReboot, notice: $notice, armed: $armed))
    }

    // MARK: tools

    private var tools: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                searchField
                toolButtons.modifier(IconOnlyWhenNarrow(on: window.isCompact))
            }
            progress
        }
        .padding(.horizontal, 14)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundColor(theme.muted)
            TextField("Search name or description", text: $search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if !search.isEmpty {
                Button {
                    search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundColor(theme.muted).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 34)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.input))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(theme.border, lineWidth: 1))
    }

    private var toolButtons: some View {
        HStack(spacing: 6) {
            Button {
                store.download()
            } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                .disabled(!store.isAttached)
            Button {
                save()
            } label: { Label("Save", systemImage: "square.and.arrow.down") }
                .disabled(store.params.isEmpty)
            Button {
                sheet = .files(store.savedFiles())
            } label: { Label("Load", systemImage: "folder") }
                .disabled(store.params.isEmpty)
            Button {
                confirmReboot = true
            } label: { Label("Reboot", systemImage: "power") }
                .disabled(!commands.isAttached || armed)
        }
        .buttonStyle(GCSButtonStyle())
        .fixedSize()
    }

    private var progress: some View {
        HStack(spacing: 10) {
            downloadStatus
            Spacer(minLength: 0)
            let writing = store.queuedWrites + store.pendingNames.count
            if writing > 0 {
                ProgressView().scaleEffect(0.7)
                Text(verbatim: "Writing: \(writing)").foregroundColor(theme.amberText)
            }
        }
        .font(.system(size: 12, weight: .semibold))
    }

    @ViewBuilder private var downloadStatus: some View {
        if case .downloading(let received, let total?) = store.downloadState, total > 0 {
            ProgressView(value: Double(min(max(received, 0), total)), total: Double(total))
                .frame(maxWidth: 220)
        }
        // Verbatim: a grouping separator would read "1.500" as 1.5 in some locales (BUG-036).
        Text(verbatim: statusText).foregroundColor(theme.muted)
    }

    private var statusText: String {
        switch store.downloadState {
        case .downloading(let received, let total?): return "\(received)/\(total)"
        case .downloading: return "Requesting the parameter list…"
        case .failed(let received, let total):
            let all = total.map { String($0) } ?? "?"
            return "Download incomplete: \(received) of \(all). Refresh tries again."
        case .complete(let total): return "\(total) parameters"
        case .idle: return store.params.isEmpty ? "No parameters yet" : "\(store.params.count) parameters"
        }
    }

    private func save() {
        do {
            let url = try store.save()
            notice = ParamNotice(title: "Saved",
                                 message: "\(store.params.count) parameters in \(url.lastPathComponent), "
                                     + "in the Files app under Possum Pilot › params.")
        } catch {
            notice = ParamNotice(title: "Not saved", message: error.localizedDescription)
        }
    }

    // MARK: filters and messages

    private var filters: some View {
        HStack(spacing: 8) {
            if window.isCompact { prefixMenu }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ParamQuickFilter.allCases) { f in
                        Button {
                            quick = f
                        } label: { Text(f.rawValue).lineLimit(1) }
                            .buttonStyle(GCSButtonStyle(quick == f ? .primary : .normal))
                            .accessibilityAddTraits(quick == f ? .isSelected : [])
                    }
                }
            }
        }
        .padding(.horizontal, 14)
    }

    private var prefixMenu: some View {
        Steady(key: [prefix ?? "", chosenPrefix ?? "", index.prefixes, index.counts, theme.isDark]) {
            Menu {
                Picker("Group", selection: Binding(get: { prefix }, set: { chosenPrefix = $0 })) {
                    Text(verbatim: "All (\(index.names.count))").tag(String?.none)
                    ForEach(index.prefixes, id: \.self) { p in
                        Text(verbatim: "\(p) (\(index.counts[p] ?? 0))").tag(String?.some(p))
                    }
                }
            } label: {
                Label(prefix ?? "All groups", systemImage: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 12, weight: .bold))
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 32)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.card))
                    .contentShape(Rectangle())
            }
        }
        .equatable()
        .fixedSize()
        .accessibilityIdentifier("params.groupMenu")
    }

    @ViewBuilder private var messages: some View {
        if let banner = store.banner {
            Button {
                store.banner = nil
            } label: {
                HStack {
                    Text(verbatim: banner).multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName: "xmark")
                }
                .font(.system(size: 13, weight: .semibold))
                .padding(10)
                .gcsCard(radius: 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14)
        }
        if store.rebootNeeded {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(theme.amberText)
                Text("A changed parameter takes effect only after a reboot.")
                Spacer()
                Button("Reboot") { confirmReboot = true }
                    .buttonStyle(GCSButtonStyle(.amber))
                    .disabled(!commands.isAttached || armed)
            }
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 14)
        }
    }

    // MARK: list

    @ViewBuilder private var content: some View {
        if store.params.isEmpty {
            emptyState
        } else {
            HStack(spacing: 0) {
                if !window.isCompact {
                    prefixList.frame(width: 190)
                    Divider()
                }
                parameterList
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            if !store.isAttached {
                Text("No vehicle is connected, so there are no parameters to show.")
            } else {
                if case .downloading = store.downloadState { ProgressView() }
                Text(verbatim: statusText)
            }
        }
        .foregroundColor(theme.muted)
        .multilineTextAlignment(.center)
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var prefixList: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                prefixRow(nil, "All", index.names.count)
                ForEach(index.prefixes, id: \.self) { p in
                    prefixRow(p, p, index.counts[p] ?? 0)
                }
            }
            .padding(8)
        }
    }

    private func prefixRow(_ value: String?, _ title: String, _ count: Int) -> some View {
        Button {
            chosenPrefix = value
        } label: {
            HStack {
                Text(verbatim: title).lineLimit(1)
                Spacer()
                Text(verbatim: String(count)).foregroundColor(theme.muted)
            }
            .font(.system(size: 12, weight: .bold, design: .monospaced))
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8).fill(prefix == value ? GCSAccent.sky.opacity(0.22) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(prefix == value ? .isSelected : [])
    }

    private var parameterList: some View {
        let names = filtered
        return ScrollView {
            LazyVStack(spacing: 0) {
                if names.isEmpty {
                    Text("No parameter matches.").foregroundColor(theme.muted).padding()
                }
                ForEach(names, id: \.self) { name in
                    if let entry = store.params[name] {
                        ParamListRow(entry: entry, meta: store.metadata[name],
                                     pending: store.pendingNames.contains(name)) { sheet = .editor(entry) }
                        Divider()
                    }
                }
            }
            .padding(.horizontal, 14)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

private struct ParamListRow: View {
    let entry: ParamEntry
    let meta: ParamMeta?
    let pending: Bool
    let onEdit: () -> Void
    @Environment(\.gcsTheme) private var theme

    private var valueText: String {
        let value = ParamFile.formatValue(entry.value)
        guard let unit = meta?.units, !unit.isEmpty else { return value }
        return "\(value) \(unit)"
    }

    var body: some View {
        // A tap gesture, not a Button around the row: the name has to stay its own text element for the UI tests.
        HStack(alignment: .center, spacing: 10) {
            description
            Spacer(minLength: 4)
            value
            if pending { ProgressView().scaleEffect(0.8) }
            Button("Edit", action: onEdit)
                .buttonStyle(GCSButtonStyle())
                .fixedSize()
                .accessibilityLabel("Edit \(entry.name)")
        }
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .onTapGesture(perform: onEdit)
    }

    private var description: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: entry.name)
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .fixedSize()
            if let meta, !meta.displayName.isEmpty {
                Text(verbatim: meta.displayName).font(.system(size: 11)).foregroundColor(theme.muted).lineLimit(2)
            }
            if let range = meta?.range {
                Text(verbatim: "Range \(ParamFile.formatValue(Float(range.lowerBound))) to "
                     + ParamFile.formatValue(Float(range.upperBound)))
                    .font(.system(size: 11)).foregroundColor(theme.muted).lineLimit(1)
            }
            if meta?.rebootRequired == true {
                Label("Reboot needed", systemImage: "power")
                    .font(.system(size: 10, weight: .bold)).foregroundColor(theme.amberText)
                    .lineLimit(1).fixedSize()
            }
        }
    }

    private var value: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(verbatim: valueText)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .lineLimit(1).fixedSize()
            if let label = meta?.label(for: entry.value) {
                Text(verbatim: label).font(.system(size: 11)).foregroundColor(theme.skyText)
                    .lineLimit(1).frame(maxWidth: 160, alignment: .trailing)
            }
        }
    }
}

// MARK: - Sheets and dialogs

/// Everything presented over the list. It is the only part that observes the vehicle, so telemetry does not redraw the list.
private struct ParamPresentations: ViewModifier {
    @Binding var sheet: ParamSheet?
    @Binding var afterPicker: AfterPicker?
    @Binding var importing: Bool
    @Binding var confirmReboot: Bool
    @Binding var notice: ParamNotice?
    @Binding var armed: Bool

    @EnvironmentObject private var store: ParameterStore
    @EnvironmentObject private var vehicle: VehicleModel
    @EnvironmentObject private var commands: CommandCenter

    func body(content: Content) -> some View {
        content
            .onReceive(vehicle.$armed) { armed = $0 }
            .sheet(item: $sheet, onDismiss: continueAfterPicker) { item in
                sheetView(item)
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [UTType.item]) { result in
                switch result {
                case .success(let url): load(url)
                case .failure(let error):
                    notice = ParamNotice(title: "File not read", message: error.localizedDescription)
                }
            }
            .background(
                // Its own view: two alerts on one view can hide each other.
                Color.clear.alert("Reboot the autopilot?", isPresented: $confirmReboot) {
                    Button("Reboot", role: .destructive) { reboot() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("The vehicle must be disarmed. The link drops for a few seconds, then the parameters are downloaded again.")
                }
            )
            .alert(notice?.title ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(verbatim: notice?.message ?? "")
            }
    }

    @ViewBuilder private func sheetView(_ item: ParamSheet) -> some View {
        switch item {
        case .editor(let entry):
            ParamEditView(param: entry)
                .environmentObject(store)
                .environmentObject(vehicle)
        case .files(let files):
            ParamFilePicker(files: files, onPick: { url in
                afterPicker = .load(url)
                sheet = nil
            }, onBrowse: {
                afterPicker = .browse
                sheet = nil
            })
        case .compare(let file, let values):
            ParamCompareView(fileName: file, values: values)
                .environmentObject(store)
                .environmentObject(vehicle)
        }
    }

    private func continueAfterPicker() {
        guard let next = afterPicker else { return }
        afterPicker = nil
        switch next {
        case .load(let url): load(url)
        case .browse: importing = true
        }
    }

    /// Reading only: nothing is written before the compare sheet's button.
    private func load(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            notice = ParamNotice(title: "File not read", message: "\(name) could not be read.")
            return
        }
        let values = ParamFile.parse(text)
        guard !values.isEmpty else {
            notice = ParamNotice(title: "No parameters", message: "\(name) contains no parameters.")
            return
        }
        sheet = .compare(name, values)
    }

    private func reboot() {
        // The transmitter can arm the vehicle while the question is open (P-11).
        guard !vehicle.armed else {
            notice = ParamNotice(title: "Not rebooted", message: "The vehicle is armed. Disarm first.")
            return
        }
        // FA-02: replay and demo refuse commands; show why.
        if let reason = commands.blockedReason() {
            notice = ParamNotice(title: "Not rebooted", message: reason)
            return
        }
        commands.reboot()
    }
}
