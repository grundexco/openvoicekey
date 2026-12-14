import Foundation

// No network or learned model. These examples are also the written contract
// for how far the default formatter is allowed to go.
@main struct FormattingTests {
    static func main() throws {
        let cases: [(String, String)] = [
            ("um I need apples bananas and oranges", "I need apples, bananas, and oranges."),
            ("buy milk eggs and bread", "Buy milk, eggs, and bread."),
            ("compare speed accuracy and reliability", "Compare speed, accuracy, and reliability."),
            ("please check the logs. then send me the report.", "Please check the logs. Then send me the report."),
            ("get a cable a mic and a stand", "Get a cable, a mic, and a stand."),
            ("I need three things speed accuracy and privacy", "I need three things: speed, accuracy, and privacy."),
            ("please include the following logs screenshots and timestamps", "Please include the following: logs, screenshots, and timestamps."),
            ("we need apples, bananas, and oranges.", "We need apples, bananas, and oranges."),
            ("Compare macOS Windows and Linux", "Compare macOS, Windows, and Linux."),
            ("first check the logs second run the tests third report the failures", "First, check the logs. Second, run the tests. Third, report the failures."),
            ("review the latest change and check every test then show me the failures do not publish anything",
             "Review the latest change and check every test. Then show me the failures. Do not publish anything."),
            ("I want you to look at the latest update I need you to keep every detail can you tell me what changed",
             "I want you to look at the latest update. I need you to keep every detail. Can you tell me what changed?"),
            ("I think the estimate might be $1,240.50 please do not change it until Maya confirms",
             "I think the estimate might be $1,240.50. Please do not change it until Maya confirms."),
            ("Please keep all four versions I mean three versions actually keep all four",
             "Please keep all four versions I mean three versions actually keep all four."),
            ("I’m not sure if I want to do that yet", "I’m not sure if I want to do that yet."),
            ("I want you to review the whole pull request and then summarize the main risks and then test it",
             "I want you to review the whole pull request. And then summarize the main risks. And then test it."),
            ("please check the new build on my Mac make sure it runs offline also tell me about any warnings",
             "Please check the new build on my Mac. Make sure it runs offline. Also tell me about any warnings."),
            ("I need apples bananas and oranges then send me the receipt",
             "I need apples, bananas, and oranges. Then send me the receipt."),
            ("could you explain what changed in this version and please include any risks",
             "Could you explain what changed in this version? And please include any risks."),
            ("the result looks right I think we should try it again",
             "The result looks right. I think we should try it again."),
            ("please run this locally do not send the recordings to anyone",
             "Please run this locally. Do not send the recordings to anyone."),
            ("do not send it", "Do not send it"),
            ("not 15 no I meant 50", "Not 15 no I meant 50"),
            ("um, use git hub then open the logs", "Use GitHub. Then open the logs."),
            ("run npm test", "Run npm test"),
            ("I want you to", "I want you to"),
            ("uh, uh.", ""),
            ("um, uh, Try this.", "Try this."),
            ("That, um, uh, helps.", "That helps."),
            ("Yes um.", "Yes."),
            ("super super super super important", "Super super super super important")
        ]
        let untouched = [
            "No, no, no. Keep both.", "Please, please keep this!", "Do not pay $1,200.50.",
            "I don’t know whether I need to.", "If that fails I want to know.",
            "The first draft and second draft", "Keep the first three items",
            "I know you think I want you to send it.", "I need peanut butter and jelly.",
            "Mix black beans and rice.", "Use the following safety rules for deployment.",
            "Check the following log entries and alerts.", "I need three things to change first.",
            "I need three things apples and bananas.", "I need the following to be working.",
            "Please tell me which settings I need to change.", "Explain the difference between what I need and what I want.",
            "We need proof that the proposals make sure the app works.",
            "I am asking everyone here to please use this.",
            "Use the word and.", "Please use the file from the directory README.md",
            "Please go to the meetings at 9 a.m. then come back.",
            "Check the latest draft for Dr. stone.", "Meet at noon if possible then come back.",
            "I need to see the notes I want to send.", "Remember the file called First Draft.",
            "Maybe we should wait a little longer and then send it.",
            "Please leave the command as git status --short", "Do not replace Alice Smith and Bob.",
            "Use 1.25 not 1.52 or 1.025.", "Set a timer for 10 minutes and 30 seconds.",
            "Meet at 8:35 a.m. on May 3.", "Call Maya Chen and Alex.",
            "Say “um, I want you to” exactly.", "Say uh-huh.", "UM and UH",
            "Keep \u{201C}first check this second check that\u{201D} unchanged.",
            "https://example.org/v1.2?q=x", "mira@example.org", "src/main.swift",
            "npm run build -- --dry-run", "git status --short", "foo_bar = 2", "iOS 18", "eBay", "OpenAI",
            "Use " + String(Unicode.Scalar(96)) + "do not edit" + String(Unicode.Scalar(96)) + " literally.",
            "First line\nsecond line", "東京 と 大阪", "¿Dónde está el café?", "🤝 你好"
        ]
        let dict = "git hub => GitHub\niOS\nOpenAI\neBay"
        let joins = [
            ("Start.", "", "The results.", " The results."),
            ("Hi! ", "", "The cat", "The cat"),
            ("go ", "", "The cat.", "the cat."),
            ("so,", "", "The cat", " the cat"),
            ("go\n", "", "The cat", "The cat"),
            ("go ", ".", "The answer.", "the answer"),
            ("café", "", "And tea", " and tea"),
            ("go", "", "Élodie", " Élodie"),
            ("go", "", "git status", " git status"),
            ("go", "", "They’re here", " they’re here"),
            ("go", "", "US", " US"),
            ("go", "", "$1,200", " $1,200"),
            ("go", "", "Open-Source", " Open-Source"),
            ("go", ".", "The U.S.", " the U.S."),
            ("go", "", "May", " May"),
            ("go", "", "MyApp", " MyApp"),
            ("go ", "h", "The answer", "the answer "),
            ("", "n", "New", "New "),
            ("", "", "Hi", "Hi")
        ]
        var failures = 0
        for mode in Cleanup.allCases {
            var initial = Settings()
            initial.cleanup = mode
            let data = try JSONEncoder().encode(initial)
            let raw = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            precondition(raw["cleanup"] as? String == mode.rawValue && raw["adjacentText"] == nil)
            let decoded = try JSONDecoder().decode(Settings.self, from: data)
            precondition(decoded.cleanup == mode && !decoded.useNearbyText)
        }
        for (left,right,text,expected) in joins {
            let output = WritingBoundary.classify(left: left, right: right)?.joining(text,dictionary:"")
            if output != expected { print("FAIL · join", left, text, "got", output ?? "<nil>", "expected", expected); failures += 1 }
        }
        precondition(WritingBoundary.classify(left:"abc", right:"d") == nil)
        precondition(NaturalText.insertionFragment("I need you to.") == "I need you to")
        precondition(NaturalText.insertionFragment("I would like to.") == "I would like to")
        precondition(NaturalText.insertionFragment("I need you to stop.") == "I need you to stop.")
        precondition(NaturalText.insertionFragment("Type the word and.") == "Type the word and.")
        for (source, expected) in cases + untouched.map({ ($0, $0) }) {
            let result = Words.apply(source, mode: Settings().cleanup, dictionary: dict)
            if result != expected { print("FAIL", source.debugDescription, "got", result.debugDescription, "expected", expected.debugDescription); failures += 1 }
            if Words.apply(result, mode: Settings().cleanup, dictionary: dict) != result {
                print("FAIL · not stable", result.debugDescription)
                failures += 1
            }
            if Words.apply(source, mode: .faithful, dictionary: dict) != source { failures += 1 }
        }
        guard failures == 0 else { print("FAILED", failures); exit(1) }
        print("PASS ·", cases.count + untouched.count, "formatting contracts, stable results, Faithful bypass and", joins.count, "cursor examples")
    }
}
