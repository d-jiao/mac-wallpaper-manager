// Temporary CI test: can System Events (AppleScript) re-select one desktop's folder with its own change
// interval, so that display gets a new picture and a fresh countdown without touching the others?
import AppKit
import Foundation

setvbuf(stdout, nil, _IOLBF, 0)

@discardableResult
func sh(_ command: String) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/zsh")
    p.arguments = ["-c", "setopt nullglob; " + command]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    try? p.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

// MARK: - Helpers

let home = FileManager.default.homeDirectoryForCurrentUser
let indexURL = home.appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.plist")
let folder = home.appendingPathComponent("Pictures/Single", isDirectory: true)
let colors: [(String, NSColor)] = [("red", .red), ("green", .green), ("blue", .blue), ("yellow", .yellow), ("magenta", .magenta), ("cyan", .cyan)]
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

func onScreen() -> String {
    let path = "/tmp/single-shot.png"
    _ = sh("screencapture -x -R 0,300,300,10 \(path)")
    guard let image = NSImage(contentsOfFile: path),
          let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
          let c = NSBitmapImageRep(cgImage: cg).colorAt(x: cg.width / 2, y: cg.height / 2)?.usingColorSpace(.deviceRGB)
    else { return "?" }
    func d(_ x: NSColor) -> CGFloat {
        let x = x.usingColorSpace(.deviceRGB)!
        return pow(c.redComponent - x.redComponent, 2) + pow(c.greenComponent - x.greenComponent, 2) + pow(c.blueComponent - x.blueComponent, 2)
    }
    let best = colors.min { d($0.1) < d($1.1) }!
    return d(best.1) < 0.3 ? best.0 : "other"
}

func openFiles() -> String {
    sh("lsof -n -P -w -F n -c WallpaperImage | grep '^n' | cut -c2- | grep /Single/ | sed 's#.*/##' | tr '\\n' ' '")
}

func watch(_ label: String, seconds: Double, start: Date = Date()) {
    print("\n### \(label)")
    var last = ""
    while Date().timeIntervalSince(start) < seconds {
        let line = "screen=\(onScreen()) open=\(openFiles())"
        if line != last {
            print(String(format: "  %6.2fs  %@", Date().timeIntervalSince(start), line))
            last = line
        }
        usleep(200_000)
    }
}

func walkStore(write: Bool = true, _ visit: (String, inout [String: Any]) -> Void) {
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
    guard write else { return }
    try! PropertyListSerialization.data(fromPropertyList: result, format: .binary, options: 0).write(to: indexURL)
}

func setShuffleFrequency(_ id: String) {
    walkStore { _, desktop in
        guard var content = desktop["Content"] as? [String: Any], let data = content["EncodedOptionValues"] as? Data,
              var inner = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              var values = inner["values"] as? [String: Any] else { return }
        values["shuffleFrequency"] = ["picker": ["_0": ["id": id]]]
        inner["values"] = values
        content["EncodedOptionValues"] = try! PropertyListSerialization.data(fromPropertyList: inner, format: .binary, options: 0)
        desktop["Content"] = content
    }
}

/// Each Desktop entry: where, its keys, folder or file, frequency, dates.
func storeSummary() -> String {
    var lines: [String] = []
    walkStore(write: false) { path, desktop in
        let content = desktop["Content"] as? [String: Any] ?? [:]
        let choice = (content["Choices"] as? [[String: Any]])?.first ?? [:]
        let config = (choice["Configuration"] as? Data).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) }
        let options = (content["EncodedOptionValues"] as? Data).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) }
        let frequency = ((((options as? [String: Any])?["values"] as? [String: Any])?["shuffleFrequency"] as? [String: Any])?["picker"] as? [String: Any])?["_0"]
        let url = "\(((config as? [String: Any])?["url"] as? [String: Any])?["relative"] ?? "-")"
        lines.append("\(path): keys=\(desktop.keys.sorted()) content=\(content.keys.sorted()) choice=\(choice.keys.sorted()) url=\(url) freq=\(frequency.map { "\($0)" }?.replacingOccurrences(of: "\n", with: " ") ?? "-") lastSet=\(desktop["LastSet"] ?? "-") lastUse=\(desktop["LastUse"] ?? "-")")
    }
    return lines.joined(separator: "\n    ")
}

func restartWithOneMinuteShuffle() {
    setShuffleFrequency("shuffle_every_1_minute")
    sh("killall WallpaperAgent")
    sleep(4)
}

let screen = NSScreen.screens[0]

func osa(_ script: String) -> String {
    sh("osascript -e '\(script.replacingOccurrences(of: "'", with: "'\\''"))' 2>&1").trimmingCharacters(in: .whitespacesAndNewlines)
}

try! NSWorkspace.shared.setDesktopImageURL(folder, for: screen, options: [:])
sleep(3)
restartWithOneMinuteShuffle()
print("\n### System Events' view of the desktop")
print(osa("tell application \"System Events\" to get properties of desktop 1"))
print("store:\n    \(storeSummary())")

// S1: only the change interval. Does the agent take it, and does it restart the countdown or pick anew?
sleep(14)
var t = Date()
print("set change interval: " + osa("tell application \"System Events\" to tell desktop 1 to set change interval to 120"))
watch("S1: change interval set to 120 s (t=0 at set; restart was ~20 s before)", seconds: 50, start: t)
print("  store after S1:\n    \(storeSummary())")
print("  properties: " + osa("tell application \"System Events\" to get properties of desktop 1"))

// S2: re-select the same folder with rotation, random order and a 60 s interval, as one would in old System Preferences.
restartWithOneMinuteShuffle()
sleep(14)
t = Date()
print("S2 set: " + osa("""
tell application "System Events" to tell desktop 1
    set pictures folder to "\(folder.path)"
    set picture rotation to 1
    set random order to true
    set change interval to 60
end tell
"""))
watch("S2: folder + rotation + random + 60 s via System Events (t=0 at set)", seconds: 75, start: t)
print("  store after S2:\n    \(storeSummary())")

// S3: a single picture, then the folder with a 60 s interval (the file-then-folder step gives a new pick).
restartWithOneMinuteShuffle()
sleep(14)
t = Date()
let current = openFiles().split(separator: " ").first.map(String.init) ?? "red.png"
let other = colors.map { "\($0.0).png" }.first { $0 != current }!
print("S3 set: " + osa("""
tell application "System Events" to tell desktop 1
    set picture to "\(folder.appendingPathComponent(other).path)"
    delay 1.5
    set pictures folder to "\(folder.path)"
    set picture rotation to 1
    set random order to true
    set change interval to 60
end tell
"""))
watch("S3: picture \(other), then folder + 60 s via System Events (t=0 at start)", seconds: 80, start: t)
print("  store after S3:\n    \(storeSummary())")
print("\nDONE")
