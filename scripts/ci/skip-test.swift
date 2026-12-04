// Temporary CI test: does macOS's own "skip shuffled content" (what the Skip Wallpaper control calls)
// work from an ordinary app, give only that display a new picture, and restart only its countdown?
// Built with the stub interface in scripts/ci/stub against the SDK's Wallpaper.framework.
import AppKit
import Foundation
import Wallpaper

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

func makeVirtualDisplay(width: UInt32 = 1920, height: UInt32 = 1080) -> NSObject? {
    guard let descriptorClass = NSClassFromString("CGVirtualDisplayDescriptor") as? NSObject.Type,
          let displayClass = NSClassFromString("CGVirtualDisplay") as? NSObject.Type,
          let settingsClass = NSClassFromString("CGVirtualDisplaySettings") as? NSObject.Type,
          let modeClass = NSClassFromString("CGVirtualDisplayMode") as? NSObject.Type
    else { print("virtual display: classes missing"); return nil }

    let descriptor = descriptorClass.init()
    descriptor.setValue("CI Second Display", forKey: "name")
    descriptor.setValue(width, forKey: "maxPixelsWide")
    descriptor.setValue(height, forKey: "maxPixelsHigh")
    descriptor.setValue(NSValue(size: NSSize(width: 600, height: 340)), forKey: "sizeInMillimeters")
    descriptor.setValue(0x1234, forKey: "productID")
    descriptor.setValue(0x5678, forKey: "vendorID")
    descriptor.setValue(1, forKey: "serialNum")
    descriptor.setValue(DispatchQueue.main, forKey: "queue")

    func alloc(_ cls: AnyClass) -> AnyObject {
        (cls as AnyObject).perform(NSSelectorFromString("alloc"))!.takeUnretainedValue()
    }
    typealias InitWithObject = @convention(c) (AnyObject, Selector, AnyObject) -> AnyObject?
    let initDisplay = NSSelectorFromString("initWithDescriptor:")
    guard let display = unsafeBitCast(displayClass.instanceMethod(for: initDisplay), to: InitWithObject.self)(alloc(displayClass), initDisplay, descriptor) as? NSObject
    else { print("virtual display: init failed"); return nil }

    typealias InitMode = @convention(c) (AnyObject, Selector, UInt32, UInt32, Double) -> AnyObject
    let initMode = NSSelectorFromString("initWithWidth:height:refreshRate:")
    let mode = unsafeBitCast(modeClass.instanceMethod(for: initMode), to: InitMode.self)(alloc(modeClass), initMode, width, height, 60)

    let settings = settingsClass.init()
    settings.setValue(0, forKey: "hiDPI")
    settings.setValue([mode], forKey: "modes")
    typealias Apply = @convention(c) (AnyObject, Selector, AnyObject) -> Bool
    let apply = NSSelectorFromString("applySettings:")
    let ok = unsafeBitCast(displayClass.instanceMethod(for: apply), to: Apply.self)(display, apply, settings)
    print("virtual display: id \(display.value(forKey: "displayID") ?? "?"), applied \(ok)")
    return display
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

// A second display, so we can see whether the other screen is left alone.
_ = NSApplication.shared
let virtualDisplay = makeVirtualDisplay()
RunLoop.main.run(until: Date().addingTimeInterval(3))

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

let manager = WallpaperSettingsManager.shared
do {
    try await manager.synchronize()
    print("synchronize: ok")
} catch {
    print("synchronize error: \(error)")
}
print("desktop settings as this process sees them: \(manager.desktopWallpaperUserSettings.description.prefix(1500))")
for d in displays {
    do {
        print("canSkipShuffledContent(on: display \(d.id)) = \(try manager.canSkipShuffledContent(on: d.uuid))")
    } catch {
        print("canSkipShuffledContent(on: display \(d.id)) error: \(error)")
    }
}

// Skip display 0 about 20 s into its countdown. Ideal: display 0 changes now and next at ~60 s after
// the skip; display 1 changes only at ~40 s (60 s after the restart).
let skip = Date()
do {
    try await manager.skipShuffledContent(displayUUID: displays[0].uuid)
    print(String(format: "skip(display 0) returned after %.2f s", Date().timeIntervalSince(skip)))
} catch {
    print("skip(display 0) error: \(error)")
}
usleep(2_000_000)
print("\n### agent log around canSkip/skip")
print(agentLogLines(containing: ["skip", "entitle", "denied", "reject", "connection", "client", "message", "xpc", "error"]))
watch("after skipping display 0 (t=0 at skip; restart was \(Int(skip.timeIntervalSince(restart))) s earlier)", seconds: 70, start: skip)
print("  store:\n    \(storeSummary())")

if displays.count > 1 {
    let skip2 = Date()
    do {
        try await manager.skipShuffledContent(displayUUID: displays[1].uuid)
    } catch {
        print("skip(display 1) error: \(error)")
    }
    watch("after skipping display 1 (t=0 at skip)", seconds: 8, start: skip2)
}

let skipAll = Date()
do {
    try await manager.skipShuffledContent(displayUUID: nil)
} catch {
    print("skip(nil) error: \(error)")
}
watch("after skip(nil) (t=0 at skip)", seconds: 8, start: skipAll)
print("  store:\n    \(storeSummary())")
print("\n### last agent log lines")
print(agentLogLines())
agentLog.terminate()
withExtendedLifetime(virtualDisplay) {}
print("\nDONE")
