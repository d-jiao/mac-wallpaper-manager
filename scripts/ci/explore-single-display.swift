// Temporary CI exploration: can one display get a new picture right away, with its countdown restarted
// at its own interval, without restarting the wallpaper agent (which changes every display)?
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

let agent = "/System/Library/CoreServices/WallpaperAgent.app"
let keywords = "skip|shuffle|advance|nextimage|nextwallpaper|refresh|reload|choice|select|apply|setwallpaper|frequency|rotate|timer"

// MARK: - Static: what do the private frameworks and the Skip control call?

print("### Private framework binaries")
let frameworks = sh("ls -d /System/Library/PrivateFrameworks/Wallpaper*.framework").split(separator: "\n").map(String.init)
for fw in frameworks {
    let name = URL(fileURLWithPath: fw).deletingPathExtension().lastPathComponent
    let binary = FileManager.default.fileExists(atPath: "\(fw)/Versions/A/\(name)") ? "\(fw)/Versions/A/\(name)" : "\(fw)/\(name)"
    print("\n--- \(name): \(sh("dyld_info -exports '\(binary)' 2>&1 | wc -l").trimmingCharacters(in: .whitespacesAndNewlines)) exports")
    print(sh("dyld_info -exports '\(binary)' 2>&1 | xcrun swift-demangle --simplified | grep -i -E '\(keywords)' | grep -v -i -E 'aerial|metadata|descriptor|witness|conformance|CodingKeys|getter|modify|Equatable|Hashable|Codable|unsafeMutableAddressor' | sort -u | head -120"))
}

print("\n### What the Skip Wallpaper control and the intents extension import (non-system-library symbols)")
for appex in ["WallpaperControlsExtension", "WallpaperIntents"] {
    let binary = "\(agent)/Contents/PlugIns/\(appex).appex/Contents/MacOS/\(appex)"
    print("--- \(appex)")
    print(sh("dyld_info -imports '\(binary)' 2>&1 | grep -i -E 'wallpaper|eyecandy' | xcrun swift-demangle --simplified | sort -u | head -80"))
}

print("\n### Agent: linked frameworks")
print(sh("otool -L '\(agent)/Contents/MacOS/WallpaperAgent' | grep -i -E 'wallpaper|eyecandy'"))

print("\n### Entitlements")
let settingsExtensions = sh("find /System/Library/ExtensionKit /System/Applications/System\\ Settings.app -maxdepth 4 -iname '*allpaper*' 2>/dev/null").split(separator: "\n").map(String.init)
for path in ["\(agent)", "\(agent)/Contents/PlugIns/WallpaperControlsExtension.appex", "\(agent)/Contents/PlugIns/WallpaperIntents.appex"] + settingsExtensions {
    print("--- \(path)")
    print(sh("codesign -d --entitlements - '\(path)' 2>&1 | grep -v -E '^Executable' | head -40"))
}

print("\n### ObjC classes and methods in the private frameworks")
for fw in frameworks {
    let name = URL(fileURLWithPath: fw).deletingPathExtension().lastPathComponent
    guard dlopen("\(fw)/\(name)", RTLD_NOW) != nil else { print("--- \(name): dlopen failed"); continue }
    var count: UInt32 = 0
    let image = FileManager.default.fileExists(atPath: "\(fw)/Versions/A/\(name)") ? "\(fw)/Versions/A/\(name)" : "\(fw)/\(name)"
    guard let names = objc_copyClassNamesForImage(image, &count) else { print("--- \(name): no ObjC classes"); continue }
    print("--- \(name): \(count) classes")
    for i in 0..<Int(count) {
        let className = String(cString: names[i])
        guard let cls = objc_getClass(names[i]) as? AnyClass else { continue }
        var methods: [String] = []
        for (target, prefix) in [(cls, "-"), (object_getClass(cls)!, "+")] as [(AnyClass, String)] {
            var n: UInt32 = 0
            if let list = class_copyMethodList(target, &n) {
                for j in 0..<Int(n) { methods.append(prefix + NSStringFromSelector(method_getName(list[j]))) }
                free(list)
            }
        }
        let interesting = methods.filter { $0.range(of: keywords, options: [.regularExpression, .caseInsensitive]) != nil }
        if !interesting.isEmpty || className.range(of: "client|service|connection|xpc|manager", options: [.regularExpression, .caseInsensitive]) != nil {
            print("  \(className): \(interesting.prefix(30).joined(separator: " "))")
        }
    }
}

// MARK: - Dynamic: does re-applying the folder through the public API restart only that display?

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
try! NSWorkspace.shared.setDesktopImageURL(folder, for: screen, options: [:])
sleep(3)
restartWithOneMinuteShuffle()
print("\nstore at start:\n    \(storeSummary())")
print("\nfull options of the first entry:")
print(sh("plutil -p '\(indexURL.path)' | head -80"))

// X1: re-apply the same folder. Changes the picture? Frequency kept? When does the next change come?
// (The agent restarted ~20 s before, so a change at ~40 s means the old countdown kept running,
// at ~60 s means X1 restarted it at 1 minute, none within 75 s means it was reset to 30 minutes.)
sleep(16)
let x1 = Date()
try! NSWorkspace.shared.setDesktopImageURL(folder, for: screen, options: [:])
watch("X1: same folder re-applied, empty options (t=0 at set)", seconds: 75, start: x1)
print("  store after X1:\n    \(storeSummary())")

// X2: legacy desktop picture keys in the options, in case the agent's legacy bridge reads them.
restartWithOneMinuteShuffle()
sleep(16)
let legacy: [NSWorkspace.DesktopImageOptionKey: Any] = [
    NSWorkspace.DesktopImageOptionKey(rawValue: "Change"): "TimeInterval",
    NSWorkspace.DesktopImageOptionKey(rawValue: "ChangeTime"): 60,
    NSWorkspace.DesktopImageOptionKey(rawValue: "Random"): true,
    NSWorkspace.DesktopImageOptionKey(rawValue: "ChangePath"): folder.path,
]
let x2 = Date()
do {
    try NSWorkspace.shared.setDesktopImageURL(folder, for: screen, options: legacy)
} catch {
    print("X2 error: \(error)")
}
watch("X2: same folder re-applied with legacy ChangeTime=60 options (t=0 at set)", seconds: 75, start: x2)
print("  store after X2:\n    \(storeSummary())")

// X3: a single file, then the folder again after the file is on screen.
restartWithOneMinuteShuffle()
sleep(14)
let x3 = Date()
let current = openFiles().split(separator: " ").first.map(String.init) ?? "red.png"
let other = colors.map { "\($0.0).png" }.first { $0 != current }!
try! NSWorkspace.shared.setDesktopImageURL(folder.appendingPathComponent(other), for: screen, options: [:])
usleep(1_500_000)
try! NSWorkspace.shared.setDesktopImageURL(folder, for: screen, options: [:])
watch("X3: file \(other) then the folder (t=0 at the file)", seconds: 75, start: x3)
print("  store after X3:\n    \(storeSummary())")

print("\nDONE")
