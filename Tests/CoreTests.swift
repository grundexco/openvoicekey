import Foundation

@main struct CoreTests {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try Store(root)
        let now = Date()
        let entry = Entry(text: "Synthetic", model: "test", seconds: 1)
        let old = Entry(date: now.addingTimeInterval(-86400), text: "Expired", model: "test", seconds: 2)
        let bounded = try store.keep([entry,old], days: 1, now: now)
        let saved = try store.load([Entry].self, "history.json")
        precondition(saved == [entry] && bounded == saved)
        let capped = try store.keep(Array(repeating: entry, count: 502), days: 7)
        precondition(capped.count == 500)
        _ = try store.keep(capped, days: 0)
        precondition(!FileManager.default.fileExists(atPath: store.file("history.json").path))
        let dictionary = "github\ngit hub => GitHub\nGitHub\nriver => River\nriver labs => River Labs\niOS"
        let raw = "Um, send it to river labs on git hub."
        precondition(Words.apply(raw, mode: .faithful, dictionary: dictionary) == raw)
        precondition(Words.apply(raw, mode: .spelling, dictionary: dictionary) == "Um, send it to River Labs on GitHub.")
        precondition(Words.apply(raw, mode: .light, dictionary: dictionary) == "Send it to River Labs on GitHub.")
        for example in ["Do not send $15 to UM.", "Visit github.com or river@example.com.", "Say “um” or uh-huh.", "iOS 18"] {
            precondition(Words.apply(example, mode: .light, dictionary: dictionary) == example)
        }
        precondition(Words.apply("Um, uh.", mode: .light, dictionary: "") == "")
        var session = Session()
        let stale = session.begin()!
        precondition(session.begin() == nil)
        session.cancel()
        for _ in 0..<100 {
            let id = session.begin()!
            precondition(!session.transition(stale, to: .listening))
            precondition(session.transition(id, to: .listening))
            precondition(session.transition(id, to: .decoding))
            precondition(session.transition(id, to: .idle))
            precondition(!session.transition(id, to: .idle))
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: "Resources/models.json"))
        let catalog = try Catalog.parse(data)
        precondition(catalog.models.contains(where: { $0.id == Settings().localID }))
        let malicious = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "base.en", with: "../escape")
        precondition((try? Catalog.parse(Data(malicious.utf8))) == nil)
        try Data("bad download".utf8).write(to: store.file("bad"))
        precondition((try? catalog.models[0].verify(store.file("bad"))) == nil)
        let wav = PCM.wave([0, 0.4, -0.1])
        precondition(wav.count == 50 && wav.starts(with: "RIFF".utf8))
        precondition((try? Cloud.request(.local, key: "placeholder", audio: wav)) == nil)
        let first = try Cloud.request(.openAI, key: "placeholder", audio: wav)
        let second = try Cloud.request(.google, key: "example", audio: wav)
        precondition(first.url?.host == "api.openai.com" && first.url?.query == nil)
        precondition(first.value(forHTTPHeaderField: "Authorization") == "Bearer placeholder")
        precondition(first.httpBody!.range(of: wav) != nil)
        precondition(second.url?.host == "generativelanguage.googleapis.com" && second.url?.query == nil)
        precondition(second.value(forHTTPHeaderField: "x-goog-api-key") == "example")
        let body = try JSONSerialization.jsonObject(with: second.httpBody!) as! [String: Any]
        precondition(body["store"] as? Bool == false)
        precondition((body["input"] as? [[String:String]])?.first?["data"] == wav.base64EncodedString())
        let response = Data(#"{"status":"completed","steps":[{"type":"user_input","content":[{"type":"text","text":"skip"}]},{"type":"model_output","content":[{"type":"text","text":"Done"}]}]}"#.utf8)
        let secondText = try Cloud.result(response, status: 200, provider: .google)
        let firstText = try Cloud.result(Data(#"{"text":"Done"}"#.utf8), status: 200, provider: .openAI)
        precondition(firstText == "Done" && secondText == "Done")
        precondition((try? Cloud.result(response, status: 401, provider: .google)) == nil)
        precondition((try? Cloud.result(response, status: 429, provider: .openAI)) == nil)
        print("PASS · retention, cleanup, dictionary, 100 session cycles, catalog, hashes, WAV & cloud fixtures")
    }
}
