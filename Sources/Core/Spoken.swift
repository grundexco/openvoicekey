import Foundation

// Preserve existing raw values and separately stored per-model prompts.
enum WritingStyle: String, CaseIterable {
    case verbatim = "Verbatim", spelling = "Spelling", natural = "Natural", polished = "Polished"
    var detail: String {
        switch self {
        case .verbatim: return "Keep the recognizer’s words. Skip cleanup, dictionary and editing."
        case .spelling: return "Apply dictionary spellings only."
        case .natural: return "Light cleanup, spoken punctuation and explicit corrections."
        case .polished: return "Also trim conversational fillers and separate longer thoughts."
        }
    }
}

extension Settings {
    var style: WritingStyle {
        get {
            switch cleanup {
            case .faithful: return .verbatim
            case .spelling: return .spelling
            case .light: return polished == true ? .polished : .natural
            }
        }
        set {
            polished = newValue == .polished ? true : nil
            switch newValue {
            case .verbatim: cleanup = .faithful
            case .spelling: cleanup = .spelling
            default: cleanup = .light
            }
        }
    }
    var allowsEditor: Bool { cleanup != .faithful && prompt.wantsEditing }
    var recognitionPrompt: PromptOptions {
        var options = prompt
        if cleanup == .faithful { options.smart = false }
        return options
    }
}

enum Spoken {
    private static let commands = try! NSRegularExpression(
        pattern: #"(?i)(?<![\w/@.-])(?:question mark|exclamation (?:mark|point)|space dash|new paragraph|new line|full stop|period|comma|colon|semicolon|dash)(?=$|\s|[,.!?](?:$|\s))"#)
    private static let symbols = ["question mark":"?", "exclamation mark":"!", "exclamation point":"!",
                                  "space dash":" —", "dash":"-", "period":".", "full stop":".", "comma":",",
                                  "colon":":", "semicolon":";", "new line":"\n", "new paragraph":"\n\n"]
    private static let correction = try! NSRegularExpression(
        pattern: #"\b((?i:send (?:it |this |that )?to|call|email|ask|tell|meet|contact|invite|message|for|on|at)) ([\p{Lu}][\p{L}'’-]{1,32}|\d{1,4})(?:[,.]?\s+)(?i:sorry,?\s+I mean|no,?\s+I mean|actually,?\s+make that)\s+([\p{Lu}][\p{L}'’-]{1,32}|\d{1,4})(?=$|[.!?,]| (?:at|on|tomorrow|about|please)\b)"#)
    private static let fillers = try! NSRegularExpression(pattern: #"(?i)(?:^|(?<=, ))(?:you know|you know what I mean|like|I mean),\s+(?=\p{L})"#)
    private static let mention = try! NSRegularExpression(
        pattern: #"(?i)\b(?:say|said|the word|type|spell|literal|punctuation|called|means|called a|versus|like|or|a|the|an|another|insert a|add a|this|my|your|its|that|during|time|long|short|trial|grace|billing|of|each|per|last|first|second|third|fourth|in|use|symbol|character|phrase|write|remove|after|before|include|explain|discuss|press|missing|end of|every|fiscal|what is|how to)\s*$"#)
    private static func contains(_ regex: NSRegularExpression, _ s: String) -> Bool {
        regex.firstMatch(in: s,range:NSRange(s.startIndex...,in:s)) != nil
    }

    static func paragraphs(_ text: String) -> String {
        guard text.count > 150, !NaturalText.literal(text),
              !text.contains(where: { "\"“”`[]{}<>=/\n".contains($0) }) else { return text }
        // Only an existing sentence break plus a clear transition qualifies.
        let range = NSRange(text.startIndex..., in: text)
        let result = NSMutableString(string: text)
        let source = text as NSString
        var last = 0
        var breaks = [NSRange]()
        for match in transition.matches(in: text, range: range) {
            let span = NSRange(location:last, length:match.range.location-last)
            if source.substring(with: span).split(separator:" ").count >= 32 {
                breaks.append(match.range)
                last = NSMaxRange(match.range)
            }
        }
        for gap in breaks.reversed() { result.replaceCharacters(in:gap, with:"\n\n") }
        return result as String
    }
    private static let transition = try! NSRegularExpression(
        pattern: #"(?<=[.!?]) +(?=(?:Also,|Separately,|In addition,|On another note,|Next,|Finally,|By the way,))"#)

    static func apply(_ original: String, polished: Bool) -> String {
        guard !NaturalText.literal(original), !original.contains(where: { "\"“”\u{60}[]{}<>=/\n".contains($0) }) else { return original }
        var text = correction.stringByReplacingMatches(in: original,range:NSRange(original.startIndex...,in:original),withTemplate:"$1 $3")
        if polished {
            text = fillers.stringByReplacingMatches(in:text,range:NSRange(text.startIndex...,in:text),withTemplate:"")
        }
        let source = text as NSString
        let range = NSRange(location:0,length:source.length)
        let matches = commands.matches(in:text,range:range)
        guard !matches.isEmpty else { return text }
        if text.range(of: #"(?i)\b(?:punctuation|dictation commands?|say the word|say things like|symbols|grammatically|keyboard shortcut)\b"#,options:.regularExpression) != nil { return text }
        var output = "", cursor = 0, capital = false, pendingSpace = false
        func add(_ next: String) {
            var value = next
            if pendingSpace {
                value = String(value.drop(while: { $0 == " " }))
                if !value.isEmpty, let last = output.last, !last.isWhitespace, last != "-" { output += " " }
            }
            if capital, let first = value.first, first.isLowercase, first.isASCII,
               !value.prefix(while: { !$0.isWhitespace }).dropFirst().contains(where: \.isUppercase) {
                value = first.uppercased() + value.dropFirst()
            }
            output += value
            pendingSpace = false
            capital = false
        }
        for match in matches {
            let start = match.range.location
            var end = NSMaxRange(match.range)
            let key = source.substring(with:match.range).lowercased()
            guard let mark = symbols[key], start >= cursor else { continue }
            let left = source.substring(with:NSRange(location:max(0,start-56),length:min(start,56)))
            let right = source.substring(with:NSRange(location:end,length:min(48,source.length-end)))
            if contains(mention, left) || right.range(of: #"(?i)^\s+(?:of|is|means|are|was|between|drama|piece|pain|symptoms|cancer|health|screening|surgery|cam|board|separated|marks?|in|operator|key|button|symbol|instead|after|before|or|and then|and say|through|lasts|ended|begins|length|went|starts)\b"#, options:.regularExpression) != nil { continue }
            if start == 0 && !mark.hasPrefix("\n") && !right.trimmingCharacters(in:.punctuationCharacters).isEmpty { continue }
            if ["period","colon","dash","comma"].contains(key) && left.hasSuffix(", ") && right.hasPrefix(",") { continue }
            if end < source.length, [33,44,46,63].contains(Int(source.character(at:end))) { end += 1 }
            var preceding = source.substring(with:NSRange(location:cursor,length:start-cursor))
            while preceding.last == " " { preceding.removeLast() }
            if let last = preceding.last, ",.!?".contains(last), !mark.hasPrefix("\n"), !preceding.hasSuffix("...") {
                preceding.removeLast()
            }
            add(preceding)
            output += mark
            pendingSpace = true
            capital = ".?!".contains(mark) || mark.hasPrefix("\n")
            cursor = end
        }
        add(source.substring(from:cursor))
        return output
    }
}
