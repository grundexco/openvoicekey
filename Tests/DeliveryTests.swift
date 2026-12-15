// Manual, opt-in, cross-process regression test. Never use the general pasteboard.
// The receiver is a disposable AppKit editor. No microphone, keystroke monitor,
// user document, installed app or dictation history is involved.
import AppKit
import WebKit
import Carbon.HIToolbox

private let original = "Before  after"
private let sample = "Café 42"
private let selectedOriginal = "Before OLD after"
private let expected = "Before \(sample) after"

@MainActor private final class TestWindow: NSWindow, WKNavigationDelegate {
    var testBoard: NSPasteboard!
    var editor: NSTextView!
    var receivedPaste = false
    var web: WKWebView?
    var loaded = false
    var preparingCaret = false
    var caretReady = false

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
    }

    // An active app may have no key window. Signal from the receiver's event
    // loop after AppKit confirms this specific disposable insertion point.
    func announceNativeCaret(_ message: String, contents: String = original, offset: Int = 7, length: Int = 0) {
        guard !caretReady, NSApp.isActive, isKeyWindow, firstResponder === editor else { return }
        guard !receivedPaste, editor.string == contents,
              editor.selectedRange() == NSRange(location: offset, length: length) else { exit(11) }
        testBoard.clearContents()
        guard testBoard.setString(message, forType: .string) else { exit(8) }
        caretReady = true
    }

    func prepareCaret(in view: WKWebView, replace: Bool) {
        guard loaded, isKeyWindow, NSApp.isActive, !preparingCaret else { return }
        preparingCaret = true
        view.evaluateJavaScript("""
            (() => {
                const editor = document.getElementById('editor')
                editor.focus()
                const selection = window.getSelection()
                selection.setBaseAndExtent(editor.firstChild, 7, editor.firstChild, \(replace ? 10 : 7))
                return document.activeElement === editor && selection.isCollapsed === \(replace ? "false" : "true")
                    && selection.anchorNode === editor.firstChild && selection.anchorOffset === 7
                    && selection.focusOffset === \(replace ? 10 : 7)
                    && editor.textContent === '\(replace ? selectedOriginal : original)' && !window.inputReceived
            })()
            """) { [weak self] ok, error in
            guard let self, error == nil, ok as? Bool == true, self.isKeyWindow, NSApp.isActive else { exit(10) }
            self.testBoard.clearContents()
            guard self.testBoard.setString("web-caret-ready", forType: .string) else { exit(8) }
            self.caretReady = true
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == UInt16(kVK_ANSI_V), event.modifierFlags.contains(.command) {
            if let web {
                // The real ⌘V reaches this test window. Substitute a private
                // board at the receiver boundary so a test never reads the Mac
                // clipboard. Confirm the contenteditable DOM gets an input event.
                let receiver: AnyObject = web
                receivedPaste = receiver.readSelection?(from: testBoard) ?? false
                if !receivedPaste { exit(3) }
            } else {
                receivedPaste = editor.readSelection(from: testBoard)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

@main struct DeliveryTests {
    @MainActor static func main() async {
        let args = CommandLine.arguments
        if args.count == 4, args[1] == "--fixture" {
            await receive(name: args[2], mode: args[3])
            return
        }
        guard !IsSecureEventInputEnabled() else {
            print("SKIP · Secure Input is active. No fixture activated.")
            exit(77)
        }
        guard AXIsProcessTrusted(), CGPreflightPostEventAccess() else {
            print("SKIP · test runner has no Accessibility or event posting access. No permission requested.")
            exit(77)
        }
        do {
            try await send(mode: "replace")
            try await send(mode: "replacePaste")
            try await send(mode: "webSelection")
            try await send(mode: "changed")
            try await send(mode: "direct")
            try await send(mode: "continuation")
            try await send(mode: "paste")
            try await send(mode: "web")
            try await send(mode: "windows")
            try await send(mode: "unsafe")
        } catch {
            fputs("FAIL · \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    @MainActor private static func receive(name: String, mode: String) async {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let window = TestWindow(contentRect: CGRect(x: 0, y: 0, width: 390, height: 90),
                                styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "OpenVoiceKey • Isolated insertion test"
        window.testBoard = NSPasteboard(name: .init(name))
        let text = NSTextView(frame: window.contentView!.bounds.insetBy(dx: 16, dy: 14))
        text.isRichText = false
        let replace = ["replace", "replacePaste", "webSelection", "changed"].contains(mode)
        text.string = replace ? selectedOriginal : original
        text.font = .systemFont(ofSize: 17)
        window.editor = text
        if mode == "web" || mode == "webSelection" {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            let web = WKWebView(frame: window.contentView!.bounds, configuration: config)
            window.web = web
            web.navigationDelegate = window
            window.contentView!.addSubview(web)
            web.loadHTMLString("""
                <meta charset="utf-8"><div contenteditable="true" role="textbox" aria-multiline="true"
                id="editor" style="white-space:pre-wrap">\(replace ? selectedOriginal : original)</div>
                <script>
                const field = document.getElementById('editor')
                window.inputReceived = false
                field.oninput = () => window.inputReceived = true
                </script>
                """, baseURL: nil)
        } else { window.contentView!.addSubview(text) }
        window.center()
        if mode == "continuation" {
            // Reproduce activation preceding the first key window. Only
            // present the editor after the sender has checked the empty state.
            app.activate(ignoringOtherApps: true)
        } else {
            window.makeKeyAndOrderFront(nil)
            app.activate(ignoringOtherApps: true)
            window.makeFirstResponder(window.web ?? text)
            text.setSelectedRange(NSRange(location: 7, length: replace ? 3 : 0))
        }
        // Two fields with identical contents and caret offsets in the same PID.
        let first: TestWindow? = mode == "windows" ? TestWindow(
            contentRect: window.frame.offsetBy(dx: -60, dy: 80),
            styleMask: [.titled], backing: .buffered, defer: false
        ) : nil
        if let first {
            first.title = "OpenVoiceKey • Initial field"
            first.testBoard = window.testBoard
            first.editor = NSTextView(frame: first.contentView!.bounds.insetBy(dx: 16, dy: 14))
            first.editor.string = original
            first.contentView!.addSubview(first.editor)
            first.makeKeyAndOrderFront(nil)
            first.makeFirstResponder(first.editor)
            first.editor.setSelectedRange(NSRange(location: 7, length: 0))
        }
        if mode == "unsafe" { unsafeEditor(window, app: app); return }
        let focusToken = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                                                object: app, queue: .main) { _ in
            fputs("Fixture deactivated in \(mode). Stopped without reactivation.\n", stderr)
            exit(9)
        }
        defer { NotificationCenter.default.removeObserver(focusToken) }
        let end = Date().addingTimeInterval(5)
        // A command-line AppKit receiver needs an explicit application event loop.
        Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { _ in
            MainActor.assumeIsolated {
                if mode == "continuation", app.isActive, !window.isVisible,
                   window.testBoard.string(forType: .string) == "open-editor" {
                    window.makeKeyAndOrderFront(nil)
                    window.makeFirstResponder(text)
                    text.setSelectedRange(NSRange(location: 7, length: 0))
                }
                if let first {
                    first.announceNativeCaret("native-caret-ready")
                    guard first.editor.string == original, !first.receivedPaste else { exit(4) }
                    if first.isKeyWindow && window.testBoard.string(forType: .string) == "switch" {
                        window.makeKeyAndOrderFront(nil)
                        window.makeFirstResponder(text)
                        text.setSelectedRange(NSRange(location: 7, length: 0))
                    }
                    if first.caretReady, !first.isKeyWindow {
                        window.announceNativeCaret("switch-ready")
                    }
                } else if window.web == nil {
                    window.announceNativeCaret("native-caret-ready", contents: replace ? selectedOriginal : original,
                                              length: replace ? 3 : 0)
                    if mode == "changed" {
                        guard text.string == selectedOriginal, !window.receivedPaste else { exit(6) }
                        switch window.testBoard.string(forType: .string) {
                        case "alter":
                            text.setSelectedRange(NSRange(location: 7, length: 2))
                            if text.selectedRange() != NSRange(location: 7, length: 2) { exit(12) }
                            window.testBoard.clearContents()
                            _ = window.testBoard.setString("altered", forType: .string)
                        case "confirmed-blocked": exit(0)
                        default: break
                        }
                    }
                }
                if let web = window.web {
                    if !window.caretReady {
                        window.prepareCaret(in: web, replace: replace)
                    } else {
                        web.evaluateJavaScript("window.inputReceived && field.textContent === 'Before Café 42 after'") { value, _ in
                            if value as? Bool == true && window.receivedPaste { exit(0) }
                        }
                    }
                } else if mode == "continuation" {
                    if text.string == "Before Please check whether the café opens. The door is blue. after",
                       !window.receivedPaste { exit(0) }
                } else if text.string == expected && window.receivedPaste == (mode != "direct" && mode != "replace") { exit(0) }
                if Date() >= end {
                    fputs("Fixture timed out in \(mode) without confirming its text.\n", stderr)
                    exit(2)
                }
            }
        }
        app.run()
    }

    // A second process owns every field in this matrix. Each round pins a
    // known insertion point, changes exactly one condition, then verifies
    // the original and alternate editors before acknowledging the next round.
    @MainActor private static func unsafeEditor(_ window: TestWindow, app: NSApplication) {
        let board = window.testBoard!
        let text = window.editor!
        let initial = "A synthetic document for safe insertion"
        text.string = initial
        text.setSelectedRange(NSRange(location: 0, length: 0))
        text.frame = NSRect(x:10,y:46,width:365,height:35)
        let alternate = NSTextView(frame:NSRect(x:10,y:8,width:195,height:30))
        alternate.string = initial
        let secure = NSSecureTextField(frame:NSRect(x:210,y:8,width:165,height:30))
        window.contentView!.addSubview(alternate)
        window.contentView!.addSubview(secure)
        let second = TestWindow(contentRect:window.frame.offsetBy(dx:25,dy:170),
                                styleMask:[.titled],backing:.buffered,defer:false)
        second.title = "OpenVoiceKey • Alternate test window"
        second.testBoard = board
        second.editor = NSTextView(frame:second.contentView!.bounds)
        second.editor.string = initial
        second.contentView!.addSubview(second.editor)
        // Both windows are already onscreen before switching the key window.
        // A real deactivation, even between sender polls, ends this run.
        second.order(.below, relativeTo: window.windowNumber)
        let observer = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                                               object: app, queue: .main) { _ in
            fputs("Fixture deactivated during unsafe matrix. No reactivation.\n", stderr)
            exit(9)
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let deadline = Date().addingTimeInterval(45)
        var rounds = 0
        // Refuse to acknowledge a requested move that AppKit did not apply.
        // This distinguishes a faulty test setup from an unsafe delivery.
        @MainActor func verify(_ valid: Bool, _ action: String) {
            if !valid {
                fputs("Receiver did not establish \(action) at case \(rounds). No acknowledgement.\n", stderr)
                exit(12)
            }
        }
        @MainActor func selected(_ editor: NSTextView, in owner: TestWindow, at offset: Int, length: Int = 0) -> Bool {
            app.isActive && app.keyWindow === owner && owner.isKeyWindow && owner.firstResponder === editor &&
                editor.selectedRange() == NSRange(location: offset, length: length)
        }
        Timer.scheduledTimer(withTimeInterval:0.008,repeats:true) { _ in
            MainActor.assumeIsolated {
                guard Date() < deadline else { exit(5) }
                guard text.string == initial, alternate.string == initial, second.editor.string == initial,
                      secure.stringValue.isEmpty, !window.receivedPaste, !second.receivedPaste else {
                    fputs("Unexpected text or Paste observed after test round \(rounds).\n", stderr)
                    exit(6)
                }
                window.announceNativeCaret("native-caret-ready", contents: initial, offset: 0)
                let board = window.testBoard!
                let command = board.string(forType:.string) ?? ""
                if command == "finish" { exit(rounds == 100 ? 0 : 7) }
                let offset = rounds / 5
                guard command == "pin" || command == "move" else { return }
                // Never take the foreground back after an outside interruption.
                guard app.isActive else { exit(9) }
                if command == "pin" {
                    window.makeKeyAndOrderFront(nil)
                    window.makeFirstResponder(text)
                    text.setSelectedRange(NSRange(location:offset,length:0))
                    verify(selected(text, in: window, at: offset), "initial caret")
                } else {
                    verify(selected(text, in: window, at: offset), "initial caret before move")
                    switch rounds % 5 {
                    case 0:
                        text.setSelectedRange(NSRange(location:offset+1,length:0))
                        verify(selected(text, in: window, at: offset + 1), "moved caret")
                    case 1:
                        text.setSelectedRange(NSRange(location:offset,length:2))
                        verify(selected(text, in: window, at: offset, length: 2), "selection")
                    case 2:
                        second.makeKeyAndOrderFront(nil)
                        second.makeFirstResponder(second.editor)
                        second.editor.setSelectedRange(NSRange(location:offset,length:0))
                        verify(selected(second.editor, in: second, at: offset) && !window.isKeyWindow, "alternate window")
                    case 3:
                        window.makeFirstResponder(alternate)
                        alternate.setSelectedRange(NSRange(location:offset,length:0))
                        verify(selected(alternate, in: window, at: offset), "alternate field")
                    default:
                        window.makeFirstResponder(secure)
                        verify(window.isKeyWindow && secure.currentEditor() != nil &&
                               window.firstResponder === secure.currentEditor(), "secure field")
                    }
                    rounds += 1
                }
                board.clearContents()
                guard board.setString("ack-" + command, forType:.string) else { exit(8) }
            }
        }
        app.run()
    }

    @MainActor private static func send(mode: String) async throws {
        let paste = !["direct", "continuation", "replace"].contains(mode)
        let web = mode == "web" || mode == "webSelection"
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        guard board.setString(sample, forType: .string) else { throw Problem("Test board unavailable.") }
        let receiver = Process()
        receiver.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        receiver.arguments = ["--fixture", board.name.rawValue, mode]
        try receiver.run()
        defer { if receiver.isRunning { receiver.terminate() } }
        let pid = receiver.processIdentifier
        func inFront() -> Bool {
            receiver.isRunning && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        }
        for _ in 0..<60 where !inFront() { try await Task.sleep(for: .milliseconds(40)) }
        guard inFront() else { throw Problem("Test editor did not activate.") }
        func waitForCaret(_ message: String, deadlineMS: Int) async throws {
            // Readiness is a fixture precondition. Never repeat an attempted
            // write, re-activate a window or relax the production AX checks.
            let limit = ContinuousClock.now.advanced(by: .milliseconds(deadlineMS))
            while board.string(forType: .string) != message {
                guard receiver.isRunning else { throw Problem("\(mode) fixture exited \(receiver.terminationStatus) before readiness.") }
                guard inFront() else { throw Problem("\(mode) fixture lost foreground before readiness.") }
                guard ContinuousClock.now < limit else { throw Problem("\(message) missing at \(deadlineMS) ms.") }
                try await Task.sleep(for: .milliseconds(10))
            }
            guard inFront() else { throw Problem("\(mode) fixture lost foreground after readiness.") }
            board.clearContents()
            guard board.setString(sample, forType: .string) else { throw Problem("Private board unavailable.") }
        }
        var missingWindow: StopDestination?
        if mode == "continuation" {
            // A Stop before any focused window exists must not attach to
            // a future editor. This is a separate refusal, with no write.
            guard let empty = StopDestination.current(allowPaste: true, expectedPID: pid),
                  await empty.resolve() == nil, inFront() else { throw Problem("Unfocused window was eligible.") }
            missingWindow = empty
            board.clearContents()
            guard board.setString("open-editor", forType: .string) else { throw Problem("Cannot open fixture.") }
            print("PASS · foreground without a window refused before opening the continuation editor")
        }
        try await waitForCaret(web ? "web-caret-ready" : "native-caret-ready", deadlineMS: 900)
        if let missingWindow, await missingWindow.resolve() != nil { throw Problem("A stale Stop acquired the new editor.") }
        if web { print("PASS · WebKit confirmed its untouched DOM and", mode == "webSelection" ? "selection" : "collapsed caret") }
        if mode == "unsafe" {
            // Losing focus and a receiver reporting an unsafe write used to
            // produce the same error. Record only test state, never app names.
            func checkReceiver(_ stage: String) throws {
                guard receiver.isRunning else {
                    throw Problem("Fixture exited \(receiver.terminationStatus) during \(stage). Code 6 means unexpected text or Paste.")
                }
                guard let active = NSWorkspace.shared.frontmostApplication else {
                    throw Problem("No foreground process reported during \(stage).")
                }
                guard active.processIdentifier == pid else {
                    throw Problem("A different process took focus during \(stage). Stopped without reactivation.")
                }
            }
            try checkReceiver("unsafe setup")
            let wrongPID = ProcessInfo.processInfo.processIdentifier
            guard StopDestination.current(allowPaste: true, expectedPID: wrongPID) == nil,
                  InsertionTarget.current(expectedPID: wrongPID) == nil else { throw Problem("Unrelated receiver was eligible.") }
            print("PASS · refused the wrong process before resolving a test field")
            func command(_ value: String, at index: Int) async throws {
                let stage = "case \(index), \(value)"
                try checkReceiver("before " + stage)
                board.clearContents()
                guard board.setString(value, forType:.string) else { throw Problem("Private board unavailable.") }
                for _ in 0..<120 {
                    try await Task.sleep(for:.milliseconds(5))
                    try checkReceiver("waiting for " + stage)
                    if board.string(forType:.string) == "ack-" + value { return }
                }
                throw Problem("Fixture did not acknowledge \(stage).")
            }
            for index in 0..<100 {
                try await command("pin", at: index)
                guard inFront(), let pinned = StopDestination.current(allowPaste: true, expectedPID: pid), pinned.pid == pid,
                      let target = await pinned.resolve(), target.matches(), target.position?.offset == index / 5 else {
                    throw Problem("Cannot pin the test caret at case \(index).")
                }
                try await command("move", at: index)
                try await Task.sleep(for:.milliseconds(16))
                try checkReceiver("verifying changed target at case \(index)")
                let generation = board.changeCount
                guard !target.matches() else {
                    throw Problem("Stale target still matched at case \(index). No write attempted.")
                }
                let result = target.insert(sample, fallback:true, board:board)
                guard result == .blocked else {
                    throw Problem("Unsafe write outcome \(result) at case \(index).")
                }
                try checkReceiver("after refusal at case \(index)")
                guard board.changeCount == generation, board.string(forType:.string) == "ack-move" else {
                    throw Problem("Private board changed after a blocked result at case \(index).")
                }
                if index % 5 == 4, inFront(), InsertionTarget.current(expectedPID: pid) != nil {
                    throw Problem("Secure field was eligible at \(index).")
                }
            }
            board.clearContents()
            _ = board.setString("finish",forType:.string)
            for _ in 0..<100 where receiver.isRunning { try await Task.sleep(for:.milliseconds(10)) }
            guard !receiver.isRunning, receiver.terminationStatus == 0 else { throw Problem("Receiver detected unsafe write.") }
            print("PASS · 100/100 cross-process refusals, 20 each for caret, selection, same-PID window, field and secure target. Zero writes.")
            return
        }
        if mode == "windows" {
            guard inFront(), let initial = InsertionTarget.current(allowPaste: true, expectedPID: pid), initial.matches() else {
                throw Problem("Could not identify the first window.")
            }
            board.clearContents()
            guard board.setString("switch", forType: .string) else { throw Problem("Could not switch windows.") }
            try await waitForCaret("switch-ready", deadlineMS: 1300)
            guard inFront(), !initial.matches() else { throw Problem("First window stayed eligible.") }
        }
        guard inFront() else { throw Problem("\(mode) fixture lost foreground before Stop.") }
        guard let pinned = StopDestination.current(allowPaste: true, expectedPID: pid), pinned.pid == pid else {
            throw Problem("\(mode) failed to pin its own process at Stop.")
        }
        guard var target = await pinned.resolve() else {
            // NSWorkspace can still report the old PID during deactivation.
            // Observe only our fixture process. No new probe or insertion.
            let active = NSRunningApplication(processIdentifier: pid)?.isActive == true
            let foreground = inFront()
            let secure = IsSecureEventInputEnabled()
            try await Task.sleep(for: .milliseconds(80))
            let status = receiver.isRunning ? "running" : "exit \(receiver.terminationStatus)"
            throw Problem("\(mode) insertion point unavailable after Stop. Fixture active \(active), foreground \(foreground), Secure Input \(secure), \(status).")
        }
        if ["replace", "replacePaste", "webSelection", "changed"].contains(mode) {
            guard target.replacesSelection, target.position?.offset == 7, target.position?.length == 3 else {
                throw Problem("\(mode) did not pin the intended range.")
            }
            if mode == "changed" {
                board.clearContents()
                guard board.setString("alter", forType: .string) else { throw Problem("Could not request selection change.") }
                try await waitForCaret("altered", deadlineMS: 900)
                try await Task.sleep(for: .milliseconds(90))
                guard inFront(), !target.matches(),
                      target.insert(sample, fallback: true, board: board, copiedAt: board.changeCount) == .blocked else {
                    throw Problem("Changed selection was still eligible.")
                }
                board.clearContents()
                _ = board.setString("confirmed-blocked", forType: .string)
                for _ in 0..<80 where receiver.isRunning { try await Task.sleep(for: .milliseconds(30)) }
                guard !receiver.isRunning, receiver.terminationStatus == 0 else { throw Problem("Unconfirmed refusal.") }
                print("PASS · same offset, changed selection length, zero writes")
                return
            }
        }
        if mode == "continuation" {
            let settings = Settings()
            var previous: LastInsertion?
            let takes = [("Please check whether.", "Please check whether"), ("The café opens.", " the café opens."),
                         ("The door is blue.", " The door is blue.")]
            for (i, take) in takes.enumerated() {
                if i > 0 {
                    guard inFront(), let pin = StopDestination.current(allowPaste: false, expectedPID: pid),
                          let next = await pin.resolve() else { throw Problem("Could not reacquire take \(i).") }
                    target = next
                }
                let payload = target.formatted(take.0, settings: settings, previous: previous)
                guard payload == take.1, inFront(), target.insert(payload, fallback: false, board: board) == .inserted else {
                    throw Problem("Continuation mismatch at take \(i).")
                }
                previous = LastInsertion(point: target.position, payload: payload)
            }
            for _ in 0..<120 where receiver.isRunning { try await Task.sleep(for: .milliseconds(45)) }
            guard !receiver.isRunning, receiver.terminationStatus == 0, board.string(forType: .string) == sample else {
                throw Problem("Receiver did not confirm all three takes.")
            }
            print("PASS · external AppKit editor confirmed three successive takes at real AX carets with adjacent text intact")
            return
        }
        if mode == "direct" {
            var settings = Settings()
            guard target.formatted("The next item", settings: settings, previous: nil) == "The next item" else {
                throw Problem("Default unexpectedly adapted to a typed field.")
            }
            settings.useNearbyText = true
            guard target.formatted("The next item", settings: settings, previous: nil) == "the next item" else {
                throw Problem("Bounded cursor context did not match the disposable field.")
            }
            print("PASS · optional adjacent range on an isolated AX field, off by default")
        }
        let verify = target.matches
        target.matches = { inFront() && verify() }
        if mode == "paste" {
            // This field reports writable. Insert and copy must prefer the
            // editor’s own paste command even if an AX write would say success.
            target.direct = { _ in .success }
        }
        try await Task.sleep(for: .milliseconds(130))
        guard inFront() else { throw Problem("The disposable editor lost focus before insertion.") }
        guard target.matches() else { throw Problem("The disposable editor's field or caret changed.") }
        let outcome = target.insert(sample, fallback: paste, board: board, copiedAt: web ? nil : board.changeCount)
        print("Fixture", mode, "outcome", outcome)
        guard outcome == (paste ? .pasteSent : .inserted) else {
            throw Problem("Delivery was blocked for the \(paste ? "paste" : "direct") fixture.")
        }
        for _ in 0..<120 where receiver.isRunning { try await Task.sleep(for: .milliseconds(45)) }
        if web { try await Task.sleep(for: .milliseconds(500)) }
        guard !receiver.isRunning, receiver.terminationStatus == 0, board.string(forType: .string) == sample else {
            let result = receiver.isRunning ? "timeout" : "exit \(receiver.terminationStatus)"
            throw Problem("\(mode) receiver did not confirm delivery (\(result)). No retry.")
        }
        print("PASS · \(mode) independent AppKit process confirmed \(paste ? "targeted ⌘V" : "direct AX insertion") and retained test clipboard")
    }
}
