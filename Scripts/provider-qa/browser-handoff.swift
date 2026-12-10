import AppKit
import CoreServices

final class BrowserHandoffRecorder: NSObject, NSApplicationDelegate {
    let witness: URL
    let allowed: Set<String>

    init(witness: URL, allowed: Set<String>) {
        self.witness = witness
        self.allowed = allowed
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where allowed.contains(url.absoluteString) {
            let record = witness.appendingPathComponent("handoff-events.txt")
            do {
                if !FileManager.default.fileExists(atPath: record.path) {
                    try Data().write(to: record, options: .withoutOverwriting)
                }
                let handle = try FileHandle(forWritingTo: record)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: Data((url.absoluteString + "\n").utf8))
            } catch {
                fputs("Could not record Launch Services delivery\n", stderr)
            }
        }
    }
}

let bundle = Bundle.main
let root = bundle.bundleURL.deletingLastPathComponent().resolvingSymlinksInPath()
let ident = "org.wallpier.qa.browser-handoff"
let sentinel = URL(string: "https://wallpier-qa.invalid/launch-services")!
guard NSUserName() == "runner", root.path.hasPrefix("/Users/runner/"),
      root.lastPathComponent == "wallpier-release-fixture",
      bundle.bundleIdentifier == ident,
      let data = try? Data(contentsOf: root.appendingPathComponent("isolated-run.json")),
      let marker = try? JSONSerialization.jsonObject(with: data) as? [String: String],
      marker["runner"] == "github-hosted", marker["console"] == "runner",
      let config = try? Data(contentsOf: root.appendingPathComponent("websites.json")),
      let sites = try? JSONSerialization.jsonObject(with: config) as? [[String: String]] else {
    fatalError("A disposable hosted runner and its prepared handoff manifest are required")
}

switch CommandLine.arguments.dropFirst().first {
case "--register":
    let previous = LSCopyDefaultHandlerForURLScheme("https" as CFString)?.takeRetainedValue() as String?
    try Data((previous ?? "").utf8).write(to: root.appendingPathComponent("handoff-previous.txt"), options: .withoutOverwriting)
    let registered = LSRegisterURL(bundle.bundleURL as CFURL, true)
    let changed = LSSetDefaultHandlerForURLScheme("https" as CFString, ident as CFString)
    let selected = LSCopyDefaultHandlerForURLScheme("https" as CFString)?.takeRetainedValue() as String?
    let resolved = NSWorkspace.shared.urlForApplication(toOpen: sentinel)?.resolvingSymlinksInPath().path
    let expected = bundle.bundleURL.resolvingSymlinksInPath().path
    let diagnostic = "registration=\(registered) setDefault=\(changed) selected=\(selected ?? "none") resolved=\(resolved ?? "none") expected=\(expected)"
    print(diagnostic)
    try Data(diagnostic.utf8).write(to: root.appendingPathComponent("handoff-registration.txt"), options: .withoutOverwriting)
    guard registered == noErr, changed == noErr, selected == ident, resolved == expected,
          NSWorkspace.shared.open(sentinel) else { exit(78) }
case "--restore":
    let previous = try String(contentsOf: root.appendingPathComponent("handoff-previous.txt"), encoding: .utf8)
    if !previous.isEmpty {
        guard LSSetDefaultHandlerForURLScheme("https" as CFString, previous as CFString) == noErr else {
            fatalError("Could not restore the disposable guest's original HTTPS handler")
        }
    }
default:
    let app = NSApplication.shared
    let recorder = BrowserHandoffRecorder(witness: root, allowed: Set(sites.compactMap { $0["url"] } + [sentinel.absoluteString]))
    app.delegate = recorder
    withExtendedLifetime(recorder) { app.run() }
}
