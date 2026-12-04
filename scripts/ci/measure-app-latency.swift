// Temporary CI measurement: how long after the screen changes does the running app notice?
//
// Runs the real app (it logs each detected change to the unified log), makes macOS change the
// wallpaper, and compares the moment the screen changes with the moment the app logs the new picture.
// Covers Next (agent restart) right after launch, and timed changes after the app sat idle for a
// minute or more (when macOS may put a menu bar app into App Nap).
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

let app = CommandLine.arguments[1]
let home = FileManager.default.homeDirectoryForCurrentUser
let indexURL = home.appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.plist")
let folder = home.appendingPathComponent("Pictures/AppLatency", isDirectory: true)
let colors: [(String, NSColor)] = [
    ("red", .red), ("green", .green), ("blue", .blue), ("yellow", .yellow), ("magenta", .magenta), ("cyan", .cyan),
]

// Photo-sized JPEGs: left half a solid color (to recognise on screen), right half noise so they
// decode like real photos.
try? FileManager.default.removeItem(at: folder)
try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let width = 6000, height = 4000
for (name, color) in colors {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                               samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: width * 3, bitsPerPixel: 24)!
    let c = color.usingColorSpace(.deviceRGB)!
    let px = rep.bitmapData!
    var seed: UInt32 = 12345
    for y in 0..<height {
        for x in 0..<width {
            let i = (y * width + x) * 3
            if x < width / 2 {
                px[i] = UInt8(c.redComponent * 255); px[i + 1] = UInt8(c.greenComponent * 255); px[i + 2] = UInt8(c.blueComponent * 255)
            } else {
                seed = seed &* 1_103_515_245 &+ 12345
                px[i] = UInt8(truncatingIfNeeded: seed >> 16); px[i + 1] = UInt8(truncatingIfNeeded: seed >> 8); px[i + 2] = UInt8(truncatingIfNeeded: seed)
            }
        }
    }
    try! rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9])!.write(to: folder.appendingPathComponent("\(name).jpg"))
}
print("created \(colors.count) JPEGs of \(width)x\(height)")

func onScreen() -> String {
    let path = "/tmp/app-latency-shot.png"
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

func setShuffleFrequency(_ id: String) {
    func rewrite(_ v: Any) -> Any {
        if var d = v as? [String: Any] {
            for (k, x) in d {
                if k == "EncodedOptionValues", let data = x as? Data,
                   var inner = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                   var values = inner["values"] as? [String: Any] {
                    values["shuffleFrequency"] = ["picker": ["_0": ["id": id]]]
                    inner["values"] = values
                    d[k] = try! PropertyListSerialization.data(fromPropertyList: inner, format: .binary, options: 0)
                } else {
                    d[k] = rewrite(x)
                }
            }
            return d
        }
        if let a = v as? [Any] { return a.map(rewrite) }
        return v
    }
    let root = try! PropertyListSerialization.propertyList(from: Data(contentsOf: indexURL), format: nil)
    try! PropertyListSerialization.data(fromPropertyList: rewrite(root), format: .binary, options: 0).write(to: indexURL)
}

// The app's own log: one line per detected picture and per preview.
let logPath = "/tmp/app-latency-log.ndjson"
try? FileManager.default.removeItem(atPath: logPath)
FileManager.default.createFile(atPath: logPath, contents: nil)
let logStream = Process()
logStream.executableURL = URL(fileURLWithPath: "/usr/bin/log")
logStream.arguments = ["stream", "--style", "ndjson", "--level", "debug",
                       "--predicate", "subsystem == \"io.github.d-jiao.WallpaperManager\""]
logStream.standardOutput = FileHandle(forWritingAtPath: logPath)
try! logStream.run()

let formatter: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSZ"
    return f
}()

/// App log lines since `start`, as (time, message).
func appLog(since start: Date) -> [(Date, String)] {
    let text = (try? String(contentsOfFile: logPath, encoding: .utf8)) ?? ""
    return text.split(separator: "\n").compactMap { line in
        guard let json = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let stamp = json["timestamp"] as? String, let date = formatter.date(from: stamp),
              let message = json["eventMessage"] as? String, date >= start
        else { return nil }
        return (date, message)
    }
}

/// Watches the screen for `seconds`, then prints screen changes and the app's log on one timeline.
func watch(_ label: String, seconds: Double, start: Date = Date()) {
    print("\n### \(label)")
    var events: [(Date, String)] = []
    var last = "-"
    while Date().timeIntervalSince(start) < seconds {
        let screen = onScreen()
        if screen != last {
            events.append((Date(), "SCREEN \(screen)"))
            last = screen
        }
        usleep(100_000)
    }
    usleep(500_000)
    events += appLog(since: start).map { ($0.0, "APP    \($0.1)") }
    for (date, text) in events.sorted(by: { $0.0 < $1.0 }) {
        print(String(format: "  %7.2fs  %@", date.timeIntervalSince(start), text.replacingOccurrences(of: folder.path + "/", with: "")))
    }
}

for screen in NSScreen.screens {
    try! NSWorkspace.shared.setDesktopImageURL(folder, for: screen, options: [:])
}
sleep(3)
setShuffleFrequency("shuffle_every_1_minute")
sh("killall WallpaperAgent")
sleep(4)

let launch = Date()
sh("open '\(app)'")
watch("app launched (t=0 at launch)", seconds: 6, start: launch)

for i in 1...2 {
    let t0 = Date()
    sh("killall WallpaperAgent")
    watch("Next #\(i): agent restart (t=0 at kill)", seconds: 10, start: t0)
}

// Leave the app alone so macOS can nap it, and watch the next timed changes.
let idle = Date()
watch("idle app, timed 1-minute changes (t=0 at start of idle)", seconds: 200, start: idle)

// How does the wallpaper process hold the picture: an open file descriptor, or a memory mapping?
print("\n### lsof fields (f = fd or txt/mem, t = type)")
print(sh("lsof -n -P -w -F pcftn -c WallpaperImage | grep -E '^[pc]|AppLatency' -B2 | grep -v '^--' | head -40"))

func pids(prefix: String) -> [pid_t] {
    var buffer = [pid_t](repeating: 0, count: 8192)
    let count = buffer.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
    var result: [pid_t] = []
    var name = [CChar](repeating: 0, count: 256)
    for pid in buffer.prefix(Int(max(count, 0))) where pid > 0 {
        if proc_name(pid, &name, UInt32(name.count)) > 0, String(cString: name).hasPrefix(prefix) { result.append(pid) }
    }
    return result
}

func fdPaths(_ pid: pid_t) -> [String] {
    let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
    guard size > 0 else { return [] }
    let stride = MemoryLayout<proc_fdinfo>.stride
    var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / stride + 32)
    let used = fds.withUnsafeMutableBytes { proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count)) }
    var paths: [String] = []
    for fd in fds.prefix(Int(max(used, 0)) / stride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
        var info = vnode_fdinfowithpath()
        let expected = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
        guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, expected) == expected else { continue }
        paths.append(withUnsafeBytes(of: info.pvip.vip_path) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) })
    }
    return paths
}

func regionPaths(_ pid: pid_t) -> (paths: [String], calls: Int) {
    var paths: [String] = []
    var address: UInt64 = 0
    var calls = 0
    let expected = Int32(MemoryLayout<proc_regionwithpathinfo>.size)
    while calls < 100_000 {
        var info = proc_regionwithpathinfo()
        calls += 1
        // 22 = PROC_PIDREGIONPATHINFO2: the next region backed by a file.
        guard proc_pidinfo(pid, 22, address, &info, expected) == expected else { break }
        let path = withUnsafeBytes(of: info.prp_vip.vip_path) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        if !path.isEmpty, paths.last != path { paths.append(path) }
        let next = info.prp_prinfo.pri_address + info.prp_prinfo.pri_size
        guard next > address else { break }
        address = next
    }
    return (paths, calls)
}

print("### libproc")
let wallpaperPIDs = pids(prefix: "WallpaperImage")
print("pids: \(wallpaperPIDs)")
for pid in wallpaperPIDs {
    var start = Date()
    let fds = fdPaths(pid)
    let fdTime = Date().timeIntervalSince(start)
    start = Date()
    let regions = regionPaths(pid)
    let regionTime = Date().timeIntervalSince(start)
    print(String(format: "pid %d: %d fds in %.2f ms, %d region calls in %.2f ms", pid, fds.count, fdTime * 1000, regions.calls, regionTime * 1000))
    print("  fds with AppLatency: \(fds.filter { $0.contains("AppLatency") })")
    print("  regions with AppLatency: \(regions.paths.filter { $0.contains("AppLatency") })")
}
var start = Date()
for _ in 0..<20 { _ = pids(prefix: "WallpaperImage") }
print(String(format: "finding the process: %.2f ms", Date().timeIntervalSince(start) * 1000 / 20))
start = Date()
for _ in 0..<20 { _ = sh("lsof -n -P -w -F n -c WallpaperImage") }
print(String(format: "lsof run: %.2f ms wall", Date().timeIntervalSince(start) * 1000 / 20))

print("\napp process: " + sh("ps -o pid,stat,%cpu,time,command -c -p $(pgrep -x WallpaperManager) 2>&1"))
print("app CPU energy/timers: " + sh("top -l 1 -pid $(pgrep -x WallpaperManager) -stats pid,command,cpu,idlew,power,time 2>&1 | tail -2"))
sh("pkill -x WallpaperManager")
logStream.terminate()
print("\nDONE")
