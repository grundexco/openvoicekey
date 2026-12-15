import AppKit
import CoreServices
import SwiftUI

@MainActor final class Application: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    #if PERSONAL_BUILD
    private let profileName = PersonalFeatures.profile
    #else
    private let profileName = "OpenVoiceKey"
    #endif
    private var app: Controller!
    private var status: NSStatusItem?
    private let commands = NSMenu()
    // A test launched by a shell must not register a menu bar item for that
    // shell under the shipping app’s identity. Exercise the same menu locally.
    private var testButton: NSButton?
    private var statusButton: NSButton? { status?.button ?? testButton }
    private var window: NSWindow!
    private var badge: NSPanel!
    private var timer: Timer?
    private var permissionTimer: Timer?
    private let motion = BadgeMotion()
    private let display = BadgeDisplay()
    private var activeScreen: NSScreen?
    private var isSelfTest = false
    private var animateTestTake = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--check-access") {
            // Report only the running bundle’s own preflight. No file, event
            // monitor, permission prompt or user profile is opened in this mode.
            print("Accessibility:", AXIsProcessTrusted(), "Listen:", CGPreflightListenEventAccess(),
                  "Modifier allowed:", Shortcut.allowed, "Post:", CGPreflightPostEventAccess())
            exit(0)
        }
        let testing = CommandLine.arguments.contains("--self-test")
        isSelfTest = testing
        if !testing {
            // A fixture may never acquire a live profile or request grants.
            if Bundle.main.bundleIdentifier?.hasSuffix(".fixture") == true { exit(2) }
            // Updating Contents in place can leave Launch Services pointing
            // at the previous bundle. Refresh just this app's name and icon.
            LSRegisterURL(Bundle.main.bundleURL as CFURL, true)
        }
        do {
            guard let manifest = Bundle.main.url(forResource: "models", withExtension: "json") else {
                throw Problem("Missing model list. Rebuild OpenVoiceKey.")
            }
            let bundled = try Catalog.parse(Data(contentsOf: manifest))
            let root = testing ? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) :
                try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                    .appendingPathComponent(profileName, isDirectory: true)
            app = try Controller(store: Store(root), bundled: bundled, testing: testing)
            #if PERSONAL_BUILD
            if testing { try PersonalFeatures.verify(app) }
            #endif
            buildWindow()
            buildMenu()
            app.resetStatusItem = { [weak self] in self?.installItem() }
            app.onChange = { [weak self] in self?.sync() }
            app.showWindow = { [weak self] in self?.present() }
            app.onMeter = { [weak self] time, level in self?.display.meter(time, level) }
            sync()
            if testing {
                Task {
                    do {
                        if CommandLine.arguments.contains("--check-close-quit") {
                            app.update(\.onClose, WindowCloseAction.quit)
                            window.orderFront(nil)
                            try await Task.sleep(for: .milliseconds(140))
                            guard let close = window.standardWindowButton(.closeButton), close.isEnabled else {
                                throw Problem("No usable close button.")
                            }
                            // A stuck AppKit termination loop would also block a main-actor timer.
                            DispatchQueue.global().asyncAfter(deadline: .now() + 6) {
                                fputs("Self-test failed: Quit on close did not terminate the test app.\n", stderr)
                                _exit(1)
                            }
                            close.performClick(nil)
                            return
                        }
                        if CommandLine.arguments.contains("--qualify") || CommandLine.arguments.contains("--check-long") {
                            let data = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
                                .appendingPathComponent(".build/smoke", isDirectory: true)
                            if CommandLine.arguments.contains("--check-long") {
                                try await app.checkLongTake(folder:data)
                            } else { try await app.qualify(folder: data) }
                            await app.shutdown()
                            try FileManager.default.removeItem(at: root)
                            exit(0)
                        }
                        if CommandLine.arguments.contains("--download-pair") {
                            try await app.checkLivePair()
                            await app.shutdown()
                            try FileManager.default.removeItem(at: root)
                            exit(0)
                        }
                        if CommandLine.arguments.contains("--download-turbo") {
                            try await app.checkModelTransfer(live: true)
                            await app.shutdown()
                            try FileManager.default.removeItem(at: root)
                            exit(0)
                        }
                        let transferFixture = try Controller(store: Store(root.appendingPathComponent("Transfer")), bundled: bundled, testing: true)
                        try await transferFixture.checkModelTransfer(live: false)
                        try await selfTest()
                        await app.shutdown()
                        print("PASS · app entry, shortcut capture, waveform layouts, isolated clipboards, local recognizer, dictionary and history")
                        try? FileManager.default.removeItem(at: root)
                        exit(0)
                    } catch {
                        await app.shutdown()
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
            permissionTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    if self.window.isVisible && (self.app.page == .setup || self.app.page == .shortcutGuide ||
                         (self.app.page == .settings && (self.app.preferences == .shortcut || self.app.preferences == .sound))) { self.app.refreshAccess() }
                    else { self.app.repairShortcutIfNeeded() }
                    if !self.window.isVisible || self.app.preferences == .recording { self.checkStatusItem() }
                }
            }
            present()
        } catch {
            if testing { fputs("Launch failed: \(error.localizedDescription)\n", stderr); exit(1) }
            let alert = NSAlert(error: error)
            alert.messageText = "OpenVoiceKey couldn’t start"
            if error is DecodingError {
                alert.informativeText = "The saved settings or history could not be read. The originals are unchanged. Back up the \(profileName) folder, then restore the damaged file from a known-good copy."
                alert.addButton(withTitle: "Show folder")
                alert.addButton(withTitle: "Quit")
                if alert.runModal() == .alertFirstButtonReturn,
                   let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
                    NSWorkspace.shared.open(support.appendingPathComponent(profileName))
                }
            } else { alert.runModal() }
            NSApp.terminate(nil)
        }
    }

    private func maintenance() {
        if app.settings.retention > 0 { app.prune() }
        app.checkIfDue()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if app.settings.onClose == .quit {
            guard app.idle, !app.transfersBusy else {
                app.notice = "Finish or cancel the current task before quitting."
                return false
            }
            app.endPractice()
            // Finish the close callback before AppKit enters its nested Quit
            // loop. Shutdown needs a free main queue to send the async reply.
            NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
            return false
        }
        // A manual close ends the test. A system Quit & Reopen should resume it.
        if app.page == .shortcutGuide || app.page == .setup { app.page = .dictate }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === window else { return }
        app.spelling.clear()
        app.preview(false)
        app.setTryMode(false)
        // Wait for AppKit to finish closing, and ignore a rapid reopen.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.window.isVisible else { return }
            self.checkStatusItem()
        }
    }

    @objc private func becameActive() {
        app.refreshAccess()
        checkStatusItem()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @objc private func screensChanged() { activeScreen = nil; sync(); checkStatusItem() }
    @objc private func loseFocus() {
        if !NSApp.isActive { app.interruptLocalHold() }
        // Notifications for the switch immediately before Stop can arrive
        // late. Check the actual foreground PID before invalidating the field.
        app.frontApplicationChanged(to: NSWorkspace.shared.frontmostApplication?.processIdentifier)
    }
    @objc private func sleeping() { app.spelling.clear(); if !app.idle { app.cancel() } }
    @objc private func waking() { app.refreshShortcut(); maintenance(); checkStatusItem() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if window != nil { present() }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let app else { return .terminateNow }
        timer?.invalidate()
        permissionTimer?.invalidate()
        Task { @MainActor in
            await app.shutdown()
            if isSelfTest && CommandLine.arguments.contains("--check-close-quit") {
                do { try FileManager.default.removeItem(at: app.store.root) }
                catch { fputs("Could not clean up test data.\n", stderr); exit(1) }
                print("PASS · red close button requested normal application shutdown")
                fflush(stdout)
            }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        permissionTimer?.invalidate()
        app?.spelling.clear()
        app?.cancelTransfers()
        app?.cancel(silent: true)
        app?.shortcut.disable()
        TemporaryPaste.finish()
    }

    private func buildWindow() {
        let size = NSSize(width: 912, height: 654)
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "OpenVoiceKey"
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(dark ? OVKTheme(scheme: .dark).rail : OVKTheme(scheme: .light).rail)
        }
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 804, height: 592)
        window.contentView = NSHostingView(rootView: MainView(app: app))
        window.setContentSize(size)
        window.center()
        window.delegate = self
        badge = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 238, height: 54),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        badge.backgroundColor = .clear
        badge.isOpaque = false
        badge.hasShadow = false
        badge.animationBehavior = .none
        badge.hidesOnDeactivate = false
        badge.level = .statusBar
        badge.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        badge.isMovable = false
        badge.isMovableByWindowBackground = false
        badge.contentView = motion.host(RecordingBadge(app: app, display: display))
    }

    private func installItem() {
        if isSelfTest {
            testButton = NSButton(frame: NSRect(x: 0, y: 0, width: 24, height: 22))
        } else {
            if let status {
                status.menu = nil
                NSStatusBar.system.removeStatusItem(status)
            }
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.autosaveName = "OpenVoiceKey.Dictation"
            item.menu = commands
            item.isVisible = true
            status = item
        }
        statusButton?.imagePosition = .imageOnly
        statusButton?.setAccessibilityLabel("OpenVoiceKey dictation")
        sync()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.checkStatusItem() }
    }

    private func checkStatusItem() {
        // A hidden Control Center host can have a valid image, a nonzero
        // button width and isVisible == true, but a frame below the display.
        let available: Bool
        if isSelfTest {
            available = testButton?.image != nil
        } else if let item = status, item.isVisible, let button = item.button,
                  !button.isHidden, button.image != nil, let host = button.window {
            let rect = host.convertToScreen(button.convert(button.bounds, to: nil))
            available = NSScreen.screens.contains {
                Self.inMenuBar(rect, screen: $0.frame, height: max($0.safeAreaInsets.top, NSStatusBar.system.thickness))
            }
        } else {
            available = false
        }
        if app.menuIconAvailable != available { app.menuIconAvailable = available }
        // Keep a way back into the app even when macOS hides its item.
        guard !window.isVisible, !window.isMiniaturized else { return }
        let policy: NSApplication.ActivationPolicy = app.settings.onClose.hideDock(iconVisible: available) ? .accessory : .regular
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
    }

    static func inMenuBar(_ rect: CGRect, screen: CGRect, height: CGFloat) -> Bool {
        guard rect.width > 0, rect.height > 0 else { return false }
        return screen.contains(CGPoint(x: rect.midX, y: rect.midY)) &&
            rect.midY >= screen.maxY - height - 2
    }

    private func buildMenu() {
        commands.delegate = self
        installItem()
        let bar = NSMenu()
        let main = bar.addItem(withTitle: "OpenVoiceKey", action: nil, keyEquivalent: "")
        let actions = NSMenu(title: "OpenVoiceKey")
        actions.addItem(withTitle: "About OpenVoiceKey", action: #selector(about), keyEquivalent: "").target = self
        actions.addItem(.separator())
        actions.addItem(withTitle: "Show Dictation", action: #selector(home), keyEquivalent: "1").target = self
        actions.addItem(withTitle: "Set Up Dictation…", action: #selector(setup), keyEquivalent: "").target = self
        actions.addItem(withTitle: "Set Up Input Monitoring…", action: #selector(showGuide), keyEquivalent: "").target = self
        actions.addItem(withTitle: "Settings…", action: #selector(settings), keyEquivalent: ",").target = self
        actions.addItem(withTitle: "Appearance…", action: #selector(indicator), keyEquivalent: "").target = self
        actions.addItem(withTitle: "Audio…", action: #selector(sounds), keyEquivalent: "").target = self
        actions.addItem(withTitle: "Models…", action: #selector(models), keyEquivalent: "").target = self
        actions.addItem(withTitle: "Restore Menu Bar Icon", action: #selector(restoreIcon), keyEquivalent: "").target = self
        actions.addItem(.separator())
        actions.addItem(withTitle: "Close to Menu Bar", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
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

    @objc private func about() {
        NSApp.orderFrontStandardAboutPanel(options: [.applicationName: "OpenVoiceKey",
            .applicationIcon: NSApp.applicationIconImage as Any,
            .credits: NSAttributedString(string: "Type out loud.")])
    }

    @objc private func restoreIcon() { installItem() }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menuNeedsUpdate(menu)
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func item(_ title: String, _ selector: Selector, _ symbol: String? = nil) {
            let row = menu.addItem(withTitle: title, action: selector, keyEquivalent: "")
            row.target = self
            if let symbol {
                row.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            }
        }
        for job in app.downloads.active {
            item(job.model.title + " · " + job.label, #selector(models), "arrow.down.circle")
        }
        for failed in app.failedModels {
            item(failed.title + " · Retry download…", #selector(models), "exclamationmark.circle")
        }
        if app.page == .shortcutGuide {
            item("Show shortcut setup…", #selector(showGuide))
        } else if app.tryingShortcut {
            item("End shortcut test", #selector(endTest))
        } else if app.practice == .armed {
            item("End voice test", #selector(endVoiceTest))
        } else if app.idle || app.phase == .listening {
            let name = app.idle ? (app.canRecord && app.page != .setup ? "Start dictation" : "Set up dictation…") : "Stop and transcribe"
            item(name, #selector(toggle), app.idle ? "mic.fill" : "stop.fill")
        }
        if !app.idle { item(app.escapeAcrossApps ? "Cancel dictation    Esc twice" : "Cancel dictation", #selector(cancel)) }
        if menu === commands {
            menu.addItem(.separator())
            let show = app.settings.showMenuPreviews
            let entries = app.recentEntries
            for (index, entry) in entries.enumerated() {
                if index > 0 && !show { break }
                let latest = index == 0
                let row = menu.addItem(withTitle: latest ? "Copy latest" : entry.menuPreview,
                                       action: #selector(copyRecent(_:)), keyEquivalent: "")
                row.target = self
                row.representedObject = entry.id as NSUUID
                row.image = NSImage(systemSymbolName: latest ? "doc.on.doc" : "clock", accessibilityDescription: nil)
                if latest && show {
                    if #available(macOS 14.4, *) { row.subtitle = entry.menuPreview }
                    else { row.title += " · " + entry.menuPreview }
                }
                if !latest { row.toolTip = "Copy this dictation" }
            }
            item("All dictations…", #selector(allDictations), "clock.arrow.circlepath")
        } else if app.last != nil {
            item("Copy latest", #selector(copyLatest), "doc.on.doc")
        }
        if app.secondary != nil {
            menu.addItem(.separator())
            if app.idle { item("Insert second clipboard at cursor", #selector(insertSecondary)) }
            item("Copy second clipboard to Mac", #selector(copySecondary))
            item("Clear second clipboard", #selector(clearSecondary))
        }
        menu.addItem(.separator())
        item("Show OpenVoiceKey", #selector(home), "macwindow")
        item("Settings…", #selector(settings), "gearshape")
        menu.addItem(.separator())
        item("Quit OpenVoiceKey", #selector(quit))
    }

    func menuDidClose(_ menu: NSMenu) {
        guard menu === commands else { return }
        // Keep just the ID for the pending action. Release preview strings
        // even if the panel remains closed while History is cleared.
        for row in menu.items where row.action == #selector(copyRecent(_:)) {
            row.title = "Copy latest"
            if #available(macOS 14.4, *) { row.subtitle = nil }
        }
    }

    @objc private func copyRecent(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { app.copyRecent(id) }
    }
    @objc private func allDictations() { app.page = .history; present() }

    @objc private func showGuide() { app.showShortcutGuide(); present() }
    @objc private func endVoiceTest() { app.endPractice() }
    @objc private func endTest() { app.setTryMode(false) }
    @objc private func home() { app.page = .dictate; present() }
    @objc private func settings() { app.preferences = .shortcut; app.page = .settings; present() }
    @objc private func indicator() { app.preferences = .recording; app.page = .settings; present() }
    @objc private func sounds() { app.preferences = .sound; app.page = .settings; present() }
    @objc private func setup() { app.beginSetup(); present() }
    @objc private func models() { app.page = .models; present() }
    @objc private func toggle() {
        if app.idle && app.noLocalModel && app.page != .setup { app.page = .models; present(); return }
        if app.idle && (app.page == .setup || !app.canRecord) { app.beginSetup(app.requiredSetup ?? .microphone); present() }
        else { app.toggle() }
    }
    @objc private func cancel() { app.cancel() }
    @objc private func copyLatest() { if let last = app.last { app.copy(last) } }
    @objc private func insertSecondary() { app.insertSecondary() }
    @objc private func copySecondary() { if let entry = app.secondary { app.copy(entry) } }
    @objc private func clearSecondary() { app.clearSecondary() }
    @objc private func quit() { NSApp.terminate(nil) }

    private func sync() {
        window.standardWindowButton(.closeButton)?.toolTip = {
            switch app.settings.onClose {
            case .menuBar: return app.menuIconAvailable ? "Close to menu bar · ⌘W" : "Close and keep in Dock · ⌘W"
            case .dock: return "Close and keep in Dock · ⌘W"
            case .quit: return "Quit OpenVoiceKey · ⌘W"
            }
        }()
        let symbol = app.phase == .listening ? "stop.circle.fill" : "ellipsis.circle"
        let image = app.idle ? app.settings.badge.menuIcon.image : (NSImage(systemSymbolName: symbol, accessibilityDescription: "OpenVoiceKey")?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .semibold)) ?? MenuIcon.waveform.image)
        image.isTemplate = true
        statusButton?.image = image
        statusButton?.contentTintColor = app.phase == .listening ? .systemRed : nil
        statusButton?.toolTip = "OpenVoiceKey · " + app.statusText
        // Keep AppKit in charge of the frame from mouse-down to mouse-up.
        // A completion may change the controls under the pointer in between.
        if !app.movingBadge && app.idle && !app.previewing && app.badgeMessage == nil {
            motion.hide(badge, animated: !isSelfTest || animateTestTake)
            activeScreen = nil
            return
        }
        let previous = display.stage
        display.update(app)
        motion.transition(from: previous, to: display.stage, animated: !isSelfTest || animateTestTake)
        if app.movingBadge { return }
        let options = display.options
        let customScreen = options.position == .custom ? NSScreen.screens.first { $0.identifierNumber == options.displayID } : nil
        guard let screen = customScreen ?? activeScreen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        activeScreen = screen
        let layout = screen.indicatorLayout(options, message: app.badgeMessage != nil)
        if display.layout != layout { display.layout = layout }
        let aboveMenu = layout.hasSides || layout.overlap > 0
        let level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + (aboveMenu ? 1 : 0))
        if badge.level != level { badge.level = level }
        if isSelfTest && !animateTestTake { badge.setFrame(layout.frame, display: false); return }
        motion.show(badge, at: layout, animated: true, floating: options.position != .notch,
                    signal: app.previewing || app.phase == .starting || app.phase == .listening)
    }

    private func present() {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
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
        let menu = commands
        guard let view = window.contentView, menu.delegate != nil, app.ready else { throw Problem("Window or menu is missing.") }
        guard !app.canRecord, !app.setupReady else { throw Problem("Missing microphone permission ignored.") }
        app.finishSetup()
        guard app.settings.setupCompleted != true else { throw Problem("Incomplete setup persisted.") }
        app.testAccess(mic: .denied, insertion: true)
        guard !app.canRecord else { throw Problem("Denied microphone accepted.") }
        app.testAccess(mic: .authorized, insertion: false)
        app.update(\.output, Destination.cursor)
        guard !app.setupReady else { throw Problem("Missing insertion access ignored.") }
        app.update(\.output, Destination.review)
        guard app.setupReady else { throw Problem("Review incorrectly requires Accessibility.") }
        app.beginSetup(.output)
        app.update(\.output, Destination.both)
        app.setupNext(1)
        guard app.setupStep == .accessibility else { throw Problem("Typing skipped Accessibility.") }
        app.setupNext(1)
        guard app.setupStep == .accessibility else { throw Problem("Advanced without permission.") }
        app.setupNext(-1)
        app.update(\.output, Destination.review)
        app.setupNext(1)
        guard app.setupStep == .hotkey else { throw Problem("Review asked for typing permission.") }
        app.setupNext(1)
        guard app.loginSelected, app.loginStatus == .notRegistered else { throw Problem("Premature login registration.") }
        app.chooseLogin(false)
        guard !app.loginSelected, app.loginStatus == .notRegistered else { throw Problem("Login draft failed.") }
        app.chooseLogin(true)
        app.page = .dictate
        guard app.loginStatus == .notRegistered, app.loginDraft == nil else { throw Problem("Skip registered login.") }
        app.beginSetup(.test)
        app.finishSetup(confirmLogin: true)
        guard app.loginStatus == .enabled else { throw Problem("Isolated registration missing.") }
        app.chooseLogin(false)
        guard app.loginStatus == .notRegistered else { throw Problem("Could not disable login.") }
        print("PASS · destination first, conditional Accessibility, isolated login draft, skip, finish and off")
        guard app.settings.setupCompleted == true, app.page == .dictate, app.settings.setupVersion == app.setupVersion,
              app.requiredSetup == nil else { throw Problem("Setup did not finish.") }
        app.update(\.setupVersion, Optional("previous"))
        guard app.requiredSetup == .test, app.upgradeReview else { throw Problem("Update skipped settings review.") }
        app.beginSetup()
        app.update(\.microphoneUID, Optional("disconnected"))
        guard !app.canRecord, app.requiredSetup == .microphone else { throw Problem("Missing microphone used a fallback.") }
        app.update(\.microphoneUID, Optional("studio"))
        guard app.microphoneReady, !app.diagnosticSummary.contains("Studio USB") else { throw Problem("Microphone selection invalid.") }
        for step in SetupStep.steps.dropFirst() {
            app.setupNext(1)
            guard app.setupStep == step && app.idle else { throw Problem("Setup step out of order.") }
        }
        app.setupNext(-1)
        guard app.setupStep == .hotkey else { throw Problem("Back skipped the hotkey.") }
        app.update(\.microphoneUID, nil)
        app.finishSetup()
        guard app.requiredSetup == nil else { throw Problem("Completed update kept showing setup.") }
        print("PASS · five-step setup, version review once, microphone choice, missing device and diagnostic privacy")
        menuNeedsUpdate(menu)
        guard menu.items.contains(where: { $0.title == "Start dictation" }) else { throw Problem("Missing menu action.") }
        guard let iconURL = Bundle.main.url(forResource: "OpenVoiceKey", withExtension: "icns"),
              let icon = NSImage(contentsOf: iconURL), icon.representations.count >= 10,
              icon.representations.contains(where: { $0.pixelsWide == 1024 }) else {
            throw Problem("Missing Mac icon representations.")
        }
        let screen = CGRect(x: 0, y: 0, width: 2056, height: 1329)
        guard Self.inMenuBar(CGRect(x: 1500, y: 1298, width: 24, height: 24), screen: screen, height: 38),
              !Self.inMenuBar(CGRect(x: 7, y: -23, width: 24, height: 24), screen: screen, height: 38),
              !Self.inMenuBar(.zero, screen: screen, height: 38) else { throw Problem("Bad menu location check.") }
        print("PASS · visible and misplaced menu button frames, decoded all ten Mac icon representations")
        guard NSApp.activationPolicy() == .regular, NSApp.applicationIconImage != nil,
              statusButton?.image != nil, statusButton?.isHidden == false else {
            throw Problem("Dock or status item configuration is missing.")
        }
        app.chooseSimpleKey(Shortcut.rightCommand)
        guard app.scope == .local, app.chord == "Right Command", app.settings.activation == .toggle,
              Shortcut.capture(code: 49, flags: [.option], characters: " ") == Shortcut.optionSpace else {
            throw Problem("Shortcut preset failed.")
        }
        // The fixture deliberately rejects Carbon registration. Exercise
        // that failure and require the working modifier to be reconnected.
        app.chooseSimpleKey(Shortcut.optionSpace)
        guard !app.error.isEmpty, app.scope == .local, app.chord == "Right Command",
              try app.store.load(Settings.self, "settings.json")?.chosenShortcut == Shortcut.rightCommand else {
            throw Problem("Unavailable global key replaced a working modifier.")
        }
        app.update(\.shortcutEnabled, false)
        app.update(\.customShortcut, Shortcut.rightOption)
        app.update(\.useCustomShortcut, true)
        guard app.chord == "Right Option" else { throw Problem("Wrong development key.") }
        print("PASS · Option Space mapping, registration refusal preserves Right Command, restored Right Option")
        @discardableResult func capture(_ name: String) async throws -> NSBitmapImageRep {
            try await Task.sleep(for: .milliseconds(90))
            view.layoutSubtreeIfNeeded()
            func checkIcon(_ child: NSView) throws {
                if child is BundleIconView, child.bounds.width > 56 || child.bounds.height > 56 {
                    throw Problem("Oversized permission icon in " + name)
                }
                for subview in child.subviews { try checkIcon(subview) }
            }
            try checkIcon(view)
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw Problem("Missing view.") }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { throw Problem("Empty preview.") }
            try png.write(to: folder.appendingPathComponent(name + ".png"), options: .atomic)
            return bitmap
        }
        for page in Page.allCases {
            app.testAccess(mic: page == .setup ? .notDetermined : .authorized, insertion: false)
            app.page = page
            try await capture(page.rawValue)
        }
        app.page = .settings
        for group in PreferencesPage.allCases {
            app.preferences = group
            try await capture("Settings-" + group.rawValue)
        }
        app.preferences = .sound
        let originalSound = app.settings.sound
        guard originalSound.profile == .luma else { throw Problem("Expected Luma on a fresh profile.") }
        for pack in SoundProfile.allCases {
            app.update(\.sound.profile, pack)
            var expected = originalSound
            expected.profile = pack
            guard let stored = try app.store.load(Settings.self, "settings.json"),
                  stored.sound == expected, app.settings.sound == expected, app.idle else {
                throw Problem("Failed to select and persist " + pack.rawValue)
            }
            if pack == .viola { try await capture("ViolaSound") }
        }
        app.update(\.sound, originalSound)
        print("PASS · Luma on first launch and all 8 sound choices persisted in the app without starting capture")
        app.preferences = .recording
        try await Task.sleep(for: .milliseconds(100))
        // The map is to scale. Locate the small red Stop mark on the
        // test-owned surface, independent of the actual panel coordinates.
        func illustrationStop(_ image: NSBitmapImageRep) throws -> CGPoint {
            let scale = CGFloat(image.pixelsWide) / view.bounds.width
            var red = CGRect.null
            for y in stride(from: Int(135 * scale), to: Int(461 * scale), by: 1) {
                for x in stride(from: Int(190 * scale), to: Int(630 * scale), by: 1) {
                    guard let c = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                          c.redComponent > 0.5, c.redComponent - c.greenComponent > 0.29,
                          abs(c.blueComponent - c.greenComponent) < 0.15 else { continue }
                    red = red.union(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
            guard !red.isNull, red.width / scale < 11, red.height / scale < 11 else {
                throw Problem("Missing or duplicated Stop in the Settings map: \(red).")
            }
            return CGPoint(x: red.midX / scale, y: view.bounds.height - red.midY / scale)
        }
        var points = [IndicatorPlacement: CGPoint]()
        for choice in IndicatorPlacement.allCases {
            app.choosePlacement(choice)
            let image = try await capture("Position-" + choice.rawValue.replacingOccurrences(of: " ", with: ""))
            points[choice] = try illustrationStop(image)
            guard let persisted = try app.store.load(Settings.self, "settings.json"),
                  persisted.badge.placement == choice, display.options.placement == choice,
                  let screen = activeScreen, display.layout == screen.indicatorLayout(persisted.badge, message: false),
                  badge.frame == display.layout.frame, app.idle, app.previewing else {
                throw Problem("Position preview failed for " + choice.rawValue)
            }
            if choice == .bottom || choice == .custom {
                guard display.layout.frame.size == CGSize(width: 220, height: 34),
                      let content = badge.contentView, let image = content.bitmapImageRepForCachingDisplay(in: content.bounds)
                else { throw Problem("Floating badge size mismatch.") }
                content.cacheDisplay(in: content.bounds, to: image)
                try image.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(choice.rawValue + "-Badge.png"))
            }
        }
        guard let drop = points[.drop], let sides = points[.sides], let bottom = points[.bottom],
              let custom = points[.custom], let screen = activeScreen, bottom.y < custom.y, custom.y < drop.y else {
            throw Problem("The illustration did not move to the selected position.")
        }
        var across = IndicatorOptions()
        across.placement = .sides
        let sideLayout = screen.indicatorLayout(across, message: false)
        let scale = min(242 / screen.frame.height, 412 / screen.frame.width)
        let rise = sideLayout.hasSides ? (sideLayout.frame.height + 34) / 2 : 0
        guard abs(sides.x - drop.x - (sideLayout.extensionWidth - (sideLayout.hasSides ? 5 : 0)) * scale) <= 1.5,
              abs(sides.y - drop.y - rise * scale) <= 1.5 else { throw Problem("Incorrect side placement in Settings.") }
        print("PASS · proportional Settings map", drop, sides, bottom, custom)
        func dragEvent(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: badge.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1) else { throw Problem("No drag event.") }
            return event
        }
        if CommandLine.arguments.contains("--check-panel") {
            let initial = display.layout.frame
            let animated = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            for choice in [IndicatorPlacement.bottom, .custom] {
                app.choosePlacement(choice)
                motion.show(badge, at: display.layout, animated: true, floating: true, signal: true)
                guard badge.isVisible && !badge.isKeyWindow, motion.glowing == animated else {
                    throw Problem("Floating cue or focus changed.")
                }
                var levels = [Float]()
                for _ in 0..<21 {
                    try await Task.sleep(for: .milliseconds(16))
                    if let alpha = motion.floatOpacity { levels.append(alpha) }
                }
                let intermediate = levels.filter { $0 > 0.001 && $0 < 0.999 }
                guard !animated || (intermediate.count >= 5 && (levels.last ?? 0) >= 0.999 &&
                    zip(levels, levels.dropFirst()).allSatisfy({ $0 <= $1 + 0.005 })) else {
                    throw Problem("Floating transition failed: \(levels)")
                }
                print("PASS ·", choice.rawValue, "opening opacity steps", intermediate.count)
                if choice == .bottom {
                    motion.hide(badge, animated: true)
                    try await Task.sleep(for: .milliseconds(300))
                    guard !badge.isVisible else { throw Problem("Bottom preview did not close.") }
                }
            }
            guard let content = badge.contentView,
                  let handle = content.hitTest(CGPoint(x: 80, y: 14)) as? Grip,
                  !(content.hitTest(CGPoint(x: 197, y: 17)) is Grip) else {
                throw Problem("Custom indicator drag handle missing or covers Stop.")
            }
            handle.mouseDown(with: try dragEvent(.leftMouseDown, CGPoint(x: 80, y: 14)))
            handle.mouseDragged(with: try dragEvent(.leftMouseDragged, CGPoint(x: -12, y: 30)))
            handle.mouseUp(with: try dragEvent(.leftMouseUp, CGPoint(x: 80, y: 14)))
            let moved = try illustrationStop(try await capture("Position-Moved"))
            guard abs(moved.x - custom.x + 92 * scale) <= 1.5, abs(moved.y - custom.y - 16 * scale) <= 1.5,
                  let stored = try app.store.load(Settings.self, "settings.json"),
                  stored.badge == app.settings.badge, stored.badge.x < 0.5, stored.badge.y > 0.5,
                  badge.frame == initial.offsetBy(dx: -92, dy: 16),
                  badge.frame == screen.indicatorLayout(stored.badge, message: false).frame else {
                throw Problem("The real panel and map disagree after drag: \(custom) to \(moved), \(initial) to \(badge.frame).")
            }
            motion.hide(badge, animated: true)
            try await Task.sleep(for: .milliseconds(280))
            app.choosePlacement(.sides)
            app.choosePlacement(.custom)
            guard app.settings.badge == stored.badge else { throw Problem("Lost custom position on reselection.") }
            print("PASS · desktop panel drag, Stop exclusion, map, saved position and reselection")
        }
        if sideLayout.hasSides {
            app.choosePlacement(.sides)
            let saved = app.settings.badge
            let show = CommandLine.arguments.contains("--check-panel")
            if show { motion.show(badge, at: display.layout, animated: false) }
            for choice in SideBalance.allCases {
                app.compareSides(choice)
                try await Task.sleep(for: .milliseconds(110))
                guard app.idle, app.previewing, app.sideBalance == choice, display.balance == choice,
                      display.layout == sideLayout, badge.frame == sideLayout.frame, !badge.isKeyWindow,
                      let content = badge.contentView, let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds)
                else { throw Problem("Comparison panel did not update.") }
                content.cacheDisplay(in: content.bounds, to: bitmap)
                let scale = CGFloat(bitmap.pixelsWide) / content.bounds.width
                let inset = Int((sideLayout.extensionWidth * scale).rounded())
                var stop = CGRect.null
                var leftInk = CGRect.null
                var rightInk = CGRect.null
                for y in 0..<bitmap.pixelsHigh {
                    for x in 0..<bitmap.pixelsWide {
                        guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                        if x >= inset && x < bitmap.pixelsWide - inset {
                            guard c.alphaComponent > 0.99 && max(c.redComponent,c.greenComponent,c.blueComponent) < 0.01
                            else { throw Problem("A comparison covers the camera.") }
                        }
                        let pixel = CGRect(x: x, y: y, width: 1, height: 1)
                        if c.redComponent > 0.8 && c.greenComponent < 0.45 { stop = stop.union(pixel) }
                        if c.alphaComponent > 0.7 && min(c.redComponent, c.greenComponent, c.blueComponent) > 0.65 {
                            if x < inset { leftInk = leftInk.union(pixel) }
                            else if CGFloat(x) / scale < content.bounds.width - 36 { rightInk = rightInk.union(pixel) }
                        }
                    }
                }
                guard !stop.isNull, abs(stop.midX / scale - (content.bounds.width - 28)) < 1,
                      abs(stop.midY / scale - content.bounds.midY) < 1, !leftInk.isNull,
                      !rightInk.isNull, (22...27).contains(rightInk.width / scale),
                      abs(stop.width / scale - 18) <= 1, abs((content.bounds.width - stop.maxX / scale) - 19) <= 1,
                      abs(leftInk.width / scale - (CGFloat(choice.count) * (choice.barWidth + 2) - 2)) <= 1,
                      leftInk.height / scale <= choice.maxHeight + 1,
                      app.settings.badge == saved, try app.store.load(Settings.self, "settings.json")?.badge == saved
                else { throw Problem("Misplaced comparison \(choice): \(stop) \(leftInk) \(rightInk)") }
                try bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("Balance-" + choice.letter + ".png"))
                print("PASS · preview", choice.letter, "camera clear, Stop centered, occupied widths", leftInk.width / scale, rightInk.width / scale)
            }
            app.preview(false)
            app.preview(true)
            guard app.sideBalance == nil, display.balance == nil else { throw Problem("Preview selection escaped comparison.") }
        }
        for choice in IndicatorPlacement.allCases {
            app.choosePlacement(choice)
            try await Task.sleep(for: .milliseconds(80))
            guard badge.frame == display.layout.frame, let content = badge.contentView,
                  let pixels = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
                throw Problem("No indicator to verify after switching positions.")
            }
            content.cacheDisplay(in: content.bounds, to: pixels)
            let scale = CGFloat(pixels.pixelsWide) / content.bounds.width
            let y = Int((display.layout.overlap + display.layout.controls.height * 0.18) * scale)
            let x = pixels.pixelsWide / 2
            guard let c = pixels.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                  c.alphaComponent >= 0.99, max(c.redComponent, c.greenComponent, c.blueComponent) <= 0.01 else {
                throw Problem("Indicator no longer solid in \(choice.rawValue).")
            }
        }
        print("PASS · opaque black backing in all four placements")
        app.preview(false)
        app.update(\.badge.placement, IndicatorPlacement.drop)
        print("PASS · all four position actions, live frames, saved settings and microphone-off previews")
        for icon in MenuIcon.allCases {
            app.update(\.badge.menuIcon, icon)
            guard let image = statusButton?.image, image === icon.image, image.isTemplate, image.size.width > 0 else {
                throw Problem("Menu icon failed to update.")
            }
        }
        app.update(\.badge.menuIcon, MenuIcon.waveform)
        print("PASS · four menu icon choices applied in place")
        try await Task.sleep(for: .milliseconds(100))
        app.preview(true)
        for alignment in NotchAlignment.allCases {
            app.update(\.badge.alignment, alignment)
            for style in BadgeStyle.allCases {
                app.update(\.badge.style, style)
                try await Task.sleep(for: .milliseconds(95))
                let layout = display.layout
                guard app.previewing, display.options.alignment == alignment, badge.frame == layout.frame,
                      let content = badge.contentView, let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
                    throw Problem("Recording preview did not render.")
                }
                content.cacheDisplay(in: content.bounds, to: bitmap)
                let prefix = alignment == .center ? "" : alignment.rawValue + "-"
                try bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(prefix + style.rawValue + ".png"))
                // Inspect only this test view's backing pixels. A square panel
                // starting at the safe edge passes size checks but leaks both
                // rounded corners of the hardware into a light menu bar.
                let scale = CGFloat(bitmap.pixelsHigh) / content.bounds.height
                let seam = Int((layout.overlap * scale).rounded())
                let inset = Int((layout.extensionWidth * scale).rounded())
                let expectedHeight = layout.hasSides ? activeScreen?.safeAreaInsets.top : 34
                guard layout.controls.height == expectedHeight, layout.controls.width == layout.frame.width,
                      display.options.placement == (alignment == .center ? .drop : .sides) else {
                    throw Problem("Unexpected waveform layout.")
                }
                if let screen = activeScreen, let left = screen.auxiliaryTopLeftArea,
                   let right = screen.auxiliaryTopRightArea, (168...320).contains(right.minX - left.maxX),
                   screen.safeAreaInsets.top > 0 {
                    let enoughRoom = min(left.maxX - screen.visibleFrame.minX, screen.visibleFrame.maxX - right.minX) >= 86
                    let sides = alignment != .center && enoughRoom && (30...54).contains(screen.safeAreaInsets.top)
                    guard sides == layout.hasSides,
                          layout.overlap == (sides ? 0 : screen.safeAreaInsets.top),
                          badge.frame.minY == screen.frame.maxY - screen.safeAreaInsets.top - (sides ? 0 : 34),
                          badge.frame.maxY == screen.frame.maxY,
                          badge.frame.minX + layout.extensionWidth == left.maxX,
                          badge.frame.maxX - layout.extensionWidth == right.minX,
                          badge.level.rawValue > NSWindow.Level.statusBar.rawValue else {
                        throw Problem("Camera seam or menu bar overlap.")
                    }
                }
                // In side mode the camera rectangle must stay black and
                // empty. Both visible areas occupy exactly the camera band.
                if layout.hasSides {
                    for y in 0..<bitmap.pixelsHigh {
                        for x in (inset + 1)..<(bitmap.pixelsWide - inset - 1) {
                            guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                                  c.alphaComponent > 0.99, max(c.redComponent, c.greenComponent, c.blueComponent) < 0.01
                            else { throw Problem("Indicator content hidden under the camera.") }
                        }
                    }
                }
                for y in 0..<(seam + 1) {
                    for x in [inset + 1, bitmap.pixelsWide / 2, bitmap.pixelsWide - inset - 2] {
                        guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                              c.alphaComponent > 0.99, max(c.redComponent, c.greenComponent, c.blueComponent) < 0.01 else {
                            throw Problem("Gap in the black camera extension at \(x), \(y).")
                        }
                    }
                }
                let mid = (seam + bitmap.pixelsHigh) / 2
                var timer = false, levels = false, stop = false
                for x in 0..<bitmap.pixelsWide {
                    guard let c = bitmap.colorAt(x: x, y: mid)?.usingColorSpace(.deviceRGB) else { continue }
                    if min(c.redComponent, c.greenComponent, c.blueComponent) > 0.7 {
                        if layout.hasSides {
                            if x < inset { levels = true }
                            if x >= bitmap.pixelsWide - inset && x < bitmap.pixelsWide - Int(36 * scale) {
                                timer = true
                            }
                        } else {
                            if x < bitmap.pixelsWide / 3 { timer = true }
                            if abs(x - bitmap.pixelsWide / 2) < bitmap.pixelsWide / 5 { levels = true }
                        }
                    }
                    if x > bitmap.pixelsWide * 2 / 3 && c.redComponent > 0.8 && c.greenComponent < 0.4 { stop = true }
                }
                guard timer, levels, stop else { throw Problem("Missing timer, voice levels or Stop in \(prefix)\(style.rawValue).") }
                do {
                    // Measure the painted circle, not the larger invisible click target.
                    let redRows = (seam..<bitmap.pixelsHigh).filter { y in
                        (bitmap.pixelsWide * 2 / 3..<bitmap.pixelsWide).contains { x in
                            guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
                            return c.redComponent > 0.8 && c.greenComponent < 0.4
                        }
                    }
                    let diameter: CGFloat = layout.hasSides ? 18 : 20
                    let margin = (layout.controls.height - diameter) / 2
                    guard let first = redRows.first, let last = redRows.last,
                          abs(CGFloat(first - seam) - margin * scale) <= 1,
                          abs(CGFloat(bitmap.pixelsHigh - 1 - last) - margin * scale) <= 1,
                          abs(CGFloat(last - first + 1) - diameter * scale) <= 1 else {
                        throw Problem("Uneven waveform stop button clearance in \(prefix)preview.")
                    }
                }
            }
        }
        app.update(\.badge.alignment, NotchAlignment.center)
        guard badge.collectionBehavior.contains(.stationary) else { throw Problem("Panel may slide away in Mission Control.") }
        print("PASS · nine indicator renders, one waveform for legacy settings, opaque seam, empty camera footprint, timer, levels and Stop")
        let moves = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if CommandLine.arguments.contains("--check-panel") {
            app.update(\.badge.placement, IndicatorPlacement.sides)
            try await Task.sleep(for: .milliseconds(100))
            let frame = display.layout.frame
            let requested = motion.show(badge, at: display.layout, animated: true)
            var steps = [CGFloat](), widths = [CGFloat]()
            var contours = [CGFloat](), edgeLight = [Float]()
            for index in 0..<32 {
                try await Task.sleep(for: .milliseconds(16))
                if let height = motion.visibleHeight { steps.append(height) }
                if let width = motion.visibleWidth { widths.append(width) }
                if let shape = motion.contourWidth { contours.append(shape) }
                edgeLight.append(motion.edgeOpacity)
                if index == 8 && moves {
                    // AppKit can commit the panel's layer tree a second time
                    // during first presentation. Re-add the in-flight mask and
                    // require the very same clock throughout the reveal.
                    guard let mask = badge.contentView?.layer?.mask,
                          let growth = requested else {
                        throw Problem("Missing animation during the panel refresh.")
                    }
                    guard growth.beginTime > 0 else { throw Problem("Reveal has no fixed start time.") }
                    print("Recommitting the original mask with a fixed start time")
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    mask.add(growth, forKey: "reveal")
                    CATransaction.commit()
                    CATransaction.flush()
                }
            }
            guard badge.isVisible, !badge.isKeyWindow, badge.frame == frame, !moves || motion.anchored else {
                throw Problem("Preview activated the window or moved unexpectedly.")
            }
            let wing = display.layout.extensionWidth
            if moves && wing > 0 {
                let start = frame.width - wing * 2
                let changing = widths.filter { $0 > start + 0.05 && $0 < frame.width - 0.05 }
                guard changing.count >= 8, widths.allSatisfy({ $0 >= start - 0.5 && $0 <= frame.width + 0.5 }),
                      zip(widths, widths.dropFirst()).allSatisfy({ $0 <= $1 + 0.5 }),
                      abs((widths.last ?? 0) - frame.width) < 0.5 else {
                    throw Problem("The notch did not extend symmetrically on one clock: \(widths)")
                }
                guard steps.count >= 8, steps.allSatisfy({ abs($0 - frame.height) < 0.01 }),
                      frame.minY == activeScreen?.indicatorCamera?.minY else {
                    throw Problem("Side reveal moved below the camera.")
                }
                let drift = zip(contours, widths).map { abs($0 - $1) }.max() ?? .infinity
                guard contours.count == widths.count, drift <= 1, (edgeLight.max() ?? 0) >= 0.25,
                      (edgeLight.max() ?? 1) <= 0.43 else {
                    throw Problem("Side mask or light lost its clock. \(widths), paths \(contours), light \(edgeLight)")
                }
                try await Task.sleep(for: .milliseconds(130))
                guard motion.edgeOpacity < 0.001 else { throw Problem("The start reflection did not settle.") }
                print("PASS · shoulder clock, drift", drift, "peak highlight", edgeLight.max() ?? 0, "settled to black")
                print("PASS · horizontal only", start, "to", frame.width, "height", frame.height,
                      "with", changing.count, "intermediate widths, zero drop")
            }
            // Test rapid stage changes on the same real, nonactivating panel.
            let original = display.layout
            let originalTime = display.elapsed
            let waveform = display.stage
            display.preview = false
            display.phase = .decoding
            display.status = Phase.decoding.rawValue
            let processing = display.stage
            motion.transition(from: waveform, to: processing, animated: true)
            guard motion.changingStage == moves, badge.frame == frame else { throw Problem("Failed to blend into transcription.") }
            display.meter("0:09", 0.4)
            guard processing == display.stage else { throw Problem("Meter replayed the transition.") }
            try await Task.sleep(for: .milliseconds(48))
            display.message = .copied
            motion.transition(from: processing, to: display.stage, animated: true)
            guard let screen = activeScreen else { throw Problem("Missing result screen.") }
            let result = screen.indicatorLayout(display.options, message: true)
            display.layout = result
            motion.show(badge, at: result, animated: true)
            var intermediate = 0
            for _ in 0..<21 {
                try await Task.sleep(for: .milliseconds(14))
                guard !badge.isKeyWindow, badge.frame == result.frame else { throw Problem("Result gained focus or jumped.") }
                if result.hasSides, let w = motion.visibleWidth {
                    guard w >= frame.width - 0.5, w <= result.frame.width + 0.5,
                          abs((motion.visibleHeight ?? 0) - frame.height) < 0.5 else { throw Problem("Result left the camera row.") }
                    if w > frame.width + 0.1 && w < result.frame.width - 0.1 { intermediate += 1 }
                }
            }
            guard !motion.changingStage, !motion.animating, !moves || !result.hasSides || intermediate >= 4 else {
                throw Problem("Result did not ease into place. Intermediate widths \(intermediate)")
            }
            motion.transition(from: .message(.copied), to: processing, animated: false)
            guard !motion.changingStage else { throw Problem("Static transition animated.") }
            print("PASS · waveform, transcription, result, immediate motion-off path, intermediate widths", intermediate)
            motion.hide(badge, animated: true)
            try await Task.sleep(for: .milliseconds(320))
            display.layout = original
            display.elapsed = originalTime
            display.message = nil
            display.update(app)
            badge.setFrame(original.frame, display: false)
            guard !badge.isVisible else { throw Problem("Preview failed to retract.") }
            let moving = steps.filter { $0 > 0.05 && $0 < display.layout.controls.height }
            guard !moves || wing > 0 || (moving.count >= 8 && zip(moving, moving.dropFirst()).allSatisfy({ $0 <= $1 + 0.5 })) else {
                throw Problem("Unexpected preview positions: " + String(describing: steps))
            }
            print("PASS · nonactivating preview, intermediate samples", moving.count, "top", frame.maxY,
                  "camera overlap", display.layout.overlap, "control top", frame.maxY - display.layout.overlap,
                  "center", frame.midX, "Reduce Motion", !moves)
            print("Running build can use Accessibility:", AXIsProcessTrusted(), "modifier listener access:", Shortcut.allowed)
        }
        let restingFrame = badge.frame
        motion.show(badge, at: display.layout, animated: false, present: false)
        guard !motion.animating, motion.shown, badge.frame == restingFrame, motion.edgeOpacity == 0 else { throw Problem("Static reveal changed placement.") }
        motion.hide(badge, animated: false)
        motion.show(badge, at: display.layout, animated: true, present: false)
        motion.show(badge, at: display.layout, animated: true, present: false)
        guard motion.shown, motion.animating == moves else { throw Problem("Notch reveal did not start.") }
        motion.hide(badge, animated: true)
        motion.show(badge, at: display.layout, animated: true, present: false)
        try await Task.sleep(for: .milliseconds(230))
        guard motion.shown && badge.frame == restingFrame else { throw Problem("Stale hide interrupted the notch.") }
        motion.hide(badge, animated: true)
        try await Task.sleep(for: .milliseconds(310))
        guard !motion.shown, !motion.animating else { throw Problem("Notch failed to retract.") }
        guard !badge.isMovable, !badge.isMovableByWindowBackground else { throw Problem("Notch must emerge from above and stay locked.") }
        app.moveBadge(frame: restingFrame, visible: restingFrame, display: 123)
        guard app.settings.badge.position == .notch else { throw Problem("Notch preview should never move.") }
        app.update(\.badge.position, BadgePosition.custom)
        print("PASS · locked notch, offscreen reveal from above, repeated updates, reversal and retraction")
        app.moveBadge(frame: CGRect(x: 115, y: 75, width: 220, height: 34),
                      visible: CGRect(x: 0, y: 0, width: 900, height: 700), display: 123)
        guard app.settings.badge.position == .custom,
              let persisted = try app.store.load(Settings.self, "settings.json"),
              persisted.badge == app.settings.badge else { throw Problem("Indicator location failed to persist.") }
        app.preview(false)
        app.moveBadge(frame: restingFrame, visible: restingFrame, display: 456)
        guard app.settings.badge.displayID == 123 else { throw Problem("An invisible pill accepted a stale drag.") }
        app.update(\.badge.position, BadgePosition.notch)
        app.update(\.badge.placement, IndicatorPlacement.drop)
        app.page = .dictate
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
        if CommandLine.arguments.contains("--check-window") {
            present()
            try await Task.sleep(for: .milliseconds(350))
            guard let main = NSApp.mainMenu?.items.first?.submenu,
                  let action = main.item(withTitle: "Settings…"), action.keyEquivalent == "," else {
                throw Problem("Missing Settings command.")
            }
            app.preferences = .privacy
            main.performActionForItem(at: main.index(of: action))
            guard app.page == .settings, app.preferences == .shortcut else { throw Problem("Settings did not open General.") }
            menuNeedsUpdate(menu)
            let routes: [(String, Page, PreferencesPage?)] = [
                ("Appearance…", .settings, .recording), ("Audio…", .settings, .sound),
                ("Settings…", .settings, .shortcut), ("Models…", .models, nil),
                ("Set Up Dictation…", .setup, nil), ("All dictations…", .history, nil), ("Show OpenVoiceKey", .dictate, nil)
            ]
            for (name, page, section) in routes {
                let source = menu.item(withTitle: name) != nil ? menu : main
                guard let item = source.item(withTitle: name) else { throw Problem("Missing menu item " + name) }
                source.performActionForItem(at: source.index(of: item))
                guard app.page == page, section == nil || app.preferences == section else {
                    throw Problem("Menu route failed for " + name)
                }
            }
            print("PASS · Command-comma menu action, General and seven menu routes including Setup and Dictate")
            for iteration in 0..<2 {
                guard window.isVisible, NSApp.activationPolicy() == .regular,
                      let red = window.standardWindowButton(.closeButton) else { throw Problem("Missing close control.") }
                if iteration == 0 { red.performClick(nil) } else { window.performClose(nil) }
                try await Task.sleep(for: .milliseconds(420))
                guard !window.isVisible, NSApp.activationPolicy() == .accessory,
                      app.menuIconAvailable, statusButton?.image != nil, app.scope == .local else {
                    throw Problem("Closing failed to leave the menu bar active without a Dock icon.")
                }
                app.setTryMode(true)
                Shortcut.sendFixture(try option(61, true))
                Shortcut.sendFixture(try option(61, false))
                guard app.tapCount == 1, app.idle, !window.isVisible else {
                    throw Problem("Shortcut was lost or activated a closed window.")
                }
                app.setTryMode(false)
                menuNeedsUpdate(menu)
                guard let index = menu.items.firstIndex(where: { $0.action == #selector(home) }),
                      menu.items.contains(where: { $0.action == #selector(quit) }) else {
                    throw Problem("Missing menu bar open or quit action.")
                }
                menu.performActionForItem(at: index)
                try await Task.sleep(for: .milliseconds(500))
                guard window.isVisible, NSApp.activationPolicy() == .regular, app.page == .dictate,
                      NSApp.windows.filter({ $0 === window }).count == 1 else {
                    throw Problem("Menu bar did not restore the main window.")
                }
            }
            print("PASS · real red close, menu-bar-only activation, local shortcut, Show dictation, Dock restoration twice")
            app.update(\.onClose, WindowCloseAction.dock)
            window.performClose(nil)
            try await Task.sleep(for: .milliseconds(320))
            guard !window.isVisible, NSApp.activationPolicy() == .regular, app.menuIconAvailable else {
                throw Problem("The Keep in Dock preference was ignored.")
            }
            present()
            // A request to activate the reopened window completes asynchronously.
            // Finish that transition before measuring the next panel's focus.
            let deadline = ContinuousClock.now.advanced(by: .seconds(2))
            while (!window.isKeyWindow || !NSApp.isActive) && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            guard window.isVisible, window.isKeyWindow, NSApp.isActive else {
                throw Problem("The Dock reopen never finished activating the test window.")
            }
            print("PASS · Dock reopen became key and active before the shortcut trial")
            app.update(\.onClose, WindowCloseAction.menuBar)
            print("PASS · Keep in Dock retained regular activation on close")
            // Leave the fixture window in place during the focus measurement.
            // Ordering it out here lets macOS deactivate asynchronously in the
            // middle of the trial, independently of the nonactivating panel.
        }
        app.preferences = .shortcut
        app.page = .settings
        try await capture("ShortcutLocal")
        app.page = .setup
        app.testAccess(mic: .denied, insertion: false)
        try await capture("SetupLocal")
        app.testAccess(mic: .authorized, insertion: true)
        app.update(\.output, Destination.cursor)
        guard !app.setupReady else { throw Problem("Local shortcut cannot target another app.") }
        app.update(\.output, Destination.review)
        print("PASS · simulated permission states, local shortcut limits and review-only setup")
        app.setTryMode(true)
        NSApp.sendEvent(try option(61, true))
        NSApp.sendEvent(try option(61, false))
        guard app.tapCount == 0 else { throw Problem("An unrelated local tap entered the synthetic session.") }
        print("PASS · self-test ignores unmarked taps while receiving generated local events")
        for code: UInt16 in [58, 61, 61] {
            Shortcut.sendFixture(try option(code, true))
            Shortcut.sendFixture(try option(code, false))
        }
        guard app.tapCount == 2, app.idle, !app.verifiedShortcut else { throw Problem("Local taps must not verify other apps.") }
        try await capture("SetupTest")
        app.page = .settings
        guard !app.tryingShortcut, app.badgeMessage == nil else { throw Problem("Test mode leaked into another page.") }
        app.setTryMode(true)
        try await capture("ShortcutTest")
        app.page = .dictate
        app.setTryMode(true)
        let priorPosition = app.settings.badge.position
        app.update(\.badge.position, BadgePosition.bottomLeft)
        animateTestTake = CommandLine.arguments.contains("--check-panel")
        let wasActive = NSApp.isActive
        let wasKey = window.isKeyWindow
        if animateTestTake && CommandLine.arguments.contains("--check-window") {
            guard wasActive && wasKey else { throw Problem("Missing active test window before the trial.") }
        }
        if CommandLine.arguments.contains("--check-inactive") {
            guard animateTestTake && !wasActive && !wasKey else { throw Problem("Missing inactive baseline.") }
        }
        Shortcut.sendFixture(try option(61, true))
        Shortcut.sendFixture(try option(61, false))
        guard app.idle, app.badgeMessage == .localKey, display.message == .localKey else {
            throw Problem("Hotkey reached Setup, but its nonactivating panel did not get the test result.")
        }
        if animateTestTake {
            try await Task.sleep(for: .milliseconds(400))
            guard badge.isVisible else { throw Problem("Shortcut trial panel was hidden.") }
            guard !badge.isKeyWindow else { throw Problem("Shortcut trial panel took key focus.") }
            guard window.isKeyWindow == wasKey else { throw Problem("The panel changed the test window's key status.") }
            guard NSApp.isActive == wasActive else {
                throw Problem("Activation changed during shortcut trial from \(wasActive) to \(NSApp.isActive).")
            }
            guard display.options.position == .notch, display.options.alignment == .center,
                  app.settings.badge.position == .bottomLeft,
                  display.layout.controls.height == 38, let content = badge.contentView,
                  let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
                throw Problem("The trial badge did not appear independently at the notch.")
            }
            content.cacheDisplay(in: content.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("TestKey.png"))
        }
        if animateTestTake {
            print("PASS · shortcut panel preserved focus, active", wasActive, "key", wasKey)
        }
        if CommandLine.arguments.contains("--check-window") { window.orderOut(nil) }
        print("PASS · Right Option reached the test panel while idle with a different saved badge position")
        animateTestTake = false
        app.update(\.badge.position, priorPosition)
        try await capture("KeyTest")
        app.setTryMode(false)
        app.showShortcutGuide()
        guard app.page == .shortcutGuide, !app.requestedListening else { throw Problem("Unexpected request on guide entry.") }
        app.allowModifier()
        guard app.requestedListening, app.scope == .local, app.consumeShortcutResume(), !app.consumeShortcutResume() else {
            throw Problem("Input Monitoring setup did not resume exactly once.")
        }
        try app.store.save(Date().addingTimeInterval(-301), "shortcut-setup.json")
        guard !app.consumeShortcutResume() else { throw Problem("Expired setup resumed.") }
        app.allowModifier()
        for _ in 0..<2 {
            Shortcut.sendFixture(try option(61, true))
            Shortcut.sendFixture(try option(61, false))
        }
        let provider = InputMonitoring.appItem()
        guard app.tapCount == 2, app.trial.external == 0, !app.verifiedShortcut, app.idle,
              provider.types == [.fileURL] else {
            throw Problem("Input Monitoring drag item or mic-off test failed.")
        }
        guard let dragged = provider.string(forType: .fileURL),
              URL(string: dragged)?.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL else {
            throw Problem("Drag must select the running application bundle.")
        }
        try await capture("PermissionRequest")
        app.page = .dictate
        guard app.tapCount == 0, !app.requestedListening else { throw Problem("Setup state leaked.") }
        print("PASS · isolated permission flow, app file drag, one-time resume and local taps kept separate")
        app.update(\.shortcutEnabled, false)
        guard app.scope == .off else { throw Problem("Shortcut failed to turn off.") }
        app.selectShortcut(0)
        app.showShortcutGuide()
        guard app.requiresKeyChange, app.scope == .off else { throw Problem("Guide changed shortcut before consent.") }
        app.allowModifier()
        guard app.scope == .off, app.guideScope == .local, app.requestedListening,
              app.chord == Shortcut.labels[0] else { throw Problem("Unverified key replaced a preset.") }
        Shortcut.sendFixture(try option(61, true))
        Shortcut.sendFixture(try option(61, false))
        app.finishShortcutGuide()
        guard app.tapCount == 1, app.trial.external == 0, app.scope == .off, app.badgeMessage == .localKey,
              app.page == .shortcutGuide, app.idle else { throw Problem("Local tap passed the external test.") }
        app.page = .dictate
        guard !app.consumeShortcutResume(), app.candidateScope == .off, app.badgeMessage == nil else {
            throw Problem("Cancelled setup resumed or left a second listener.")
        }
        try app.testCombinationAndModifier()
        app.update(\.shortcutEnabled, false)
        print("PASS · regular Dock app, local menu fixture, Right Option capture and local event dispatch")
        let sample = NSImage(size: NSSize(width: 620, height: 110))
        sample.lockFocus()
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 620, height: 110).fill()
        ("Seattle River" as NSString).draw(at: NSPoint(x: 16, y: 22),
            withAttributes: [.font: NSFont.systemFont(ofSize: 50), .foregroundColor: NSColor.black])
        sample.unlockFocus()
        guard let frame = sample.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw Problem("Missing fixture.") }
        let names = try WindowSpelling.read(frame)
        guard names.contains("Seattle") else { throw Problem("Could not recognize sample name.") }
        app.spelling.offer(names)
        app.spelling.toggle("Seattle")
        app.spelling.leaveDictionary()
        guard app.spelling.selected.isEmpty && app.spelling.draft.isEmpty else { throw Problem("Unconfirmed terms escaped.") }
        app.spelling.offer(names)
        app.spelling.toggle("Seattle")
        app.spelling.finishChoosing()
        guard app.spelling.consume() == ["Seattle"], app.spelling.consume().isEmpty else { throw Problem("Stale spelling hints.") }
        print("PASS · local Vision recognition on drawn text, single-use spelling hints")
        app.useRightOption()
        guard app.scope == .local else { throw Problem("Fixture must use only local events.") }
        animateTestTake = CommandLine.arguments.contains("--check-panel")
        if animateTestTake { app.update(\.badge.placement, IndicatorPlacement.drop) }
        var heldGrip: Grip?
        var draggedFrame = CGRect.zero
        try await app.testRecognition(in: folder, checkPill: {
            self.animateTestTake = true
            self.sync()
            try await Task.sleep(for: .milliseconds(125))
            let message = self.app.badgeMessage
            let title = message?.title ?? self.display.status
            let spot = CGPoint(x: 58, y: 17)
            guard self.badge.isVisible, !self.badge.isKeyWindow, let content = self.badge.contentView,
                  let handle = content.hitTest(spot) as? Grip,
                  !(content.hitTest(CGPoint(x: 197, y: 17)) is Grip) else {
                throw Problem("Lost drag or covered Stop/Dismiss in \(title).")
            }
            if let message, message != .copied {
                guard !(content.hitTest(CGPoint(x: 156, y: 17)) is Grip),
                      message != .access || !(content.hitTest(CGPoint(x: 120, y: 17)) is Grip) else {
                    throw Problem("Drag covered a result action in \(title).")
                }
            }
            if let held = heldGrip {
                guard held === handle, self.badge.frame == draggedFrame, self.app.movingBadge else {
                    throw Problem("The pill jumped or dropped the gesture on completion.")
                }
                held.mouseUp(with: try dragEvent(.leftMouseUp, spot))
                heldGrip = nil
                try await Task.sleep(for: .milliseconds(90))
                print("PASS · continuous drag across recording, recognition and Copied")
            }
            let initial = self.badge.frame
            handle.mouseDown(with: try dragEvent(.leftMouseDown, spot))
            handle.mouseDragged(with: try dragEvent(.leftMouseDragged, CGPoint(x: 94, y: 23)))
            if message == nil {
                guard self.app.phase == .listening else { throw Problem("No take to move.") }
                heldGrip = handle
                draggedFrame = initial.offsetBy(dx: 36, dy: 6)
                return
            }
            if message == .copied {
                try await Task.sleep(for: .milliseconds(2150))
                guard self.app.badgeMessage == .copied else { throw Problem("Copied expired during drag.") }
            }
            handle.mouseUp(with: try dragEvent(.leftMouseUp, spot))
            guard self.badge.frame == initial.offsetBy(dx: 36, dy: 6), !self.app.movingBadge,
                  self.display.layout.frame == self.badge.frame, self.app.badgeMessage == message,
                  try self.app.store.load(Settings.self, "settings.json")?.badge == self.app.settings.badge else {
                throw Problem("Drop location or message lost in \(title).")
            }
            print("PASS ·", title, "dragged and saved, controls clear, focus unchanged")
            self.animateTestTake = false
        }, checkTake: {
            guard self.animateTestTake else { return }
            defer { self.animateTestTake = false }
            let samples = [0.0, 0.15, 0.32, 0.6, 0.95, 0.17, 0.63, 0.29, 0.45, 0.18, 0.8, 0.5, 0.64, 0.11]
            var heights = [CGFloat]()
            for index in 0..<56 {
                if index.isMultiple(of: 4) { self.app.onMeter?("0:07", samples[index / 4]) }
                if let h = self.motion.visibleHeight { heights.append(h) }
                try await Task.sleep(for: .milliseconds(9))
            }
            let end = self.display.layout.controls.height
            let moving = heights.filter { $0 > 0.05 && $0 < end - 0.05 }
            let jump = zip(heights, heights.dropFirst()).map { $1 - $0 }.max() ?? 0
            print("Waveform reveal samples", moving.count, "largest step", jump, "of", end)
            guard self.badge.isVisible, !self.badge.isKeyWindow, self.display.phase == .listening,
                  self.display.layout.controls.height == 34, self.display.elapsed == "0:07",
                  self.display.trace == Array(samples.dropFirst()),
                  !moves || (self.motion.anchored && moving.count >= 12 && jump < end / 3 &&
                             zip(heights, heights.dropFirst()).allSatisfy({ $0 <= $1 + 0.5 })) else {
                throw Problem("Waveform recording indicator failed during synthetic Right Option.")
            }
            if let content = self.badge.contentView, let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
                content.cacheDisplay(in: content.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("WaveformTake.png"))
            }
            self.motion.hide(self.badge, animated: true)
            try await Task.sleep(for: .milliseconds(310))
            print("PASS · Right Option → Waveform, live level updates, anchored reveal and no focus change")
        }, press: { pressed in Shortcut.sendFixture(try option(61, pressed)) }) {
            Shortcut.sendFixture(try option(61, true))
            Shortcut.sendFixture(try option(61, true))
            Shortcut.sendFixture(try option(61, false))
            Shortcut.sendFixture(try option(61, false))
        }
        print("PASS · two Right Option taps through toggle, simulated input, stop, recognition and delivery")
        app.update(\.shortcutEnabled, false)
        try await capture("Result")
        menuNeedsUpdate(menu)
        try app.testMenuCopy { entries, board in
            menuNeedsUpdate(menu)
            let copies = menu.items.filter { $0.action == #selector(copyRecent(_:)) }
            guard copies.count == 4, copies[1].title == entries[1].menuPreview else {
                throw Problem("Recent menu entries are missing or in the wrong order.")
            }
            if #available(macOS 14.4, *), copies.first?.subtitle != entries.first?.menuPreview {
                throw Problem("Latest preview is missing.")
            }
            for (row, entry) in zip(copies, entries) {
                menu.performActionForItem(at: menu.index(of: row))
                guard board.string(forType: .string) == entry.text else { throw Problem("Recent copy was truncated.") }
            }
            menuDidClose(menu)
            guard copies.allSatisfy({ $0.title == "Copy latest" }) else { throw Problem("Preview retained on close.") }
            let change = board.changeCount
            app.copyRecent(UUID())
            guard board.changeCount == change else { throw Problem("Missing menu entry copied.") }
            app.update(\.showMenuPreviews, false)
            menuNeedsUpdate(menu)
            let hidden = menu.items.filter { $0.action == #selector(copyRecent(_:)) }
            guard hidden.count == 1, hidden.first?.title == "Copy latest" else { throw Problem("Preview opt-out failed.") }
            if #available(macOS 14.4, *), hidden.first?.subtitle != nil { throw Problem("Hidden subtitle.") }
        }
        print("PASS · latest preview, three recent copies, full Unicode text, hidden previews and stale ID refusal")
        menuNeedsUpdate(menu)
        guard menu.items.contains(where: { $0.action == #selector(copyRecent(_:)) }),
              menu.items.contains(where: { $0.title == "Insert second clipboard at cursor" }) else { throw Problem("Missing copy action.") }
        app.update(\.retention, 0)
        menuNeedsUpdate(menu)
        guard app.secondary == nil, app.history.isEmpty, !app.store.fm.fileExists(atPath: app.store.file("history.json").path),
              !menu.items.contains(where: { $0.action == #selector(copyRecent(_:)) }) else { throw Problem("Couldn’t clear test history.") }
        if CommandLine.arguments.contains("--render-states") {
            let states = ["Ready", "Listening", "ConfirmCancel", "Transcribing", "Review", "Fallback", "Test", "Setup",
                          "SetupConnecting", "SetupTransfer", "SetupVerify", "SetupRetry", "PendingModel", "SetupPair", "DownloadPair", "DownloadPartial",
                          "Models", "Cloud", "History", "Starting", "Incomplete", "Copied", "Download",
                          "Editing", "EditFailed", "Dictionary", "Prompts", "Shortcut", "General", "Typed", "Indicator", "Sounds", "Privacy",
                          "AccessIntro", "AccessGranted", "LoginSetup", "GooglePrompt", "CloudPrompt",
                          "CustomIndicator", "SideIndicator", "BottomIndicator", "Comparison", "CustomListening", "CustomConfirmCancel", "CustomStarting",
                          "CustomTranscribing", "CustomEditing", "SidesListening", "SidesTranscribing", "Guide", "GuideOff", "GuideWaiting", "GuideRetry", "GuideTest", "GuideSuccess", "EnableInsertion",
                          "ComboSetup", "ComboGuide", "ComboPassed", "ComboWaiting", "MicChoice", "MicMissing",
                          "SetupModel", "TypeOutput", "Hold", "Practice", "Upgrade", "KeyPass", "VoiceReady",
                          "VoiceTyping", "VoiceRecording", "VoiceResult", "VoiceCheck", "VoiceRetry"]
            for dark in [true, false] {
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                for compact in [false, true] {
                    let size = compact ? NSSize(width: 804, height: 592) : NSSize(width: 912, height: 654)
                    window.setContentSize(size)
                    let prefix = (dark ? "Dark" : "Light") + (compact ? "-Min-" : "-Normal-")
                    for state in states {
                        app.renderFixture(state)
                        sync()
                        if state == "DownloadPair" || state == "DownloadPartial" {
                            menuNeedsUpdate(menu)
                            let expected = state == "DownloadPair" ? "Tiny · Downloading · 84%" : "Tiny · Retry download…"
                            for label in [expected, "Turbo · Downloading · 37%"] {
                                guard menu.items.filter({ $0.title == label && $0.action == #selector(models) }).count == 1 else {
                                    throw Problem("Missing or duplicated model action in the menu bar: " + label)
                                }
                            }
                            print("PASS ·", prefix + state, "independent model actions in menu bar")
                        }
                        if state.hasPrefix("Custom") && state != "CustomIndicator" {
                            try await Task.sleep(for: .milliseconds(80))
                            let currentPhase = app.phase
                            guard !app.idle, app.settings.badge.placement == .custom,
                                  display.options.placement == .custom, app.practice == .off,
                                  let content = badge.contentView,
                                  let handle = content.hitTest(CGPoint(x: 84, y: 15)) as? Grip,
                                  (content.hitTest(CGPoint(x: 197, y: 17)) is Grip) == (currentPhase != .listening) else {
                                throw Problem("Recording drag missing. \(app.phase) \(app.practice) \(display.options.placement) \(badge.frame)")
                            }
                            // Exercise the same path as a physical drag. The screen from
                            // the earlier map test may have stale visible bounds after focus changes.
                            let dragBounds = (badge.screen ?? NSScreen.main)?.visibleFrame ?? .zero
                            let target = display.layout.frame.offsetBy(dx: 42, dy: 15)
                            handle.mouseDown(with: try dragEvent(.leftMouseDown, CGPoint(x: 84, y: 15)))
                            handle.mouseDragged(with: try dragEvent(.leftMouseDragged, CGPoint(x: 126, y: 30)))
                            guard badge.frame == target else { throw Problem("Drag fell short. \(badge.frame), \(target)") }
                            handle.mouseUp(with: try dragEvent(.leftMouseUp, CGPoint(x: 84, y: 15)))
                            print("Drag bounds", screen.visibleFrame, dragBounds, activeScreen?.visibleFrame ?? .zero, app.settings.badge.x, app.settings.badge.y)
                            let stored = try app.store.load(Settings.self, "settings.json")?.badge
                            guard app.phase == currentPhase, display.layout.frame == target, badge.frame == target,
                                  stored == app.settings.badge else {
                                throw Problem("Custom drag \(app.phase) expected \(target) got \(display.layout.frame), panel \(badge.frame) saved \(stored == app.settings.badge) \(app.error)")
                            }
                            print("PASS ·", prefix + state, "control boundaries, session and saved location")
                        }
                        if state == "Listening" || state == "SidesListening" {
                            for sample in [0.1, 0.4, 0.7, 0.25, 0.6, 1.0, 0.78, 0.3, 0.5, 0.7, 0.45, 0.25, 0.12] {
                                display.meter(app.time, sample)
                            }
                        }
                        try await capture(prefix + state)
                        guard view.bounds.size == size else { throw Problem("Window size changed in " + state) }
                        if state == "SidesTranscribing", display.layout.hasSides, let content = badge.contentView {
                            guard let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { throw Problem("Missing progress badge.") }
                            content.cacheDisplay(in: content.bounds, to: bitmap)
                            let scale = CGFloat(bitmap.pixelsHigh) / content.bounds.height
                            let wing = display.layout.extensionWidth
                            var ink = CGRect.null
                            for x in 0..<(bitmap.pixelsWide - Int(wing * scale)) {
                                for y in 0..<bitmap.pixelsHigh {
                                    guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                                          c.alphaComponent > 0.5, c.greenComponent > 0.5 else { continue }
                                    ink = ink.union(CGRect(x: x, y: y, width: 1, height: 1))
                                }
                            }
                            let margin = min(ink.minX / scale, wing - ink.maxX / scale)
                            var bright = 0
                            for x in (bitmap.pixelsWide - Int(wing * scale))..<bitmap.pixelsWide {
                                for y in 0..<bitmap.pixelsHigh {
                                    if let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                                       c.alphaComponent > 0.7, c.greenComponent > 0.7 { bright += 1 }
                                }
                            }
                            guard CGFloat(bright) >= 7 * scale * scale else { throw Problem("Progress indicator too dim.") }
                            guard !ink.isNull, margin >= 14, ink.width / scale >= 40, display.phase == .decoding else {
                                throw Problem("Transcription status too tight or missing: \(ink), margin \(margin)")
                            }
                            try bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(prefix + "Processing.png"))
                            print("PASS ·", prefix, "transcription icon minimum margin", margin, "bright ring pixels", bright)
                        }
                        if state == "SidesListening", display.layout.hasSides, let content = badge.contentView {
                            guard let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { throw Problem("Missing live B1.") }
                            content.cacheDisplay(in: content.bounds, to: bitmap)
                            let scale = CGFloat(bitmap.pixelsHigh) / content.bounds.height
                            let end = Int(display.layout.extensionWidth * scale)
                            var columns = 0, tallest = 0, width = CGRect.null
                            var inBar = false
                            for x in 0..<end {
                                var height = 0
                                for y in 0..<bitmap.pixelsHigh {
                                    guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                                    if c.alphaComponent > 0.5 && min(c.redComponent,c.greenComponent,c.blueComponent) > 0.5 {
                                        height += 1
                                        width = width.union(CGRect(x: x, y: y, width: 1, height: 1))
                                    }
                                }
                                if height > 0 && !inBar { columns += 1 }
                                inBar = height > 0
                                tallest = max(height,tallest)
                            }
                            guard columns == 11, abs(width.width / scale - 50.25) <= 1,
                                  abs(CGFloat(tallest) / scale - 14) <= 1, display.balance == nil else {
                                throw Problem("Expected 11 B1 bars, 50.25 × 14. Got \(columns), \(width) at \(scale).")
                            }
                            try bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(prefix + "B1.png"))
                            print("PASS ·", prefix, "live B1, 11 bars, 50.25 × 14 at full amplitude")
                        }
                        let testBadge = ["KeyPass", "VoiceReady", "VoiceRecording", "VoiceResult"].contains(state)
                        if state == "Listening" || state == "ConfirmCancel" || testBadge, let content = badge.contentView {
                            content.layoutSubtreeIfNeeded()
                            guard let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { throw Problem("Missing badge.") }
                            content.cacheDisplay(in: content.bounds, to: bitmap)
                            try bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(prefix + (testBadge ? state + "Badge.png" : state == "Listening" ? "Badge.png" : "ConfirmBadge.png")))
                        }
                    }
                }
            }
            print("PASS · \(states.count) synthetic states at both window sizes in light and dark appearances")
        }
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
