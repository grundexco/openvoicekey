import Foundation

enum PCM {
    static let rate = 16_000
    static let maxSeconds = 60 * 60
    static let uploadSeconds = 180
    static func wave(_ samples: [Float]) -> Data {
        let count = UInt32(samples.count * 2)
        var data = Data(capacity: Int(count) + 44)
        func word<T: FixedWidthInteger>(_ n: T) {
            withUnsafeBytes(of: n.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: "RIFF".utf8)
        word(count + 36)
        data.append(contentsOf: "WAVEfmt ".utf8)
        word(UInt32(16)); word(UInt16(1)); word(UInt16(1))
        word(UInt32(rate)); word(UInt32(rate * 2)); word(UInt16(2)); word(UInt16(16))
        data.append(contentsOf: "data".utf8)
        word(count)
        let values = samples.map { Int16(max(-1, min(1, $0)) * 32767).littleEndian }
        values.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }
}

// A saved key never follows a redirect, appears in a URL, or crosses providers.
private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum Cloud {
    typealias Transport = (URLRequest) async throws -> (Data, Int)
    static func validKey(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 4096 && value.utf8.allSatisfy { (33...126).contains($0) }
    }
    static func request(_ provider: Provider, key: String, audio: Data, prompt: PromptOptions = PromptOptions()) throws -> URLRequest {
        guard provider != .local, validKey(key) else {
            throw Problem("Select a cloud provider and add a valid API key.")
        }
        let endpoint = provider == .openAI
            ? "https://api.openai.com/v1/audio/transcriptions"
            : "https://generativelanguage.googleapis.com/v1beta/interactions"
        var request = URLRequest(url: URL(string: endpoint)!, timeoutInterval: 60)
        request.httpMethod = "POST"
        if provider == .openAI {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            let boundary = UUID().uuidString
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            var body = Data()
            func line(_ value: String) { body.append(contentsOf: (value + "\r\n").utf8) }
            line("--" + boundary)
            line("Content-Disposition: form-data; name=\"model\"")
            line(""); line(provider.apiModel)
            let hint = prompt.hint.trimmingCharacters(in: .whitespacesAndNewlines)
            if !hint.isEmpty {
                line("--" + boundary)
                line("Content-Disposition: form-data; name=\"prompt\"")
                line(""); line(hint)
            }
            line("--" + boundary)
            line("Content-Disposition: form-data; name=\"file\"; filename=\"speech.wav\"")
            line("Content-Type: audio/wav"); line("")
            body.append(audio)
            line(""); line("--" + boundary + "--")
            request.httpBody = body
        } else {
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            request.setValue("2026-05-20", forHTTPHeaderField: "Api-Revision")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            var body: [String: Any] = [
                "model": provider.apiModel, "store": false,
                "input": [["type": "audio", "mime_type": "audio/wav", "data": audio.base64EncodedString()]]
            ]
            if prompt.smart {
                body["generation_config"] = ["transcription_config": ["mode": "smart"]]
            }
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    static func result(_ data: Data, status: Int, provider: Provider) throws -> String {
        switch status {
        case 200...299: break
        case 401,403: throw Problem("Check the API key and model access in Models.")
        case 429: throw Problem("Your cloud provider reached a rate or billing limit.")
        default: throw Problem("\(provider.rawValue) returned HTTP \(status). No retry was made.")
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Problem("Unrecognized cloud response.")
        }
        func complete(_ value: String) throws -> String {
            // A successful response can still contain an empty segment.
            // Stop the paid request chain and hold any prior draft for review.
            guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw Problem("The provider returned a blank transcript. No retry was made.")
            }
            return value
        }
        if provider == .openAI, let text = json["text"] as? String { return try complete(text) }
        if provider == .google, json["status"] as? String == "completed", let steps = json["steps"] as? [[String: Any]] {
            let text = steps.filter { $0["type"] as? String == "model_output" }
                .flatMap { $0["content"] as? [[String: Any]] ?? [] }
                .filter { $0["type"] as? String == "text" }
                .compactMap { $0["text"] as? String }.joined(separator: " ")
            return try complete(text)
        }
        throw Problem("No complete transcript was returned.")
    }

    static func transcribe(_ provider: Provider, key: String, samples: [Float], prompt: PromptOptions = PromptOptions(), transport: Transport = send) async throws -> String {
        let request = try request(provider, key: key, audio: PCM.wave(samples), prompt: prompt)
        try Task.checkCancellation()
        let (data, status) = try await transport(request)
        try Task.checkCancellation()
        return try result(data, status: status, provider: provider)
    }

    static func editRequest(_ provider: Provider, key: String, text: String, prompt: PromptOptions) throws -> URLRequest {
        guard provider != .local, prompt.wantsEditing, !text.isEmpty,
              validKey(key) else {
            throw Problem("Choose a cloud provider and enter editing instructions.")
        }
        let openAI = provider == .openAI
        let url = openAI ? "https://api.openai.com/v1/responses" : "https://generativelanguage.googleapis.com/v1beta/interactions"
        var request = URLRequest(url: URL(string: url)!, timeoutInterval: 40)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if openAI { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        else { request.setValue(key, forHTTPHeaderField: "x-goog-api-key") }
        var body: [String: Any] = ["model": provider.editor, "store": false, "input": text]
        body[openAI ? "instructions" : "system_instruction"] = prompt.systemPrompt
        if openAI { body["reasoning"] = ["effort": "minimal"] }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    static func editResult(_ data: Data, status: Int, provider: Provider) throws -> String {
        guard provider != .local else { throw Problem("Invalid editing provider.") }
        if provider == .google { return try result(data, status: status, provider: provider) }
        guard (200...299).contains(status),
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["status"] as? String == "completed", let output = json["output"] as? [[String: Any]] else {
            throw Problem("No complete edit returned.")
        }
        return output.filter { $0["type"] as? String == "message" }
            .flatMap { $0["content"] as? [[String: Any]] ?? [] }
            .filter { $0["type"] as? String == "output_text" }
            .compactMap { $0["text"] as? String }.joined(separator: "\n")
    }

    static func edit(_ provider: Provider, key: String, text: String, prompt: PromptOptions, transport: Transport = send) async throws -> String {
        let request = try editRequest(provider, key: key, text: text, prompt: prompt)
        try Task.checkCancellation()
        let (data, status) = try await transport(request)
        try Task.checkCancellation()
        return try editResult(data, status: status, provider: provider)
    }

    static func send(_ request: URLRequest) async throws -> (Data, Int) {
        try Task.checkCancellation()
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 90
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request, delegate: NoRedirect())
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}
