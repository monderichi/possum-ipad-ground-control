// Prints the window number of the largest normal window of a process, for `screencapture -l` (scripts/readme_screenshots.sh mac).
import CoreGraphics
import Foundation

let pid = Int(CommandLine.arguments.dropFirst().first ?? "") ?? -1
let windows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
func area(_ w: [String: Any]) -> Double {
    let b = w[kCGWindowBounds as String] as? [String: Double] ?? [:]
    return (b["Width"] ?? 0) * (b["Height"] ?? 0)
}
let own = windows.filter { $0[kCGWindowOwnerPID as String] as? Int == pid && $0[kCGWindowLayer as String] as? Int == 0 }
guard let best = own.max(by: { area($0) < area($1) }), area(best) > 100_000, let number = best[kCGWindowNumber as String] as? Int else { exit(1) }
print(number)
