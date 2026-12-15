import AppKit
import CryptoKit

// Each digit in a group is a concrete ordered event, never a random seed or
// payload nonce. Fixed-width radix decoding is the canonical sequence key.
// See Tests/Stress.md for the alphabet, invariants and replay instructions.
@main @MainActor struct Stress {
    static let version = 2
    static let seed = 0x4F564B
    struct Group {
        let name: String, radix: Int, length: Int
        var count: Int { (0..<length).reduce(1) { a,_ in a * radix } }
        func key(_ id: Int) -> [Int] {
            var n = id
            return (0..<length).map { _ in defer { n /= radix }; return n % radix }
        }
    }
    static let groups = [Group(name:"delivery",radix:29,length:4), Group(name:"session",radix:8,length:6),
                         Group(name:"shortcut",radix:12,length:5), Group(name:"retention",radix:19,length:4),
                         Group(name:"language",radix:16,length:4)]
    enum Route: String { case direct, paste, refused }
    // Independent oracle for the observable route, even if a target lies
    // about supporting a particular write. No native pasteboard involved.
    static func delivery(_ actions: [Int], corrupt: Bool = false) -> String? {
        let expected: [Route] = [.direct,.paste,.paste,.refused,.refused,.refused,.refused,
                                 .refused,.refused,.refused,.refused,.refused,.refused,
                                 .refused,.refused,.refused,.refused,.refused,.refused,
                                 .paste,.direct,.refused,.paste,.refused,.refused,
                                 .direct,.paste,.refused,.refused]
        var document = "", wanted = ""
        for op in actions {
            let cursor = document.utf16.count
            var location = cursor, length = 0
            let role = op == 9 ? "AXButton" : op == 10 || op == 19 ? "AXWebArea" : "AXTextArea"
            var selected = ""
            if op >= 25 {
                selected = op == 26 ? "🎙️ draft" : "old"
                length = selected.utf16.count
                document += selected
                wanted += selected
            }
            let initialLength = length
            func write(_ value: String) {
                if op < 25 { document += value }
                else {
                    document = (document as NSString).replacingCharacters(
                        in: NSRange(location: cursor, length: initialLength), with: value)
                }
            }
            if op == 7 { length = -1 }
            if op == 8 { location = -1 }
            let eligible = InsertionTarget.accepts(role: role, subrole: op == 3 ? "AXSecureTextField" : nil,
                protected: op == 4, disabled: op == 5, editable: op == 6 ? false : op == 10 ? nil : true,
                selection: CFRange(location: location, length: length))
            var checks = 0, direct = 0, sent = 0
            var pid = 14, window = 1, field = 1, offset = cursor
            let start = TextPosition(pid: 14, window: "A" as NSString, field: "B" as NSString,
                                     offset: cursor, length: length)
            var current = start
            let target = InsertionTarget(matches: {
                checks += 1
                if op == 11 { pid = 20 }
                if op == 12 { window = 2 }
                if op == 13 { field = 2 }
                if op == 14 { offset += 1 }
                if op == 15 && checks == 2 { field = 3 }
                if op == 27 { current.length -= 1 }
                if op == 28 && checks == 2 { current.length = 0 }
                return (eligible || corrupt) && start == current && pid == 14 && field == 1 && window == 1 && offset == cursor
            }, direct: { text in
                direct += 1
                switch op {
                case 1,15,17,28: return .attributeUnsupported
                case 16: return .cannotComplete
                case 22: return .notImplemented
                case 23: return .apiDisabled
                case 24: return .failure
                default: write(text); return .success
                }
            }, paste: {
                sent += 1
                if op == 21 { return false }
                write("é🎙")
                return true
            }, isWebEditor: [19,20,21,26].contains(op), position: start)
            let result = target.route("é🎙", fallback: ![17,20].contains(op),
                                      copiedAt: [2,18].contains(op) ? 6 : nil,
                                      generation: { op == 18 ? 7 : 6 },
                                      temporaryPaste: { target.paste() ? .pasteSent : .blocked })
            let actual: Route = result == .inserted ? .direct : result == .pasteSent ? .paste : .refused
            if expected[op] != .refused {
                if !selected.isEmpty { wanted.removeLast(selected.count) }
                wanted += "é🎙"
            }
            if actual != expected[op] || document != wanted || direct > 1 || sent > 1 ||
                (actual == .refused && op != 21 && sent != 0) {
                return "step \(op) expected \(expected[op]), got \(actual); direct=\(direct) paste=\(sent)"
            }
        }
        return nil
    }

    static func session(_ actions: [Int]) -> String? {
        var model = Session(), retired = model.token
        var completions = 0
        for op in actions {
            guard let id = model.begin(), id != retired, model.phase == .starting else { return "begin" }
            if op == 0 { model.cancel() }
            if op == 1 && (model.begin() != nil || model.transition(id, to:.decoding)) { return "duplicate or skipped" }
            if op == 2 && model.transition(retired, to:.listening) { return "stale start" }
            if op != 0 {
                guard model.transition(id, to:.listening) else { return "listen" }
                if op == 3 { model.cancel() }
                if op == 4 && model.transition(id, to:.idle) { return "early idle" }
                if op != 3 {
                    guard model.transition(id, to:.decoding) else { return "stop" }
                    if op == 5 { model.cancel() }
                    if op == 6 && model.transition(retired, to:.idle) { return "stale completion" }
                    if op == 7 && model.transition(id, to:.decoding) { return "double stop" }
                }
            }
            let accepted = model.transition(id, to:.idle)
            if accepted { completions += 1 }
            if accepted != ![0,3,5].contains(op) || model.phase != .idle ||
                model.transition(id, to:.idle) || model.transition(id, to:.listening) { return "cancel leak or duplicate" }
            retired = id
        }
        return completions == actions.filter({ [1,2,4,6,7].contains($0) }).count ? nil : "lost completion"
    }

    static func shortcut(_ actions: [Int]) -> String? {
        var tap = ModifierTap(), count: UInt32 = UInt32.max, t = 0.0
        for op in actions {
            let key: UInt16 = op == 1 ? 58 : op == 2 ? 54 : 61
            let flag: NSEvent.ModifierFlags = op == 2 ? .command : .option
            var emitted = [UInt32]()
            func event(_ k: UInt16, _ flags: NSEvent.ModifierFlags, _ dt: Double) {
                if let chord = tap.receive(code:k, flags:flags, count:count, time:t+dt) { emitted.append(chord.code) }
            }
            event(key, flag, 0)
            switch op {
            case 3: event(key,flag,0.03)
            case 4: count &+= 1
            case 5: event(56,[.option,.shift],0.02); event(56,.option,0.03)
            case 6: event(58,.option,0.02); event(58,.option,0.04)
            case 7: event(127,.option,0.02)
            case 8: count &+= 1; event(key,flag,1.51)
            default: break
            }
            event(key,[],op == 9 ? 1.5 : op == 10 ? 1.501 : op == 8 ? 1.52 : 0.09)
            if op == 11 { event(key,[],0.11) }
            let expected: [UInt32] = [0,1,2,3,9,11].contains(op) ? [UInt32(key)] : []
            if emitted != expected { return "gesture \(op): \(emitted) vs \(expected)" }
            t += 2
        }
        return nil
    }

    static func retention(_ actions: [Int]) -> String? {
        var now = Date(timeIntervalSince1970: 1_700_000_000), generation = 2
        var actual = [Entry](), expected = [Entry]()
        let types = ["public.utf8-plain-text","org.nspasteboard.ConcealedType","org.TransientType",
                     "com.apple.pasteboard.promised-file-url","pAsSwOrD","public.file-url","AutoGeneratedType"]
        for op in actions {
            let captured = generation
            let type = op >= 12 ? op - 12 : 0
            if TemporaryPaste.allowed(types[type]) != (type == 0) { return "unsafe type" }
            if op == 1 { generation += 1 }
            if op == 2 { generation += 2 }
            if TemporaryPaste.owns(op == 3 ? -1 : captured, generation) != ![1,2,3].contains(op) { return "clipboard ownership" }
            let days = op == 4 ? 0 : op == 5 ? 7 : op == 6 ? 30 : 1
            let advance: Double = op == 7 ? 86399 : op == 8 ? 86400 : op == 9 ? 86401 : op == 10 ? 604800 : op == 11 ? 2592000 : 1
            now.addTimeInterval(advance)
            let item = Entry(date: now, text:"Café",model:"test",seconds:1)
            actual = Store.retained([item] + actual, days: days, now: now)
            expected.insert(item, at:0)
            expected.removeAll { $0.date.addingTimeInterval(Double(days)*86400) <= now }
            if actual != expected { return "expiry order or boundary" }
        }
        return nil
    }

    static func language(_ a: [Int]) -> String? {
        let keys = ["café","naïve","jalapeño","ångström","git hub","mac os","river labs","key note",
                    "c++","foo.bar","one+two","o’neil","東京","서울","δίκη","नमस्ते"]
        let values = ["Café","Naïve","Jalapeño","Ångström","GitHub","macOS","River Labs","Keynote",
                      "C++","Foo.Bar","One+Two","O’Neil","東京駅","서울시","Δίκη","नमस्कार"]
        let key = keys[a[0]], value = values[a[0]]
        let before = ["Try ","Use (","First: ","Keep “","With ","Compare ","Open ","Place ","Check ","Read ","Save ","Add ","Enter ","See ","Send ","Review "][a[1]]
        let after = [".",")",", please.","”","!","?","…"," / next"," — now","; yes"," + one","  twice","\nnow"," · done"," 🎙",": ok"][a[1]]
        let variant = a[2]
        let start = ["","Um, ","Uh ","Umm ","uh, ","um ","Uhh, ","um, uh, "][variant % 8]
        let mode: Cleanup = variant < 8 ? .light : .spelling
        let dictionary = "\(key) => \(value)\nriver => Brook\nkey => Key\nold => \(key)"
        let source = start + before + key + after
        let expected = (mode == .light ? "" : start) + before + value + after
        let got = Words.apply(source, mode:mode, dictionary:dictionary)
        if got != expected { return "cleanup input \(source.debugDescription) got \(got.debugDescription) expected \(expected.debugDescription)" }
        let provider: Provider = a[3] < 8 ? .openAI : .google
        let status = [200,401,403,429,500,302,200,408][a[3]%8]
        let content: [String:Any] = provider == .openAI ? ["text":got] :
            ["status":"completed","steps":[["type":"model_output","content":[["type":"text","text":got]]]]]
        guard let encoded = try? JSONSerialization.data(withJSONObject:content) else { return "encode" }
        let malformed = a[3]%8 == 6
        let result = try? Cloud.result(malformed ? Data(encoded.dropLast()) : encoded,status:status,provider:provider)
        return result == (a[3]%8 == 0 ? got : nil) ? nil : "provider status"
    }

    static func evaluate(_ group: String, _ actions: [Int]) -> String? {
        switch group {
        case "delivery": return delivery(actions)
        case "session": return session(actions)
        case "shortcut": return shortcut(actions)
        case "retention": return retention(actions)
        case "language": return language(actions)
        default: return "unknown group"
        }
    }

    struct Receipt: Codable {
        let candidate, group, digest: String
        let version, seed, start, count, failures, skipped, duplicates: Int
        let seconds: Double
    }

    static func main() throws {
        let args = CommandLine.arguments
        guard args.count >= 4 else { exit(2) }
        let root = URL(fileURLWithPath:args[1]), candidate = args[2], mode = args[3]
        if mode == "replay" {
            guard args.count == 6, let g = groups.first(where:{ $0.name == args[4] }),
                  let id = Int(args[5]), (0..<g.count).contains(id) else { exit(2) }
            let actions = g.key(id)
            print(g.name,id,actions)
            if let issue = evaluate(g.name,actions) { print("FAIL",issue); exit(1) }
            print("PASS")
            return
        }
        let mutate = mode == "negative"
        let pilot = mode == "pilot" || mutate
        guard pilot || mode == "full" else { exit(2) }
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        var total = 0, resumed = 0, measured = 0.0
        for group in groups {
            let limit = pilot ? 512 : group.count
            var seen = Set<Int>(), elapsed = 0.0
            for start in stride(from:0,to:limit,by:4096) {
                let end = min(limit,start+4096)
                let file = root.appendingPathComponent("\(group.name)-\(start).json")
                var ids = [Int]()
                for index in start..<end {
                    let id = (seed + index * 257) % group.count
                    let normalized = group.key(id).reversed().reduce(0) { $0 * group.radix + $1 }
                    guard normalized == id, seen.insert(normalized).inserted else {
                        print("Duplicate sequence",group.name,id); exit(2)
                    }
                    ids.append(id)
                }
                let digest = SHA256.hash(data: Data(ids.map(String.init).joined(separator:",").utf8))
                    .map {String(format:"%02x",$0)}.joined()
                if FileManager.default.fileExists(atPath:file.path) {
                    let b = try JSONDecoder().decode(Receipt.self, from:Data(contentsOf:file))
                    guard !mutate, b.candidate == candidate, b.version == version, b.seed == seed,
                          b.group == group.name, b.start == start, b.count == ids.count,
                          b.digest == digest, b.failures == 0, b.skipped == 0, b.duplicates == 0 else {
                        print("Rejecting mismatched batch",file.lastPathComponent); exit(2)
                    }
                    elapsed += b.seconds
                    resumed += b.count
                    total += b.count
                    continue
                }
                let t = ProcessInfo.processInfo.systemUptime
                var completed = 0
                for id in ids {
                    let key = group.key(id)
                    var problem = autoreleasepool { evaluate(group.name,key) }
                    if mutate && completed == 0 {
                        problem = delivery([3], corrupt: true)
                        guard problem != nil else { print("Mutation went undetected"); exit(3) }
                        print("DETECTED deliberate unsafe write",problem!)
                        exit(42)
                    }
                    if let problem {
                        let replay = "bash Scripts/stress.sh replay \(group.name) \(id)"
                        var minimal = key
                        if group.name != "language" {
                            for op in key where evaluate(group.name,[op]) != nil { minimal = [op]; break }
                        }
                        let report = "FAIL \(candidate) \(group.name) id=\(id) key=\(key) smallest=\(minimal) \(problem)\n\(replay)\n"
                        try report.write(to:root.appendingPathComponent("failure-\(group.name)-\(id).txt"),atomically:true,encoding:.utf8)
                        print(report)
                        exit(1)
                    }
                    completed += 1
                }
                let seconds = ProcessInfo.processInfo.systemUptime-t
                let receipt = Receipt(candidate:candidate,group:group.name,digest:digest,version:version,seed:seed,
                    start:start,count:completed,failures:0,skipped:0,duplicates:0,seconds:seconds)
                try encoder.encode(receipt).write(to:file,options:.atomic)
                elapsed += seconds
                total += completed
                Thread.sleep(forTimeInterval:0.02)
            }
            guard seen.count == limit else { exit(2) }
            print("PASS",group.name,seen.count,"seconds",elapsed)
            fflush(stdout)
            measured += elapsed
        }
        guard pilot || total >= 1_024_000 else { exit(1) }
        print("candidate",candidate,"version",version,"seed",seed,"cases",total,"resumed",resumed,
              "failures 0 skipped 0 duplicates 0 compute_seconds",measured)
    }
}
