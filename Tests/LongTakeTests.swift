import Foundation
@main struct LongTakeTests {
    static func main() async throws {
        for phrase in ["You know, it’s just like, ", "I think it’s just for me. ", "Before we do anything else I think we should confirm the decision. ", "yes ", "mm hmm ", "¡Muy bien! "] {
            let heard = "Keep our opening. " + String(repeating:phrase,count:24) + "Save the closing."
            let candidate = Recognition.checked(heard)
            precondition(candidate.needsReview && candidate.text == "Keep our opening. " + phrase + "Save the closing.", candidate.text)
        }
        for sentence in ["very very very very important", "no no no no no", "I think so. I think so.", "test test test", "It’s good. It’s good. It’s good."] {
            precondition(Recognition.checked(sentence) == Recognition(text: sentence))
        }
        let loop = "We should confirm this today. "
        let next = "We should wait for a reply."
        precondition(Recognition.checked(String(repeating:loop,count:15)+next).text == loop+next)
        let paragraph = String(repeating:"This is another complete thought. ",count:7)
        let transition = "Also, check the room."
        precondition(Spoken.paragraphs(paragraph+transition) == String(paragraph.dropLast())+"\n\n"+transition)
        precondition(!EditingIntegrity.preserves("Maybe twenty dollars.", "Maybe thirty dollars.", dictionary:""))
        precondition(!EditingIntegrity.preserves("Maybe twenty dollars.", "Twenty dollars.", dictionary:""))
        var parts = Recognition(text:"Please keep the blue notebook.")
        parts.append(Recognition(text:"Blue notebook on the desk."),overlapping:true)
        precondition(parts.text == "Please keep the blue notebook on the desk.")
        parts.append(Recognition(text:"On the desk."),overlapping:false)
        precondition(parts.text.hasSuffix("desk. On the desk."))
        for altered in ["Go live on Friday at 15:00 with Zora.", "Do not go live on Friday at 16:00 with Zora.", "Do not go live on Monday at 15:00 with Zora.", "Do not go live on Friday at 15:00 with Nora."] {
            precondition(!EditingIntegrity.preserves("Do not go live on Friday at 15:00 with Zora.", altered, dictionary:"Zora"))
        }
        let punctuation = [
            ("Send it to John, sorry, I mean James.", "Send it to James."),
            ("Can we meet on Thursday actually make that Friday at noon?", "Can we meet on Friday at noon?"),
            ("Hello comma how are you question mark", "Hello, how are you?"),
            ("Yes period let's go exclamation mark", "Yes. Let's go!"),
            ("Ingredients colon apples comma pears", "Ingredients: apples, pears"),
            ("client dash side", "client-side"),
            ("Note space dash read this", "Note — read this"),
            ("One new line two", "One\nTwo"),
            ("Are you there question mark.", "Are you there?"),
            ("Period.", "."),
            ("A period drama.", "A period drama."),
            ("I saw a dash cam.", "I saw a dash cam."),
            ("Check for colon cancer.", "Check for colon cancer."),
            ("The trial period is over.", "The trial period is over."),
            ("Say period or comma.", "Say period or comma."),
            ("The punctuation symbols are period and colon.", "The punctuation symbols are period and colon."),
            ("I like the word dash.", "I like the word dash."),
            ("I mean it.", "I mean it."),
            ("Don't send it to John.", "Don't send it to John."),
            ("Run “send it to John, sorry, I mean James.”", "Run “send it to John, sorry, I mean James.”")
        ]
        for (x,y) in punctuation {
            let got = Spoken.apply(x,polished:false)
            guard got == y else { throw Problem("Got \(got) expected \(y)") }
            precondition(Words.apply(x,mode:.faithful,dictionary:"") == x)
        }
        precondition(Words.apply("You know, we need it.",mode:.light,dictionary:"",polished:true) == "We need it.")
        let fix = WordCorrection("blue bird","Bluebird")!
        precondition(fix.corrected("🌏 The blue bird.") == "🌏 The Bluebird.")
        precondition(fix.corrected("Blue bird blue bird") == nil)
        precondition(fix.appending(to:"BLUE bird => Robin") == nil)
        precondition(fix.appending(to:String(repeating:"name\n",count:250)) == nil)
        precondition(WordCorrection("bird", "bird\nbird") == nil)
        precondition(WordCorrection("bird","$5")?.corrected("my bird@example.com") == nil)
        precondition(WordCorrection("bird","$5")?.corrected("my bird") == "my $5")
        var cfg = Settings()
        cfg.prompt.instructions = "Example"
        cfg.prompt.edit = true
        cfg.prompt.smart = true
        cfg.style = .verbatim
        precondition(!cfg.allowsEditor && !cfg.recognitionPrompt.smart && cfg.prompt.smart)
        cfg.style = .polished
        let restored = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(cfg))
        precondition(restored.style == .polished && restored.allowsEditor)
        cfg.titleSpelling = true
        precondition(Spelling.context(settings:cfg,secure:false,title:{"Acme Project — Notes"}).contains("Acme"))
        precondition(Spelling.context(settings:cfg,secure:true,title:{fatalError()}).isEmpty)
        precondition(Spelling.context(settings:cfg,secure:false,title:{"Private browsing"}).isEmpty)
        precondition(Spelling.context(settings:cfg,secure:false,title:{"Person@example.com"}).isEmpty)
        cfg.provider = .google
        precondition(Spelling.context(settings:cfg,secure:false,title:{fatalError()}).isEmpty)
        cfg.provider = .local
        cfg.style = .verbatim
        precondition(Spelling.context(settings:cfg,secure:false,title:{fatalError()}).isEmpty)
        var paused = AudioWindows()
        let signal = [Float](repeating:0.12, count:PCM.rate)
        let pause = [Float](repeating:0, count:2*PCM.rate)
        paused.add(signal+pause+signal)
        guard let start = paused.next(final:false), let end = paused.next(final:true) else { throw Problem("Joined across a long pause.") }
        precondition(!start.overlap && !end.overlap && start.samples + end.samples == signal+pause+signal)
        paused.add(signal+pause+signal)
        precondition(paused.next(final:false, seconds:PCM.uploadSeconds) == nil)
        precondition(paused.next(final:true, seconds:PCM.uploadSeconds)?.samples.count == 4*PCM.rate)
        print("PASS · long pause separates local decoder context without changing provider request count")
        var windows = AudioWindows()
        let voice = [Float](repeating:0.1,count: PCM.rate*6)
        var seen = 0
        for _ in 0..<600 {
            windows.add(voice)
            while let next = windows.next(final:false) {
                seen += next.samples.count - (next.overlap ? AudioWindows.tail : 0)
                precondition(next.samples.count <= PCM.rate*24)
            }
        }
        while let next = windows.next(final:true) {
            seen += next.samples.count - (next.overlap ? AudioWindows.tail : 0)
        }
        precondition(seen == 3600*PCM.rate && PCM.maxSeconds == 3600 && windows.pending.isEmpty)
        print("PASS · hour of continuous input, overlap accounting, spoken symbols, corrections, examples and Verbatim privacy")
        print("PASS · repeated sequences, preserved prefix and tail, emphasis, overlapping joins and fact changes")
    }
}
