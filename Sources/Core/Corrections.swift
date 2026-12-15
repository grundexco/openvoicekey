import Foundation

/// Explicit changes only. Never observe the destination app after delivery.
struct WordCorrection {
    let heard: String
    let intended: String

    init?(_ original: String, _ replacement: String) {
        let a = original.trimmingCharacters(in: .whitespaces)
        let b = replacement.trimmingCharacters(in: .whitespaces)
        guard (1...80).contains(a.count), (1...120).contains(b.count), a != b,
              a.contains(where: \.isLetter),
              [a,b].allSatisfy({ !$0.contains("=>") && !$0.unicodeScalars.contains {
                  $0.properties.isBidiControl || CharacterSet.controlCharacters.contains($0) ||
                  CharacterSet.newlines.contains($0)
              } }) else { return nil }
        heard = a
        intended = b
    }
    func appending(to dictionary: String) -> String? {
        let rows = dictionary.split(whereSeparator: \.isNewline)
        guard rows.count < 250, !rows.contains(where: {
            let key = String($0).components(separatedBy:"=>")[0].trimmingCharacters(in:.whitespaces)
            return key.caseInsensitiveCompare(heard) == .orderedSame
        }) else { return nil }
        let line = heard + " => " + intended
        return dictionary.isEmpty ? line : dictionary + (dictionary.last?.isNewline == true ? "" : "\n") + line
    }
    func corrected(_ transcript: String) -> String? {
        let pattern = #"(?<![\w@./-])"# + NSRegularExpression.escapedPattern(for: heard) + #"(?![\w@/-]|\.\w)"#
        guard let re = try? NSRegularExpression(pattern: pattern, options:.caseInsensitive) else { return nil }
        let matches = re.matches(in:transcript, range:NSRange(transcript.startIndex...,in:transcript))
        guard matches.count == 1 else { return nil }
        let result = (transcript as NSString).replacingCharacters(in: matches[0].range, with: intended)
        return result == transcript ? nil : result
    }
}
