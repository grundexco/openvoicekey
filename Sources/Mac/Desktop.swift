import AppKit
import Carbon.HIToolbox
import ApplicationServices

// Register only the chosen chord. No global event tap or keyboard monitoring.
final class Shortcut {
    static let labels = ["⌃ ⌥ Space", "⌃ ⇧ Space", "⌘ ⇧ Return", "⌃ ⌥ D"]
    private let choices = [(kVK_Space, controlKey | optionKey), (kVK_Space, controlKey | shiftKey),
                           (kVK_Return, cmdKey | shiftKey), (kVK_ANSI_D, controlKey | optionKey)]
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var held = false
    private var generation: UInt32 = 0
    private let signature: OSType = 0x4F564B59
    var action: (() -> Void)?

    func register(_ index: Int) throws {
        disable()
        guard choices.indices.contains(index) else { throw Problem("Choose another shortcut.") }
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
        let (key, modifiers) = choices[index]
        let id = EventHotKeyID(signature: signature, id: generation)
        guard RegisterEventHotKey(UInt32(key), UInt32(modifiers), id, GetApplicationEventTarget(), 0, &ref) == noErr else {
            throw Problem("Shortcut unavailable. Choose another combination in Settings.")
        }
    }

    func receive(pressed: Bool) {
        let fresh = pressed && !held
        held = pressed
        if fresh { action?() }
    }

    func disable() {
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
