import CoreGraphics
import Foundation
// A test helper, not part of the app. Lists the windows a program has on screen, front to back.
// Usage: winlist <process id>. Build it with scripts/build-tools.sh, which puts it in build/tools/winlist.
// Called with no process id, or one that is not a number, this says so and exits 2. It used to trap there, and
// macOS wrote a crash report each time (four on 2026-11-21 at 12:53 am, from `winlist | grep` with no id).
guard CommandLine.arguments.count > 1, let pid = Int(CommandLine.arguments[1]) else {
    FileHandle.standardError.write(Data("usage: winlist <process id>   lists that program's windows on screen\n".utf8))
    exit(2)
}
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
var order = 0
for w in list {
    order += 1
    guard (w[kCGWindowOwnerPID as String] as? Int) == pid else { continue }
    let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
    print("z=\(order) layer=\(w[kCGWindowLayer as String] ?? "?") name=\(w[kCGWindowName as String] ?? "-") bounds=\(b["X"] ?? 0),\(b["Y"] ?? 0) \(b["Width"] ?? 0)x\(b["Height"] ?? 0) alpha=\(w[kCGWindowAlpha as String] ?? "?")")
}
