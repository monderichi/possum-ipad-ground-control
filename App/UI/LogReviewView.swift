// Reviews a downloaded DataFlash .bin log: graph, flight modes, parameters. Clean-room implementation from docs/cleanroom/Screen-LogReviewView.md; see docs/CLEANROOM_LOG.md.

import Charts
import MAVLinkKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Log list

private struct LogFile: Identifiable {
    let url: URL
    let size: Int
    var id: URL { url }

    static var folder: URL { DocumentsStore.shared.tlogs.appendingPathComponent("dataflash", isDirectory: true) }

    static func all() -> [LogFile] {
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let urls = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey],
                                                options: [.skipsHiddenFiles])) ?? []
        return urls.filter { $0.pathExtension.lowercased() == "bin" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
            .map { LogFile(url: $0, size: (try? $0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
    }
}

struct LogReviewPicker: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.gcsTheme) private var theme

    @State private var files: [LogFile] = []
    @State private var path: [URL] = []
    @State private var importing = false
    @State private var hookUsed = false

    private var importTypes: [UTType] {
        // iOS has no known type for .bin, so any data file is allowed too.
        [UTType(filenameExtension: "bin"), UTType.data].compactMap { $0 }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if files.isEmpty {
                    Text("No logs yet. Download one from the vehicle, copy a .bin file to Possum Pilot > logs > dataflash with the Files app, or open one with \"Open file\".")
                        .foregroundColor(theme.muted)
                }
                ForEach(files) { file in
                    NavigationLink(value: file.url) { fileRow(file) }
                }
                Button { importing = true } label: { Label("Open file…", systemImage: "folder") }
            }
            .gcsFormStyle()
            .navigationTitle("Log review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { files = LogFile.all() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                }
            }
            .navigationDestination(for: URL.self) { LogPage(url: $0) }
            .fileImporter(isPresented: $importing, allowedContentTypes: importTypes) { result in
                if case .success(let url) = result { path = [url] }
            }
            .onAppear { files = LogFile.all() }
            .task { await openFirstForScreenshot() }
        }
    }

    private func fileRow(_ file: LogFile) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: file.url.lastPathComponent).font(.system(size: 13, weight: .bold))
            Text(verbatim: ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))
                .font(.system(size: 11))
                .foregroundColor(theme.muted)
        }
    }

    /// Debug builds only (AR-15, FA-05).
    private func openFirstForScreenshot() async {
        guard LaunchHook.bool("MPOpenLogReview"), !hookUsed else { return }
        hookUsed = true
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        if path.isEmpty, let first = files.first { path = [first.url] }
    }
}

// MARK: - One log

/// The parsed log and what the page shows of it, prepared off the main thread.
private struct LoadedLog {
    struct Mode: Identifiable {
        let id: Int
        let title: String
        let start: Double
        let length: Double
    }

    let log: DataFlashLog
    let messages: [String]
    let modes: [Mode]
    let parameterNames: [String]

    init(_ log: DataFlashLog) {
        self.log = log
        messages = log.messageNames
        // The parser names modes with the Copter table: show the number too unless this is certainly a Copter log.
        let banners = log.texts.map { $0.text }
        let copter = banners.contains { $0.hasPrefix("ArduCopter") }
            && !banners.contains { $0.hasPrefix("ArduPlane") || $0.hasPrefix("ArduRover") || $0.hasPrefix("ArduSub") }
        let changes = log.modeChanges
        modes = changes.indices.map { i in
            let change = changes[i]
            let end = i + 1 < changes.count ? changes[i + 1].time : log.endTime
            return Mode(id: i, title: copter ? change.name : "\(change.name) (mode \(change.mode))",
                        start: change.time - log.startTime, length: max(0, end - change.time))
        }
        parameterNames = log.parameters.keys.sorted()
    }

    static func read(_ url: URL) -> Result<LoadedLog, Error> {
        // Files from the importer need scoped access while they are read.
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            return .success(LoadedLog(try DataFlashLog.parse(data)))
        } catch {
            return .failure(error)
        }
    }
}

private enum LogPart: String, CaseIterable, Identifiable {
    case graph = "Graph", modes = "Flight modes", parameters = "Parameters"
    var id: String { rawValue }
}

private func seconds(_ value: Double) -> String {
    value.isFinite ? String(format: "%.1f s", value) : "?"
}

private struct LogPage: View {
    let url: URL
    @Environment(\.gcsTheme) private var theme

    @State private var loaded: LoadedLog?
    @State private var failure: String?
    @State private var part = LogPart.graph

    var body: some View {
        VStack(spacing: 0) {
            if let loaded {
                summary(loaded.log)
                Picker("Part", selection: $part) {
                    ForEach(LogPart.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
                switch part {
                case .graph: LogGraph(log: loaded.log, messages: loaded.messages)
                case .modes: modeList(loaded.modes)
                case .parameters: LogParameters(log: loaded.log, names: loaded.parameterNames)
                }
            } else if let failure {
                Text("The log could not be read: \(failure)").padding()
            } else {
                ProgressView("Reading \(url.lastPathComponent)…").padding()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .navigationTitle(url.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        guard loaded == nil else { return }
        let file = url
        let result = await Task.detached(priority: .userInitiated) { LoadedLog.read(file) }.value
        switch result {
        case .success(let log): loaded = log
        case .failure(let error):
            failure = (error as? DataFlashError)?.description ?? error.localizedDescription
        }
    }

    private func summary(_ log: DataFlashLog) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: "\(log.messages.count) message types · \(log.recordCount) records · "
                 + seconds(max(0, log.endTime - log.startTime)))
            if log.skippedBytes > 0 {
                Text(verbatim: "Damaged file: \(log.skippedBytes) bytes skipped").foregroundColor(theme.amberText)
            }
        }
        .font(.system(size: 12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
    }

    private func modeList(_ modes: [LoadedLog.Mode]) -> some View {
        List {
            if modes.isEmpty {
                Text("This log has no flight mode records.").foregroundColor(theme.muted)
            }
            ForEach(modes) { mode in
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: mode.title).font(.system(size: 13, weight: .bold))
                    Text(verbatim: "at \(seconds(mode.start)) for \(seconds(mode.length))")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundColor(theme.muted)
                }
            }
        }
        .gcsFormStyle()
    }
}

// MARK: - Graph

private struct LogPoint: Identifiable {
    let id: Int
    let x: Double
    let y: Double
}

private struct LogSeries: Identifiable {
    let name: String
    let points: [LogPoint]
    var id: String { name }
}

private struct LogGraph: View {
    let log: DataFlashLog
    let messages: [String]
    @Environment(\.gcsTheme) private var theme

    @State private var message = ""
    @State private var chosen: [String] = []
    @State private var series: [LogSeries] = []

    private static let maxFields = 6
    private static let pointsPerLine = 2000

    private var timed: Bool { log.messages[message]?.timeColumn != nil }

    var body: some View {
        // The chart gets the full width; the choices sit above it.
        VStack(alignment: .leading, spacing: 8) {
            Picker("Message", selection: $message) {
                ForEach(messages, id: \.self) { Text(verbatim: "\($0) (\(log.count(of: $0)))").tag($0) }
            }
            .pickerStyle(.menu)
            fieldButtons
            Text(verbatim: "Choose up to \(Self.maxFields) fields.").font(.system(size: 11)).foregroundColor(theme.muted)
            chart
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear {
            if message.isEmpty { message = messages.contains("ATT") ? "ATT" : (messages.first ?? "") }
        }
        .onChange(of: message) { _ in
            chosen = []
            series = []
        }
    }

    private var fieldButtons: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 6)], spacing: 6) {
                ForEach(Array(log.columns(of: message).enumerated()), id: \.offset) { _, field in
                    fieldButton(field)
                }
            }
        }
        .frame(maxHeight: 112)
    }

    private func fieldButton(_ field: String) -> some View {
        let on = chosen.contains(field)
        return Button { toggle(field) } label: {
            Text(verbatim: field).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity)
        }
        .buttonStyle(GCSButtonStyle(on ? .primary : .normal))
        .disabled(!on && chosen.count >= Self.maxFields)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func toggle(_ field: String) {
        if let index = chosen.firstIndex(of: field) {
            chosen.remove(at: index)
        } else if chosen.count < Self.maxFields {
            chosen.append(field)
        }
        series = chosen.map { makeSeries($0) }
    }

    private func makeSeries(_ field: String) -> LogSeries {
        let raw = log.values(message: message, column: field)
        let origin = timed ? log.startTime : 0 // record numbers are not times
        var t: [Double] = []
        var v: [Double] = []
        for i in 0..<min(raw.t.count, raw.v.count) {
            let x = raw.t[i] - origin
            let y = raw.v[i]
            // Non-finite and absurdly large values would break the chart's axis scaling.
            guard x.isFinite, y.isFinite, abs(x) < 1e15, abs(y) < 1e15 else { continue }
            t.append(x)
            v.append(y)
        }
        let reduced = DataFlashLog.downsample(t: t, v: v, maxPoints: Self.pointsPerLine)
        let points = reduced.t.indices.map { LogPoint(id: $0, x: reduced.t[$0], y: reduced.v[$0]) }
        return LogSeries(name: "\(message).\(field)", points: points)
    }

    @ViewBuilder private var chart: some View {
        if series.isEmpty {
            Text("Choose one or more fields to draw.")
                .foregroundColor(theme.muted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Chart {
                ForEach(series) { line in
                    ForEach(line.points) { point in
                        LineMark(x: .value("x", point.x), y: .value("Value", point.y))
                            .foregroundStyle(by: .value("Field", line.name))
                    }
                }
            }
            .chartXAxisLabel(timed ? "Seconds since log start" : "Record number")
            .chartLegend(position: .bottom)
            .frame(maxWidth: .infinity, minHeight: 180, maxHeight: .infinity)
        }
    }
}

// MARK: - Parameters

private struct LogParameters: View {
    let log: DataFlashLog
    let names: [String]
    @Environment(\.gcsTheme) private var theme
    @State private var search = ""

    private var shown: [String] {
        let wanted = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return wanted.isEmpty ? names : names.filter { $0.localizedCaseInsensitiveContains(wanted) }
    }

    /// Safe for NaN, infinity and huge values: no integer conversion.
    private func text(_ value: Double) -> String {
        guard value.isFinite else { return "\(value)" }
        if value == value.rounded(), abs(value) < 1e15 { return String(format: "%.0f", value) }
        return String(format: "%.7g", value)
    }

    var body: some View {
        VStack(spacing: 6) {
            if names.isEmpty {
                Text("This log has no parameters.").foregroundColor(theme.muted).padding()
            } else {
                TextField("Search parameters", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.characters)
                    .padding(.horizontal, 12)
                List(shown, id: \.self) { name in
                    HStack {
                        Text(verbatim: name)
                        Spacer(minLength: 8)
                        Text(verbatim: log.parameters[name].map(text) ?? "")
                    }
                    .font(.system(size: 12).monospaced())
                }
                .gcsFormStyle()
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}
