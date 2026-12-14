import AppKit
import Carbon.HIToolbox
import ApplicationServices

// Modifier taps need flagsChanged, since RegisterEventHotKey needs a non-modifier.
// We compare event counts on press and release without subscribing to keyDown.
struct ModifierTap {
    static let flags: [UInt16: (NSEvent.ModifierFlags, String)] = [
        54: (.command, "Right Command"), 55: (.command, "Left Command"),
        56: (.shift, "Left Shift"), 57: (.capsLock, "Caps Lock"), 58: (.option, "Left Option"),
        59: (.control, "Left Control"), 60: (.shift, "Right Shift"), 61: (.option, "Right Option"),
        62: (.control, "Right Control"), 63: (.function, "Fn / Globe")]
    private var down: (code: UInt16, count: UInt32, time: TimeInterval)?

    mutating func receive(_ event: NSEvent) -> KeyChord? {
        let count = [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown].reduce(UInt32(0)) {
            $0 &+ CGEventSource.counterForEventType(.combinedSessionState, eventType: $1)
        }
        return receive(code: event.keyCode, flags: event.modifierFlags, count: count, time: event.timestamp)
    }

    mutating func receive(code: UInt16, flags: NSEvent.ModifierFlags, count: UInt32, time: TimeInterval) -> KeyChord? {
        let prior = down
        down = nil
        guard let (flag, name) = Self.flags[code] else { return nil }
        let active = flags.intersection([.control, .shift, .option, .command, .function])
        let chord = KeyChord(code: UInt32(code), modifiers: 0, label: name)
        if code == 57 { return active.isEmpty ? chord : nil }
        if active == flag && prior == nil {
            down = (code, count, time)
        } else if active.isEmpty, let prior, prior.code == code, prior.count == count,
                  (0...0.6).contains(time - prior.time) {
            return chord
        }
        return nil
    }
}


final class Shortcut {
    static let labels = ["⌃ ⌥ Space", "⌃ ⇧ Space", "⌘ ⇧ Return", "⌃ ⌥ D"]
    private static let choices = [(kVK_Space, controlKey | optionKey), (kVK_Space, controlKey | shiftKey),
                           (kVK_Return, cmdKey | shiftKey), (kVK_ANSI_D, controlKey | optionKey)]
    private var localFlags: Any?
    private var globalFlags: Any?
    private var tap = ModifierTap()
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var held = false
    private var generation: UInt32 = 0
    private let signature: OSType = 0x4F564B59
    var action: (() -> Void)?

    static func chord(for settings: Settings) -> KeyChord? {
        if let custom = settings.chosenShortcut { return custom.valid ? custom : nil }
        let index = settings.shortcut
        guard labels.indices.contains(index) else { return nil }
        let (key, modifiers) = choices[index]
        return KeyChord(code: UInt32(key), modifiers: UInt32(modifiers), label: labels[index])
    }

    static func capture(code: UInt16, flags: NSEvent.ModifierFlags, characters: String?) -> KeyChord? {
        guard ModifierTap.flags[code] == nil else { return nil }
        let names: [UInt16: String] = [36: "Return", 48: "Tab", 49: "Space", 51: "Delete", 53: "Esc",
            65: "Keypad .", 67: "Keypad *", 69: "Keypad +", 71: "Clear", 75: "Keypad /", 76: "Enter",
            78: "Keypad −", 81: "Keypad =", 82: "Keypad 0", 83: "Keypad 1", 84: "Keypad 2", 85: "Keypad 3",
            86: "Keypad 4", 87: "Keypad 5", 88: "Keypad 6", 89: "Keypad 7", 91: "Keypad 8", 92: "Keypad 9",
            114: "Help", 115: "Home", 116: "Page Up", 117: "Forward Delete", 119: "End", 121: "Page Down",
            123: "←", 124: "→", 125: "↓", 126: "↑"]
        let functionKeys: [UInt16] = [122,120,99,118,96,97,98,100,101,109,103,111,105,107,113,106,64,79,80,90]
        let text = (characters ?? "").trimmingCharacters(in: .controlCharacters).uppercased()
        let fKey = functionKeys.firstIndex(of: code).map { "F" + String($0 + 1) }
        if flags.contains(.function) && fKey == nil && names[code] == nil { return nil }
        let name = names[code] ?? fKey ?? (text.isEmpty ? "Key " + String(code) : text)
        var modifiers: UInt32 = 0
        var parts: [String] = []
        let keys: [(NSEvent.ModifierFlags, Int, String)] = [
            (.control, controlKey, "⌃"), (.option, optionKey, "⌥"), (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")]
        for (flag, mask, symbol) in keys where flags.contains(flag) {
            modifiers |= UInt32(mask)
            parts.append(symbol)
        }
        let chord = KeyChord(code: UInt32(code), modifiers: modifiers, label: (parts + [name]).joined(separator: " "))
        return chord.valid ? chord : nil
    }

    func register(_ choice: KeyChord?) throws {
        disable()
        guard let choice, choice.valid else { throw Problem("Choose another shortcut.") }
        if choice.modifierOnly {
            guard AXIsProcessTrusted() || CGPreflightListenEventAccess() else {
                throw Problem("Modifier-only shortcuts require Accessibility or Input Monitoring access. Choose another shortcut or allow access in System Settings.")
            }
            let handle: (NSEvent) -> Void = { [weak self] event in
                guard let self, let key = self.tap.receive(event), key.code == choice.code else { return }
                self.action?()
            }
            globalFlags = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: handle)
            localFlags = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
                handle(event)
                return event
            }
            guard globalFlags != nil && localFlags != nil else {
                disable()
                throw Problem("Couldn’t listen for this modifier. Try a different shortcut.")
            }
            return
        }
        if handler == nil {
            var events = [UInt32(kEventHotKeyPressed), UInt32(kEventHotKeyReleased)].map {
                EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: $0)
            }
            let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                guard let context, let event else { return OSStatus(eventNotHandledErr) }
                let instance = Unmanaged<Shortcut>.fromOpaque(context).takeUnretainedValue()
                var id = EventHotKeyID()
                guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                        nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                      id.signature == instance.signature, id.id == instance.generation else {
                    return OSStatus(eventNotHandledErr)
                }
                instance.receive(pressed: GetEventKind(event) == UInt32(kEventHotKeyPressed))
                return noErr
            }, events.count, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
            guard status == noErr else { throw Problem("macOS could not install the shortcut handler.") }
        }
        let id = EventHotKeyID(signature: signature, id: generation)
        guard RegisterEventHotKey(choice.code, choice.modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr else {
            throw Problem("Shortcut unavailable. Choose another combination in Settings.")
        }
    }

    func receive(pressed: Bool) {
        let fresh = pressed && !held
        held = pressed
        if fresh { action?() }
    }

    func disable() {
        if let localFlags { NSEvent.removeMonitor(localFlags) }
        if let globalFlags { NSEvent.removeMonitor(globalFlags) }
        localFlags = nil
        globalFlags = nil
        tap = ModifierTap()
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        generation &+= 1
        held = false
    }

    deinit {
        disable()
        if let handler { RemoveEventHandler(handler) }
    }
}

@MainActor struct InsertionTarget {
    private let pid: pid_t
    private let element: AXUIElement
    private let offset: CFIndex

    private static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
        return result
    }

    // Query only focus metadata. Never read text, selections, window titles or screen contents.
    static func current() -> InsertionTarget? {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
              let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              pid != ProcessInfo.processInfo.processIdentifier else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.18)
        guard let focused = attribute(app, kAXFocusedUIElementAttribute),
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let field = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(field, 0.18)
        var writable = DarwinBoolean(false)
        guard let role = attribute(field, kAXRoleAttribute) as? String,
              [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role),
              attribute(field, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole,
              attribute(field, "AXProtectedContent") as? Bool != true,
              AXUIElementIsAttributeSettable(field, kAXSelectedTextAttribute as CFString, &writable) == .success,
              writable.boolValue, let range = attribute(field, kAXSelectedTextRangeAttribute),
              CFGetTypeID(range) == AXValueGetTypeID() else { return nil }
        var selection = CFRange()
        guard AXValueGetValue(range as! AXValue, .cfRange, &selection),
              selection.length == 0, selection.location >= 0 else { return nil }
        return Self(pid: pid, element: field, offset: selection.location)
    }

    func insert(_ text: String) -> Bool {
        guard let now = Self.current(), pid == now.pid, offset == now.offset,
              CFEqual(element, now.element), !IsSecureEventInputEnabled() else { return false }
        return AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString) == .success
    }
}
