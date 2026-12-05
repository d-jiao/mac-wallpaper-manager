// Temporary CI exploration: after macOS's wallpaper processes restart (as after a reboot), how can the
// app still tell which file each display shows?
// - Which files do WallpaperAgent and the image extension keep open or mapped?
// - What is the SHA-256 in the rendered-bitmap cache names computed from?
// - Does macOS save each display's current picture anywhere (Index.plist Shuffle, extension prefs)?
// - Which restart keeps the same picture on screen without the original file being open?
import AppKit
import CryptoKit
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

_ = NSApplication.shared
struct Display {
    let screen: NSScreen
    let id: CGDirectDisplayID
    let bounds: CGRect
}
let palette: [(String, NSColor)] = [
    ("red", NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1)), ("green", NSColor(deviceRed: 0, green: 1, blue: 0, alpha: 1)),
    ("blue", NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 1)), ("white", NSColor(deviceRed: 1, green: 1, blue: 1, alpha: 1)),
    ("yellow", NSColor(deviceRed: 1, green: 1, blue: 0, alpha: 1)), ("magenta", NSColor(deviceRed: 1, green: 0, blue: 1, alpha: 1)),
    ("cyan", NSColor(deviceRed: 0, green: 1, blue: 1, alpha: 1)), ("grey", NSColor(deviceRed: 0.5, green: 0.5, blue: 0.5, alpha: 1)),
]
let home = FileManager.default.homeDirectoryForCurrentUser
let indexURL = home.appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.plist")
let cacheDir = home.appendingPathComponent(
    "Library/Containers/com.apple.wallpaper.agent/Data/Library/Caches/com.apple.wallpaper.caches/extension-com.apple.wallpaper.extension.image")
let displays: [Display] = NSScreen.screens.map { screen in
    let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! NSNumber).uint32Value
    return Display(screen: screen, id: id, bounds: CGDisplayBounds(id))
}
for (i, d) in displays.enumerated() {
    let uuid = CGDisplayCreateUUIDFromDisplayID(d.id).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String } ?? "?"
    print("display \(i): \(d.screen.localizedName) \(d.bounds) uuid=\(uuid)")
}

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
    let path = "/tmp/restart-shot-\(d.id).png"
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

/// Picture files (in our test folders) and cache bitmaps each wallpaper process has open or mapped.
func openTestFiles() -> String {
    let out = sh("lsof -n -P -w -c Wallpaper 2>/dev/null | grep -E '/Pictures/Restart|\\.bmp' | awk '{ $2=\"\"; $3=\"\"; $6=\"\"; $7=\"\"; $8=\"\"; print }'")
    return out.split(separator: "\n").map { line in
        line.replacingOccurrences(of: cacheDir.path + "/", with: "<cache>/")
            .replacingOccurrences(of: home.path + "/Pictures/", with: "")
    }.sorted().joined(separator: " | ")
}

func watch(_ label: String, seconds: Double, start: Date = Date()) {
    print("\n### \(label)")
    var last = ""
    while Date().timeIntervalSince(start) < seconds {
        let line = shown().enumerated().map { "screen\($0.offset)=\($0.element)" }.joined(separator: " ") + "  open: " + openTestFiles()
        if line != last {
            print(String(format: "  %6.2fs  %@", Date().timeIntervalSince(start), line))
            last = line
        }
        usleep(250_000)
    }
}

// MARK: - Hash of the cache names

var hashCandidates: [String: String] = [:] // sha256 hex -> description
func addCandidates(for file: URL) {
    let path = file.path
    var variants: [(String, String)] = [
        ("path", path),
        ("file URL absoluteString", file.absoluteString),
        ("file:// + path (unescaped)", "file://" + path),
        ("standardized URL", file.standardizedFileURL.absoluteString),
        ("resolved path", file.resolvingSymlinksInPath().path),
        ("/System/Volumes/Data + path", "/System/Volumes/Data" + path),
        ("last path component", file.lastPathComponent),
        ("path relative to home", String(path.dropFirst(home.path.count + 1))),
        ("~ path", "~" + String(path.dropFirst(home.path.count))),
        ("lowercased path", path.lowercased()),
    ]
    if let resourceID = try? file.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier {
        variants.append(("file resource identifier", "\(resourceID)"))
    }
    for (label, string) in variants {
        hashCandidates[SHA256.hash(data: Data(string.utf8)).hex] = "\(file.lastPathComponent): \(label)"
    }
    if let data = try? Data(contentsOf: file) {
        hashCandidates[SHA256.hash(data: data).hex] = "\(file.lastPathComponent): file contents"
    }
    // UTF-16 path, as an NSString might be hashed.
    if let data = path.data(using: .utf16LittleEndian) {
        hashCandidates[SHA256.hash(data: data).hex] = "\(file.lastPathComponent): UTF-16LE path"
    }
}
extension Digest {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}

func cacheReport(_ label: String) {
    print("\n### cache bitmaps (\(label))")
    let names = (try? FileManager.default.contentsOfDirectory(atPath: cacheDir.path)) ?? []
    for name in names.sorted() {
        let attrs = try? FileManager.default.attributesOfItem(atPath: cacheDir.appendingPathComponent(name).path)
        let modified = (attrs?[.modificationDate] as? Date).map { String(format: "%.1fs ago", Date().timeIntervalSince($0)) } ?? "?"
        let hash = String(name.prefix(64))
        let match = hashCandidates[hash] ?? "NO MATCH"
        var setTime = ""
        let parts = name.split(separator: "-")
        if let last = parts.last?.split(separator: ".").first, let bits = UInt64(last, radix: 16) {
            let date = Date(timeIntervalSinceReferenceDate: Double(bitPattern: bits))
            setTime = " setTime=\(date) (\(String(format: "%.0fs ago", Date().timeIntervalSince(date))))"
        }
        print("  \(name.dropFirst(64)) modified \(modified)\(setTime) -> \(match)")
    }
    if names.isEmpty { print("  (none)") }
}

// MARK: - Saved state

func describe(_ value: Any, indent: String = "", depth: Int = 0) -> [String] {
    if depth > 14 { return [indent + "…"] }
    if let d = value as? [String: Any] {
        return d.keys.sorted().flatMap { key -> [String] in
            let v = d[key]!
            if v is [String: Any] || v is [Any] || (v as? Data).map(isPlist) == true {
                return [indent + key + ":"] + describe(v, indent: indent + "  ", depth: depth + 1)
            }
            return [indent + key + " = " + short(v)]
        }
    }
    if let a = value as? [Any] {
        return a.enumerated().flatMap { i, v -> [String] in
            [indent + "[\(i)]"] + describe(v, indent: indent + "  ", depth: depth + 1)
        }
    }
    if let data = value as? Data, isPlist(data), let inner = try? PropertyListSerialization.propertyList(from: data, format: nil) {
        return [indent + "(embedded plist)"] + describe(inner, indent: indent + "  ", depth: depth + 1)
    }
    return [indent + short(value)]
}
func isPlist(_ data: Data) -> Bool { data.starts(with: Data("bplist".utf8)) || data.starts(with: Data("<?xml".utf8)) }
func short(_ value: Any) -> String {
    if let data = value as? Data {
        if data.starts(with: Data("book".utf8)) || data.count > 200 {
            // Bookmarks and other blobs: show printable strings, which include paths.
            let allowed = Set("/._- ")
            let text = String(decoding: data, as: UTF8.self)
            let pieces: [Substring] = text.split(whereSeparator: { (c: Character) -> Bool in !(c.isLetter || c.isNumber || allowed.contains(c)) })
            let strings = pieces.filter { $0.count >= 4 }.prefix(12).joined(separator: " ")
            return "<\(data.count) bytes: \(strings)>"
        }
        return "<\(data.count) bytes \(data.prefix(48).map { String(format: "%02x", $0) }.joined())>"
    }
    return "\(value)".replacingOccurrences(of: "\n", with: " ")
}

func dumpPlist(_ url: URL, filter: ((String) -> Bool)? = nil, limit: Int = 120) {
    print("--- \(url.path.replacingOccurrences(of: home.path, with: "~"))")
    guard let data = try? Data(contentsOf: url),
          let root = try? PropertyListSerialization.propertyList(from: data, format: nil)
    else { print("  unreadable"); return }
    let lines = describe(root, indent: "  ")
    let shown = filter.map { f in lines.filter(f) } ?? lines
    print(shown.prefix(limit).joined(separator: "\n"))
    if shown.count > limit { print("  … \(shown.count - limit) more lines") }
}

func stateReport(_ label: String) {
    print("\n### saved state (\(label))")
    // Index.plist: only the parts about displays' desktops, without the Idle (screen saver) entries.
    dumpPlist(indexURL, limit: 400)
    let prefDirs = [
        "Library/Containers/com.apple.wallpaper.extension.image/Data/Library/Preferences",
        "Library/Containers/com.apple.wallpaper.agent/Data/Library/Preferences",
        "Library/Preferences",
    ]
    for dir in prefDirs {
        let files = sh("find '\(home.path)/\(dir)' -maxdepth 2 -iname '*wallpaper*' 2>/dev/null").split(separator: "\n")
        for file in files { dumpPlist(URL(fileURLWithPath: String(file)), limit: 80) }
    }
    print("--- other recently changed files in the wallpaper containers")
    print(sh("find ~/Library/Containers/com.apple.wallpaper.agent/Data ~/Library/Containers/com.apple.wallpaper.extension.image/Data ~/Library/Application\\ Support/com.apple.wallpaper -type f -mmin -5 2>/dev/null | grep -v '\\.bmp$' | head -30"))
}

// MARK: - Experiment

// Folder names with spaces, so a file URL and a plain path hash differently.
let folders = [makeFolder("Restart 0", colors: Array(palette[0..<4])), makeFolder("Restart 1", colors: Array(palette[4..<8]))]
for folder in folders {
    for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
        addCandidates(for: folder.appendingPathComponent(name))
    }
}
for (d, folder) in zip(displays, folders) {
    try! NSWorkspace.shared.setDesktopImageURL(folder, for: d.screen, options: [:])
}
watch("folders set (t=0), default interval", seconds: 8)

print("\n### all non-system files the wallpaper processes have open")
print(sh("lsof -n -P -w -c Wallpaper 2>/dev/null | grep -v -E ' /(System|usr|private/var/db|dev)/' | grep -v -E '(IPv4|IPv6|unix|KQUEUE|PIPE|NPOLICY|systm|CHR|DIR) ' | head -60"))
cacheReport("after setting folders")
stateReport("after setting folders")

func restart(_ label: String, _ command: String, seconds: Double = 15) {
    let before = shown()
    let start = Date()
    let output = sh(command)
    if !output.isEmpty { print("\n(\(label) output: \(output.trimmingCharacters(in: .whitespacesAndNewlines)))") }
    watch("\(label): `\(command)`; before \(before) (t=0 at command)", seconds: seconds, start: start)
    print("  result: \(before) -> \(shown())")
}

restart("A: agent, SIGTERM", "killall WallpaperAgent")
restart("B: agent, SIGKILL", "killall -9 WallpaperAgent")
restart("C: agent and image extension, SIGKILL", "killall -9 WallpaperAgent WallpaperImageExtension")
restart("D: image extension only", "killall WallpaperImageExtension")
restart("E: agent via launchctl kickstart", "launchctl kickstart -k gui/$(id -u)/com.apple.wallpaper.agent")
cacheReport("after restarts")

// Does the extension keep the file open over time, or release it once the picture is on screen?
watch("steady state for 2 minutes", seconds: 120)
cacheReport("end")
stateReport("end")
print("\nDONE")
