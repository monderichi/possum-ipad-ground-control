// Armed lock and form look of the Setup pages. Clean-room implementation from docs/cleanroom/Screen-SetupView.md; see docs/CLEANROOM_LOG.md.

import SwiftUI

private struct SetupWriteLockedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True only on a locked Setup page while the vehicle is armed.
    var setupWriteLocked: Bool {
        get { self[SetupWriteLockedKey.self] }
        set { self[SetupWriteLockedKey.self] = newValue }
    }
}

/// Controls opt in one by one: disabling the whole page would also stop it from scrolling on iOS 16.
private struct WriteLockModifier: ViewModifier {
    @Environment(\.setupWriteLocked) private var locked

    func body(content: Content) -> some View {
        content.disabled(locked)
    }
}

private struct GCSFormModifier: ViewModifier {
    @Environment(\.gcsTheme) private var theme

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(theme.bg)
            .foregroundColor(theme.text)
            .tint(GCSAccent.sky)
            .environment(\.colorScheme, theme.isDark ? .dark : .light)
    }
}

extension View {
    func gcsFormStyle() -> some View { modifier(GCSFormModifier()) }
    func writeLocked() -> some View { modifier(WriteLockModifier()) }
}

/// A `Form` whose rows use the card colour (a row background on the container has no effect).
struct SetupForm<Content: View>: View {
    @Environment(\.gcsTheme) private var theme
    @ViewBuilder let content: () -> Content

    var body: some View {
        Form {
            Group(content: content).listRowBackground(theme.card)
        }
    }
}

struct SetupArmedBanner: View {
    @EnvironmentObject private var commands: CommandCenter
    @Environment(\.gcsTheme) private var theme
    @State private var confirmDisarm = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.fill")
            Text("The vehicle is armed: writing settings is locked.")
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Disarm…") { confirmDisarm = true }
                .buttonStyle(GCSButtonStyle(.danger))
                .accessibilityIdentifier("setup.armedLock.disarm")
        }
        .font(.system(size: 13, weight: .bold))
        .foregroundColor(theme.redText)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(GCSAccent.red.opacity(0.14))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("setup.armedLock")
        .confirmationDialog("Disarm the vehicle?", isPresented: $confirmDisarm, titleVisibility: .visible) {
            Button("Disarm", role: .destructive) { commands.arm(false) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("If the vehicle is airborne, its motors stop and it falls.")
        }
    }
}
