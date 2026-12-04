// Temporary CI test: where does the time go after "Next Picture on All Screens"?
// Times each way of making macOS pick new pictures, with two displays and photo-sized JPEGs:
// when the agent and the image extension are running again, when a picture file is open, and when
// each screen shows a different picture.
import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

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
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

// The wallpaper processes' log, to see what they do in the meantime.
let logPath = "/tmp/next-timing-log.txt"
FileManager.default.createFile(atPath: logPath, contents: nil)
let logStream = Process()
logStream.executableURL = URL(fileURLWithPath: "/usr/bin/log")
logStream.arguments = ["stream", "--style", "compact", "--level", "debug", "--predicate",
                       "(process == \"WallpaperAgent\" OR process == \"WallpaperImageExtension\") AND NOT subsystem BEGINSWITH \"com.apple.launchservices\" AND NOT subsystem BEGINSWITH \"com.apple.defaults\" AND NOT subsystem == \"com.apple.CFBundle\""]
logStream.standardOutput = FileHandle(forWritingAtPath: logPath)
try! logStream.run()

_ = NSApplication.shared
struct Display {
    let screen: NSScreen
    let id: CGDirectDisplayID
    let bounds: CGRect
}
let displays: [Display] = NSScreen.screens.map { screen in
    let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! NSNumber).uint32Value
    return Display(screen: screen, id: id, bounds: CGDisplayBounds(id))
}
for (i, d) in displays.enumerated() { print("display \(i): \(d.screen.localizedName) \(d.bounds)") }

// Photo-sized JPEGs (6000x4000), each different: smooth random colour fields, a few MB each.
let home = FileManager.default.homeDirectoryForCurrentUser
let folder = home.appendingPathComponent("Pictures/NextTiming", isDirectory: true)
try? FileManager.default.removeItem(at: folder)
try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let made = Date()
for n in 0..<24 {
    let (sw, sh_) = (300, 200)
    var small = [UInt8](repeating: 0, count: sw * sh_ * 4)
    arc4random_buf(&small, small.count)
    let smallImage = CGImage(width: sw, height: sh_, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: sw * 4,
                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                             provider: CGDataProvider(data: Data(small) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    let ctx = CGContext(data: nil, width: 6000, height: 4000, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.draw(smallImage, in: CGRect(x: 0, y: 0, width: 6000, height: 4000))
    let url = folder.appendingPathComponent(String(format: "photo-%02d.jpg", n))
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
    CGImageDestinationFinalize(dest)
}
print("made 24 photos in \(Int(Date().timeIntervalSince(made))) s; sizes: \(sh("ls -lh \(folder.path) | awk 'NR>1{print $5}' | sort | uniq -c | sort -rn | head -3 | tr '\\n' ' '"))")

/// A fingerprint of what a display shows: a few pixels along one row.
func fingerprint(_ d: Display) -> String {
    let path = "/tmp/next-shot-\(d.id).png"
    _ = sh("screencapture -x -R \(Int(d.bounds.minX)),\(Int(d.bounds.minY) + 500),\(Int(d.bounds.width)),2 \(path)")
    guard let image = NSImage(contentsOfFile: path),
          let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return "?" }
    let rep = NSBitmapImageRep(cgImage: cg)
    var parts: [String] = []
    var total: CGFloat = 0
    for i in 1...12 {
        guard let c = rep.colorAt(x: cg.width * i / 13, y: 0)?.usingColorSpace(.deviceRGB) else { continue }
        total += c.redComponent + c.greenComponent + c.blueComponent
        parts.append(String(format: "%02x%02x%02x", Int(c.redComponent * 15), Int(c.greenComponent * 15), Int(c.blueComponent * 15)))
    }
    return total < 0.3 ? "black" : parts.joined()
}

func pid(_ pattern: String) -> String { sh("pgrep -f '\(pattern)' | head -1") }
func openPhotos() -> Int {
    Int(sh("lsof -n -P -w -F n -c WallpaperImage 2>/dev/null | grep -c NextTiming")) ?? 0
}
func clearRenderCache() -> String {
    sh("d=~/Library/Containers/com.apple.wallpaper.agent/Data/Library/Caches/com.apple.wallpaper.caches/extension-com.apple.wallpaper.extension.image; n=$(ls \"$d\" 2>/dev/null | wc -l | tr -d ' '); rm -f \"$d\"/* 2>/dev/null; echo \"$n cached renders removed\"")
}

var summary: [String] = []
let logTime = DateFormatter()
logTime.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
var lastA: (start: String, end: String)?
func trial(_ name: String, command: String, cold: Bool) {
    let cache = cold ? clearRenderCache() : "render cache kept"
    let before = displays.map(fingerprint)
    let agentBefore = pid("WallpaperAgent[.]app/Contents/MacOS/WallpaperAgent")
    let extensionBefore = pid("WallpaperImageExtension[.]appex")
    let wallStart = Date()
    print("\n### \(name) (\(cache)); start \(ISO8601DateFormatter.string(from: wallStart, timeZone: .current, formatOptions: [.withFullTime, .withFractionalSeconds]))")
    sh(command)
    var agentAt: Double?, extensionAt: Double?, fileAt: Double?
    var changedAt = [Double?](repeating: nil, count: displays.count)
    var settledAt = [Double?](repeating: nil, count: displays.count)
    var last = before
    var timeline: [String] = []
    /// Runs one check and notes it when it takes long; returns the result and the time it finished.
    func timed<T>(_ label: String, _ body: () -> T) -> (T, Double) {
        let started = Date()
        let result = body()
        let finished = Date().timeIntervalSince(wallStart)
        if Date().timeIntervalSince(started) > 0.4 {
            timeline.append(String(format: "%.2fs %@ took %.2fs", finished, label, Date().timeIntervalSince(started)))
        }
        return (result, finished)
    }
    while Date().timeIntervalSince(wallStart) < 15 {
        if agentAt == nil, case let (p, t) = timed("pgrep agent", { pid("WallpaperAgent[.]app/Contents/MacOS/WallpaperAgent") }), !p.isEmpty, p != agentBefore {
            agentAt = t
        }
        if extensionAt == nil, case let (p, t) = timed("pgrep extension", { pid("WallpaperImageExtension[.]appex") }), !p.isEmpty, p != extensionBefore {
            extensionAt = t
        }
        if fileAt == nil, extensionAt != nil, case let (n, t) = timed("lsof", { openPhotos() }), n > 0 { fileAt = t }
        for i in displays.indices {
            let (now, t) = timed("screenshot of screen\(i)", { fingerprint(displays[i]) })
            guard now != last[i] else { continue }
            timeline.append(String(format: "%.2fs screen%d=%@", t, i, now == "black" ? "black" : now == before[i] ? "same as before" : now == "?" ? "no screenshot" : "new picture"))
            if changedAt[i] == nil { changedAt[i] = t }
            if now != before[i] && now != "black" && now != "?" { settledAt[i] = t }
            last[i] = now
        }
    }
    func f(_ x: Double?) -> String { x.map { String(format: "%.2fs", $0) } ?? "-" }
    print("  " + timeline.joined(separator: "\n  "))
    if name.hasPrefix("A") { lastA = (logTime.string(from: wallStart.addingTimeInterval(-0.5)), logTime.string(from: wallStart.addingTimeInterval(12))) }
    let line = "\(name) [\(cold ? "cold" : "warm")]: agent running \(f(agentAt)), extension running \(f(extensionAt)), photo open \(f(fileAt)), "
        + displays.indices.map { "screen\($0) first change \(f(changedAt[$0])) new picture \(f(settledAt[$0]))" }.joined(separator: ", ")
    print(line)
    summary.append(line)
    sleep(3)
}

// Both displays shuffle the folder (setting a folder this way gives the default interval, 30 minutes,
// so no scheduled change interferes).
for d in displays { try! NSWorkspace.shared.setDesktopImageURL(folder, for: d.screen, options: [:]) }
sleep(8)
print("open photos: \(openPhotos())")

let methods: [(String, String)] = [
    ("A killall WallpaperAgent (the app's Next today)", "killall WallpaperAgent"),
    ("B killall -KILL WallpaperAgent", "killall -KILL WallpaperAgent"),
    ("C restart only the image extension", "pkill -f 'WallpaperImageExtension[.]appex'"),
    ("D restart only the image extension, SIGKILL", "pkill -KILL -f 'WallpaperImageExtension[.]appex'"),
]
for round in 0..<3 {
    for (name, command) in methods {
        trial(name, command: command, cold: round < 2)
    }
}

// What the agent and the extension logged during the last "A" trial.
logStream.terminate()
print("\n### wallpaper log, first 12 s of the last trial of A (filtered)")
let text = (try? String(contentsOfFile: logPath, encoding: .utf8)) ?? ""
if let (from, to) = lastA {
    let lines = text.split(separator: "\n").map(String.init).filter { line in
        let stamp = String(line.prefix(23))
        return stamp >= from && stamp < to && !line.contains("xpc.transaction") && !line.contains("CoreAnalytics")
            && !line.contains("runningboard") && !line.contains("TCC") && !line.contains("containermanager")
    }
    print("\(lines.count) lines")
    for line in lines.prefix(220) { print(String(line.prefix(230))) }
}

print("\n### SUMMARY")
for line in summary { print(line) }
print("\nDONE")
