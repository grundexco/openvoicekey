import AppKit
import AVFoundation
import Foundation

@main struct DesktopTests {
    @MainActor static func testContinuations() throws {
        func place(_ offset: Int, _ pid: pid_t = 4, _ window: String = "A", _ field: String = "B") -> TextPosition {
            TextPosition(pid: pid, window: window as NSString, field: field as NSString, offset: offset)
        }
        let t = ContinuousClock.now
        let payload = "For 🎙 please check whether"
        let next = 9 + payload.utf16.count
        let last = LastInsertion(point: place(9), payload: payload, now: t)!
        let point = place(next)
        precondition(last.context(at: point, now: t.advanced(by: .seconds(89))) != nil)
        precondition(last.context(at: point, now: t.advanced(by: .seconds(90))) == nil)
        precondition(LastInsertion(point: place(Int.max), payload: "oops") == nil)
        var reads = 0
        var valid = true
        var target = InsertionTarget(matches: { valid }, direct: { _ in .success }, paste: { false },
            position: point, nearby: { reads += 1; return WritingBoundary.classify(left: "go ", right: ".") })
        var prefs = Settings()
        precondition(prefs.cleanup == .light && !prefs.useNearbyText && !prefs.prompt.wantsEditing)
        let cases = [("The status", " the status"), ("And next", " and next"), ("I agree", " I agree"),
                     ("I’m ready", " I’m ready"), ("GitHub", " GitHub"), ("iOS", " iOS"),
                     ("Maya", " Maya"), ("May", " May"), ("API", " API"), ("10 minutes", " 10 minutes"),
                     ("Élodie", " Élodie"), ("$15", " $15"), ("git status", " git status"),
                     ("OpenAI", " OpenAI"), ("Don't send it.", " don't send it."), ("Open the file", " open the file")]
        for (input, expected) in cases {
            let got = target.formatted(input, settings: prefs, previous: last)
            guard got == expected else { throw Problem("Unexpected join \(input.debugDescription) → \(got.debugDescription)") }
        }
        prefs.lexicon = "the => The"
        precondition(target.formatted("The Orchard", settings: prefs, previous: last) == " The Orchard")
        prefs.lexicon = ""
        for other in [place(next-1), place(next+1), place(next, 7), place(next,4,"X"), place(next,4,"A","Y")] {
            target.position = other
            precondition(target.formatted("The book", settings: prefs, previous: last) == "The book")
        }
        target.position = point
        precondition(reads == 0)
        prefs.useNearbyText = true
        let restored = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(prefs))
        precondition(restored.useNearbyText)
        for output in Destination.allCases {
            prefs.output = output
            let got = target.formatted("The book.", settings: prefs, previous: nil)
            precondition(got == (output.inserts ? "the book" : "The book."))
        }
        prefs.output = .cursor
        for mode in [Cleanup.faithful, .spelling] {
            prefs.cleanup = mode
            precondition(target.formatted("The book.", settings: prefs, previous: last) == "The book.")
        }
        prefs.cleanup = .light
        prefs.prompt = PromptOptions(edit: true, instructions: "User instructions")
        precondition(target.formatted("The book.", settings: prefs, previous: last) == "The book.")
        prefs.prompt = PromptOptions()
        valid = false
        precondition(target.formatted("The book.", settings: prefs, previous: last) == "The book.")
        precondition(reads == 2)
        print("PASS · matching app, field, window, UTF-16 caret, expiry, case, optional reads and output isolation")
    }

    @MainActor static func main() async throws {
        try testContinuations()
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        _ = board.setString("Private fixture", forType: .string)
        let zero = CFRange(location: 0, length: 0)
        precondition(InsertionTarget.accepts(role: "AXTextArea", subrole: nil, protected: false, disabled: false, editable: nil, selection: zero))
        for (role, subrole, sensitive, disabled, editable, range) in [
            ("AXTextField", "AXSecureTextField", false, false, true, zero),
            ("AXTextArea", "", true, false, true, zero),
            ("AXTextArea", "", false, true, true, zero),
            ("AXTextField", "", false, false, false, zero),
            ("AXButton", "", false, false, true, zero),
            ("AXWebArea", "", false, false, false, zero),
            ("AXTextArea", "", false, false, true, CFRange(location: 2, length: -1)),
            ("AXTextArea", "", false, false, true, CFRange(location: Int.max - 1, length: 3)),
            ("AXTextField", "AXSecureTextField", false, false, true, CFRange(location: 2, length: 3)),
            ("AXTextField", "", true, false, true, CFRange(location: 2, length: 3)),
            ("AXTextArea", "", false, false, false, CFRange(location: 2, length: 3))
        ] {
            precondition(!InsertionTarget.accepts(role: role, subrole: subrole, protected: sensitive,
                                                   disabled: disabled, editable: editable, selection: range))
        }
        let highlight = CFRange(location: 7, length: 4)
        precondition(InsertionTarget.accepts(role: "AXTextArea", subrole: nil, protected: false, disabled: false,
                                             editable: true, selection: highlight))
        let pinned = TextPosition(pid: 12, window: "Window" as NSString, field: "Text" as NSString, offset: 7, length: 4)
        var active = pinned
        let selectedView = NSTextView(frame: .zero)
        selectedView.string = "Before café after"
        selectedView.setSelectedRange(NSRange(location: 7, length: 4))
        var writes = 0
        let replacement = InsertionTarget(matches: { active == pinned }, direct: { text in
            writes += 1
            selectedView.insertText(text, replacementRange: selectedView.selectedRange())
            return .success
        }, paste: { preconditionFailure("Duplicate paste") }, position: pinned,
        nearby: { preconditionFailure("Read a selection") })
        var prefs = Settings()
        prefs.useNearbyText = true
        let payload = "Mikey 🎙️\nLine two"
        precondition(replacement.formatted(payload, settings: prefs, previous: nil) == payload)
        for length in [0, 1, 3, 5, 7] {
            active.length = length
            precondition(replacement.insert(payload, fallback: true, board: board) == .blocked)
        }
        active = pinned
        var delayedFirst = true
        let delayed = StopDestination(pid: 12, front: { 12 }, probe: {
            if delayedFirst { delayedFirst = false; return .pending }
            return .ready(replacement)
        })
        let lateResult = await delayed.resolve()
        precondition(lateResult == nil && writes == 0)
        precondition(replacement.insert(payload, fallback: true, board: board) == .inserted)
        precondition(selectedView.string == "Before " + payload + " after" && writes == 1)
        precondition(pinned.after(payload)?.offset == 7 + payload.utf16.count && pinned.after(payload)?.length == 0)
        print("PASS · stable selection replaces once, changed or late range refused, Unicode, newlines, no selection read")
        var simulatedFront: pid_t = 12
        var attempts = 0
        let stub = InsertionTarget(matches: { true }, direct: { _ in .success }, paste: { true })
        for delayed in [0, 1, 3, 5] {
            attempts = 0
            let selection = StopDestination(pid: 12, front: { simulatedFront }) {
                attempts += 1
                return attempts <= delayed ? .pending : .ready(stub)
            }
            let result = await selection.resolve()
            precondition(result != nil && attempts == delayed + 1)
        }
        attempts = 0
        let denied = StopDestination(pid: 12, front: { simulatedFront }) {
            attempts += 1
            return attempts == 1 ? .blocked : .ready(stub)
        }
        let deniedResult = await denied.resolve()
        precondition(deniedResult == nil && attempts == 1)
        let switching = StopDestination(pid: 12, front: { simulatedFront }) { .pending }
        simulatedFront = 23
        let wrongProcess = await switching.resolve()
        precondition(wrongProcess == nil)
        let cancelled = StopDestination(pid: 23, front: { simulatedFront }) { .pending }
        cancelled.invalidate()
        let discarded = await cancelled.resolve()
        precondition(discarded == nil)
        var misses = 0
        let timeout = StopDestination(pid: 23, front: { simulatedFront }) { misses += 1; return .pending }
        let unavailable = await timeout.resolve()
        precondition(unavailable == nil && (2...7).contains(misses))
        print("PASS · immediate, delayed, unavailable and blocked stop targets, process changes and cancellation")
        var pastes = 0
        var directWrites = 0
        var focus = true
        var delivery = InsertionTarget(matches: { focus }, direct: { _ in directWrites += 1; return .success },
            paste: { pastes += 1; return true })
        precondition(delivery.insert("Text", fallback: true, board: board) == .inserted)
        focus = false
        precondition(delivery.insert("Wrong place", fallback: true, board: board) == .blocked)
        precondition(directWrites == 1 && pastes == 0)
        focus = true
        delivery.direct = { _ in .cannotComplete }
        precondition(delivery.insert("Ambiguous", fallback: true, board: board) == .blocked && pastes == 0)
        delivery.direct = { _ in .attributeUnsupported }
        precondition(delivery.insert("Disabled", fallback: false, board: board) == .blocked)
        precondition(board.string(forType: .string) == "Private fixture")
        var checks = 0
        delivery.matches = { checks += 1; return checks < 3 }
        precondition(delivery.insert("Moved", fallback: true, board: board) == .blocked && pastes == 0)
        precondition(board.string(forType: .string) == "Private fixture")
        delivery.matches = { true }
        let oldGeneration = board.changeCount
        precondition(delivery.insert("New text", fallback: true, board: board) == .pasteSent && pastes == 1)
        precondition(board.string(forType: .string) == "New text")
        board.clearContents()
        _ = board.setString("User copied again", forType: .string)
        TemporaryPaste.finish()
        precondition(board.string(forType: .string) == "User copied again")
        precondition(delivery.insert("Stale", fallback: true, board: board, copiedAt: oldGeneration) == .blocked)
        // An editor can promise a writable AXSelectedText and return success
        // without actually updating its contents. Pick one route in advance.
        let commandBoard = NSPasteboard.withUniqueName()
        defer { commandBoard.releaseGlobally() }
        _ = commandBoard.setString("Synthetic command", forType: .string)
        var calls = [String]()
        var editor = InsertionTarget(matches: { true }, direct: { _ in calls.append("AX"); return .success },
            paste: { calls.append("paste"); return true })
        let current = commandBoard.changeCount
        precondition(editor.insert("Synthetic command", fallback: true, board: commandBoard, copiedAt: current) == .pasteSent)
        precondition(calls == ["paste"])
        editor.isWebEditor = true
        precondition(editor.insert("Web", fallback: true, board: commandBoard) == .pasteSent)
        precondition(commandBoard.string(forType: .string) == "Web")
        TemporaryPaste.finish()
        precondition(commandBoard.string(forType: .string) == "Synthetic command")
        precondition(editor.insert("Offline", fallback: false, board: commandBoard) == .inserted)
        precondition(calls == ["paste", "paste", "AX"])
        editor.paste = { calls.append("declined"); return false }
        precondition(editor.insert("Web", fallback: true, board: commandBoard) == .blocked)
        precondition(commandBoard.string(forType: .string) == "Synthetic command")
        precondition(calls == ["paste", "paste", "AX", "declined"])
        editor.matches = { false }
        precondition(editor.insert("Wrong", fallback: true, board: commandBoard, copiedAt: commandBoard.changeCount) == .blocked)
        precondition(calls.count == 4)
        print("PASS · web and persistent copy use Paste first, disabled paste uses AX, failed commands never double-write")
        board.clearContents()
        _ = board.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        precondition(delivery.insert("Protected", fallback: true, board: board) == .blocked && pastes == 1)
        print("PASS · secure fields, selections, focus changes, ambiguous writes, clipboard races and concealed data")

        // Use injected callbacks. Never request macOS access or open Settings here.
        var requests = 0
        var opens = 0
        for allowed in [true, false] {
            for asked in [true, false] {
                requests = 0
                opens = 0
                InsertionAccess.begin(allowed: allowed, asked: asked, request: { options in
                    let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                    precondition(options as? [String: Bool] == [key: true])
                    requests += 1
                }, open: { opens += 1 })
                precondition(requests == (!allowed && !asked ? 1 : 0))
                precondition(opens == (!allowed && asked ? 1 : 0))
            }
            for denied in [true, false] {
                requests = 0
                opens = 0
                InputMonitoring.begin(allowed: allowed, denied: denied,
                                       request: { requests += 1 }, open: { opens += 1 })
                precondition(requests == (allowed ? 0 : 1))
                precondition(opens == (!allowed && denied ? 1 : 0))
            }
        }
        var links = [URL]()
        let fallback = InputMonitoring.openSettings { links.append($0); return links.count == 2 }
        precondition(fallback && links.count == 2 && links.allSatisfy {
            $0.scheme == "x-apple.systempreferences" && $0.query == "Privacy_ListenEvent"
        })
        precondition(links[0].absoluteString.contains("PrivacySecurity.extension"))
        precondition(!InputMonitoring.openSettings { _ in false })
        var trial = ShortcutTrial()
        trial.record(scope: .off, outside: true)
        trial.record(scope: .local, outside: true)
        trial.record(scope: .global, outside: false)
        trial.record(scope: .global, outside: true)
        precondition(trial.taps == 3 && trial.external == 1 && !trial.passed)
        trial.record(scope: .global, outside: true)
        precondition(trial.passed)
        print("PASS · request, prior denial, existing access, both Settings URLs and external tap verification")

        // Exercise the production sounds and scheduler without sending audio to speakers.
        var played = [Cue]()
        let assets = URL(fileURLWithPath: "Resources/Sounds", isDirectory: true)
        var distinct = Set<Data>()
        for (file, cue) in SoundProfile.allCases.flatMap({ profile in Cue.allCases.map { (profile.file($0), $0) } }) {
            let url = assets.appendingPathComponent(file)
            let bytes = try Data(contentsOf: url)
            distinct.insert(bytes)
            precondition(url.pathExtension == "flac")
            let sound = try AVAudioFile(forReading: url)
            let format = sound.processingFormat
            precondition(format.sampleRate == 96_000 && format.channelCount == 2)
            // Core Audio reports 0 bits per channel for compressed formats.
            // The FLAC STREAMINFO record carries the original PCM depth.
            precondition(bytes.starts(with: "fLaC".utf8) && bytes[4] & 0x7f == 0)
            let stream = bytes[18..<26].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            precondition(((stream >> 36) & 31) + 1 == 24)
            precondition(UInt64(sound.length) == stream & 0xfffffffff)
            let playback = NSSound(data: bytes)!
            precondition(abs(playback.duration - Double(sound.length) / format.sampleRate) < 0.001)
            let decoded = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sound.length))!
            try sound.read(into: decoded)
            var channelPeaks = [Float]()
            for side in 0..<2 {
                let samples = UnsafeBufferPointer(start: decoded.floatChannelData![side], count: Int(decoded.frameLength))
                precondition(samples.first == 0 && samples.last == 0)
                precondition(samples.allSatisfy { $0.isFinite && abs($0) <= 0.50 })
                channelPeaks.append(samples.reduce(Float(0)) { max($0, abs($1)) })
                // Catch hard discontinuities or unexpectedly sharp transients.
                precondition(zip(samples, samples.dropFirst()).allSatisfy { abs($1 - $0) < 0.04 })
            }
            // The master peak is measured across both channels. Stereo
            // placement should never leave a dead or weak channel.
            let peak = channelPeaks.max()!
            precondition(channelPeaks.min()! > 0.70 * peak, file)
            switch cue {
            case .processing: precondition((0.05...0.10).contains(peak) && playback.duration < 0.070, file)
            case .complete, .cancel: precondition((0.08...0.18).contains(peak), file)
            case .down, .up, .failed: precondition((0.12...0.30).contains(peak), file)
            }
        }
        let shipped = try FileManager.default.contentsOfDirectory(atPath: assets.path).filter { $0 != "CREDITS.md" && !$0.hasPrefix(".") }
        precondition(Set(shipped) == Set(SoundProfile.allCases.flatMap { profile in Cue.allCases.map(profile.file) }))
        precondition(distinct.count == 48)
        let feedback = Feedback(directory: assets) { cue, sound in
            precondition(sound.duration > 0 && sound.duration < 0.4)
            precondition(abs(sound.volume - 0.42) < 0.01)
            played.append(cue)
            return false
        }
        precondition(feedback.activeProfile == nil && feedback.loaded && feedback.activeProfile == nil)
        let options = SoundOptions()
        for cue in Cue.allCases { feedback.play(cue, options) }
        precondition(played == Cue.allCases)
        played.removeAll()
        for profile in SoundProfile.allCases.dropFirst() {
            var selected = options
            selected.profile = profile
            for cue in Cue.allCases { feedback.play(cue, selected) }
            precondition(played == Cue.allCases && feedback.activeProfile == profile)
            played.removeAll()
        }
        feedback.play(.down, SoundOptions(enabled: false))
        feedback.play(.down, SoundOptions(volume: 0))
        feedback.afterStop(options)
        feedback.finish(.complete, options, elapsed: 0.01)
        precondition(played == [.up])
        try await Task.sleep(for: .milliseconds(800))
        precondition(played == [.up, .complete])
        feedback.afterStop(options)
        try await Task.sleep(for: .milliseconds(800))
        feedback.finish(.failed, options, elapsed: 0.8)
        precondition(played == [.up, .complete, .up, .processing, .failed])
        feedback.afterStop(options)
        feedback.play(.cancel, options)
        try await Task.sleep(for: .milliseconds(800))
        precondition(played == [.up, .complete, .up, .processing, .failed, .up, .cancel])
        played.removeAll()
        feedback.afterStop(options)
        feedback.prepare(.aurora)
        try await Task.sleep(for: .milliseconds(750))
        precondition(played == [.up] && feedback.activeProfile == .aurora)
        print("PASS · 48 distinct stereo sounds, 8 profiles, mute, release timing, delayed processing, cancellation and live switching")
        let bare = Shortcut.capture(code: 0, flags: [], characters: "a")!
        precondition(bare.modifiers == 0 && bare.label == "A")
        let chord = Shortcut.capture(code: 2, flags: [.option, .control], characters: "d")!
        var settings = Settings()
        settings.shortcut = 3
        precondition(Shortcut.chord(for: settings) == chord)
        settings.customShortcut = bare
        settings.useCustomShortcut = true
        precondition(Shortcut.chord(for: settings) == bare)
        precondition(Shortcut.capture(code: 54, flags: [.command], characters: nil) == nil)
        precondition(Shortcut.capture(code: 122, flags: [.function], characters: nil)?.label == "F1")
        precondition(Shortcut.capture(code: 49, flags: [.shift], characters: " ")?.label == "⇧ Space")
        precondition(Shortcut.capture(code: 0, flags: [.function], characters: "a") == nil)
        var taps = ModifierTap()
        // A late duplicate down must not re-arm a long hold after typing.
        for key: UInt16 in [58, 61] {
            var hold = ModifierTap()
            _ = hold.receive(code: key, flags: .option, count: 1, time: 0)
            _ = hold.receive(code: key, flags: .option, count: 2, time: 1.51)
            precondition(hold.receive(code: key, flags: [], count: 2, time: 1.52) == nil)
            _ = hold.receive(code: key, flags: .option, count: 2, time: 2)
            precondition(hold.receive(code: key, flags: [], count: 2, time: 2.08)?.code == UInt32(key))
        }
        precondition(taps.receive(code: 61, flags: .option, count: 3, time: 0) == nil)
        precondition(taps.receive(code: 61, flags: [], count: 3, time: 0.1)?.label == "Right Option")
        precondition(taps.receive(code: 61, flags: .option, count: 3, time: 1) == nil)
        precondition(taps.receive(code: 61, flags: [], count: 4, time: 1.1) == nil)
        precondition(taps.receive(code: 63, flags: .function, count: 4, time: 2) == nil)
        precondition(taps.receive(code: 63, flags: [], count: 4, time: 2.9)?.label == "Fn / Globe")
        precondition(taps.receive(code: 58, flags: .option, count: 4, time: 3) == nil)
        precondition(taps.receive(code: 56, flags: [.shift, .option], count: 4, time: 3.1) == nil)
        precondition(taps.receive(code: 58, flags: .shift, count: 4, time: 3.2) == nil)
        precondition(taps.receive(code: 56, flags: [], count: 4, time: 3.3) == nil)
        precondition(taps.receive(code: 61, flags: .option, count: 6, time: 4) == nil)
        precondition(taps.receive(code: 61, flags: [], count: 6, time: 6) == nil)
        precondition(Shortcut.rightOption.code == 61 && Shortcut.rightOption.modifierOnly)
        // Repeated flags, two sides at once and fast consecutive releases.
        for index in 0..<100 {
            let t = 10 + Double(index) * 0.12
            for delta in [0.0, 0.01] {
                precondition(taps.receive(code: 61, flags: .option, count: 8, time: t + delta) == nil)
            }
            precondition(taps.receive(code: 61, flags: [], count: 8, time: t + 0.05) == Shortcut.rightOption)
            precondition(taps.receive(code: 61, flags: [], count: 8, time: t + 0.06) == nil)
        }
        for code: UInt16 in [61,58,58] {
            precondition(taps.receive(code: code, flags: .option, count: 9, time: 24) == nil)
        }
        precondition(taps.receive(code: 61, flags: [], count: 9, time: 24.3) == nil)
        precondition(taps.receive(code: 61, flags: .option, count: 9, time: 25) == nil)
        precondition(taps.receive(code: 61, flags: .option, count: 10, time: 25.1) == nil)
        precondition(taps.receive(code: 61, flags: [], count: 10, time: 25.2) == nil)
        // Construct in-memory CGEvents only. No events are posted to macOS.
        let press = CGEvent(keyboardEventSource: nil, virtualKey: 61, keyDown: true)!
        press.type = .flagsChanged
        press.flags = .maskAlternate
        let release = press.copy()!
        release.flags = []
        precondition(taps.receive(press) == nil && taps.receive(release) == Shortcut.rightOption)
        print("PASS · Right Option repeats, mixed modifiers and unposted global event fixtures")
        let shortcut = Shortcut()
        var toggles = 0
        shortcut.action = { toggles += 1 }
        for _ in 0..<100 {
            shortcut.receive(pressed: true)
            shortcut.receive(pressed: true)
            shortcut.receive(pressed: false)
        }
        precondition(toggles == 100)
        shortcut.usesHold = true
        var edges = [HoldEdge]()
        shortcut.onHold = { edges.append($0) }
        for _ in 0..<100 {
            for pressed in [true, true, false, false] { shortcut.receive(pressed: pressed) }
        }
        precondition(toggles == 100 && edges == Array(repeating: [HoldEdge.began, .ended], count: 100).flatMap { $0 })
        for (code, pair) in ModifierTap.flags where code != 57 {
            var hold = ModifierHold()
            func event(_ key: UInt16, _ mask: NSEvent.ModifierFlags) -> HoldEdge? {
                hold.flags(code: key, target: code, flags: mask, count: 5)
            }
            precondition(event(code, pair.0) == nil && hold.pending)
            precondition(event(code, []) == nil && !hold.engaged)
            precondition(hold.confirm(count: 5, keyDown: true) == nil)
            precondition(event(code, pair.0) == nil && event(code, pair.0) == nil)
            precondition(hold.confirm(count: 6, keyDown: true) == nil && !hold.engaged)
            precondition(event(code, []) == nil)
            precondition(event(code, pair.0) == nil)
            precondition(hold.confirm(count: 5, keyDown: false) == nil && !hold.engaged)
            precondition(event(code, []) == nil)
            precondition(event(code, pair.0) == nil && hold.confirm(count: 5, keyDown: true) == .began)
            precondition(event(code, pair.0) == nil && hold.confirm(count: 5, keyDown: true) == nil)
            precondition(event(code, []) == .ended && event(code, []) == nil)
            for (other, extra) in ModifierTap.flags where other != code {
                precondition(event(code, pair.0) == nil)
                precondition(event(other, pair.0.union(extra.0)) == nil && !hold.engaged)
                precondition(event(code, []) == nil)
                precondition(event(code, pair.0) == nil && hold.confirm(count: 5, keyDown: true) == .began)
                precondition(event(other, pair.0.union(extra.0)) == .interrupted)
                precondition(event(code, []) == nil && !hold.engaged)
            }
        }
        print("PASS · 100 chord holds, all non-lock modifiers, missed releases, switched sides, extra activity and interruptions")
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let audio = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000)!
        audio.frameLength = audio.frameCapacity
        let channel = audio.floatChannelData![0]
        channel.initialize(repeating: 0, count: 48000)
        let silent = CaptureBuffer(rate: 48000)
        silent.append(audio)
        precondition(silent.meter().1 == 0 && (try? silent.finish()) == nil)
        let meter = CaptureBuffer(rate: 48000)
        channel.initialize(repeating: 0.004, count: 48000)
        meter.append(audio)
        let quiet = meter.meter().1
        channel.initialize(repeating: 0.075, count: 48000)
        meter.append(audio)
        channel.initialize(repeating: 0, count: 48000)
        meter.append(audio)
        let loud = meter.meter().1
        precondition(quiet > 0.1 && loud > quiet + 0.45 && loud < 1 && meter.meter().1 == 0)
        print("PASS · quiet speech, short peaks between frames and a silent noise floor")
        for i in 0..<48000 { channel[i] = sin(Float(i) * 0.03) * 0.2 }
        let voice = CaptureBuffer(rate: 48000)
        voice.append(audio)
        precondition(voice.meter().0 == 1)
        let signal = try voice.finish()
        precondition(abs(signal.count - 16000) < 32 && signal.contains { $0 > 0.1 })
        precondition(voice.meter().0 == 0)
        let draining = CaptureBuffer(rate:48000)
        for _ in 0..<181 { draining.append(audio) }
        let firstBlock = try draining.drain()
        precondition(draining.meter().0 == 181 && draining.pendingSeconds == 0 && abs(firstBlock.count-181*16000)<64)
        draining.append(audio)
        precondition(draining.meter().0 == 182 && draining.pendingSeconds == 1)
        print("PASS · frame counter survives draining at 48 kHz beyond former hard cutoff")
        print("PASS · simulated key repeat, silent input rejection and 48 kHz conversion")
    }
}
