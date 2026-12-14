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

final class DownloadProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let report: @Sendable (Double) -> Void
    private let bytes: Int
    init(bytes: Int, report: @escaping @Sendable (Double) -> Void) {
        self.bytes = bytes
        self.report = report
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}

    func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask,
                    didWriteData: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > bytes { task.cancel() }
        report(min(1, Double(totalBytesWritten) / Double(bytes)))
    }
}

enum Library {
    static func install(_ model: SpeechModel, from catalog: Catalog, in folder: URL,
                        progress: @escaping @Sendable (Double) -> Void) async throws {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.timeoutIntervalForResource = 1800
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let handler = DownloadProgress(bytes: model.bytes, report: progress)
        let (temporary, response) = try await session.download(from: catalog.downloadURL(model), delegate: handler)
        let fm = FileManager.default
        defer { try? fm.removeItem(at: temporary) }
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.scheme == "https" else {
            throw Problem("The model host couldn’t complete the download. Try again later.")
        }
        try model.verify(temporary)
        try Task.checkCancellation()
        let destination = folder.appendingPathComponent(model.filename)
        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: temporary)
        } else {
            try fm.moveItem(at: temporary, to: destination)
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
