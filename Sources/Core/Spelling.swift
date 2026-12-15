import Foundation

// Restrict temporary hints to words the user explicitly selects. Never pass
// whole window text to either a recognizer or a prompt editor.
enum Spelling {
    static func candidates(_ lines: [String]) -> [String] {
        var seen = Set<String>()
        var result = [String]()
        for line in lines.prefix(150) {
            for part in line.split(whereSeparator: \.isWhitespace) {
                let word = String(part).trimmingCharacters(in: CharacterSet(charactersIn: "“”\"'«»(),;:!?."))
                guard (2...32).contains(word.count), word.contains(where: \.isUppercase),
                      word.allSatisfy(\.isLetter), seen.insert(word.lowercased()).inserted else { continue }
                result.append(word)
                if result.count == 36 { return result }
            }
        }
        return result
    }

    // Only the foreground window title, never body text. No title history.
    static func context(settings: Settings, secure: Bool, title: () -> String?) -> [String] {
        guard settings.titleSpelling == true, !secure, settings.provider == .local,
              settings.cleanup != .faithful, let line = title(), line.utf16.count <= 256,
              !line.contains(where: { "@:/\\=\n".contains($0) }) else { return [] }
        let ignored: Set<String> = ["untitled","private","incognito","password","passwords","login","authentication","banking","secure"]
        let found = candidates([line])
        let lower = line.lowercased()
        if ignored.contains(where: { lower.contains($0) }) { return [] }
        return Array(found.filter { !["New","Tab","File","Window","Document","Untitled","Edit","Search","The"].contains($0) }.prefix(6))
    }

    static func hint(_ terms: [String], settings: Settings) -> String {
        guard settings.provider == .local else { return "" }
        let names = candidates(terms).prefix(8).joined(separator: ", ")
        return [settings.prompt.hint, names].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
