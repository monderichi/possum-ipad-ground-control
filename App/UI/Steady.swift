import SwiftUI

/// BUG-040: keeps a menu still while live telemetry redraws the screen around it. A `Menu` or menu-style `Picker` that is redrawn
/// while it is open is rebuilt by iPadOS: its items fade out and in about once a second and a tap at that moment is lost.
/// The content is only redrawn when `key` changes, so `key` must hold everything it shows or captures by value.
///
///     Steady(key: [selection, options.count]) { Menu { … } label: { … } }.equatable()
struct Steady<Content: View>: View, Equatable {
    let key: [AnyHashable]
    @ViewBuilder let content: () -> Content

    static func == (a: Self, b: Self) -> Bool { a.key == b.key }

    var body: some View { content() }
}
