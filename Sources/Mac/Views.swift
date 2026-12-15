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

private extension SoundProfile {
    // Keep the swatches consistent with the listening room.
    var appearance: (detail: String, light: UInt32, mid: UInt32, dark: UInt32) {
        switch self {
        case .luma:     ("Two soft, rounded tones", 0xe3b6ff, 0x8bdce0, 0x8a68c3)
        case .viola:    ("A short bow stroke", 0xf3a5a5, 0x9c6ca2, 0x7c3c43)
        case .vesper:   ("A low, soft bell", 0xffcca5, 0xb87db6, 0x784875)
        case .aurora:   ("Airy layered voices", 0x94ecc4, 0x9786f7, 0x486aad)
        case .parallax: ("Two crossing tones", 0xa9bdff, 0x7f9ee7, 0xb068b5)
        case .prism:    ("A bright, rolled chord", 0xeab3fa, 0xf8d371, 0x79a1d8)
        case .arc:      ("A quick pitch sweep", 0xe1b0ff, 0x7fcace, 0x8654c7)
        case .daybreak: ("A low note opening into harmony", 0xffb499, 0xf4d881, 0x9259a6)
        }
    }
}

private struct SoundSettings: View {
    @ObservedObject var app: Controller
    @Environment(\.colorScheme) private var scheme
    @Environment(\.controlActiveState) private var activity
    @State private var previewCue: Cue?
    @State private var previewTask: Task<Void, Never>?
    @State private var playingPair = false
    private var theme: OVKTheme { OVKTheme(scheme: scheme) }
    private var sound: SoundOptions { app.settings.sound }
    private var current: SoundProfile { sound.profile }
    private var audible: Bool { app.idle && sound.enabled && sound.volume > 0 }

    private func clearPreview() {
        previewTask?.cancel()
        previewTask = nil
        playingPair = false
        previewCue = nil
    }

    private func listen(_ cue: Cue, pair: Bool = false) {
        clearPreview()
        guard audible else { return }
        previewCue = cue
        app.play(cue)
        playingPair = pair
        let original = current
        previewTask = Task { @MainActor in
            do {
                if pair {
                    try await Task.sleep(for: .milliseconds(780))
                    guard audible, current == original else { clearPreview(); return }
                    previewCue = .up
                    app.play(.up)
                }
                try await Task.sleep(for: .milliseconds(400))
                playingPair = false
                previewCue = nil
            } catch { return }
        }
    }

    private func select(_ pack: SoundProfile) {
        if pack != current { app.update(\.sound.profile, pack) }
        if current == pack { listen(.down) }
    }

    private func swatch(_ pack: SoundProfile, size: CGFloat) -> some View {
        let a = pack.appearance
        return Circle()
            .fill(RadialGradient(colors: [OVKTheme.rgb(a.light), OVKTheme.rgb(a.mid), OVKTheme.rgb(a.dark)],
                                 center: UnitPoint(x: 0.27, y: 0.22), startRadius: 0, endRadius: size * 0.81))
            .overlay(Circle().strokeBorder(.white.opacity(0.24)))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private func tile(_ pack: SoundProfile) -> some View {
        let selected = current == pack
        let border = RoundedRectangle(cornerRadius: OVKTheme.rowRadius, style: .continuous)
        return Button { select(pack) } label: {
            HStack(spacing: 7) {
                swatch(pack, size: 17)
                Text(pack.rawValue).fontWeight(selected ? .semibold : .regular).lineLimit(1)
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(theme.accent)
                }
            }
            .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 34)
            .background(selected ? theme.selected : theme.control.opacity(0.65), in: border)
            .overlay(border.strokeBorder(selected ? theme.accent : .clear))
            .contentShape(border)
        }
        .buttonStyle(.plain)
        .help(pack.appearance.detail)
        .accessibilityLabel(pack.rawValue + (pack == .standard ? ", default" : ""))
        .accessibilityValue(pack.appearance.detail)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var library: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 11) {
                swatch(current, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        Text(current.rawValue).font(.title3.weight(.semibold))
                        if current == .standard {
                            Text("Default").font(.caption.weight(.medium)).foregroundStyle(theme.accent)
                                .padding(.horizontal, 6).padding(.vertical, 2).background(theme.selected, in: Capsule())
                        }
                    }
                    Text(current.appearance.detail).font(.callout).foregroundStyle(theme.secondary)
                }
                Spacer()
                Button { listen(.down, pair: true) } label: {
                    Label("Start + stop", systemImage: playingPair ? "waveform" : "play.fill")
                }.controlSize(.large).disabled(!audible)
                    .accessibilityLabel("Preview Start and Stop")
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 4), spacing: 7) {
                ForEach(SoundProfile.allCases, id: \.self) { tile($0) }
            }
        }.card()
    }

    private var controls: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Toggle("Play sounds", isOn: app.binding(\.sound.enabled)).toggleStyle(.switch)
                Spacer(minLength: 16)
                Image(systemName: audible ? "speaker.wave.2" : "speaker.slash").foregroundStyle(theme.secondary)
                Slider(value: app.binding(\.sound.volume), in: 0...1, onEditingChanged: { active in
                    if active { clearPreview() } else { listen(.down) }
                }).accessibilityLabel("Sound volume").frame(maxWidth: 210).disabled(!sound.enabled)
                Text("\(Int((sound.volume * 100).rounded()))%").monospacedDigit().frame(width: 40, alignment: .trailing)
            }
            Divider()
            HStack(spacing: 6) {
                ForEach(Cue.allCases, id: \.self) { cue in
                    Button { listen(cue) } label: {
                        VStack(spacing: 6) {
                            Image(systemName: previewCue == cue ? "waveform" : cue.symbol).frame(height: 16)
                                .foregroundStyle(theme.accent)
                            Text(cue.rawValue).font(.callout).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(previewCue == cue ? theme.selected : theme.control.opacity(0.55),
                                    in: RoundedRectangle(cornerRadius: OVKTheme.rowRadius))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Preview " + cue.rawValue).accessibilityLabel("Preview " + cue.rawValue)
                }
            }.disabled(!audible)
            Toggle("Play a sound for longer waits", isOn: app.binding(\.sound.processing))
                .frame(maxWidth: .infinity, alignment: .leading).disabled(!sound.enabled)
        }.card()
    }

    var body: some View {
        VStack(spacing: 14) {
            library
            controls
        }
        .onChange(of: app.idle) { _, idle in if !idle { clearPreview() } }
        .onChange(of: activity) { _, state in if state == .inactive { clearPreview() } }
        .onChange(of: sound.enabled) { _, _ in clearPreview() }
        .onDisappear { clearPreview() }
    }
}

// A scale drawing of the target display. Only the real panel moves.
private struct PlacementDiagram: View {
    @ObservedObject var app: Controller
    let screen: NSScreen
    @StateObject private var demo = BadgeDisplay()

    var body: some View {
        let options = app.settings.badge
        let layout = screen.indicatorLayout(options, message: false)
        let rect = screen.frame
        let frame = layout.frame
        GeometryReader { proxy in
            let ratio = min(proxy.size.width / rect.width, proxy.size.height / rect.height)
            let bar = max(screen.safeAreaInsets.top, rect.maxY - screen.visibleFrame.maxY)
            let x = (frame.midX - rect.minX) * ratio
            let y = (rect.maxY - frame.midY) * ratio
            ZStack(alignment: .top) {
                LinearGradient(colors: [OVKTheme.rgb(0xC59977), OVKTheme.rgb(0x686182), OVKTheme.rgb(0x242538)],
                               startPoint: .bottomLeading, endPoint: .topTrailing)
                Circle().fill(.white.opacity(0.12)).scaleEffect(1.34).offset(x: -rect.width * ratio * 0.26, y: rect.height * ratio * 0.47)
                Rectangle().fill(.white.opacity(0.2)).frame(height: bar * ratio)
                if let camera = screen.indicatorCamera {
                    UnevenRoundedRectangle(bottomLeadingRadius: 2, bottomTrailingRadius: 2)
                        .fill(.black).frame(width: camera.width * ratio, height: camera.height * ratio)
                        .position(x: (camera.midX - rect.minX) * ratio, y: camera.height * ratio / 2)
                }
                if screen.visibleFrame.minY > rect.minY {
                    Capsule().fill(.white.opacity(0.16))
                        .frame(width: rect.width * ratio * 0.46, height: (screen.visibleFrame.minY - rect.minY) * ratio * 0.68)
                        .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 2)
                }
                RecordingBadge(app: app, miniature: true, display: demo)
                    .frame(width: frame.width, height: frame.height)
                    .scaleEffect(ratio).position(x: x, y: y)
            }
            .frame(width: rect.width * ratio, height: rect.height * ratio)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.14)))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: layout, initial: true) { _, value in
            demo.preview = true
            demo.options = options
            demo.layout = value
        }
        .onChange(of: options) { _, value in demo.options = value }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Position on your display")
        .accessibilityValue(options.placement.rawValue)
    }
}

// A mic-off development comparison uses the same view as the desktop panel.
// Keep the four designs in sync so changing amplitude doesn't bias a choice.
private struct SideSample: View {
    let app: Controller
    let choice: SideBalance
    @StateObject private var demo = BadgeDisplay()
    var body: some View {
        let frame = CGRect(x: 0, y: 0, width: 392, height: 38)
        ZStack(alignment: .top) {
            LinearGradient(colors: [OVKTheme.rgb(0xACA28E), OVKTheme.rgb(0x817A72), OVKTheme.rgb(0xACA28E)],
                           startPoint: .leading, endPoint: .trailing)
            RecordingBadge(app: app, miniature: true, display: demo)
                .frame(width: frame.width, height: frame.height)
        }
        .frame(maxWidth: .infinity).frame(height: 55)
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .allowsHitTesting(false)
        .onAppear {
            demo.layout = IndicatorLayout(frame: frame, overlap: 0, extensionWidth: 86)
            demo.options.placement = .sides
            demo.balance = choice
            demo.preview = true
        }
    }
}

private struct IndicatorSettings: View {
    @ObservedObject var app: Controller
    @Environment(\.colorScheme) private var scheme
    @State private var screenRevision = 0
    private var theme: OVKTheme { OVKTheme(scheme: scheme) }
    private var selected: IndicatorPlacement { app.settings.badge.placement }
    private var screen: NSScreen? {
        if app.settings.badge.position == .custom, let id = app.settings.badge.displayID,
           let match = NSScreen.screens.first(where: { $0.identifierNumber == id }) { return match }
        return NSScreen.main ?? NSScreen.screens.first
    }

    private var placementChoices: some View {
        VStack(spacing: 4) {
            ForEach(IndicatorPlacement.allCases, id: \.self) { choice in
                let active = selected == choice
                Button { app.choosePlacement(choice) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: choice == .drop ? "arrow.down.to.line" :
                            choice == .sides ? "arrow.left.and.right" : choice == .bottom ? "rectangle.bottomhalf.inset.filled" : "arrow.up.and.down.and.arrow.left.and.right")
                            .frame(width: 20)
                        Text(choice.rawValue).fontWeight(active ? .semibold : .regular)
                        Spacer(minLength: 4)
                        if active { Image(systemName: "checkmark").font(.callout.bold()) }
                    }
                    .foregroundStyle(active ? theme.accent : theme.ink)
                    .padding(.horizontal, 11).frame(minHeight: 37)
                    .background(active ? theme.selected : .clear, in: RoundedRectangle(cornerRadius: 9))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(choice.rawValue)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }

    var body: some View {
        if let selected = app.sideBalance, app.canCompareSides {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Both sides").font(.headline)
                    Label("Preview only", systemImage: "mic.slash").foregroundStyle(theme.secondary).font(.callout)
                    Spacer()
                    Button("Done") { app.preview(false) }
                }
                ForEach(SideBalance.allCases, id: \.self) { choice in
                    let active = choice == selected
                    Button { app.compareSides(choice) } label: {
                        HStack(spacing: 10) {
                            Text(choice.letter).font(.caption.bold()).frame(width: 22, height: 22)
                                .background(active ? theme.selected : .primary.opacity(0.06), in: Circle())
                            Text(choice.rawValue).font(.callout.weight(.medium))
                                .frame(width: 82, alignment: .leading)
                            SideSample(app: app, choice: choice)
                                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(active ? theme.accent : .clear, lineWidth: 2))
                        }.foregroundStyle(active ? theme.accent : theme.ink)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Preview \(choice.letter), \(choice.rawValue)")
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }.card()
        } else {
            controls
        }
    }

    @ViewBuilder private var controls: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Position").font(.headline)
                Spacer()
                if selected == .sides && app.canCompareSides && screen?.indicatorLayout(app.settings.badge, message: false).hasSides == true {
                    Button("Compare") { app.compareSides(.low) }
                        .buttonStyle(.plain).foregroundStyle(theme.accent).padding(.trailing, 10)
                }
                Button {
                    app.preview(!app.previewing)
                } label: {
                    Label(app.previewing ? "Hide preview" : selected == .custom ? "Move on screen" : "Show on screen",
                          systemImage: app.previewing ? "eye.slash" : "eye")
                }.buttonStyle(.plain).foregroundStyle(theme.accent)
                    .help("Preview with the microphone off")
            }
            HStack(spacing: 18) {
                if let screen {
                    PlacementDiagram(app: app, screen: screen).id(screenRevision)
                        .frame(height: 242)
                }
                placementChoices.frame(width: 181)
            }.onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
                screenRevision += 1
            }
            if selected == .custom {
                Label("Drag the pill anytime, including after dictation.", systemImage: "hand.draw")
                    .font(.callout).foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
            } else if selected == .sides && screen?.indicatorLayout(app.settings.badge, message: false).hasSides != true {
                Text("This display has no room beside the camera. It uses Drop down.")
                    .font(.callout).foregroundStyle(theme.secondary)
            }
        }.card()
        HStack {
            Text(app.menuIconAvailable ? "Menu bar icon" : "Menu bar icon hidden").fontWeight(.medium)
            Spacer(minLength: 4)
            if app.menuIconAvailable {
                Menu {
                    Picker("Menu bar icon", selection: app.binding(\.badge.menuIcon)) {
                        ForEach(MenuIcon.allCases, id: \.self) { icon in
                            Label { Text(icon.rawValue) } icon: {
                                Image(nsImage: icon.image).renderingMode(.template)
                            }.tag(icon)
                        }
                    }.pickerStyle(.inline).labelsHidden()
                } label: {
                    Label { Text(app.settings.badge.menuIcon.rawValue) } icon: {
                        Image(nsImage: app.settings.badge.menuIcon.image).renderingMode(.template)
                    }
                }.fixedSize().accessibilityLabel("Menu bar icon").accessibilityValue(app.settings.badge.menuIcon.rawValue)
            }
            if !app.menuIconAvailable {
                Button("Restore icon") { app.resetStatusItem?() }
                if let url = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension") {
                    Button("Menu Bar Settings…") { NSWorkspace.shared.open(url) }
                }
            }
        }.card()
        if !app.menuIconAvailable {
            Text("Allow OpenVoiceKey in Menu Bar settings. The Dock icon stays available.")
                .font(.callout).foregroundStyle(theme.secondary)
        }
    }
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
    @State private var choosingModel = false
    @State private var pendingModel: String?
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
            if app.page != .setup && app.page != .shortcutGuide {
                navigation
                Divider()
            }
            VStack(spacing: 0) {
                if app.page != .setup { header }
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
                        }.disabled(!app.idle && app.page != .history && !(app.page == .setup && app.practice == .recording))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 28).padding(.top, 4).padding(.bottom, 22)
                    }.id(app.page.rawValue + app.preferences.rawValue + String(app.setupStep.rawValue))
                }
                if app.page != .models || app.settings.provider != .local {
                    transferFooter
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
            if next == .setup || next == .settings { app.refreshAccess() }
            pendingModel = nil
            if next != .models && next != .prompts { choosingModel = false }
            if next != .dictionary { app.spelling.leaveDictionary() }
        }
        .onChange(of: app.canPracticeTyping) { _, allowed in
            if !allowed { app.practiceTyping = false }
        }
        .onChange(of: app.setupStep) { _, _ in pendingModel = nil }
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
            if !app.setupReady {
                category(.setup)
            }
            category(.settings)
        }.padding(.horizontal, 12).padding(.vertical, 18).frame(width: 164)
            .background(theme.rail)
    }

    private var settingsSections: some View {
        Picker("Settings section", selection: $app.preferences) {
            ForEach(PreferencesPage.allCases, id: \.self) { group in
                Text(group.title).tag(group)
            }
        }
        .labelsHidden().pickerStyle(.segmented).controlSize(.large)
        .padding(.horizontal, 28).padding(.bottom, 18)
        .disabled(!app.idle)
    }

    private var title: String {
        if app.page == .shortcutGuide { return "Shortcut setup" }
        if app.page == .setup { return "Set up dictation" }
        if app.page == .prompts { return "System prompt" }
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
                Button { app.beginSetup() } label: { Label("Setup", systemImage: "checklist") }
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
            } else if app.page == .models && choosingModel {
                Button("Back to Setup") { app.beginSetup(.model) }
            } else if app.page == .history && !app.history.isEmpty {
                Button("Clear history…", role: .destructive) { deletingAll = true }.disabled(!app.idle)
            } else if app.page == .prompts {
                Button { app.page = .models } label: { Label("Models", systemImage: "chevron.left") }
            } else if app.page == .models && app.settings.provider == .local {
                Button(app.checkingCatalog ? "Checking…" : "Check for updates") { app.refresh() }
                    .disabled(app.transfersBusy || !app.idle)
            }
        }.padding(.horizontal, 28).frame(height: 76)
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

    @ViewBuilder private var transferFooter: some View {
        ForEach(app.downloads.active) { job in
            Divider()
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.circle").foregroundStyle(accent)
                Text(job.model.title).fontWeight(.medium)
                transferProgress(job)
                cancelTransfer(job)
            }.padding(.horizontal, 24).padding(.vertical, 8)
        }
        let focus = pendingModel ?? app.settings.localID
        let failed = app.failedModels.first { $0.id == focus } ?? app.failedModels.first
        if let model = failed, let reason = app.downloads.errors[model.id] {
            Divider()
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.circle").foregroundStyle(accent)
                Text(model.title + " · " + reason).font(.callout).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if app.settings.provider == .local {
                    Button("Retry") { app.download(model) }.disabled(!app.canDownload)
                        .accessibilityLabel("Retry " + model.title)
                }
                Button { app.clearDownloadError(model.id) } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).accessibilityLabel("Dismiss download error for " + model.title)
            }.padding(.horizontal, 24).padding(.vertical, 8)
        }
    }

    private func cancelTransfer(_ job: ModelTransfers.Item) -> some View {
        Button("Cancel") { app.cancelDownload(job.id) }.disabled(job.progress >= 1)
            .accessibilityLabel("Cancel download of " + job.model.title)
    }

    private func transferProgress(_ job: ModelTransfers.Item) -> some View {
        HStack(spacing: 10) {
            if job.progress > 0 && job.progress < 1 {
                ProgressView(value: job.progress).tint(accent)
            } else {
                ProgressView().controlSize(.small)
                Spacer(minLength: 0)
            }
            Text(job.label).font(.callout).monospacedDigit().foregroundStyle(theme.secondary).fixedSize()
        }.accessibilityElement(children: .ignore)
            .accessibilityLabel(job.model.title + " download").accessibilityValue(job.label)
    }

    private var setupReadyForNext: Bool {
        switch app.setupStep {
        case .microphone: return app.microphoneReady
        case .model:
            let selected = pendingModel ?? app.pendingDownload?.id ?? app.settings.localID
            if app.settings.provider != .local { return app.ready }
            return (app.ready && selected == app.settings.localID) || app.downloads[selected] != nil
        case .output: return true
        case .accessibility: return hasAccess
        case .hotkey: return !app.settings.output.inserts || app.scope == .global
        case .test: return app.setupReady
        }
    }

    private var stepIcon: String {
        switch app.setupStep {
        case .microphone: return "mic"
        case .model: return "waveform"
        case .output: return "text.cursor"
        case .accessibility: return "hand.raised"
        case .hotkey: return "keyboard"
        case .test: return app.trial.passed ? "checkmark.circle" : "checklist"
        }
    }

    private var setup: some View {
        let current = app.setupStep
        let review = current == .test && app.upgradeReview
        return VStack(alignment: .leading, spacing: current == .model || current == .test ? 15 : 22) {
            HStack {
                Text(review ? "OpenVoiceKey \(app.setupVersion)" : "Setup · \(current.number) of \(SetupStep.steps.count)")
                    .font(.callout.weight(.medium)).foregroundStyle(theme.secondary)
                if !review {
                    ProgressView(value: Double(current.number), total: Double(SetupStep.steps.count))
                        .frame(width: 105).tint(accent).accessibilityLabel("Setup progress")
                }
                Spacer()
                Button("Set up later") { app.page = .dictate }.buttonStyle(.plain).foregroundStyle(theme.secondary).disabled(!app.idle)
            }
            HStack(spacing: 14) {
                Image(systemName: stepIcon).font(.system(size: 23, weight: .medium))
                    .foregroundStyle(accent).frame(width: 48, height: 48)
                    .background(theme.selected, in: RoundedRectangle(cornerRadius: 14))
                Text(current == .test ? practiceHeading : current.title).font(.system(size: 25, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: current == .model || current == .test ? 12 : 16) {
                switch current {
                case .microphone: microphoneChoice
                case .model: speechChoice
                case .output: outputChoice
                case .accessibility: typingPermission
                case .hotkey: hotkeyChoice
                case .test: practice
                }
            }.card(current == .output ? 8 : current == .model ? 15 : 19)
            HStack {
                if review {
                    Button("Review setup") { app.beginSetup() }
                } else if current != .microphone {
                    Button("Back") { app.setupNext(-1) }
                }
                Spacer()
                if current == .test {
                    if app.canFinishSetup {
                        Button("Finish setup") { app.finishSetup(confirmLogin: true) }
                            .buttonStyle(.borderedProminent).tint(primaryButton)
                    } else {
                        Button(app.noLocalModel ? "Review model" : "Review setup") { app.beginSetup(app.requiredSetup ?? .microphone) }
                    }
                } else if current == .accessibility && !hasAccess {
                    Button(accessTitle) { app.requestInsertion() }
                        .buttonStyle(.borderedProminent).tint(primaryButton)
                } else if setupReadyForNext {
                    Button("Continue") { app.setupNext(1) }
                        .buttonStyle(.borderedProminent).tint(primaryButton)
                }
            }.controlSize(.large).disabled(!app.idle)
        }.frame(maxWidth: current == .model || current == .test ? 620 : 560).frame(maxWidth: .infinity)
            .padding(.vertical, current == .model || current == .test ? 18 : 32).frame(minHeight: 540)
    }

    // The face is ours. Keep macOS menu tracking, keyboard selection,
    // checkmarks, type-ahead and accessibility for the actual popup.
    private func choice<Value: Hashable, Rows: View>(_ title: String, current: String, icon: String,
                  selection: Binding<Value>, @ViewBuilder rows: () -> Rows) -> some View {
        HStack(spacing: 12) {
            Text(title).fontWeight(.medium)
            Spacer(minLength: 2)
            Menu {
                Picker(title, selection: selection) { rows() }.pickerStyle(.inline).labelsHidden()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: icon).foregroundStyle(accent)
                    Text(current).lineLimit(1).truncationMode(.middle).foregroundStyle(theme.ink)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down").font(.caption.bold()).foregroundStyle(theme.secondary)
                }
                .padding(.horizontal, 11).frame(height: 32)
                .background(theme.control, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(stroke))
                .contentShape(Rectangle())
            }.menuStyle(.borderlessButton).menuIndicator(.hidden)
                .frame(maxWidth: 315).accessibilityLabel(title).accessibilityValue(current).help(current)
        }
    }

    private var outputMenu: some View {
        choice("After dictation", current: app.settings.output.title, icon: "text.cursor", selection: app.binding(\.output)) {
            ForEach(Destination.allCases, id: \.self) { Text($0.title).tag($0) }
        }
    }

    private var closeChoice: some View {
        HStack(spacing: 12) {
            Text("On window close").fontWeight(.medium)
            Spacer(minLength: 4)
            Picker("On window close", selection: app.binding(\.onClose)) {
                ForEach(WindowCloseAction.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().pickerStyle(.segmented).fixedSize()
        }.help("The red close button and ⌘W use this setting. ⌘Q always quits.")
    }

    @ViewBuilder private var microphoneChoice: some View {
        if app.micAccess == .authorized {
            choice("Microphone", current: app.inputs.label(app.settings.microphoneUID), icon: "mic", selection: app.binding(\.microphoneUID)) {
                Text(app.inputs.label(nil)).tag(nil as String?)
                ForEach(app.inputs.devices) { input in Text(input.name).tag(Optional(input.id)) }
                if let uid = app.settings.microphoneUID, !app.inputs.contains(uid) {
                    Text("Unavailable microphone").tag(Optional(uid))
                }
            }.disabled(app.inputs.devices.isEmpty)
            if !app.microphoneReady {
                Label("Reconnect your microphone or choose another.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(accent)
            } else if app.page == .setup {
                Label("Microphone access allowed · Not recording", systemImage: "checkmark.circle")
                    .font(.callout).foregroundStyle(theme.secondary)
            }
        } else if app.micAccess == .restricted {
            Label("This Mac restricts microphone access.", systemImage: "lock")
        } else {
            Text(app.micAccess == .denied
                 ? "Turn on OpenVoiceKey in Privacy & Security → Microphone."
                 : "Allow access to choose a microphone. Recording starts only when you dictate.")
                .fixedSize(horizontal: false, vertical: true)
            Button(app.requestingMic ? "Waiting…" : app.micAccess == .denied ? "Open Microphone Settings" : "Allow microphone") {
                app.requestMicrophone()
            }.buttonStyle(.borderedProminent).tint(primaryButton).controlSize(.large).disabled(app.requestingMic)
        }
    }

    private func modelDescription(_ model: SpeechModel) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(model.title).font(.headline)
                if model.recommended {
                    Text("Recommended").font(.caption.weight(.semibold)).foregroundStyle(accent)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(theme.selected, in: Capsule())
                }
            }
            Text(model.guide).font(.callout).foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .combine)
    }

    private func modelSize(_ model: SpeechModel) -> some View {
        Text(model.size).font(.callout.monospacedDigit().weight(.medium)).foregroundStyle(theme.secondary)
            .fixedSize().accessibilityLabel("Download size " + model.size)
    }

    private var localModelsTitle: some View {
        HStack {
            Label("Free · Runs on this Mac", systemImage: "laptopcomputer")
            Spacer()
            Label("Smallest first", systemImage: "arrow.up").labelStyle(.titleAndIcon)
        }.font(.callout.weight(.medium)).foregroundStyle(theme.secondary)
    }

    private func modelChoice(_ model: SpeechModel, selected: Bool) -> some View {
        Button {
            pendingModel = model.id
            if app.installed(model) { app.chooseInstalled(model) }
            else if app.downloads[model.id] != nil { app.selectTransfer(model) }
        } label: {
            HStack(spacing: 11) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17)).foregroundStyle(selected ? accent : theme.secondary)
                modelDescription(model)
                Spacer(minLength: 4)
                modelSize(model)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(selected ? theme.selected : .clear, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? accent.opacity(0.75) : theme.rule))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!app.canDownload && !app.installed(model) && app.downloads[model.id] == nil)
            .accessibilityLabel(model.title + (model.recommended ? ", recommended. " : ". ") + model.guide + " " + model.size)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var speechChoice: some View {
        if app.settings.provider == .local {
            localModelsTitle.padding(.horizontal, 3)
            let selectedID = pendingModel ?? app.pendingDownload?.id ?? app.settings.localID
            VStack(spacing: 6) {
                ForEach(app.catalog.byDownloadSize) { model in
                    modelChoice(model, selected: model.id == selectedID)
                }
            }
            if let model = app.catalog.models.first(where: { $0.id == selectedID }) {
                HStack {
                    Button("Other providers…") { choosingModel = true; app.page = .models }
                        .buttonStyle(.plain).foregroundStyle(accent)
                    Spacer()
                    if app.downloads[model.id] != nil {
                        Text("You can continue setup.").font(.callout).foregroundStyle(theme.secondary)
                    } else if app.installed(model) {
                        Label("Ready offline", systemImage: "checkmark.circle").foregroundStyle(theme.secondary)
                    } else if app.downloads.errors[model.id] == nil {
                        Button("Download from Hugging Face · " + model.size) { app.download(model) }
                            .buttonStyle(.borderedProminent).tint(primaryButton).disabled(!app.canDownload)
                    }
                }.controlSize(.large).frame(minHeight: 32)
            }
        } else {
            Label(providerText, systemImage: "cloud").font(.headline)
            Text("Recordings go to this provider after Stop in parts of up to 3 minutes. Fees and provider data policies apply.")
            Button("Manage provider…") { choosingModel = true; app.page = .models }
        }
    }

    // Each choice is visible. Permission is a separate, conditional step.
    private var outputChoice: some View {
        VStack(spacing: 3) {
            outputRow(.cursor, "text.cursor", "Type in the active app", "Put text where you’re typing when you stop.")
            outputRow(.both, "doc.on.doc", "Type and copy", "Also keep a copy on the Mac clipboard.")
            outputRow(.clipboard, "clipboard", "Copy to clipboard", "Paste it yourself with ⌘V.")
            outputRow(.review, "text.alignleft", "Review here", "Read the result before you copy it.")
            outputRow(.secondary, "square.stack", "Second clipboard", "Keep one result in memory without replacing your clipboard.")
        }
    }

    private func outputRow(_ mode: Destination, _ symbol: String, _ name: String, _ hint: String) -> some View {
        let selected = app.settings.output == mode
        return Button { app.update(\.output, mode) } label: {
            HStack(spacing: 13) {
                Image(systemName: symbol).font(.system(size: 17)).frame(width: 23)
                    .foregroundStyle(selected ? accent : theme.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).fontWeight(.semibold)
                    Text(hint).font(.callout).foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 5)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17)).foregroundStyle(selected ? accent : theme.secondary)
            }.padding(.horizontal, 13).padding(.vertical, 11)
            .background(selected ? theme.selected : .clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(name).accessibilityHint(hint)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var accessTitle: String { app.accessRequested ? "Open Accessibility" : "Allow Accessibility…" }

    @ViewBuilder private var typingPermission: some View {
        if hasAccess {
            Label("Accessibility is on", systemImage: "checkmark.circle.fill")
                .font(.headline).foregroundStyle(accent)
            Text("Your words can go straight into the active text box.").foregroundStyle(theme.secondary)
        } else {
            Text("Accessibility lets OpenVoiceKey control other apps to type your dictation into the active text box.")
                .fixedSize(horizontal: false, vertical: true).lineSpacing(2)
            Divider()
            HStack(spacing: 16) {
                ApplicationReference().frame(width: 54, height: 54)
                    .padding(7).background(theme.selected, in: RoundedRectangle(cornerRadius: 15))
                    .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(accent.opacity(0.7),
                            style: StrokeStyle(lineWidth: 1, dash: [4, 4])).allowsHitTesting(false))
                    .help("Drag OpenVoiceKey into the Accessibility list")
                VStack(alignment: .leading, spacing: 5) {
                    Text("Turn on OpenVoiceKey in System Settings.").font(.headline)
                    Text("If it’s missing, drag this icon into the Accessibility list.")
                        .foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
                    if app.accessRequested {
                        Button("Show in Finder") { app.revealApplication() }
                            .buttonStyle(.plain).foregroundStyle(accent).font(.callout)
                    }
                }
            }
        }
    }

    @ViewBuilder private var loginChoice: some View {
        Toggle("Open at login", isOn: Binding(get: { app.loginSelected }, set: app.chooseLogin))
            .toggleStyle(.switch).controlSize(.small).frame(maxWidth: .infinity, alignment: .leading)
            .help("Start OpenVoiceKey when you sign in to this Mac.")
        if app.loginStatus == .requiresApproval && app.loginSelected {
            Button("Allow in Login Items…") { app.openLoginSettings() }
                .buttonStyle(.plain).foregroundStyle(accent)
        }
    }

    private var activationChoice: some View {
        HStack(spacing: 12) {
            Picker("Mode", selection: app.binding(\.activation)) {
                ForEach(Activation.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).fixedSize().disabled(!app.settings.supportsHold || app.tryingShortcut)
            Text(!app.settings.supportsHold ? "This key only toggles." :
                    app.hold ? "Hold to talk. Release to finish." : "Tap to start. Tap again to finish.")
                .font(.callout).foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var hotkeyChoice: some View {
        HStack {
            Text("Hotkey").fontWeight(.medium)
            shortcutMenu
            Spacer()
            Button("Record shortcut…") { recordingKey = true }
        }
        activationChoice
        Divider()
        if app.scope == .off {
            Button("Enable " + app.chord) { app.enableShortcut() }
                .buttonStyle(.borderedProminent).tint(primaryButton).controlSize(.large)
        } else if app.scope == .local {
            accessRow
        } else {
            Label("Hotkey enabled · All apps", systemImage: "checkmark.circle")
        }
        if !app.holdingModifier && app.settings.chosenShortcut?.modifiers == 0 {
            Text("This key replaces its usual action while enabled.").foregroundStyle(accent)
        }
        if !app.settings.output.inserts && app.scope == .off {
            Text("You can also start with the microphone button.").font(.callout).foregroundStyle(theme.secondary)
        } else if app.settings.output.inserts && app.scope != .global {
            Button("Use the microphone button and review here") { app.update(\.output, Destination.review) }
                .buttonStyle(.plain).foregroundStyle(accent)
        }
    }

    private var practiceHeading: String {
        if app.practice.active { return "Try a voice test" }
        if case .result = app.practice { return "Your test dictation" }
        if app.tryingShortcut && app.trial.passed { return "Hotkey test passed" }
        if app.downloadingSelection { return "Finishing your download" }
        if app.setupReady { return "You’re all set" }
        return "Try dictation"
    }

    @ViewBuilder private var practice: some View {
        if app.practice == .off {
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 9) {
                GridRow { Text("Microphone").foregroundStyle(theme.secondary); Text(app.inputs.label(app.settings.microphoneUID)) }
                GridRow { Text("Speech model").foregroundStyle(theme.secondary); Text(providerText) }
                GridRow { Text("After dictation").foregroundStyle(theme.secondary); Text(app.settings.output.title) }
                GridRow {
                    Text("Hotkey").foregroundStyle(theme.secondary)
                    Text(app.scope == .off ? "Off" : app.chord + " · " + app.settings.activation.rawValue).fontWeight(.medium)
                }
            }
            Divider()
            closeChoice
            loginChoice
            Divider()
            if app.tryingShortcut {
                HStack {
                    Label("Hotkey test · Microphone off", systemImage: "keyboard").font(.headline)
                    Spacer()
                    Button("End test") { app.setTryMode(false) }
                }
                Text(app.testingHold ? "Release the key to finish." :
                        app.trial.passed ? "Your hotkey works in another app." :
                        app.scope == .local ? (app.tapCount > 0 ? "Key detected in this window only." : "Try \(app.chord) here. This window only.") :
                        (app.hold ? "Hold \(app.chord) in another app, then release." :
                            "In another app, tap \(app.chord) twice · \(min(2,app.trial.external)) of 2"))
                if let cursor = app.cursorTest {
                    Label(cursor ? "Text box detected" : "Click in a text box and try again.",
                          systemImage: cursor ? "checkmark.circle" : "text.cursor").foregroundStyle(theme.secondary)
                }
            } else if app.scope != .off {
                HStack {
                    Label("Hotkey only", systemImage: "keyboard")
                    Text("Microphone off").font(.callout).foregroundStyle(theme.secondary)
                    Spacer()
                    Button("Test hotkey") { app.setTryMode(true) }
                }
            }
            if app.canPractice {
                HStack {
                    Label("Voice test", systemImage: "waveform")
                    Text("On this Mac · No history").font(.callout).foregroundStyle(theme.secondary)
                    Spacer()
                    Button("Try dictation") { app.armPractice() }
                }
            } else if app.settings.provider != .local {
                Button("Choose a local model to try a private voice test") {
                    choosingModel = true
                    app.page = .models
                }
            }
        } else {
            voicePractice
        }
    }

    @ViewBuilder private var voicePractice: some View {
        switch app.practice {
        case .armed, .recording:
            let recording = app.practice == .recording
            Label(recording ? (app.phase == .listening ? "Listening · \(app.time)" : app.statusText) : "Microphone off",
                  systemImage: recording ? "waveform" : "mic.slash").font(.headline).foregroundStyle(accent)
            Text("“Let’s meet at the café tomorrow.”").font(.system(size: 20, weight: .medium)).textSelection(.enabled)
            if !recording {
                Text(app.scope == .off ? "Click Start test, say the example or your own words, then click Stop." :
                        app.hold ? "Hold \(app.chord), speak when Test appears, then release." :
                            "Tap \(app.chord), say the example or your own words, then tap again.")
                if app.canPracticeTyping {
                    Toggle("Also try typing in another app", isOn: $app.practiceTyping)
                    if app.practiceTyping {
                        Text("Click an empty text box in another app. Start and stop there with \(app.chord). Paste may use the clipboard.")
                            .font(.callout).foregroundStyle(theme.secondary)
                    }
                }
            }
            Text("Local test · Up to 20 seconds · No history or cloud editing")
                .font(.callout).foregroundStyle(theme.secondary)
            HStack {
                Button("Cancel test") { app.endPractice() }
                Spacer()
                if !recording && !app.practiceTyping {
                    Button("Start test") { app.toggle() }.buttonStyle(.borderedProminent).tint(primaryButton)
                } else if app.phase == .listening {
                    Button("Stop") { app.toggle() }.buttonStyle(.borderedProminent).tint(primaryButton)
                }
            }.controlSize(.large)
        case .result(let text, let delivery):
            Label("Transcription successful", systemImage: "checkmark.circle.fill")
                .font(.headline).foregroundStyle(accent)
            Text(text).font(.title3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Divider()
            switch delivery {
            case .preview: Text("Only shown here. This sample clears when you leave Setup.")
            case .requested:
                HStack {
                    Text("Did the text appear in the other app?")
                    Spacer()
                    Button("Yes") { app.confirmPracticeTyping(true) }
                    Button("No") { app.confirmPracticeTyping(false) }
                }
            case .unavailable: Text("Couldn’t verify typing. Use the hotkey in an empty text box and check Accessibility.")
            case .confirmed: Label("Typing confirmed", systemImage: "checkmark.circle")
            case .missed: Text("Check the text box and Accessibility permission. Check for a delayed paste before trying again.")
            }
            HStack {
                Button("Back to tests") { app.endPractice() }
                if delivery == .missed || delivery == .unavailable {
                    Button("Review typing setup") { app.beginSetup(.output) }
                }
                Spacer()
                Button("Try again") { app.armPractice() }
            }
        case .off: EmptyView()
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
                    Text("Hotkey").foregroundStyle(theme.secondary)
                    shortcutMenu
                    Text(app.scope == .off ? "Off" : app.settings.activation.rawValue + " · " + app.scope.rawValue)
                        .font(.callout).foregroundStyle(theme.secondary)
                    if app.scope == .off { Button("Enable") { app.enableShortcut() } }
                }
            }
            if !subtitle.isEmpty {
                Text(subtitle).foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.multilineTextAlignment(app.last == nil ? .center : .leading)
    }

    private var headline: String {
        if app.tryingShortcut { return app.tapCount == 0 ? (app.hold ? "Hold " : "Tap ") + app.chord : "Hotkey detected" }
        if app.idle && app.noLocalModel { return app.downloadingSelection ? "Getting " + providerText + " ready" : "Choose a model" }
        if app.idle && !app.canRecord { return "Finish setup" }
        if app.idle { return "Start dictation" }
        return app.statusText + (app.phase == .listening ? "" : "…")
    }

    private var subtitle: String {
        if app.tryingShortcut { return "Mic off · Click the keyboard to finish." }
        if app.idle && app.noLocalModel { return app.downloadingSelection ? "You can dictate once the download finishes." : "Open Models to download or choose an installed model." }
        if app.idle && !app.canRecord { return app.microphoneReady ? "Choose a speech model." : "Check your microphone." }
        if app.confirmingCancel { return "Press Esc again to cancel this dictation." }
        if app.phase == .listening { return app.recordingByHold ? "Release to finish · Esc twice to discard" : "Stop to finish · Esc twice to discard" }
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
        else if app.idle && app.noLocalModel { app.page = .models }
        else if !app.canRecord && app.idle { app.beginSetup(app.requiredSetup ?? .microphone) }
        else if app.phase == .decoding || app.phase == .starting { app.cancel() }
        else { app.toggle() }
    }

    private var shortcutMenu: some View {
        Menu {
            Button(app.scope == .global && !app.holdingModifier ? "Try Right Option…" : "Right Option") { app.useRightOption() }
            Button("Option + Space") { app.chooseSimpleKey(Shortcut.optionSpace) }
            Button("Right Command") { app.chooseSimpleKey(Shortcut.rightCommand) }
            if let item = app.settings.customShortcut,
               ![Shortcut.rightOption, Shortcut.optionSpace, Shortcut.rightCommand].contains(item) {
                Button(item.label) { app.selectShortcut(-1) }
            }
            Divider()
            Menu("More shortcuts") {
                ForEach(Shortcut.labels.indices, id: \.self) { i in
                    Button(Shortcut.labels[i]) { app.selectShortcut(i) }
                }
            }
            Button("Record a shortcut…") { recordingKey = true }
            if app.page == .settings && app.scope != .off {
                Divider()
                Button("Turn off hotkey") { app.update(\.shortcutEnabled, false) }
            }
            if app.page == .dictate {
                Divider()
                if app.scope != .off {
                    Button("Test hotkey") { app.setTryMode(true) }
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
            Text("Typing in other apps needs Accessibility.").font(.callout)
            Spacer()
            Button("Set up typing…") {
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
                    CorrectionPopover(app:app, original:last).id(last.id)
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
            Picker("Clean up", selection: app.binding(\.style)) {
                ForEach(WritingStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.fixedSize()
            Spacer()
            Picker("Send to", selection: app.binding(\.output)) {
                ForEach(Destination.allCases, id: \.self) { Text($0.title).tag($0) }
            }.fixedSize()
        }.disabled(!app.idle)
    }

    private func category(_ page: Page) -> some View {
        let selected = app.page == page || (page == .setup && app.page == .shortcutGuide)
            || (page == .models && app.page == .prompts)
        return Button {
            if page == .setup { app.beginSetup(app.requiredSetup ?? .microphone) }
            else { app.page = page }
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
        }.labelsHidden().pickerStyle(.segmented).controlSize(.large).frame(maxWidth: .infinity)
        Button { app.page = .prompts } label: {
            HStack(spacing: 12) {
                Image(systemName: "text.bubble").font(.system(size: 18)).foregroundStyle(accent)
                    .frame(width: 35, height: 35).background(theme.selected, in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text("System prompt").font(.headline)
                    Text(app.settings.prompt.instructions.isEmpty ? "Set the writing style for \(app.modelTitle)."
                         : "\(app.modelTitle) · " + (app.settings.prompt.wantsEditing ? "Editing on" : "Saved · Editing off"))
                        .font(.callout).foregroundStyle(theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 5)
                Text(app.settings.prompt.instructions.isEmpty ? "Add prompt" : "Edit prompt").fontWeight(.medium).foregroundStyle(accent)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(theme.secondary)
            }.card(13).contentShape(Rectangle())
        }.buttonStyle(.plain)
        if app.settings.provider == .local {
            localModelsTitle
            let sorted = app.catalog.byDownloadSize
            VStack(spacing: 0) {
                ForEach(sorted) { model in
                    if model.id != sorted.first?.id { Divider() }
                    HStack(spacing: 12) {
                        Image(systemName: app.installed(model) ? "checkmark.circle.fill" : "shippingbox")
                            .font(.title2).foregroundStyle(app.installed(model) ? accent : theme.secondary)
                        VStack(alignment: .leading, spacing: 4) {
                            modelDescription(model)
                            if let job = app.downloads[model.id] {
                                transferProgress(job)
                                if app.downloads.active.count > 1 || app.pendingDownload == nil {
                                    if app.pendingDownload == model {
                                        Label("Use when ready", systemImage: "checkmark").font(.caption).foregroundStyle(accent)
                                    } else {
                                        Button("Use when ready") { app.selectTransfer(model) }
                                            .buttonStyle(.plain).foregroundStyle(accent).font(.caption)
                                            .accessibilityLabel("Use " + model.title + " when ready")
                                    }
                                }
                            } else if let reason = app.downloads.errors[model.id] {
                                Text(reason).foregroundStyle(theme.danger).font(.callout).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 3)
                        modelSize(model)
                        if let job = app.downloads[model.id] {
                            cancelTransfer(job)
                        } else if app.installed(model) {
                            if app.local == model, app.pendingDownload != nil { Button("Keep using") { app.chooseInstalled(model) } }
                            else if app.local == model { Text("In use").foregroundStyle(theme.secondary) }
                            else { Button("Use") { app.chooseInstalled(model) } }
                            Button { deletingModel = model } label: { Image(systemName: "trash") }.help("Remove model").accessibilityLabel("Remove " + model.title)
                                .disabled(app.transfersBusy)
                        } else {
                            let action = app.downloads.errors[model.id] != nil ? "Retry" : "Download"
                            Button(action) { app.download(model) }.accessibilityLabel(action + " " + model.title)
                                .disabled(!app.canDownload)
                                .help(app.downloads.hasCapacity ? action + " " + model.title : "Two downloads in progress")
                        }
                    }.padding(.horizontal, 14).padding(.vertical, 11)
                }
            }.card(0)
            Text("Download once from Hugging Face. Dictate offline.").foregroundStyle(theme.secondary).font(.callout)
            if let active = app.local, app.catalog.models.contains(where: {
                $0.bytes > active.bytes && (active.id.contains(".en") || !$0.id.contains(".en")) && app.installed($0)
            }) {
                Toggle("Retry unclear speech with a larger installed model", isOn: Binding(
                    get: { app.settings.retryUncertain == true }, set: { app.update(\.retryUncertain, $0) }
                )).help("Uses a second local model for low-confidence passages. May take longer.")
            }
            Toggle("Check GitHub for new models daily", isOn: app.binding(\.autoCheck))
                .help("Model downloads are manual and verified with SHA-256.")
        } else {
            let provider = app.settings.provider
            VStack(alignment: .leading, spacing: 14) {
                Text(provider.rawValue + " API key · Experimental").font(.headline)
                Text(provider.apiModel).font(.callout.monospaced()).foregroundStyle(theme.secondary)
                Text("Audio goes to \(provider.rawValue). Uploads start after Stop, in parts of up to 3 minutes. Editing sends text separately. Fees and data policies apply.")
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
        Picker("Cleanup", selection: app.binding(\.style)) {
            ForEach(WritingStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented).labelsHidden()
        Text(app.settings.style.detail).foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
        if app.settings.allowsEditor {
            Text("Your editing prompt runs after this preview.")
                .foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
        }
        Divider()
        #if WINDOW_SPELLING
        if app.settings.provider == .local && app.settings.cleanup != .faithful {
            DisclosureGroup("Spelling from your screen") {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Use the active window title", isOn: Binding(
                        get: { app.settings.titleSpelling == true }, set: { app.update(\.titleSpelling, $0) }
                    )).toggleStyle(.switch)
                    Text("At Start, use names from the focused editor’s window title on this Mac. No screenshots.")
                        .font(.callout).foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
                    SpellingChooser(spelling: app.spelling, local: true, accent: accent)
                }.padding(.top, 10)
            }
        }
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
            Text(Words.apply(sample, mode: app.settings.cleanup, dictionary: app.settings.lexicon, polished: app.settings.style == .polished))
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
        #if PERSONAL_BUILD
        PersonalShelf(app:app, search:$search)
        #endif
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
        let prompt = app.settings.prompt
        let available = provider != .local || Editing.available
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(app.modelTitle, systemImage: provider == .local ? "laptopcomputer" : "cloud").font(.headline)
                Spacer()
                Menu("Examples") {
                    Button("Light cleanup") { app.update(\.prompt.instructions, "Remove hesitations and repeated words. Keep my tone and wording. Fix punctuation.") }
                    Button("Task list") { app.update(\.prompt.instructions, "Put each task on a separate bullet. Keep names, dates and technical spelling exactly as dictated.") }
                    Button("Short email") { app.update(\.prompt.instructions, "Format this as a concise email with short paragraphs. Do not invent a greeting, signature or facts.") }
                }.fixedSize()
            }
            TextEditor(text: app.binding(\.prompt.instructions))
                .font(.system(size: 14)).scrollContentBackground(.hidden)
                .frame(height: 108).padding(10).background(theme.canvas, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(theme.rule).allowsHitTesting(false))
                .overlay(alignment: .topLeading) {
                    if prompt.instructions.isEmpty {
                        Text("Keep my wording. Start a new line for each list item.")
                            .foregroundStyle(theme.secondary).padding(15).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }.accessibilityLabel("System prompt for " + app.modelTitle)
            HStack {
                Toggle("Apply after dictation", isOn: app.binding(\.prompt.edit)).toggleStyle(.switch)
                    .disabled(!prompt.edit && (!available || prompt.instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                Spacer()
                Text(app.settings.cleanup == .faithful ? "Off in Verbatim" : !available ? "Editing unavailable" : prompt.wantsEditing ? "On" : "Off")
                    .font(.callout).foregroundStyle(theme.secondary)
            }
            Text(provider == .local
                ? available ? "Apple Intelligence edits the transcript on this Mac." : "Save a prompt now. Editing needs Apple Intelligence on macOS 26 or later."
                : "Sends your transcript and prompt to \(provider.editor) for a second request. Extra fees may apply.")
                .font(.callout).foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
        }.card()
        if provider == .google {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Smart transcription", isOn: app.binding(\.prompt.smart)).font(.headline)
                Text("Let Google remove fillers and follow spoken edits during transcription.")
                    .foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
            }.card()
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Names and spellings").font(.headline)
                TextField("OpenVoiceKey, GitHub, macOS", text: app.binding(\.prompt.hint), axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(1...4)
                    .accessibilityLabel("Recognition hints")
                Text(provider == .local ? "Help Whisper recognize these words." : "Sent to OpenAI with your audio.")
                    .font(.callout).foregroundStyle(theme.secondary)
            }.card()
        }
    }

    private func settingsGroup<Content: View>(_ title: String, _ icon: String,
                                                @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: icon).foregroundStyle(accent).frame(width: 16)
                Text(title).accessibilityAddTraits(.isHeader)
            }.font(.callout.weight(.semibold)).foregroundStyle(theme.secondary).padding(.leading, 3)
            VStack(alignment: .leading, spacing: 10, content: content)
                .padding(.horizontal, 16).padding(.vertical, 12).card(0)
        }
    }

    private func settingSwitch(_ title: String, _ binding: Binding<Bool>) -> some View {
        HStack {
            Text(title).fontWeight(.medium)
            Spacer()
            Toggle(title, isOn: binding).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }

    private var generalShortcut: some View {
        settingsGroup("Dictation", "keyboard") {
            HStack(spacing: 10) {
                Text("Hotkey").fontWeight(.medium)
                if app.scope != .global {
                    Text(app.scope.rawValue).font(.callout).foregroundStyle(theme.secondary)
                }
                Spacer(minLength: 4)
                if app.scope != .off {
                    Button(app.tryingShortcut ? "End test" : "Test") { app.setTryMode(!app.tryingShortcut) }
                        .buttonStyle(.plain).foregroundStyle(accent).accessibilityLabel(app.tryingShortcut ? "End hotkey test" : "Test hotkey")
                } else {
                    Button("Enable") { app.enableShortcut() }
                }
                shortcutMenu
            }
            if app.tryingShortcut {
                Label(app.tapCount > 0 ? "Hotkey detected · Microphone off" :
                      (app.hold ? "Hold " : "Tap ") + app.chord + " to test · Microphone off",
                      systemImage: "keyboard").foregroundStyle(accent).font(.callout)
            }
            if app.scope == .local && !needsInsertion { accessRow }
            if !app.holdingModifier && app.settings.chosenShortcut?.modifiers == 0 {
                Text("While enabled this key replaces its usual action in other apps.").foregroundStyle(theme.accent)
            }
            Divider()
            HStack {
                Text("Recording mode").fontWeight(.medium)
                Spacer(minLength: 8)
                Picker("Recording mode", selection: app.binding(\.activation)) {
                    Text("Tap to toggle").tag(Activation.toggle)
                    Text("Hold to talk").tag(Activation.hold)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                    .disabled(!app.settings.supportsHold || app.tryingShortcut)
            }
            Divider()
            Button { app.page = .models } label: {
                HStack {
                    Text("Speech model").fontWeight(.medium)
                    Spacer(minLength: 10)
                    Text(app.noLocalModel ? app.unavailableLabel : providerText).foregroundStyle(theme.secondary)
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(theme.secondary)
                }.frame(minHeight: 22).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Compare speech models")
        }
    }

    private var generalText: some View {
        settingsGroup("Text output", "text.cursor") {
            outputMenu
            if app.settings.output != .cursor && app.settings.output != .review {
                Text(app.settings.output.detail).fixedSize(horizontal: false, vertical: true)
                    .font(.callout).foregroundStyle(theme.secondary)
            }
            if !hasAccess && (app.settings.output.inserts || app.settings.output == .secondary) { insertAccess }
            if app.settings.output.inserts {
                Divider()
                DisclosureGroup("Typing options") {
                    VStack(alignment: .leading, spacing: 8) {
                        if app.settings.cleanup == .light && !app.settings.prompt.wantsEditing {
                            settingSwitch("Adapt to typed text", app.binding(\.useNearbyText))
                            Text("Checks up to 3 characters before the cursor and 1 after. Local only.")
                                .font(.callout).foregroundStyle(theme.secondary)
                            Divider()
                        }
                        settingSwitch("Allow ⌘V in verified fields", app.binding(\.pasteFallback))
                        if !app.settings.pasteFallback {
                            Text("Some web editors require Paste.").font(.callout).foregroundStyle(theme.secondary)
                        } else if !app.settings.output.copies {
                            Text("Restores the clipboard. Clipboard managers may keep a copy.")
                                .font(.callout).foregroundStyle(theme.secondary)
                        }
                    }.padding(.vertical, 6)
                }.font(.callout.weight(.medium)).tint(accent)
            }
        }
    }

    @ViewBuilder private var settings: some View {
        switch app.preferences {
        case .shortcut:
            generalShortcut
            generalText
            settingsGroup("App behavior", "macwindow") {
                settingSwitch("Open at login", Binding(get: { app.loginSelected }, set: app.chooseLogin))
                if app.loginStatus == .requiresApproval && app.loginSelected {
                    Button("Allow in Login Items…") { app.openLoginSettings() }.buttonStyle(.plain).foregroundStyle(accent)
                }
                Divider()
                closeChoice
            }
        case .sound:
            settingsGroup("Input", "mic") { microphoneChoice }
            SoundSettings(app: app)
        case .recording:
            IndicatorSettings(app: app)
        case .privacy:
            settingsGroup("History", "clock.arrow.circlepath") {
                HStack {
                    Text("Keep dictations").fontWeight(.medium)
                    Spacer(minLength: 5)
                    Picker("Keep dictations", selection: app.binding(\.retention)) {
                        Text("Off").tag(0); Text("1 day").tag(1); Text("7 days").tag(7); Text("30 days").tag(30)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                }
                Text("Shorter limits delete older text immediately. Off clears history. The last result and second clipboard may stay in memory until you quit.")
                    .font(.callout).foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
                Divider()
                settingSwitch("Show dictation previews in the menu bar", app.binding(\.showMenuPreviews))
            }
            settingsGroup("Data and storage", "lock.shield") {
                Label(app.settings.provider == .local ? "Audio stays on this Mac" :
                      "Audio goes to " + app.settings.provider.rawValue, systemImage: app.settings.provider == .local ? "laptopcomputer" : "cloud")
                    .fontWeight(.medium)
                if app.settings.provider != .local {
                    Text("Cancelling can’t recall audio already sent.").foregroundStyle(theme.secondary).font(.callout)
                }
                Text("OpenVoiceKey saves no recordings or analytics. Clearing history leaves the Mac clipboard intact.")
                    .font(.callout).foregroundStyle(theme.secondary).fixedSize(horizontal: false, vertical: true)
                Divider()
                HStack {
                    Button("Show storage in Finder") { NSWorkspace.shared.open(app.store.root) }
                    Spacer()
                    Button("Preview support summary…") { diagnosticPreview = app.diagnosticSummary }
                }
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

private struct CorrectionPopover: View {
    @ObservedObject var app: Controller
    let original: Entry
    @State private var showing = false
    @State private var heard = ""
    @State private var intended = ""
    @State private var saveSpelling = false
    var body: some View {
        Button("Correct…") { showing = true }.disabled(!app.idle)
            .popover(isPresented: $showing) {
                let correction = WordCorrection(heard, intended)
                let result = correction?.corrected(original.text)
                let next = correction?.appending(to: app.settings.lexicon)
                VStack(alignment:.leading, spacing:12) {
                    Text("Correct one phrase").font(.headline)
                    TextField("As transcribed", text:$heard)
                    TextField("Replace with", text:$intended)
                    if let result {
                        ScrollView { Text(result).textSelection(.enabled).frame(maxWidth:.infinity, alignment:.leading) }
                            .frame(maxHeight:120)
                        if app.settings.style != .verbatim && next != nil {
                            Toggle("Remember in Dictionary", isOn:$saveSpelling)
                        } else if next == nil {
                            Text("Already in Dictionary or no space for a new rule.").foregroundStyle(.secondary)
                        }
                    } else if !heard.isEmpty && !intended.isEmpty {
                        Text("Choose a phrase that occurs once in this transcript.").foregroundStyle(.secondary)
                    }
                    HStack {
                        Button("Cancel") { showing = false }.keyboardShortcut(.cancelAction)
                        Spacer()
                        Button("Copy corrected") {
                            if app.copyCorrection(original, heard:heard, intended:intended, rememberRule:saveSpelling) { showing = false }
                        }.disabled(!app.idle || app.last != original || result == nil || (saveSpelling && next == nil))
                    }
                }.padding(18).frame(width:350)
                    .onDisappear { heard = ""; intended = ""; saveSpelling = false }
                    .onChange(of:heard) { _,_ in saveSpelling = false }
                    .onChange(of:intended) { _,_ in saveSpelling = false }
                    .onChange(of:app.idle) { _,_ in showing = false }
            }
    }
}
