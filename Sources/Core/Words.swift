import Foundation

enum Words {
    // One pass prevents a replacement from triggering another rule. Longer phrases win.
    static func apply(_ source: String, mode: Cleanup, dictionary: String, polished: Bool = false) -> String {
        var text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard mode != .faithful else { return text }
        var replacements = [String: String]()
        for line in dictionary.split(whereSeparator: \.isNewline).prefix(250) {
            let parts = line.components(separatedBy: "=>").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let term = parts.first, !term.isEmpty, term.count <= 80,
                  let value = parts.last, !value.isEmpty, value.count <= 120, parts.count <= 2 else { continue }
            replacements[term.lowercased()] = value
        }
        if mode == .light { text = Spoken.apply(NaturalText.trimFillers(text), polished: polished) }
        let names = replacements.keys.sorted { $0.count > $1.count }.map(NSRegularExpression.escapedPattern)
        if !names.isEmpty, let regex = try? NSRegularExpression(
            pattern: #"(?<![\w@./-])(?:"# + names.joined(separator: "|") + #")(?![\w@/-]|\.\w)"#,
            options: .caseInsensitive) {
            let string = NSMutableString(string: text)
            for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
                if let value = replacements[string.substring(with: match.range).lowercased()] {
                    string.replaceCharacters(in: match.range, with: value)
                }
            }
            text = string as String
        }
        guard mode == .light else { return text }
        let formatted = NaturalText.format(text, protected: NaturalText.protectedWords(Array(replacements.values)))
        return polished ? Spoken.paragraphs(formatted) : formatted
    }
}
