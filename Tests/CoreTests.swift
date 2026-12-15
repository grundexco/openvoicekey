import Foundation

@main struct CoreTests {
    static func transferSlots() {
        let models = ["tiny","turbo","third"].map {
            SpeechModel(id: $0, title: $0, detail: "", bytes: 1, sha256: "")
        }
        for first in [0, 1] {
            for choice in [nil, "tiny", "turbo"] as [String?] {
                for failed in [true, false] {
                    var state = ModelTransfers()
                    let jobs = models.prefix(2).map { state.start($0)! }
                    precondition(!state.hasCapacity && state.start(models[0]) == nil && state.start(models[2]) == nil)
                    state.prefer(choice)
                    for v in [0.005, 0.3, .nan, 0.2, .infinity, -1] { state.report(v, for: jobs[first]) }
                    let a = jobs[first], b = jobs[1-first]
                    precondition(state[a.id]?.progress == 0.3 && state[b.id]?.label == "Connecting…")
                    state.finish(a, error: failed ? "Retry" : nil)
                    precondition(state.preferredID == (choice == b.id ? choice : nil))
                    precondition(state.hasCapacity && state.start(b.model) == nil)
                    precondition((state.errors[a.id] != nil) == failed && state.errors[b.id] == nil)
                    let retry = state.start(a.model)!
                    state.report(1, for: a)
                    state.finish(a, error: "Stale")
                    precondition(state.errors.isEmpty && state[a.id] == retry && state.active.count == 2)
                    state.report(1.1, for: retry)
                    precondition(state[a.id]?.label == "Verifying…")
                    state.finish(b)
                    precondition(state.preferredID == a.id)
                    state.finish(retry)
                    precondition(state.active.isEmpty && state.preferredID == nil)
                }
            }
        }
        print("PASS · transfer capacity, slot reuse, nonfinite progress, reversed completion, isolated errors and stale callbacks")
    }

    static func main() throws {
        transferSlots()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try Store(root)
        let now = Date()
        let entry = Entry(text: "Synthetic", model: "test", seconds: 1)
        let old = Entry(date: now.addingTimeInterval(-86400), text: "Expired", model: "test", seconds: 2)
        let bounded = try store.keep([entry,old], days: 1, now: now)
        let saved = try store.load([Entry].self, "history.json")
        precondition(saved == [entry] && bounded == saved)
        let capped = try store.keep(Array(repeating: entry, count: 502), days: 7)
        precondition(capped.count == 500)
        _ = try store.keep(capped, days: 0)
        precondition(!FileManager.default.fileExists(atPath: store.file("history.json").path))
        let dictionary = "github\ngit hub => GitHub\nGitHub\nriver => River\nriver labs => River Labs\niOS"
        let raw = "Um, send it to river labs on git hub."
        precondition(Words.apply(raw, mode: .faithful, dictionary: dictionary) == raw)
        precondition(Words.apply(raw, mode: .spelling, dictionary: dictionary) == "Um, send it to River Labs on GitHub.")
        precondition(Words.apply(raw, mode: .light, dictionary: dictionary) == "Send it to River Labs on GitHub.")
        for example in ["Do not send $15 to UM.", "Visit github.com or river@example.com.", "Say “um” or uh-huh.", "iOS 18"] {
            precondition(Words.apply(example, mode: .light, dictionary: dictionary) == example)
        }
        precondition(Words.apply("Um, uh.", mode: .light, dictionary: "") == "")
        var session = Session()
        let stale = session.begin()!
        precondition(session.begin() == nil)
        session.cancel()
        for _ in 0..<100 {
            let id = session.begin()!
            precondition(!session.transition(stale, to: .listening))
            precondition(session.transition(id, to: .listening))
            precondition(session.transition(id, to: .decoding))
            precondition(session.transition(id, to: .idle))
            precondition(!session.transition(id, to: .idle))
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: "Resources/models.json"))
        let catalog = try Catalog.parse(data)
        let choices = catalog.byDownloadSize
        precondition(choices.map(\.bytes) == choices.map(\.bytes).sorted())
        precondition(choices.filter(\.recommended).map(\.id) == ["base.en"])
        precondition(choices.allSatisfy { !$0.guide.isEmpty })
        let upcoming = SpeechModel(id: "future", title: "Future", detail: "New description", bytes: 12, sha256: "a")
        precondition(upcoming.guide == upcoming.detail && !upcoming.recommended)
        let originalSettings = try JSONEncoder().encode(Settings())
        var windowSettings = try JSONDecoder().decode(Settings.self, from: originalSettings)
        precondition(windowSettings.onClose == .menuBar)
        for choice in WindowCloseAction.allCases {
            windowSettings.onClose = choice
            let restored = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(windowSettings))
            precondition(restored.onClose == choice && !choice.hideDock(iconVisible: false))
            precondition(choice.hideDock(iconVisible: true) == (choice == .menuBar))
        }
        print("PASS · size order, English recommendation, future model details, window preferences and hidden menu fallback")
        precondition(catalog.models.contains(where: { $0.id == Settings().localID }))
        let malicious = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "base.en", with: "../escape")
        precondition((try? Catalog.parse(Data(malicious.utf8))) == nil)
        try Data("bad download".utf8).write(to: store.file("bad"))
        precondition((try? catalog.models[0].verify(store.file("bad"))) == nil)
        let wav = PCM.wave([0, 0.4, -0.1])
        precondition(wav.count == 50 && wav.starts(with: "RIFF".utf8))
        precondition((try? Cloud.request(.local, key: "placeholder", audio: wav)) == nil)
        let first = try Cloud.request(.openAI, key: "placeholder", audio: wav)
        let second = try Cloud.request(.google, key: "example", audio: wav)
        precondition(first.url?.host == "api.openai.com" && first.url?.query == nil)
        precondition(first.value(forHTTPHeaderField: "Authorization") == "Bearer placeholder")
        precondition(first.httpBody!.range(of: wav) != nil)
        precondition(second.url?.host == "generativelanguage.googleapis.com" && second.url?.query == nil)
        precondition(second.value(forHTTPHeaderField: "x-goog-api-key") == "example")
        let body = try JSONSerialization.jsonObject(with: second.httpBody!) as! [String: Any]
        precondition(body["store"] as? Bool == false)
        precondition((body["input"] as? [[String:String]])?.first?["data"] == wav.base64EncodedString())
        let response = Data(#"{"status":"completed","steps":[{"type":"user_input","content":[{"type":"text","text":"skip"}]},{"type":"model_output","content":[{"type":"text","text":"Done"}]}]}"#.utf8)
        let secondText = try Cloud.result(response, status: 200, provider: .google)
        let firstText = try Cloud.result(Data(#"{"text":"Done"}"#.utf8), status: 200, provider: .openAI)
        precondition(firstText == "Done" && secondText == "Done")
        precondition((try? Cloud.result(Data(#"{"text":"  "}"#.utf8), status: 200, provider: .openAI)) == nil)
        precondition((try? Cloud.result(Data(#"{"status":"completed","steps":[]}"#.utf8), status: 200, provider: .google)) == nil)
        precondition((try? Cloud.result(response, status: 401, provider: .google)) == nil)
        precondition((try? Cloud.result(response, status: 429, provider: .openAI)) == nil)
        let window = Spelling.candidates(["Seattle. Maya Maya", "a@b.com 123 lower user.name AB123 @Ada", "CloudKit Root"])
        precondition(window == ["Seattle", "Maya", "CloudKit", "Root"])
        var local = Settings()
        local.prompt.hint = "Handwritten"
        precondition(Spelling.hint(["Maya"], settings: local) == "Handwritten\nMaya")
        for provider in [Provider.google, .openAI] {
            local.provider = provider
            precondition(Spelling.hint(window, settings: local).isEmpty)
        }
        precondition(String(decoding: try! JSONEncoder().encode(local), as: UTF8.self).contains("Maya") == false)
        print("PASS · spelling filter, isolated local hints and cloud exclusion")
        for anchor in BadgePosition.allCases {
            var badge = IndicatorOptions()
            badge.position = anchor
            precondition(badge.canDrag == (anchor != .notch && anchor != .bottom))
        }
        precondition(SetupStep.steps.count == 5 && SetupStep.accessibility.number == 3 && SetupStep.hotkey.number == 4)
        for destination in Destination.allCases {
            for access in [false, true] {
                let required = destination.inserts && !access
                precondition(SetupStep.output.next(1, output: destination, allowed: access) == (required ? .accessibility : .hotkey))
                precondition(SetupStep.accessibility.next(1, output: destination, allowed: access) == (required ? nil : .hotkey))
                precondition(SetupStep.hotkey.next(-1, output: destination, allowed: access) == .output)
                precondition(SetupStep.accessibility.next(-1, output: destination, allowed: access) == .output)
            }
        }
        // A 0.16.0 profile may contain a translucent surface. Decode it
        // without losing the location and omit the retired key on save.
        var style = try JSONDecoder().decode(IndicatorOptions.self, from:
            Data(#"{"position":"Custom","style":"Waveform","x":0.2,"y":0.7,"savedGlass":0.85}"#.utf8))
        precondition(style.placement == .custom && style.x == 0.2 && style.y == 0.7)
        let migratedStyle = try JSONEncoder().encode(style)
        precondition(!String(decoding: migratedStyle, as: UTF8.self).contains("savedGlass"))
        for choice in IndicatorPlacement.allCases {
            style.placement = choice
            precondition(style.canDrag == (choice == .custom))
            let copy = try JSONDecoder().decode(IndicatorOptions.self, from: JSONEncoder().encode(style))
            precondition(copy.placement == choice && copy.x == 0.2 && copy.y == 0.7)
        }
        print("PASS · all destination and permission paths, solid indicator migration, persistence and Custom drag policy")
        for h in [30.0, 32, 37, 38, 40, 44, 54] {
            for w in [168.0, 220, 320, 392, 436, 536] {
                for pull in [0.0, 0.23, 0.5, 1] {
                    let box = CGRect(x: 0, y: 0, width: w, height: h)
                    let path = NotchContour.path(box, topDown: true, pull: pull)
                    let mask = NotchContour.path(box, topDown: false, pull: pull)
                    precondition(path.boundingBoxOfPath == box && mask.boundingBoxOfPath == box)
                    let unit = h / 38
                    precondition(path.contains(CGPoint(x: 4 * unit, y: 0.1 * unit)))
                    precondition(!path.contains(CGPoint(x: 4 * unit, y: h / 2)))
                    precondition(path.contains(CGPoint(x: 10 * unit, y: h / 2)))
                    precondition(!path.contains(CGPoint(x: 10 * unit, y: h - 0.1 * unit)))
                    for x in stride(from: 0.31, through: 25.0, by: 1.0) {
                        for y in stride(from: 0.13, through: h, by: 1.0) {
                            let sample = path.contains(CGPoint(x: x, y: y))
                            precondition(sample == mask.contains(CGPoint(x: x, y: h - y)))
                            precondition(sample == path.contains(CGPoint(x: w - x, y: y)))
                        }
                    }
                }
            }
        }
        print("PASS · 168 mirrored notch contours, flush top lips and matching Quartz coordinates")
        indicatorSeams()
        let point = IndicatorOptions().origin(size: CGSize(width: 256, height: 50),
            visible: CGRect(x: 80, y: 0, width: 1976, height: 1290), safeTop: 1291, notchCenter: 1028)
        precondition(point.x + 128 == 1028 && point.y + 50 == 1291)
        var options = try JSONDecoder().decode(IndicatorOptions.self, from: Data(#"{"position":"Below the notch","style":"Compact","x":0.5,"y":0.5}"#.utf8))
        precondition(options.menuIcon == .waveform && options.style == .minimal && options.alignment == .center)
        for icon in MenuIcon.allCases {
            options.menuIcon = icon
            let decoded = try JSONDecoder().decode(IndicatorOptions.self, from: JSONEncoder().encode(options))
            precondition(decoded == options && decoded.menuIcon == icon)
        }
        precondition(Settings().output == .cursor && Settings().pasteFallback)
        print("PASS · hardware notch alignment with a side Dock, drag permission based on placement alone")
        precondition(Set(Cue.allCases.map(\.rawValue)).count == 6)
        precondition(SoundOptions().enabled && SoundOptions().processing)
        var oldSound = try JSONDecoder().decode(SoundOptions.self, from: Data(#"{"enabled":false,"volume":0.3,"processing":true}"#.utf8))
        precondition(oldSound.profile == .luma && !oldSound.enabled && oldSound.volume == 0.3)
        let retired = try JSONDecoder().decode(SoundOptions.self, from: Data(#"{"enabled":false,"volume":0.16,"processing":false,"selectedProfile":"Felt"}"#.utf8))
        precondition(retired.profile == .luma && !retired.enabled && !retired.processing && retired.volume == 0.16)
        for name in ["Glass","Ceramic","Undertow","Kite","Honey"] {
            for key in ["pack","selectedProfile"] {
                let data = try JSONSerialization.data(withJSONObject: [key:name,"volume":0.16,"enabled":false,"processing":false])
                let options = try JSONDecoder().decode(SoundOptions.self, from: data)
                precondition(options == retired)
            }
        }
        let migrated = try JSONEncoder().encode(retired)
        precondition(!String(decoding: migrated, as: UTF8.self).contains("Felt"))
        precondition(SoundOptions().profile == .luma && Settings().sound.profile == .luma)
        precondition(SoundProfile.allCases == [.luma, .viola, .vesper, .aurora,
                                              .parallax, .prism, .arc, .daybreak])
        precondition((try? JSONDecoder().decode(SoundProfile.self, from: Data(#""Future""#.utf8))) == nil)
        print("PASS · Luma default and retired sound migration preserve volume, mute and processing")
        for profile in SoundProfile.allCases {
            oldSound.profile = profile
            let restored = try JSONDecoder().decode(SoundOptions.self, from: JSONEncoder().encode(oldSound))
            precondition(restored.profile == profile && restored == oldSound)
            let fields = try JSONSerialization.jsonObject(with: JSONEncoder().encode(restored)) as! [String: Any]
            precondition(fields["pack"] as? String == profile.rawValue)
            precondition(fields["selectedProfile"] == nil)
        }
        try preferences()
        try guidedSetup()
        print("PASS · retention, cleanup, dictionary, 100 session cycles, catalog, hashes, WAV & cloud fixtures")
    }

    static func indicatorSeams() {
        // A panel starting exactly at the lower safe-area boundary leaks the two
        // curved corners of the physical camera housing against light menus.
        let visible = CGRect(x: 80, y: 81, width: 1976, height: 1209)
        let housing = CGRect(x: 918, y: 1291, width: 220, height: 38)
        var options = IndicatorOptions()
        func layout(_ camera: CGRect?, _ message: Bool = false) -> IndicatorLayout {
            options.layout(visible: visible, safeTop: 1291, camera: camera, message: message)
        }
        for style in BadgeStyle.allCases {
            options.style = style
            for position in BadgePosition.allCases {
                options.position = position
                for message in [false, true] {
                    let badge = layout(housing, message)
                    let panel = badge.frame
                    if position == .notch {
                        precondition(panel.contains(CGPoint(x: 919, y: 1292)))
                        precondition(panel.contains(CGPoint(x: 1137, y: 1292)))
                        precondition(panel.intersection(housing) == housing)
                        precondition(panel.minX == housing.minX && panel.maxX == housing.maxX)
                        precondition(panel.maxY - badge.overlap == 1291)
                    } else {
                        precondition(badge.overlap == 0 && panel.maxY <= 1291)
                    }
                    if position == .notch {
                        precondition(badge.controls.height == (message ? 38 : 34))
                        precondition(panel.minY + badge.controls.height == 1291)
                    }
                    let flat = layout(nil, message)
                    precondition(flat.overlap == 0 && flat.frame.maxY <= 1291)
                    precondition(flat.controls.height == badge.controls.height)
                    precondition(flat.controls.height == (message ? 38 : 34))
                }
            }
        }
        options.position = .custom
        for (x, y) in [(0.33, 0.37), (0.5, 0.5), (1, 1), (0, 0)] {
            options.x = x
            options.y = y
            let floating = layout(nil)
            precondition(floating.controls == CGSize(width: 220, height: 34))
            precondition(layout(nil, true).controls == CGSize(width: 220, height: 38))
            precondition(visible.contains(floating.frame))
            precondition(floating.frame.origin == floating.frame.integral.origin)
        }
        options.position = .notch
        for alignment in [NotchAlignment.left, .right] {
            options.alignment = alignment
            let side = layout(housing)
            precondition(side.hasSides && side.overlap == 0 && side.closedSize == housing.size)
            precondition(side.frame.midX == housing.midX && side.controls == CGSize(width: 392, height: 38))
            precondition(side.frame.minX + side.extensionWidth == housing.minX)
            precondition(side.frame.maxX - side.extensionWidth == housing.maxX)
            precondition(options.placement == .sides)
            let note = layout(housing, true)
            precondition(note.frame == housing.insetBy(dx: -108, dy: 0) && note.closedSize == housing.size)
            let narrow = options.layout(visible: CGRect(x: 910, y: 0, width: 236, height: 1291),
                                        safeTop: 1291, camera: housing, message: false)
            precondition(narrow.extensionWidth == 0 && narrow.frame.width == housing.width)
            let saved = try! JSONEncoder().encode(options)
            precondition((try! JSONDecoder().decode(IndicatorOptions.self, from: saved)).alignment == alignment)
        }
        for height: CGFloat in [18, 29, 30, 32, 37.5, 38, 45, 54, 60] {
            for width: CGFloat in [168, 185.5, 220, 300, 320] {
                let camera = CGRect(x: -770 - width / 2, y: 763, width: width, height: height)
                for message in [false, true] {
                    let result = options.layout(visible: CGRect(x: -1500, y: -50, width: 1400, height: 812),
                                                safeTop: 763, camera: camera, message: message)
                    precondition(result.hasSides == (30...54).contains(height))
                    if result.hasSides {
                        precondition(result.frame.minY == camera.minY && result.frame.maxY == camera.maxY)
                        precondition(result.closedSize == camera.size && result.frame.midX == camera.midX)
                        precondition(result.frame.insetBy(dx: result.extensionWidth, dy: 0) == camera)
                    } else {
                        precondition(result.extensionWidth == 0 && result.frame.minY < camera.minY)
                    }
                }
            }
        }
        precondition(!layout(nil).hasSides && layout(nil).frame.maxY == 1291)
        precondition(IndicatorPlacement.allCases == [.drop, .sides, .bottom, .custom])
        for legacy in [BadgePosition.topLeft, .top, .topRight, .bottomLeft, .bottomRight] {
            options.position = legacy
            precondition(options.placement == .custom && options.canDrag)
            let original = layout(housing)
            options.placement = .custom
            precondition(options.position == legacy && layout(housing) == original)
        }
        options.place(CGRect(x: 200, y: 350, width: 220, height: 34), in: visible, display: 55)
        for choice in IndicatorPlacement.allCases {
            options.placement = choice
            let saved = try! JSONEncoder().encode(options)
            let restored = try! JSONDecoder().decode(IndicatorOptions.self, from: saved)
            precondition(restored.placement == choice && restored == options)
            precondition(restored.canDrag == (choice == .custom))
        }
        precondition(layout(housing).frame.origin == CGPoint(x: 200, y: 350) && options.displayID == 55)
        options.placement = .drop
        let external = CGRect(x: -1640, y: -340, width: 1600, height: 1190)
        let scaled = CGRect(x: -932.5, y: 851, width: 185, height: 32)
        let second = options.layout(visible: external, safeTop: 851, camera: scaled, message: false)
        precondition(second.frame.minX == -932.5 && second.frame.maxX == -747.5)
        precondition(second.frame.maxY == 883 && second.overlap == 32)
        for invalid in [CGRect.zero, CGRect(x: 500, y: 1291, width: 500, height: 38),
                        CGRect(x: 910, y: 0, width: 220, height: 38)] {
            precondition(layout(invalid).overlap == 0)
        }
        print("PASS · four placements, horizontal camera-only extension, 90 screen fixtures, fallback, saved anchors and rollback")
    }

    static func guidedSetup() throws {
        var choice = Settings()
        func launch(_ mic: Bool = true, _ model: Bool = true, _ type: Bool = true, _ key: Bool = true) -> SetupStep? {
            SetupStep.launch(settings: choice, version: "new", microphone: mic, model: model, insertion: type, global: key)
        }
        precondition(choice.activation == .toggle && launch() == .microphone && choice.microphoneUID == nil)
        choice.setupCompleted = true
        precondition(launch() == .test && launch(false) == .microphone && launch(true,false) == .model)
        precondition(launch(true,true,false,false) == .accessibility && launch(true,true,true,false) == .hotkey)
        choice.setupVersion = "new"
        precondition(launch() == nil)
        for output in Destination.allCases {
            choice.output = output
            precondition(launch(true,true,false,false) == (output.inserts ? .accessibility : nil))
        }
        choice.activation = .hold
        choice.microphoneUID = "studio"
        choice.showMenuPreviews = false
        let decoded = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(choice))
        precondition(decoded.activation == .hold && decoded.microphoneUID == "studio" && !decoded.showMenuPreviews)
        choice.useCustomShortcut = true
        for code: UInt32 in [53, 57] {
            choice.customShortcut = KeyChord(code: code, modifiers: 0, label: "Special")
            precondition(choice.activation == .toggle)
        }
        let devices = InputDevices(devices: [InputDevice(id: "b", name: "USB"), InputDevice(id: "a", name: "USB")], defaultID: "a")
        precondition(devices.contains(nil) && devices.contains("b") && !devices.contains("c"))
        let now = Date(timeIntervalSince1970: 3000000)
        let latest = Entry(date: now, text: "New\n text \u{202e}here", model: "test", seconds: 1)
        let old = Entry(date: now.addingTimeInterval(-86400), text: "Expired", model: "test", seconds: 1)
        let recent = Entry(date: now.addingTimeInterval(-1), text: String(repeating: "👩🏽‍💻", count: 50), model: "test", seconds: 1)
        precondition(latest.menuPreview == "New text here" && recent.menuPreview.count == 44 && recent.menuPreview.hasSuffix("…"))
        let six = (0..<6).map { Entry(date: now, text: "Take \($0)", model: "local", seconds: 1) }
        let four = Array(six.prefix(4))
        precondition(Entry.recents(last: six.first, history: six, days: 7, now: now) == four)
        precondition(Entry.recents(last: nil, history: six + six, days: 7, now: now) == four)
        precondition(Entry.recents(last: six.first, history: [six[0], six[1], six[1]] + six, days: 7, now: now) == four)
        precondition(Entry.recents(last: latest, history: [latest, old, recent], days: 1, now: now) == [latest,recent])
        precondition(Entry.recents(last: nil, history: [old, recent], days: 1, now: now) == [recent])
        precondition(Entry.recents(last: latest, history: [recent], days: 0, now: now) == [latest])
        precondition(Entry.recents(last: nil, history: [recent], days: 0, now: now).isEmpty)
        print("PASS · setup routing, old preferences, selected device, menu Unicode, preview privacy, expiry and History Off")
    }

    static func preferences() throws {
        let legacy = Data(#"{"provider":"On device","localID":"base.en","cleanup":"Light","lexicon":"test","retention":7,"shortcutEnabled":true,"shortcut":2,"autoInsert":true,"autoCheck":false}"#.utf8)
        var prefs = try JSONDecoder().decode(Settings.self, from: legacy)
        precondition(prefs.activation == .toggle && prefs.microphoneUID == nil && prefs.setupVersion == nil && prefs.showMenuPreviews)
        precondition(prefs.output == .cursor && prefs.badge.position == .notch && prefs.shortcut == 2)
        prefs.output = .review
        prefs.pasteFallback = false
        let reviewed = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(prefs))
        precondition(reviewed.output == .review && !reviewed.pasteFallback)
        prefs.output = .secondary
        prefs.prompt.hint = "City names"
        prefs.localID = "tiny"
        precondition(prefs.prompt.hint.isEmpty)
        prefs.provider = .openAI
        let prompt = PromptOptions(hint: "Proper nouns", smart: true, edit: true, instructions: "Use bullets")
        prefs.prompt = prompt
        prefs.provider = .google
        precondition(prefs.prompt == PromptOptions())
        let restored = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(prefs))
        precondition(restored.output == .secondary && !restored.output.inserts && !restored.output.copies)
        precondition(Destination.both.inserts && Destination.both.copies)
        precondition(Destination.clipboard.copies && !Destination.clipboard.inserts)
        precondition(!Destination.review.copies && !Destination.review.inserts)
        precondition(restored.modelPrompts?[Provider.openAI.apiModel] == prompt)
        let audio = Data([1, 2])
        let ai = try Cloud.request(.openAI, key: "fake", audio: audio, prompt: prompt)
        let google = try Cloud.request(.google, key: "fake", audio: audio, prompt: prompt)
        precondition(ai.httpBody!.range(of: Data("Proper nouns".utf8)) != nil)
        precondition(ai.httpBody!.range(of: Data("Use bullets".utf8)) == nil)
        let json = try JSONSerialization.jsonObject(with: google.httpBody!) as! [String:Any]
        let config = json["generation_config"] as? [String:[String:String]]
        precondition(config?["transcription_config"]?["mode"] == "smart")
        for provider in [Provider.google, .openAI] {
            let request = try Cloud.editRequest(provider, key: "test-key", text: "simple", prompt: prompt)
            let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String:Any]
            precondition(body["store"] as? Bool == false && body["input"] as? String == "simple")
            precondition(body[provider == .openAI ? "instructions" : "system_instruction"] as? String == prompt.systemPrompt)
            precondition(request.url?.host == (provider == .openAI ? "api.openai.com" : "generativelanguage.googleapis.com"))
            precondition(!String(decoding: request.httpBody!, as: UTF8.self).contains("test-key"))
            precondition((try? Cloud.editRequest(provider, key: "fake", text: "sample", prompt: PromptOptions())) == nil)
        }
        precondition((try? Cloud.editRequest(.local, key: "fake", text: "sample", prompt: prompt)) == nil)
        let response = Data(#"{"status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":"Finished."}]}]}"#.utf8)
        let edited = try Cloud.editResult(response, status: 200, provider: .openAI)
        precondition(edited == "Finished.")
        let visible = CGRect(x: -1200, y: 55, width: 1200, height: 700)
        let size = CGSize(width: 234, height: 45)
        var badge = IndicatorOptions()
        for position in BadgePosition.allCases {
            badge.position = position
            let point = badge.origin(size: size, visible: visible, safeTop: visible.maxY)
            precondition(visible.contains(CGRect(origin: point, size: size)))
            if position == .notch { precondition(point.y + size.height == visible.maxY) }
        }
        badge.place(CGRect(x: -950, y: 115, width: 234, height: 45), in: visible, display: 2)
        let placed = badge.origin(size: size, visible: visible, safeTop: visible.maxY)
        precondition(abs(placed.x + 950) < 0.01 && abs(placed.y - 115) < 0.01)
        print("PASS · legacy preferences, per-model prompts, providers, destinations and indicator geometry")
    }
}
