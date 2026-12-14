import AppKit
import SwiftUI

struct RecordingBadge: View {
    @ObservedObject var app: Controller
    var body: some View {
        HStack(spacing: 12) {
            if app.phase == .listening {
                Circle().fill(.red).frame(width: 10, height: 10)
                Text(app.time).monospacedDigit().fontWeight(.semibold)
                HStack(spacing: 2) {
                    ForEach(0..<8, id: \.self) { n in
                        Capsule().fill(app.level * 8 > Double(n) ? Color.red : Color.secondary.opacity(0.2))
                            .frame(width: 3, height: 6 + CGFloat(n) * 1.6)
                    }
                }
                Button("Stop") { app.toggle() }.buttonStyle(.borderedProminent).tint(.red)
            } else {
                ProgressView().controlSize(.small)
                Text(app.phase.rawValue).fontWeight(.medium)
            }
            Button { app.cancel() } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain).help("Discard dictation")
        }.padding(12).frame(width: 238, height: 54)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.primary.opacity(0.1)))
    }
}

@MainActor final class Application: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private var app: Controller!
    private var status: NSStatusItem!
    private var window: NSWindow!
    private var badge: NSPanel!
    private var timer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let testing = CommandLine.arguments.contains("--self-test")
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
            app.onChange = { [weak self] in self?.sync() }
            app.showWindow = { [weak self] in self?.present() }
            sync()
            if testing {
                Task {
                    do {
                        try await selfTest()
                        print("PASS · app entry, menu, screens, local recognizer, dictionary and history")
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

    @objc private func loseFocus() { app.loseTarget() }
    @objc private func sleeping() { if !app.idle { app.cancel() } }
    @objc private func waking() { maintenance() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if window != nil { present() }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        app?.cancelDownload()
        app?.cancel()
        app?.shortcut.disable()
    }

    private func buildWindow() {
        let size = NSSize(width: 856, height: 610)
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "OpenVoiceKey"
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 800, height: 560)
        window.contentView = NSHostingView(rootView: MainView(app: app))
        window.setContentSize(size)
        window.center()
        window.delegate = self
        badge = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 238, height: 54),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        badge.backgroundColor = .clear
        badge.isOpaque = false
        badge.hidesOnDeactivate = false
        badge.level = .floating
        badge.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        badge.contentView = NSHostingView(rootView: RecordingBadge(app: app))
    }

    private func buildMenu() {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
        // An accessory app needs an Edit menu to route standard shortcuts to text fields.
        let bar = NSMenu()
        let main = bar.addItem(withTitle: "OpenVoiceKey", action: nil, keyEquivalent: "")
        let actions = NSMenu()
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

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func item(_ title: String, _ selector: Selector) {
            menu.addItem(withTitle: title, action: selector, keyEquivalent: "").target = self
        }
        menu.addItem(withTitle: "\(app.phase.rawValue) · \(app.modelTitle)", action: nil, keyEquivalent: "")
        if app.idle || app.phase == .listening {
            let name = app.idle ? (app.ready ? "Start dictation" : "Choose a model…") : "Stop and transcribe"
            item(name + (app.settings.shortcutEnabled ? "    " + app.chord : ""), #selector(toggle))
        }
        if !app.idle { item("Cancel dictation", #selector(cancel)) }
        if app.last != nil { item("Copy latest transcript", #selector(copyLatest)) }
        menu.addItem(.separator())
        item("Open OpenVoiceKey", #selector(home))
        item("Models…", #selector(models))
        item("Settings…", #selector(settings))
        menu.addItem(.separator())
        item("Quit OpenVoiceKey", #selector(quit))
    }

    @objc private func home() { app.page = .dictate; present() }
    @objc private func settings() { app.page = .settings; present() }
    @objc private func models() { app.page = .models; present() }
    @objc private func toggle() { app.toggle() }
    @objc private func cancel() { app.cancel() }
    @objc private func copyLatest() { if let last = app.last { app.copy(last) } }
    @objc private func quit() { NSApp.terminate(nil) }

    private func sync() {
        let symbol = app.phase == .listening ? "record.circle.fill" : (app.idle ? "waveform" : "ellipsis.circle")
        status.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "OpenVoiceKey")
        status.button?.contentTintColor = app.phase == .listening ? .systemRed : nil
        status.button?.toolTip = "OpenVoiceKey · " + app.phase.rawValue
        if app.idle { badge.orderOut(nil) }
        else if let frame = NSScreen.main?.visibleFrame {
            badge.setFrameOrigin(NSPoint(x: frame.midX - badge.frame.width / 2, y: frame.minY + 34))
            badge.orderFrontRegardless()
        }
    }

    private func present() {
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
        for page in Page.allCases {
            app.page = page
            try await Task.sleep(for: .milliseconds(90))
            view.layoutSubtreeIfNeeded()
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw Problem("Missing view.") }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { throw Problem("Empty preview.") }
            try png.write(to: folder.appendingPathComponent(page.rawValue + ".png"), options: .atomic)
        }
        try await app.testRecognition(in: folder)
        menuNeedsUpdate(menu)
        guard menu.items.contains(where: { $0.title == "Copy latest transcript" }) else { throw Problem("Missing copy action.") }
        app.update(\.retention, 0)
        menuNeedsUpdate(menu)
        guard app.history.isEmpty, !app.store.fm.fileExists(atPath: app.store.file("history.json").path),
              !menu.items.contains(where: { $0.title == "Copy latest transcript" }) else { throw Problem("Couldn’t clear test history.") }
    }
}

@main struct OpenVoiceKey {
    @MainActor static func main() {
        let application = NSApplication.shared
        let delegate = Application()
        application.setActivationPolicy(.accessory)
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}
