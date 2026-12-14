import AppKit
#if WINDOW_SPELLING
import ScreenCaptureKit
#endif
import Vision

// One window, one frame, only on an explicit user action. No capture stream,
// display enumeration, recording permission preflight or on-disk images.
@MainActor final class WindowSpelling: NSObject, ObservableObject {
    @Published private(set) var busy = false
    @Published private(set) var choices: [String] = []
    @Published private(set) var message = ""
    @Published private(set) var selected: [String] = []
    @Published private(set) var draft: [String] = []
    private var token: UUID?
    private var expiry: Task<Void, Never>?
    private var observerInstalled = false

    #if WINDOW_SPELLING
    func choose() {
        guard !busy else { return }
        clear()
        busy = true
        token = UUID()
        let picker = SCContentSharingPicker.shared
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = [.singleWindow]
        config.excludedBundleIDs = [Bundle.main.bundleIdentifier ?? ""]
        config.allowsChangingSelectedContent = false
        picker.defaultConfiguration = config
        picker.add(self)
        observerInstalled = true
        picker.isActive = true
        picker.present(using: .window)
    }

    private func detach() {
        guard observerInstalled else { return }
        observerInstalled = false
        let picker = SCContentSharingPicker.shared
        picker.remove(self)
        picker.isActive = false
    }

    #endif

    func clear() {
        token = nil
        expiry?.cancel()
        expiry = nil
        #if WINDOW_SPELLING
        detach()
        #endif
        busy = false
        message = ""
        choices = []
        draft = []
        selected = []
    }

    func toggle(_ word: String) {
        guard choices.contains(word) else { return }
        if let i = draft.firstIndex(of: word) { draft.remove(at: i) }
        else if draft.count < 8 { draft.append(word) }
    }

    func leaveDictionary() {
        if busy || !choices.isEmpty { clear() }
    }

    func finishChoosing() {
        selected = draft
        draft = []
        choices = []
        message = ""
    }

    func consume() -> [String] {
        let once = selected
        clear()
        return once
    }

    #if WINDOW_SPELLING
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor [weak self] in
            if self?.observerInstalled == true { self?.clear() }
        }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor [weak self] in
            guard let self, self.observerInstalled else { return }
            self.clear()
            self.message = "Couldn’t open the window picker. Try again or enter spellings by hand."
        }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor [weak self] in
            guard let self, self.observerInstalled, let id = self.token else { return }
            do {
                guard filter.style == .window else { throw Problem("Choose just one window.") }
                let config = SCStreamConfiguration()
                let size = filter.contentRect.size
                let factor = min(CGFloat(filter.pointPixelScale), 3000 / max(1, size.width, size.height))
                config.width = max(1, Int(size.width * factor))
                config.height = max(1, Int(size.height * factor))
                config.showsCursor = false
                config.capturesAudio = false
                let frame = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                guard self.token == id else { return }
                self.detach()
                let words = try await Task.detached(priority: .userInitiated) { try Self.read(frame) }.value
                guard self.token == id else { return }
                self.busy = false
                self.offer(words)
            } catch {
                guard self.token == id else { return }
                self.clear()
                self.message = "Couldn’t read that window. Try another window or enter spellings by hand."
            }
        }
    }

    #endif

    func offer(_ words: [String]) {
        choices = words
        message = words.isEmpty ? "No capitalized words found in that window." : ""
        expiry?.cancel()
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(300)) } catch { return }
            self?.clear()
        }
    }

    nonisolated static func read(_ image: CGImage) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return Spelling.candidates((request.results ?? []).compactMap { $0.topCandidates(1).first?.string })
    }
}

#if WINDOW_SPELLING
extension WindowSpelling: SCContentSharingPickerObserver {}
#endif
