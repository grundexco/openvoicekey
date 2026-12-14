import SwiftUI
import AppKit
import AVFoundation

private struct OVKCard: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    let inset: CGFloat
    func body(content: Content) -> some View {
        let theme = OVKTheme(scheme: scheme)
        let shape = RoundedRectangle(cornerRadius: OVKTheme.radius, style: .continuous)
        return content.padding(inset).frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.panel, in: shape)
            .overlay(shape.strokeBorder(contrast == .increased ? theme.secondary : theme.rule))
    }
}

private extension View {
    func card(_ padding: CGFloat = OVKTheme.inset) -> some View {
        modifier(OVKCard(inset: padding))
    }
}

final class BundleIconView: NSImageView, NSDraggingSource {
    override var intrinsicContentSize: NSSize { NSSize(width: 54, height: 54) }

    override func mouseDown(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: InputMonitoring.appItem())
        item.setDraggingFrame(bounds, contents: image)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        [.copy, .link]
    }
}

private struct ApplicationReference: NSViewRepresentable {
    func makeNSView(context: Context) -> NSImageView {
        let image = BundleIconView()
        let icon = NSApp.applicationIconImage?.copy() as? NSImage
        icon?.size = image.intrinsicContentSize
        image.image = icon
        image.imageScaling = .scaleProportionallyUpOrDown
        image.isEditable = false
        image.setAccessibilityLabel("Drag OpenVoiceKey into System Settings")
        return image
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSImageView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: nsView.intrinsicContentSize)
    }
    func updateNSView(_ nsView: NSImageView, context: Context) {}
}

struct MainView: View {
    @ObservedObject var app: Controller
    @Environment(\.colorScheme) private var scheme
    @State private var deletingAll = false
    @State private var diagnosticPreview: String?
    @State private var deletingModel: SpeechModel?
    @State private var search = ""
    @State private var sample = "Um, I need three things speed accuracy and privacy"
    @State private var key = ""
    @State private var recordingKey = false
    @State private var previewCue: Cue?
    @State private var cueReset: Task<Void, Never>?
    private var hasAccess: Bool { app.insertionAllowed }
    private var needsInsertion: Bool { !hasAccess && app.settings.output.inserts }
    private var theme: OVKTheme { OVKTheme(scheme: scheme) }
    private var stroke: Color { theme.rule }
    private var accent: Color { theme.accent }
    private var surface: Color { theme.panel }
    private var primaryButton: Color { OVKTheme.prominent }
    private var providerText: String {
        app.settings.provider == .local ? app.modelTitle : app.settings.provider.rawValue + " cloud"
    }

    var body: some View {
        HStack(spacing: 0) {
            navigation
            Divider()
            VStack(spacing: 0) {
                header
                if !app.error.isEmpty {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(theme.danger)
                        Text(app.error).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button { app.error = "" } label: { Image(systemName: "xmark") }.buttonStyle(.plain).help("Dismiss")
                    }.padding(12).background(theme.danger.opacity(0.10))
                }
                if app.page == .settings { settingsSections }
                if app.page == .dictate {
                    workspace
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            switch app.page {
                            case .history: history
                            case .setup: setup
                            case .shortcutGuide: shortcutGuide
                            case .models: models
                            case .prompts: prompts
                            case .dictionary: dictionary
                            case .settings: settings
                            case .dictate: EmptyView()
                            }
                        }.disabled(!app.idle && app.page != .history)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 28).padding(.top, 4).padding(.bottom, 22)
                    }.id(app.page.rawValue + app.preferences.rawValue)
                }
                if !app.notice.isEmpty {
                    Divider()
                    HStack {
                        Text(app.notice).font(.callout).foregroundStyle(theme.secondary).lineLimit(2)
                        Spacer()
                        Button { app.notice = "" } label: { Image(systemName: "xmark") }.buttonStyle(.plain).help("Dismiss")
                    }.padding(.horizontal, 24).padding(.vertical, 9)
                }
            }
        }.frame(minWidth: 804, minHeight: 592)
        .background(theme.canvas)
        .foregroundStyle(theme.ink)
        .onChange(of: app.page) { _, next in
            key = ""
            if next != .settings { app.preview(false) }
            if next != .dictate && next != .setup { app.notice = "" }
            if next == .setup { app.refreshAccess() }
            if next != .dictionary { app.spelling.leaveDictionary() }
        }
        .onChange(of: app.preferences) { _, next in
            if next != .recording { app.preview(false) }
            if next != .shortcut && app.tryingShortcut { app.setTryMode(false) }
            if next != .privacy { diagnosticPreview = nil }
        }
        .sheet(isPresented: $recordingKey) { Recorder(app: app) }
        .onChange(of: app.settings.provider) { _, _ in key = ""; app.notice = "" }
        .alert("Delete all saved transcripts?", isPresented: $deletingAll) {
            Button("Delete all", role: .destructive) { app.clear() }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Remove this model from your Mac?", isPresented: Binding(get: { deletingModel != nil }, set: { if !$0 { deletingModel = nil } }), presenting: deletingModel) { model in
            Button("Remove", role: .destructive) { app.remove(model) }
            Button("Cancel", role: .cancel) {}
        } message: { model in Text("You can download \(model.title) again from Models.") }
    }

    private var navigation: some View {
        VStack(alignment: .leading, spacing: 4) {
            category(.dictate)
            category(.history)
            category(.dictionary)
            category(.models)
            Spacer(minLength: 12)
            if !app.setupReady || app.page == .setup || app.page == .shortcutGuide {
                category(.setup)
            }
            category(.settings)
        }.padding(.horizontal, 12).padding(.vertical, 18).frame(width: 164)
            .background(theme.rail)
    }

    private var settingsSections: some View {
        Picker("Settings section", selection: $app.preferences) {
            ForEach(PreferencesPage.allCases, id: \.self) { group in
                Text(group == .shortcut ? "General" : group.rawValue).tag(group)
            }
        }
        .labelsHidden().pickerStyle(.segmented).controlSize(.large)
        .padding(.horizontal, 28).padding(.bottom, 18)
        .disabled(!app.idle)
    }

    private var title: String {
        if app.page == .shortcutGuide { return "Shortcut setup" }
        if app.page == .setup { return "Set up dictation" }
        return app.page.rawValue
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: 24, weight: .semibold)).foregroundStyle(theme.ink)
            Spacer()
            if !app.idle && app.page != .dictate {
                Button("Cancel") { app.cancel() }
                if app.phase == .listening {
                    Button("Stop dictation") { app.toggle() }
                        .buttonStyle(.borderedProminent).tint(primaryButton)
                }
            } else if app.tryingShortcut && app.page != .dictate && app.page != .setup &&
                        !(app.page == .settings && app.preferences == .shortcut) {
                Button("End shortcut test") { app.setTryMode(false) }
            } else if app.page == .settings && app.setupReady {
                Button { app.page = .setup } label: { Label("Setup", systemImage: "checklist") }
            } else if app.page == .dictate {
                if app.idle {
                    Button { app.update(\.sound.enabled, !app.settings.sound.enabled) } label: {
                        Image(systemName: app.settings.sound.enabled ? "speaker.wave.2" : "speaker.slash")
                            .frame(width: 28, height: 28).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(theme.secondary)
                        .help(app.settings.sound.enabled ? "Mute dictation sounds" : "Enable dictation sounds")
                        .accessibilityLabel(app.settings.sound.enabled ? "Mute dictation sounds" : "Enable dictation sounds")
                }
                Button { app.page = .models } label: {
                    HStack(spacing: 7) {
                        Image(systemName: app.settings.provider == .local ? "laptopcomputer" : "cloud")
                        Text(app.settings.provider == .local ? "On device · " + providerText.replacingOccurrences(of: " • ", with: " ") : providerText)
                            .lineLimit(2).multilineTextAlignment(.leading)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .medium))
                    }.font(.callout.weight(.medium)).foregroundStyle(theme.ink)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(theme.panel, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.rule))
                }.buttonStyle(.plain).help("Choose a model").disabled(!app.idle)
            } else if app.page == .shortcutGuide {
                Button("Back to Setup") { app.page = .setup }
                    .keyboardShortcut(.cancelAction)
            } else if app.page == .setup {
                Button { app.refreshAccess(); app.refreshShortcut() } label: {
                    Label("Check again", systemImage: "arrow.clockwise")
                }.buttonStyle(.plain).foregroundStyle(theme.secondary).disabled(!app.idle)
            } else if app.page == .history && !app.history.isEmpty {
                Button("Clear history…", role: .destructive) { deletingAll = true }.disabled(!app.idle)
            } else if app.page == .prompts {
                Button { app.page = .models } label: { Label("Models", systemImage: "chevron.left") }
            } else if app.page == .models && app.settings.provider == .local {
                Button(app.busyID == "catalog" ? "Checking…" : "Check for updates") { app.refresh() }
                    .disabled(app.busyID != nil || !app.idle)
            }
        }.padding(.horizontal, 28).frame(height: 76)
    }

    private func row<Actions: View>(_ icon: String, _ name: String, _ detail: String,
                                    done: Bool, @ViewBuilder actions: () -> Actions) -> some View {
        HStack(spacing: 14) {
            Image(systemName: done ? "checkmark.circle.fill" : icon).font(.system(size: 17, weight: .medium))
                .foregroundStyle(done ? accent : theme.secondary)
                .frame(width: 34, height: 34)
                .background((done ? accent : Color.primary).opacity(done ? 0.11 : 0.055), in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.system(size: 14, weight: .semibold))
                Text(detail).font(.callout).foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 1)
            actions().fixedSize()
        }.frame(minHeight: 48)
    }

    private var microphoneHelp: String {
        switch app.micAccess {
        case .authorized: return "Allowed"
        case .denied: return "Enable OpenVoiceKey in Privacy & Security → Microphone."
        case .restricted: return "Microphone access is restricted on this Mac."
        default: return "Required for dictation"
        }
    }

    private var insertionHelp: String {
        if !hasAccess { return "Allow Accessibility to write into supported text fields. You can also review and copy here." }
        if !app.settings.output.inserts { return "Accessibility allowed. Current output · " + app.settings.output.rawValue }
        if app.scope != .global { return "Accessibility allowed. Enable the shortcut in other apps to insert text." }
        if app.tryingShortcut {
            if let found = app.cursorTest {
                return found ? "Writable cursor found. No text was inserted." : "Couldn’t verify that field. Try a blank TextEdit document."
            }
            return "Tap the shortcut in an empty text field in another app to check its cursor. No text will be inserted."
        }
        return "Accessibility allowed"
    }

    private var shortcutHelp: String {
        if app.tryingShortcut {
            if app.scope == .global {
                if app.trial.passed { return "Both taps worked in another app. End the test to dictate." }
                return "\(app.trial.external) of 2 taps in another app. Switch to Finder to test. Mic off."
            }
            return "\(app.tapCount) taps in this window. Microphone off."
        }
        if app.scope == .local && needsInsertion { return "This window only. We’ll retry after you allow Accessibility." }
        if app.scope == .local { return "This window only. Let macOS recognize taps in other apps." }
        if app.scope == .off { return app.holdingModifier ? "Set up this key to work in other apps." : "Enable this shortcut or set up a single key." }
        return app.verifiedShortcut ? "Verified in another app." : "All apps. Test two taps in another app with the microphone off."
    }

    private var shortcutGuide: some View {
        let live = app.guideScope == .global
        let retry = app.guideScope == .local && app.listenerUnavailable
        let waiting = !live && !retry && app.requestedListening && !needsInsertion
        let passed = live && app.trial.passed
        return VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Image(systemName: "mic.slash").foregroundStyle(accent)
                Text("Microphone off during setup").font(.callout.weight(.medium))
                Spacer()
                Text(app.guideScope.rawValue).font(.callout).foregroundStyle(theme.secondary)
            }
            VStack(alignment: .leading, spacing: 15) {
                HStack(spacing: 14) {
                    Image(systemName: passed ? "checkmark.circle.fill" : "keyboard")
                        .font(.system(size: 21)).foregroundStyle(accent)
                        .frame(width: 44, height: 44).background(theme.selected, in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(passed ? "\(app.guideKey) works in other apps" :
                             live ? "Test \(app.guideKey)" :
                             retry ? "Reconnect the shortcut" :
                             needsInsertion ? "Allow typing in other apps" :
                             waiting ? "Turn on OpenVoiceKey" : "Use \(app.guideKey) in other apps")
                            .font(.system(size: 19, weight: .semibold))
                        Text(live ? "This test won’t record or insert text." :
                             needsInsertion && !retry ? "System Settings → Privacy & Security → Accessibility" :
                             "System Settings → Privacy & Security → Input Monitoring")
                            .font(.callout).foregroundStyle(theme.secondary)
                    }
                }
                Divider()
                if app.requiresKeyChange && app.scope == .global {
                    Text("\(app.chord) stays selected until you finish this test. Exit setup to keep using it.")
                        .font(.callout).foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if live {
                    if passed {
                        Text("Both taps came through. Finish setup to use the key for dictation.")
                    } else {
                        Text(app.trial.external == 1 ? "One tap received. Tap \(app.guideKey) once more in another app." :
                            "Switch to Finder and tap \(app.guideKey) twice. Then come back here.")
                        if app.tapCount > app.trial.external {
                            Text("Taps in this window work. Switch to another app to finish the test.")
                                .foregroundStyle(theme.secondary).font(.callout)
                        }
                    }
                    HStack(spacing: 8) {
                        ForEach(0..<2) { index in
                            Image(systemName: index < app.trial.external ? "checkmark.circle.fill" : "circle")
                                .font(.title3).foregroundStyle(index < app.trial.external ? accent : theme.secondary)
                                .accessibilityHidden(true)
                        }
                        Text("\(min(app.trial.external, 2)) of 2 taps in another app").font(.callout)
                        Spacer()
                        if passed {
                            Button(app.requiresKeyChange ? "Use " + app.guideKey : "Finish") {
                                app.finishShortcutGuide()
                            }.buttonStyle(.borderedProminent).tint(primaryButton)
                        }
                    }
                } else if retry {
                    Text("macOS reports access, but the shortcut didn’t connect. Try again or quit and reopen OpenVoiceKey.")
                    Button("Try again") { app.checkListener() }
                        .buttonStyle(.borderedProminent).tint(primaryButton)
                } else if needsInsertion {
                    Text("Accessibility lets OpenVoiceKey type into your text field. We’ll also check whether it can detect \(app.guideKey).")
                    Button("Set up Accessibility…") { app.requestInsertion() }
                        .buttonStyle(.borderedProminent).tint(primaryButton).controlSize(.large)
                } else if waiting {
                    Text("This copy still has no listening access. If the switch is already on, follow the steps below.")
                    HStack {
                        Button("Open Input Monitoring") { app.openInputSettings() }
                            .buttonStyle(.borderedProminent).tint(primaryButton).controlSize(.large)
                        Button("Check again") { app.checkListener() }
                    }
                } else {
                    Text("Allow Input Monitoring so OpenVoiceKey can detect the shortcut while another app is active. OpenVoiceKey doesn’t save what you type.")
                    Button("Allow in other apps…") {
                        app.allowModifier()
                    }.buttonStyle(.borderedProminent).tint(primaryButton).controlSize(.large)
                }
            }.card(20)
            if waiting {
                HStack(spacing: 14) {
                    ApplicationReference().frame(width: 56, height: 56)
                        .help("Drag OpenVoiceKey to Input Monitoring")
                        .accessibilityLabel("OpenVoiceKey app. Drag to Input Monitoring or use Show in Finder.")
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Already on, or missing?").font(.headline)
                        Text("Remove the old OpenVoiceKey entry with − if needed. Drag this icon into Input Monitoring, enable it and choose Quit & Reopen if asked.")
                            .font(.callout).foregroundStyle(theme.secondary)
                    }
                    Spacer(minLength: 0)
                    Button("Show in Finder") { app.revealApplication() }
                }.card()
            }
            if !live {
                Button("Choose a different shortcut") { app.preferences = .shortcut; app.page = .settings }
                    .buttonStyle(.plain).foregroundStyle(accent)
            }
        }.fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var setup: some View {
        if needsInsertion {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    ApplicationReference().frame(width: 54, height: 54)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Insert at your cursor").font(.headline)
                        Text("Allow Accessibility to type in other apps and use Right Option.")
                            .font(.callout).foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack {
                    Button(app.accessRequested ? "Open Accessibility" : "Allow Accessibility…") { app.requestInsertion() }
                        .buttonStyle(.borderedProminent).tint(primaryButton).controlSize(.large)
                    if app.accessRequested {
                        Button("Show in Finder") { app.revealApplication() }
                    }
                    Spacer()
                    Button("Output options") { app.preferences = .shortcut; app.page = .settings }
                        .buttonStyle(.plain).foregroundStyle(accent)
                }
                if app.accessRequested {
                    Text("Already on? Remove the old OpenVoiceKey entry with −. Drag the icon above into Accessibility and turn it on. Choose Quit & Reopen if asked.")
                        .font(.callout).foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }.card()
        }
        VStack(spacing: 12) {
            row("mic", "Microphone", microphoneHelp, done: app.micAccess == .authorized) {
                if app.micAccess != .authorized && app.micAccess != .restricted {
                    Button(app.requestingMic ? "Waiting…" : (app.micAccess == .denied ? "Open Settings" : "Allow microphone")) {
                        app.requestMicrophone()
                    }.buttonStyle(.borderedProminent).tint(primaryButton).disabled(app.requestingMic)
                }
            }
            Divider()
            row("waveform", app.ready ? providerText : "Speech model",
                app.settings.provider != .local ? (app.hasCloudKey ? "Your audio goes to " + app.settings.provider.rawValue + " for transcription." : "Save your provider’s API key in Models.") :
                (app.ready ? "On this Mac" : "Download a free model or connect your own API key."),
                done: app.ready) {
                if !app.ready, app.settings.provider == .local, let model = app.local {
                    Button(app.busyID == model.id ? "Downloading \(Int(app.progress * 100))%" : "Get \(model.title) · \(model.size)") {
                        app.download(model)
                    }.disabled(app.busyID != nil)
                } else {
                    Button("Models") { app.page = .models }
                }
            }
        }.card()
        VStack(spacing: 12) {
            row("keyboard", app.chord, shortcutHelp, done: app.scope == .global && app.verifiedShortcut) {
                if app.scope == .off {
                    if !app.holdingModifier { Button("Enable") { app.enableShortcut() } }
                    Button("Set up " + app.guideKey + "…") { app.showShortcutGuide() }
                    Button("Change") { app.preferences = .shortcut; app.page = .settings }
                } else {
                    if app.scope == .local && !app.tryingShortcut && !needsInsertion {
                        Button("Allow in other apps…") { app.allowModifier() }
                            .buttonStyle(.borderedProminent).tint(primaryButton)
                    }
                    if app.scope == .local && !app.tryingShortcut && needsInsertion {
                        Button("Change key") { app.preferences = .shortcut; app.page = .settings }
                    }
                    if !app.holdingModifier && !app.tryingShortcut {
                        Button("Try Right Option…") { app.showShortcutGuide() }
                    }
                    Button(app.tryingShortcut ? "End test" : "Test key") { app.setTryMode(!app.tryingShortcut) }
                }
            }
            if !needsInsertion {
                Divider()
                row("text.cursor", "Insert at cursor", insertionHelp,
                    done: hasAccess && app.settings.output.inserts && app.scope == .global && app.cursorTest != false) {
                    if !app.settings.output.inserts {
                        Button("Use cursor") { app.update(\.output, Destination.cursor) }
                    }
                }
            }
        }.card()
        Divider()
        HStack {
            Text(app.setupReady ? (app.settings.output.inserts ? "Ready to insert at the cursor." : "Ready · " + app.settings.output.rawValue) :
                 "Finish later in Settings.").foregroundStyle(theme.secondary)
            Spacer()
            Button(app.setupReady ? "Go to Dictate" : "Explore app") { app.finishSetup() }
                .buttonStyle(.borderedProminent).controlSize(.large).tint(primaryButton)
        }
    }

    private var workspace: some View {
        VStack(spacing: 16) {
            if app.scope == .local && !needsInsertion { accessRow }
            if app.settings.output.inserts && !hasAccess { insertAccess }
            SpellingNotice(spelling: app.spelling)
            if app.last == nil {
                Spacer(minLength: 0)
                VStack(spacing: 12) {
                    recordButton
                    recordingStatus
                }.frame(maxWidth: .infinity)
                Spacer(minLength: 0)
                if app.secondary != nil { secondaryRow }
            } else {
                HStack(spacing: 16) {
                    recordButton
                    recordingStatus
                    Spacer()
                }.card(14)
                transcript
            }
            Divider()
            outputBar
        }.padding(.horizontal, 28).padding(.top, 4).padding(.bottom, 24)
    }

    private var recordingStatus: some View {
        VStack(alignment: app.last == nil ? .center : .leading, spacing: 8) {
            HStack(spacing: 12) {
                if app.idle && !app.tryingShortcut {
                    Button(headline, action: recordAction).buttonStyle(.plain)
                        .font(.system(size: 22, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        .accessibilityHidden(true)
                } else {
                    Text(headline).font(.system(size: 22, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                }
                if app.phase == .listening {
                    Text(app.time).font(.system(.title2, design: .monospaced)).foregroundStyle(theme.secondary)
                        .accessibilityLabel("Elapsed time " + app.time)
                    Button("Cancel") { app.cancel() }
                } else if app.tryingShortcut {
                    Text("\(app.tapCount)").font(.title2.monospacedDigit()).foregroundStyle(accent)
                }
            }
            if app.idle && app.canRecord && !app.tryingShortcut {
                HStack(spacing: 8) {
                    shortcutMenu
                    Text(app.scope.rawValue).font(.callout).foregroundStyle(theme.secondary)
                    if app.scope == .off { Button("Enable") { app.enableShortcut() } }
                }
            }
            if !subtitle.isEmpty {
                Text(subtitle).foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.multilineTextAlignment(app.last == nil ? .center : .leading)
    }

    private var headline: String {
        if app.tryingShortcut { return app.tapCount == 0 ? "Tap " + app.chord : "Shortcut detected" }
        if app.idle && !app.canRecord { return "Finish setup" }
        if app.idle { return "Start dictation" }
        return app.statusText + (app.phase == .listening ? "" : "…")
    }

    private var subtitle: String {
        if app.tryingShortcut { return "Mic off · Click the keyboard to finish." }
        if app.idle && !app.canRecord { return app.ready ? "Allow the microphone in Setup to begin." : "Set up your transcription model to begin." }
        if app.confirmingCancel { return "Press Esc again to cancel this dictation." }
        if app.phase == .listening { return "Tap again to finish · Esc twice to discard" }
        if app.editing { return "Applying your instructions with " + app.settings.provider.editor }
        if !app.idle { return "" }
        if app.settings.provider != .local { return "Your recording will go to " + app.settings.provider.rawValue + "." }
        return ""
    }

    private var recordButton: some View {
        let mode: OVKRecordKey.Mode
        if app.tryingShortcut { mode = .test }
        else if app.phase == .listening { mode = .listening }
        else if !app.idle { mode = .working }
        else { mode = app.canRecord ? .ready : .setup }
        return OVKRecordKey(mode: mode, action: recordAction)
    }

    private func recordAction() {
        if app.tryingShortcut { app.setTryMode(false) }
        else if !app.canRecord && app.idle { app.page = .setup }
        else if app.phase == .decoding || app.phase == .starting { app.cancel() }
        else { app.toggle() }
    }

    private var shortcutMenu: some View {
        Menu {
            Button(app.scope == .global && !app.holdingModifier ? "Try Right Option…" : "Use Right Option") { app.useRightOption() }
            Button("Record a shortcut…") { recordingKey = true }
            Divider()
            ForEach(Shortcut.labels.indices, id: \.self) { i in
                Button(Shortcut.labels[i]) { app.selectShortcut(i) }
            }
            if let item = app.settings.customShortcut, item.code != 61 {
                Button(item.label) { app.selectShortcut(-1) }
            }
            if app.page == .dictate {
                Divider()
                if app.scope != .off {
                    Button("Test key") { app.setTryMode(true) }
                    Button("Turn off") { app.update(\.shortcutEnabled, false) }
                }
                Button("Shortcut settings…") { app.preferences = .shortcut; app.page = .settings }
            }
        } label: {
            HStack(spacing: 7) {
                if app.chord == "Right Option" { Image(systemName: "option") }
                Text(app.chord).fontWeight(.semibold).lineLimit(2).minimumScaleFactor(0.88)
            }.padding(.horizontal, 11).frame(height: 29)
                .background(theme.control, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(stroke))
        }.menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize(horizontal: false, vertical: true).frame(maxWidth: app.chord.count > 16 ? 190 : 130, alignment: .leading).help("Change shortcut · " + app.chord)
            .disabled(!app.idle || app.tryingShortcut)
    }

    private var shortcutLine: some View {
        HStack(spacing: 12) {
            shortcutMenu
            Image(systemName: app.scope == .global ? "checkmark.circle" : (app.scope == .local ? "macwindow" : "minus.circle"))
                .font(.system(size: 12)).foregroundStyle(theme.secondary).accessibilityHidden(true)
            Text(app.scope.rawValue).font(.callout).foregroundStyle(theme.secondary).fixedSize()
            Spacer(minLength: 2)
            if app.scope != .off {
                Button(app.tryingShortcut ? "End test" : "Test key") { app.setTryMode(!app.tryingShortcut) }
                    .disabled(!app.idle)
                if !app.tryingShortcut {
                    Button("Turn off") { app.update(\.shortcutEnabled, false) }.disabled(!app.idle)
                }
            } else {
                Button("Enable") { app.enableShortcut() }.buttonStyle(.borderedProminent)
                    .tint(primaryButton).disabled(!app.idle)
            }
        }
    }

    private var accessRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "keyboard").foregroundStyle(theme.accent)
            Text("Input Monitoring required for \(app.chord).")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Allow in other apps…") { app.allowModifier() }
                .buttonStyle(.borderedProminent).tint(primaryButton)
        }
    }

    private var insertAccess: some View {
        HStack {
            Text("Accessibility is off. Use Copy for now.").font(.callout)
            Spacer()
            Button("Allow insertion…") {
                app.requestInsertion()
            }
        }
    }

    private var transcript: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Transcript", systemImage: "text.alignleft").font(.headline)
                Spacer()
                if let last = app.last {
                    Text(last.date.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(theme.secondary)
                    Button { app.copy(last) } label: { Label("Copy", systemImage: "doc.on.doc") }
                    Button { app.clear(last.id) } label: { Image(systemName: "trash") }.help("Delete transcript").accessibilityLabel("Delete transcript")
                }
            }
            if let last = app.last {
                ScrollView {
                    if let issue = app.recovery {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "exclamationmark.triangle").foregroundStyle(accent)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(issue.title).fontWeight(.semibold)
                                Text(issue.detail).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }.padding(12).background(theme.selected, in: RoundedRectangle(cornerRadius: 9))
                            .padding(.bottom, 8)
                    }
                    Text(last.text).foregroundStyle(theme.ink).font(.system(size: 17)).lineSpacing(5)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            secondaryRow
        }.padding(.horizontal, 4).padding(.vertical, 6).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private var secondaryRow: some View {
        if let stored = app.secondary {
            HStack {
                Image(systemName: "doc.on.clipboard")
                Text("Second clipboard").fontWeight(.medium)
                Text(stored.text).lineLimit(1).foregroundStyle(theme.secondary)
                Spacer()
                Button("Copy to Mac") { app.copy(stored) }
                Button("Clear") { app.clearSecondary() }
            }
        }
    }

    private var outputBar: some View {
        HStack(spacing: 18) {
            Picker("Clean up", selection: app.binding(\.cleanup)) {
                ForEach(Cleanup.allCases, id: \.self) { Text($0.title).tag($0) }
            }.fixedSize()
            Spacer()
            Picker("Send to", selection: app.binding(\.output)) {
                ForEach(Destination.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.fixedSize()
        }.disabled(!app.idle)
    }

    private func category(_ page: Page) -> some View {
        let selected = app.page == page || (page == .setup && app.page == .shortcutGuide)
            || (page == .models && app.page == .prompts)
        return Button {
            app.page = page
        } label: {
            HStack(spacing: 9) {
                Image(systemName: page.icon).frame(width: 18)
                    .foregroundStyle(selected ? accent : theme.secondary)
                Text(page.rawValue).fontWeight(selected ? .semibold : .regular).lineLimit(1).minimumScaleFactor(0.9)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.padding(9).contentShape(Rectangle())
                .background(selected ? theme.selected : .clear, in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var models: some View {
        Picker("Provider", selection: app.binding(\.provider)) {
            ForEach(Provider.allCases, id: \.self) { provider in Text(provider.rawValue).tag(provider) }
        }.labelsHidden().pickerStyle(.segmented).controlSize(.large).frame(maxWidth: .infinity).disabled(app.busyID != nil)
        HStack {
            Label(app.settings.provider == .local ? app.modelTitle : providerText,
                  systemImage: app.settings.provider == .local ? "mic" : "cloud").font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Prompts…") { app.page = .prompts }
        }
        if app.settings.provider == .local {
            Text("Free Whisper models · Download once from Hugging Face").foregroundStyle(theme.secondary)
            VStack(spacing: 0) {
                ForEach(app.catalog.models) { model in
                    if model.id != app.catalog.models.first?.id { Divider() }
                    HStack(spacing: 12) {
                        Image(systemName: app.installed(model) ? "checkmark.circle.fill" : "shippingbox")
                            .font(.title2).foregroundStyle(app.installed(model) ? accent : theme.secondary)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(model.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                            Text("\(model.detail)  ·  \(model.size)").font(.callout).foregroundStyle(theme.secondary)
                            if app.busyID == model.id {
                                ProgressView(value: app.progress)
                                Text("\(Int(app.progress * 100))%").font(.caption).monospacedDigit()
                            }
                        }
                        Spacer()
                        if app.busyID == model.id {
                            Button("Cancel") { app.cancelDownload() }
                        } else if app.installed(model) {
                            if app.local == model { Text("In use").foregroundStyle(theme.secondary) }
                            else { Button("Use") { app.update(\.localID, model.id) } }
                            Button { deletingModel = model } label: { Image(systemName: "trash") }.help("Remove model").accessibilityLabel("Remove " + model.title)
                                .disabled(app.busyID != nil)
                        } else {
                            Button("Download") { app.download(model) }.accessibilityLabel("Download " + model.title).disabled(app.busyID != nil)
                        }
                    }.padding(.horizontal, 14).padding(.vertical, 11)
                }
            }.card(0)
            Toggle("Check GitHub daily for model list updates", isOn: app.binding(\.autoCheck))
                .help("Model downloads are manual and verified with SHA-256.")
        } else {
            let provider = app.settings.provider
            VStack(alignment: .leading, spacing: 14) {
                Text("Experimental · Use your own " + provider.rawValue + " key").font(.headline)
                Text(provider.apiModel).font(.callout.monospaced()).foregroundStyle(theme.secondary)
                Text("New audio goes to \(provider.rawValue). Editing sends the transcript and instructions separately. Provider fees and data policies apply.")
                    .fixedSize(horizontal: false, vertical: true)
                SecureField("Enter a \(provider.rawValue) API key", text: $key).textFieldStyle(.roundedBorder)
                HStack {
                    Button("Save to Keychain") { app.manageKey(key, provider: provider); key = "" }
                        .buttonStyle(.borderedProminent).tint(primaryButton).disabled(key.isEmpty)
                    Button("Remove key") { app.manageKey(nil, provider: provider); key = "" }
                    Spacer()
                    Link("Provider documentation", destination: URL(string: provider == .openAI
                         ? "https://developers.openai.com/api/docs/guides/speech-to-text/" : "https://ai.google.dev/gemini-api/docs/speech-to-text")!)
                }
            }.card()
        }
    }

    @ViewBuilder private var dictionary: some View {
        Picker("Cleanup", selection: app.binding(\.cleanup)) {
            ForEach(Cleanup.allCases, id: \.self) { Text($0.title).tag($0) }
        }.pickerStyle(.segmented).labelsHidden()
        Text(app.settings.cleanup.detail).foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
        if app.settings.prompt.wantsEditing {
            Text("Your editing prompt runs after this preview.")
                .foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
        }
        Divider()
        #if WINDOW_SPELLING
        SpellingChooser(spelling: app.spelling, local: app.settings.provider == .local, accent: accent)
        #endif
        HStack {
            Text("Names and spellings").font(.headline)
            Spacer()
            Text("One per line · 250 max").font(.callout).foregroundStyle(theme.secondary)
        }
        TextEditor(text: app.binding(\.lexicon)).font(.system(.body, design: .monospaced))
            .scrollContentBackground(.hidden).frame(height: 110)
            .accessibilityLabel("Names and spellings")
            .accessibilityHint("For example GitHub, or git hub equals greater than GitHub.")
            .overlay(alignment: .topLeading) {
                if app.settings.lexicon.isEmpty {
                    Text("Example · git hub => GitHub")
                        .font(.system(.body, design: .monospaced)).foregroundStyle(.secondary)
                        .padding(.horizontal, 5).allowsHitTesting(false).accessibilityHidden(true)
                }
            }.card(12)
        VStack(alignment: .leading, spacing: 10) {
            Label("Preview", systemImage: "text.badge.checkmark").font(.headline)
            TextField("Sample sentence", text: $sample).textFieldStyle(.roundedBorder)
            Text(Words.apply(sample, mode: app.settings.cleanup, dictionary: app.settings.lexicon))
                .textSelection(.enabled).foregroundStyle(theme.secondary)
        }.card()
    }

    private var retentionText: String {
        switch app.settings.retention {
        case 0: return "History off"
        case 1: return "1 day of history"
        default: return "\(app.settings.retention) days of history"
        }
    }

    @ViewBuilder private var history: some View {
        let shown = app.history.filter { search.isEmpty || $0.text.localizedCaseInsensitiveContains(search) }
        TextField("Search transcripts", text: $search).textFieldStyle(.roundedBorder).controlSize(.large)
        Button { app.preferences = .privacy; app.page = .settings } label: {
            Label(app.settings.retention == 0 ? "History off" : retentionText + " · On this Mac", systemImage: "clock")
        }.buttonStyle(.plain).foregroundStyle(theme.secondary).help("Change how long to keep history")
        if shown.isEmpty {
            ContentUnavailableView(app.settings.retention == 0 ? "History is off" : (search.isEmpty ? "No saved dictations" : "No results"), systemImage: "text.bubble",
                description: Text(app.settings.retention == 0 ? "Choose how long to save transcripts in Privacy." : (search.isEmpty ? "Saved text appears here until it expires." : "Try another word or clear your search.")))
                .frame(height: 245)
        }
        LazyVStack(spacing: 10) {
            ForEach(shown) { item in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(item.date.formatted(date: .abbreviated, time: .shortened))
                        Text("·  \(item.model)  ·  \(Int(item.seconds.rounded()))s")
                        Spacer()
                        Button("Copy") { app.copy(item) }.help("Copy transcript")
                        Button { app.clear(item.id) } label: { Image(systemName: "trash") }.help("Delete").accessibilityLabel("Delete transcript")
                    }.font(.callout).foregroundStyle(theme.secondary)
                    Text(item.text).textSelection(.enabled).lineSpacing(4).font(.system(size: 15)).foregroundStyle(theme.ink)
                }.card()
            }
        }
    }

    @ViewBuilder private var prompts: some View {
        let provider = app.settings.provider
        Label(app.modelTitle, systemImage: provider == .local ? "laptopcomputer" : "cloud")
            .font(.headline).help("Saved for this model only")
        if provider == .google {
            VStack(alignment: .leading, spacing: 9) {
                Toggle("Smart transcription", isOn: app.binding(\.prompt.smart)).font(.headline)
                Text("Google can remove filler words and follow spoken edits. Leave off to request verbatim transcription.")
                    .foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
            }.card()
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Recognition hints").font(.headline)
                Text(provider == .local ? "Names and spelling for Whisper"
                     : "Sent to OpenAI with your audio.")
                    .foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
                TextField("Example  ·  OpenVoiceKey, GitHub, macOS", text: app.binding(\.prompt.hint), axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(1...4)
            }.card()
        }
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Edit with a system prompt", isOn: app.binding(\.prompt.edit)).font(.headline)
            if provider == .local {
                Text(Editing.available ? "Uses Apple Intelligence on this Mac."
                     : "Requires macOS 26 and Apple Intelligence. You can still save a prompt.")
                    .foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Sends the transcript and prompt to \(provider.editor) in a second request. Extra fees may apply.")
                    .foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
            }
            TextEditor(text: app.binding(\.prompt.instructions)).scrollContentBackground(.hidden)
                .frame(height: 74).padding(8).background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .topLeading) {
                    if app.settings.prompt.instructions.isEmpty {
                        Text("Keep my wording, remove hesitations and use a new line for each list item.")
                            .foregroundStyle(theme.secondary).padding(12).allowsHitTesting(false)
                    }
                }
            HStack {
                Menu("Use an example") {
                    Button("Light cleanup") { app.update(\.prompt.instructions, "Remove hesitations and repeated words. Keep my tone and wording. Fix punctuation.") }
                    Button("Task list") { app.update(\.prompt.instructions, "Put each task on a separate bullet. Keep names, dates and technical spelling exactly as dictated.") }
                    Button("Short email") { app.update(\.prompt.instructions, "Format this as a concise email with short paragraphs. Do not invent a greeting, signature or facts.") }
                }.fixedSize()
                Spacer()
                Text(app.settings.prompt.wantsEditing ? "Editing enabled" : "No edit request")
                    .font(.caption).foregroundStyle(theme.secondary)
            }
        }.card()
    }


    @ViewBuilder private var settings: some View {
        switch app.preferences {
        case .shortcut:
            VStack(alignment: .leading, spacing: 15) {
                shortcutLine
                Divider()
                if app.scope == .local && !needsInsertion { accessRow }
                if !app.holdingModifier && app.settings.chosenShortcut?.modifiers == 0 {
                    Text("While enabled this key replaces its usual action in other apps.").foregroundStyle(theme.accent)
                }
                HStack {
                    Button("Record shortcut…") { recordingKey = true }
                    if app.chord != "Right Option" { Button(app.scope == .global && !app.holdingModifier ? "Try Right Option…" : "Use Right Option") { app.useRightOption() } }
                }.disabled(app.tryingShortcut)
                if app.tryingShortcut {
                    Label(app.tapCount > 0 ? "Taps detected · \(app.tapCount) · Microphone off." : "Tap \(app.chord) to test. Microphone off.",
                          systemImage: "keyboard").foregroundStyle(accent)
                }
            }.card()
            VStack(alignment: .leading, spacing: 10) {
                Picker("After dictation", selection: app.binding(\.output)) {
                    ForEach(Destination.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                if app.settings.output != .cursor && app.settings.output != .review {
                    Text(app.settings.output.detail).fixedSize(horizontal: false, vertical: true)
                        .font(.callout).foregroundStyle(theme.secondary)
                }
                if app.settings.output.inserts {
                    Divider()
                    if app.settings.cleanup == .light && !app.settings.prompt.wantsEditing {
                        Toggle("Adapt to typed text", isOn: app.binding(\.useNearbyText))
                        Text("Checks up to 3 characters before the cursor and 1 after. Local only.")
                            .font(.callout).foregroundStyle(theme.secondary)
                    }
                    Toggle("Allow ⌘V in verified text fields", isOn: app.binding(\.pasteFallback))
                    if !app.settings.pasteFallback {
                        Text("Some web editors require Paste.").font(.callout).foregroundStyle(theme.secondary)
                    } else if !app.settings.output.copies {
                        Text("Restores the clipboard. Clipboard managers may keep a copy.")
                            .font(.callout).foregroundStyle(theme.secondary)
                    }
                }
                if !hasAccess && (app.settings.output.inserts || app.settings.output == .secondary) { insertAccess }
            }.card()
        case .sound:
            VStack(alignment: .leading, spacing: 14) {
                Toggle("Play dictation sounds", isOn: app.binding(\.sound.enabled)).toggleStyle(.switch)
                Picker("Sound", selection: app.binding(\.sound.profile)) {
                    ForEach(SoundProfile.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                    .onChange(of: app.settings.sound.profile) { _, _ in
                        if app.idle { app.play(.down) }
                    }
                HStack(spacing: 12) {
                    Image(systemName: "speaker")
                    Slider(value: app.binding(\.sound.volume), in: 0...1, onEditingChanged: { active in
                        if !active { app.play(.down) }
                    }).accessibilityLabel("Sound volume")
                    Text("\(Int((app.settings.sound.volume * 100).rounded()))%").monospacedDigit().frame(width: 42)
                }.disabled(!app.settings.sound.enabled)
                Toggle("Play a sound for longer waits", isOn: app.binding(\.sound.processing))
                    .disabled(!app.settings.sound.enabled)
            }.card()
            Text("Preview a sound").font(.headline)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 9) {
                ForEach(Cue.allCases, id: \.self) { cue in
                    Button {
                        cueReset?.cancel()
                        previewCue = cue
                        app.play(cue)
                        cueReset = Task {
                            do { try await Task.sleep(for: .milliseconds(440)) } catch { return }
                            previewCue = nil
                        }
                    } label: {
                        HStack {
                            Image(systemName: cue.symbol).foregroundStyle(accent).frame(width: 20)
                            Text(cue.rawValue)
                            Spacer()
                            Image(systemName: previewCue == cue ? "waveform" : "play.fill").font(.caption).foregroundStyle(previewCue == cue ? accent : theme.secondary)
                        }.card(12)
                    }.buttonStyle(.plain).help("Preview " + cue.rawValue).accessibilityLabel("Preview " + cue.rawValue)
                }
            }.disabled(!app.settings.sound.enabled || app.settings.sound.volume == 0)
        case .recording:
            VStack(alignment: .leading, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.08))
                    RoundedRectangle(cornerRadius: 12).stroke(stroke)
                    VStack(spacing: 12) {
                        Button {
                            app.update(\.badge.position, BadgePosition.notch)
                            app.preview(true)
                        } label: {
                            let selected = app.settings.badge.position == .notch
                            let alignment = app.settings.badge.alignment
                            let offset: CGFloat = alignment == .center ? 0 : (alignment == .left ? -68 : 68)
                            ZStack(alignment: .top) {
                                UnevenRoundedRectangle(bottomLeadingRadius: 5, bottomTrailingRadius: 5)
                                    .fill(.black).frame(width: 68, height: selected && alignment == .center ? 25 : 11)
                                if selected {
                                    let bars: [CGFloat] = [3, 6, 9, 5, 8, 4, 3]
                                    HStack(spacing: 2) {
                                        ForEach(bars.indices, id: \.self) { index in
                                            Capsule().fill(OVKTheme.amber).frame(width: 2, height: bars[index])
                                        }
                                    }
                                    .frame(width: alignment == .center ? 68 : 60, height: 15)
                                    .background(.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 5, bottomTrailingRadius: 5))
                                    .offset(x: offset, y: 10)
                                }
                            }.frame(width: 208, height: 26, alignment: .top).contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Below the notch").accessibilityLabel("Below the notch")
                            .accessibilityAddTraits(app.settings.badge.position == .notch ? .isSelected : [])

                        ForEach([[BadgePosition.topLeft, .top, .topRight], [.bottomLeft, .bottom, .bottomRight]], id: \.self) { row in
                            HStack {
                                ForEach(row, id: \.self) { position in
                                    Button {
                                        app.update(\.badge.position, position)
                                        app.preview(true)
                                    } label: {
                                        Capsule().fill(app.settings.badge.position == position ? accent : Color.secondary.opacity(0.42))
                                            .frame(width: 36, height: 9).frame(maxWidth: .infinity, minHeight: 22).contentShape(Rectangle())
                                    }.buttonStyle(.plain).help(position.rawValue).accessibilityLabel(position.rawValue)
                                }
                            }
                        }
                    }.padding(.horizontal, 10).frame(maxHeight: .infinity, alignment: .top)
                }.frame(height: 108)
                Picker("Position", selection: app.binding(\.badge.position)) {
                    ForEach(BadgePosition.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                if app.settings.badge.position == .notch {
                    Picker("Alignment", selection: app.binding(\.badge.alignment)) {
                        ForEach(NotchAlignment.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).help("Extend the camera housing or place the indicator just to either side below the menu bar.")
                }
                Picker("Style", selection: app.binding(\.badge.style)) {
                    ForEach(BadgeStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                Divider()
                HStack {
                    Button(app.previewing ? "Hide preview" : "Show preview") { app.preview(!app.previewing) }
                        .buttonStyle(.borderedProminent)
                        .help("Preview with the microphone off")
                    if app.settings.badge.position == .custom {
                        Text("Drag the preview to move it.").foregroundStyle(theme.secondary)
                    }
                }
            }.card()
            HStack {
                Text(app.menuIconAvailable ? "Menu bar icon" : "Menu bar icon hidden")
                Picker("Menu bar icon", selection: app.binding(\.badge.menuIcon)) {
                    ForEach(MenuIcon.allCases, id: \.self) { icon in
                        Image(nsImage: icon.image).renderingMode(.template)
                            .accessibilityLabel(icon.rawValue).help(icon.rawValue).tag(icon)
                    }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 172)
                Spacer(minLength: 4)
                if !app.menuIconAvailable, let url = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension") {
                    Button("Menu Bar Settings…") { NSWorkspace.shared.open(url) }
                }
                Button("Restore icon") { app.resetStatusItem?() }
            }
            if !app.menuIconAvailable {
                Text("Allow OpenVoiceKey in Menu Bar settings. The Dock icon stays available.")
                    .font(.callout).foregroundStyle(theme.secondary)
            }
        case .privacy:
            VStack(alignment: .leading, spacing: 10) {
                Text("Local history").font(.headline)
                Picker("Keep text for", selection: app.binding(\.retention)) {
                    Text("Off").tag(0); Text("1 day").tag(1); Text("7 days").tag(7); Text("30 days").tag(30)
                }.pickerStyle(.segmented)
                Text("Shorter limits delete older text immediately. Off clears history. The latest result and second clipboard may stay in memory until you quit.")
                    .fixedSize(horizontal: false, vertical: true).foregroundStyle(theme.secondary)
                Divider()
                Label("No saved recordings or analytics.", systemImage: "lock.shield")
                Text(app.settings.provider == .local ? "Audio stays on this Mac." :
                     "New recordings go to " + app.settings.provider.rawValue + ". Cancelling can’t recall audio already sent.").foregroundStyle(theme.secondary)
                Text("Clearing history leaves the Mac clipboard intact.")
                    .foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
            }.card()
            HStack {
                Button("Show local storage in Finder") { NSWorkspace.shared.open(app.store.root) }
                Button("Preview support summary…") { diagnosticPreview = app.diagnosticSummary }
            }
            if let preview = diagnosticPreview {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Review before copying").font(.headline)
                    Text(preview).font(.callout.monospaced()).textSelection(.enabled)
                    Text("No recordings, transcripts, paths or credentials. Nothing is sent automatically.")
                        .foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Copy summary") { app.copyDiagnostics(preview); diagnosticPreview = nil }
                        Button("Dismiss") { diagnosticPreview = nil }
                    }
                }.card()
            }
        }
    }
}

private struct SpellingNotice: View {
    @Environment(\.colorScheme) private var scheme
    private var theme: OVKTheme { OVKTheme(scheme: scheme) }
    @ObservedObject var spelling: WindowSpelling
    var body: some View {
        if !spelling.selected.isEmpty {
            HStack {
                Label("Next local take · \(spelling.selected.count) spelling hints", systemImage: "text.viewfinder")
                    .font(.callout).foregroundStyle(theme.secondary)
                Spacer()
                Button("Clear hints") { spelling.clear() }
            }
        }
    }
}

#if WINDOW_SPELLING
private struct SpellingChooser: View {
    @Environment(\.colorScheme) private var scheme
    private var theme: OVKTheme { OVKTheme(scheme: scheme) }
    @ObservedObject var spelling: WindowSpelling
    let local: Bool
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Spellings from a window", systemImage: "text.viewfinder").font(.headline)
                Spacer()
                if spelling.busy {
                    ProgressView().controlSize(.small)
                    Button("Cancel") { spelling.clear() }
                } else if local {
                    Button("Choose window…") { spelling.choose() }
                }
            }
            Text(local ? "Read one image on this Mac. Choose up to eight words for the next local dictation. The image isn’t saved. Hints clear after five minutes." :
                "Available with on-device models. Switch to On device in Models to use a window for spelling.")
                .foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
            if !spelling.message.isEmpty { Text(spelling.message).foregroundStyle(theme.secondary) }
            if !spelling.choices.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 118))], alignment: .leading, spacing: 7) {
                    ForEach(spelling.choices, id: \.self) { word in
                        let picked = spelling.draft.contains(word)
                        Button { spelling.toggle(word) } label: {
                            HStack {
                                Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                                Text(word).lineLimit(1)
                            }.foregroundStyle(picked ? accent : .primary)
                        }.buttonStyle(.plain).disabled(!picked && spelling.draft.count >= 8).help(word)
                    }
                }
                HStack {
                    Button("Discard") { spelling.clear() }
                    Spacer()
                    Button("Use selected words") { spelling.finishChoosing() }.disabled(spelling.draft.isEmpty)
                }
            } else if !spelling.selected.isEmpty {
                Text(spelling.selected.joined(separator: ", ")).foregroundStyle(accent)
                SpellingNotice(spelling: spelling)
            }
        }.card()
    }
}
#endif
