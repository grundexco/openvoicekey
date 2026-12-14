import SwiftUI
import AppKit
import ApplicationServices

private let blue = Color(red: 0.15, green: 0.40, blue: 0.94)
private let stroke = Color.primary.opacity(0.09)
private let cardColor = Color(nsColor: .controlBackgroundColor).opacity(0.68)

struct Mark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LinearGradient(colors: [.cyan, blue, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing))
            HStack(spacing: 2.5) {
                ForEach(Array([8,16,24,12,18].enumerated()), id: \.offset) { _, height in
                    Capsule().fill(.white).frame(width: 3, height: CGFloat(height))
                }
            }
        }.frame(width: 38, height: 38)
    }
}

private extension View {
    func card(_ padding: CGFloat = 16) -> some View {
        self.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(cardColor, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(stroke))
    }
}

struct MainView: View {
    @ObservedObject var app: Controller
    @State private var deletingAll = false
    @State private var deletingModel: SpeechModel?
    @State private var search = ""
    @State private var sample = "Um, ask maya to review the git hub issue."
    @State private var key = ""
    @State private var hasAccess = AXIsProcessTrusted()

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 192).background(.regularMaterial)
            Divider()
            VStack(alignment: .leading, spacing: 15) {
                HStack {
                    Text(app.page.rawValue).font(.system(size: 26, weight: .bold, design: .rounded))
                    Spacer()
                    if app.page == .history && !app.history.isEmpty {
                        Button("Clear history", role: .destructive) { deletingAll = true }.disabled(!app.idle)
                    }
                    if app.page == .models && app.settings.provider == .local {
                        Button { app.refresh() } label: {
                            Label(app.busyID == "catalog" ? "Checking…" : "Check for updates", systemImage: "arrow.clockwise")
                        }.disabled(app.busyID != nil || !app.idle)
                    }
                }
                if !app.error.isEmpty {
                    HStack(alignment: .top) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(app.error).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button { app.error = "" } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                    }.card(10)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        switch app.page {
                        case .dictate: dictate
                        case .models: models.disabled(!app.idle)
                        case .dictionary: dictionary.disabled(!app.idle)
                        case .history: history
                        case .settings: settings.disabled(!app.idle)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(1)
                }.scrollIndicators(.automatic)
                if !app.notice.isEmpty {
                    Text(app.notice).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
            }.padding(.horizontal, 26).padding(.vertical, 22).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
        }.tint(blue).frame(minWidth: 800, minHeight: 560)
        .onChange(of: app.page) { _, _ in key = ""; app.notice = "" }
        .onChange(of: app.settings.provider) { _, _ in key = ""; app.notice = "" }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            hasAccess = AXIsProcessTrusted()
        }
        .alert("Delete all saved transcripts?", isPresented: $deletingAll) {
            Button("Delete all", role: .destructive) { app.clear() }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Remove this model from your Mac?", isPresented: Binding(get: { deletingModel != nil }, set: { if !$0 { deletingModel = nil } }), presenting: deletingModel) { model in
            Button("Remove", role: .destructive) { app.remove(model) }
            Button("Cancel", role: .cancel) {}
        } message: { model in Text("You can download \(model.title) again from Models.") }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 9) {
                Mark()
                Text("OpenVoiceKey").font(.system(size: 15, weight: .bold, design: .rounded))
            }.padding(.leading, 5).padding(.bottom, 24)
            ForEach(Page.allCases, id: \.self) { page in
                Button {
                    app.page = page
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: page.icon).frame(width: 20)
                        Text(page.rawValue).fontWeight(app.page == page ? .semibold : .regular)
                        Spacer()
                    }.foregroundStyle(app.page == page ? Color.accentColor : .primary)
                        .padding(10).contentShape(Rectangle())
                        .background(app.page == page ? blue.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(.plain)
            }
            Spacer()
            if !app.idle {
                Button(app.phase == .listening ? "Stop dictation" : "Cancel") {
                    app.phase == .listening ? app.toggle() : app.cancel()
                }.buttonStyle(.borderedProminent).tint(.red)
            }
            Divider().padding(.bottom, 8)
            Label(app.settings.provider.rawValue, systemImage: app.settings.provider == .local ? "laptopcomputer" : "cloud")
                .font(.callout.weight(.medium))
            Text(app.modelTitle).font(.caption).foregroundStyle(.secondary)
            Text("Version " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"))
                .font(.caption).foregroundStyle(.tertiary).padding(.top, 6)
        }.padding(.horizontal, 13).padding(.vertical, 24)
    }

    @ViewBuilder private var dictate: some View {
        VStack(spacing: 12) {
            HStack(spacing: 4) {
                ForEach(0..<37, id: \.self) { i in
                    let a = (1 + sin(Double(i) * 1.34 + app.seconds * 7)) / 2
                    let b = sin(Double(i) / 36 * .pi)
                    Capsule().fill(app.phase == .listening ? Color.red : blue)
                        .opacity(0.36 + 0.62 * b)
                        .frame(width: 4, height: 5 + a * b * (32 + app.level * 32))
                }
            }.frame(height: 60).accessibilityHidden(true)
            Text(!app.ready ? "Set up local dictation" : (app.idle ? "Type out loud" : "\(app.phase.rawValue) · \(app.time)"))
                .font(.system(size: 23, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(hint).multilineTextAlignment(.center).foregroundStyle(.secondary)
                .frame(maxWidth: 420).fixedSize(horizontal: false, vertical: true)
            HStack {
                if !app.ready {
                    Button { app.page = .models } label: { Label("Choose a model", systemImage: "arrow.down.circle") }
                        .buttonStyle(.borderedProminent)
                } else if app.idle || app.phase == .listening {
                    Button { app.toggle() } label: {
                        Label(app.idle ? "Start dictation" : "Stop and transcribe", systemImage: app.idle ? "mic.fill" : "stop.fill")
                    }.buttonStyle(.borderedProminent).tint(app.idle ? blue : .red)
                } else { ProgressView().controlSize(.small) }
                if !app.idle { Button("Cancel") { app.cancel() }.keyboardShortcut(.cancelAction) }
            }.controlSize(.large).padding(.top, 3)
        }.padding(.vertical, 24).frame(maxWidth: .infinity)
            .background(LinearGradient(colors: [blue.opacity(0.12), .cyan.opacity(0.035)], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(blue.opacity(0.16)))
        if let last = app.last {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Latest transcript").font(.headline)
                    Spacer()
                    Button { app.copy(last) } label: { Label("Copy", systemImage: "doc.on.doc") }
                    Button { app.clear(last.id) } label: { Image(systemName: "trash") }.help("Delete transcript")
                }
                Text(last.text).textSelection(.enabled).font(.system(size: 15)).lineSpacing(3)
            }.card()
        } else {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(app.settings.shortcutEnabled ? "Toggle shortcut  ·  " + app.chord : "Dictate in other apps").font(.headline)
                    Text("Press once to speak and again to finish. Turn on direct insertion to type at the original cursor.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Settings") { app.page = .settings }
            }.card()
        }
        HStack {
            Label(app.settings.cleanup.rawValue + " cleanup", systemImage: "wand.and.stars")
            Spacer()
            Label(retentionText, systemImage: "clock")
        }.font(.callout).foregroundStyle(.secondary)
    }

    private var hint: String {
        if !app.ready { return "Download a free model once to dictate offline, or connect your own cloud account." }
        if app.phase == .listening { return "Listening for up to three minutes. Stop to finish or cancel to discard." }
        if app.phase == .decoding { return "Transcribing with " + app.modelTitle + "…" }
        if app.phase == .starting { return "Preparing your microphone…" }
        if app.settings.provider != .local { return "Audio will be sent to \(app.settings.provider.rawValue) using your API key." }
        return "Audio stays on this Mac. No audio files are saved."
    }

    @ViewBuilder private var models: some View {
        Picker("Provider", selection: app.binding(\.provider)) {
            ForEach(Provider.allCases, id: \.self) { provider in Text(provider.rawValue).tag(provider) }
        }.labelsHidden().pickerStyle(.segmented).controlSize(.large).disabled(app.busyID != nil)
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
                Text("Each new recording goes to \(provider.rawValue) for transcription. Provider fees and data policies may apply. Your dictionary and history stay on this Mac.")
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
                description: Text(app.settings.retention == 0 ? "History is off. You can enable it in Settings." : "Saved text appears here until it expires."))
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

    @ViewBuilder private var settings: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Enable global toggle shortcut", isOn: app.binding(\.shortcutEnabled)).font(.headline)
            Picker("Shortcut", selection: app.binding(\.shortcut)) {
                ForEach(Shortcut.labels.indices, id: \.self) { i in Text(Shortcut.labels[i]).tag(i) }
            }
            Text("Press once to start, then again to finish. If another app owns the shortcut, try a different one.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            Toggle("Insert directly at the original cursor", isOn: app.binding(\.autoInsert)).font(.headline)
            Text("For shortcut dictation only. If the field or cursor changes, copy the result manually. OpenVoiceKey never pastes over a selection.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if app.settings.autoInsert && !hasAccess {
                Button("Request Accessibility access…") {
                    hasAccess = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                }
            }
        }.card()
        VStack(alignment: .leading, spacing: 10) {
            Text("Local history").font(.headline)
            Picker("Keep text for", selection: app.binding(\.retention)) {
                Text("Off").tag(0); Text("1 day").tag(1); Text("7 days").tag(7); Text("30 days").tag(30)
            }.pickerStyle(.segmented)
            Text("Shortening retention deletes older entries immediately. Off clears saved history and keeps only your latest result in memory until dismissed or you quit.")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            Divider()
            Label("No saved recordings, screen capture or analytics.", systemImage: "lock.shield")
        }.card()
        Button("Show local storage in Finder") { NSWorkspace.shared.open(app.store.root) }
    }
}
