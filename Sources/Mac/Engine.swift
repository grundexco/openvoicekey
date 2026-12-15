import CWhisper
import Foundation

// One actor owns the native context. Never free it from a cancellation callback.
actor LocalEngine {
    private var context: OpaquePointer?
    private var loaded = ""
    private var closing = false

    // Drain the actor before Metal tears down. A queued prewarm must never
    // reopen the native context after the application's final unload.
    func shutdown() {
        closing = true
        unload()
    }
    private var idle: Task<Void, Never>?

    func unload() {
        idle?.cancel()
        if let context { whisper_free(context) }
        context = nil
        loaded = ""
    }

    private func scheduleUnload() {
        idle?.cancel()
        idle = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(120)) } catch { return }
            await self?.unload()
        }
    }

    func prepare(model: SpeechModel, path: URL) throws {
        guard !closing else { throw CancellationError() }
        defer { scheduleUnload() }
        try Task.checkCancellation()
        if context == nil || loaded != model.sha256 {
            unload()
            try model.verify(path)
            whisper_log_set({ _, _, _ in }, nil)
            var params = whisper_context_default_params()
            params.use_gpu = true
            context = whisper_init_from_file_with_params(path.path, params)
            if context == nil {
                params.use_gpu = false
                context = whisper_init_from_file_with_params(path.path, params)
            }
            guard context != nil else { throw Problem("Whisper could not load this model. Try a smaller model.") }
            loaded = model.sha256
        }
    }

    func recognize(_ samples: [Float], model: SpeechModel, path: URL, hint: String = "") throws -> String {
        try decode(samples, model: model, path: path, hint: hint).text
    }

    func decode(_ samples: [Float], model: SpeechModel, path: URL, hint: String, retry: Bool = false) throws -> Recognition {
        try prepare(model: model, path: path)
        idle?.cancel()
        defer { scheduleUnload() }
        try Task.checkCancellation()
        guard let context else { throw Problem("Model unavailable.") }
        var params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        params.n_threads = Int32(min(6, max(1, ProcessInfo.processInfo.activeProcessorCount - 2)))
        params.no_context = true
        params.no_timestamps = !retry
        params.print_progress = false
        params.print_realtime = false
        params.print_timestamps = false
        params.print_special = false
        params.suppress_blank = true
        params.suppress_nst = true
        params.temperature_inc = 0
        params.abort_callback = { _ in Task.isCancelled }
        let language = model.id.contains(".en") ? "en" : "auto"
        let code = language.withCString { lang in
            params.language = lang
            return hint.withCString { contextHint in
                params.initial_prompt = hint.isEmpty ? nil : contextHint
                return samples.withUnsafeBufferPointer { pcm in
                    whisper_full(context, params, pcm.baseAddress, Int32(pcm.count))
                }
            }
        }
        try Task.checkCancellation()
        guard code == 0 else { throw Problem("Local transcription failed. Try again with a shorter clip.") }
        var text = ""
        for i in 0..<whisper_full_n_segments(context) {
            if let part = whisper_full_get_segment_text(context, i) { text += String(cString: part) }
        }
        var result = Recognition.checked(text.trimmingCharacters(in: .whitespacesAndNewlines))
        var tokens = 0, weak = 0, uncertainWord = false
        for segment in 0..<whisper_full_n_segments(context) {
            for index in 0..<whisper_full_n_tokens(context, segment) {
                guard whisper_full_get_token_id(context, segment, index) < whisper_token_eot(context) else { continue }
                tokens += 1
                let confidence = whisper_full_get_token_p(context, segment, index)
                if confidence < 0.35 { weak += 1 }
                // Ignore sentence-initial capitalization and punctuation uncertainty.
                if confidence < 0.5, index > 0, let token = whisper_full_get_token_text(context, segment, index),
                   String(cString:token).contains(where: { $0.isLetter || $0.isNumber }) {
                    uncertainWord = true
                }
            }
        }
        result.weak = tokens >= 4 && (uncertainWord || weak * 3 >= tokens)
        return result
    }
}

// Use a delegate-backed download task. Foundation's async convenience
// download can complete without a single didWriteData callback on macOS.
// The serial delegate queue owns all mutable state, including cancellation.
private final class ModelTransfer: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let bytes: Int
    let staging: URL
    let report: @Sendable (Double) -> Void
    private let queue = OperationQueue()
    private var finish: CheckedContinuation<Void, Error>?
    private var failure: Error?
    private var staged = false
    private var mark = -1
    private var task: URLSessionDownloadTask?
    private var cancelled = false

    init(model: SpeechModel, staging: URL, report: @escaping @Sendable (Double) -> Void) {
        self.bytes = model.bytes
        self.staging = staging
        self.report = report
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
    }

    func receive(_ request: URLRequest, config: URLSessionConfiguration) async throws {
        let session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
        defer { session.finishTasksAndInvalidate() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (callback: CheckedContinuation<Void, Error>) in
                self.queue.addOperation {
                    guard !self.cancelled else { callback.resume(throwing: CancellationError()); return }
                    self.finish = callback
                    self.task = session.downloadTask(with: request)
                    self.task?.resume()
                }
            }
        } onCancel: {
            self.queue.addOperation {
                self.cancelled = true
                self.task?.cancel()
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url?.scheme == "https" ? request : nil)
    }

    func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask,
                    didWriteData: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > bytes || totalBytesExpectedToWrite > bytes {
            failure = Problem("Unexpected file size. Refresh the model list and try again.")
            task.cancel()
            return
        }
        guard totalBytesWritten > 0 else { return }
        let fraction = Double(totalBytesWritten) / Double(bytes)
        let next = Int(fraction * 1000)
        if next > mark { mark = next; report(fraction) }
    }

    func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        guard failure == nil, !cancelled else { return }
        guard let http = task.response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.scheme == "https" else {
            failure = Problem("The model host couldn’t provide this file. Try again later.")
            return
        }
        do {
            try FileManager.default.moveItem(at: location, to: staging)
            staged = true
        } catch { failure = Problem("Couldn’t save the model. Check available disk space.") }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        defer { finish = nil; self.task = nil }
        if cancelled { finish?.resume(throwing: CancellationError()) }
        else if let reason = failure ?? error { finish?.resume(throwing: reason) }
        else if !staged { finish?.resume(throwing: Problem("The model file was incomplete.")) }
        else { finish?.resume() }
    }
}

enum Library {
    static func install(_ model: SpeechModel, from catalog: Catalog, in folder: URL,
                        configuration: URLSessionConfiguration = .ephemeral,
                        progress: @escaping @Sendable (Double) -> Void) async throws {
        let fm = FileManager.default
        let staging = folder.appendingPathComponent(".model-\(UUID().uuidString).partial")
        defer { try? fm.removeItem(at: staging) }
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 1800
        configuration.waitsForConnectivity = false
        let transfer = ModelTransfer(model: model, staging: staging, report: progress)
        let request = URLRequest(url: catalog.downloadURL(model), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        try Task.checkCancellation()
        try await transfer.receive(request, config: configuration)
        try Task.checkCancellation()
        progress(1)
        try model.verify(staging)
        try Task.checkCancellation()
        let destination = folder.appendingPathComponent(model.filename)
        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: staging)
        } else {
            try fm.moveItem(at: staging, to: destination)
        }
    }

    static func refresh(current: Catalog) async throws -> Catalog {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        guard let url = Catalog.updateURL else { throw Problem("No catalog source is configured yet.") }
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 65536 else {
            throw Problem("Couldn’t retrieve the catalog. Your current models are still available.")
        }
        let next = try Catalog.parse(data)
        guard next.version > current.version else { return current }
        guard Set(current.models.map(\.id)).isSubset(of: Set(next.models.map(\.id))) else {
            throw Problem("This catalog needs a newer app release.")
        }
        return next
    }
}

/// One session owns its buffer and output. Callers serialize drain and stop.
/// The local engine never sees previous transcripts or other apps' contents.
actor TakeRecognizer {
    let engine: LocalEngine
    let settings: Settings
    let model: SpeechModel?
    let stronger: SpeechModel?
    let directory: URL
    let hint: String
    private var windows = AudioWindows()
    private var result = Recognition()
    private var lastFailure: Error?
    private var deferred: [AudioWindows.Block] = []
    private(set) var completed = 0
    private(set) var retries = 0

    init(engine: LocalEngine, settings: Settings, catalog: Catalog, directory: URL, hint: String) {
        self.engine = engine
        self.settings = settings
        self.directory = directory
        self.hint = hint
        let current = catalog.models.first { $0.id == settings.localID }
        model = current
        // Never fetch another model. Preserve the chosen language capability.
        let candidates = catalog.byDownloadSize
        if let current, settings.provider == .local, settings.retryUncertain == true,
           let position = candidates.firstIndex(of: current) {
            stronger = candidates.dropFirst(position+1).last { item in
                (current.id.contains(".en") || !item.id.contains(".en")) &&
                FileManager.default.fileExists(atPath: directory.appendingPathComponent(item.filename).path)
            }
        } else { stronger = nil }
    }

    private func local(_ samples: [Float]) async throws -> Recognition {
        guard let model else { throw Problem("Choose an installed model.") }
        let original = try await engine.decode(samples, model: model, path: directory.appendingPathComponent(model.filename), hint: hint)
        guard original.needsReview || (original.weak && stronger != nil) else { return original }
        try Task.checkCancellation()
        retries += 1
        let candidate = stronger ?? model
        guard var other = try? await engine.decode(samples, model: candidate, path: directory.appendingPathComponent(candidate.filename),
                                                   hint: hint, retry: true),
              !other.needsReview, !other.text.isEmpty else {
            var held = original
            held.needsReview = true
            return held
        }
        if other.weak {
            var held = original
            if original.text.caseInsensitiveCompare(other.text) != .orderedSame {
                held.needsReview = true
                held.alternate = String(other.text.prefix(480))
            }
            return held
        }
        // Suspected loops always need review even if the second pass looks better.
        if original.needsReview {
            other.needsReview = true
            if other.text.count < original.text.count / 2 { return original }
        } else if !EditingIntegrity.preserves(original.text, other.text, dictionary: settings.lexicon) {
            var held = original
            held.needsReview = true
            held.alternate = String(other.text.prefix(480))
            return held
        }
        return other
    }

    func consume(_ frames: [Float], final: Bool, cloudKey: String? = nil,
                 transport: Cloud.Transport = Cloud.send) async throws {
        try Task.checkCancellation()
        windows.add(frames)
        let remote = settings.provider != .local
        let width = remote ? PCM.uploadSeconds : AudioWindows.localSeconds
        while let block = windows.next(final: final, seconds: width) {
            try Task.checkCancellation()
            if remote {
                // Even very long cloud recordings stay in memory until Stop.
                deferred.append(block)
                continue
            }
            guard let samples = AudioWindows.prepared(block.samples) else { continue }
            do {
                let part = try await local(samples)
                try Task.checkCancellation()
                if part.text.isEmpty { result.needsReview = true }
                result.append(part, overlapping: block.overlap)
                completed += 1
            } catch {
                try Task.checkCancellation()
                result.needsReview = true
                lastFailure = error
            }
        }
        guard remote, final else { return }
        guard let cloudKey else { throw Problem("Add a provider key to transcribe.") }
        for block in deferred {
            try Task.checkCancellation()
            guard let samples = AudioWindows.prepared(block.samples) else { continue }
            do {
                let text = try await Cloud.transcribe(settings.provider, key: cloudKey, samples: samples,
                                                      prompt: settings.recognitionPrompt, transport: transport)
                result.append(.checked(text), overlapping: block.overlap)
                completed += 1
            } catch {
                try Task.checkCancellation()
                lastFailure = error
                result.needsReview = true
                break // Do not issue more paid requests after a provider failure.
            }
        }
        deferred.removeAll()
    }

    func finish() throws -> (Recognition, Double) {
        try Task.checkCancellation()
        guard !result.text.isEmpty else { throw lastFailure ?? Problem("No speech detected. Check the input and try again.") }
        var checked = Recognition.checked(result.text)
        checked.needsReview = checked.needsReview || result.needsReview
        checked.alternate = result.alternate
        return (checked, Double(windows.total) / Double(PCM.rate))
    }
}
