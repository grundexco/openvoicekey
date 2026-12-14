// Manual, opt-in, cross-process regression test. Never use the general pasteboard.
// The receiver is a disposable AppKit editor. No microphone, keystroke monitor,
// user document, installed app or dictation history is involved.
import AppKit
import WebKit
import Carbon.HIToolbox

private let original = "Before  after"
private let sample = "Café 42"
private let expected = "Before \(sample) after"

@MainActor private final class TestWindow: NSWindow {
    var testBoard: NSPasteboard!
    var editor: NSTextView!
    var receivedPaste = false
    var web: WKWebView?
    var loaded = false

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
        guard AXIsProcessTrusted(), CGPreflightPostEventAccess() else {
            print("SKIP · test runner has no Accessibility or event posting access. No permission requested.")
            exit(77)
        }
        do {
            try await send(mode: "direct")
            try await send(mode: "paste")
            try await send(mode: "web")
            try await send(mode: "windows")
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
        text.string = original
        text.font = .systemFont(ofSize: 17)
        window.editor = text
        if mode == "web" {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            let web = WKWebView(frame: window.contentView!.bounds, configuration: config)
            window.web = web
            window.contentView!.addSubview(web)
            web.loadHTMLString("""
                <meta charset="utf-8"><div contenteditable="true" role="textbox" aria-multiline="true"
                id="editor" style="white-space:pre-wrap">Before  after</div>
                <script>
                const field = document.getElementById('editor')
                window.inputReceived = false
                field.oninput = () => window.inputReceived = true
                field.focus()
                window.getSelection().collapse(field.firstChild,7)
                </script>
                """, baseURL: nil)
        } else { window.contentView!.addSubview(text) }
        window.center()
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        window.makeFirstResponder(window.web ?? text)
        text.setSelectedRange(NSRange(location: 7, length: 0))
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
        let end = Date().addingTimeInterval(5)
        // A command-line AppKit receiver needs an explicit application event loop.
        Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { _ in
            MainActor.assumeIsolated {
                if let first {
                    guard first.editor.string == original, !first.receivedPaste else { exit(4) }
                    if first.isKeyWindow && window.testBoard.string(forType: .string) == "switch" {
                        window.makeKeyAndOrderFront(nil)
                        window.makeFirstResponder(text)
                        text.setSelectedRange(NSRange(location: 7, length: 0))
                    }
                }
                if let web = window.web {
                    if !web.isLoading && !window.loaded {
                        window.loaded = true
                        web.evaluateJavaScript("field.focus(); window.getSelection().collapse(field.firstChild,7)")
                    }
                    if window.loaded {
                        web.evaluateJavaScript("window.inputReceived && field.textContent === 'Before Café 42 after'") { value, _ in
                            if value as? Bool == true && window.receivedPaste { exit(0) }
                        }
                    }
                } else if text.string == expected && window.receivedPaste == (mode != "direct") { exit(0) }
                if Date() >= end { exit(2) }
            }
        }
        app.run()
    }

    @MainActor private static func send(mode: String) async throws {
        let paste = mode != "direct"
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
        try await Task.sleep(for: .milliseconds(mode == "web" ? 900 : 160))
        if mode == "windows" {
            guard inFront(), let initial = InsertionTarget.current(allowPaste: true), initial.matches() else {
                throw Problem("Could not identify the first window.")
            }
            board.clearContents()
            guard board.setString("switch", forType: .string) else { throw Problem("Could not switch windows.") }
            for _ in 0..<65 {
                try await Task.sleep(for: .milliseconds(20))
                if !initial.matches() { break }
            }
            guard inFront(), !initial.matches() else { throw Problem("First window stayed eligible.") }
            board.clearContents()
            guard board.setString(sample, forType: .string) else { throw Problem("Could not reset test board.") }
        }
        guard inFront(), let pinned = StopDestination.current(allowPaste: true), pinned.pid == pid,
              var target = await pinned.resolve() else {
            throw Problem("Test editor did not expose its insertion point.")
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
        let outcome = target.insert(sample, fallback: paste, board: board, copiedAt: mode == "web" ? nil : board.changeCount)
        print("Fixture", mode, "outcome", outcome)
        guard outcome == (paste ? .pasteSent : .inserted) else {
            throw Problem("Delivery was blocked for the \(paste ? "paste" : "direct") fixture.")
        }
        for _ in 0..<120 where receiver.isRunning { try await Task.sleep(for: .milliseconds(45)) }
        if mode == "web" { try await Task.sleep(for: .milliseconds(500)) }
        guard !receiver.isRunning, receiver.terminationStatus == 0, board.string(forType: .string) == sample else {
            throw Problem("Editor did not confirm \(paste ? "targeted ⌘V" : "direct AX insertion").")
        }
        print("PASS · independent AppKit process confirmed \(paste ? "targeted ⌘V" : "direct AX insertion") and retained test clipboard")
    }
}
