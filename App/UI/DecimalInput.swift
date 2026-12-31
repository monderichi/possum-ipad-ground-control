import Foundation

/// SIM-10: numeric text fields used `format: .number`, which parses with the device locale. With a locale whose grouping
/// separator is "." (e.g. Greek), "1.64" typed on a hardware keyboard became 164: a 100x error in a voltage calibration,
/// an altitude or a speed. This format accepts either "," or "." as the decimal mark, never a grouping separator, rejects
/// NaN/Inf, and always displays a plain "." decimal (like the parameter editor).
struct DecimalInput: ParseableFormatStyle {
    var maxFractionDigits = 6

    var parseStrategy: DecimalInputParse { DecimalInputParse() }

    func format(_ value: Double) -> String {
        guard value.isFinite else { return "" }
        let digits = max(0, min(maxFractionDigits, 10))
        var s = String(format: "%.\(digits)f", value)
        // A Float-backed model reads 100.3 back as 100.30000305...: use the shortest text that is the same Float.
        if Double(Float(value)) == value {
            for d in 0...digits {
                let short = String(format: "%.\(d)f", value)
                if Float(short) == Float(value) { s = short; break }
            }
        }
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        if s == "-0" { s = "0" }
        return s
    }
}

struct DecimalInputParse: ParseStrategy {
    struct Invalid: Error {}

    func parse(_ value: String) throws -> Double {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        // At most one decimal mark: "1.234.5" or "1,234.5" is ambiguous and refused rather than guessed.
        guard !text.isEmpty, text.filter({ $0 == "." }).count <= 1, let v = Double(text), v.isFinite else { throw Invalid() }
        return v
    }
}

extension FormatStyle where Self == DecimalInput {
    /// Locale-tolerant decimal input for numeric text fields (SIM-10).
    static var decimalInput: DecimalInput { DecimalInput() }
    static func decimalInput(maxFractionDigits: Int) -> DecimalInput { DecimalInput(maxFractionDigits: maxFractionDigits) }
}

/// The text buffer logic of `DecimalField`, kept free of SwiftUI so the headless harness can test it.
struct DecimalDraft: Equatable {
    /// Restored into the model while the text is invalid (NT-09: a typed valid prefix must not survive).
    private(set) var baseline: Double
    /// Last value this field wrote or displayed, to tell the echo of its own write from an outside change.
    private(set) var written: Double

    init(_ value: Double) {
        baseline = value
        written = value
    }

    static func parse(_ text: String) -> Double? { try? DecimalInputParse().parse(text) }

    mutating func beginEditing(_ value: Double) {
        baseline = value
        written = value
    }

    /// The text changed. Returns the value to write into the model, or nil to leave it alone.
    mutating func typed(_ text: String, current: Double, style: DecimalInput) -> Double? {
        // Text that only shows the model (our own reformat) must not write the rounded display back.
        if text == style.format(current) { return nil }
        let target = DecimalDraft.parse(text) ?? baseline
        written = target
        return target == current ? nil : target
    }

    /// The model was reported to have changed to `value`; `live` is what it holds now. Returns the new text, or nil to
    /// keep what the user is typing. SwiftUI can report "1" after "100" was typed: that report is out of date, and
    /// treating it as an outside change put the old number back under the pilot's fingers (BUG-041: 100 m typed, 11 m sent).
    mutating func modelChanged(to value: Double, live: Double, focused: Bool, style: DecimalInput) -> String? {
        guard Float(value) == Float(live) else { return nil }
        // Float precision: a Float-backed binding reads our 1.2 back as 1.2000000477.
        let echo = Float(value) == Float(written)
        if echo && focused { return nil }
        written = value
        if !echo { baseline = value }
        return style.format(value)
    }

    /// Return, or the field lost focus. Return can arrive before the last keys were handled: "1.64" typed fast had only
    /// written 1, and taking the model's value then put "1" back and sent it (BUG-043). So text this field has not written
    /// yet is written now. Returns the value for the model and the field, or nil when the text was handled already and the
    /// model holds something else: a report is on its way, and that decides.
    mutating func finished(_ text: String, live: Double, style: DecimalInput) -> Double? {
        let target = DecimalDraft.parse(text) ?? baseline
        let handled = target == written || text == style.format(written) // exact: a Float is about 1 m of longitude
        if handled && Float(live) != Float(written) { return nil }
        let value = handled ? live : target
        baseline = value
        written = value
        return value
    }

    /// Once typing pauses: the text must show what the model holds, because that is what a button sends. Returns the text to
    /// show when it does not. Invalid text stays (red outline, button disabled).
    static func settled(_ text: String, live: Double, style: DecimalInput) -> String? {
        guard let shown = parse(text) else { return nil }
        let rounded = parse(style.format(live)) ?? live // the field may show fewer digits
        return Float(shown) == Float(live) || Float(shown) == Float(rounded) ? nil : style.format(live)
    }
}

// MARK: - Staged setup-page edits

/// Setup pages keep only what the user changed. What is shown is the edit, else the vehicle's value; a parameter that
/// has not been received has no value and can't be edited, so a built-in default is never written over the vehicle's.
struct ParamStaging: Equatable {
    private(set) var edits: [String: Float] = [:]

    /// nil = not received from the vehicle (not loaded).
    func value(_ name: String, vehicle: Float?) -> Float? {
        guard let vehicle else { return nil }
        return edits[name] ?? vehicle
    }

    mutating func edit(_ name: String, _ value: Float, vehicle: Float?) {
        guard let vehicle, value.isFinite else { return }
        edits[name] = value == vehicle ? nil : value
    }

    /// A switch for a parameter with several "on" values (FS_THR_ENABLE 3 = always land): on again gives the vehicle's own.
    static func switched(on: Bool, vehicle: Float?) -> Float {
        guard on else { return 0 }
        if let vehicle, vehicle.isFinite, vehicle != 0 { return vehicle }
        return 1
    }

    /// Received AND changed by the user: the only values a Write may send.
    func changes(_ vehicle: (String) -> Float?) -> [String: Float] {
        var out: [String: Float] = [:]
        for (name, value) in edits {
            guard let cur = vehicle(name) else { continue }
            if !cur.isFinite || abs(cur - value) > 0.0005 { out[name] = value }
        }
        return out
    }

    /// An empty set means a new attach or re-download: forget everything. Edits the vehicle now holds are done.
    func synced(isEmpty: Bool, _ vehicle: (String) -> Float?) -> ParamStaging {
        var next = self
        if isEmpty {
            next.edits = [:]
        } else {
            next.edits = edits.filter { vehicle($0.key) != $0.value }
        }
        return next
    }
}

/// OSD_TYPE values of ArduPilot 4.7.3 (AP_OSD.h `enum osd_types`).
enum OSDType {
    static let all: [(code: Int, label: String)] = [
        (0, "None"), (1, "MAX7456 / Analog"), (2, "SITL"), (3, "MSP"), (4, "TX only"), (5, "MSP DisplayPort / HD"),
    ]

    static func shortLabel(_ code: Int) -> String {
        switch code {
        case 0: return "OSD OFF"
        case 1: return "ANALOG MAX7456"
        case 2: return "SITL"
        case 3: return "MSP"
        case 4: return "TX ONLY"
        case 5: return "MSP HD"
        default: return "TYPE \(code)"
        }
    }
}

/// ArduPilot 4.7 replaced ARMING_CHECK (checks to run) with ARMING_SKIPCHK (checks to skip, 0 = all run).
enum ArmingParam: String {
    case skip = "ARMING_SKIPCHK"
    case check = "ARMING_CHECK"

    static func reported(_ has: (String) -> Bool) -> ArmingParam? {
        if has(skip.rawValue) { return .skip }
        return has(check.rawValue) ? .check : nil
    }

    func allChecksRun(_ value: Float) -> Bool { value == (self == .skip ? 0 : 1) }

    /// Value the "All pre-arm checks" switch stages. nil = not offered: there is no verified "skip everything" mask.
    func value(allChecks: Bool) -> Float? {
        if allChecks { return self == .skip ? 0 : 1 }
        return self == .skip ? nil : 0
    }
}

/// ArduCopter 4.7 replaced RTL_ALT (centimetres) with RTL_ALT_M (metres).
struct RTLAltitudeParam: Equatable {
    let name: String
    let unit: String
    let fractionDigits: Int

    static func reported(_ has: (String) -> Bool) -> RTLAltitudeParam? {
        if has("RTL_ALT_M") { return RTLAltitudeParam(name: "RTL_ALT_M", unit: "m", fractionDigits: 1) }
        if has("RTL_ALT") { return RTLAltitudeParam(name: "RTL_ALT", unit: "cm", fractionDigits: 0) }
        return nil
    }
}

#if canImport(SwiftUI)
import SwiftUI

/// FA-08 / NT-09: text-buffered locale-tolerant decimal field.
/// Unlike `TextField(value:format:)`, which commits intermediate valid prefixes while typing (so typing "1,234.5"
/// wrote 1.234 at "1,234" and kept 1.234 when ".5" failed), `DecimalField` reverts `value` to the pre-edit value
/// whenever the full string is invalid (e.g. two decimal marks) and normalises the text on submit or focus loss.
/// Invalid text gets a red outline. Pass `isValid` when a button sends the value, so the button can be disabled instead
/// of sending the reverted value while something else is on screen.
struct DecimalField: View {
    let title: String
    @Binding var value: Double
    var maxFractionDigits: Int = 6
    var isValid: Binding<Bool>?

    @State private var text: String
    @State private var draft: DecimalDraft
    @FocusState private var focused: Bool

    init(_ title: String, value: Binding<Double>, maxFractionDigits: Int = 6, isValid: Binding<Bool>? = nil) {
        self.title = title
        self._value = value
        self.maxFractionDigits = maxFractionDigits
        self.isValid = isValid
        let formatted = DecimalInput(maxFractionDigits: maxFractionDigits).format(value.wrappedValue)
        self._text = State(initialValue: formatted)
        self._draft = State(initialValue: DecimalDraft(value.wrappedValue))
    }

    private var style: DecimalInput { DecimalInput(maxFractionDigits: maxFractionDigits) }
    private var marked: Bool { DecimalDraft.parse(text) == nil }

    var body: some View {
        TextField(title, text: $text)
            .focused($focused)
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Color.red, lineWidth: 1.5)
                    .opacity(marked ? 1 : 0)
                    .allowsHitTesting(false)
            )
            .onAppear { isValid?.wrappedValue = DecimalDraft.parse(text) != nil }
            .onChange(of: focused) { isFocused in
                if isFocused {
                    draft.beginEditing(value)
                } else {
                    commit()
                }
            }
            .onChange(of: text) { newText in
                isValid?.wrappedValue = DecimalDraft.parse(newText) != nil
                var next = draft
                let write = next.typed(newText, current: value, style: style)
                draft = next
                if let write { value = write }
            }
            .onSubmit {
                commit()
            }
            .onChange(of: value) { newValue in
                var next = draft
                let shown = next.modelChanged(to: newValue, live: value, focused: focused, style: style)
                draft = next
                if let shown, shown != text { text = shown }
            }
            // One task for both: a check started before the write landed must not survive it with the old value.
            .task(id: Shown(text: text, value: value.bitPattern)) { await settle() }
    }

    private struct Shown: Equatable { let text: String, value: UInt64 }

    @MainActor private func settle() async {
        try? await Task.sleep(nanoseconds: 700_000_000)
        guard !Task.isCancelled, let shown = DecimalDraft.settled(text, live: value, style: style) else { return }
        draft.beginEditing(value)
        text = shown
    }

    /// The value is what was typed (or the pre-edit value for invalid text); the text is normalised.
    private func commit() {
        var next = draft
        guard let final = next.finished(text, live: value, style: style) else { return }
        draft = next
        if final != value { value = final }
        text = style.format(final)
    }
}
#endif
