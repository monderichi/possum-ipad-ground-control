// Asked once before the app sends a place to an online service (weather, no-fly zones, ground hazards, place search).
// App Review guideline 5.1.2(i) and the Apple Developer Program License Agreement 3.3.3(F)(ii): say where data goes and get
// permission. The vehicle's position usually shows where the pilot is. Can be withdrawn in Setup > Conditions & NFZ.

import UIKit

@MainActor
final class LookupConsent: ObservableObject {
    static let shared = LookupConsent()
    /// A new number asks again; needed when a built-in service is added or changed.
    static let key = "lookups.consent.v1"
    static let refused = "Online lookups are off. You can allow them in Setup > Conditions & NFZ."
    static let explanation = """
    To look up weather, no-fly zones and ground hazards, the app sends the place you choose, the centre of the map or the position of your vehicle to the \
    services set in Setup > Conditions & NFZ. Unless you change them, these are MET Norway for the weather and data servers of the US aviation authority FAA, \
    run by Esri in the USA, for no-fly zones. Place names you search for go to Apple. Each service also sees your IP address.
    """

    @Published var granted: Bool {
        didSet { UserDefaults.standard.set(granted, forKey: Self.key) }
    }
    private var waiting: [CheckedContinuation<Bool, Never>] = []

    private init() { granted = UserDefaults.standard.bool(forKey: Self.key) }

    /// True at once when it was allowed before. Several lookups that start together share one question.
    func ask() async -> Bool {
        if granted { return true }
        return await withCheckedContinuation { answer in
            waiting.append(answer)
            if waiting.count == 1 { present() }
        }
    }

    private func present() {
        guard let host = Self.topController else { return answer(false) }
        let alert = UIAlertController(title: "Allow online lookups?", message: Self.explanation, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { [weak self] _ in self?.answer(false) })
        alert.addAction(UIAlertAction(title: "Allow", style: .default) { [weak self] _ in self?.answer(true) })
        host.present(alert, animated: true)
    }

    private func answer(_ yes: Bool) {
        if yes { granted = true }
        let all = waiting
        waiting = []
        all.forEach { $0.resume(returning: yes) }
    }

    /// Lookups also start from sheets (offline maps), so the question goes on top of whatever is shown.
    private static var topController: UIViewController? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
        var top = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
}
