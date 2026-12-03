// Scene driver for the LayoutFlip app preview. It launches the Debug build in demo state, prepares TextEdit,
// then plays the scenes from PLAN.md with human timing and logs every event with a wall-clock time.
//
// Build: swiftc -O -o assets/bin/drive drive/Driver.swift
// Usage: drive prepare --lang en|uk --app /path/to/LayoutFlip.app
//        drive scene <1-7|all> --lang en|uk [--log assets/takes/<name>.events.jsonl]
//        drive restore
//
// The process that runs it needs Accessibility (to post events and read other apps' UI).

import AppKit
import ApplicationServices
import Carbon
import Foundation

// MARK: - Arguments

let args = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}
let lang = option("--lang") ?? "en"
let logURL = option("--log").map(URL.init(fileURLWithPath:))
var rng = SystemRandomNumberGenerator()

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("drive: \(message)\n".utf8))
    exit(1)
}

// MARK: - Event log

let logHandle: FileHandle? = {
    guard let logURL else { return nil }
    FileManager.default.createFile(atPath: logURL.path, contents: nil)
    return try? FileHandle(forWritingTo: logURL)
}()

/// One JSON line per event: wall-clock seconds, kind (the sfx.json role) and detail.
func log(_ kind: String, _ detail: String = "") {
    let t = Date().timeIntervalSince1970
    let line = String(format: "{\"t\":%.4f,\"kind\":\"%@\",\"detail\":\"%@\"}\n", t, kind, detail)
    logHandle?.write(Data(line.utf8))
    print(line, terminator: "")
}

func pause(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
func jitter(_ range: ClosedRange<Double>) -> Double { Double.random(in: range, using: &rng) }

// MARK: - Input sources

let sources = ["en": "com.apple.keylayout.ABC", "uk": "com.apple.keylayout.Ukrainian-PC"]

func selectInputSource(_ id: String) {
    let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
    guard let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource],
          let source = list.first else { fail("input source \(id) is not enabled in System Settings") }
    TISSelectInputSource(source)
    log("input_source", id)
    pause(0.3)
}

// MARK: - Keyboard

/// Physical keys by their ABC character; Ukrainian words are typed as the keys under them.
let keyCodes: [Character: CGKeyCode] = [
    "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05, "z": 0x06, "x": 0x07, "c": 0x08, "v": 0x09,
    "b": 0x0B, "q": 0x0C, "w": 0x0D, "e": 0x0E, "r": 0x0F, "y": 0x10, "t": 0x11, "o": 0x1F, "u": 0x20, "i": 0x22,
    "p": 0x23, "l": 0x25, "j": 0x26, "k": 0x28, "n": 0x2D, "m": 0x2E, " ": 0x31,
]
let source = CGEventSource(stateID: .hidSystemState)

func post(_ code: CGKeyCode, down: Bool, flags: CGEventFlags = []) {
    guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
    event.flags = flags
    event.post(tap: .cghidEventTap)
}

func tap(_ code: CGKeyCode, flags: CGEventFlags = [], kind: String = "key", detail: String = "") {
    log(kind, detail)
    post(code, down: true, flags: flags)
    pause(jitter(0.03...0.05))
    post(code, down: false, flags: flags)
}

/// Types physical keys with 70-110 ms between them and a longer beat before Space.
func type(_ keys: String) {
    for ch in keys {
        guard let code = keyCodes[ch] else { fail("no key code for \(ch)") }
        if ch == " " { pause(0.15) }
        tap(code, kind: ch == " " ? "space" : "key", detail: String(ch))
        pause(jitter(0.07...0.11))
    }
}

func pressReturn() { tap(CGKeyCode(kVK_Return), kind: "key", detail: "return") }
func pressEscape() { tap(CGKeyCode(kVK_Escape), kind: "key", detail: "escape") }

/// Ctrl-Shift-Cmd-K, pressed the way a person does: modifiers down one by one, then K.
func pressActionHotKey() {
    let mods: [(CGKeyCode, CGEventFlags)] = [
        (CGKeyCode(kVK_Control), .maskControl), (CGKeyCode(kVK_Shift), .maskShift), (CGKeyCode(kVK_Command), .maskCommand),
    ]
    var flags: CGEventFlags = []
    for (code, flag) in mods {
        flags.insert(flag)
        log("hotkey", "modifier")
        post(code, down: true, flags: flags)
        pause(0.06)
    }
    tap(CGKeyCode(kVK_ANSI_K), flags: flags, kind: "hotkey", detail: "K")
    pause(0.05)
    for (code, flag) in mods.reversed() {
        flags.remove(flag)
        post(code, down: false, flags: flags)
    }
}

// MARK: - Mouse

func cursor() -> CGPoint { CGEvent(source: nil)?.location ?? .zero }

/// Moves the pointer along an eased path, then clicks.
func click(at target: CGPoint, detail: String) {
    let start = cursor()
    let steps = 40
    for i in 1...steps {
        let x = Double(i) / Double(steps)
        let e = x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
        let p = CGPoint(x: start.x + (target.x - start.x) * e, y: start.y + (target.y - start.y) * e)
        CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?
            .post(tap: .cghidEventTap)
        pause(0.012)
    }
    pause(0.12)
    log("mouse_click", detail)
    CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: target, mouseButton: .left)?
        .post(tap: .cghidEventTap)
    pause(0.07)
    CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: target, mouseButton: .left)?
        .post(tap: .cghidEventTap)
}

// MARK: - Accessibility

func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
    return value as? T
}

func frame(of element: AXUIElement) -> CGRect? {
    guard let p: AXValue = attribute(element, kAXPositionAttribute), let s: AXValue = attribute(element, kAXSizeAttribute)
    else { return nil }
    var point = CGPoint.zero, size = CGSize.zero
    AXValueGetValue(p, .cgPoint, &point)
    AXValueGetValue(s, .cgSize, &size)
    return CGRect(origin: point, size: size)
}

func app(_ bundleID: String) -> NSRunningApplication? {
    NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
}

let layoutFlipID = "app.layoutflip.mac"

/// Finds the first element under `root` whose title, description or value contains `text`.
func find(_ text: String, in root: AXUIElement, depth: Int = 0) -> AXUIElement? {
    if depth > 25 { return nil }
    for key in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute] {
        if let s: String = attribute(root, key), s.localizedCaseInsensitiveContains(text) { return root }
    }
    guard let children: [AXUIElement] = attribute(root, kAXChildrenAttribute) else { return nil }
    for child in children {
        if let hit = find(text, in: child, depth: depth + 1) { return hit }
    }
    return nil
}

func layoutFlip() -> AXUIElement {
    guard let running = app(bundleIdentifier()) else { fail("LayoutFlip is not running; run `drive prepare` first") }
    return AXUIElementCreateApplication(running.processIdentifier)
}

func bundleIdentifier() -> String { option("--bundle-id") ?? layoutFlipID }

func statusItemCenter() -> CGPoint {
    guard let bar: AXUIElement = attribute(layoutFlip(), "AXExtrasMenuBar"),
          let items: [AXUIElement] = attribute(bar, kAXChildrenAttribute), let item = items.first,
          let f = frame(of: item) else { fail("cannot find the LayoutFlip menu bar item through Accessibility") }
    return CGPoint(x: f.midX, y: f.midY)
}

/// Clicks a row of the open panel by its localized title, waiting up to two seconds for it to appear.
func clickRow(_ titles: [String: String]) {
    guard let title = titles[lang] else { fail("no \(lang) title") }
    for _ in 0..<20 {
        if let row = find(title, in: layoutFlip()), let f = frame(of: row) {
            click(at: CGPoint(x: f.midX, y: f.midY), detail: title)
            return
        }
        pause(0.1)
    }
    fail("cannot find \"\(title)\" in LayoutFlip's windows")
}

// MARK: - Preparation

let workDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let documentURL = workDir.appendingPathComponent("assets/takes/demo.rtf")

func run(_ path: String, _ arguments: [String]) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = arguments
    try? p.run()
    p.waitUntilExit()
}

func prepare() {
    guard let appPath = option("--app") else { fail("pass --app /path/to/LayoutFlip.app") }
    // Quit any running LayoutFlip so only the demo instance corrects text.
    for running in NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier()) {
        running.terminate()
    }
    pause(1)
    let locale = lang == "uk" ? "uk_UA" : "en_US"
    var launch = [
        "-n", appPath, "--args",
        "-AppleLanguages", "(\(lang))", "-AppleLocale", locale,
        "-layoutAutomaticReplacementEnabled", "YES", "-layoutCorrectionPaused", "NO",
        "-layoutExceptions", "<>", "-layoutApplicationProfiles", "<>", "-layoutActionHotKey", "<>",
    ]
    if let season = option("--season") { launch += ["-LayoutFlipSeasonPreview", season] }
    run("/usr/bin/open", launch)
    pause(2)

    // A fresh document: 28 pt text on a plain page.
    try? FileManager.default.createDirectory(at: documentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    let rtf = "{\\rtf1\\ansi\\deff0{\\fonttbl{\\f0 HelveticaNeue;}}\\f0\\fs56 }"
    try? rtf.write(to: documentURL, atomically: true, encoding: .utf8)
    run("/usr/bin/open", ["-a", "TextEdit", documentURL.path])
    pause(2)

    // Center the TextEdit window in a 16:9 area of the main screen.
    guard let textEdit = app("com.apple.TextEdit") else { fail("TextEdit did not start") }
    textEdit.activate()
    let axApp = AXUIElementCreateApplication(textEdit.processIdentifier)
    if let windows: [AXUIElement] = attribute(axApp, kAXWindowsAttribute), let window = windows.first,
       let screen = NSScreen.main {
        let w = screen.frame.width * 0.5, h = screen.frame.height * 0.42
        var origin = CGPoint(x: (screen.frame.width - w) / 2, y: (screen.frame.height - h) / 2)
        var size = CGSize(width: w, height: h)
        if let p = AXValueCreate(.cgPoint, &origin) { AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, p) }
        if let s = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, s) }
    }
    selectInputSource(sources["en"]!)
    print("ready: LayoutFlip (\(lang)) and TextEdit are up")
}

func restore() {
    for running in NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier()) {
        running.terminate()
    }
    print("demo LayoutFlip quit; start your usual copy again if you use one")
}

// MARK: - Scenes (times follow PLAN.md)

func focusTextEdit() {
    app("com.apple.TextEdit")?.activate()
    pause(0.4)
}

let scenes: [Int: () -> Void] = [
    1: { // ghbdsn + Space -> привіт; the layout flips to Ukrainian.
        focusTextEdit(); selectInputSource(sources["en"]!)
        pause(0.6); type("ghbdsn "); pause(3.6)
    },
    2: { // руддщ + Space -> hello; the layout flips back.
        focusTextEdit(); selectInputSource(sources["uk"]!)
        pause(0.5); type("hello "); pause(2.6)
    },
    3: { // щл + Space -> suggestion ok; the action panel; Return -> Replace.
        focusTextEdit(); selectInputSource(sources["uk"]!)
        pause(0.5); type("ok "); pause(1.3)
        pressActionHotKey(); pause(1.0)
        pressReturn(); log("confirm"); pause(2.0)
    },
    4: { // The menu bar panel.
        pause(0.8); click(at: statusItemCenter(), detail: "status item"); log("panel_open"); pause(3.0)
    },
    5: { // Mac Resources from the open panel.
        clickRow(["en": "Mac Resources", "uk": "Ресурси Mac"]); log("rings_fill"); pause(3.4)
    },
    6: { // Cleaning: the person types unlock on the real keyboard; the driver waits for the cover to go.
        pressEscape(); pause(0.4)
        click(at: statusItemCenter(), detail: "status item"); pause(0.8)
        clickRow(["en": "Clean Keyboard", "uk": "Чищення клавіатури"]); pause(1.2)
        clickRow(["en": "Start Cleaning", "uk": "Почати чищення"]); log("cleaning_dark")
        print(">>> type unlock and press Return on the real keyboard")
        pause(25)
    },
    7: { // End card: Settings with the app icon.
        click(at: statusItemCenter(), detail: "status item"); pause(0.8)
        clickRow(["en": "Settings", "uk": "Налаштування"]); log("end_chime"); pause(3.0)
    },
]

// MARK: - Main

guard AXIsProcessTrusted() else {
    fail("this process needs Accessibility: System Settings → Privacy & Security → Accessibility")
}

switch args.first {
case "prepare": prepare()
case "restore": restore()
case "scene":
    guard args.count > 1 else { fail("which scene?") }
    let which = args[1] == "all" ? Array(1...7) : [Int(args[1]) ?? 0]
    for n in which {
        guard let scene = scenes[n] else { fail("no scene \(n)") }
        log("scene_start", String(n))
        scene()
        log("scene_end", String(n))
    }
default:
    fail("usage: drive prepare|scene|restore …")
}
