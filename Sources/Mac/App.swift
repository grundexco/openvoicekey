import AppKit
import SwiftUI

@MainActor final class Application: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private var app: Controller!
    private var status: NSStatusItem!
    private var window: NSWindow!
    private var badge: NSPanel!
    private var timer: Timer?
    private var activeScreen: NSScreen?
    private var isSelfTest = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let testing = CommandLine.arguments.contains("--self-test")
        isSelfTest = testing
        do {
            guard let manifest = Bundle.main.url(forResource: "models", withExtension: "json") else {
                throw Problem("Missing model list. Rebuild OpenVoiceKey.")
            }
            let bundled = try Catalog.parse(Data(contentsOf: manifest))
            let root = testing ? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) :
                try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                    .appendingPathComponent("OpenVoiceKey", isDirectory: true)
            app = try Controller(store: Store(root), bundled: bundled, testing: testing)
            buildWindow()
            buildMenu()
            app.resetStatusItem = { [weak self] in self?.installItem() }
            app.onChange = { [weak self] in self?.sync() }
            app.showWindow = { [weak self] in self?.present() }
            sync()
            if testing {
                Task {
                    do {
                        try await selfTest()
                        print("PASS · app entry, shortcut capture, three indicators, isolated clipboards, local recognizer, dictionary and history")
                        try? FileManager.default.removeItem(at: root)
                        exit(0)
                    } catch {
                        try? FileManager.default.removeItem(at: root)
                        fputs("Self-test failed: \(error.localizedDescription)\n", stderr)
                        exit(1)
                    }
                }
                return
            }
            NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                                  name: NSApplication.didChangeScreenParametersNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(becameActive),
                                                    name: NSApplication.didBecomeActiveNotification, object: nil)
            let center = NSWorkspace.shared.notificationCenter
            center.addObserver(self, selector: #selector(loseFocus), name: NSWorkspace.didActivateApplicationNotification, object: nil)
            center.addObserver(self, selector: #selector(sleeping), name: NSWorkspace.willSleepNotification, object: nil)
            center.addObserver(self, selector: #selector(sleeping), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
            center.addObserver(self, selector: #selector(waking), name: NSWorkspace.didWakeNotification, object: nil)
            timer = Timer.scheduledTimer(withTimeInterval: 900, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.maintenance() }
            }
            present()
        } catch {
            if testing { fputs("Launch failed: \(error.localizedDescription)\n", stderr); exit(1) }
            let alert = NSAlert(error: error)
            alert.messageText = "OpenVoiceKey couldn’t start"
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    private func maintenance() {
        if app.settings.retention > 0 { app.prune() }
        app.checkIfDue()
    }

    func windowWillClose(_ notification: Notification) {
        app.preview(false)
        app.setTryMode(false)
    }

    @objc private func becameActive() {
        if app.scope == .local && Shortcut.allowed { app.refreshShortcut() }
        checkStatusItem()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @objc private func screensChanged() { activeScreen = nil; sync() }
    @objc private func loseFocus() { app.loseTarget() }
    @objc private func sleeping() { if !app.idle { app.cancel() } }
    @objc private func waking() { app.refreshShortcut(); maintenance(); checkStatusItem() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if window != nil { present() }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        app?.cancelDownload()
        app?.cancel(silent: true)
        app?.shortcut.disable()
    }

    private func buildWindow() {
        let size = NSSize(width: 764, height: 580)
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "OpenVoiceKey"
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 684, height: 516)
        window.contentView = NSHostingView(rootView: MainView(app: app))
        window.setContentSize(size)
        window.center()
        window.delegate = self
        badge = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 238, height: 54),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        badge.backgroundColor = .clear
        badge.isOpaque = false
        badge.hidesOnDeactivate = false
        badge.level = .statusBar
        badge.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        badge.contentView = NSHostingView(rootView: RecordingBadge(app: app))
    }

    private func installItem() {
        if let status { NSStatusBar.system.removeStatusItem(status) }
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
        status.isVisible = true
        status.button?.imagePosition = .imageOnly
        status.button?.setAccessibilityLabel("OpenVoiceKey dictation")
        sync()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.checkStatusItem() }
    }

    private func checkStatusItem() {
        guard let item = status, let button = item.button else { return }
        app.menuIconAvailable = item.isVisible && !button.isHidden && button.image != nil && button.frame.width > 0
    }

    private func buildMenu() {
        installItem()
        let bar = NSMenu()
        let main = bar.addItem(withTitle: "OpenVoiceKey", action: nil, keyEquivalent: "")
        let actions = NSMenu(title: "OpenVoiceKey")
        actions.addItem(withTitle: "Show Dictation", action: #selector(home), keyEquivalent: "1").target = self
        actions.addItem(withTitle: "Settings…", action: #selector(settings), keyEquivalent: ",").target = self
        actions.addItem(withTitle: "Restore Menu Bar Icon", action: #selector(restoreIcon), keyEquivalent: "").target = self
        actions.addItem(.separator())
        actions.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        actions.addItem(withTitle: "Quit OpenVoiceKey", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.submenu = actions
        let editing = bar.addItem(withTitle: "Edit", action: nil, keyEquivalent: "")
        let edit = NSMenu(title: "Edit")
        for (title, selector, key) in [("Undo", "undo:", "z"), ("Redo", "redo:", "Z"), ("Cut", "cut:", "x"),
                                        ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: Selector(selector), keyEquivalent: key)
        }
        editing.submenu = edit
        NSApp.mainMenu = bar
    }

    @objc private func restoreIcon() { installItem() }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menuNeedsUpdate(menu)
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func item(_ title: String, _ selector: Selector) {
            menu.addItem(withTitle: title, action: selector, keyEquivalent: "").target = self
        }
        menu.addItem(withTitle: "\(app.statusText) · \(app.modelTitle)", action: nil, keyEquivalent: "")
        if app.tryingShortcut {
            item("End shortcut test", #selector(endTest))
        } else if app.idle || app.phase == .listening {
            let name = app.idle ? (app.ready ? "Start dictation" : "Choose a model…") : "Stop and transcribe"
            item(name + (app.settings.shortcutEnabled ? "    " + app.chord : ""), #selector(toggle))
        }
        if !app.idle { item("Cancel dictation", #selector(cancel)) }
        if app.last != nil { item("Copy latest transcript", #selector(copyLatest)) }
        if app.secondary != nil {
            menu.addItem(.separator())
            if app.idle { item("Insert second clipboard at cursor", #selector(insertSecondary)) }
            item("Copy second clipboard to Mac", #selector(copySecondary))
            item("Clear second clipboard", #selector(clearSecondary))
        }
        menu.addItem(.separator())
        item("Show dictation", #selector(home))
        item("Models…", #selector(models))
        item("Settings…", #selector(settings))
        menu.addItem(.separator())
        item("Quit OpenVoiceKey", #selector(quit))
    }

    @objc private func endTest() { app.setTryMode(false) }
    @objc private func home() { app.page = .dictate; present() }
    @objc private func settings() { app.page = .settings; present() }
    @objc private func models() { app.page = .models; present() }
    @objc private func toggle() { app.toggle() }
    @objc private func cancel() { app.cancel() }
    @objc private func copyLatest() { if let last = app.last { app.copy(last) } }
    @objc private func insertSecondary() { app.insertSecondary() }
    @objc private func copySecondary() { if let entry = app.secondary { app.copy(entry) } }
    @objc private func clearSecondary() { app.clearSecondary() }
    @objc private func quit() { NSApp.terminate(nil) }

    private func sync() {
        let symbol = app.phase == .listening ? "record.circle.fill" : (app.idle ? "mic.fill" : "ellipsis.circle")
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "OpenVoiceKey")?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .semibold)) ?? Self.fallbackIcon
        image.isTemplate = true
        status.button?.image = image
        status.button?.contentTintColor = app.phase == .listening ? .systemRed : nil
        status.button?.toolTip = "OpenVoiceKey · " + app.statusText
        if app.idle && !app.previewing {
            badge.orderOut(nil)
            activeScreen = nil
            return
        }
        let options = app.settings.badge
        let customScreen = options.position == .custom ? NSScreen.screens.first { $0.identifierNumber == options.displayID } : nil
        guard let screen = customScreen ?? activeScreen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        activeScreen = screen
        let size = RecordingBadge.size(for: options)
        let safeTop = screen.safeAreaInsets.top > 0 ? screen.frame.maxY - screen.safeAreaInsets.top : screen.visibleFrame.maxY
        let point = options.origin(size: size, visible: screen.visibleFrame, safeTop: safeTop)
        let frame = NSRect(origin: point, size: size).integral
        if isSelfTest { badge.setFrame(frame, display: false); return }
        let animate = !badge.isVisible && options.position == .notch && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animate {
            badge.setFrame(frame.offsetBy(dx: 0, dy: 15), display: false)
            badge.alphaValue = 0
            badge.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { animation in
                animation.duration = 0.18
                badge.animator().setFrame(frame, display: true)
                badge.animator().alphaValue = 1
            }
        } else {
            badge.setFrame(frame, display: true)
            badge.alphaValue = 1
            badge.orderFrontRegardless()
        }
    }

    private static let fallbackIcon = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
        NSColor.black.setFill()
        for (index, h) in [6, 12, 16, 9, 6].enumerated() {
            let bar = NSRect(x: 1 + 3 * index, y: (18 - h) / 2, width: 2, height: h)
            NSBezierPath(roundedRect: bar, xRadius: 1, yRadius: 1).fill()
        }
        return true
    }

    private func present() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // Exercise the shipping bundle without touching a user's settings, microphone or shortcut.
    private func selfTest() async throws {
        let folder = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".build/smoke", isDirectory: true)
        let model = app.catalog.models[0]
        try FileManager.default.copyItem(at: folder.appendingPathComponent("Models/" + model.filename),
                                         to: app.store.models.appendingPathComponent(model.filename))
        guard let view = window.contentView, let menu = status.menu, app.ready else { throw Problem("Window or menu is missing.") }
        menuNeedsUpdate(menu)
        guard menu.items.contains(where: { $0.title == "Start dictation" }) else { throw Problem("Missing menu action.") }
        guard NSApp.activationPolicy() == .regular, NSApp.applicationIconImage != nil,
              status.isVisible, status.button?.image != nil, status.button?.isHidden == false else {
            throw Problem("Dock or status item configuration is missing.")
        }
        app.update(\.customShortcut, Shortcut.rightOption)
        app.update(\.useCustomShortcut, true)
        func capture(_ name: String) async throws {
            try await Task.sleep(for: .milliseconds(90))
            view.layoutSubtreeIfNeeded()
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw Problem("Missing view.") }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { throw Problem("Empty preview.") }
            try png.write(to: folder.appendingPathComponent(name + ".png"), options: .atomic)
        }
        for page in Page.allCases {
            app.page = page
            try await capture(page.rawValue)
        }
        app.page = .settings
        for group in PreferencesPage.allCases {
            app.preferences = group
            try await capture("Settings-" + group.rawValue)
        }
        app.page = .dictate
        app.preview(true)
        for style in BadgeStyle.allCases {
            app.update(\.badge.style, style)
            try await Task.sleep(for: .milliseconds(95))
            guard let content = badge.contentView, let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
                throw Problem("Recording preview did not render.")
            }
            content.cacheDisplay(in: content.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(style.rawValue + ".png"))
        }
        app.moveBadge(frame: CGRect(x: 115, y: 75, width: 180, height: 46),
                      visible: CGRect(x: 0, y: 0, width: 900, height: 700), display: 123)
        guard app.settings.badge.position == .custom,
              let persisted = try app.store.load(Settings.self, "settings.json"),
              persisted.badge == app.settings.badge else { throw Problem("Indicator location failed to persist.") }
        app.preview(false)
        app.recordKey()
        let receiver = KeyReceiver()
        receiver.captured = { [weak self] in self?.app.finishKey($0) }
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .shift], timestamp: 0,
                                          windowNumber: 0, context: nil, characters: "k", charactersIgnoringModifiers: "k",
                                          isARepeat: false, keyCode: 40) else { throw Problem("Missing test event.") }
        receiver.keyDown(with: event)
        guard app.chord == "⌃ ⇧ K", !app.settings.shortcutEnabled else { throw Problem("Shortcut capture failed.") }
        app.recordKey()
        receiver.captured = { [weak self] in self?.app.finishKey($0, enable: true) }
        func option(_ code: UInt16, _ pressed: Bool) throws -> NSEvent {
            guard let event = NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: pressed ? [.option] : [],
                  timestamp: pressed ? 2.0 : 2.1, windowNumber: window.windowNumber, context: nil, characters: "",
                  charactersIgnoringModifiers: "", isARepeat: false, keyCode: code) else { throw Problem("Missing modifier event.") }
            return event
        }
        receiver.flagsChanged(with: try option(61, true))
        receiver.flagsChanged(with: try option(61, false))
        guard app.scope == .local, app.settings.shortcutEnabled, app.chord == "Right Option" else {
            throw Problem("Recording did not enable Right Option.")
        }
        app.preferences = .shortcut
        app.page = .settings
        try await capture("ShortcutLocal")
        app.setTryMode(true)
        for code: UInt16 in [58, 61, 61] {
            NSApp.sendEvent(try option(code, true))
            NSApp.sendEvent(try option(code, false))
        }
        guard app.tapCount == 2, app.idle else { throw Problem("Right Option did not reach the app.") }
        try await capture("ShortcutTest")
        app.page = .dictate
        try await capture("KeyTest")
        app.setTryMode(false)
        app.update(\.shortcutEnabled, false)
        guard app.scope == .off else { throw Problem("Shortcut failed to turn off.") }
        print("PASS · regular Dock app, menu bar icon, Right Option capture and local event dispatch")
        try await app.testRecognition(in: folder)
        try await capture("Result")
        menuNeedsUpdate(menu)
        guard menu.items.contains(where: { $0.title == "Copy latest transcript" }),
              menu.items.contains(where: { $0.title == "Insert second clipboard at cursor" }) else { throw Problem("Missing copy action.") }
        app.update(\.retention, 0)
        menuNeedsUpdate(menu)
        guard app.secondary == nil, app.history.isEmpty, !app.store.fm.fileExists(atPath: app.store.file("history.json").path),
              !menu.items.contains(where: { $0.title == "Copy latest transcript" }) else { throw Problem("Couldn’t clear test history.") }
    }
}

@main struct OpenVoiceKey {
    @MainActor static func main() {
        let application = NSApplication.shared
        let delegate = Application()
        application.setActivationPolicy(.regular)
        if let icon = Bundle.main.url(forResource: "OpenVoiceKey", withExtension: "icns").flatMap({ NSImage(contentsOf: $0) }) {
            application.applicationIconImage = icon
        }
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}
