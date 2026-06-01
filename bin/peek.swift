import Foundation
import CoreGraphics
import AppKit
import ApplicationServices
import ScreenCaptureKit

// MARK: - Window enumeration via CGWindowList

struct WinInfo {
    let id: CGWindowID
    let pid: pid_t
    let owner: String
    let title: String
    let bounds: CGRect
    let layer: Int
}

func listWindows(matching needle: String?, includeTitle: Bool = false) -> [WinInfo] {
    let opts: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
    guard let raw = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] else { return [] }
    var out: [WinInfo] = []
    for d in raw {
        guard let id = d[kCGWindowNumber as String] as? CGWindowID,
              let pid = d[kCGWindowOwnerPID as String] as? pid_t,
              let owner = d[kCGWindowOwnerName as String] as? String,
              let layer = d[kCGWindowLayer as String] as? Int,
              let bDict = d[kCGWindowBounds as String] as? [String: CGFloat],
              let b = CGRect(dictionaryRepresentation: bDict as CFDictionary)
        else { continue }
        let title = (d[kCGWindowName as String] as? String) ?? ""
        if layer != 0 { continue }
        if b.width < 50 || b.height < 50 { continue }
        if let n = needle {
            let inOwner = owner.localizedCaseInsensitiveContains(n)
            let inTitle = title.localizedCaseInsensitiveContains(n)
            if includeTitle {
                if !inOwner && !inTitle { continue }
            } else {
                if !inOwner { continue }
            }
        }
        out.append(WinInfo(id: id, pid: pid, owner: owner, title: title, bounds: b, layer: layer))
    }
    // Prefer exact owner match, then prefix match, then anything.
    if let n = needle {
        out.sort { a, b in
            func score(_ w: WinInfo) -> Int {
                if w.owner.compare(n, options: .caseInsensitive) == .orderedSame { return 0 }
                if w.owner.lowercased().hasPrefix(n.lowercased()) { return 1 }
                if w.owner.localizedCaseInsensitiveContains(n) { return 2 }
                return 3
            }
            return score(a) < score(b)
        }
    }
    return out
}

// MARK: - Capture methods

func captureScreencapture(windowID: CGWindowID, to path: String) throws {
    let p = Process()
    p.launchPath = "/usr/sbin/screencapture"
    p.arguments = ["-l\(windowID)", "-o", "-x", path]
    try p.run(); p.waitUntilExit()
    if p.terminationStatus != 0 { throw NSError(domain: "screencapture", code: Int(p.terminationStatus)) }
}

@available(macOS 14.0, *)
func captureSCK(windowID: CGWindowID, to path: String) async throws {
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    guard let win = content.windows.first(where: { $0.windowID == windowID }) else {
        throw NSError(domain: "sck", code: 404)
    }
    let filter = SCContentFilter(desktopIndependentWindow: win)
    let cfg = SCStreamConfiguration()
    cfg.width = Int(win.frame.width * 2)
    cfg.height = Int(win.frame.height * 2)
    cfg.showsCursor = false
    cfg.capturesAudio = false
    let img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
    let url = URL(fileURLWithPath: path)
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
        throw NSError(domain: "sck", code: 2)
    }
    CGImageDestinationAddImage(dest, img, nil)
    if !CGImageDestinationFinalize(dest) { throw NSError(domain: "sck", code: 3) }
}

// MARK: - Accessibility tree

func axTree(pid: pid_t, maxDepth: Int = 10) -> String {
    let app = AXUIElementCreateApplication(pid)
    var out = ""
    walkAX(app, depth: 0, maxDepth: maxDepth, into: &out)
    return out
}

func walkAX(_ el: AXUIElement, depth: Int, maxDepth: Int, into out: inout String) {
    if depth > maxDepth { return }
    let role = axString(el, kAXRoleAttribute) ?? "?"
    let title = axString(el, kAXTitleAttribute) ?? ""
    let value = axString(el, kAXValueAttribute) ?? ""
    let label = axString(el, kAXDescriptionAttribute) ?? ""
    let id = axString(el, kAXIdentifierAttribute) ?? ""
    var pos = ""
    if let p = axPoint(el, kAXPositionAttribute), let s = axSize(el, kAXSizeAttribute) {
        pos = " @(\(Int(p.x)),\(Int(p.y))) \(Int(s.width))x\(Int(s.height))"
    }
    let pad = String(repeating: "  ", count: depth)
    var line = "\(pad)\(role)"
    if !id.isEmpty { line += " #\(id)" }
    if !title.isEmpty { line += " title=\(title.prefix(60).debugDescription)" }
    if !label.isEmpty && label != title { line += " label=\(label.prefix(60).debugDescription)" }
    if !value.isEmpty { line += " value=\(value.prefix(80).debugDescription)" }
    line += pos
    out += line + "\n"
    var childrenRef: CFTypeRef?
    if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &childrenRef) == .success,
       let children = childrenRef as? [AXUIElement] {
        for c in children { walkAX(c, depth: depth + 1, maxDepth: maxDepth, into: &out) }
    }
}

func axString(_ el: AXUIElement, _ attr: String) -> String? {
    var ref: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, attr as CFString, &ref) == .success else { return nil }
    if let s = ref as? String { return s }
    if let n = ref as? NSNumber { return n.stringValue }
    return nil
}

func axPoint(_ el: AXUIElement, _ attr: String) -> CGPoint? {
    var ref: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, attr as CFString, &ref) == .success else { return nil }
    var p = CGPoint.zero
    if AXValueGetValue(ref as! AXValue, .cgPoint, &p) { return p }
    return nil
}

func axSize(_ el: AXUIElement, _ attr: String) -> CGSize? {
    var ref: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, attr as CFString, &ref) == .success else { return nil }
    var s = CGSize.zero
    if AXValueGetValue(ref as! AXValue, .cgSize, &s) { return s }
    return nil
}

// MARK: - Timing

func timed<T>(_ label: String, _ body: () throws -> T) rethrows -> T {
    let t0 = DispatchTime.now()
    let r = try body()
    let dt = Double(DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds) / 1_000_000
    FileHandle.standardError.write("[\(String(format: "%7.2f", dt)) ms] \(label)\n".data(using: .utf8)!)
    return r
}

func timedAsync<T>(_ label: String, _ body: () async throws -> T) async rethrows -> T {
    let t0 = DispatchTime.now()
    let r = try await body()
    let dt = Double(DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds) / 1_000_000
    FileHandle.standardError.write("[\(String(format: "%7.2f", dt)) ms] \(label)\n".data(using: .utf8)!)
    return r
}

// MARK: - CLI

func usage() -> Never {
    let msg = """
    peek — fast macOS app inspection

    USAGE:
      peek windows [needle]
      peek shot <needle> --method=screencapture|sck [--out=path.png]
      peek tree  <needle> [--depth=N]
      peek look  <needle> [--dir=/tmp/peek] [--depth=10]
      peek bench <needle>
    """
    FileHandle.standardError.write((msg + "\n").data(using: .utf8)!)
    exit(2)
}

func arg(_ args: [String], _ key: String) -> String? {
    for a in args { if a.hasPrefix("--\(key)=") { return String(a.dropFirst(key.count + 3)) } }
    return nil
}

let argv = Array(CommandLine.arguments.dropFirst())
guard let cmd = argv.first else { usage() }
let rest = Array(argv.dropFirst())

switch cmd {
case "windows":
    let needle = rest.first { !$0.hasPrefix("--") }
    let wins = timed("listWindows") { listWindows(matching: needle, includeTitle: true) }
    for w in wins {
        print("id=\(w.id) pid=\(w.pid) owner=\(w.owner.prefix(30)) title=\(w.title.prefix(40).debugDescription) bounds=(\(Int(w.bounds.minX)),\(Int(w.bounds.minY)) \(Int(w.bounds.width))x\(Int(w.bounds.height)))")
    }
case "shot":
    guard let needle = rest.first(where: { !$0.hasPrefix("--") }) else { usage() }
    let methodStr = arg(rest, "method") ?? "screencapture"
    let out = arg(rest, "out") ?? "/tmp/peek.png"
    let wins = listWindows(matching: needle, includeTitle: rest.contains("--include-title"))
    guard let w = wins.first else {
        FileHandle.standardError.write("no window matching \(needle)\n".data(using: .utf8)!); exit(1)
    }
    switch methodStr {
    case "screencapture":
        try timed("screencapture -l\(w.id)") { try captureScreencapture(windowID: w.id, to: out) }
    case "sck":
        if #available(macOS 14.0, *) {
            let sem = DispatchSemaphore(value: 0)
            var err: Error?
            Task {
                do { try await timedAsync("ScreenCaptureKit \(w.id)") { try await captureSCK(windowID: w.id, to: out) } }
                catch { err = error }
                sem.signal()
            }
            sem.wait()
            if let e = err { FileHandle.standardError.write("sck error: \(e)\n".data(using: .utf8)!); exit(1) }
        } else { FileHandle.standardError.write("sck requires macOS 14+\n".data(using: .utf8)!); exit(1) }
    default: usage()
    }
    print(out)
case "look":
    guard let needle = rest.first(where: { !$0.hasPrefix("--") }) else { usage() }
    let dir = arg(rest, "dir") ?? "/tmp/peek"
    let depth = Int(arg(rest, "depth") ?? "10") ?? 10
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let wins = listWindows(matching: needle, includeTitle: rest.contains("--include-title"))
    guard let w = wins.first else {
        FileHandle.standardError.write("no window matching \(needle)\n".data(using: .utf8)!); exit(1)
    }
    let shotPath = "\(dir)/shot.png"
    let treePath = "\(dir)/tree.txt"
    try captureScreencapture(windowID: w.id, to: shotPath)
    let tree = axTree(pid: w.pid, maxDepth: depth)
    try tree.write(toFile: treePath, atomically: true, encoding: .utf8)
    print("window: id=\(w.id) pid=\(w.pid) owner=\(w.owner) bounds=(\(Int(w.bounds.minX)),\(Int(w.bounds.minY)) \(Int(w.bounds.width))x\(Int(w.bounds.height)))")
    print("shot:   \(shotPath)")
    print("tree:   \(treePath) (\(tree.count) bytes)")
case "tree":
    guard let needle = rest.first(where: { !$0.hasPrefix("--") }) else { usage() }
    let depth = Int(arg(rest, "depth") ?? "10") ?? 10
    let wins = listWindows(matching: needle, includeTitle: rest.contains("--include-title"))
    guard let w = wins.first else { FileHandle.standardError.write("no window\n".data(using: .utf8)!); exit(1) }
    let tree = timed("axTree pid=\(w.pid)") { axTree(pid: w.pid, maxDepth: depth) }
    print(tree)
case "bench":
    guard let needle = rest.first(where: { !$0.hasPrefix("--") }) else { usage() }
    let wins = timed("listWindows") { listWindows(matching: needle) }
    guard let w = wins.first else { FileHandle.standardError.write("no window\n".data(using: .utf8)!); exit(1) }
    FileHandle.standardError.write("→ window id=\(w.id) pid=\(w.pid) \(w.owner) \(Int(w.bounds.width))x\(Int(w.bounds.height))\n".data(using: .utf8)!)
    // Warm up screencapture (first invocation pays subprocess + permission cost)
    try? captureScreencapture(windowID: w.id, to: "/tmp/peek_warm.png")
    for i in 1...3 {
        try timed("run\(i) screencapture") { try captureScreencapture(windowID: w.id, to: "/tmp/peek_sc_\(i).png") }
    }
    if #available(macOS 14.0, *) {
        for i in 1...3 {
            let sem = DispatchSemaphore(value: 0); var err: Error?
            Task {
                do { try await timedAsync("run\(i) sck         ") { try await captureSCK(windowID: w.id, to: "/tmp/peek_sk_\(i).png") } }
                catch { err = error }
                sem.signal()
            }
            sem.wait()
            if let e = err { FileHandle.standardError.write("sck err: \(e)\n".data(using: .utf8)!); break }
        }
    }
    for i in 1...3 {
        _ = timed("run\(i) axTree      ") { axTree(pid: w.pid, maxDepth: 6) }
    }
default: usage()
}
