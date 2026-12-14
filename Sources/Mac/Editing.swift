import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

enum Editing {
    static var available: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26, *), case .available = SystemLanguageModel.default.availability { return true }
        #endif
        return false
    }

    static func run(_ text: String, settings: Settings) async throws -> String {
        let prompt = settings.prompt
        guard prompt.wantsEditing else { return text }
        let edited: String
        if settings.provider == .local {
            #if canImport(FoundationModels)
            if #available(macOS 26, *), available {
                let session = LanguageModelSession(instructions: prompt.systemPrompt)
                edited = try await session.respond(to: text).content
            } else { throw Problem("On-device editing is unavailable.") }
            #else
            throw Problem("This build has no on-device text editor.")
            #endif
        } else {
            edited = try await Cloud.edit(settings.provider, key: Secrets.read(settings.provider), text: text, prompt: prompt)
        }
        try Task.checkCancellation()
        let result = edited.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { throw Problem("The editor did not return text.") }
        return result
    }
}
