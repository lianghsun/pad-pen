import AppKit
import Network
import ScreenCaptureKit
import ApplicationServices

/// Localized UI string (Resources/*.lproj/Localizable.strings; the key is the English text).
func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }

// MARK: - App

final class App: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem!
    var overlayWindow: NSWindow!
    var overlay: OverlayView!
    var screenIndex = 0
    var usbListener: NWListener?
    var wifiListener: NWListener?
    var peer: Peer?
    var pending: [ObjectIdentifier: Peer] = [:]   // connections still handshaking (keeps them alive)
    var pairingWindow: PairingWindow?
    var conn: Peer? { peer }
    var lastFrame = Data()
    var captureBusy = false
    var frameInFlight = false   // back-pressure: never queue more than one screenshot
    var captureErrorLogged = false
    var autoClearOnChange = false
    /// Drawing-tablet mode: pen input goes to the app under the pen as real tablet events instead of the overlay.
    var tabletMode = UserDefaults.standard.bool(forKey: "tabletMode")
    lazy var tablet = VirtualTablet { [unowned self] in self.screen }
    var lastCapture = Date.distantPast
    /// adb from Android Studio's SDK or Homebrew (`brew install android-platform-tools`). Without it only Wi‑Fi works.
    lazy var adbPath: String = [
        NSString(string: "~/Library/Android/sdk/platform-tools/adb").expandingTildeInPath,
        "/opt/homebrew/bin/adb", "/usr/local/bin/adb",
    ].first { FileManager.default.isExecutableFile(atPath: $0) } ?? ""

    var screen: NSScreen { NSScreen.screens.indices.contains(screenIndex) ? NSScreen.screens[screenIndex] : NSScreen.screens[0] }

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // Ask for Accessibility (needed to send ←/→ to the slide app).
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if !CGPreflightScreenCaptureAccess() { _ = CGRequestScreenCaptureAccess() }

        makeOverlay()
        makeMenu()
        startServer()
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.adbReverseIfNeeded() }
        adbReverseIfNeeded()
        NSLog("SlidePen permissions: screen=\(CGPreflightScreenCaptureAccess()) accessibility=\(AXIsProcessTrusted())")
        // Heartbeat: Wi‑Fi can lose the "connection closed" signal, so both sides ping every second
        // and drop a link that has been silent for a few seconds.
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, let p = self.peer else { return }
            if Date().timeIntervalSince(p.lastHeard) > 5 { NSLog("SlidePen: tablet went silent, dropping"); p.close(); return }
            p.send(type: 23, payload: Data())   // PING
        }
        // Tablet mode needs a livelier picture (you watch the app draw); presenting is fine at ~3 fps.
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else { return }
            if !self.tabletMode && Date().timeIntervalSince(self.lastCapture) < 0.32 { return }
            self.captureTick()
        }
    }

    // Overlay window: transparent, click-through, above full-screen apps.
    func makeOverlay() {
        overlayWindow = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        overlayWindow.isOpaque = false
        overlayWindow.backgroundColor = .clear
        overlayWindow.hasShadow = false
        overlayWindow.ignoresMouseEvents = true
        overlayWindow.level = .screenSaver
        overlayWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        overlay = OverlayView(frame: NSRect(origin: .zero, size: screen.frame.size))
        overlayWindow.contentView = overlay
        overlayWindow.setFrame(screen.frame, display: true)
        overlayWindow.orderFrontRegardless()
    }

    func makeMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "✎"
        rebuildMenu()
    }

    func rebuildMenu() {
        let m = NSMenu()
        let state = NSMenuItem(title: peer.map { String(format: L("Tablet: connected (%@)"), $0.label) } ?? L("Tablet: not connected"), action: nil, keyEquivalent: "")
        state.isEnabled = false
        m.addItem(state)
        if !CGPreflightScreenCaptureAccess() {
            m.addItem(NSMenuItem(title: L("⚠️ No Screen Recording permission (click to open Settings)"), action: #selector(openCapturePrefs), keyEquivalent: ""))
        }
        if !AXIsProcessTrusted() {
            m.addItem(NSMenuItem(title: L("⚠️ No Accessibility permission — ◀ ▶ can't change slides (click to open Settings)"), action: #selector(openAXPrefs), keyEquivalent: ""))
        }
        m.addItem(.separator())
        let tm = NSMenuItem(title: L("Drawing tablet mode (pen goes into the app)"), action: #selector(toggleTabletMode), keyEquivalent: "t")
        tm.state = tabletMode ? .on : .off
        m.addItem(tm)
        m.addItem(.separator())
        m.addItem(NSMenuItem(title: L("Clear ink"), action: #selector(clearAll), keyEquivalent: "k"))
        let ac = NSMenuItem(title: L("Auto-clear on slide change"), action: #selector(toggleAutoClear), keyEquivalent: "")
        ac.state = autoClearOnChange ? .on : .off
        m.addItem(ac)
        m.addItem(.separator())
        let head = NSMenuItem(title: L("Display to annotate"), action: nil, keyEquivalent: ""); head.isEnabled = false
        m.addItem(head)
        for (i, s) in NSScreen.screens.enumerated() {
            let it = NSMenuItem(title: "  \(s.localizedName) (\(Int(s.frame.width))×\(Int(s.frame.height)))", action: #selector(pickScreen(_:)), keyEquivalent: "")
            it.tag = i; it.state = i == screenIndex ? .on : .off
            m.addItem(it)
        }
        m.addItem(.separator())
        m.addItem(NSMenuItem(title: L("Wi‑Fi pairing (QR code)…"), action: #selector(showPairing), keyEquivalent: "p"))
        m.addItem(NSMenuItem(title: L("Reset pairing (unpairs all tablets)"), action: #selector(resetPairing), keyEquivalent: ""))
        m.addItem(.separator())
        m.addItem(NSMenuItem(title: L("Quit SlidePen"), action: #selector(quit), keyEquivalent: "q"))
        for it in m.items where it.action != nil { it.target = self }
        statusItem.menu = m
        statusItem.button?.title = conn == nil ? "✎" : "✎●"
    }

    @objc func quit() { NSApp.terminate(nil) }
    @objc func showPairing() {
        pairingWindow = PairingWindow()
        pairingWindow?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc func resetPairing() {
        Pairing.reset()
        if peer?.secure == true { peer?.close() }
        pairingWindow?.close()
    }
    @objc func openAXPrefs() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @objc func openCapturePrefs() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }
    @objc func toggleAutoClear() { autoClearOnChange.toggle(); rebuildMenu() }
    @objc func toggleTabletMode() {
        tabletMode.toggle()
        UserDefaults.standard.set(tabletMode, forKey: "tabletMode")
        tablet.reset()
        clearAll()
        sendMode()
        if tabletMode && !AXIsProcessTrusted() { openAXPrefs() }
        rebuildMenu()
    }
    func sendMode() { send(type: 24, payload: Data([tabletMode ? 1 : 0])) }
    @objc func pickScreen(_ sender: NSMenuItem) {
        screenIndex = sender.tag
        overlayWindow.setFrame(screen.frame, display: true)
        overlay.frame = NSRect(origin: .zero, size: screen.frame.size)
        lastFrame = Data()
        clearAll()
        rebuildMenu()
    }
    @objc func clearAll() {
        overlay.strokes.removeAll(); overlay.needsDisplay = true
        send(type: 5, payload: Data())
    }

    // MARK: adb reverse (so the tablet reaches us via localhost over USB)
    func adbReverseIfNeeded() {
        // `defaults write io.github.lianghsun.slidepen disableUSB -bool YES` → Wi‑Fi only
        guard !UserDefaults.standard.bool(forKey: "disableUSB"), peer?.secure != false, FileManager.default.isExecutableFile(atPath: adbPath) else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: adbPath)
        p.arguments = ["reverse", "tcp:7788", "tcp:7788"]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try? p.run()
    }

    // MARK: Networking
    // USB: localhost:7788, reached through `adb reverse`; plain frames.
    // Wi‑Fi: :7789 on the LAN, advertised over Bonjour; encrypted with the pairing key.
    func startServer() {
        usbListener = makeListener(port: 7788, localhostOnly: true, secure: false)
        wifiListener = makeListener(port: Pairing.wifiPort, localhostOnly: false, secure: true)
    }

    func makeListener(port: UInt16, localhostOnly: Bool, secure: Bool) -> NWListener? {
        let params = NWParameters.tcp
        (params.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options)?.noDelay = true
        if localhostOnly { params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!) }
        guard let l = try? (localhostOnly ? NWListener(using: params) : NWListener(using: params, on: NWEndpoint.Port(rawValue: port)!)) else {
            NSLog("SlidePen: cannot listen on \(port)"); return nil
        }
        if secure { l.service = NWListener.Service(name: Pairing.macName, type: "_slidepen._tcp") }
        l.newConnectionHandler = { [weak self] c in self?.accept(c, secure: secure) }
        l.start(queue: .main)
        return l
    }

    func accept(_ c: NWConnection, secure: Bool) {
        let p = Peer(conn: c, secure: secure, pairingKey: secure ? Pairing.key : nil)
        pending[ObjectIdentifier(p)] = p
        p.onReady = { [weak self, weak p] in
            guard let self, let p else { return }
            self.pending[ObjectIdentifier(p)] = nil
            if let old = self.peer, old !== p {
                // One tablet at a time. Keep a live tablet rather than letting two of them kick each
                // other off forever; only a USB cable takes over from a Wi‑Fi tablet.
                let oldAlive = Date().timeIntervalSince(old.lastHeard) < 3
                if oldAlive && !(old.secure && !p.secure) {
                    NSLog("SlidePen: another tablet (\(p.label)) is already connected, refusing")
                    p.onClose = nil; p.close(); return
                }
                old.onClose = nil; old.close()
            }
            self.peer = p
            self.lastFrame = Data(); self.frameInFlight = false
            NSLog("SlidePen: tablet connected via \(p.label)")
            p.send(type: 21, payload: Data())                       // HELLO
            if !p.secure { p.send(type: 22, payload: Pairing.payload()) }  // USB → auto-pair for Wi‑Fi
            p.send(type: 24, payload: Data([self.tabletMode ? 1 : 0]))     // MODE
            self.rebuildMenu()
        }
        p.onFrame = { [weak self] type, payload in self?.handle(type: type, Reader(payload)) }
        p.onClose = { [weak self, weak p] in
            guard let self, let p else { return }
            self.pending[ObjectIdentifier(p)] = nil
            guard self.peer === p else { return }
            self.peer = nil; self.tablet.reset(); self.overlay.hover = nil; self.overlay.needsDisplay = true; self.rebuildMenu()
        }
        p.start()
    }

    func handle(type: UInt8, _ r: Reader) {
        if tabletMode { return handleTablet(type: type, r) }
        switch type {
        case 1: // BEGIN
            let id = r.i32(), color = r.i32(), w = CGFloat(r.f32())
            let pt = InkPoint(x: CGFloat(r.f32()), y: CGFloat(r.f32()), p: CGFloat(r.f32()))
            let u = UInt32(bitPattern: color)
            let ns = NSColor(srgbRed: CGFloat((u >> 16) & 0xff) / 255, green: CGFloat((u >> 8) & 0xff) / 255,
                             blue: CGFloat(u & 0xff) / 255, alpha: CGFloat(u >> 24) / 255)
            let s = Stroke(id: id, color: ns, width: w)
            s.points.append(pt)
            overlay.strokes.append(s)
            overlay.dirty(around: [pt], width: w)
        case 2: // POINT
            let id = r.i32()
            let pt = InkPoint(x: CGFloat(r.f32()), y: CGFloat(r.f32()), p: CGFloat(r.f32()))
            guard let s = overlay.strokes.last(where: { $0.id == id }) else { return }
            let prev = s.points.last
            s.points.append(pt)
            if s.isHighlighter { overlay.dirty(around: s.points, width: s.width) }
            else { overlay.dirty(around: prev.map { [$0, pt] } ?? [pt], width: s.width) }
        case 3: break // END
        case 4: // ERASE
            let id = r.i32()
            overlay.strokes.removeAll { $0.id == id }; overlay.needsDisplay = true
        case 5: overlay.strokes.removeAll(); overlay.needsDisplay = true
        case 6: // HOVER
            let x = CGFloat(r.f32()), y = CGFloat(r.f32())
            let old = overlay.hover
            overlay.hover = x < 0 ? nil : CGPoint(x: x, y: y)
            for h in [old, overlay.hover].compactMap({ $0 }) {
                let c = CGPoint(x: h.x * overlay.bounds.width, y: h.y * overlay.bounds.height)
                overlay.setNeedsDisplay(CGRect(x: c.x - 14, y: c.y - 14, width: 28, height: 28))
            }
        case 7: // KEY
            let next = r.i32() != 0
            if !AXIsProcessTrusted() { NSLog("SlidePen: key ignored, no Accessibility permission"); rebuildMenu() }
            sendSlideKey(next ? 124 : 123)  // → / ←
        default: break
        }
    }

    /// Tablet mode: the app under the pen does the drawing. A BEGIN with a fully transparent color is the eraser end.
    func handleTablet(type: UInt8, _ r: Reader) {
        switch type {
        case 1:
            _ = r.i32(); let color = UInt32(bitPattern: r.i32()); _ = r.f32()
            let x = CGFloat(r.f32()), y = CGFloat(r.f32()), p = CGFloat(r.f32())
            tablet.begin(x, y, p, eraser: color >> 24 == 0)
        case 2:
            _ = r.i32(); tablet.move(CGFloat(r.f32()), CGFloat(r.f32()), CGFloat(r.f32()))
        case 3: tablet.end()
        case 4: pressKey(6, flags: .maskCommand)   // undo button → ⌘Z in the app
        case 6: tablet.hover(CGFloat(r.f32()), CGFloat(r.f32()))
        case 7: sendSlideKey(r.i32() != 0 ? 124 : 123)
        default: break   // CLEAR: nothing to clear, the drawing belongs to the app
        }
    }

    func send(type: UInt8, payload: Data, done: (() -> Void)? = nil) {
        guard let p = peer else { done?(); return }
        p.send(type: type, payload: payload, done: done)
    }

    /// The app whose window is on top of the annotated display, i.e. what the tablet is showing.
    func appShownOnTablet() -> NSRunningApplication? {
        let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
        let bounds = CGDisplayBounds(displayID)
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for w in list {   // front to back
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                  let wb = CGRect(dictionaryRepresentation: b as CFDictionary),
                  wb.width > 100, wb.height > 100, wb.intersects(bounds) else { continue }
            return NSRunningApplication(processIdentifier: pid)
        }
        return nil
    }

    /// ← / → go to the app shown on the tablet, bringing it to the front first if needed,
    /// so slides change even if you last clicked somewhere else on the Mac.
    func sendSlideKey(_ code: CGKeyCode) {
        if let target = appShownOnTablet(), target != NSWorkspace.shared.frontmostApplication {
            target.activate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { self.pressKey(code) }
        } else {
            pressKey(code)
        }
    }

    func pressKey(_ code: CGKeyCode, flags: CGEventFlags = []) {
        let src = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down)
            if !flags.isEmpty { e?.flags = flags }
            e?.post(tap: .cghidEventTap)
        }
    }

    // MARK: Screen capture → tablet
    func captureTick() {
        // Only try once permission is granted; every failed attempt re-shows the system prompt.
        guard conn != nil, !captureBusy, !frameInFlight, CGPreflightScreenCaptureAccess() else { return }
        captureBusy = true
        lastCapture = Date()
        let target = screen
        let displayID = (target.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
        Task {
            defer { DispatchQueue.main.async { self.captureBusy = false } }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let display = content.displays.first(where: { $0.displayID == displayID }) else { return }
                let me = content.applications.filter { $0.processID == getpid() }
                let filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: [])
                let cfg = SCStreamConfiguration()
                let maxW = 1400.0
                let scale = min(1.0, maxW / Double(display.width))
                cfg.width = Int(Double(display.width) * scale)
                cfg.height = Int(Double(display.height) * scale)
                cfg.showsCursor = false
                let img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
                let rep = NSBitmapImageRep(cgImage: img)
                guard let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.6]) else { return }
                DispatchQueue.main.async {
                    guard jpg != self.lastFrame else { return }
                    let changedSlide = !self.lastFrame.isEmpty
                    self.lastFrame = jpg
                    if changedSlide && self.autoClearOnChange && !self.tabletMode && !self.overlay.strokes.isEmpty { self.clearAll() }
                    self.frameInFlight = true
                    self.send(type: 20, payload: jpg) { self.frameInFlight = false }
                }
            } catch {
                DispatchQueue.main.async {
                    if !self.captureErrorLogged { self.captureErrorLogged = true; NSLog("SlidePen capture failed: \(error)") }
                }
            }
        }
    }
}

// Big-endian payload reader.
final class Reader {
    let d: [UInt8]; var i = 0
    init(_ data: Data) { d = [UInt8](data) }
    func u32() -> UInt32 {
        guard i + 4 <= d.count else { return 0 }
        defer { i += 4 }
        return UInt32(d[i]) << 24 | UInt32(d[i + 1]) << 16 | UInt32(d[i + 2]) << 8 | UInt32(d[i + 3])
    }
    func i32() -> Int32 { Int32(bitPattern: u32()) }
    func f32() -> Float { Float(bitPattern: u32()) }
}
