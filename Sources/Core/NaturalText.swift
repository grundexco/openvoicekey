import Foundation

// English punctuation only. Keep the recognizer's words, whitespace, and order.
// A break needs a reason in the language. Elapsed time or word count alone
// must never turn a qualification into a separate instruction.
enum NaturalText {
    private static let tools: Set<String> = [
        "git", "npm", "npx", "node", "pnpm", "yarn", "brew", "sudo", "cd", "ls", "curl", "docker",
        "python", "python3", "swift", "swiftc", "cargo", "bash", "zsh", "ssh", "pip", "grep", "echo"
    ]
    static func literal(_ text: String) -> Bool {
        guard let head = text.split(maxSplits: 1, whereSeparator: \.isWhitespace).first else { return true }
        return tools.contains(String(head)) || head.contains(where: { "/@_=<>$`".contains($0) })
            || head.hasPrefix("-") || head.hasPrefix("#") || text.contains(" --")
    }

    private static let quoted = try! NSRegularExpression(pattern: #"[“”"‘`]|(?:^|\s)'\w"#)
    private static let hesitation = try! NSRegularExpression(
        pattern: #"(?<![\w/@.'“"‘`-])(?:[Uu]m+|[Uu]h+)(?:,?\h+|(?=[.!?]?$))"#)
    static func trimFillers(_ text: String) -> String {
        guard !literal(text) else { return text }
        // Leave examples inside quotes alone, including an unmatched opening quote.
        let range = NSRange(text.startIndex..., in: text)
        let limit = quoted.firstMatch(in: text, range: range)?.range.location ?? range.length
        let source = text as NSString
        let result = NSMutableString(string: text)
        var cuts = [(NSRange, String)]()
        for match in hesitation.matches(in: text, range: range) where NSMaxRange(match.range) <= limit {
            var cut = match.range
            let before = source.substring(with: NSRange(location: max(0, cut.location - 12), length: min(12, cut.location)))
            if ["say ", "spell ", "type ", "word ", "literal "].contains(where: { before.lowercased().hasSuffix($0) }) { continue }
            // Adjacent hesitations may share a comma. Consume it only once.
            let left = cuts.last.map { NSMaxRange($0.0) } ?? 0
            var replacement = ""
            if before.hasSuffix(", "), cut.location - 2 >= left, source.substring(with: cut).contains(",") {
                cut.location -= 2
                cut.length += 2
                replacement = " "
            } else if before.hasSuffix(" "), cut.location > left, !source.substring(with: cut).hasSuffix(" ") {
                cut.location -= 1
                cut.length += 1
            }
            cuts.append((cut, replacement))
        }
        for (range, value) in cuts.reversed() { result.replaceCharacters(in: range, with: value) }
        let cleaned = (result as String).trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.rangeOfCharacter(from: .alphanumerics) == nil && cleaned != text ? "" : cleaned
    }

    private static let actions: Set<String> = [
        "add", "build", "change", "check", "clean", "compare", "copy", "create", "delete", "describe",
        "draft", "explain", "find", "fix", "get", "give", "help", "include", "keep", "leave", "let",
        "list", "look", "make", "move", "open", "plan", "publish", "read", "remove", "report", "return",
        "review", "run", "save", "send", "show", "split", "start", "stop", "summarize", "take", "tell",
        "test", "try", "update", "use", "verify", "write", "improve", "optimize", "ensure", "handle",
        "implement", "format", "focus", "put", "turn", "preserve", "analyze", "identify", "continue"
    ]
    private static let unfinished: Set<String> = [
        "a", "an", "the", "for", "of", "to", "with", "from", "because", "and", "or", "but", "if",
        "that", "when", "unless", "whether", "until", "than", "your", "my", "our", "their", "so", "then"
    ]
    private static let dependent: Set<String> = [
        "if", "unless", "whether", "because", "when", "while", "although", "before", "until", "since",
        "maybe", "perhaps", "assuming", "provided"
    ]
    private static let cues: Set<String> = [
        "need", "want", "get", "include", "bring", "buy", "add", "list", "compare", "pack", "check",
        "review", "show", "use", "send", "pick", "take", "following", "things", "items", "options"
    ]
    private static let ordinal: Set<String> = ["first", "second", "third", "fourth", "fifth", "finally"]
    private static let colors: Set<String> = ["red", "orange", "yellow", "green", "blue", "purple", "pink", "black", "white", "gray", "grey", "brown"]
    private static let systems: Set<String> = ["mac", "macos", "linux", "windows", "ios", "ipados", "android", "watchos"]
    // Singular words need evidence that they are peers. Avoid treating an
    // arbitrary compound (such as “log entries”) as several separate items.
    private static let peers: [Set<String>] = [
        colors, systems,
        ["milk", "eggs", "bread", "cheese", "butter", "apples", "bananas", "oranges", "rice", "beans"],
        ["coffee", "tea", "water", "juice", "milk"],
        ["speed", "accuracy", "privacy", "reliability", "performance", "cost", "price", "quality", "latency",
         "size", "safety", "security", "usability", "stability", "memory", "accessibility", "compatibility"]
    ]
    private static let marks = CharacterSet(charactersIn: ".,;:!?")
    private static func key(_ raw: String) -> String {
        raw.trimmingCharacters(in: marks).lowercased().replacingOccurrences(of: "’", with: "'")
    }
    static func protectedWords(_ values: [String]) -> Set<String> {
        Set(values.flatMap { $0.split(whereSeparator: \.isWhitespace).map { key(String($0)) } })
    }

    private static func title(_ raw: String, protected: Set<String>) -> String {
        guard let first = raw.first, first.isASCII, first.isLowercase,
              !protected.contains(key(raw)), !literal(raw),
              !raw.dropLast().contains("."), !raw.dropFirst().contains(where: \.isUppercase) else { return raw }
        return first.uppercased() + raw.dropFirst()
    }

    static func format(_ text: String, protected: Set<String>) -> String {
        guard !text.isEmpty, !literal(text) else { return text }
        var tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return text }
        let first = title(tokens[0], protected: protected)
        let originalFirst = tokens[0]
        tokens[0] = first
        // Do not reflow structured text, examples, code, or quoted material.
        guard tokens.count >= 3, tokens.joined(separator: " ") == first + text.dropFirst(originalFirst.count),
              quoted.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) == nil,
              !text.contains(where: { "[]={}<>()".contains($0) }) else {
            return first + text.dropFirst(originalFirst.count)
        }
        let words = tokens.map(key)
        let n = words.count
        func w(_ i: Int) -> String { words.indices.contains(i) ? words[i] : "" }
        func plain(_ i: Int) -> Bool {
            guard words.indices.contains(i), let last = tokens[i].last else { return false }
            return last.isLetter || last.isNumber
        }
        func question(_ i: Int) -> Bool {
            ["can", "could", "would", "will"].contains(w(i)) && w(i+1) == "you"
        }
        func sequence(_ i: Int) -> Bool {
            ordinal.contains(w(i)) && (actions.contains(w(i+1)) || w(i+1) == "please")
        }
        func request(_ i: Int) -> Bool {
            let a = w(i), b = w(i+1)
            // “The notes I want to send” is often a relative clause.
            return (a == "i" && ["need", "want", "also"].contains(b) && w(i+2) != "to")
                || (a == "i" && b == "think" && w(i+2) == "we" && w(i+3) == "should")
                || (a == "we" && ["need", "should", "also"].contains(b) && w(i+2) != "to")
                || (a == "please" && (actions.contains(b) || b == "do" || b == "don't"))
                || (a == "do" && b == "not" && actions.contains(w(i+2)))
                || (a == "don't" && actions.contains(b))
                || (["then", "next", "also"].contains(a) && actions.contains(b))
                || question(i)
        }
        func addList(_ start: Int, _ end: Int) -> Bool {
            // A bounded suffix avoids searches through an entire long take.
            guard end - start >= 3, plain(end - 1) || tokens[end-1].hasSuffix(".") else { return false }
            let lower = max(start, end - 15)
            guard let cue = (lower..<end-2).last(where: { cues.contains(w($0)) }) else { return false }
            let base = cue + 1
            let count = ["things", "items", "options"].contains(w(cue))
                ? ["three":3, "3":3, "four":4, "4":4, "five":5, "5":5][w(cue-1)] : nil
            let explicit = count != nil || (w(cue) == "following" && w(cue-1) == "the")
            guard (base..<end-1).allSatisfy(plain), !tokens[cue].hasSuffix(",") else { return false }
            let articles: Set<String> = ["a", "an", "the"]
            let hasJoin = ["and","or"].contains(w(end-2))
            var commas = [Int]()
            if end - base == 7, w(base+4) == "and", [base,base+2,base+5].allSatisfy({ articles.contains(w($0)) }),
               (count == nil || count == 3), [base+1,base+3,base+6].allSatisfy({ w($0).allSatisfy(\.isLetter) }) {
                commas = [base+1,base+3]
            } else {
                let ids = Array(base..<end).filter { !hasJoin || $0 != end-2 }
                let items = ids.map(w)
                guard (3...6).contains(items.count), Set(items).count == items.count,
                      items.allSatisfy({ $0.count > 1 && $0.allSatisfy(\.isLetter) &&
                          !unfinished.contains($0) && !dependent.contains($0) &&
                          !["not","no","only","never","except","are","be","in","on","we","is","you","please"].contains($0) }),
                      count == nil || count == items.count else { return false }
                let parallel = peers.contains { family in items.allSatisfy(family.contains) }
                    || items.allSatisfy { $0.count > 3 && $0.hasSuffix("s") && !$0.hasSuffix("ss") && !$0.hasSuffix("ous") }
                guard (count != nil && hasJoin) || parallel else { return false }
                commas = Array(ids.dropLast())
            }
            if explicit && plain(cue) { tokens[cue] += ":" }
            for i in commas { tokens[i] += "," }
            return true
        }
        var start = 0, subordinate = false, structured = false
        var numbered = false
        for i in 0..<n {
            if i > 0 && (tokens[i-1].last.map { ".!?".contains($0) } ?? false) {
                let previous = w(i-1)
                let abbreviation = previous.count == 1 || previous.contains(".") ||
                    ["mr","ms","mrs","dr","prof","st","etc","vs","fig","no"].contains(previous)
                if !abbreviation && request(i) { tokens[i] = title(tokens[i], protected: protected) }
                start = i
                subordinate = false
                structured = false
                numbered = false
            }
            let step = sequence(i) && (numbered || (w(i) == "first" && (i+1..<min(n,i+30)).contains { w($0) == "second" && sequence($0) }))
            let prior = w(i-1)
            let independent = !subordinate && !unfinished.contains(prior)
                && !["know","think","like","said","says","ask","mean","guess","sure","why","what","how","where","maybe","not","please","also","that"].contains(prior)
            let first = w(start)
            let directive = actions.contains(first) || ["please", "then", "next", "also"].contains(first)
                || (["i", "we"].contains(first) && ["want","need"].contains(w(start+1)))
                || (first == "and" && request(start+1)) || question(start)
            let followup = directive && w(i) == "and" && request(i+1) && i - start >= 6
            let ensure = directive && (!["i","we"].contains(first) || w(start+2) == "you")
                && w(i) == "make" && w(i+1) == "sure"
            let warning = w(i) == "don't" || (w(i) == "do" && w(i+1) == "not")
            let minWords = step || w(i) == "then" || numbered ? 2 : (warning || w(i+1) == "think" ? 4 : 5)
            let enough = i - start >= minWords
            if enough && independent && (step || request(i) || followup || ensure) && plain(i-1) && w(i+1) != "" {
                _ = addList(start, i)
                tokens[i-1] += question(start) ? "?" : "."
                tokens[i] = title(tokens[i], protected: protected)
                start = i
                structured = true
            }
            if step && i == start {
                numbered = true
                structured = true
                if plain(i) { tokens[i] += "," }
            }
            if dependent.contains(w(i)) { subordinate = true }
        }
        let listed = addList(start, n)
        let complete = n - start >= 7 && (actions.contains(w(start)) || ["i","i'm","we","please","it","you","this"].contains(w(start)) || question(start))
        if (listed || structured || complete), plain(n-1), !unfinished.contains(w(n-1)),
           !tokens[n-1].contains(where: { "/@_".contains($0) }),
           (!tokens[n-1].contains(".") || tokens[n-1].last?.isNumber == true), !w(n-1).isEmpty {
            tokens[n-1] += question(start) ? "?" : "."
        }
        return tokens.joined(separator: " ")
    }
}

// A boundary contains classifications only. It can come from the last text
// we sent or, with explicit permission, a tiny range at the insertion point.
struct WritingBoundary: Equatable {
    enum Start { case sentence, continuation, opening }
    enum End { case clear, punctuation, word }
    let start: Start
    let space: Bool
    let end: End

    static func classify(left: String, right: String = "") -> Self? {
        let next = right.first
        let end: End = next.map { $0.isLetter || $0.isNumber ? .word : (",.!?;:".contains($0) ? .punctuation : .clear) } ?? .clear
        guard let edge = left.last else { return Self(start: .sentence, space: false, end: end) }
        guard let c = left.reversed().first(where: { !$0.isWhitespace || $0.isNewline }) else { return nil }
        if c.isNewline { return Self(start: .sentence, space: false, end: end) }
        if "([“‘".contains(c) { return Self(start: .opening, space: false, end: end) }
        let terminal = ".!?…".contains(c)
        let latin = c.unicodeScalars.first.map { $0.value <= 0x024F } ?? false
        guard terminal || (latin && (c.isLetter || c.isNumber)) || ",;:)”’".contains(c) else { return nil }
        if end == .word && !edge.isWhitespace && (edge.isLetter || edge.isNumber) { return nil }
        return Self(start: terminal ? .sentence : .continuation, space: !edge.isWhitespace, end: end)
    }

    func joining(_ text: String, dictionary: String) -> String {
        guard let first = text.first else { return text }
        let literal = NaturalText.literal(text)
        var result = text
        if !literal && start == .continuation && first.isASCII && first.isUppercase {
            let token = String(text.prefix(while: { !$0.isWhitespace && !",;:!?".contains($0) }))
            let protected = NaturalText.protectedWords([dictionary.replacingOccurrences(of: "=>", with: " ")])
            if NaturalText.canLower(token, protected: protected) {
                result = first.lowercased() + text.dropFirst()
            }
        }
        if !literal && end == .punctuation && result.hasSuffix(".") && !result.hasSuffix(".."),
           let last = result.split(separator: " ").last, !last.dropLast().contains("."), last.count > 2 {
            result.removeLast()
        }
        if space && !",.!?;:)]".contains(first) { result = " " + result }
        if end == .word, result.last?.isWhitespace == false { result += " " }
        return result
    }
}

extension NaturalText {
    // Recognition capitalizes every take. Only lower familiar function words
    // and verbs, never arbitrary names, mixed case, first-person I or acronyms.
    private static let continuations: Set<String> = [
        "a","an","the","this","that","these","those","it","its","it's","and","but","or","because",
        "so","if","then","when","while","which","who","what","where","how","why","whether","also",
        "you","we","they","he","she","my","your","our","their","his","her","me","us","them",
        "is","are","was","were","do","don't","does","did","not","to","be","been","have","has","had",
        "would","should","could","can","just","only","very","really","more","less","all","any",
        "on","into","in","for","at","as","from","by","after","before","with","without","about","of",
        "probably","possibly","maybe","already","even","actually","continue","further","please","first","second","third","next","finally","instead","still","want","need","like",
        "we're","you're","they're","we've","you've","they've","that's","there's","let's","isn't","can't","won't"
    ]
    static func canLower(_ token: String, protected: Set<String>) -> Bool {
        let name = key(token)
        return !token.dropFirst().contains(where: \.isUppercase) && !protected.contains(name) &&
            (continuations.contains(name) || actions.contains(name))
    }

    // Whisper sometimes closes a cut-off phrase with a period. Never go back
    // and edit previous text. Omit just that stop on very clear open endings.
    static func insertionFragment(_ text: String) -> String {
        guard text.hasSuffix("."), !literal(text), !text.contains("\n"),
              quoted.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) == nil else { return text }
        let tail = text.dropLast().split(separator: " ").suffix(3)
        guard tail.count == 3, let last = tail.last, let before = tail.dropLast().last,
              !["word","type","say","letter","named","called"].contains(before.lowercased()) else { return text }
        if ["the","my","our","your","their","because","whether","and","but"].contains(last)
            || (last == "to" && ["you","them","us","it","want","need","like"].contains(before)) {
            return String(text.dropLast())
        }
        return text
    }
}
