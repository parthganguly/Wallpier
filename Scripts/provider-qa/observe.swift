import AppKit
import ApplicationServices
import CryptoKit
import ImageIO
import Foundation

// An external observer of the currently visible Release process. It never launches apps or changes state.
struct Node: Codable, Equatable {
    let id: String
    let title: String?
    let value: String?
    let x: Double
    let y: Double
    let width: Double
    let height: Double

    var frame: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

struct Observation: Codable {
    let executable: String
    let executableSHA256: String
    let windowSHA256: String
    let pid: Int32
    let windowTitle: String?
    let viewport: Node?
    let cards: [Node]
    let preview: Node?
    let query: Node?
}

func reject(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func copy(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var result: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success ? result : nil
}

func frame(_ element: AXUIElement) -> CGRect {
    guard let position = copy(element, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
          let extent = copy(element, kAXSizeAttribute), CFGetTypeID(extent) == AXValueGetTypeID() else { return .zero }
    var point = CGPoint.zero
    var size = CGSize.zero
    guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
          AXValueGetValue(extent as! AXValue, .cgSize, &size) else { return .zero }
    return CGRect(origin: point, size: size)
}

func selectedNodes(_ root: AXUIElement) -> [Node] {
    let markers = Set(["wallpier-artwork-card", "wallpier-desktop-preview",
                       "wallpier-gallery-scroll", "wallpier-provider-query"])
    var matches: [Node] = []
    var pending = [root]
    var seen = Set<AXUIElement>()
    while let element = pending.popLast(), seen.count < 8_000 {
        guard seen.insert(element).inserted else { continue }
        if let identifier = copy(element, kAXIdentifierAttribute) as? String, markers.contains(identifier) {
            let area = frame(element)
            matches.append(Node(id: identifier,
                                title: copy(element, kAXTitleAttribute) as? String ?? copy(element, kAXDescriptionAttribute) as? String,
                                value: copy(element, kAXValueAttribute) as? String, x: area.minX, y: area.minY,
                                width: area.width, height: area.height))
        }
        pending.append(contentsOf: copy(element, kAXChildrenAttribute) as? [AXUIElement] ?? [])
    }
    return matches
}

func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

func command(_ program: String, _ args: [String]) -> (Int32, String) {
    let process = Process()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: program)
    process.arguments = args
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { reject("Cannot run \(program)") }
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}

let args = CommandLine.arguments
guard args.count == 5, let pid = Int32(args[1]), pid > 1 else {
    reject("Usage: observe <pid> <absolute .app path> <expected executable SHA-256> <new screenshot.png>")
}
guard AXIsProcessTrusted(), CGPreflightScreenCaptureAccess() else { reject("Accessibility and screen recording permissions required") }
let bundle = URL(fileURLWithPath: args[2]).resolvingSymlinksInPath()
let expected = bundle.appendingPathComponent("Contents/MacOS/Wallpier")
guard let app = NSRunningApplication(processIdentifier: pid), app.isActive,
      app.executableURL?.resolvingSymlinksInPath().path == expected.path else { reject("Exact Wallpier process must be frontmost") }
guard let executable = try? Data(contentsOf: expected, options: .mappedIfSafe),
      sha256(executable) == args[3], command("/usr/bin/codesign", ["--verify", "--strict", "--deep", bundle.path]).0 == 0,
      let attributes = try? FileManager.default.attributesOfItem(atPath: expected.path),
      let inode = attributes[.systemFileNumber] as? NSNumber else { reject("Executable identity or signature mismatch") }
let mapped = command("/usr/sbin/lsof", ["-n", "-a", "-p", String(pid), "-d", "txt", "-Fin"]).1.split(separator: "\n").map(String.init)
guard let pathIndex = mapped.firstIndex(of: "n" + expected.path), pathIndex > 0,
      mapped[pathIndex - 1] == "i" + inode.stringValue else { reject("Mapped executable inode mismatch") }
let application = AXUIElementCreateApplication(pid)
guard let root = copy(application, kAXMainWindowAttribute) else { reject("Wallpier has no main window") }
let main = root as! AXUIElement
let bounds = frame(main)
let beforeCapture = selectedNodes(main)
var displays = [CGDirectDisplayID](repeating: 0, count: 32)
var displayCount: UInt32 = 0
guard CGGetActiveDisplayList(UInt32(displays.count), &displays, &displayCount) == .success,
      displayCount > 0 else { reject("No active display") }
let displayFrames = displays.prefix(Int(displayCount)).map(CGDisplayBounds)
let candidates = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
guard NSRunningApplication(processIdentifier: pid)?.isActive == true,
      let window = candidates.first(where: { row in
          guard row[kCGWindowOwnerPID as String] as? Int32 == pid,
                row[kCGWindowLayer as String] as? Int == 0,
                let raw = row[kCGWindowBounds as String] as? NSDictionary,
                let rect = CGRect(dictionaryRepresentation: raw) else { return false }
          return rect.intersection(bounds).width > bounds.width * 0.9
              && rect.intersection(bounds).height > bounds.height * 0.9
      }),
      let windowID = window[kCGWindowNumber as String] as? CGWindowID,
      let image = CGWindowListCreateImage(.null, .optionIncludingWindow, windowID, [.boundsIgnoreFraming, .bestResolution])
    else { reject("No matching onscreen Wallpier window image") }
let destination = URL(fileURLWithPath: args[4])
guard !FileManager.default.fileExists(atPath: destination.path) else { reject("Use a new screenshot path") }
let png = NSMutableData()
guard let encoder = CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil) else { reject("PNG encoder unavailable") }
CGImageDestinationAddImage(encoder, image, nil)
guard CGImageDestinationFinalize(encoder) else { reject("PNG encoding failed") }
let nodes = selectedNodes(main)
guard beforeCapture == nodes else { reject("Window content changed during capture; sample it again after it settles") }
let viewport = nodes.first { $0.id == "wallpier-gallery-scroll" && !$0.frame.isEmpty }
let cards = nodes.filter { card in
    guard card.id == "wallpier-artwork-card", let viewport else { return false }
    let area = card.frame.intersection(viewport.frame).intersection(bounds)
    return displayFrames.contains { display in
        let visible = area.intersection(display)
        return !visible.isEmpty && visible.height >= card.frame.height / 2 && visible.width >= card.frame.width / 2
    }
}
let preview = nodes.first { $0.id == "wallpier-desktop-preview" && $0.frame.intersects(bounds) }
let query = nodes.first { $0.id == "wallpier-provider-query" && $0.frame.intersects(bounds) }
let result = Observation(executable: expected.path, executableSHA256: args[3],
                         windowSHA256: sha256(png as Data), pid: pid,
                         windowTitle: copy(main, kAXTitleAttribute) as? String, viewport: viewport,
                         cards: cards, preview: preview, query: query)
do {
    try (png as Data).write(to: destination, options: .withoutOverwriting)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    FileHandle.standardOutput.write(try encoder.encode(result))
    print("")
} catch { reject("Could not write window evidence: \(error.localizedDescription)") }
