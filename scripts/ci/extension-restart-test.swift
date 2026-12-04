// Temporary CI test: after the picture on display 0 is moved to the Trash, does restarting only macOS's
// image extension (not the agent) give display 0 a new picture while display 1 keeps its picture,
// and do both countdowns keep running?
import AppKit
import Foundation

setvbuf(stdout, nil, _IOLBF, 0)

@discardableResult
func sh(_ command: String) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/zsh")
    p.arguments = ["-c", command]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    try? p.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

// The agent's own log, to see how it handles our requests.
let agentLogPath = "/tmp/skip-agent-log.txt"
FileManager.default.createFile(atPath: agentLogPath, contents: nil)
let agentLog = Process()
agentLog.executableURL = URL(fileURLWithPath: "/usr/bin/log")
agentLog.arguments = ["stream", "--style", "compact", "--level", "debug", "--predicate",
                      "process == \"WallpaperAgent\" OR subsystem BEGINSWITH \"com.apple.wallpaper\" OR process == \"skip-test\""]
agentLog.standardOutput = FileHandle(forWritingAtPath: agentLogPath)
try! agentLog.run()
func agentLogLines(containing filters: [String] = []) -> String {
    let text = (try? String(contentsOfFile: agentLogPath, encoding: .utf8)) ?? ""
    return text.split(separator: "\n")
        .filter { line in filters.isEmpty || filters.contains { line.localizedCaseInsensitiveContains($0) } }
        .suffix(80).joined(separator: "\n")
}
print("### Wallpaper feature flags")
print(sh("ls /System/Library/FeatureFlags/Domain/ | grep -i -E 'wallpaper|eyecandy'; for f in /System/Library/FeatureFlags/Domain/*allpaper*.plist; do echo \"--- $f\"; plutil -p \"$f\"; done; defaults read /Library/Preferences/FeatureFlags/Domain/Wallpaper 2>&1 | head"))

// A second display (from scripts/ci/virtual-display.swift, started before this) shows whether the
// other screen is left alone.
_ = NSApplication.shared

struct Display {
    let screen: NSScreen
    let id: CGDirectDisplayID
    let uuid: UUID
    let bounds: CGRect
    let colors: [(String, NSColor)]
    let folder: URL
}
let palette: [(String, NSColor)] = [("red", .red), ("green", .green), ("blue", .blue), ("yellow", .yellow), ("magenta", .magenta), ("cyan", .cyan)]
let home = FileManager.default.homeDirectoryForCurrentUser
let indexURL = home.appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.plist")
let screens = NSScreen.screens
var activeCount: UInt32 = 0
CGGetActiveDisplayList(0, nil, &activeCount)
print("active CG displays: \(activeCount)")
print("screens: \(screens.map { $0.localizedName }), active displays: \(sh("system_profiler SPDisplaysDataType | grep -E 'Resolution|Display Type|Virtual' | head"))")
let displays: [Display] = screens.enumerated().map { index, screen in
    let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! NSNumber).uint32Value
    let uuid = UUID(uuidString: CFUUIDCreateString(nil, CGDisplayCreateUUIDFromDisplayID(id)!.takeRetainedValue()) as String)!
    let colors = screens.count > 1 ? Array(palette[(index % 2) * 3 ..< (index % 2) * 3 + 3]) : palette
    let folder = home.appendingPathComponent("Pictures/Skip\(index)", isDirectory: true)
    try? FileManager.default.removeItem(at: folder)
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for (name, color) in colors {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 400, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        color.setFill()
        NSRect(x: 0, y: 0, width: 640, height: 400).fill()
        NSGraphicsContext.restoreGraphicsState()
        try! rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("\(name).png"))
    }
    return Display(screen: screen, id: id, uuid: uuid, bounds: CGDisplayBounds(id), colors: colors, folder: folder)
}
for (i, d) in displays.enumerated() { print("display \(i): \(d.screen.localizedName) \(d.uuid) \(d.bounds) colors \(d.colors.map(\.0))") }

func onScreen(_ d: Display) -> String {
    let path = "/tmp/skip-shot-\(d.id).png"
    _ = sh("screencapture -x -R \(Int(d.bounds.minX)),\(Int(d.bounds.minY) + 300),300,10 \(path)")
    guard let image = NSImage(contentsOfFile: path),
          let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
          let c = NSBitmapImageRep(cgImage: cg).colorAt(x: cg.width / 2, y: cg.height / 2)?.usingColorSpace(.deviceRGB)
    else { return "?" }
    func dist(_ x: NSColor) -> CGFloat {
        let x = x.usingColorSpace(.deviceRGB)!
        return pow(c.redComponent - x.redComponent, 2) + pow(c.greenComponent - x.greenComponent, 2) + pow(c.blueComponent - x.blueComponent, 2)
    }
    let best = palette.min { dist($0.1) < dist($1.1) }!
    return dist(best.1) < 0.3 ? best.0 : "other"
}

func watch(_ label: String, seconds: Double, start: Date = Date()) {
    print("\n### \(label)")
    var last = ""
    while Date().timeIntervalSince(start) < seconds {
        let line = displays.enumerated().map { "screen\($0.offset)=\(onScreen($0.element))" }.joined(separator: " ")
        if line != last {
            print(String(format: "  %6.2fs  %@", Date().timeIntervalSince(start), line))
            last = line
        }
        usleep(150_000)
    }
}

func walkStore(write: Bool, _ visit: (String, inout [String: Any]) -> Void) {
    func walk(_ v: Any, _ path: String) -> Any {
        if var d = v as? [String: Any] {
            if d["Content"] != nil { visit(path, &d) }
            for (k, x) in d where k != "Content" { d[k] = walk(x, path + "/" + k) }
            return d
        }
        if let a = v as? [Any] { return a.map { walk($0, path) } }
        return v
    }
    let root = try! PropertyListSerialization.propertyList(from: Data(contentsOf: indexURL), format: nil)
    let result = walk(root, "")
    if write { try! PropertyListSerialization.data(fromPropertyList: result, format: .binary, options: 0).write(to: indexURL) }
}

func setShuffleFrequency(_ id: String) {
    walkStore(write: true) { _, desktop in
        guard var content = desktop["Content"] as? [String: Any], let data = content["EncodedOptionValues"] as? Data,
              var inner = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              var values = inner["values"] as? [String: Any] else { return }
        values["shuffleFrequency"] = ["picker": ["_0": ["id": id]]]
        inner["values"] = values
        content["EncodedOptionValues"] = try! PropertyListSerialization.data(fromPropertyList: inner, format: .binary, options: 0)
        desktop["Content"] = content
    }
}

func storeSummary() -> String {
    var lines: [String] = []
    walkStore(write: false) { path, desktop in
        let content = desktop["Content"] as? [String: Any] ?? [:]
        let choice = (content["Choices"] as? [[String: Any]])?.first ?? [:]
        let config = (choice["Configuration"] as? Data).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) }
        let options = (content["EncodedOptionValues"] as? Data).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) }
        let frequency = ((((options as? [String: Any])?["values"] as? [String: Any])?["shuffleFrequency"] as? [String: Any])?["picker"] as? [String: Any])?["_0"]
        let url = "\(((config as? [String: Any])?["url"] as? [String: Any])?["relative"] ?? "-")"
        guard url != "-" else { return }
        lines.append("\(path): \(url) \(frequency.map { "\($0)" }?.replacingOccurrences(of: "\n", with: " ") ?? "-") lastSet=\(desktop["LastSet"] ?? "-")")
    }
    return lines.joined(separator: "\n    ")
}

// Each display shuffles its own folder every minute; the countdowns start at the agent restart.
for d in displays {
    try! NSWorkspace.shared.setDesktopImageURL(d.folder, for: d.screen, options: [:])
}
sleep(3)
setShuffleFrequency("shuffle_every_1_minute")
let restart = Date()
sh("killall WallpaperAgent")
watch("agent restarted, both shuffling every minute (t=0 at restart)", seconds: 20, start: restart)
print("  store:\n    \(storeSummary())")


func extensionPIDs() -> String { sh("pgrep -f WallpaperImageExtension.appex | tr '\\n' ' '") }
func openPictures() -> String {
    sh("lsof -n -P -w -F n -c WallpaperImage | grep '^n' | cut -c2- | grep -E '/Skip[0-9]/|Trash' | sed 's#.*/Pictures/##; s#.*/.Trash/#Trash/#' | tr '\\n' ' '")
}
print("extension pids: \(extensionPIDs())  open: \(openPictures())")
print("extension log (persisting shuffle order?):")
print(agentLogLines(containing: ["persist", "cycler"]).split(separator: "\n").suffix(6).joined(separator: "\n"))

// K1: restart only the image extension, nothing trashed. Do the screens change? Does the 1-minute
// rotation still come ~60 s after the agent restart?
let k1 = Date()
sh("pkill -f WallpaperImageExtension.appex")
watch("K1: image extension killed, nothing trashed (t=0 at kill; agent restarted \(Int(k1.timeIntervalSince(restart))) s earlier)", seconds: 55, start: k1)
print("extension pids: \(extensionPIDs())  open: \(openPictures())")
print(agentLogLines(containing: ["cycler", "persist", "Loaded item", "launch", "extension"]).split(separator: "\n").suffix(15).joined(separator: "\n"))

// K2: trash the picture on display 0, then restart only the image extension.
setShuffleFrequency("shuffle_every_1_minute")
let restart2 = Date()
sh("killall WallpaperAgent")
watch("agent restarted for K2 (t=0 at restart)", seconds: 15, start: restart2)
let shown0 = onScreen(displays[0])
let file0 = displays[0].folder.appendingPathComponent("\(shown0).png")
var trashed: NSURL?
do {
    try FileManager.default.trashItem(at: file0, resultingItemURL: &trashed)
    print("trashed \(file0.lastPathComponent) (on display 0); display 1 shows \(onScreen(displays[1])); open: \(openPictures())")
} catch {
    print("could not trash \(file0.path): \(error)")
}
let k2 = Date()
sh("pkill -f WallpaperImageExtension.appex")
watch("K2: picture on display 0 trashed, image extension killed (t=0 at kill; agent restarted \(Int(k2.timeIntervalSince(restart2))) s earlier)", seconds: 70, start: k2)
print("extension pids: \(extensionPIDs())  open: \(openPictures())")
print(agentLogLines(containing: ["cycler", "persist", "Loaded item", "missing", "exist", "error"]).split(separator: "\n").suffix(20).joined(separator: "\n"))
agentLog.terminate()
print("\nDONE")
