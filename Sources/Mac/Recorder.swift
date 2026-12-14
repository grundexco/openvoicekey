import SwiftUI
import AppKit

// This first responder sees keys only in the shortcut sheet while it has focus.
final class KeyReceiver: NSView {
    var captured: (KeyChord?) -> Void = { _ in }
    private var tap = ModifierTap()
    override var acceptsFirstResponder: Bool { true }
    override func flagsChanged(with event: NSEvent) {
        if let key = tap.receive(event) { captured(key) }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self)
        }
    }
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }
    override func keyDown(with event: NSEvent) {
        guard !event.isARepeat else { return }
        tap = ModifierTap()
        captured(Shortcut.capture(code: event.keyCode, flags: event.modifierFlags, characters: event.charactersIgnoringModifiers))
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.type == .keyDown else { return false }
        keyDown(with: event)
        return true
    }
}

private struct KeyField: NSViewRepresentable {
    let captured: (KeyChord?) -> Void
    func makeNSView(context: Context) -> KeyReceiver { KeyReceiver() }
    func updateNSView(_ nsView: KeyReceiver, context: Context) { nsView.captured = captured }
}

struct Recorder: View {
    @ObservedObject var app: Controller
    @Environment(\.dismiss) private var dismiss
    @State private var candidate: KeyChord?
    @State private var invalid = false
    @Environment(\.colorScheme) private var scheme
    private var theme: OVKTheme { OVKTheme(scheme: scheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Record a shortcut", systemImage: "keyboard").font(.title2.bold())
            Text("Press one key or a combination. Press another to change it. Click Save and enable when ready.")
                .fixedSize(horizontal: false, vertical: true)
            Text(candidate?.label ?? "Press your shortcut")
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .foregroundStyle(candidate == nil ? theme.secondary : theme.ink)
                .frame(maxWidth: .infinity, minHeight: 76)
                .background(theme.selected, in: RoundedRectangle(cornerRadius: 12))
                .overlay(KeyField { key in candidate = key; invalid = key == nil })
            if invalid {
                Text("Try a regular key or a combination without the Fn modifier.").foregroundStyle(theme.accent)
            } else if candidate?.modifierOnly == true {
                Text("Works here immediately. Other apps need Input Monitoring or Accessibility. The usual Caps Lock and Globe actions may still occur.")
                    .foregroundStyle(theme.accent).fixedSize(horizontal: false, vertical: true)
            } else if candidate?.modifiers == 0 {
                Text("When enabled, this key will toggle dictation instead of typing normally in other apps.")
                    .foregroundStyle(theme.accent).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Tap and release a modifier to use it by itself. Some system shortcuts and media keys are reserved.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { app.finishKey(nil); dismiss() }
                Button("Save and enable") { app.finishKey(candidate, enable: true); dismiss() }
                    .buttonStyle(.borderedProminent).tint(OVKTheme.prominent).disabled(candidate == nil)
            }
        }.padding(24).frame(width: 420).background(theme.canvas)
            .onAppear { app.recordKey() }
            .onDisappear { app.finishKey(nil) }
    }
}
