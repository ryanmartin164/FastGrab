import Foundation
// A test helper, not part of the app. Posts one distributed notification by name. That is how a FastGrab
// started with --debug is told what to do: local.frameit.debug.present, .save, .print or .cancel.
// Usage: post <notification name>. Build it with scripts/build-tools.sh, which puts it in build/tools/post.
// Called with no name this says so and exits 2. It used to trap there, the way winlist did (2026-11-21).
guard CommandLine.arguments.count > 1 else {
    FileHandle.standardError.write(Data("usage: post <notification name>\n".utf8))
    exit(2)
}
let name = CommandLine.arguments[1]
DistributedNotificationCenter.default().postNotificationName(Notification.Name(name), object: nil, userInfo: nil, deliverImmediately: true)
RunLoop.current.run(until: Date().addingTimeInterval(0.3))
