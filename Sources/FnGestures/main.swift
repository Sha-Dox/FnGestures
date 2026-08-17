import AppKit
import ApplicationServices
import CoreGraphics
import Darwin

final class TapHolder {
    var tap: CFMachPort?
}

var configManager: ConfigManager!
var fnState: FnState!
var engine: GestureEngine!
var holder = TapHolder()
var menuController: MenuController!
var multitouchRef: Multitouch?
var tapMode = "not running"
let debug = CommandLine.arguments.contains("--debug")

var logHandle: FileHandle?
let logLock = NSLock()

func appLog(_ s: String) {
    let line = "[FnGestures] \(s)\n"
    logLock.lock()
    if let h = logHandle {
        h.seekToEndOfFile()
        h.write(line.data(using: .utf8)!)
    }
    logLock.unlock()
    if debug {
        print("[FnGestures]", s)
        fflush(stdout)
    }
}

func openPane(_ pane: String) {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
        NSWorkspace.shared.open(url)
    }
}

// MARK: - launch at login (LaunchAgent)

func agentPlistPath() -> URL {
    FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/com.mert.fngestures.plist")
}

func launchAtLoginEnabled() -> Bool {
    FileManager.default.fileExists(atPath: agentPlistPath().path)
}

func setLaunchAtLogin(_ on: Bool) {
    let url = agentPlistPath()
    if on {
        let exe = Bundle.main.executablePath ?? CommandLine.arguments[0]
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key><string>com.mert.fngestures</string>
            <key>ProgramArguments</key><array><string>\(exe)</string></array>
            <key>RunAtLoad</key><true/>
            <key>ProcessType</key><string>Interactive</string>
        </dict>
        </plist>
        """
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? xml.write(to: url, atomically: true, encoding: .utf8)
        appLog("launch at login enabled: \(exe)")
    } else {
        try? FileManager.default.removeItem(at: url)
        appLog("launch at login disabled")
    }
}

// MARK: - middle-click sharing

// FnGestures holds the MultitouchSupport contact-frame callback only while fn is
// down. MiddleClick's callback is replaced in that window, so relaunch it on fn
// release so it re-claims the callback and three-finger-tap middle-click works.
// ponytail: relaunch-per-fn-release; only needed because the framework delivers
// frames to a single callback. Skip if the user quits MiddleClick on purpose.
func ensureMiddleClick() {
    appLog("fn released — relaunching MiddleClick to restore middle-click")
    ActionRunner.runShell("/bin/sleep 0.5; /usr/bin/killall MiddleClick; /bin/sleep 0.3; /usr/bin/open -a MiddleClick")
}

// MARK: - menu

let gestureFriendly: [(String, String)] = [
    ("scrollUp", "Scroll Up"),
    ("scrollDown", "Scroll Down"),
    ("scrollLeft", "Scroll Left"),
    ("scrollRight", "Scroll Right"),
    ("threeFingerSwipeUp", "3-Finger Swipe Up"),
    ("threeFingerSwipeDown", "3-Finger Swipe Down"),
    ("threeFingerSwipeLeft", "3-Finger Swipe Left"),
    ("threeFingerSwipeRight", "3-Finger Swipe Right"),
    ("fourFingerSwipeUp", "4-Finger Swipe Up"),
    ("fourFingerSwipeDown", "4-Finger Swipe Down"),
    ("fourFingerSwipeLeft", "4-Finger Swipe Left"),
    ("fourFingerSwipeRight", "4-Finger Swipe Right"),
    ("pinchIn", "Pinch In"),
    ("pinchOut", "Pinch Out"),
    ("rotateLeft", "Rotate Left"),
    ("rotateRight", "Rotate Right"),
    ("oneFingerTap", "One-Finger Tap"),
    ("twoFingerTap", "Two-Finger Tap"),
    ("threeFingerTap", "Three-Finger Tap"),
    ("leftClick", "Click"),
    ("rightClick", "Right Click"),
]

let scrollPresets: [(String, Action?)] = [
    ("None", nil),
    ("Volume (smooth)", Action(type: "scrollVolume")),
    ("Brightness (smooth)", Action(type: "scrollBrightness")),
    ("Volume Up", .media("volumeUp")),
    ("Volume Down", .media("volumeDown")),
    ("Play/Pause", .media("playPause")),
    ("Next Track", .media("next")),
    ("Previous Track", .media("previous")),
    ("Mute", .media("mute")),
]

let presets: [(String, Action?)] = [
    ("None", nil),
    ("Volume Up", .media("volumeUp")),
    ("Volume Down", .media("volumeDown")),
    ("Play/Pause", .media("playPause")),
    ("Next Track", .media("next")),
    ("Previous Track", .media("previous")),
    ("Mute", .media("mute")),
    ("Brightness Up", .media("brightnessUp")),
    ("Brightness Down", .media("brightnessDown")),
]

final class PresetPick {
    let gesture: String
    let action: Action?
    init(gesture: String, action: Action?) {
        self.gesture = gesture
        self.action = action
    }
}

final class SensPick {
    let gesture: String
    let sensitivity: Double
    init(gesture: String, sensitivity: Double) {
        self.gesture = gesture
        self.sensitivity = sensitivity
    }
}

let sensitivityOptions: [Double] = [0.5, 1.0, 1.5, 2.0, 3.0, 4.0]

func sameAction(_ a: Action?, _ b: Action?) -> Bool {
    switch (a, b) {
    case (nil, nil): return true
    case let (a?, b?):
        switch (a.type, b.type) {
        case ("media", "media"): return a.media == b.media
        case ("shell", "shell"): return a.command == b.command
        case ("mouse", "mouse"): return a.button == b.button
        case ("key", "key"): return a.key == b.key && a.mods == b.mods
        case ("open", "open"): return a.target == b.target && a.kind == b.kind
        default: return a.type == b.type
        }
    default: return false
    }
}

final class MenuController: NSObject {
    private let configManager: ConfigManager
    private let onReload: () -> Void
    let menu = NSMenu()

    init(configManager: ConfigManager, statusItem: NSStatusItem, onReload: @escaping () -> Void) {
        self.configManager = configManager
        self.onReload = onReload
        super.init()
        statusItem.menu = menu
    }

    func build(tapStatus: String) {
        menu.removeAllItems()
        let cfg = configManager.current

        let enabled = NSMenuItem(title: "Enabled", action: #selector(toggleEnabled(_:)), keyEquivalent: "")
        enabled.target = self
        enabled.state = cfg.enabled ? .on : .off
        menu.addItem(enabled)

        menu.addItem(.separator())

        let gesturesItem = NSMenuItem(title: "Gestures", action: nil, keyEquivalent: "")
        let gesturesMenu = NSMenu()
        for (gname, fname) in gestureFriendly {
            let item = NSMenuItem(title: fname, action: nil, keyEquivalent: "")
            let sub = NSMenu()
            let current = cfg.gestures.first { $0.gesture == gname && $0.modifiers.isEmpty }?.action
            let list = (gname == "scrollUp" || gname == "scrollDown") ? scrollPresets : presets
            for (label, action) in list {
                let it = NSMenuItem(title: label, action: #selector(pickPreset(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = PresetPick(gesture: gname, action: action)
                it.state = sameAction(current, action) ? .on : .off
                sub.addItem(it)
            }
            sub.addItem(.separator())
            let custom = NSMenuItem(title: "Custom Command…", action: #selector(customCommand(_:)), keyEquivalent: "")
            custom.target = self
            custom.representedObject = gname
            sub.addItem(custom)

            let keyCombo = NSMenuItem(title: "Key Combo…", action: #selector(keyCombo(_:)), keyEquivalent: "")
            keyCombo.target = self
            keyCombo.representedObject = gname
            sub.addItem(keyCombo)

            sub.addItem(.separator())
            let sensItem = NSMenuItem(title: "Sensitivity", action: nil, keyEquivalent: "")
            let sensMenu = NSMenu()
            let currentSens = configManager.sensitivity(for: gname)
            for s in sensitivityOptions {
                let it = NSMenuItem(title: "\(s)×", action: #selector(pickSensitivity(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = SensPick(gesture: gname, sensitivity: s)
                it.state = abs(currentSens - s) < 0.01 ? .on : .off
                sensMenu.addItem(it)
            }
            sensItem.submenu = sensMenu
            sub.addItem(sensItem)

            item.submenu = sub
            gesturesMenu.addItem(item)
        }
        gesturesItem.submenu = gesturesMenu
        menu.addItem(gesturesItem)

        menu.addItem(.separator())

        let swallow = NSMenuItem(title: "Swallow Scroll While Holding fn", action: #selector(toggleSwallow(_:)), keyEquivalent: "")
        swallow.target = self
        swallow.state = cfg.swallowScroll ? .on : .off
        menu.addItem(swallow)

        let natural = NSMenuItem(title: "Natural Scroll Direction", action: #selector(toggleNatural(_:)), keyEquivalent: "")
        natural.target = self
        natural.state = cfg.naturalScroll ? .on : .off
        menu.addItem(natural)

        let invert = NSMenuItem(title: "Invert Swipe Directions", action: #selector(toggleInvert(_:)), keyEquivalent: "")
        invert.target = self
        invert.state = cfg.invertSwipes ? .on : .off
        menu.addItem(invert)

        let mt = NSMenuItem(title: "Multi-Touch (swipes, pinch, taps)", action: #selector(toggleMultitouch(_:)), keyEquivalent: "")
        mt.target = self
        mt.state = cfg.multitouch ? .on : .off
        menu.addItem(mt)

        menu.addItem(.separator())

        let reload = NSMenuItem(title: "Reload Config", action: #selector(reloadConfig(_:)), keyEquivalent: "")
        reload.target = self
        menu.addItem(reload)

        let openConfig = NSMenuItem(title: "Open Config…", action: #selector(openConfig(_:)), keyEquivalent: "")
        openConfig.target = self
        menu.addItem(openConfig)

        menu.addItem(.separator())

        let listen = NSMenuItem(title: "Request Input Monitoring…", action: #selector(requestListen(_:)), keyEquivalent: "")
        listen.target = self
        menu.addItem(listen)

        let ax = NSMenuItem(title: "Request Accessibility…", action: #selector(requestAX(_:)), keyEquivalent: "")
        ax.target = self
        menu.addItem(ax)

        let reset = NSMenuItem(title: "Reset Permissions & Prompt Again", action: #selector(resetPermissions(_:)), keyEquivalent: "")
        reset.target = self
        menu.addItem(reset)

        let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin(_:)), keyEquivalent: "")
        login.target = self
        login.state = launchAtLoginEnabled() ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())

        let status = NSMenuItem(title: tapStatus, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)

        let quit = NSMenuItem(title: "Quit FnGestures", action: #selector(quit(_:)), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    @objc private func pickPreset(_ sender: NSMenuItem) {
        guard let pick = sender.representedObject as? PresetPick else { return }
        applyPreset(gesture: pick.gesture, action: pick.action)
    }

    func applyPreset(gesture: String, action: Action?) {
        configManager.mutate { cfg in
            cfg.gestures.removeAll { $0.gesture == gesture && $0.modifiers.isEmpty }
            if let a = action {
                cfg.gestures.append(GestureEntry(gesture: gesture, modifiers: [], action: a))
            }
        }
        DispatchQueue.main.async { rebuildMenu() }
    }

    @objc private func pickSensitivity(_ sender: NSMenuItem) {
        guard let pick = sender.representedObject as? SensPick else { return }
        configManager.setSensitivity(gesture: pick.gesture, sensitivity: pick.sensitivity)
        DispatchQueue.main.async { rebuildMenu() }
    }

    @objc private func customCommand(_ sender: NSMenuItem) {
        guard let gesture = sender.representedObject as? String else { return }
        let alert = NSAlert()
        alert.messageText = "Command for \(gesture)"
        alert.informativeText = "Runs via /bin/zsh -c"
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = "open -a Terminal"
        alert.accessoryView = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty else { return }
        configManager.mutate { cfg in
            cfg.gestures.removeAll { $0.gesture == gesture && $0.modifiers.isEmpty }
            cfg.gestures.append(GestureEntry(gesture: gesture, modifiers: [], action: .shell(field.stringValue)))
        }
        DispatchQueue.main.async { rebuildMenu() }
    }

    @objc private func keyCombo(_ sender: NSMenuItem) {
        guard let gesture = sender.representedObject as? String else { return }
        let alert = NSAlert()
        alert.messageText = "Key combo for \(gesture)"
        alert.informativeText = "Examples: space, right, cmd+shift+p, f5"
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = "cmd+shift+p"
        alert.accessoryView = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty else { return }
        let parts = field.stringValue.lowercased().split(separator: "+").map(String.init)
        guard let key = parts.last, ActionRunner.keyMap[key] != nil else {
            let bad = NSAlert()
            bad.messageText = "Unknown key: \(parts.last ?? "?")"
            bad.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            bad.runModal()
            return
        }
        configManager.mutate { cfg in
            cfg.gestures.removeAll { $0.gesture == gesture && $0.modifiers.isEmpty }
            cfg.gestures.append(GestureEntry(gesture: gesture, modifiers: [],
                                             action: .key(key, Array(parts.dropLast()))))
        }
        DispatchQueue.main.async { rebuildMenu() }
    }

    @objc private func toggleEnabled(_ sender: NSMenuItem) {
        configManager.toggleEnabled()
        sender.state = configManager.current.enabled ? .on : .off
    }

    @objc private func toggleSwallow(_ sender: NSMenuItem) {
        let new = !configManager.current.swallowScroll
        configManager.mutate { $0.swallowScroll = new }
        sender.state = new ? .on : .off
        onReload()
    }

    @objc private func toggleNatural(_ sender: NSMenuItem) {
        let new = !configManager.current.naturalScroll
        configManager.mutate { $0.naturalScroll = new }
        sender.state = new ? .on : .off
    }

    @objc private func toggleInvert(_ sender: NSMenuItem) {
        let new = !configManager.current.invertSwipes
        configManager.mutate { $0.invertSwipes = new }
        sender.state = new ? .on : .off
    }

    @objc private func toggleMultitouch(_ sender: NSMenuItem) {
        let new = !configManager.current.multitouch
        configManager.mutate { $0.multitouch = new }
        sender.state = new ? .on : .off
        if new {
            if multitouchRef == nil {
                multitouchRef = Multitouch()
            } else {
                multitouchRef?.enable()
            }
            appLog("multi-touch armed (will share trackpad: registers on fn hold)")
        } else {
            multitouchRef?.disable()
            appLog("multi-touch disabled — middle-click apps keep the trackpad callback")
        }
    }

    @objc private func reloadConfig(_ sender: Any?) {
        configManager.reload()
        onReload()
    }

    @objc private func openConfig(_ sender: Any?) {
        NSWorkspace.shared.open(configManager.url)
    }

    @objc private func requestListen(_ sender: Any?) {
        if #available(macOS 10.15, *) {
            if !CGPreflightListenEventAccess() {
                CGRequestListenEventAccess()
            }
        }
        openPane("Privacy_ListenEvent")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.onReload()
        }
    }

    @objc private func requestAX(_ sender: Any?) {
        openPane("Privacy_Accessibility")
    }

    @objc private func resetPermissions(_ sender: Any?) {
        ActionRunner.runShell("/usr/bin/tccutil reset ListenEvent com.mert.fngestures; /usr/bin/tccutil reset Accessibility com.mert.fngestures")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            self.requestListen(nil)
            if self.configManager.current.swallowScroll {
                let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                AXIsProcessTrustedWithOptions(opts)
            }
            openPane("Privacy_ListenEvent")
        }
    }

    @objc private func toggleLogin(_ sender: NSMenuItem) {
        setLaunchAtLogin(!launchAtLoginEnabled())
        sender.state = launchAtLoginEnabled() ? .on : .off
    }

    @objc private func quit(_ sender: Any?) {
        NSApplication.shared.terminate(nil)
    }
}

// MARK: - event tap

func makeTapCallback() -> CGEventTapCallBack {
    return { proxy, type, event, refcon in
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let t = holder.tap { CGEvent.tapEnable(tap: t, enable: true) }
            return nil
        }
        if event.getIntegerValueField(.eventSourceUserData) == ActionRunner.magic {
            return Unmanaged.passUnretained(event)
        }
        let consumed = engine.handle(type: type, event: event,
                                     swallow: configManager.current.swallowScroll)
        return consumed ? nil : Unmanaged.passUnretained(event)
    }
}

func createTap() -> Bool {
    if #available(macOS 10.15, *), !CGPreflightListenEventAccess() {
        tapMode = "waiting for Input Monitoring permission…"
        appLog("no Input Monitoring permission yet — waiting")
        return false
    }
    if let old = holder.tap {
        CGEvent.tapEnable(tap: old, enable: false)
    }
    holder.tap = nil
    let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        | CGEventMask(1 << CGEventType.keyUp.rawValue)
        | CGEventMask(1 << CGEventType.flagsChanged.rawValue)
        | CGEventMask(1 << CGEventType.scrollWheel.rawValue)
        | CGEventMask(1 << CGEventType.leftMouseDown.rawValue)
        | CGEventMask(1 << CGEventType.rightMouseDown.rawValue)
    let cb = makeTapCallback()
    let wantActive = configManager.current.swallowScroll
    let useActive = wantActive && AXIsProcessTrusted()
    if wantActive && !useActive {
        appLog("Accessibility not granted — using listen-only (no scroll swallow)")
    }
    var tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                options: useActive ? .defaultTap : .listenOnly,
                                eventsOfInterest: mask, callback: cb, userInfo: nil)
    var isActive = useActive
    if tap == nil && useActive {
        appLog("active tap failed, falling back to listen-only")
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                options: .listenOnly,
                                eventsOfInterest: mask, callback: cb, userInfo: nil)
        isActive = false
    }
    guard let tap else {
        tapMode = "not running — grant Input Monitoring in System Settings"
        appLog("event tap creation failed (no Input Monitoring permission)")
        return false
    }
    holder.tap = tap
    let source = CFMachPortCreateRunLoopSource(nil, tap, 0)!
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    startTapWatchdog()
    tapMode = isActive ? "active (scroll swallowed while fn held)" : "listen-only"
    appLog("event tap created: \(tapMode)")
    return true
}

private var tapWatchdogTimer: Timer?

func startTapWatchdog() {
    tapWatchdogTimer?.invalidate()
    tapWatchdogTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
        if let t = holder.tap, !CGEvent.tapIsEnabled(tap: t) {
            CGEvent.tapEnable(tap: t, enable: true)
            appLog("watchdog re-enabled tap")
        }
    }
}

var retries = 0

func retryTap() {
    retries += 1
    if createTap() {
        rebuildMenu()
        return
    }
    if retries == 3 { openPane("Privacy_ListenEvent") }
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { retryTap() }
}

func rebuildMenu() {
    menuController.build(tapStatus: "Event tap: \(tapMode)")
}

// MARK: - main

// single instance
let appSupport = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/FnGestures")
try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
let lockFD = open(appSupport.appendingPathComponent(".lock").path, O_CREAT | O_RDWR, 0o644)
if lockFD >= 0 && flock(lockFD, LOCK_EX | LOCK_NB) != 0 {
    print("FnGestures is already running")
    exit(0)
}

FileManager.default.createFile(atPath: "/tmp/fngestures.log", contents: nil)
logHandle = try? FileHandle(forWritingTo: URL(fileURLWithPath: "/tmp/fngestures.log"))
appLog("started pid=\(getpid())")

let configURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".config/fngestures/config.json")
configManager = ConfigManager(url: configURL)
appLog("config path: \(configURL.path)")
appLog("naturalScroll: \(configManager.current.naturalScroll), swallowScroll: \(configManager.current.swallowScroll)")

fnState = FnState()
engine = GestureEngine(fnState: fnState, configManager: configManager, debug: debug)

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
if let button = statusItem.button {
    button.image = NSImage(systemSymbolName: "hand.tap.fill", accessibilityDescription: "FnGestures")
}
menuController = MenuController(configManager: configManager, statusItem: statusItem,
                                onReload: {
                                    _ = createTap()
                                    rebuildMenu()
                                })
menuController.build(tapStatus: "Event tap: starting…")

Multitouch.setFrameHandler { device, touches in
    engine.mtFrame(device: device, touches: touches)
}
// share the contact-frame callback: register only while fn is held, and hand it
// back to MiddleClick (via relaunch) when fn is released
engine.onFnChanged = { held in
    guard configManager.current.multitouch else { return }
    multitouchRef?.setActive(held)
    if !held {
        ensureMiddleClick()
    }
}
if configManager.current.multitouch {
    multitouchRef = Multitouch()
    if multitouchRef != nil {
        appLog("MultitouchSupport loaded (Finger size \(MemoryLayout<Finger>.size))")
        multitouchRef?.enable()
    } else {
        appLog("MultitouchSupport unavailable — multi-finger gestures disabled")
    }
} else {
    appLog("multi-touch disabled by config")
}

if #available(macOS 10.15, *) {
    if !CGPreflightListenEventAccess() {
        appLog("requesting Input Monitoring access")
        CGRequestListenEventAccess()
    }
}
if configManager.current.swallowScroll && !AXIsProcessTrusted() {
    let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    AXIsProcessTrustedWithOptions(opts)
}
if !createTap() {
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { showPermissionAlert() }
    retryTap()
}
rebuildMenu()

if let i = CommandLine.arguments.firstIndex(of: "--pick-preset"), i + 2 < CommandLine.arguments.count {
    let gesture = CommandLine.arguments[i + 1]
    let label = CommandLine.arguments[i + 2]
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
        let list = (gesture == "scrollUp" || gesture == "scrollDown") ? scrollPresets : presets
        let action = list.first { $0.0 == label }?.1
        appLog("debug pick-preset: \(gesture) -> \(label)")
        menuController.applyPreset(gesture: gesture, action: action)
    }
}

var permissionAlertShown = false

func showPermissionAlert() {
    guard !permissionAlertShown else { return }
    permissionAlertShown = true
    let alert = NSAlert()
    alert.messageText = "FnGestures needs permission"
    alert.informativeText = "Enable FnGestures in:\n\nSystem Settings → Privacy & Security → Input Monitoring\n\n(If it's already checked, toggle it off and on again.)\n\nThen choose \"Reload Config\" from the FnGestures menu."
    alert.addButton(withTitle: "Open Settings")
    alert.addButton(withTitle: "OK")
    NSApp.activate(ignoringOtherApps: true)
    if alert.runModal() == .alertFirstButtonReturn {
        openPane("Privacy_ListenEvent")
    }
}

app.run()
