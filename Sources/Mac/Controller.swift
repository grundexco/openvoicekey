import AppKit
import AVFoundation
import ServiceManagement
import SwiftUI

enum Page: String, CaseIterable {
    case shortcutGuide = "Shortcut setup"
    case setup = "Setup", dictate = "Dictate", models = "Models", prompts = "Prompts", dictionary = "Dictionary", history = "History", settings = "Settings"
    var icon: String {
        switch self {
        case .shortcutGuide: return "keyboard"
        case .setup: return "checklist"
        case .dictate: return "mic.fill"
        case .models: return "square.stack.3d.up"
        case .prompts: return "text.bubble"
        case .dictionary: return "character.book.closed"
        case .history: return "clock.arrow.circlepath"
        case .settings: return "gearshape"
        }
    }
}

enum PreferencesPage: String, CaseIterable {
    case shortcut = "Shortcut", recording = "Indicator", sound = "Sounds", privacy = "Privacy"
    var title: String {
        switch self {
        case .shortcut: return "General"
        case .recording: return "Appearance"
        case .sound: return "Audio"
        case .privacy: return "Privacy"
        }
    }
}

enum BadgeMessage: Equatable {
    case review, copy, copied, attention, failed
    case model(String)
    var isModel: Bool { if case .model = self { return true }; return false }
    case localKey, keyOne, keyPassed, otherKey, access
    case tryKey, tryHold, releaseKey, sampleArmed, sampleReady, sampleFailed
    var isTrial: Bool { [.localKey, .keyOne, .keyPassed, .otherKey, .tryKey, .tryHold, .releaseKey, .sampleArmed].contains(self) }
    var isSample: Bool { self == .sampleReady || self == .sampleFailed }
    var title: String {
        switch self {
        case .model(let status): return status
        case .review: return "Review ready"
        case .copy: return "Text ready"
        case .copied: return "Copied · ⌘V"
        case .attention: return "Check result"
        case .failed: return "Dictation failed"
        case .tryKey: return "Key test · Tap twice"
        case .tryHold: return "Key test · Hold key"
        case .releaseKey: return "Key test · Release"
        case .keyOne: return "Key test · Tap again"
        case .keyPassed: return "Hotkey test passed"
        case .localKey: return "Test · Key detected"
        case .otherKey: return "Test · Try modifier"
        case .sampleArmed: return "Voice test ready"
        case .sampleReady: return "Test transcribed"
        case .sampleFailed: return "Try test again"
        case .access: return "No access"
        }
    }
}

@MainActor final class Controller: ObservableObject {
    let store: Store
    let engine = LocalEngine()
    let shortcut = Shortcut()
    private let escape = Shortcut(forCancellation: true)
    private var escapeTimer: Task<Void, Never>?
    @Published private(set) var escapeDeadline: ContinuousClock.Instant?
    var confirmingCancel: Bool { escapeDeadline != nil }
    private var escapeIsToggle: Bool {
        guard scope != .off, let key = Shortcut.chord(for: settings) else { return false }
        return key.code == Shortcut.escape.code && key.modifiers == 0
    }
    var escapeAcrossApps: Bool { escape.scope == .global || (escapeIsToggle && scope == .global) }
    let spelling = WindowSpelling()
    private var oneTimeNames: [String] = []
    @Published private(set) var micAccess: AVAuthorizationStatus = .notDetermined
    @Published private(set) var insertionAllowed = false
    @Published private(set) var requestingMic = false
    @Published private(set) var verifiedShortcut = false
    @Published private(set) var cursorTest: Bool?
    @Published private(set) var hasCloudKey = false
    @Published private(set) var accessRequested = false
    // macOS owns the actual registration. A new user sees a checked
    // preference, but nothing is registered until they finish setup.
    @Published private(set) var loginStatus = SMAppService.Status.notRegistered
    @Published private(set) var loginDraft: Bool?
    var loginSelected: Bool {
        if page == .setup, let loginDraft { return loginDraft }
        return loginStatus == .enabled || loginStatus == .requiresApproval ||
            (page == .setup && setupStep == .test && settings.setupCompleted != true && loginStatus == .notRegistered)
    }
    func refreshLogin() {
        guard !testing else { return }
        let current = SMAppService.mainApp.status
        if loginStatus != current { loginStatus = current }
    }
    func chooseLogin(_ enabled: Bool) {
        guard idle else { return }
        if page == .setup { loginDraft = enabled }
        else { applyLogin(enabled) }
    }
    private func applyLogin(_ enabled: Bool) {
        refreshLogin()
        let registered = loginStatus == .enabled || loginStatus == .requiresApproval
        guard enabled != registered else { return }
        if testing {
            loginStatus = enabled ? .enabled : .notRegistered
            return
        }
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            self.error = enabled ? "Couldn’t turn on Open at Login. Move OpenVoiceKey to Applications and try again in Settings."
                                 : "Couldn’t turn off Open at Login. Check Login Items in System Settings."
        }
        refreshLogin()
        if loginStatus == .requiresApproval { notice = "Allow OpenVoiceKey in System Settings → General → Login Items." }
    }
    func openLoginSettings() {
        if !testing { SMAppService.openSystemSettingsLoginItems() }
    }
    @Published private(set) var inputs = InputDevices()
    @Published private(set) var setupStep = SetupStep.microphone
    @Published private(set) var testingHold = false
    private var heldSession: UUID?
    @Published private(set) var practice: PracticeStep = .off
    @Published var practiceTyping = false
    private var practiceTimer: Task<Void, Never>?
    private var practiceWantsTyping = false
    var canPracticeTyping: Bool {
        settings.provider == .local && scope == .global && insertionAllowed && settings.output.inserts
    }
    var canPractice: Bool {
        page == .setup && setupStep == .test && settings.provider == .local && canRecord && !checkingCatalog
    }

    // A one-shot exercise. No cloud transport, model editor, dictionary hints
    // from a selected window, history or second clipboard. External typing
    // requires a separate opt-in for each attempt and a verified Stop.
    func armPractice() {
        guard idle, canPractice else { return }
        setTryMode(false)
        endPractice()
        error = ""
        notice = ""
        practice = .armed
        display(.sampleArmed)
        practiceTimer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            guard let self, self.practice == .armed else { return }
            self.endPractice()
            self.notice = "Voice test timed out. No recording started."
        }
    }

    func endPractice() {
        practiceTimer?.cancel()
        practiceTimer = nil
        if practice == .recording && !idle { cancel(silent: true) }
        practice = .off
        practiceTyping = false
        practiceWantsTyping = false
        if badgeMessage?.isSample == true || badgeMessage == .sampleArmed { dismissMessage() }
    }

    func confirmPracticeTyping(_ appeared: Bool) {
        guard case .result(let text, .requested) = practice else { return }
        practice = .result(text, appeared ? .confirmed : .missed)
        dismissMessage()
    }

    private func completePractice(_ result: String, target: InsertionTarget?, id: UUID) {
        guard session.token == id, practice == .recording else { return }
        var delivery: PracticeDelivery = .preview
        if practiceWantsTyping {
            delivery = .unavailable
            if canPracticeTyping, let target, let board = outputBoard,
               target.insert(result, fallback: settings.pasteFallback, board: board) != .blocked {
                delivery = .requested
            }
        }
        clearDestination()
        practiceTyping = false
        practiceWantsTyping = false
        practice = .result(result, delivery)
        _ = session.transition(id, to: .idle)
        if !testing { feedback.finish(.complete, settings.sound, elapsed: Date().timeIntervalSince(stopped ?? .distantPast)) }
        display(.sampleReady)
    }
    var microphoneReady: Bool { micAccess == .authorized && inputs.contains(settings.microphoneUID) }
    var canRecord: Bool { microphoneReady && ready }
    var recordingByHold: Bool { heldSession == session.token }
    var hold: Bool { settings.activation == .hold }
    var setupVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev" }
    var upgradeReview: Bool {
        settings.setupCompleted == true && settings.setupVersion != setupVersion && setupReady
    }
    var requiredSetup: SetupStep? {
        SetupStep.launch(settings: settings, version: setupVersion, microphone: microphoneReady,
                         model: ready, insertion: insertionAllowed, global: scope == .global)
    }

    func refreshInputs() {
        guard !testing, idle else { return }
        let list = micAccess == .authorized ? AudioInputs.devices() : InputDevices()
        if inputs != list { inputs = list }
    }

    func beginSetup(_ step: SetupStep = .microphone) {
        guard idle else { return }
        setTryMode(false)
        endPractice()
        setupStep = step
        page = .setup
        refreshAccess()
    }

    func setupNext(_ direction: Int) {
        guard idle, page == .setup,
              let step = setupStep.next(direction, output: settings.output, allowed: insertionAllowed) else { return }
        setTryMode(false)
        endPractice()
        setupStep = step
    }

    func interruptLocalHold() { shortcut.interruptedLocalHold() }

    private func receiveHold(_ edge: HoldEdge) {
        guard hold, !capturingKey, !shuttingDown else { return }
        if tryingShortcut {
            if edge == .began { testingHold = true; display(.releaseKey) }
            else {
                if edge == .ended && testingHold {
                    let outside = !NSApp.isActive
                    trial.record(scope: scope, outside: outside)
                    recordTrial(scope: scope, outside: outside)
                }
                testingHold = false
            }
            return
        }
        switch edge {
        case .began:
            guard idle, page != .shortcutGuide, page != .setup || practice == .armed || noLocalModel else { return }
            toggle(fromShortcut: true)
            heldSession = phase == .listening || phase == .starting ? session.token : nil
        case .ended, .interrupted:
            guard heldSession == session.token else { return }
            heldSession = nil
            if edge == .interrupted || phase == .starting { cancel(silent: true) }
            else if phase == .listening { stop(fromShortcut: true) }
        }
    }
    var canFinishSetup: Bool {
        setupReady || (downloadingSelection && microphoneReady &&
            (!settings.output.inserts || (insertionAllowed && scope == .global)))
    }
    var setupReady: Bool {
        canRecord && (!settings.output.inserts || (insertionAllowed && scope == .global))
    }
    private let feedback = Feedback()
    private var stopped: Date?
    @Published private(set) var scope: ShortcutScope = .off
    @Published private(set) var tryingShortcut = false
    @Published private(set) var trial = ShortcutTrial()
    var tapCount: Int { trial.taps }
    @Published private(set) var requestedListening = false
    @Published private(set) var listenerUnavailable = false
    private let candidate = Shortcut()
    @Published private(set) var candidateScope: ShortcutScope = .off
    var guideScope: ShortcutScope { requiresKeyChange ? candidateScope : scope }
    var guideKey: String { holdingModifier ? chord : "Right Option" }
    var requiresKeyChange: Bool { scope == .off || !holdingModifier }
    private let resumeFile = "shortcut-setup.json"
    @Published var menuIconAvailable = true
    @Published var preferences = PreferencesPage.shortcut
    var resetStatusItem: (() -> Void)?
    var holdingModifier: Bool { Shortcut.chord(for: settings)?.modifierOnly == true }
    private let mic = Microphone()
    private var destinationAtStop: StopDestination?
    private var previousInsertion: LastInsertion?
    private var forgetInsertion: Task<Void, Never>?

    private func remember(_ insertion: LastInsertion?) {
        forgetInsertion?.cancel()
        previousInsertion = insertion
        guard let deadline = insertion?.expires else { return }
        forgetInsertion = Task { [weak self] in
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            self?.previousInsertion = nil
        }
    }
    private var work: Task<Void, Never>?
    private var stream: TakeRecognizer?
    private var drainTask: Task<Void, Never>?
    private var transferTasks: [String: Task<Void, Never>] = [:]
    private var catalogTask: Task<Void, Never>?
    private var watch: Task<Void, Never>?
    private var start = Date()
    private var startedWithShortcut = false
    private let testing: Bool
    private var testInput: CaptureBuffer?
    private var measuredRecognition = 0.0
    private var testBoard: NSPasteboard?
    private var outputBoard: NSPasteboard? { testing ? testBoard : .general }
    private var clipboardAtStop: Int?
    private var shuttingDown = false

    func shutdown() async {
        shuttingDown = true
        shortcut.disable()
        candidate.disable()
        let pending = Array(transferTasks.values)
        cancelTransfers()
        cancel(silent: true)
        for task in pending { await task.value }
        await catalogTask?.value
        await engine.shutdown()
    }
    @Published var page = Page.dictate {
        didSet {
            if page != oldValue && oldValue == .setup { endPractice(); loginDraft = nil }
            if page != oldValue && tryingShortcut { setTryMode(false) }
            if idle && page != oldValue && (oldValue == .setup || oldValue == .shortcutGuide) { shortcut.discardGesture() }
            // The permission guide explicitly checks two taps even in Hold.
            shortcut.usesHold = hold && page != .shortcutGuide
            if oldValue == .shortcutGuide && page != .shortcutGuide {
                candidate.disable()
                candidate.action = nil
                candidateScope = .off
                listenerUnavailable = false
                if badgeMessage?.isTrial == true { dismissMessage() }
                trial = ShortcutTrial()
                requestedListening = false
                try? store.fm.removeItem(at: store.file(resumeFile))
            }
        }
    }
    @Published private(set) var settings: Settings
    @Published private(set) var history: [Entry]
    @Published private(set) var last: Entry?
    @Published private(set) var secondary: Entry?
    @Published private(set) var previewing = false
    @Published private(set) var sideBalance: SideBalance?
    var canCompareSides: Bool { testing || Bundle.main.bundleIdentifier?.hasSuffix(".dev") == true }

    func compareSides(_ balance: SideBalance) {
        guard canCompareSides, idle, settings.badge.placement == .sides else { return }
        sideBalance = balance
        if previewing { onChange?() } else { preview(true) }
    }
    @Published private(set) var editing = false
    private var capturingKey = false
    var statusText: String { editing ? "Editing" : session.phase.rawValue }
    @Published private(set) var catalog: Catalog
    @Published private(set) var session = Session() {
        didSet {
            if idle, activateWhenIdle != nil {
                Task { @MainActor [weak self] in self?.activatePendingModel() }
            }
        }
    }
    @Published private(set) var seconds: Double = 0
    @Published private(set) var checkingCatalog = false
    @Published private(set) var downloads = ModelTransfers()
    private var activateWhenIdle: SpeechModel?
    var transfersBusy: Bool { checkingCatalog || !downloads.active.isEmpty }
    var canDownload: Bool { idle && !checkingCatalog && downloads.hasCapacity && !shuttingDown && settings.provider == .local }
    var failedModels: [SpeechModel] { catalog.models.filter { downloads.errors[$0.id] != nil } }
    var pendingDownload: SpeechModel? { downloads.preferred }
    func selectTransfer(_ model: SpeechModel) {
        guard idle, settings.provider == .local, downloads[model.id] != nil else { return }
        if !ready { update(\.localID, model.id) }
        activateWhenIdle = nil
        downloads.prefer(model.id)
    }
    var downloadingSelection: Bool {
        settings.provider == .local && downloads[settings.localID] != nil
    }
    var noLocalModel: Bool { settings.provider == .local && !ready }
    var unavailableLabel: String {
        if let job = downloads[settings.localID] { return job.label }
        return downloads.errors[settings.localID] != nil ? "Download failed" : "Model needed"
    }

    func chooseInstalled(_ model: SpeechModel) {
        guard idle, installed(model) else { return }
        downloads.prefer(nil)
        activateWhenIdle = nil
        update(\.localID, model.id)
    }

    private func activatePendingModel() {
        guard idle, !shuttingDown, let model = activateWhenIdle else { return }
        activateWhenIdle = nil
        guard settings.provider == .local, settings.localID != model.id, installed(model) else { return }
        update(\.localID, model.id)
    }
    @Published var notice = ""
    @Published private(set) var recovery: (title: String, detail: String)?
    @Published var error = ""
    var onChange: (() -> Void)?
    var onMeter: ((String, Double) -> Void)?
    @Published private(set) var badgeMessage: BadgeMessage?
    private var messageTimer: Task<Void, Never>?
    private var fixtureTarget: InsertionTarget?
    var showWindow: (() -> Void)?
    var idle: Bool { session.phase == .idle }
    var local: SpeechModel? { catalog.models.first { $0.id == settings.localID } }
    var modelTitle: String { settings.provider == .local ? local?.title ?? "Choose model" : settings.provider.apiModel }
    var chord: String { Shortcut.chord(for: settings)?.label ?? "Choose a shortcut" }
    var ready: Bool { settings.provider == .local ? (local.map(installed) ?? false) : hasCloudKey }
    var phase: Phase { session.phase }
    var time: String { String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60) }

    init(store: Store, bundled: Catalog, testing: Bool = false) throws {
        self.store = store
        self.testing = testing
        let existing = try store.load(Settings.self, "settings.json")
        var saved = existing ?? Settings()
        if existing == nil {
            #if PERSONAL_BUILD
            if !testing { saved.lexicon = PersonalFeatures.initialDictionary }
            #endif
            saved.customShortcut = Shortcut.rightOption
            saved.useCustomShortcut = true
        }
        var models = bundled
        if let data = try? Data(contentsOf: store.file("catalog.json")),
           let cached = try? Catalog.parse(data), cached.version > bundled.version { models = cached }
        catalog = models
        if !models.models.contains(where: { $0.id == saved.localID }) { saved.localID = Settings().localID }
        if !Shortcut.labels.indices.contains(saved.shortcut) { saved.shortcut = 0; saved.shortcutEnabled = false }
        if saved.useCustomShortcut == true && saved.customShortcut?.valid != true {
            saved.useCustomShortcut = false
            saved.shortcutEnabled = false
        }
        if ![0,1,7,30].contains(saved.retention) { saved.retention = 0 }
        settings = saved
        // Off must clear even a malformed history file. Never decode old
        // content when the persisted policy says not to retain any.
        history = try store.initialHistory(days: saved.retention)
        shortcut.usesHold = hold
        shortcut.onHold = { [weak self] in self?.receiveHold($0) }
        shortcut.action = { [weak self] in
            guard let self else { return }
            if self.tryingShortcut || self.page == .shortcutGuide {
                if self.page == .shortcutGuide && self.requiresKeyChange {
                    self.display(.otherKey)
                    return
                }
                self.recordTrial(scope: self.scope, outside: !NSApp.isActive)
            } else if self.escapeIsToggle && !self.idle {
                self.pressEscape()
            } else if self.page != .setup || self.practice.active || self.noLocalModel { self.toggle(fromShortcut: true) }
        }
        if !testing {
            feedback.prepare(saved.sound.profile)
            hasCloudKey = Secrets.hasKey(saved.provider)
            if saved.shortcutEnabled { applyShortcut() }
            refreshAccess()
            if let step = requiredSetup { setupStep = step; page = .setup }
            let resume = consumeShortcutResume()
            if CommandLine.arguments.contains("--setup-output") {
                beginSetup(.output)
            } else if CommandLine.arguments.contains("--setup") {
                beginSetup()
            } else if resume || CommandLine.arguments.contains("--shortcut-setup") {
                showShortcutGuide()
                requestedListening = resume
            } else if CommandLine.arguments.contains("--sounds") {
                preferences = .sound
                page = .settings
            } else if CommandLine.arguments.contains("--models") {
                page = .models
            } else if CommandLine.arguments.contains("--general") {
                preferences = .shortcut
                page = .settings
            } else if CommandLine.arguments.contains("--indicator") {
                preferences = .recording
                page = .settings
            }
            checkIfDue()
        }
    }

    func play(_ cue: Cue) {
        guard !testing else { return }
        feedback.play(cue, settings.sound)
    }

    func setTryMode(_ enabled: Bool) {
        guard idle else { return }
        if badgeMessage?.isTrial == true { dismissMessage() }
        shortcut.discardGesture()
        testingHold = false
        if enabled { endPractice() }
        tryingShortcut = enabled && scope != .off
        trial = ShortcutTrial()
        cursorTest = nil
        if tryingShortcut { display(hold ? .tryHold : .tryKey) }
        else { onChange?() }
    }

    func refreshAccess() {
        guard !testing else { return }
        refreshLogin()
        let audio = AVCaptureDevice.authorizationStatus(for: .audio)
        let insertion = AXIsProcessTrusted()
        if micAccess != audio { micAccess = audio }
        refreshInputs()
        if insertionAllowed != insertion { insertionAllowed = insertion }
        repairShortcutIfNeeded()
    }

    func repairShortcutIfNeeded() {
        if !testing, page == .shortcutGuide, requiresKeyChange, candidateScope != .off,
           !candidate.inGesture, (candidateScope == .local && Shortcut.allowed ||
            candidateScope == .global && (!candidate.connected || !Shortcut.allowed)) {
            connectCandidate()
        }
        guard !testing, !capturingKey, settings.shortcutEnabled, holdingModifier, !shortcut.inGesture else { return }
        if scope == .global && (!shortcut.connected || !Shortcut.allowed) ||
            scope == .local && Shortcut.allowed || scope == .off {
            refreshShortcut()
        }
    }

    private func privacyPane(_ name: String) {
        for pane in ["com.apple.settings.PrivacySecurity.extension", "com.apple.preference.security"] {
            if let url = URL(string: "x-apple.systempreferences:" + pane + "?Privacy_" + name),
               NSWorkspace.shared.open(url) { return }
        }
        error = "Open System Settings → Privacy & Security → " + name + "."
    }

    func requestMicrophone() {
        guard !testing, idle, !requestingMic else { return }
        refreshAccess()
        if micAccess == .notDetermined {
            requestingMic = true
            Task {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
                requestingMic = false
                refreshAccess()
                showWindow?()
            }
        } else if micAccess == .denied {
            privacyPane("Microphone")
        }
    }

    func requestInsertion() {
        guard !testing, idle else { return }
        refreshAccess()
        guard !insertionAllowed else { return }
        if settings.output.inserts && (page != .setup || setupStep != .accessibility) {
            beginSetup(.accessibility)
            return
        }
        InsertionAccess.begin(allowed: insertionAllowed, asked: accessRequested, request: { options in
            accessRequested = true
            _ = AXIsProcessTrustedWithOptions(options)
        }, open: { privacyPane("Accessibility") })
    }

    func finishSetup(confirmLogin: Bool = false) {
        guard idle else { return }
        setTryMode(false)
        if canFinishSetup {
            var next = settings
            next.setupCompleted = true
            next.setupVersion = setupVersion
            let commitLogin = confirmLogin && page == .setup && setupStep == .test &&
                (loginDraft != nil || settings.setupCompleted != true)
            let wantsLogin = loginSelected
            save(next)
            guard settings.setupCompleted == true && settings.setupVersion == setupVersion else { return }
            if commitLogin { applyLogin(wantsLogin) }
        }
        page = .dictate
    }

    private func recordTrial(scope: ShortcutScope, outside: Bool) {
        guard tryingShortcut || page == .shortcutGuide else { return }
        trial.record(scope: scope, outside: outside)
        if trial.passed && !(page == .shortcutGuide && requiresKeyChange) { verifiedShortcut = true }
        play(tapCount.isMultiple(of: 2) ? .up : .down)
        let external = outside && scope == .global
        if page != .shortcutGuide, !testing, insertionAllowed, settings.output.inserts, external {
            // Only the separate, explicit cursor test reads field metadata.
            cursorTest = InsertionTarget.current(allowPaste: settings.pasteFallback) != nil
        }
        display(!external ? .localKey : (trial.passed ? .keyPassed : .keyOne))
    }

    func showShortcutGuide() {
        guard idle, !capturingKey else { return }
        if page != .shortcutGuide {
            setTryMode(false)
            page = .shortcutGuide
        }
        refreshAccess()
        if requiresKeyChange && candidateScope == .off { connectCandidate() }
        if !testing { listenerUnavailable = guideScope == .local && Shortcut.allowed }
    }

    // Keep a working combination registered throughout the mic-off test.
    // Only listen for modifier changes. No preferences are changed here.
    private func connectCandidate() {
        guard page == .shortcutGuide, requiresKeyChange, !candidate.inGesture else { return }
        let key = holdingModifier ? Shortcut.chord(for: settings) : Shortcut.rightOption
        candidate.action = { [weak self] in
            guard let self, self.page == .shortcutGuide, self.requiresKeyChange else { return }
            self.recordTrial(scope: self.candidateScope, outside: !NSApp.isActive)
        }
        do { try candidate.register(key, inAppOnly: testing) }
        catch { self.error = error.localizedDescription }
        if candidateScope != candidate.scope { trial = ShortcutTrial() }
        candidateScope = candidate.scope
        if !testing { listenerUnavailable = candidateScope == .local && Shortcut.allowed }
    }

    func finishShortcutGuide() {
        guard page == .shortcutGuide, guideScope == .global, trial.passed else { return }
        if requiresKeyChange {
            var next = settings
            if !holdingModifier {
                next.customShortcut = Shortcut.rightOption
                next.useCustomShortcut = true
            }
            next.shortcutEnabled = true
            save(next, requireGlobal: true)
            guard scope == .global, holdingModifier else { return }
            verifiedShortcut = true
        }
        if setupReady { finishSetup() } else { beginSetup(requiredSetup ?? .test) }
    }

    // During macOS Quit & Reopen, resume the mic-off test once. Save only
    // a short-lived timestamp, never a key event, field or application name.
    func consumeShortcutResume(now: Date = Date()) -> Bool {
        guard let sent = try? store.load(Date.self, resumeFile) else { return false }
        try? store.fm.removeItem(at: store.file(resumeFile))
        return (0...300).contains(now.timeIntervalSince(sent))
    }

    func allowModifier() {
        guard idle, !capturingKey else { return }
        showShortcutGuide()
        guard guideScope == .local else { return }
        if requestedListening { openInputSettings(); return }
        requestedListening = true
        try? store.save(Date(), resumeFile)
        guard !testing else { return }
        InputMonitoring.begin(allowed: Shortcut.allowed, denied: InputMonitoring.denied,
                               request: InputMonitoring.request, open: openInputSettings)
        checkListener()
    }

    func openInputSettings() {
        guard !testing, page == .shortcutGuide, guideScope == .local else { return }
        try? store.save(Date(), resumeFile)
        if !InputMonitoring.openSettings(open: { NSWorkspace.shared.open($0) }) {
            error = "Open System Settings → Privacy & Security → Input Monitoring."
        }
    }

    func revealApplication() {
        guard !testing, page == .shortcutGuide || page == .setup else { return }
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    func checkListener() {
        guard page == .shortcutGuide else { return }
        refreshAccess()
        if guideScope != .global {
            if requiresKeyChange { connectCandidate() }
            else if !shortcut.inGesture { refreshShortcut() }
        }
        if !testing { listenerUnavailable = guideScope == .local && Shortcut.allowed }
    }

    func refreshShortcut() {
        guard !testing, !capturingKey, settings.shortcutEnabled, holdingModifier else { return }
        applyShortcut()
        onChange?()
    }

    func installed(_ model: SpeechModel) -> Bool {
        let path = store.models.appendingPathComponent(model.filename)
        let bytes = try? path.resourceValues(forKeys: [.fileSizeKey]).fileSize
        return bytes == model.bytes
    }

    func binding<T>(_ key: WritableKeyPath<Settings, T>) -> Binding<T> {
        Binding(get: { self.settings[keyPath: key] }, set: { self.update(key, $0) })
    }

    func update<T>(_ key: WritableKeyPath<Settings, T>, _ value: T) {
        guard idle else { return }
        var next = settings
        next[keyPath: key] = value
        save(next)
    }

    private func save(_ next: Settings, requireGlobal: Bool = false) {
        let changed = settings.shortcutEnabled != next.shortcutEnabled || Shortcut.chord(for: settings) != Shortcut.chord(for: next)
        let register = changed && !capturingKey
        if changed || next.activation != settings.activation { setTryMode(false); verifiedShortcut = false }
        if changed || next.activation != settings.activation || next.provider != settings.provider ||
            next.localID != settings.localID || next.output != settings.output || next.microphoneUID != settings.microphoneUID {
            endPractice()
        }
        if register && next.shortcutEnabled {
            do {
                try shortcut.register(Shortcut.chord(for: next), inAppOnly: testing)
                guard !requireGlobal || shortcut.scope == .global else {
                    throw Problem("The connection changed. Your previous shortcut is still selected.")
                }
            }
            catch {
                self.error = error.localizedDescription
                applyShortcut()
                return
            }
        }
        do {
            try store.save(next, "settings.json")
            let changedRetention = settings.retention != next.retention
            let checkNow = !settings.autoCheck && next.autoCheck
            if next.provider != settings.provider || next.localID != settings.localID || next.style != settings.style || next.titleSpelling != settings.titleSpelling {
                spelling.clear()
                if next.provider != settings.provider || next.localID != settings.localID {
                    downloads.prefer(nil)
                    activateWhenIdle = nil
                }
                if badgeMessage?.isModel == true { dismissMessage() }
            }
            if !testing && next.provider != settings.provider { hasCloudKey = Secrets.hasKey(next.provider) }
            if next.style != settings.style || next.useNearbyText != settings.useNearbyText ||
                next.output != settings.output || next.retention != settings.retention || next.prompt != settings.prompt ||
                next.lexicon != settings.lexicon || next.provider != settings.provider || next.localID != settings.localID {
                remember(nil)
            }
            if next.sound != settings.sound {
                feedback.silence()
                feedback.prepare(next.sound.profile)
            }
            settings = next
            shortcut.usesHold = hold && page != .shortcutGuide
            if changedRetention { prune(policyChanged: true) }
            if register && !next.shortcutEnabled { shortcut.disable() }
            if register {
                scope = shortcut.scope
                error = ""
            }
            if checkNow && !testing { refresh() }
        } catch {
            if register { applyShortcut() }
            self.error = "Couldn’t save settings. Check your available disk space."
        }
        onChange?()
    }

    func recordKey() {
        guard idle else { return }
        setTryMode(false)
        capturingKey = true
        shortcut.disable()
        scope = .off
    }

    func finishKey(_ candidate: KeyChord?, enable: Bool = false) {
        guard capturingKey else { return }
        capturingKey = false
        if let candidate, candidate.valid {
            var next = settings
            if enable { next.shortcutEnabled = true }
            next.customShortcut = candidate
            next.useCustomShortcut = true
            if next.shortcutEnabled != settings.shortcutEnabled || Shortcut.chord(for: next) != Shortcut.chord(for: settings) {
                save(next)
                return
            }
        }
        applyShortcut()
    }

    func enableShortcut() {
        guard idle else { return }
        if settings.shortcutEnabled {
            error = ""
            applyShortcut()
        } else { update(\.shortcutEnabled, true) }
    }

    func useRightOption() {
        guard idle else { return }
        if scope == .global && !holdingModifier { showShortcutGuide(); return }
        var next = settings
        next.customShortcut = Shortcut.rightOption
        next.useCustomShortcut = true
        next.shortcutEnabled = true
        save(next)
    }

    func chooseSimpleKey(_ chord: KeyChord) {
        guard idle, chord == Shortcut.optionSpace || chord == Shortcut.rightCommand else { return }
        var next = settings
        next.customShortcut = chord
        next.useCustomShortcut = true
        next.shortcutEnabled = true
        save(next, requireGlobal: scope == .global)
    }

    func selectShortcut(_ index: Int) {
        guard idle else { return }
        var next = settings
        if Shortcut.labels.indices.contains(index) {
            next.useCustomShortcut = false
            next.shortcut = index
        } else if settings.customShortcut != nil {
            next.useCustomShortcut = true
        }
        save(next)
    }

    func choosePlacement(_ choice: IndicatorPlacement) {
        guard idle else { return }
        if settings.badge.placement != choice {
            if previewing { preview(false) }
            update(\.badge.placement, choice)
        }
        preview(true)
    }

    func preview(_ shown: Bool) {
        guard idle, previewing != shown else { return }
        if shown { dismissMessage() }
        if !shown { sideBalance = nil }
        previewing = shown
        onChange?()
    }

    // A drag can outlast recognition or a short result message. Keep the same
    // gesture alive and write the final position once, on mouse-up.
    private(set) var movingBadge = false
    private var customBadgeVisible: Bool {
        settings.badge.canDrag && (previewing || !idle || badgeMessage != nil)
            && practice != .recording && badgeMessage?.isTrial != true && badgeMessage?.isSample != true
    }

    func beginBadgeMove() -> Bool {
        guard customBadgeVisible else { return false }
        movingBadge = true
        messageTimer?.cancel()
        messageTimer = nil
        return true
    }

    func finishBadgeMove(_ window: NSWindow?) {
        guard movingBadge else { return }
        movingBadge = false
        if let message = badgeMessage { scheduleDismissal(message) }
        if let window, let screen = window.screen ?? NSScreen.main, settings.badge.canDrag {
            persistBadge(frame: window.frame, visible: screen.visibleFrame, display: screen.identifierNumber)
        } else {
            onChange?()
        }
    }

    func moveBadge(frame: CGRect, visible: CGRect, display: UInt32?) {
        guard customBadgeVisible else { return }
        persistBadge(frame: frame, visible: visible, display: display)
    }

    private func persistBadge(frame: CGRect, visible: CGRect, display: UInt32?) {
        var next = settings
        next.badge.place(frame, in: visible, display: display)
        save(next)
    }

    private func applyShortcut() {
        shortcut.disable()
        defer {
            if scope != shortcut.scope {
                verifiedShortcut = false
                trial = ShortcutTrial()
                cursorTest = nil
            }
            if !testing { listenerUnavailable = shortcut.scope == .local && Shortcut.allowed }
            scope = shortcut.scope
        }
        guard settings.shortcutEnabled else { return }
        do { try shortcut.register(Shortcut.chord(for: settings), inAppOnly: testing) }
        catch {
            // Keep the preference if another app owns the shortcut at launch.
            setTryMode(false)
            self.error = error.localizedDescription
        }
    }

    func checkIfDue() {
        if !testing, settings.autoCheck, Date().timeIntervalSince(settings.checked ?? .distantPast) >= 86400 {
            refresh()
        }
    }

    func prune(policyChanged: Bool = false) {
        // In Off mode the most recent result lives only in memory. Only a
        // deliberate policy change or clear should remove that recovery copy.
        guard settings.retention > 0 || policyChanged else { return }
        do {
            history = try store.keep(history, days: settings.retention)
            if let previous = last, !history.contains(previous) { last = nil; recovery = nil; dismissMessage() }
            if let saved = secondary, !history.contains(saved) { secondary = nil }
        } catch { self.error = "Couldn’t expire old transcripts. Check the local storage folder." }
    }

    func clear(_ id: UUID? = nil) {
        remember(nil)
        do {
            history = try store.keep(id == nil ? [] : history.filter { $0.id != id }, days: settings.retention)
            if id == nil || last?.id == id { last = nil; recovery = nil; dismissMessage() }
            if id == nil || secondary?.id == id { secondary = nil }
            notice = id == nil ? "History cleared." : "Transcript deleted."
        } catch { self.error = "Couldn’t delete that history." }
        onChange?()
    }

    // Persistent clipboard writes are explicit. Compatibility paste has its own temporary transaction.
    private func writeClipboard(_ entry: Entry, payload: String? = nil) -> Bool {
        guard let board = outputBoard else { return false }
        board.clearContents()
        return board.setString(payload ?? entry.text, forType: .string)
    }

    var recentEntries: [Entry] {
        Entry.recents(last: last, history: history, days: settings.retention)
    }

    func copyRecent(_ id: UUID) {
        guard let match = recentEntries.first(where: { $0.id == id }) else { return }
        copy(match)
    }

    func copyCorrection(_ entry: Entry, heard: String, intended: String, rememberRule: Bool) -> Bool {
        guard idle, last == entry, let correction = WordCorrection(heard, intended),
              let result = correction.corrected(entry.text) else { return false }
        if rememberRule {
            guard settings.style != .verbatim, let updated = correction.appending(to: settings.lexicon) else { return false }
            update(\.lexicon, updated)
            guard settings.lexicon == updated else { return false }
        }
        guard writeClipboard(entry, payload:result) else { error = "Couldn’t copy. Select the corrected text manually."; return false }
        notice = "Corrected copy ready. Original unchanged."
        return true
    }

    func copy(_ entry: Entry) {
        let copied = writeClipboard(entry)
        if copied && last?.id == entry.id { recovery = nil }
        notice = copied ? "Copied to the Mac clipboard." : "Copy failed. Select the text to copy it manually."
    }

    // Enumerated fields only. Never concatenate notices, errors, prompt text,
    // clipboard content, dictation history, device names or custom key labels.
    var diagnosticSummary: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "development"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown"
        let system = ProcessInfo.processInfo.operatingSystemVersion
        let model = settings.provider == .local ? (local?.id ?? "unavailable") : settings.provider.apiModel
        let timing = measuredRecognition > 0 ? "\(Int(measuredRecognition.rounded())) ms" : "unmeasured"
        let category = !error.isEmpty ? "error" : recovery != nil ? "review" : "none"
        return [
            "OpenVoiceKey \(version) (\(build))",
            "macOS \(system.majorVersion).\(system.minorVersion).\(system.patchVersion) · arm64",
            "Model \(model) · local recognition \(timing)",
            "Shortcut \(scope.rawValue) · insertion \(insertionAllowed ? "allowed" : "unavailable")",
            "State \(phase.rawValue) · attention \(category)"
        ].joined(separator:"\n")
    }

    func copyDiagnostics(_ preview: String) {
        guard idle, preview == diagnosticSummary else {
            notice = "Status changed. Preview the summary again before copying."
            return
        }
        let item = Entry(text:preview,model:"diagnostics",seconds:0)
        notice = writeClipboard(item) ? "Copied this summary. Nothing was sent." : "Copy failed. Select the summary manually."
    }

    func clearSecondary() {
        secondary = nil
        notice = "Second clipboard cleared."
        onChange?()
    }

    func insertSecondary() {
        guard let secondary, idle, !testing else { return }
        if InsertionTarget.current(allowPaste: false)?.insert(secondary.text, fallback: false, board: .general) == .inserted {
            notice = "Inserted from the second clipboard."
        } else {
            page = .dictate
            error = "Couldn’t verify a writable cursor. Allow Accessibility access or copy the second clipboard manually."
            showWindow?()
        }
    }

    func manageKey(_ value: String?, provider: Provider) {
        guard idle, provider != .local, !testing else { return }
        do {
            if let value { try Secrets.save(value, for: provider) }
            else { try Secrets.remove(provider) }
            hasCloudKey = value != nil
            notice = value == nil ? "Key removed." : "Saved in your Mac’s Keychain."
        } catch { self.error = error.localizedDescription }
    }

    typealias Installer = @Sendable (SpeechModel, Catalog, URL, @escaping @Sendable (Double) -> Void) async throws -> Void
    func download(_ model: SpeechModel, install: @escaping Installer = { model, catalog, folder, report in
        try await Library.install(model, from: catalog, in: folder, progress: report)
    }) {
        guard canDownload, catalog.models.contains(model), !installed(model),
              downloads[model.id] == nil, transferTasks[model.id] == nil else { return }
        // A working model always stays available while the next one downloads.
        if !ready {
            update(\.localID, model.id)
            guard settings.localID == model.id else { return }
        }
        guard let job = downloads.start(model) else { return }
        activateWhenIdle = nil
        notice = ""
        if badgeMessage?.isModel == true { dismissMessage() }
        let manifest = catalog
        transferTasks[model.id] = Task {
            var failure: String?
            do {
                try Task.checkCancellation()
                try await install(model, manifest, store.models) { [weak self] part in
                    Task { @MainActor in self?.updateProgress(part, job: job) }
                }
                try Task.checkCancellation()
                guard installed(model) else { throw Problem("The model file is incomplete.") }
            } catch {
                if !Task.isCancelled {
                    switch (error as? URLError)?.code {
                    case .notConnectedToInternet, .networkConnectionLost:
                        failure = "Connection lost. Check your internet connection."
                    case .timedOut:
                        failure = "No data for 30 seconds. Try again."
                    default:
                        failure = (error as? Problem)?.message ?? "Download interrupted. Check your connection and disk space."
                    }
                }
            }
            let selected = downloads.preferredID == model.id
            downloads.finish(job, error: failure)
            transferTasks[model.id] = nil
            guard !shuttingDown else { return }
            if failure == nil && !Task.isCancelled {
                if settings.provider == .local && selected {
                    activateWhenIdle = model
                    activatePendingModel()
                } else if noLocalModel && idle {
                    // Let the first verified model work during a longer first
                    // install. Keep the user's explicit later request pending.
                    let preferred = downloads.preferredID
                    update(\.localID, model.id)
                    downloads.prefer(preferred)
                }
                notice = "\(model.title) is ready offline."
            } else if selected && noLocalModel, let next = downloads.active.first {
                selectTransfer(next.model)
            }
            if badgeMessage?.isModel == true {
                display(.model(ready ? "Model ready" : unavailableLabel))
            }
            onChange?()
        }
    }

    private func updateProgress(_ part: Double, job: ModelTransfers.Item) {
        let old = downloads[job.id]?.label
        downloads.report(part, for: job)
        if badgeMessage?.isModel == true, job.id == settings.localID,
           let label = downloads[job.id]?.label, label != old {
            badgeMessage = .model(label)
            onChange?()
        }
    }

    func clearDownloadError(_ id: String) { downloads.dismissError(id) }
    func cancelDownload(_ id: String) { transferTasks[id]?.cancel() }
    func cancelTransfers() {
        catalogTask?.cancel()
        for task in transferTasks.values { task.cancel() }
    }

    func remove(_ model: SpeechModel) {
        guard idle, !transfersBusy else { return }
        do {
            try FileManager.default.removeItem(at: store.models.appendingPathComponent(model.filename))
            if model == local { Task { await engine.unload() } }
            notice = "\(model.title) removed."
            onChange?()
        } catch { self.error = "Couldn’t remove the model." }
    }

    func refresh() {
        guard idle, !transfersBusy else { return }
        checkingCatalog = true
        catalogTask = Task {
            defer { checkingCatalog = false; catalogTask = nil; onChange?() }
            do {
                let next = try await Library.refresh(current: catalog)
                try Task.checkCancellation()
                try store.save(next, "catalog.json")
                notice = next.version > catalog.version ? "Model list updated." : "Your model list is current."
                catalog = next
                update(\.checked, Date())
            } catch {
                if !Task.isCancelled { self.error = "Couldn’t refresh the model list. Installed models are still available." }
            }
        }
    }

    private func listenForEscape(_ id: UUID) {
        guard !escapeIsToggle else { return }
        escape.action = { [weak self] in
            guard let self, self.session.token == id else { return }
            self.pressEscape()
        }
        escape.watchEscape(inAppOnly: testing)
    }

    private func pressEscape() {
        guard !idle else { return }
        let now = ContinuousClock.now
        if let deadline = escapeDeadline, now < deadline {
            cancel()
            return
        }
        escapeTimer?.cancel()
        let deadline = now.advanced(by: .seconds(2))
        escapeDeadline = deadline
        escapeTimer = Task { [weak self] in
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            guard let self, self.escapeDeadline == deadline else { return }
            self.clearConfirmation()
            self.onChange?()
        }
        onChange?()
    }

    private func clearConfirmation() {
        escapeTimer?.cancel()
        escapeTimer = nil
        escapeDeadline = nil
    }

    private func releaseEscape() {
        clearConfirmation()
        escape.disable()
        escape.action = nil
    }

    func toggle(fromShortcut: Bool = false) {
        guard !shuttingDown else { return }
        switch phase {
        case .starting: cancel()
        case .listening: stop(fromShortcut: fromShortcut)
        case .decoding: break
        case .idle:
            if fromShortcut && noLocalModel && !tryingShortcut && !capturingKey {
                preview(false)
                display(.model(unavailableLabel))
                return
            }
            let sample = page == .setup && practice == .armed
            guard !capturingKey, !tryingShortcut, page != .shortcutGuide, page != .setup || sample else { return }
            if sample && !canPractice { endPractice(); return }
            if testing && (testInput == nil || settings.provider != .local) { return }
            dismissMessage()
            preview(false)
            refreshAccess()
            guard canRecord else {
                play(.failed)
                beginSetup(requiredSetup ?? .microphone)
                notice = ""
                showWindow?()
                return
            }
            if !sample && settings.setupCompleted != true && setupReady { update(\.setupCompleted, true) }
            guard let id = session.begin() else { return }
            listenForEscape(id)
            if sample {
                practiceTimer?.cancel()
                practiceTimer = nil
                practiceWantsTyping = practiceTyping && canPracticeTyping && fromShortcut
                practice = .recording
            }
            oneTimeNames = !sample && settings.provider == .local ? spelling.consume() : []
            if !sample, settings.cleanup != .faithful {
                oneTimeNames += InsertionTarget.spellingHints(settings: settings, testing: testing)
            } else { oneTimeNames = [] }
            stream = TakeRecognizer(engine: engine, settings: settings, catalog: catalog, directory: store.models,
                                    hint: Spelling.hint(oneTimeNames, settings: settings))
            oneTimeNames = []
            stopped = nil
            measuredRecognition = 0
            play(.down)
            startedWithShortcut = fromShortcut || (!testing && !NSApp.isActive)
            clearDestination()
            notice = ""
            error = ""
            seconds = 0
            onChange?()
            if testing {
                _ = session.transition(id, to: .listening)
                onChange?()
                return
            }
            work = Task {
                do {
                    if settings.provider != .local {
                        _ = try Secrets.read(settings.provider)
                    }
                    guard session.token == id, !Task.isCancelled else { return }
                    try await mic.start(deviceUID: settings.microphoneUID)
                    guard session.token == id else { return }
                    guard session.transition(id, to: .listening) else { mic.stop(); return }
                    start = Date()
                    if settings.provider == .local, let model = local {
                        let path = store.models.appendingPathComponent(model.filename)
                        Task { try? await engine.prepare(model: model, path: path) }
                    }
                    onChange?()
                    watch = Task {
                        while session.token == id && phase == .listening {
                            do { try await Task.sleep(for: .milliseconds(40)) } catch { break }
                            guard session.token == id, phase == .listening else { break }
                            if heldSession == id { shortcut.checkHold() }
                            let (duration, amplitude) = mic.meter
                            // The chip needs fast level samples. The main window only
                            // needs the timer once a second, even when it is hidden.
                            if Int(duration) != Int(seconds) {
                                guard mic.routeValid else {
                                    stop(interrupted: true)
                                    break
                                }
                                seconds = duration
                            }
                            if !sample, let buffer = mic.stream, buffer.pendingSeconds >= 6 {
                                drainWhileSpeaking(buffer, id: id)
                            }
                            onMeter?(time, amplitude)
                            let elapsed = Date().timeIntervalSince(start)
                            if elapsed > duration + 4 {
                                stop(interrupted: true)
                                break
                            }
                            if elapsed >= (sample ? 20 : Double(PCM.maxSeconds)) { stop(automatic: true); break }
                        }
                    }
                } catch { fail(error, id) }
            }
        }
    }

    // One worker per take. Stop waits for the in-flight window before
    // flushing its tail. Cancel invalidates both tasks and the session token.
    private func drainWhileSpeaking(_ buffer: CaptureBuffer, id: UUID) {
        guard drainTask == nil, session.token == id, phase == .listening, let stream else { return }
        drainTask = Task {
            defer { if session.token == id { drainTask = nil } }
            do {
                try await stream.accept(buffer, final: false)
            } catch {
                if !Task.isCancelled { fail(error, id) }
            }
        }
    }

    // Switching while speaking is expected. After Stop, a different app
    // invalidates the destination even if the user subsequently returns.
    func frontApplicationChanged(to pid: pid_t?) {
        if let previousInsertion, previousInsertion.next.pid != pid { remember(nil) }
        guard phase == .decoding, let destinationAtStop, destinationAtStop.pid != pid else { return }
        clearDestination()
    }

    private func clearDestination() {
        destinationAtStop?.invalidate()
        destinationAtStop = nil
    }

    private func stop(fromShortcut: Bool = false, automatic: Bool = false, interrupted: Bool = false) {
        heldSession = nil
        // An explicit Finish overrides a pending discard prompt.
        clearConfirmation()
        watch?.cancel()
        let id = session.token
        let deviceLost = interrupted || (!testing && !mic.routeValid)
        // Never upload an interrupted take, or treat setup practice as a real draft.
        if deviceLost && (settings.provider != .local || practice == .recording) {
            fail(Problem("Microphone disconnected. Nothing was sent."), id)
            return
        }
        guard let buffer = testing ? testInput : mic.stop(), session.transition(id, to: .decoding) else { cancel(); return }
        stopped = Date()
        if !testing { feedback.afterStop(settings.sound) }
        let externalStop = fromShortcut || (!testing && !NSApp.isActive)
        startedWithShortcut = startedWithShortcut || externalStop
        let sample = practice == .recording
        clipboardAtStop = !sample && settings.output.copies ? outputBoard?.changeCount : nil
        // Never guess a new destination when the recording limit expires.
        if !automatic && !deviceLost && startedWithShortcut && settings.output.inserts &&
            (!sample || (practiceWantsTyping && fromShortcut && canPracticeTyping)) {
            if testing {
                if let field = fixtureTarget {
                    destinationAtStop = StopDestination(pid: 101, front: { 101 }, probe: { .ready(field) })
                }
            } else {
                destinationAtStop = StopDestination.current(allowPaste: settings.pasteFallback)
            }
        }
        onChange?()
        #if PERSONAL_BUILD
        let profile = PersonalFeatures.writingStyle(settings, eligible: !testing && !sample && destinationAtStop != nil)
        #else
        let profile = settings.style
        #endif
        let pending = drainTask
        work = Task {
            do {
                await pending?.value
                try Task.checkCancellation()
                guard session.token == id, let stream else { return }
                let start = ProcessInfo.processInfo.systemUptime
                let key = settings.provider == .local ? nil : try Secrets.read(settings.provider)
                try await stream.accept(buffer, final: true, cloudKey: key)
                let (recognition, duration) = try await stream.finish()
                try Task.checkCancellation()
                guard session.token == id else { return }
                self.stream = nil
                measuredRecognition = (ProcessInfo.processInfo.systemUptime - start) * 1000
                let warning: String? = deviceLost ? "Microphone disconnected. Check the partial draft." :
                    (automatic && !sample ? "One-hour limit reached. Check the draft." : nil)
                try await transcribe(recognition, seconds: duration, id, warning: warning, style: profile)
            } catch { fail(error, id) }
        }
    }

    private func transcribe(_ recognition: Recognition, seconds: Double, _ id: UUID, warning: String? = nil, style: WritingStyle? = nil) async throws {
        try Task.checkCancellation()
        guard session.token == id else { return }
        let sample = practice == .recording
        if sample && settings.provider != .local { throw CancellationError() }
        let raw = recognition.text
        var options = settings
        if let style { options.style = style }
        let mode = options.cleanup
        let applyEdit = warning == nil && !sample && mode != .faithful && settings.prompt.wantsEditing && !recognition.needsReview
        // A local alias must never expand before the cloud editor request.
        let protectDictionary = applyEdit && settings.provider != .local
        var result = Words.apply(raw, mode: mode, dictionary: protectDictionary ? "" : settings.lexicon, polished: options.style == .polished)
        guard !result.isEmpty else { throw Problem("No speech detected. Try again closer to the microphone.") }
        var reviewReason = warning ?? (recognition.needsReview ? "Part of the recording needs review." : nil)
        if applyEdit {
            editing = true
            onChange?()
            do {
                if testing { throw Problem("Fixture editor unavailable.") }
                let proposal = try await Editing.run(result, settings: settings)
                let check = Recognition.checked(proposal)
                if !check.needsReview && EditingIntegrity.preserves(result, proposal, dictionary: settings.lexicon) {
                    result = proposal
                } else { reviewReason = "Editing may have changed important details." }
            }
            catch {
                try Task.checkCancellation()
                guard session.token == id else { return }
                reviewReason = "Editing didn’t finish."
            }
            try Task.checkCancellation()
            guard session.token == id else { return }
            editing = false
        }
        if protectDictionary { result = Words.apply(result, mode: .spelling, dictionary: settings.lexicon) }
        let check = Recognition.checked(result)
        if check.needsReview {
            reviewReason = "Repeated text was removed."
            result = check.text
        }
        let reviewRequired = reviewReason != nil
        if sample && reviewRequired { throw Problem("Try the voice test again.") }
        let resolved = await destinationAtStop?.resolve()
        try Task.checkCancellation()
        guard session.token == id else { return }
        // Even a very fast recognizer must leave time for the second Esc.
        // No clipboard, insertion or history writes before this decision.
        while let deadline = escapeDeadline, ContinuousClock.now < deadline {
            try await Task.sleep(until: deadline, clock: .continuous)
            try Task.checkCancellation()
            guard session.token == id else { return }
        }
        releaseEscape()
        if sample {
            completePractice(result, target: destinationAtStop == nil ? nil : resolved, id: id)
            return
        }
        let entry = Entry(text: result, model: modelTitle, seconds: seconds)
        last = entry
        recovery = reviewReason.map { ($0, "Check the draft before copying. Nothing was inserted or copied.") }
        if let alternate = recognition.alternate {
            recovery = ("The two models disagree. Nothing was sent to your text box.", "Second reading of one passage\n“" + alternate + "”")
        }
        if settings.retention > 0 {
            do { history = try store.keep([entry] + history, days: settings.retention) }
            catch { self.error = "Transcript ready, but history couldn’t be saved." }
        }
        if reviewRequired { remember(nil) }
        let delivered = !reviewRequired && deliver(entry, to: destinationAtStop == nil ? nil : resolved)
        clipboardAtStop = nil
        if !testing {
            let missedTarget = startedWithShortcut && settings.output.inserts && !delivered
            let cue: Cue = recovery != nil || !error.isEmpty || missedTarget ? .failed : .complete
            feedback.finish(cue, settings.sound, elapsed: Date().timeIntervalSince(stopped ?? .distantPast))
        }
        clearDestination()
        _ = session.transition(id, to: .idle)
        if !delivered {
            if startedWithShortcut {
                if reviewRequired {
                    if recognition.needsReview { display(.attention) }
                    else if warning != nil && settings.output.inserts { display(.copy) }
                    else { display(.review) }
                }
                else if settings.output == .review { display(.review) }
                else if settings.output.copies && lastCopySucceeded { display(.copied) }
                else if settings.output.copies { display(.attention) }
                else if settings.output.inserts && !insertionAllowed { display(.access) }
                else { display(.copy) }
            } else { page = .dictate }
        }
        onChange?()
    }

    private var lastCopySucceeded = false

    func dismissMessage() {
        messageTimer?.cancel()
        messageTimer = nil
        if badgeMessage != nil { badgeMessage = nil; onChange?() }
    }

    private func display(_ message: BadgeMessage) {
        messageTimer?.cancel()
        badgeMessage = message
        // BadgeDisplay belongs to the nonactivating panel, which does not
        // observe the setup view's published state. Always sync on display.
        onChange?()
        if !movingBadge { scheduleDismissal(message) }
    }

    private func scheduleDismissal(_ message: BadgeMessage) {
        messageTimer = Task { [weak self] in
            let duration = message.isTrial || message.isModel ? 3 : (message == .copied ? 2 : 7)
            do { try await Task.sleep(for: .seconds(duration)) } catch { return }
            self?.dismissMessage()
        }
    }

    func badgeCopy() {
        guard idle, badgeMessage == .copy || badgeMessage == .access, let last else { return }
        copy(last)
        display(recovery == nil ? .copied : .attention)
        onChange?()
    }

    func badgeReview() {
        guard idle, badgeMessage != nil else { return }
        if badgeMessage?.isSample == true {
            dismissMessage()
            showWindow?()
            return
        }
        if badgeMessage?.isModel == true {
            dismissMessage()
            if page == .setup { beginSetup(.model) } else { page = .models }
            showWindow?()
            return
        }
        let setup = badgeMessage == .access
        dismissMessage()
        page = setup ? .setup : .dictate
        showWindow?()
    }

    private func deliver(_ entry: Entry, to target: InsertionTarget? = nil) -> Bool {
        lastCopySucceeded = false
        let previous = previousInsertion
        remember(nil)
        let output = settings.output
        if output == .secondary {
            secondary = entry
            notice = "Saved to the second clipboard."
            return true
        }
        func mayCopy() -> Bool {
            guard output.copies, let change = clipboardAtStop else { return true }
            guard !TemporaryPaste.owns(change, outputBoard?.changeCount ?? -1) else { return true }
            recovery = ("A newer copy is on the clipboard.", "Nothing was inserted. Use Copy when you’re ready.")
            return false
        }
        guard mayCopy() else { return false }
        // Only shape the final payload. History and manual recovery remain
        // standalone. No cursor data is ever passed to a model or prompt.
        let payload = target?.formatted(entry.text, settings: settings, previous: previous) ?? entry.text
        // Accessibility queries may take time. Check ownership again before
        // replacing a persistent copy, and recheck the target at the write.
        guard mayCopy() else { return false }
        let copied = output.copies && writeClipboard(entry, payload: payload)
        lastCopySucceeded = copied
        var outcome = InsertionTarget.Outcome.blocked
        if output.inserts, let target, let board = testing ? testBoard : NSPasteboard.general {
            outcome = target.insert(payload, fallback: settings.pasteFallback && (!output.copies || copied),
                                    board: board, copiedAt: copied ? board.changeCount : nil)
        }
        let inserted = outcome != .blocked
        if inserted && settings.cleanup == .light && !settings.prompt.wantsEditing {
            remember(LastInsertion(point: target?.position, payload: payload))
        }
        if output.copies && !copied {
            recovery = (inserted ? "Text inserted, but copying failed." : "Copying failed.",
                        "Use Copy to try again or select the transcript manually.")
            return false
        }
        if output.inserts && !inserted {
            recovery = (copied ? "Copied to the Mac clipboard." : "Your text is ready to copy.",
                        !insertionAllowed ? "Allow Accessibility in Setup to insert at your cursor." :
                        startedWithShortcut ? "Couldn’t verify insertion. Check the field before pasting." :
                        "Finish with the shortcut while a text field is focused.")
            return false
        }
        if outcome == .pasteSent {
            notice = copied ? "Paste sent. Text copied." : "Paste sent. Check the field before copying again."
            return true
        }
        notice = inserted ? (copied ? "Insertion requested. Text copied." : "Insertion requested at the cursor.") :
            (copied ? "Copied to the Mac clipboard." : "Transcript ready.")
        return inserted || copied
    }

    private func fail(_ error: Error, _ id: UUID) {
        guard session.token == id else { return }
        let sample = practice == .recording
        cancel(silent: true)
        play(.failed)
        self.error = error.localizedDescription
        if sample { display(.sampleFailed) }
        else if startedWithShortcut { display(.failed) } else { page = .dictate }
        onChange?()
    }

    func cancel(silent: Bool = false) {
        if practice.active {
            practice = .off
            practiceTyping = false
            practiceWantsTyping = false
            practiceTimer?.cancel()
            practiceTimer = nil
        }
        heldSession = nil
        remember(nil)
        let announce = !silent && !idle
        releaseEscape()
        feedback.silence()
        oneTimeNames = []
        session.cancel()
        editing = false
        work?.cancel()
        drainTask?.cancel()
        drainTask = nil
        stream = nil
        watch?.cancel()
        mic.stop()
        clipboardAtStop = nil
        clearDestination()
        if announce { play(.cancel) }
        notice = silent ? "" : "Dictation cancelled."
        onChange?()
    }
}

extension Controller {
    // Simulate an existing global combo. This must never register a real key.
    func testMenuCopy(_ invoke: ([Entry], NSPasteboard) throws -> Void) throws {
        guard testing, idle, testBoard == nil else { throw Problem("Requires isolated menu.") }
        let saved = (last, history, notice, settings)
        let board = NSPasteboard.withUniqueName()
        testBoard = board
        defer {
            board.releaseGlobally()
            testBoard = nil
            (last, history, notice, settings) = saved
        }
        settings.retention = 7
        history = (1...6).map { Entry(text: "Take \($0)\n" + String(repeating: "🎵", count: 55), model: "Offline", seconds: 2) }
        last = history[0]
        try invoke(Array(history.prefix(4)), board)
    }

    func testCombinationAndModifier() throws {
        guard testing, idle, shortcut.scope == .off else { throw Problem("Use an isolated session.") }
        let previous = settings
        defer {
            page = .dictate
            settings = previous
            scope = .off
            error = ""
        }
        settings.shortcutEnabled = true
        settings.customShortcut = KeyChord(code: 12, modifiers: 512, label: "⇧ Q")
        settings.useCustomShortcut = true
        scope = .global
        useRightOption()
        guard page == .shortcutGuide, candidateScope == .local, chord == "⇧ Q" else {
            throw Problem("Working shortcut was replaced before verification.")
        }
        shortcut.action?()
        guard tapCount == 0, badgeMessage == .otherKey, idle else { throw Problem("Wrong shortcut counted.") }
        candidateScope = .global
        recordTrial(scope: .global, outside: true)
        guard badgeMessage == .keyOne, !trial.passed else { throw Problem("First tap verification failed.") }
        recordTrial(scope: .global, outside: true)
        guard badgeMessage == .keyPassed, trial.passed, chord == "⇧ Q", idle else {
            throw Problem("Second tap replaced a shortcut without confirmation.")
        }
        page = .setup
        guard candidateScope == .off, !trial.passed, badgeMessage == nil, chord == "⇧ Q" else {
            throw Problem("Failed to leave the test cleanly.")
        }
        print("PASS · simulated working Shift-Q preserved during Right Option test, wrong key ignored, two-tap feedback")
    }

    // Render all guide states using only the ephemeral self-test controller.
    // This never binds keys, contacts a provider or starts an input device.
    func renderFixture(_ state: String) {
        precondition(testing && shortcut.scope == .off)
        releaseEscape()
        session.cancel()
        endPractice()
        dismissMessage()
        editing = false
        testAccess(mic: .authorized, insertion: true)
        settings = Settings()
        sideBalance = nil
        previewing = false
        loginStatus = .notRegistered
        loginDraft = nil
        setupStep = .microphone
        accessRequested = false
        settings.customShortcut = Shortcut.rightOption
        settings.useCustomShortcut = true
        settings.shortcutEnabled = true
        scope = .global
        trial = ShortcutTrial()
        verifiedShortcut = false
        requestedListening = false
        listenerUnavailable = false
        tryingShortcut = false
        downloads = ModelTransfers()
        checkingCatalog = false
        recovery = nil
        notice = ""
        error = ""
        last = nil
        page = .dictate
        let demo = Entry(text: "Keep the second take and bring the drums in one bar later.", model: modelTitle, seconds: 8)
        switch state {
        case "Setup", "Incomplete", "EnableInsertion", "AccessGranted", "AccessIntro":
            testAccess(mic: state == "EnableInsertion" ? .authorized : .notDetermined, insertion: false)
            accessRequested = state == "EnableInsertion"
            if accessRequested || state == "AccessGranted" || state == "AccessIntro" {
                setupStep = .accessibility
                testAccess(mic: .authorized, insertion: state == "AccessGranted")
            }
            scope = .local
            if state != "Incomplete" { page = .setup }
        case "Starting", "Listening", "ConfirmCancel", "Transcribing", "Editing", "CustomListening",
             "CustomConfirmCancel", "CustomTranscribing", "CustomEditing", "CustomStarting", "SidesListening", "SidesTranscribing":
            if state.hasPrefix("Custom") { settings.badge.placement = .custom }
            if state.hasPrefix("Sides") { settings.badge.placement = .sides }
            let id = session.begin()!
            if !state.hasSuffix("Starting") { _ = session.transition(id, to: .listening) }
            if state.hasSuffix("Transcribing") || state.hasSuffix("Editing") { _ = session.transition(id, to: .decoding) }
            if state.hasSuffix("ConfirmCancel") { escapeDeadline = ContinuousClock.now.advanced(by: .seconds(2)) }
            editing = state.hasSuffix("Editing")
            seconds = state == "SidesListening" ? 24 : 8
        case "Review", "Fallback", "Copied", "EditFailed":
            settings.output = .review
            last = demo
            if state == "EditFailed" {
                recovery = ("Editing didn’t finish.", "Review the original transcript. Nothing was inserted or copied.")
            } else if state != "Review" {
                startedWithShortcut = true
                settings.output = state == "Copied" ? .both : .cursor
                let board = NSPasteboard.withUniqueName()
                testBoard = board
                defer { board.releaseGlobally(); testBoard = nil }
                let result = deliver(demo)
                precondition(!result && recovery != nil)
                precondition((board.string(forType: .string) == demo.text) == (state == "Copied"))
            }
        case "ComboSetup", "ComboGuide", "ComboPassed", "ComboWaiting":
            settings.customShortcut = KeyChord(code: 12, modifiers: 512, label: "⇧ Q")
            testAccess(mic: .authorized, insertion: state == "ComboPassed")
            page = state == "ComboSetup" ? .setup : .shortcutGuide
            setupStep = .hotkey
            if state == "ComboWaiting" { settings.output = .review; requestedListening = true }
            if state != "ComboSetup" { candidateScope = state == "ComboPassed" ? .global : .local }
            if state == "ComboPassed" {
                for _ in 0..<2 { trial.record(scope: .global, outside: true) }
            }
        case "Guide", "GuideOff", "GuideWaiting", "GuideRetry", "GuideTest", "GuideSuccess":
            page = .shortcutGuide
            settings.output = .review
            if state == "GuideOff" {
                scope = .off
                settings = Settings()
            } else if ["Guide", "GuideWaiting", "GuideRetry"].contains(state) {
                scope = .local
                requestedListening = state != "Guide"
                listenerUnavailable = state == "GuideRetry"
                testAccess(mic: .notDetermined, insertion: false)
            } else {
                trial.record(scope: .global, outside: true)
                if state == "GuideSuccess" { trial.record(scope: .global, outside: true) }
                verifiedShortcut = trial.passed
            }
        case "Test":
            tryingShortcut = true
            trial.record(scope: .global, outside: false)
            trial.record(scope: .global, outside: false)
        case "History":
            history = [demo, Entry(text: "Confirm the rehearsal for Thursday.", model: modelTitle, seconds: 4)]
            page = .history
        case "SetupConnecting", "SetupTransfer", "SetupVerify", "SetupRetry", "PendingModel", "SetupPair":
            guard let model = catalog.models.last else { return }
            page = state == "PendingModel" ? .dictate : .setup
            setupStep = .model
            settings.localID = model.id
            let job = downloads.start(model)!
            if state == "SetupRetry" {
                downloads.finish(job, error: "Connection lost. Check your internet connection.")
            } else {
                downloads.report(state == "SetupVerify" ? 1 : state == "SetupConnecting" ? 0 : 0.42, for: job)
                if state == "SetupPair", let second = downloads.start(catalog.models[1]) {
                    downloads.report(0.83, for: second)
                    settings.localID = second.id
                }
            }
        case "Models", "Cloud", "Download", "DownloadPair", "DownloadPartial":
            page = .models
            if state == "Cloud" { settings.provider = .openAI }
            if state.hasPrefix("Download"), let job = downloads.start(catalog.models.last!) {
                downloads.report(0.37, for: job)
                if state != "Download", let next = downloads.start(catalog.models[1]) {
                    if state == "DownloadPartial" { downloads.finish(next, error: "Connection lost. Try again.") }
                    else { downloads.report(0.84, for: next) }
                }
            }
        case "Dictionary": page = .dictionary
        case "Prompts", "GooglePrompt", "CloudPrompt":
            page = .prompts
            if state != "Prompts" { settings.provider = state == "GooglePrompt" ? .google : .openAI }
        case "Comparison":
            page = .settings
            preferences = .recording
            settings.badge.placement = .sides
            sideBalance = .low
            previewing = true
        case "CustomIndicator", "SideIndicator", "BottomIndicator":
            page = .settings
            preferences = .recording
            settings.badge.placement = state == "CustomIndicator" ? .custom : state == "SideIndicator" ? .sides : .bottom
        case "LoginSetup":
            loginStatus = .notRegistered
            setupStep = .test
            page = .setup
        case "General", "Typed":
            page = .settings
            preferences = .shortcut
            settings.useNearbyText = state == "Typed"
        case "Shortcut", "Indicator", "Sounds", "Privacy":
            page = .settings
            preferences = PreferencesPage(rawValue: state)!
            if state == "Shortcut" { scope = .local }
        case "MicChoice", "MicMissing", "SetupModel", "TypeOutput", "Hold", "Practice", "Upgrade":
            page = .setup
            if state == "MicChoice" { settings.microphoneUID = "studio" }
            if state == "MicMissing" { settings.microphoneUID = "missing" }
            if state == "SetupModel" { setupStep = .model }
            if state == "TypeOutput" { setupStep = .output; insertionAllowed = false }
            if state == "Hold" { setupStep = .hotkey; settings.activation = .hold }
            if state == "Practice" { setupStep = .test; tryingShortcut = true }
            if state == "Upgrade" { setupStep = .test; settings.setupCompleted = true; settings.setupVersion = "0.11.0" }
        case "KeyPass", "VoiceReady", "VoiceTyping", "VoiceRecording", "VoiceResult", "VoiceCheck", "VoiceRetry":
            page = .setup
            setupStep = .test
            if state == "KeyPass" {
                setTryMode(true)
                recordTrial(scope: .global, outside: true)
                recordTrial(scope: .global, outside: true)
            } else if state == "VoiceReady" || state == "VoiceTyping" {
                practice = .armed
                practiceTyping = state == "VoiceTyping"
                display(.sampleArmed)
            } else if state == "VoiceRecording" {
                practice = .recording
                let token = session.begin()!
                _ = session.transition(token, to: .listening)
                seconds = 4
            } else {
                practice = .result("Let’s meet at the café tomorrow.", state == "VoiceCheck" ? .requested : state == "VoiceRetry" ? .unavailable : .preview)
                display(.sampleReady)
            }
        case "Ready": break
        default: preconditionFailure("Missing render fixture")
        }
    }

    func testAccess(mic: AVAuthorizationStatus, insertion: Bool) {
        precondition(testing && feedback.loaded)
        micAccess = mic
        inputs = mic == .authorized ? InputDevices(devices: [InputDevice(id: "built-in", name: "MacBook Microphone"),
                                                             InputDevice(id: "studio", name: "Studio USB")],
                                                    defaultID: "built-in") : InputDevices()
        insertionAllowed = insertion
    }

    func testRecognition(in folder: URL, checkPill: () async throws -> Void, checkTake: () async throws -> Void,
                         press: (Bool) throws -> Void, tap: () throws -> Void) async throws {
        guard testing else { throw Problem("Use an isolated test session.") }
        let speech = try AVAudioFile(forReading: folder.appendingPathComponent("sample.wav"))
        guard speech.length > 0, speech.length < 320000,
              let buffer = AVAudioPCMBuffer(pcmFormat: speech.processingFormat, frameCapacity: AVAudioFrameCount(speech.length)) else {
            throw Problem("Bad test fixture.")
        }
        try speech.read(into: buffer)
        let stream = CaptureBuffer(rate: speech.processingFormat.sampleRate)
        stream.append(buffer)
        update(\.lexicon, "blue bird => Azure Bird")
        let board = NSPasteboard.withUniqueName()
        testBoard = board
        defer { board.releaseGlobally(); testBoard = nil }
        _ = board.setString("Keep this", forType: .string)
        update(\.output, Destination.secondary)
        testInput = stream
        defer { testInput = nil }
        func esc(repeating: Bool = false) throws {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: 0, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                    isARepeat: repeating && type == .keyDown, keyCode: UInt16(Shortcut.escape.code))
                else { throw Problem("Missing Escape event.") }
                Shortcut.sendFixture(event)
            }
        }
        try tap()
        try await checkTake()
        try esc()
        try esc(repeating: true)
        guard phase == .listening, confirmingCancel else { throw Problem("One Esc or a repeat cancelled.") }
        try await Task.sleep(for: .milliseconds(2100))
        guard phase == .listening, !confirmingCancel else { throw Problem("Esc confirmation failed to expire.") }
        try esc()
        guard phase == .listening, confirmingCancel else { throw Problem("Late Esc was a second press.") }
        try esc()
        guard idle, !confirmingCancel, escape.scope == .off, last == nil else { throw Problem("Double Esc did not discard.") }
        let pending = CaptureBuffer(rate: speech.processingFormat.sampleRate)
        pending.append(buffer)
        testInput = pending
        try tap()
        try tap()
        try esc()
        try await Task.sleep(for: .milliseconds(480))
        guard phase == .decoding, confirmingCancel, last == nil else { throw Problem("Transcription ignored Esc confirmation.") }
        try esc()
        await work?.value
        guard idle, !confirmingCancel, escape.scope == .off, history.isEmpty, last == nil, secondary == nil,
              board.string(forType: .string) == "Keep this" else { throw Problem("Cancelled result leaked.") }
        print("PASS · Esc twice to discard, held key ignored, timeout, processing cancellation and no delivery")
        testInput = stream
        try tap()
        try esc()
        guard phase == .listening else { throw Problem("First Right Option tap did not start the fixture.") }
        try tap()
        guard phase == .decoding, !confirmingCancel else { throw Problem("Second Right Option tap did not stop the fixture.") }
        await work?.value
        guard idle, escape.scope == .off, let last, last.text.contains("Azure Bird"), history == [last], secondary == last,
              try store.load([Entry].self, "history.json") == history else { throw Problem("Transcript mismatch.") }
        guard board.string(forType: .string) == "Keep this" else { throw Problem("Second clipboard replaced first.") }
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 460, height: 90))
        editor.string = "Before  after"
        editor.setSelectedRange(NSRange(location: 7, length: 0))
        var activated = false
        let present = showWindow
        showWindow = { activated = true }
        defer { showWindow = present; fixtureTarget = nil }
        update(\.output, Destination.cursor)
        fixtureTarget = InsertionTarget(matches: { editor.selectedRange() == NSRange(location: 7, length: 0) },
            direct: { _ in .attributeUnsupported }, paste: { editor.readSelection(from: board) })
        func runTake(moved: Bool, visit: Bool = true) async throws {
            let stream = CaptureBuffer(rate: speech.processingFormat.sampleRate)
            stream.append(buffer)
            testInput = stream
            let fieldAtStop = fixtureTarget
            fixtureTarget = nil
            try tap()
            guard phase == .listening else { throw Problem("Fixture start tap skipped. \(phase) \(page) \(scope)") }
            // Visit other apps while listening, then return and stop in the
            // same event turn. A stale activation for the correct PID is safe.
            if visit { for pid: pid_t in [101, 202, 303, 101] { frontApplicationChanged(to: pid) } }
            fixtureTarget = fieldAtStop
            try tap()
            guard phase == .decoding else { throw Problem("Fixture stop tap skipped. \(phase) \(page) \(scope)") }
            frontApplicationChanged(to: 101)
            if moved {
                frontApplicationChanged(to: 202)
                frontApplicationChanged(to: 101)
            }
            await work?.value
        }
        try await runTake(moved: false)
        guard editor.string == "Before " + last.text + " after", !activated, badgeMessage == nil else {
            throw Problem("App entry failed to deliver the synthetic take to NSTextView.")
        }
        try await Task.sleep(for: .milliseconds(500))
        guard board.string(forType: .string) == "Keep this" else { throw Problem("Paste left the wrong clipboard.") }
        let before = editor.string
        testAccess(mic: .authorized, insertion: false)
        try await runTake(moved: true)
        guard !activated, badgeMessage == .access, editor.string == before,
              board.string(forType: .string) == "Keep this" else { throw Problem("Missing access did not offer manual recovery.") }
        badgeCopy()
        guard board.string(forType: .string) == last.text, badgeMessage == .copied else {
            throw Problem("Explicit Copy failed while waiting for access.")
        }
        testAccess(mic: .authorized, insertion: true)
        try await runTake(moved: true)
        guard !activated, editor.string == before, badgeMessage == .copy else {
            throw Problem("Lost focus. Activated \(activated), changed \(editor.string != before), message \(String(describing: badgeMessage)), phase \(phase), error \(error)")
        }
        badgeCopy()
        guard !activated, board.string(forType: .string) == last.text, badgeMessage == .copied else {
            throw Problem("Nonactivating Copy failed.")
        }
        dismissMessage()
        recovery = nil
        print("PASS · switch away and back before Stop, Whisper into last field, later switch blocks paste even after returning")
        update(\.output, Destination.clipboard)
        let another = Entry(text: "Another result", model: "test", seconds: 2)
        guard deliver(another), board.string(forType: .string) == another.text, secondary == last else {
            throw Problem("System output and second clipboard are not independent.")
        }
        update(\.output, Destination.review)
        guard !deliver(last), recovery == nil, board.string(forType: .string) == another.text, secondary == last else {
            throw Problem("Review should leave both clipboards alone.")
        }
        update(\.output, Destination.cursor)
        guard !deliver(last), recovery != nil, board.string(forType: .string) == another.text else {
            throw Problem("Missing cursor should return text for review.")
        }
        recovery = nil
        update(\.output, Destination.both)
        guard !deliver(last), recovery != nil, board.string(forType: .string) == last.text, secondary == last else {
            throw Problem("Insert and copy should keep the copy when insertion is unavailable.")
        }
        recovery = nil
        editor.string = "Before  after"
        editor.setSelectedRange(NSRange(location: 7, length: 0))
        var writes = 0
        fixtureTarget = InsertionTarget(matches: { editor.selectedRange() == NSRange(location: 7, length: 0) },
            direct: { _ in writes += 1; return .success }, paste: { editor.readSelection(from: board) })
        board.clearContents()
        _ = board.setString("Previous", forType: .string)
        try await runTake(moved: false)
        guard idle, writes == 0, !activated, editor.string == "Before " + last.text + " after",
              board.string(forType: .string) == last.text, recovery == nil else {
            throw Problem("Insert and copy used an unreliable direct write or lost the transcript.")
        }
        print("PASS · Right Option through Whisper to Insert and copy with simulated false AX success")
        print("PASS · five output choices with isolated clipboards and a missing insertion target")
        let oldTarget = fixtureTarget
        let selected = NSTextView(frame: editor.frame)
        let highlight = "🙂 old\nsecond line"
        selected.string = "Café " + highlight + " after"
        let range = (selected.string as NSString).range(of: highlight)
        selected.setSelectedRange(range)
        let point = TextPosition(pid: 101, window: "test-window" as NSString,
                                 field: "selected" as NSString, offset: range.location, length: range.length)
        var pastes = 0
        fixtureTarget = InsertionTarget(matches: { selected.selectedRange() == range },
            direct: { _ in writes += 1; return .success }, paste: {
                pastes += 1
                return selected.readSelection(from: board)
            }, position: point, nearby: { preconditionFailure("Read text around selection.") })
        update(\.useNearbyText, true)
        try await runTake(moved: false)
        update(\.useNearbyText, false)
        guard idle, writes == 0, pastes == 1, !activated, selected.string == "Café " + last.text + " after",
              board.string(forType: .string) == last.text, recovery == nil else {
            throw Problem("Highlight was missed, formatted as a continuation or replaced more than once.")
        }
        print("PASS · Right Option through Whisper replaced a multiline emoji selection once with surrounding text intact")
        let joined = NSTextView(frame: editor.frame)
        func joinTarget() -> InsertionTarget {
            let point = TextPosition(pid: 101, window: "test-window" as NSString,
                                     field: "test-field" as NSString, offset: joined.string.utf16.count)
            return InsertionTarget(matches: { joined.selectedRange() == NSRange(location: point.offset, length: 0) },
                                   direct: { _ in .attributeUnsupported }, paste: { joined.readSelection(from: board) },
                                   position: point, nearby: { preconditionFailure("Default accessed draft text.") })
        }
        let fragment = Entry(text: "Please check whether.", model: "Fixture", seconds: 2)
        guard deliver(fragment, to: joinTarget()), joined.string == "Please check whether" else {
            throw Problem("Open fragment was unexpectedly closed.")
        }
        fixtureTarget = joinTarget()
        try await runTake(moved: false, visit: false)
        let continuation = " the" + last.text.dropFirst(3)
        guard last.text.hasPrefix("The "), joined.string == "Please check whether" + continuation,
              board.string(forType: .string) == continuation, self.last?.text == last.text,
              history.first?.text == last.text, recovery == nil else { throw Problem("Continuation lost case or spacing.") }
        let prefix = joined.string
        fixtureTarget = joinTarget()
        try await runTake(moved: false, visit: false)
        guard joined.string == prefix + " " + last.text, !activated, recovery == nil else {
            throw Problem("New sentence was joined as a fragment.")
        }
        fixtureTarget = oldTarget
        print("PASS · consecutive Right Option takes, offline recognition, mid-sentence case, space, new sentence and standalone history")
        let unchanged = board.changeCount
        let originalField = editor.string
        editor.setSelectedRange(NSRange(location:7,length:0))
        update(\.prompt.instructions, "Fixture editing")
        update(\.prompt.edit, true)
        try await runTake(moved: false)
        guard badgeMessage == .review, self.last?.text == last.text, recovery != nil, !editing,
              editor.string == originalField, writes == 0, board.changeCount == unchanged else {
            throw Problem("Failed edit did not preserve the unedited text.")
        }
        update(\.prompt, PromptOptions())
        update(\.output, Destination.cursor)
        let timedOut = CaptureBuffer(rate: speech.processingFormat.sampleRate)
        timedOut.append(buffer)
        testInput = timedOut
        try tap()
        stop(automatic:true)
        await work?.value
        guard badgeMessage == .copy, self.last?.text == last.text, recovery != nil,
              writes == 0, board.changeCount == unchanged, editor.string == originalField else {
            throw Problem("Automatic stop targeted a field.")
        }
        print("PASS · unavailable editor and automatic Stop preserve text for review without insertion")
        // A user copy during recognition must beat automatic clipboard output.
        let later = "User copy while transcribing"
        var failures = [String]()
        for mode in [Destination.both, .clipboard] {
            update(\.output, mode)
            let audio = CaptureBuffer(rate: speech.processingFormat.sampleRate)
            audio.append(buffer)
            testInput = audio
            try tap()
            try tap()
            board.clearContents()
            _ = board.setString(later, forType: .string)
            await work?.value
            if board.string(forType: .string) != later || self.last == nil || recovery == nil {
                failures.append("newer clipboard lost in \(mode.rawValue)")
            }
        }
        update(\.retention, 0)
        update(\.output, Destination.secondary)
        let audio = CaptureBuffer(rate: speech.processingFormat.sampleRate)
        audio.append(buffer)
        testInput = audio
        try tap()
        try tap()
        await work?.value
        let recent = self.last
        prune()
        if recent == nil || self.last != recent || secondary != recent || !history.isEmpty ||
            FileManager.default.fileExists(atPath: store.file("history.json").path) {
            failures.append("History Off maintenance lost in-memory recovery")
        }
        if !failures.isEmpty { throw Problem(failures.joined(separator: ", ")) }
        clear(recent?.id)
        guard secondary == nil, self.last == nil, recovery == nil else { throw Problem("Delete retained secondary text.") }
        update(\.retention, 7)
        try await runTake(moved: false)
        print("PASS · newer copies win during recognition and History Off preserves manual recovery")
        let oldID = self.last?.id
        let beforeHold = board.changeCount
        update(\.activation, Activation.hold)
        let holding = CaptureBuffer(rate: speech.processingFormat.sampleRate)
        holding.append(buffer)
        testInput = holding
        try press(true)
        try press(false)
        try await Task.sleep(for: .milliseconds(225))
        guard idle, self.last?.id == oldID else { throw Problem("Quick tap started Hold.") }
        setTryMode(true)
        try press(true)
        try await Task.sleep(for: .milliseconds(240))
        guard idle, testingHold else { throw Problem("Practice hold started audio or missed the press.") }
        try press(false)
        guard idle, !testingHold, tapCount == 2, self.last?.id == oldID else { throw Problem("Practice release failed.") }
        setTryMode(false)
        try press(true)
        try await Task.sleep(for: .milliseconds(240))
        guard phase == .listening && recordingByHold else { throw Problem("Right Option hold didn’t start.") }
        interruptLocalHold()
        try press(false)
        guard idle, self.last?.id == oldID, board.changeCount == beforeHold else {
            throw Problem("Interrupted hold delivered unexpectedly.")
        }
        testInput = holding
        try press(true)
        try press(true)
        try await Task.sleep(for: .milliseconds(240))
        guard phase == .listening && recordingByHold else { throw Problem("Repeat cancelled a hold.") }
        try press(false)
        try press(false)
        await work?.value
        guard idle, self.last?.id != oldID, self.last?.text == last.text, self.last == secondary,
              board.changeCount == beforeHold else { throw Problem("Hold did not produce exactly one transcript.") }
        update(\.activation, Activation.toggle)
        print("PASS · Right Option Hold through Whisper, short tap, repeat, mic-off practice, interruption and release")
        try await testVoicePractice(buffer: buffer, board: board, tap: tap, press: press)
        if CommandLine.arguments.contains("--check-panel") {
            let savedPosition = settings.badge
            update(\.badge.placement, IndicatorPlacement.custom)
            update(\.output, Destination.both)
            fixtureTarget = nil
            let sample = CaptureBuffer(rate: speech.processingFormat.sampleRate)
            sample.append(buffer)
            testInput = sample
            try tap()
            try await checkPill() // start dragging, then stop without releasing the pointer
            try tap()
            guard phase == .decoding && movingBadge else { throw Problem("Stop interrupted Custom drag.") }
            await work?.value
            guard badgeMessage == .copied, board.string(forType: .string) == self.last?.text else {
                throw Problem("Expected a local take to produce the Copied pill.")
            }
            let copies = board.changeCount
            try await checkPill()
            try await Task.sleep(for: .milliseconds(2240))
            guard badgeMessage == nil, !movingBadge else { throw Problem("Released Copied did not expire.") }
            for message in [BadgeMessage.copy, .review, .access, .attention, .failed] {
                display(message)
                try await checkPill()
                guard badgeMessage == message else { throw Problem("Drag triggered a result action.") }
            }
            guard board.changeCount == copies, !activated else { throw Problem("Dragging delivered a second copy or opened the app.") }
            dismissMessage()
            update(\.badge, savedPosition)
        }
        if CommandLine.arguments.contains("--test-failed-exit") {
            throw Problem("Intentional test failure with Metal loaded.")
        }
        // Pair the independent AX refusal suite with app-level recovery
        // assertions. This one uses only injected targets and the test board.
        update(\.output, Destination.cursor)
        let saved = self.last
        defer { self.last = saved; recovery = nil }
        for offset in 0..<20 {
            for kind in 0..<5 {
                let item = Entry(text:"Recover café " + String(offset), model:"test", seconds:1)
                self.last = item
                var commands = 0
                let unsafe = InsertionTarget(matches: {
                    InsertionTarget.accepts(role:"AXTextArea", subrole:kind == 4 ? "AXSecureTextField" : nil,
                        protected:kind == 3, disabled:kind == 2, editable:true,
                        selection:CFRange(location:offset, length:kind == 1 ? -1 : 0)) && kind != 0
                },direct:{ _ in commands += 1; return .success },paste:{ commands += 1; return true })
                recovery = nil
                let originalChange = board.changeCount
                guard !deliver(item,to:unsafe), self.last == item, recovery != nil, commands == 0,
                      board.changeCount == originalChange else { throw Problem("Unsafe delivery lost recovery.") }
            }
        }
        let summary = diagnosticSummary
        guard !summary.contains("Recover"), !summary.contains("Azure Bird"), !summary.contains("User copy"),
              !summary.contains("/Users/"), !summary.contains(store.root.path) else {
            throw Problem("Diagnostics disclosed private content.")
        }
        copyDiagnostics(summary)
        guard board.string(forType:.string) == summary else { throw Problem("Diagnostic preview did not match copy.") }
        print("PASS · 100 controller refusals retained recovery without writing or signalling success")
        print("PASS · diagnostic allowlist and preview matched private test clipboard")
        await engine.unload()
    }
}

// Only reachable in the isolated --self-test profile. This uses the production
// capture buffer, toggle, offline recognizer, cleanup, delivery and shutdown.
extension Controller {
    private func testVoicePractice(buffer: AVAudioPCMBuffer, board: NSPasteboard, tap: () throws -> Void,
                                   press: (Bool) throws -> Void) async throws {
        guard testing, idle, let expected = last?.text else { throw Problem("Missing practice baseline.") }
        let old = (settings, scope, page, fixtureTarget, last, history, secondary, board.changeCount)
        defer {
            endPractice()
            page = old.2
            scope = old.1
            fixtureTarget = old.3
            settings = old.0
            shortcut.usesHold = hold
        }
        func fresh() {
            let input = CaptureBuffer(rate: buffer.format.sampleRate)
            input.append(buffer)
            testInput = input
        }
        testAccess(mic: .authorized, insertion: true)
        beginSetup(.test)
        settings.output = .both
        settings.provider = .openAI
        armPractice()
        guard practice == .off else { throw Problem("Cloud practice armed.") }
        settings.provider = .local
        settings.prompt.instructions = "Do not call the fixture editor."
        settings.prompt.edit = true
        scope = .global // The actual fixture registration remains local.
        var writes = [String]()
        var eligible = true
        fixtureTarget = InsertionTarget(matches: { eligible }, direct: { text in
            writes.append(text)
            return .success
        }, paste: { false })
        for send in [false, true, true] {
            fresh()
            armPractice()
            guard practice == .armed, !practiceTyping, idle, badgeMessage == .sampleArmed else {
                throw Problem("Practice started without a user gesture.")
            }
            practiceTyping = send
            try tap()
            guard practice == .recording && phase == .listening else { throw Problem("Practice did not start.") }
            try tap()
            await work?.value
            let delivery: PracticeDelivery = !send ? .preview : eligible ? .requested : .unavailable
            guard idle, practice == .result(expected, delivery), badgeMessage == .sampleReady, !practiceTyping,
                  last == old.4, history == old.5, secondary == old.6, board.changeCount == old.7,
                  writes == (send ? [expected] : []) else { throw Problem("Speech practice escaped the selected destination.") }
            if delivery == .requested {
                confirmPracticeTyping(true)
                guard practice == .result(expected, .confirmed) else { throw Problem("Missing typing confirmation.") }
                eligible = false
            }
            try tap()
            guard idle else { throw Problem("A second practice take was armed automatically.") }
        }
        fresh()
        armPractice()
        try tap()
        try tap()
        endPractice()
        await work?.value
        guard practice == .off, idle, writes == [expected], badgeMessage == nil else { throw Problem("Late practice result.") }
        fresh()
        settings.activation = .hold
        shortcut.usesHold = true
        armPractice()
        try press(true)
        try await Task.sleep(for: .milliseconds(235))
        guard practice == .recording, recordingByHold else { throw Problem("Practice hold ignored.") }
        try press(false)
        await work?.value
        guard practice == .result(expected, .preview) else { throw Problem("Practice Hold release failed.") }
        page = .dictate
        guard practice == .off, badgeMessage == nil, idle, last == old.4,
              history == old.5, secondary == old.6, board.changeCount == old.7, writes == [expected] else {
            throw Problem("Practice result was retained or copied.")
        }
        print("PASS · one-shot local practice, Toggle, Hold, optional typing, confirmation, unsafe target, cancellation, no cloud or history")
    }

    // Exercise the same toggle, capture drain and delivery path as the user.
    // Inputs are generated test phrases only. Never activate a microphone.
    func checkLongTake(folder: URL) async throws {
        guard testing, let model = local else { throw Problem("Expected an isolated local fixture.") }
        try store.fm.copyItem(at: folder.appendingPathComponent("Models/" + model.filename),
                              to: store.models.appendingPathComponent(model.filename))
        testAccess(mic: .authorized, insertion: true)
        update(\.retention, 0)
        update(\.output, Destination.both)
        let board = NSPasteboard.withUniqueName()
        testBoard = board
        defer { board.releaseGlobally(); testBoard = nil; testInput = nil; fixtureTarget = nil }
        guard board.setString("unchanged", forType:.string) else { throw Problem("Cannot prime private pasteboard.") }
        var writes = [String]()
        let editor = NSTextView(frame: NSRect(x:0, y:0, width:500, height:160))
        editor.isRichText = false
        fixtureTarget = InsertionTarget(matches: { true }, direct: { _ in
            preconditionFailure("Type and copy should prefer the editor's Paste handler.")
        }, paste: {
            guard editor.readSelection(from: board) else { return false }
            writes.append(editor.string)
            return true
        })
        let capture = CaptureBuffer(rate: 16000)
        testInput = capture
        toggle(fromShortcut:true)
        let id = session.token
        for i in 1...35 {
            let file = try AVAudioFile(forReading:folder.appendingPathComponent("phrases/\(i).wav"))
            guard let pcm = AVAudioPCMBuffer(pcmFormat:file.processingFormat, frameCapacity:96000) else { throw Problem("Invalid input.") }
            try file.read(into:pcm)
            let n = Int(pcm.frameLength)
            pcm.frameLength = 96000
            (pcm.floatChannelData![0]+n).update(repeating:0,count:96000-n)
            capture.append(pcm)
            drainWhileSpeaking(capture,id:id)
            if i < 35 { await drainTask?.value }
            guard phase == .listening, writes.isEmpty, last == nil, board.string(forType:.string) == "unchanged"
                else { throw Problem("Unexpected early Stop or delivery.") }
        }
        guard let stream, await stream.completed >= 7, capture.meter().0 == 210 else { throw Problem("No early decoding.") }
        toggle(fromShortcut:true)
        await work?.value
        guard let entry = last, writes == [entry.text], entry.seconds == 210, idle, recovery == nil,
              board.string(forType:.string) == entry.text, history.isEmpty, !entry.text.isEmpty
              else { throw Problem("Expected one complete 210-second take. duration \(last?.seconds ?? -1), \(writes.count) writes, \(idle), \(recovery?.0 ?? "no review"), \(board.string(forType:.string) == last?.text), history \(history.count), \(error)") }
        print("PASS · 210-second toggle, recognition while speaking, exactly one delivery and no history")
        let unchanged = board.changeCount
        for phrase in ["I think I would choose this. ", "you know, it’s just really, "] {
            testInput = CaptureBuffer(rate:16000)
            toggle(fromShortcut:true)
            let token = session.token
            guard session.transition(token,to:.decoding) else { throw Problem("Cannot simulate a decoder result.") }
            let candidate = Recognition.checked("Keep the opening. " + String(repeating:phrase,count:20) + "Keep the ending.")
            try await transcribe(candidate, seconds:210, token)
            guard idle, writes.count == 1, board.changeCount == unchanged, badgeMessage == .attention,
                  last?.text.contains("Keep the ending.") == true, (last?.text.count ?? 500) < 100,
                  recovery != nil, history.isEmpty else { throw Problem("Suspect output escaped review.") }
        }
        print("PASS · repeated decoder output blocked, distinct prefix and suffix recoverable, real clipboard untouched")
        let saved = last
        let pending = CaptureBuffer(rate:16000)
        let input = try AVAudioFile(forReading:folder.appendingPathComponent("phrases/1.wav"))
        let pcm = AVAudioPCMBuffer(pcmFormat:input.processingFormat,frameCapacity:96000)!
        try input.read(into:pcm)
        for _ in 0..<20 { pending.append(pcm) }
        testInput = pending
        toggle(fromShortcut:true)
        drainWhileSpeaking(pending,id:session.token)
        let active = drainTask
        await Task.yield()
        pressEscape()
        guard confirmingCancel && !idle else { throw Problem("First Escape discarded the take.") }
        pressEscape()
        await active?.value
        guard idle, self.stream == nil, writes.count == 1, last == saved, board.changeCount == unchanged,
              history.isEmpty else { throw Problem("Cancellation leaked a streaming result.") }
        print("PASS · double Escape cancelled in-flight audio with no partial history or delivery")
        for interrupted in [true, false] {
            let input = CaptureBuffer(rate:16000)
            input.append(pcm)
            testInput = input
            toggle(fromShortcut:true)
            stop(automatic: !interrupted, interrupted: interrupted)
            await work?.value
            guard idle, writes.count == 1, board.changeCount == unchanged, last != saved, recovery != nil,
                  recovery?.title.contains(interrupted ? "disconnected" : "limit") == true, history.isEmpty
            else { throw Problem("Unexpected automatic delivery.") }
        }
        print("PASS · device loss and automatic Stop retained a local draft without writing")
        guard let entry = last, !copyCorrection(saved!, heard:"opening", intended:"start", rememberRule:true),
              copyCorrection(entry, heard:entry.text, intended:"Updated test sentence.", rememberRule:true),
              last == entry, writes.count == 1, board.string(forType:.string) == "Updated test sentence.",
              history.isEmpty, settings.lexicon.contains("Updated test sentence.") else { throw Problem("Correction escaped its boundaries.") }
        print("PASS · confirmed correction, stale-copy refusal, unchanged history and original text")
    }

    func qualify(folder: URL) async throws {
        guard testing, let model = local, model.id == "base.en", settings.provider == .local,
              !settings.prompt.wantsEditing, !settings.autoCheck else { throw Problem("Unexpected fixture configuration.") }
        try store.fm.copyItem(at: folder.appendingPathComponent("Models/" + model.filename),
                              to: store.models.appendingPathComponent(model.filename))
        testAccess(mic: .authorized, insertion: true)
        update(\.retention, 0)
        update(\.cleanup, Cleanup.faithful)
        update(\.output, Destination.cursor)
        let board = NSPasteboard.withUniqueName()
        testBoard = board
        defer { board.releaseGlobally(); testBoard = nil; testInput = nil; fixtureTarget = nil }
        _ = board.setString("untouched", forType: .string)
        let rect = NSRect(x: 30, y: 130, width: 600, height: 64)
        let panel = NSPanel(contentRect: rect, styleMask: [.nonactivatingPanel, .titled], backing: .buffered, defer: false)
        panel.title = "OpenVoiceKey · Synthetic speed test"
        panel.level = .floating
        let editor = NSTextView(frame: NSRect(origin: .zero, size: rect.size))
        editor.font = .systemFont(ofSize: 16)
        editor.isRichText = false
        editor.isEditable = false
        panel.contentView = editor
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        var writes = 0
        var insertion = 0.0
        func clock() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }
        fixtureTarget = InsertionTarget(matches: { editor.string.isEmpty }, direct: { text in
            let t = clock()
            editor.textStorage?.replaceCharacters(in: NSRange(location: 0, length: 0), with: text)
            editor.display()
            panel.displayIfNeeded()
            insertion = clock() - t
            writes += 1
            return .success
        }, paste: { false })
        func signal(_ number: Int, pad: Bool) throws -> CaptureBuffer {
            let file = try AVAudioFile(forReading: folder.appendingPathComponent("phrases/\(number).wav"))
            let format = file.processingFormat
            guard format.sampleRate == 16000, format.channelCount == 1, file.length > 0, file.length <= 160000,
                  let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 160000)
            else { throw Problem("Invalid synthetic source.") }
            try file.read(into: pcm)
            let size = Int(pcm.frameLength)
            if pad {
                pcm.frameLength = 160000
                (pcm.floatChannelData![0] + size).update(repeating: 0, count: 160000-size)
            }
            let input = CaptureBuffer(rate: 16000)
            input.append(pcm)
            return input
        }
        func take(_ n: Int, timed: Bool) async throws {
            editor.string = ""
            writes = 0
            let prior = last?.id
            testInput = try signal(max(1, n), pad: timed)
            toggle(fromShortcut: true)
            guard phase == .listening else { throw Problem("Start failed at \(n)") }
            let t = clock()
            toggle(fromShortcut: true)
            await work?.value
            if timed { try await Task.sleep(for: .milliseconds(17)) }
            let duration = clock() - t
            guard idle, let last, prior != last.id, !last.text.isEmpty, editor.string == last.text,
                  writes == 1, recovery == nil, error.isEmpty, escape.scope == .off,
                  !timed || (panel.isVisible && last.seconds == 10) else {
                throw Problem("Cycle \(n) failed. Writes \(writes), phase \(phase.rawValue). \(error)")
            }
            if timed {
                let values: [String: Any] = ["n": n, "raw": last.text, "total": duration,
                                               "recognize": measuredRecognition, "insert": insertion]
                print("TRIAL " + String(decoding: try JSONSerialization.data(withJSONObject: values), as: UTF8.self))
                fflush(stdout)
            }
        }
        for i in 0...50 { try await take(i, timed: true) }
        panel.orderOut(nil)
        let before = last
        for amplitude: Float in [0, 0.0001, 0.0019] {
            let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
            let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 160000)!
            pcm.frameLength = 160000
            pcm.floatChannelData![0].update(repeating: amplitude, count: 160000)
            let silent = CaptureBuffer(rate: 16000)
            silent.append(pcm)
            testInput = silent
            writes = 0
            toggle(fromShortcut: true)
            toggle(fromShortcut: true)
            await work?.value
            guard idle, last == before, !error.isEmpty, writes == 0 else { throw Problem("Silent control emitted text.") }
        }
        print("PASS · 3 ten-second silent and below-threshold controls, no text")
        // Score raw recognition above. Exercise the shipping default over the entire endurance run.
        update(\.cleanup, Cleanup.light)
        print("Natural cleanup active for 500 cycles")
        // Every successful take counts once. Disturbances are extra and
        // must not change the last transcript or emit anything themselves.
        for i in 1...500 {
            if i.isMultiple(of: 5) {
                let saved = last
                writes = 0
                testInput = try signal(1, pad: false)
                toggle(fromShortcut: true)
                switch (i / 5) % 4 {
                case 0: cancel()
                case 1: toggle(fromShortcut: true); cancel(); await work?.value
                case 2: fail(Problem("Fixture device disconnected"), session.token)
                default: cancel(silent: true)
                }
                guard idle, last == saved, writes == 0 else { throw Problem("Interruption leak \(i)") }
            }
            try await take((i - 1) % 50 + 1, timed: false)
            if i.isMultiple(of: 50) {
                await engine.unload()
                try await Task.sleep(for: .milliseconds(120))
                var usage = rusage()
                getrusage(RUSAGE_SELF, &usage)
                var info = mach_task_basic_info()
                var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / 4)
                let status = withUnsafeMutablePointer(to: &info) { ptr in
                    ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                        task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
                    }
                }
                guard status == KERN_SUCCESS else { throw Problem("Missing memory measurement.") }
                print("CYCLES", i, "unloadedRSS", info.resident_size, "peak", usage.ru_maxrss,
                      "cpuSeconds", usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
                fflush(stdout)
            }
        }
        let files = try store.fm.contentsOfDirectory(atPath: store.root.path)
        guard Set(files) == ["Models", "settings.json"], history.isEmpty,
              board.string(forType: .string) == "untouched" else { throw Problem("Unexpected data left in isolated store.") }
        print("PASS · 500 full takes, 100 additional interruptions, 10 unloads, no saved audio or history")
    }
}

extension Controller {
    // Runs against the disposable --self-test profile only. The live network
    // path requires a separate explicit flag and never runs in normal smoke.
    func checkModelTransfer(live: Bool) async throws {
        guard testing, let model = catalog.models.last, !installed(model) else { throw Problem("Expected empty fixture.") }
        testAccess(mic: .authorized, insertion: true)
        update(\.output, Destination.review)
        beginSetup(.model)
        if live { download(model) }
        else {
            download(model) { _, _, _, report in
                report(0.003)
                try await Task.sleep(for: .milliseconds(70))
                report(0.36)
                report(0.19)
                try await Task.sleep(for: .milliseconds(350))
                throw URLError(.timedOut)
            }
        }
        guard downloadingSelection, unavailableLabel == "Connecting…", !canRecord else { throw Problem("Missing initial transfer state.") }
        setupNext(1)
        guard setupStep == .output else { throw Problem("Transfer blocked navigation.") }
        setupNext(-1)
        guard setupStep == .model else { throw Problem("Transfer blocked Back.") }
        setupNext(1)
        setupNext(1)
        setupNext(1)
        guard setupStep == .test, canFinishSetup, !canPractice else { throw Problem("Setup cannot finish during a transfer.") }
        finishSetup()
        guard settings.setupCompleted == true, page == .dictate else { throw Problem("Setup did not persist.") }
        toggle(fromShortcut: true)
        guard idle, badgeMessage?.isModel == true, page == .dictate, last == nil else { throw Problem("Model hotkey did not stay idle.") }
        page = .settings
        let start = ContinuousClock.now
        var prior = 0.0
        var updates = 0
        var nextMark = 0.0
        while let job = downloads[model.id] {
            let progress = job.progress
            if progress < prior { throw Problem("Transfer went backwards.") }
            if prior < progress {
                updates += 1
                if progress >= nextMark {
                    print("Transfer", model.title, job.label, start.duration(to: .now))
                    fflush(stdout)
                    nextMark += 0.1
                }
            }
            prior = progress
            try await Task.sleep(for: .milliseconds(25))
        }
        guard page == .settings, idle, last == nil, updates >= 1 else { throw Problem("Missing background progress.") }
        if live {
            guard ready, local == model, failedModels.isEmpty, updates > 1 else {
                throw Problem(downloads.errors[model.id] ?? "Missing verified model.")
            }
            try model.verify(store.models.appendingPathComponent(model.filename))
            print("PASS · live download, byte count and SHA-256", model.title, model.bytes, updates, "updates", start.duration(to: .now))
            return
        }
        guard prior == 0.36, failedModels == [model], !canRecord, unavailableLabel == "Download failed" else {
            throw Problem("Missing timeout or retry state.")
        }
        download(model) { _, _, _, _ in try await Task.sleep(for: .seconds(30)) }
        cancelDownload(model.id)
        await transferTasks[model.id]?.value
        guard !transfersBusy, !ready, failedModels.isEmpty, downloads.errors.isEmpty else { throw Problem("Bad cancellation state.") }
        print("PASS · navigable Setup, inactive microphone, shortcut status, timeout, retry and cancellation")
        let items = ["first", "second", "third"].map {
            SpeechModel(id: $0, title: $0, detail:"test", bytes: 3,
                        sha256: "039058c6f2c0cb492c533b0a4d14ef77cc0f78abccced5287d84a1a2011cfb81")
        }
        catalog = Catalog(version: 1, revision: catalog.revision, models: items)
        let install: Installer = { item, _, directory, report in
            let file = directory.appendingPathComponent(item.filename)
            try Data([1,2,3]).write(to: file)
            try item.verify(file)
            report(1)
        }
        try await install(items[0], catalog, store.models) { _ in }
        chooseInstalled(items[0])
        download(items[1], install: install)
        guard ready, local == items[0], pendingDownload == items[1] else { throw Problem("Previous model unavailable.") }
        chooseInstalled(items[0])
        await transferTasks[items[1].id]?.value
        guard ready, local == items[0], installed(items[1]) else { throw Problem("Ignored manual model choice.") }
        download(items[2], install: install)
        guard session.begin() != nil else { throw Problem("Could not start synthetic session.") }
        await transferTasks[items[2].id]?.value
        guard local == items[0], activateWhenIdle == items[2] else { throw Problem("Changed model during dictation.") }
        session.cancel()
        await Task.yield()
        activatePendingModel()
        guard ready, local == items[2] else { throw Problem("Did not switch model after dictation.") }
        print("PASS · previous model usable, manual choice preserved, automatic switch after active take")
        let held: Installer = { _, _, _, report in
            report(0.25)
            try await Task.sleep(for: .seconds(30))
        }
        let remaining = ["large", "tiny", "third-slot", "retry", "late", "fast", "warm", "first-ready", "slow", "quit"].map {
            SpeechModel(id: $0, title: $0, detail: "test", bytes: items[0].bytes, sha256: items[0].sha256)
        }
        catalog = Catalog(version: 1, revision: catalog.revision, models: items + remaining)
        download(remaining[0], install: held)
        download(remaining[1], install: install)
        download(remaining[1], install: held)
        download(remaining[2], install: install)
        guard !canDownload, downloads.active.count == 2, transferTasks.count == 2, local == items[2],
              downloads[remaining[2].id] == nil else { throw Problem("Third transfer or duplicate admitted.") }
        await transferTasks[remaining[1].id]?.value
        guard installed(remaining[1]), !installed(remaining[2]), downloads.active.count == 1,
              local == remaining[1], downloads[remaining[0].id] != nil, canDownload else {
            throw Problem("Fast second model did not become available.")
        }
        selectTransfer(remaining[0])
        guard pendingDownload == remaining[0], local == remaining[1] else { throw Problem("Cannot prefer remaining download.") }
        download(remaining[3]) { _,_,_,_ in throw URLError(.notConnectedToInternet) }
        await transferTasks[remaining[3].id]?.value
        guard failedModels == [remaining[3]], downloads.active.count == 1 else { throw Problem("Failure took out its peer.") }
        download(remaining[3], install: install)
        chooseInstalled(remaining[1])
        cancelDownload(remaining[0].id)
        for task in Array(transferTasks.values) { await task.value }
        guard failedModels.isEmpty, local == remaining[1], installed(remaining[3]), !installed(remaining[0]),
              !transfersBusy else { throw Problem("Retry, cancel or manual choice crossed jobs.") }

        let (gate, release) = AsyncStream<Void>.makeStream()
        download(remaining[4]) { item, manifest, folder, report in
            for await _ in gate { break }
            try await install(item, manifest, folder, report)
        }
        download(remaining[5], install: install)
        await transferTasks[remaining[5].id]?.value
        guard local == remaining[5] else { throw Problem("Latest download was not selected.") }
        release.finish()
        await transferTasks[remaining[4].id]?.value
        guard local == remaining[5], installed(remaining[4]) else { throw Problem("Late completion changed the model.") }
        print("PASS · two transfer limit, duplicate refusal, early use, peer failure, cancel, retry and late completion")

        download(remaining[2], install: install)
        update(\.provider, Provider.google)
        await transferTasks[remaining[2].id]?.value
        guard settings.provider == .google, pendingDownload == nil, installed(remaining[2]) else {
            throw Problem("Completion overrode a provider change.")
        }
        update(\.provider, Provider.local)
        guard local == remaining[5] else { throw Problem("Local model changed while using another provider.") }
        print("PASS · remaining download can be preferred and late completion respects provider choice")

        // With no usable model, make the first verified result usable while
        // preserving the desired model. No access to a live profile or network.
        update(\.localID, remaining[7].id)
        let (wait, open) = AsyncStream<Void>.makeStream()
        download(remaining[7], install: install)
        download(remaining[8]) { item, manifest, folder, report in
            for await _ in wait { break }
            try await install(item, manifest, folder, report)
        }
        await transferTasks[remaining[7].id]?.value
        guard ready, local == remaining[7], pendingDownload == remaining[8] else { throw Problem("First install blocked behind peer.") }
        guard session.begin() != nil else { throw Problem("Could not start with first installed model.") }
        open.finish()
        await transferTasks[remaining[8].id]?.value
        guard local == remaining[7], activateWhenIdle == remaining[8] else { throw Problem("Switched during first take.") }
        session.cancel()
        activatePendingModel()
        guard local == remaining[8] else { throw Problem("Missed preferred model after first take.") }
        download(remaining[6], install: held)
        download(remaining[9], install: held)
        await shutdown()
        guard !transfersBusy, transferTasks.isEmpty, downloads.errors.isEmpty else { throw Problem("Quit left downloads active.") }
        print("PASS · first verified model usable during peer transfer, no mid-take change, quit drains both")
    }

    func checkLivePair() async throws {
        guard testing, let tiny = catalog.models.first(where: { $0.id == "tiny" }),
              let turbo = catalog.models.first(where: { $0.id == "large-v3-turbo-q5_0" }),
              !installed(tiny), !installed(turbo) else { throw Problem("Expected empty test directory.") }
        let begin = ContinuousClock.now
        download(turbo)
        download(tiny)
        guard transferTasks.count == 2 else { throw Problem("Expected concurrent installs.") }
        var overlap = false
        var reported = 0
        while let small = downloads[tiny.id] {
            if let large = downloads[turbo.id], large.progress > 0, small.progress > 0, small.progress < 1 {
                overlap = true
                let mark = Int(small.progress * 10)
                if mark > reported {
                    reported = mark
                    print("Tiny", small.label, "Turbo", large.label, begin.duration(to: .now))
                    fflush(stdout)
                }
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard overlap, ready, local == tiny, installed(tiny), downloads[turbo.id] != nil else {
            throw Problem("No verified overlapping transfer. " + (downloads.errors[tiny.id] ?? downloads.errors[turbo.id] ?? ""))
        }
        try tiny.verify(store.models.appendingPathComponent(tiny.filename))
        cancelDownload(turbo.id)
        await transferTasks[turbo.id]?.value
        let files = try store.fm.contentsOfDirectory(atPath: store.models.path)
        guard !transfersBusy, ready, files == [tiny.filename], failedModels.isEmpty else { throw Problem("Cancellation left a partial.") }
        print("PASS · live Turbo and Tiny overlapped. Tiny verified", tiny.bytes, "bytes, Turbo cancelled independently, no partials", begin.duration(to: .now))
    }
}

extension TakeRecognizer {
    // Audio conversion is actor-isolated, never on the audio callback or UI.
    func accept(_ buffer: CaptureBuffer, final: Bool, cloudKey: String? = nil) async throws {
        try Task.checkCancellation()
        try await consume(buffer.drain(), final: final, cloudKey: cloudKey)
    }
}
