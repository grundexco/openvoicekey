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
        try prepare(model: model, path: path)
        idle?.cancel()
        defer { scheduleUnload() }
        try Task.checkCancellation()
        guard let context else { throw Problem("Model unavailable.") }
        var params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        params.n_threads = Int32(min(6, max(1, ProcessInfo.processInfo.activeProcessorCount - 2)))
        params.no_context = true
        params.no_timestamps = true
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
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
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
