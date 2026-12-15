import Foundation

/// A suspect recognition is a recoverable draft. Never silently deliver a
/// truncated recording or save the unbounded decoder output in history.
struct Recognition: Equatable, Sendable {
    var text = ""
    var needsReview = false
    var weak = false
    // One disputed passage, in memory only. No alternate history or automatic rewrite.
    var alternate: String?

    private static let word = try! NSRegularExpression(pattern: #"[\p{L}\p{M}\p{N}]+(?:['’][\p{L}\p{M}\p{N}]+)*"#)
    private static func words(_ text: String) -> [(key: String, range: NSRange)] {
        let s = text as NSString
        return word.matches(in: text, range: NSRange(location: 0, length: s.length)).map {
            (s.substring(with: $0.range).lowercased().replacingOccurrences(of: "’", with: "'"), $0.range)
        }
    }

    static func checked(_ text: String) -> Recognition {
        let tokens = words(text)
        guard tokens.count >= 8 else { return Recognition(text: text) }
        let raw = text as NSString
        var result = ""
        var cursor = 0
        var i = 0
        // Match normalized tokens, retaining original spelling and punctuation.
        // Two or three repeated phrases and short emphatic runs are common.
        while i < tokens.count {
            var matched = false
            let limit = min(64, (tokens.count - i) / 4)
            if limit == 0 { break }
            for period in 1...limit where tokens[i].key == tokens[i+period].key {
                let minimum = period == 1 ? 9 : period == 2 ? 7 : period < 6 ? 5 : 4
                guard tokens.count - i >= period * minimum else { continue }
                var end = i + period
                while end < tokens.count && tokens[end].key == tokens[end-period].key { end += 1 }
                guard end - i >= period * minimum else { continue }
                // If the next distinct thought starts like the loop, keep
                // that shared prefix. Drop a trailing unfinished cycle only at EOF.
                if end < tokens.count { end -= (end-i) % period }
                // Keep one copy, the preceding speech, and any distinct tail.
                var keep = tokens[i+period].range.location
                while keep > cursor && [161,191,8220,8216].contains(Int(raw.character(at: keep-1))) { keep -= 1 }
                result += raw.substring(with: NSRange(location: cursor, length: keep-cursor))
                cursor = end == tokens.count ? raw.length : tokens[end].range.location
                i = end
                matched = true
                break
            }
            if !matched { i += 1 }
        }
        guard cursor > 0 else { return Recognition(text: text) }
        result += raw.substring(from: cursor)
        return Recognition(text: result.trimmingCharacters(in: .whitespacesAndNewlines), needsReview: true)
    }

    mutating func append(_ next: Recognition, overlapping: Bool) {
        needsReview = needsReview || next.needsReview
        weak = weak || next.weak
        alternate = alternate ?? next.alternate
        var part = next.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !part.isEmpty else { return }
        if overlapping, !text.isEmpty {
            let tail = Self.words(String(text.suffix(220)))
            let head = Self.words(String(part.prefix(220)))
            let count = min(12, head.count, tail.count)
            if count > 0 {
                for n in (1...count).reversed() where tail.suffix(n).map(\.key) == head.prefix(n).map(\.key) {
                    if n > 1 || head[0].key.count >= 5 {
                        if n == head.count && part.count <= 220 { return }
                        if n < head.count {
                            let boundary = NSMaxRange(head[n-1].range)
                            let gap = (part as NSString).substring(with: NSRange(location: boundary, length: head[n].range.location-boundary))
                            if text.hasSuffix("."), !text.hasSuffix(".."), !gap.contains("."), n >= 2 { text.removeLast() }
                            part = (part as NSString).substring(from: head[n].range.location)
                        }
                    }
                    break
                }
            }
        }
        if !text.isEmpty { text += " " }
        text += part
    }
}

enum EditingIntegrity {
    private static let facts = try! NSRegularExpression(pattern: #"(?i)(?:[$€£]?\d+(?:[.:,/-]\d+)*%?|(?<![\p{L}\p{N}])(?:zero|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundred|thousand|million|billion|trillion|dollars?|cents?|percent|minus|plus|approximately|maybe|might|probably|perhaps|possibly|no|never|not|cannot|without|except|unless|before|after|only|[a-z]+n['’]t|monday|tuesday|wednesday|thursday|friday|saturday|sunday|today|tomorrow|yesterday|january|february|march|april|may|june|july|august|september|october|november|december)(?![\p{L}\p{N}]))"#)
    static func preserves(_ original: String, _ edited: String, dictionary: String) -> Bool {
        func keys(_ input: String) -> [String] {
            let s = input.lowercased().replacingOccurrences(of: "’", with: "'") as NSString
            return facts.matches(in: s as String, range: NSRange(location: 0, length: s.length)).map { s.substring(with: $0.range) }
        }
        guard !edited.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, keys(original) == keys(edited) else { return false }
        for line in dictionary.split(whereSeparator: \.isNewline).prefix(250) {
            let value = String(line).components(separatedBy: "=>").last?.trimmingCharacters(in: .whitespaces) ?? ""
            if !value.isEmpty, original.components(separatedBy: value).count != edited.components(separatedBy: value).count { return false }
        }
        return true
    }
}
