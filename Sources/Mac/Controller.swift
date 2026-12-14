import AppKit
import AVFoundation
import SwiftUI

enum Page: String, CaseIterable {
    case dictate = "Dictate", models = "Models", dictionary = "Dictionary", history = "History", settings = "Settings"
    var icon: String {
        switch self {
        case .dictate: return "waveform"
        case .models: return "square.stack.3d.up"
        case .dictionary: return "character.book.closed"
        case .history: return "clock.arrow.circlepath"
        case .settings: return "gearshape"
        }
    }
}

@MainActor final class Controller: ObservableObject {
    let store: Store
    let engine = LocalEngine()
    let shortcut = Shortcut()
    private let mic = Microphone()
    private var target: InsertionTarget?
    private var work: Task<Void, Never>?
    private var transfer: Task<Void, Never>?
    private var watch: Task<Void, Never>?
    private var start = Date()
    private var startedWithShortcut = false
    private let testing: Bool
    @Published var page = Page.dictate
    @Published private(set) var settings: Settings
    @Published private(set) var history: [Entry]
    @Published private(set) var last: Entry?
    @Published private(set) var catalog: Catalog
    @Published private(set) var session = Session()
    @Published private(set) var seconds: Double = 0
    @Published private(set) var level: Double = 0
    @Published private(set) var busyID: String?
    @Published private(set) var progress = 0.0
    @Published var notice = ""
    @Published var error = ""
    var onChange: (() -> Void)?
    var showWindow: (() -> Void)?
    var idle: Bool { session.phase == .idle }
    var local: SpeechModel? { catalog.models.first { $0.id == settings.localID } }
    var modelTitle: String { settings.provider == .local ? local?.title ?? "Choose model" : settings.provider.apiModel }
    var chord: String { Shortcut.labels[settings.shortcut] }
    var ready: Bool { settings.provider != .local || (local.map(installed) ?? false) }
    var phase: Phase { session.phase }
    var time: String { String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60) }

    init(store: Store, bundled: Catalog, testing: Bool = false) throws {
        self.store = store
        self.testing = testing
        var saved = try store.load(Settings.self, "settings.json") ?? Settings()
        var models = bundled
        if let data = try? Data(contentsOf: store.file("catalog.json")),
           let cached = try? Catalog.parse(data), cached.version > bundled.version { models = cached }
        catalog = models
        if !models.models.contains(where: { $0.id == saved.localID }) { saved.localID = Settings().localID }
        if !Shortcut.labels.indices.contains(saved.shortcut) { saved.shortcut = 0; saved.shortcutEnabled = false }
        if ![0,1,7,30].contains(saved.retention) { saved.retention = 0 }
        settings = saved
        let entries = try store.load([Entry].self, "history.json") ?? []
        history = try store.keep(entries, days: saved.retention)
        shortcut.action = { [weak self] in self?.toggle(fromShortcut: true) }
        if !testing {
            if saved.shortcutEnabled { applyShortcut() }
            checkIfDue()
        }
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
        do {
            try store.save(next, "settings.json")
            let changedShortcut = settings.shortcut != next.shortcut || settings.shortcutEnabled != next.shortcutEnabled
            let changedRetention = settings.retention != next.retention
            let checkNow = !settings.autoCheck && next.autoCheck
            settings = next
            if changedRetention { prune() }
            if changedShortcut && !testing { applyShortcut() }
            if checkNow && !testing { refresh() }
        } catch { self.error = "Couldn’t save settings. Check your available disk space." }
        onChange?()
    }

    private func applyShortcut() {
        shortcut.disable()
        guard settings.shortcutEnabled else { return }
        do { try shortcut.register(settings.shortcut) }
        catch {
            settings.shortcutEnabled = false
            try? store.save(settings, "settings.json")
            self.error = error.localizedDescription
        }
    }

    func checkIfDue() {
        if !testing, settings.autoCheck, Date().timeIntervalSince(settings.checked ?? .distantPast) >= 86400 {
            refresh()
        }
    }

    func prune() {
        do {
            history = try store.keep(history, days: settings.retention)
            if let previous = last, !history.contains(previous) { last = nil }
        } catch { self.error = "Couldn’t expire old transcripts. Check the local storage folder." }
    }

    func clear(_ id: UUID? = nil) {
        do {
            history = try store.keep(id == nil ? [] : history.filter { $0.id != id }, days: settings.retention)
            if id == nil || last?.id == id { last = nil }
            notice = id == nil ? "History cleared." : "Transcript deleted."
        } catch { self.error = "Couldn’t delete that history." }
        onChange?()
    }

    func copy(_ entry: Entry) {
        guard !testing else { return }
        let board = NSPasteboard.general
        board.clearContents()
        notice = board.setString(entry.text, forType: .string) ? "Copied to clipboard." : "Copy failed."
    }

    func manageKey(_ value: String?, provider: Provider) {
        guard idle, provider != .local, !testing else { return }
        do {
            if let value { try Secrets.save(value, for: provider) }
            else { try Secrets.remove(provider) }
            notice = value == nil ? "Key removed." : "Saved in your Mac’s Keychain."
        } catch { self.error = error.localizedDescription }
    }

    func download(_ model: SpeechModel) {
        guard busyID == nil, idle else { return }
        busyID = model.id
        progress = 0
        notice = ""
        transfer = Task {
            defer { busyID = nil; onChange?() }
            do {
                try await Library.install(model, from: catalog, in: store.models) { [weak self] part in
                    Task { @MainActor in
                        if self?.busyID == model.id { self?.progress = part }
                    }
                }
                if idle { update(\.localID, model.id) }
                notice = "\(model.title) verified and installed."
            } catch {
                if !Task.isCancelled { self.error = "Download failed. " + error.localizedDescription }
            }
        }
    }

    func cancelDownload() { transfer?.cancel() }

    func remove(_ model: SpeechModel) {
        guard idle, busyID == nil else { return }
        do {
            try FileManager.default.removeItem(at: store.models.appendingPathComponent(model.filename))
            if model == local { Task { await engine.unload() } }
            notice = "\(model.title) removed."
            onChange?()
        } catch { self.error = "Couldn’t remove the model." }
    }

    func refresh() {
        guard idle, busyID == nil else { return }
        busyID = "catalog"
        transfer = Task {
            defer { busyID = nil; onChange?() }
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

    func toggle(fromShortcut: Bool = false) {
        switch phase {
        case .starting: cancel()
        case .listening: stop()
        case .decoding: break
        case .idle:
            guard !testing else { return }
            guard ready else { page = .models; showWindow?(); return }
            guard let id = session.begin() else { return }
            startedWithShortcut = fromShortcut
            target = fromShortcut && settings.autoInsert ? InsertionTarget.current() : nil
            notice = ""
            error = ""
            seconds = 0
            level = 0
            onChange?()
            work = Task {
                do {
                    if settings.provider != .local {
                        _ = try Secrets.read(settings.provider)
                    }
                    if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                        _ = await AVCaptureDevice.requestAccess(for: .audio)
                    }
                    guard session.token == id, !Task.isCancelled else { return }
                    try mic.start()
                    guard session.transition(id, to: .listening) else { mic.stop(); return }
                    start = Date()
                    if settings.provider == .local, let model = local {
                        let path = store.models.appendingPathComponent(model.filename)
                        Task { try? await engine.prepare(model: model, path: path) }
                    }
                    onChange?()
                    watch = Task {
                        while session.token == id && phase == .listening {
                            do { try await Task.sleep(for: .milliseconds(100)) } catch { break }
                            guard session.token == id, phase == .listening else { break }
                            (seconds, level) = mic.meter
                            let elapsed = Date().timeIntervalSince(start)
                            if elapsed > seconds + 4 {
                                fail(Problem("Microphone disconnected. Please try again."), id)
                                break
                            }
                            if elapsed >= Double(PCM.maxSeconds) { stop(); break }
                        }
                    }
                } catch { fail(error, id) }
            }
        }
    }

    func loseTarget() { target = nil }

    private func stop() {
        watch?.cancel()
        let id = session.token
        guard let buffer = mic.stop(), session.transition(id, to: .decoding) else { cancel(); return }
        onChange?()
        work = Task {
            do {
                let converted = try await Task.detached { try buffer.finish() }.value
                try await transcribe(converted, id)
            } catch { fail(error, id) }
        }
    }

    func simulate(_ samples: [Float]) async throws {
        guard testing, settings.provider == .local, let id = session.begin(),
              session.transition(id, to: .listening), session.transition(id, to: .decoding) else {
            throw Problem("Synthetic input requires an isolated local test session.")
        }
        try await transcribe(samples, id)
    }

    private func transcribe(_ samples: [Float], _ id: UUID) async throws {
        try Task.checkCancellation()
        guard session.token == id else { return }
        let raw: String
        if settings.provider == .local {
            guard let model = local else { throw Problem("Choose an installed model.") }
            raw = try await engine.recognize(samples, model: model, path: store.models.appendingPathComponent(model.filename))
        } else {
            let provider = settings.provider
            raw = try await Cloud.transcribe(provider, key: Secrets.read(provider), samples: samples)
        }
        try Task.checkCancellation()
        guard session.token == id else { return }
        let result = Words.apply(raw, mode: settings.cleanup, dictionary: settings.lexicon)
        guard !result.isEmpty else { throw Problem("No speech detected. Try again closer to the microphone.") }
        let entry = Entry(text: result, model: modelTitle, seconds: Double(samples.count) / Double(PCM.rate))
        last = entry
        if settings.retention > 0 {
            do { history = try store.keep([entry] + history, days: settings.retention) }
            catch { self.error = "Transcript ready, but history couldn’t be saved." }
        }
        let inserted = target?.insert(result) == true
        target = nil
        notice = inserted ? "Inserted at the cursor." :
            (settings.autoInsert && startedWithShortcut ? "Couldn’t verify the original cursor. Copy the text below." : "Transcript ready.")
        _ = session.transition(id, to: .idle)
        if !inserted && !testing { page = .dictate; showWindow?() }
        onChange?()
    }

    private func fail(_ error: Error, _ id: UUID) {
        guard session.token == id else { return }
        cancel()
        self.error = error.localizedDescription
        if !testing { showWindow?() }
    }

    func cancel() {
        session.cancel()
        work?.cancel()
        watch?.cancel()
        mic.stop()
        target = nil
        notice = "Dictation cancelled."
        onChange?()
    }
}

extension Controller {
    func testRecognition(in folder: URL) async throws {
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
        try await simulate(stream.finish())
        guard idle, let last, last.text.contains("Azure Bird"), history == [last],
              try store.load([Entry].self, "history.json") == history else { throw Problem("Transcript mismatch.") }
        print(last.text)
        await engine.unload()
    }
}
