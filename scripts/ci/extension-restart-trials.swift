// Temporary CI test: repeated trials of "move one display's picture to the Trash, then restart only
// macOS's image extension", with separate folders and with one folder shared by both displays.
// Does the trashed display get a new picture, and does the other one keep its picture?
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

_ = NSApplication.shared
struct Display {
    let screen: NSScreen
    let id: CGDirectDisplayID
    let bounds: CGRect
}
// Corners of the RGB cube plus grey, far enough apart to tell apart in a screenshot. (No black: it is
// CI's default wallpaper.)
let palette: [(String, NSColor)] = [
    ("red", NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1)), ("green", NSColor(deviceRed: 0, green: 1, blue: 0, alpha: 1)),
    ("blue", NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 1)), ("white", NSColor(deviceRed: 1, green: 1, blue: 1, alpha: 1)),
    ("yellow", NSColor(deviceRed: 1, green: 1, blue: 0, alpha: 1)), ("magenta", NSColor(deviceRed: 1, green: 0, blue: 1, alpha: 1)),
    ("cyan", NSColor(deviceRed: 0, green: 1, blue: 1, alpha: 1)), ("grey", NSColor(deviceRed: 0.5, green: 0.5, blue: 0.5, alpha: 1)),
]
let home = FileManager.default.homeDirectoryForCurrentUser
let indexURL = home.appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.plist")
let displays: [Display] = NSScreen.screens.map { screen in
    let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! NSNumber).uint32Value
    return Display(screen: screen, id: id, bounds: CGDisplayBounds(id))
}
for (i, d) in displays.enumerated() { print("display \(i): \(d.screen.localizedName) \(d.bounds)") }

func makeFolder(_ name: String, colors: [(String, NSColor)]) -> URL {
    let folder = home.appendingPathComponent("Pictures/\(name)", isDirectory: true)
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
    return folder
}

func onScreen(_ d: Display) -> String {
    let path = "/tmp/trial-shot-\(d.id).png"
    _ = sh("screencapture -x -R \(Int(d.bounds.minX)),\(Int(d.bounds.minY) + 300),300,10 \(path)")
    guard let image = NSImage(contentsOfFile: path),
          let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
          let c = NSBitmapImageRep(cgImage: cg).colorAt(x: cg.width / 2, y: cg.height / 2)?.usingColorSpace(.deviceRGB)
    else { return "?" }
    func dist(_ x: NSColor) -> CGFloat {
        pow(c.redComponent - x.redComponent, 2) + pow(c.greenComponent - x.greenComponent, 2) + pow(c.blueComponent - x.blueComponent, 2)
    }
    let best = palette.min { dist($0.1) < dist($1.1) }!
    return dist(best.1) < 0.15 ? best.0 : "other"
}
func shown() -> [String] { displays.map(onScreen) }

func watch(_ label: String, seconds: Double, start: Date = Date()) {
    print("\n### \(label)")
    var last = ""
    while Date().timeIntervalSince(start) < seconds {
        let line = shown().enumerated().map { "screen\($0.offset)=\($0.element)" }.joined(separator: " ")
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

/// What the app does after Move to Trash (WallpaperMonitor.restartImageExtension).
func restartImageExtension() { sh("/usr/bin/pkill -f WallpaperImageExtension.appex") }

var results: [String] = []
func trial(_ name: String, trashOn index: Int?, folders: [URL]) {
    let before = shown()
    var note = "plain restart"
    if let index {
        let file = folders[index].appendingPathComponent("\(before[index]).png")
        do {
            try FileManager.default.trashItem(at: file, resultingItemURL: nil)
            note = "trashed \(before[index]) on screen\(index)"
        } catch {
            note = "could not trash \(file.lastPathComponent): \(error)"
        }
    }
    let start = Date()
    restartImageExtension()
    watch("\(name): \(note); before: \(before) (t=0 at restart)", seconds: 8, start: start)
    let after = shown()
    let verdicts = displays.indices.map { i -> String in
        let changed = after[i] != before[i]
        return i == index ? "screen\(i) \(changed ? "CHANGED (good)" : "KEPT trashed picture (bad)")"
                          : "screen\(i) \(changed ? "CHANGED" : "kept")"
    }
    let line = "\(name): \(note): \(before) -> \(after): \(verdicts.joined(separator: ", "))"
    print(line)
    results.append(line)
}

func setUp(_ label: String, folders: [URL]) -> Date {
    for (d, folder) in zip(displays, folders) {
        try! NSWorkspace.shared.setDesktopImageURL(folder, for: d.screen, options: [:])
    }
    sleep(3)
    setShuffleFrequency("shuffle_every_1_minute")
    let restart = Date()
    sh("killall WallpaperAgent")
    watch("\(label): agent restarted, shuffling every minute (t=0 at restart)", seconds: 12, start: restart)
    return restart
}

// Separate folders.
let separate = [makeFolder("Trial0", colors: Array(palette[0..<4])), makeFolder("Trial1", colors: Array(palette[4..<8]))]
_ = setUp("separate folders", folders: separate)
trial("S1", trashOn: 0, folders: separate)
trial("S2", trashOn: 1, folders: separate)
trial("S3", trashOn: nil, folders: separate)
trial("S4", trashOn: nil, folders: separate)
trial("S5", trashOn: 0, folders: separate)
trial("S6", trashOn: nil, folders: separate)

// One folder for both displays.
let shared = makeFolder("TrialShared", colors: palette)
_ = setUp("shared folder", folders: [shared, shared])
trial("T1", trashOn: 0, folders: [shared, shared])
trial("T2", trashOn: 1, folders: [shared, shared])
trial("T3", trashOn: nil, folders: [shared, shared])
trial("T4", trashOn: 0, folders: [shared, shared])
// When does the next one-minute change come after the last restart?
watch("after T4: waiting for the next scheduled change (t=0 at T4's restart + 8 s)", seconds: 75)

print("\n### where the image extension keeps its state")
print(sh("ls -d ~/Library/Containers/*allpaper* ~/Library/Group\\ Containers/*allpaper* 2>&1; for d in ~/Library/Containers/*allpaper*/Data ~/Library/Group\\ Containers/*allpaper*; do find \"$d\" -type f -mmin -10 2>&1 | head -20; done; find ~/Library/Application\\ Support/com.apple.wallpaper -maxdepth 3 2>&1 | head -30"))
print(agentLogLines(containing: ["restore", "persist", "cached image", "shuffle order"]).split(separator: "\n").filter { !$0.contains("Unable to persist") }.suffix(12).joined(separator: "\n"))
agentLog.terminate()

print("\n### SUMMARY")
for line in results { print(line) }
print("\nDONE")
