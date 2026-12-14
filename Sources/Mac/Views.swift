import SwiftUI
import AppKit
import AVFoundation

private let stroke = Color.primary.opacity(0.10)
private let cardColor = Color(nsColor: .controlBackgroundColor).opacity(0.64)
private extension View {
    func card(_ padding: CGFloat = 16) -> some View {
        self.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(cardColor, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(stroke))
    }
}

struct MainView: View {
    @ObservedObject var app: Controller
    @Environment(\.colorScheme) private var scheme
    @State private var deletingAll = false
    @State private var deletingModel: SpeechModel?
    @State private var search = ""
    @State private var sample = "Um, ask maya to review the git hub issue."
    @State private var key = ""
    @State private var recordingKey = false
    private var hasAccess: Bool { app.insertionAllowed }
    private var accent: Color { scheme == .dark ? Color(red: 0.39, green: 0.87, blue: 0.74) : Color(red: 0.02, green: 0.42, blue: 0.35) }
    private var surface: Color { Color(nsColor: .textBackgroundColor).opacity(scheme == .dark ? 0.46 : 0.92) }
    private var primaryButton: Color { Color(red: 0.025, green: 0.43, blue: 0.36) }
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
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(app.error).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button { app.error = "" } label: { Image(systemName: "xmark") }.buttonStyle(.plain).help("Dismiss")
                    }.padding(12).background(Color.orange.opacity(0.10))
                }
                if app.page == .dictate {
                    workspace
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            switch app.page {
                            case .history: history
                            case .setup: setup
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
                        Text(app.notice).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                        Spacer()
                        Button { app.notice = "" } label: { Image(systemName: "xmark") }.buttonStyle(.plain).help("Dismiss")
                    }.padding(.horizontal, 24).padding(.vertical, 9)
                }
            }
        }.frame(minWidth: 804, minHeight: 592)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: app.page) { _, next in
            key = ""
            if next != .settings { app.preview(false) }
            if next != .dictate && next != .setup { app.notice = "" }
            if next == .setup { app.refreshAccess() }
            if next != .dictionary { app.spelling.leaveDictionary() }
        }
        .onChange(of: app.preferences) { _, next in if next != .recording { app.preview(false) } }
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
            category("Dictate", "waveform", .dictate)
            category("History", "clock.arrow.circlepath", .history)
            category("Dictionary", "character.book.closed", .dictionary)
            section("Transcription")
            category("Models", "square.stack.3d.up", .models)
            category("Prompts", "text.bubble", .prompts)
            section("Preferences")
            category("Shortcut & output", "keyboard", .settings)
            category("Indicator", "rectangle.inset.filled", .settings, .recording)
            category("Sounds", "speaker.wave.2", .settings, .sound)
            category("Privacy", "lock", .settings, .privacy)
            Spacer(minLength: 12)
            Divider().padding(.bottom, 6)
            category("Setup", app.setupReady ? "checkmark.circle" : "checklist", .setup)
            Text("Version " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"))
                .font(.caption).foregroundStyle(.tertiary).padding(.leading, 10).padding(.top, 3)
        }.padding(.horizontal, 12).padding(.vertical, 18).frame(width: 188)
            .background(Color.primary.opacity(0.032))
    }

    private func section(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary).padding(.leading, 10).padding(.top, 16).padding(.bottom, 3)
    }

    private var title: String {
        if app.page == .setup { return "Set up dictation" }
        if app.page == .settings { return app.preferences == .shortcut ? "Shortcut & output" : app.preferences.rawValue }
        return app.page.rawValue
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: 24, weight: .semibold))
            Spacer()
            if !app.idle && app.page != .dictate {
                Button(app.phase == .listening ? "Stop dictation" : "Cancel") {
                    app.phase == .listening ? app.toggle() : app.cancel()
                }.buttonStyle(.borderedProminent).tint(.red)
            } else if app.tryingShortcut && app.page != .dictate && app.page != .setup &&
                        !(app.page == .settings && app.preferences == .shortcut) {
                Button("End shortcut test") { app.setTryMode(false) }
            } else if app.page == .dictate {
                Button { app.page = .models } label: {
                    Label(providerText, systemImage: app.settings.provider == .local ? "laptopcomputer" : "cloud")
                        .font(.callout.weight(.medium)).foregroundStyle(app.settings.provider == .local ? accent : .orange)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background((app.settings.provider == .local ? accent : .orange).opacity(0.09), in: Capsule())
                }.buttonStyle(.plain).help("Choose a model")
            } else if app.page == .setup {
                Button { app.refreshAccess(); app.refreshShortcut() } label: {
                    Label("Check again", systemImage: "arrow.clockwise")
                }.buttonStyle(.plain).foregroundStyle(.secondary).disabled(!app.idle)
            } else if app.page == .history && !app.history.isEmpty {
                Button("Clear history…", role: .destructive) { deletingAll = true }.disabled(!app.idle)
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
                .foregroundStyle(done ? accent : .secondary)
                .frame(width: 34, height: 34)
                .background((done ? accent : Color.primary).opacity(done ? 0.11 : 0.055), in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.system(size: 14, weight: .semibold))
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 1)
            actions().fixedSize()
        }.frame(minHeight: 48)
    }

    private var microphoneHelp: String {
        switch app.micAccess {
        case .authorized: return "Allowed. Recording starts only when you ask."
        case .denied: return "Enable OpenVoiceKey in Privacy & Security → Microphone."
        case .restricted: return "Microphone access is restricted on this Mac."
        default: return "Let the app hear you when you start a dictation."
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
        return "Accessibility allowed. Use Test key to check a text field in another app."
    }

    private var shortcutHelp: String {
        if app.tryingShortcut {
            return app.tapCount == 0 ? "Tap twice. The microphone stays off." :
                "\(app.tapCount) detected · " + (app.tapCount == 1 ? "Tap once more." : "Both taps registered. End the test to dictate.")
        }
        if app.scope == .local { return "This window only. Allow Input Monitoring to use the key in other apps." }
        if app.scope == .off { return "Enable the toggle, then test it with the mic off." }
        return app.verifiedShortcut ? "Both taps registered. Global shortcut enabled." : "All apps. Test two taps with the microphone off."
    }

    @ViewBuilder private var setup: some View {
        Text("Voice and transcription").font(.headline).foregroundStyle(.secondary)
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
                (app.ready ? "On this Mac. Audio stays on your device." : "Download a free model or connect your own API key."),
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
        Text("Dictate in other apps").font(.headline).foregroundStyle(.secondary)
        VStack(spacing: 12) {
            row("keyboard", app.chord, shortcutHelp, done: app.scope == .global && app.verifiedShortcut) {
                if app.scope == .off {
                    Button("Enable") { app.enableShortcut() }
                    Button("Change") { app.preferences = .shortcut; app.page = .settings }
                } else {
                    if app.scope == .local && !app.tryingShortcut {
                        Button("Allow in other apps…") { app.allowModifier() }
                    }
                    Button(app.tryingShortcut ? "End test" : "Test key") { app.setTryMode(!app.tryingShortcut) }
                }
            }
            Divider()
            row("text.cursor", "Insert at cursor", insertionHelp,
                done: hasAccess && app.settings.output.inserts && app.scope == .global && app.cursorTest != false) {
                if !hasAccess {
                    Button("Allow Accessibility…") { app.requestInsertion() }
                } else if !app.settings.output.inserts {
                    Button("Use cursor") { app.update(\.output, Destination.cursor) }
                }
                if app.settings.output.inserts && (!hasAccess || app.scope != .global) {
                    Button("Review here") { app.update(\.output, Destination.review) }
                }
            }
        }.card()
        HStack(spacing: 10) {
            Image(systemName: "rectangle.on.rectangle").foregroundStyle(.secondary)
            Text("Optional · Pick one window for spelling hints.").font(.callout).foregroundStyle(.secondary)
            Button("Dictionary") { app.page = .dictionary }.buttonStyle(.plain).foregroundStyle(accent)
        }
        Divider()
        HStack {
            Text(app.setupReady ? (app.settings.output.inserts ? "Ready to insert at the cursor." : "Ready · " + app.settings.output.rawValue) :
                 "You can finish setup here at any time.").foregroundStyle(.secondary)
            Spacer()
            Button(app.setupReady ? "Go to Dictate" : "Explore app") { app.finishSetup() }
                .buttonStyle(.borderedProminent).controlSize(.large).tint(primaryButton)
        }
    }

    private var workspace: some View {
        VStack(spacing: 16) {
            VStack(spacing: 0) {
                HStack(spacing: 16) {
                    recordButton
                    VStack(alignment: .leading, spacing: 5) {
                        Text(headline).font(.system(size: 23, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        Text(subtitle).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if !app.idle {
                        Text(app.time).font(.system(size: 20, weight: .medium, design: .monospaced))
                        Button("Cancel") { app.cancel() }.keyboardShortcut(.cancelAction)
                    } else if app.tryingShortcut {
                        Text("\(app.tapCount)").font(.system(size: 29, weight: .medium, design: .monospaced))
                            .foregroundStyle(accent)
                    } else {
                        Button { app.update(\.sound.enabled, !app.settings.sound.enabled) } label: {
                            Image(systemName: app.settings.sound.enabled ? "speaker.wave.2" : "speaker.slash")
                                .font(.system(size: 16)).frame(width: 34, height: 34)
                                .background(Color.primary.opacity(0.055), in: Circle())
                        }.buttonStyle(.plain).help(app.settings.sound.enabled ? "Mute dictation sounds" : "Enable dictation sounds")
                            .accessibilityLabel(app.settings.sound.enabled ? "Mute dictation sounds" : "Enable dictation sounds")
                    }
                }.padding(.horizontal, 23).frame(minHeight: 112)
                Divider()
                shortcutLine.padding(.horizontal, 20).padding(.vertical, 13)
            }.background(surface, in: RoundedRectangle(cornerRadius: 17))
                .overlay(RoundedRectangle(cornerRadius: 17).stroke(stroke))
            if app.scope == .local { accessRow }
            if app.settings.output.inserts && !hasAccess { insertAccess }
            SpellingNotice(spelling: app.spelling)
            transcript
            Divider()
            outputBar
        }.padding(.horizontal, 28).padding(.top, 4).padding(.bottom, 24)
    }

    private var headline: String {
        if app.tryingShortcut { return app.tapCount == 0 ? "Tap " + app.chord : "Shortcut detected" }
        if !app.canRecord { return "Finish setup" }
        if app.idle { return "Start dictation" }
        return app.statusText + (app.phase == .listening ? "" : "…")
    }

    private var subtitle: String {
        if app.tryingShortcut { return "Test mode is on. The microphone stays off until you end the test." }
        if !app.canRecord { return app.ready ? "Allow the microphone in Setup to begin." : "Set up your transcription model to begin." }
        if app.phase == .listening { return "Tap again to finish, or cancel to discard." }
        if app.editing { return "Applying your instructions with " + app.settings.provider.editor }
        if !app.idle { return app.modelTitle }
        if app.settings.provider != .local { return "Your recording will go to " + app.settings.provider.rawValue + "." }
        if app.scope == .off { return "Click the microphone to speak, or enable your shortcut below." }
        return "Tap " + app.chord + (app.scope == .local ? " here" : " in any app") + " to start. Tap again to finish."
    }

    private var recordButton: some View {
        let symbol = app.tryingShortcut ? "keyboard" : (!app.canRecord ? "checklist" : (app.idle ? "mic.fill" : "stop.fill"))
        let color: Color = app.phase == .listening ? .red : primaryButton
        return Button {
            if app.tryingShortcut { app.setTryMode(false) }
            else if !app.canRecord && app.idle { app.page = .setup }
            else if app.phase == .decoding || app.phase == .starting { app.cancel() }
            else { app.toggle() }
        } label: {
            Image(systemName: symbol).font(.system(size: 26, weight: .medium)).foregroundStyle(.white)
                .frame(width: 65, height: 65)
                .background(LinearGradient(colors: [color.opacity(0.88), color], startPoint: .top, endPoint: .bottom), in: Circle())
                .overlay(Circle().stroke(Color.white.opacity(0.26), lineWidth: 1))
                .shadow(color: color.opacity(0.18), radius: 5, y: 3)
                .background(Circle().fill(color.opacity(0.14)).scaleEffect(1.16 + app.level * 0.2))
                .animation(.easeOut(duration: 0.10), value: app.level).padding(5)
        }.buttonStyle(.plain).accessibilityLabel(app.tryingShortcut ? "End test" : (app.idle ? headline : "Stop"))
    }

    private var shortcutLine: some View {
        HStack(spacing: 12) {
            if app.page == .dictate { Text("Shortcut").foregroundStyle(.secondary) }
            Menu {
                Button("Use Right Option") { app.useRightOption() }
                Button("Record a shortcut…") { recordingKey = true }
                Divider()
                ForEach(Shortcut.labels.indices, id: \.self) { i in
                    Button(Shortcut.labels[i]) { app.selectShortcut(i) }
                }
                if let item = app.settings.customShortcut, item.code != 61 {
                    Button(item.label) { app.selectShortcut(-1) }
                }
            } label: {
                HStack(spacing: 7) {
                    if app.chord == "Right Option" { Image(systemName: "option") }
                    Text(app.chord).fontWeight(.semibold).lineLimit(1)
                }.padding(.horizontal, 11).frame(height: 29)
                    .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(stroke))
            }.menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize().help("Change shortcut")
                .disabled(!app.idle || app.tryingShortcut)
            Circle().fill(app.scope == .global ? accent : (app.scope == .local ? .orange : Color.secondary.opacity(0.55)))
                .frame(width: 7, height: 7)
            Text(app.scope.rawValue).font(.callout).foregroundStyle(.secondary).fixedSize()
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
            Image(systemName: "keyboard").foregroundStyle(.orange)
            Text("To use \(app.chord) outside this window, allow Input Monitoring, then return here.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Allow in other apps…") { app.allowModifier() }
            Button { app.refreshShortcut() } label: { Image(systemName: "arrow.clockwise") }.help("Retry global shortcut")
        }
    }

    private var insertAccess: some View {
        HStack {
            Text("Direct insertion requires Accessibility. Without it, you can copy the result.").font(.callout)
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
                    Text(last.date.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                    Button { app.copy(last) } label: { Label("Copy", systemImage: "doc.on.doc") }
                    Button { app.clear(last.id) } label: { Image(systemName: "trash") }.help("Delete transcript")
                } else {
                    Button { app.preferences = .privacy; app.page = .settings } label: {
                        Label(retentionText, systemImage: "clock").font(.callout).foregroundStyle(.secondary)
                    }.buttonStyle(.plain)
                }
            }
            if let last = app.last {
                ScrollView {
                    Text(last.text).font(.system(size: 17)).lineSpacing(5)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Text(app.phase == .listening ? "Listening…" : "Your next dictation will appear here.")
                    .font(.system(size: 17)).foregroundStyle(.secondary)
                Spacer(minLength: 2)
                if app.idle && !app.tryingShortcut {
                    HStack(spacing: 16) {
                        Button { app.page = .dictionary } label: { Label("Add a spelling", systemImage: "text.badge.plus") }
                        Button { app.page = .prompts } label: { Label("Set writing instructions", systemImage: "slider.horizontal.3") }
                    }.buttonStyle(.plain).foregroundStyle(accent)
                }
            }
            if let stored = app.secondary {
                HStack {
                    Image(systemName: "doc.on.clipboard")
                    Text("Second clipboard").fontWeight(.medium)
                    Text(stored.text).lineLimit(1).foregroundStyle(.secondary)
                    Spacer()
                    Button("Copy to Mac") { app.copy(stored) }
                    Button("Clear") { app.clearSecondary() }
                }
            }
        }.padding(.horizontal, 4).padding(.vertical, 6).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var outputBar: some View {
        HStack(spacing: 18) {
            Picker("Clean up", selection: app.binding(\.cleanup)) {
                ForEach(Cleanup.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.fixedSize()
            Spacer()
            Picker("Send to", selection: app.binding(\.output)) {
                ForEach(Destination.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.fixedSize()
        }.disabled(!app.idle)
    }

    private func category(_ title: String, _ symbol: String, _ page: Page, _ group: PreferencesPage = .shortcut) -> some View {
        let selected = app.page == page && (page != .settings || app.preferences == group)
        return Button {
            if page == .settings { app.preferences = group }
            app.page = page
        } label: {
            HStack(spacing: 9) {
                Image(systemName: symbol).frame(width: 18)
                Text(title).fontWeight(selected ? .semibold : .regular).lineLimit(1).minimumScaleFactor(0.9)
                Spacer()
            }.padding(9).contentShape(Rectangle())
                .background(selected ? accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain)
    }

    @ViewBuilder private var models: some View {
        Picker("Provider", selection: app.binding(\.provider)) {
            ForEach(Provider.allCases, id: \.self) { provider in Text(provider.rawValue).tag(provider) }
        }.labelsHidden().pickerStyle(.segmented).controlSize(.large).disabled(app.busyID != nil)
        HStack {
            Label(app.modelTitle, systemImage: "waveform").font(.headline)
            Spacer()
            Button("Prompts and formatting…") { app.page = .prompts }
        }
        if app.settings.provider == .local {
            Text("Free Whisper models · Download once from Hugging Face and use offline.").foregroundStyle(.secondary)
            ForEach(app.catalog.models) { model in
                HStack(spacing: 12) {
                    Image(systemName: app.installed(model) ? "checkmark.circle.fill" : "shippingbox")
                        .font(.title2).foregroundStyle(app.installed(model) ? .green : .secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.title).font(.headline)
                        Text("\(model.detail)  ·  \(model.size)").font(.callout).foregroundStyle(.secondary)
                        if app.busyID == model.id {
                            ProgressView(value: app.progress)
                            Text("\(Int(app.progress * 100))%").font(.caption).monospacedDigit()
                        }
                    }
                    Spacer()
                    if app.busyID == model.id {
                        Button("Cancel") { app.cancelDownload() }
                    } else if app.installed(model) {
                        if app.local == model { Text("In use").foregroundStyle(.secondary) }
                        else { Button("Use") { app.update(\.localID, model.id) } }
                        Button { deletingModel = model } label: { Image(systemName: "trash") }.help("Remove model")
                            .disabled(app.busyID != nil)
                    } else {
                        Button("Download") { app.download(model) }.disabled(app.busyID != nil)
                    }
                }.card(13)
            }
            Toggle("Check GitHub daily for model list updates", isOn: app.binding(\.autoCheck))
            Text("Model files download only when you choose. Every download is checked against its SHA-256 digest.")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            let provider = app.settings.provider
            VStack(alignment: .leading, spacing: 14) {
                Label(provider.apiModel, systemImage: "cloud").font(.title3.bold())
                Text("Each new recording goes to \(provider.rawValue) for transcription. Provider fees and data policies may apply. Optional prompt editing sends the current transcript and instructions to the same provider. Saved history is never included.")
                    .fixedSize(horizontal: false, vertical: true)
                SecureField("Enter a \(provider.rawValue) API key", text: $key).textFieldStyle(.roundedBorder)
                HStack {
                    Button("Save to Keychain") { app.manageKey(key, provider: provider); key = "" }
                        .buttonStyle(.borderedProminent).disabled(key.isEmpty)
                    Button("Remove key") { app.manageKey(nil, provider: provider); key = "" }
                    Spacer()
                    Link("Provider documentation", destination: URL(string: provider == .openAI
                         ? "https://developers.openai.com/api/docs/guides/speech-to-text/" : "https://ai.google.dev/gemini-api/docs/speech-to-text")!)
                }
                Divider()
                Text("Cloud access is optional. Select On device to switch back to offline transcription. No automatic fallback sends audio to another service.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.card()
        }
    }

    @ViewBuilder private var dictionary: some View {
        Text("Choose how much to change").font(.headline)
        Picker("Cleanup", selection: app.binding(\.cleanup)) {
            ForEach(Cleanup.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented).labelsHidden()
        Text(app.settings.cleanup.detail).foregroundStyle(.secondary)
        Divider()
        SpellingChooser(spelling: app.spelling, local: app.settings.provider == .local, accent: accent)
        Text("Names and spellings").font(.headline)
        Text("One per line, up to 250 rules. Use GitHub for capitalization or git hub => GitHub to replace a phrase.")
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        TextEditor(text: app.binding(\.lexicon)).font(.system(.body, design: .monospaced))
            .scrollContentBackground(.hidden).frame(height: 105).card(10)
        VStack(alignment: .leading, spacing: 10) {
            Label("Try your rules", systemImage: "text.badge.checkmark").font(.headline)
            TextField("Sample sentence", text: $sample).textFieldStyle(.roundedBorder)
            Text(Words.apply(sample, mode: app.settings.cleanup, dictionary: app.settings.lexicon))
                .textSelection(.enabled).foregroundStyle(.secondary)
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
        Text(retentionText + "  ·  Stored locally  ·  Up to 500 entries").foregroundStyle(.secondary)
        if shown.isEmpty {
            ContentUnavailableView(search.isEmpty ? "No saved dictations" : "No results", systemImage: "text.bubble",
                description: Text(app.settings.retention == 0 ? "History is off. You can enable it in Privacy." : "Saved text appears here until it expires."))
                .frame(height: 245)
        }
        LazyVStack(spacing: 10) {
            ForEach(shown) { item in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(item.date.formatted(date: .abbreviated, time: .shortened))
                        Text("·  \(item.model)  ·  \(Int(item.seconds.rounded()))s")
                        Spacer()
                        Button { app.copy(item) } label: { Image(systemName: "doc.on.doc") }.help("Copy")
                        Button { app.clear(item.id) } label: { Image(systemName: "trash") }.help("Delete")
                    }.font(.callout).foregroundStyle(.secondary)
                    Text(item.text).textSelection(.enabled).lineSpacing(3)
                }.card()
            }
        }
    }

    @ViewBuilder private var prompts: some View {
        let provider = app.settings.provider
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(app.modelTitle).font(.headline)
                Text("Preferences are saved for this model only.").foregroundStyle(.secondary)
            }
            Spacer()
            Button("Change model") { app.page = .models }
        }
        if provider == .google {
            VStack(alignment: .leading, spacing: 9) {
                Toggle("Smart transcription", isOn: app.binding(\.prompt.smart)).font(.headline)
                Text("Google can remove filler words and follow spoken edits. Leave off to request verbatim transcription.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.card()
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Recognition hints").font(.headline)
                Text(provider == .local ? "Give Whisper a short example of names, spelling and punctuation to expect."
                     : "Send context, vocabulary or punctuation examples with your audio to OpenAI.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                TextField("Example  ·  OpenVoiceKey, GitHub, macOS", text: app.binding(\.prompt.hint), axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(1...4)
            }.card()
        }
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Edit with a system prompt", isOn: app.binding(\.prompt.edit)).font(.headline)
            if provider == .local {
                Text(Editing.available ? "Apple Intelligence edits the transcript on this Mac after your dictionary rules run."
                     : "On-device editing requires macOS 26 with Apple Intelligence available. Your instructions can be saved. Audio and text stay local.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("After dictionary rules, send this transcript and prompt to \(provider.editor) using the same API key. This is a second request and may cost extra.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            TextEditor(text: app.binding(\.prompt.instructions)).scrollContentBackground(.hidden)
                .frame(height: 74).padding(8).background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .topLeading) {
                    if app.settings.prompt.instructions.isEmpty {
                        Text("Keep my wording, remove hesitations and use a new line for each list item.")
                            .foregroundStyle(.tertiary).padding(12).allowsHitTesting(false)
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
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.card()
        Text("Prompts are stored locally with settings. Check edited text before sending it. Choose Review under Shortcut & output to see each result first.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }


    @ViewBuilder private var settings: some View {
        switch app.preferences {
        case .shortcut:
            VStack(alignment: .leading, spacing: 15) {
                shortcutLine
                Divider()
                if app.scope == .local { accessRow }
                if app.holdingModifier {
                    Text("Tap and release the key once to start, then again to finish. Holding it while typing won’t start a recording.")
                        .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
                } else if app.settings.chosenShortcut?.modifiers == 0 {
                    Text("While enabled this key replaces its usual action in other apps.").foregroundStyle(.orange)
                }
                HStack {
                    Button("Record shortcut…") { recordingKey = true }
                    if app.chord != "Right Option" { Button("Use Right Option") { app.useRightOption() } }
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
                Text(app.settings.output.detail).fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
                if !hasAccess && (app.settings.output.inserts || app.settings.output == .secondary) { insertAccess }
            }.card()
        case .sound:
            VStack(alignment: .leading, spacing: 14) {
                Toggle("Play dictation sounds", isOn: app.binding(\.sound.enabled)).toggleStyle(.switch)
                HStack(spacing: 12) {
                    Image(systemName: "speaker")
                    Slider(value: app.binding(\.sound.volume), in: 0...1, onEditingChanged: { active in
                        if !active { app.play(.down) }
                    }).accessibilityLabel("Sound volume")
                    Text("\(Int((app.settings.sound.volume * 100).rounded()))%").monospacedDigit().frame(width: 42)
                }.disabled(!app.settings.sound.enabled)
                Toggle("Play one processing sound after a short wait", isOn: app.binding(\.sound.processing))
                    .disabled(!app.settings.sound.enabled)
            }.card()
            Text("Listen to a cue").font(.headline)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 9) {
                ForEach(Cue.allCases, id: \.self) { cue in
                    Button { app.play(cue) } label: {
                        HStack {
                            Image(systemName: cue.symbol).foregroundStyle(accent).frame(width: 20)
                            Text(cue.rawValue)
                            Spacer()
                            Image(systemName: "play.fill").font(.caption).foregroundStyle(.secondary)
                        }.card(12)
                    }.buttonStyle(.plain).help("Preview " + cue.rawValue)
                }
            }.disabled(!app.settings.sound.enabled || app.settings.sound.volume == 0)
            Text("Uses your Mac’s sound output. Previewing a cue never starts the microphone.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        case .recording:
            VStack(alignment: .leading, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.08))
                    RoundedRectangle(cornerRadius: 12).stroke(stroke)
                    VStack(spacing: 28) {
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
                    }.padding(.horizontal, 10)
                    Button("Below notch") {
                        app.update(\.badge.position, BadgePosition.notch)
                        app.preview(true)
                    }.buttonStyle(.plain).font(.caption.bold()).foregroundStyle(app.settings.badge.position == .notch ? accent : .secondary)
                }.frame(height: 108)
                Picker("Position", selection: app.binding(\.badge.position)) {
                    ForEach(BadgePosition.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("Style", selection: app.binding(\.badge.style)) {
                    ForEach(BadgeStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                Divider()
                HStack {
                    Button(app.previewing ? "Hide preview" : "Show preview") { app.preview(!app.previewing) }
                        .buttonStyle(.borderedProminent)
                    Text("No microphone required.").foregroundStyle(.secondary)
                }
                Text("Drag the indicator by its timer or waveform to save a custom location. Below the notch uses the menu bar on displays without a notch.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.card()
            HStack {
                Label(app.menuIconAvailable ? "Microphone icon in the menu bar" : "Menu bar item unavailable", systemImage: "mic.fill")
                Spacer()
                Button("Restore icon") { app.resetStatusItem?() }
            }
            Text("If the menu bar is crowded, macOS may hide icons. You can also right-click the Dock icon for dictation controls.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        case .privacy:
            VStack(alignment: .leading, spacing: 10) {
                Text("Local history").font(.headline)
                Picker("Keep text for", selection: app.binding(\.retention)) {
                    Text("Off").tag(0); Text("1 day").tag(1); Text("7 days").tag(7); Text("30 days").tag(30)
                }.pickerStyle(.segmented)
                Text("Shortening retention deletes older entries immediately. Off clears saved history. The latest result and second clipboard can stay in memory until cleared, replaced or quit.")
                    .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
                Divider()
                Label("No saved recordings or analytics. Window spelling is opt-in.", systemImage: "lock.shield")
                Text("System clipboard contents are managed by macOS and aren’t removed when history expires.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.card()
            Button("Show local storage in Finder") { NSWorkspace.shared.open(app.store.root) }
        }
    }
}

private struct SpellingNotice: View {
    @ObservedObject var spelling: WindowSpelling
    var body: some View {
        if !spelling.selected.isEmpty {
            HStack {
                Label("Next local take · \(spelling.selected.count) spelling hints", systemImage: "text.viewfinder")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Clear hints") { spelling.clear() }
            }
        }
    }
}

private struct SpellingChooser: View {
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
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !spelling.message.isEmpty { Text(spelling.message).foregroundStyle(.secondary) }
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
