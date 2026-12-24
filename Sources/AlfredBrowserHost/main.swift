import BrowserBridgeKit
import Darwin
import Foundation

// Alfred's native messaging host. The browser starts it when the Alfred extension connects, passing the
// extension's origin as the first argument; it relays messages to the Alfred app (NativeHostRelay).

signal(SIGPIPE, SIG_IGN)

let origin = CommandLine.arguments.dropFirst().first { $0.hasPrefix("chrome-extension://") } ?? ""
guard BrowserBridgeProtocol.isAllowedOrigin(origin) else {
    let caller = origin.isEmpty ? "a caller that is not the Alfred extension" : origin
    FileHandle.standardError.write(Data("alfred-browser-host: not starting for \(caller)\n".utf8))
    exit(2)
}

let relay = NativeHostRelay(configuration: NativeHostRelay.Configuration(origin: origin))
exit(relay.run())
