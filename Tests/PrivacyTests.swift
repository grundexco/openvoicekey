import Foundation
import Security

// All providers, credentials and profiles here are disposable. No request
// enters a URLSession or a system credential service.
@main struct PrivacyTests {
    static func main() async throws {
        try migration()
        try keys()
        try await transport()
    }

    static func migration() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at:root) }
        let store = try Store(root)
        let legacy = Data(#"{"provider":"On device","localID":"base.en","cleanup":"Spelling","lexicon":"blue bird => Azure Bird","retention":7,"shortcutEnabled":true,"shortcut":2,"autoInsert":true,"autoCheck":false,"indicator":{"position":"Below the notch","style":"Compact","x":0.45,"y":0.8},"sounds":{"enabled":true,"volume":0.2,"processing":false}}"#.utf8)
        try legacy.write(to:store.file("settings.json"))
        let fixture = store.models.appendingPathComponent("ggml-base.en.bin")
        let marker = Data("disposable weights".utf8)
        try marker.write(to:fixture)
        let e = Entry(text:"Transient note",model:"test",seconds:1)
        let expired = Entry(date:Date().addingTimeInterval(-8*86400),text:"Old",model:"test",seconds:1)
        try store.save([e,expired],"history.json")
        var settings = try store.load(Settings.self,"settings.json")!
        let entries = try store.initialHistory(days:settings.retention)
        guard entries == [e], settings.shortcutEnabled, settings.shortcut == 2, settings.output == .cursor,
              settings.badge.style == .minimal, settings.sound.volume == 0.2, settings.lexicon.contains("Azure")
        else { throw Problem("Preview upgrade changed data.") }
        settings.badge.menuIcon = .key
        try store.save(settings,"settings.json")
        let saved = try Data(contentsOf:store.file("settings.json"))
        let permissions = try fm.attributesOfItem(atPath:store.file("settings.json").path)[.posixPermissions] as? Int
        precondition(permissions == 0o600)
        // An incomplete adjacent file must never take precedence over the commit.
        try Data("{".utf8).write(to:store.file("settings.json.partial"))
        let restarted = try Store(root)
        guard try restarted.load(Settings.self,"settings.json")?.badge.menuIcon == .key,
              try Data(contentsOf:fixture) == marker else { throw Problem("Interrupted upgrade.") }
        // Restore the prior synthetic settings and check the model and entries.
        try legacy.write(to:store.file("settings.json"),options:.atomic)
        guard try restarted.load(Settings.self,"settings.json")?.shortcut == 2,
              try restarted.initialHistory(days:7) == [e], try Data(contentsOf:fixture) == marker
        else { throw Problem("Fixture rollback failed.") }
        for file in ["settings.json","history.json"] {
            let corrupt = Data("{truncated".utf8)
            try corrupt.write(to:store.file(file))
            if file == "settings.json" {
                precondition((try? store.load(Settings.self,file)) == nil)
            } else { precondition((try? store.initialHistory(days:7)) == nil) }
            guard try Data(contentsOf:store.file(file)) == corrupt else { throw Problem("Corruption overwritten.") }
        }
        let cleared = try store.initialHistory(days:0)
        precondition(cleared.isEmpty && !fm.fileExists(atPath:store.file("history.json").path))
        try saved.write(to:store.file("settings.json"))
        // Force an invalid write destination without touching disk permissions.
        precondition((try? store.save(settings,"settings.json/failure")) == nil)
        guard try Data(contentsOf:store.file("settings.json")) == saved else { throw Problem("Failed write damaged settings.") }
        print("PASS · disposable profile upgrade, interrupted staging, settings rollback, model marker, retention, corruption and failed write")
    }

    static func keys() throws {
        var calls = 0
        let failed = { (_: CFDictionary, _: UnsafeMutablePointer<CFTypeRef?>) -> OSStatus in
            calls += 1
            return errSecInteractionNotAllowed
        }
        precondition((try? Secrets.read(.local,lookup:failed)) == nil && calls == 0)
        for provider in [Provider.openAI,.google] {
            precondition((try? Secrets.read(provider,lookup:failed)) == nil)
            let noKey = try? Secrets.read(provider) { _, item in
                item.pointee = Data("invalid\nkey".utf8) as CFData
                return errSecSuccess
            }
            precondition(noKey == nil)
            try Secrets.remove(provider) { _ in errSecItemNotFound }
            precondition((try? Secrets.remove(provider) { _ in errSecAuthFailed }) == nil)
            for invalid in ["", "two words", "invisible\u{00}", "a\r\nb"] {
                precondition((try? Cloud.request(provider,key:invalid,audio:Data())) == nil)
            }
        }
        precondition(calls == 2)
        print("PASS · fake locked Keychain, malformed keys, deletion failure and idempotent removal")
    }

    static func transport() async throws {
        var calls = [String]()
        let failing: Cloud.Transport = { request in
            guard let host = request.url?.host, request.url?.query == nil,
                  let body = request.httpBody, body.range(of:Data("fixture-token".utf8)) == nil,
                  request.httpMethod == "POST" else { throw Problem("Request envelope leaked key.") }
            calls.append(host)
            return (Data("fixture-token private response".utf8),401)
        }
        var prompt = PromptOptions()
        prompt.edit = true
        prompt.instructions = "Remove filler words"
        for provider in [Provider.local,.google,.openAI] {
            calls.removeAll()
            for editing in [false,true] {
                do {
                    if editing {
                        _ = try await Cloud.edit(provider,key:"fixture-token",text:"fixture",prompt:prompt,transport:failing)
                    } else {
                        _ = try await Cloud.transcribe(provider,key:"fixture-token",samples:[0.1],transport:failing)
                    }
                    throw Problem("Accepted denied response.")
                } catch {
                    precondition(!error.localizedDescription.contains("fixture-token") && error.localizedDescription != "Accepted denied response.")
                }
            }
            let host = provider == .google ? "generativelanguage.googleapis.com" : "api.openai.com"
            precondition(calls == (provider == .local ? [] : [host,host]))
        }
        print("PASS · injected transcription and editing transport, zero local requests, no automatic fallback or error-body leakage")
    }
}
