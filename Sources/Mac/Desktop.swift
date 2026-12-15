import AppKit
import Carbon.HIToolbox
import ApplicationServices
import IOKit.hid

// Modifier taps need flagsChanged, since RegisterEventHotKey needs a non-modifier.
// We compare event counts on press and release without subscribing to keyDown.
struct ModifierTap {
    static let flags: [UInt16: (NSEvent.ModifierFlags, String)] = [
        54: (.command, "Right Command"), 55: (.command, "Left Command"),
        56: (.shift, "Left Shift"), 57: (.capsLock, "Caps Lock"), 58: (.option, "Left Option"),
        59: (.control, "Left Control"), 60: (.shift, "Right Shift"), 61: (.option, "Right Option"),
        62: (.control, "Right Control"), 63: (.function, "Fn / Globe")]
    private var down: (code: UInt16, count: UInt32, time: TimeInterval)?

    private var blocked = false
    var inGesture: Bool {
        guard let down else { return false }
        return (0...1.5).contains(ProcessInfo.processInfo.systemUptime - down.time)
    }

    static var activityCount: UInt32 {
        [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown].reduce(UInt32(0)) {
            $0 &+ CGEventSource.counterForEventType(.combinedSessionState, eventType: $1)
        }
    }

    mutating func receive(_ event: NSEvent) -> KeyChord? {
        receive(code: event.keyCode, flags: event.modifierFlags, count: Self.activityCount, time: event.timestamp)
    }

    mutating func receive(_ event: CGEvent) -> KeyChord? {
        let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        let flags = NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue))
        return receive(code: code, flags: flags, count: Self.activityCount, time: Double(event.timestamp) / 1e9)
    }

    mutating func receive(code: UInt16, flags: NSEvent.ModifierFlags, count: UInt32, time: TimeInterval) -> KeyChord? {
        let active = flags.intersection([.control, .shift, .option, .command, .function])
        if let prior = down, !(0...1.5).contains(time - prior.time) {
            down = nil
            blocked = !active.isEmpty
            return nil
        }
        if blocked {
            if active.isEmpty { blocked = false }
            return nil
        }
        guard let (flag, name) = Self.flags[code] else {
            down = nil
            blocked = !active.isEmpty
            return nil
        }
        let chord = KeyChord(code: UInt32(code), modifiers: 0, label: name)
        if code == 57 {
            down = nil
            blocked = !active.isEmpty
            return blocked ? nil : chord
        }
        if active.isEmpty {
            defer { down = nil }
            guard let prior = down, prior.code == code, prior.count == count,
                  (0...1.5).contains(time - prior.time) else { return nil }
            return chord
        }
        if active != flag || (down != nil && down?.code != code) {
            down = nil
            blocked = true
        } else if down == nil {
            // A repeated flagsChanged for the same held side must not disarm
            // the pending release, or reset the activity counter after typing.
            down = (code, count, time)
        }
        return nil
    }
}

enum HoldEdge { case began, ended, interrupted }

// A modifier is also used for typing. Arm only a deliberate solo hold, and
// never treat a quick tap, repeat or the release of a different key as Stop.
struct ModifierHold {
    private var count: UInt32?
    private var blocked = false
    private(set) var active = false
    var pending: Bool { count != nil && !active }
    var engaged: Bool { count != nil }

    mutating func flags(code: UInt16, target: UInt16, flags: NSEvent.ModifierFlags, count: UInt32) -> HoldEdge? {
        let pressed = flags.intersection([.control, .shift, .option, .command, .function])
        if pressed.isEmpty {
            let wasActive = active
            self = Self()
            return wasActive ? (code == target ? .ended : .interrupted) : nil
        }
        guard !blocked, code == target, let flag = ModifierTap.flags[target]?.0, pressed == flag else {
            return abort()
        }
        if self.count == nil { self.count = count }
        return nil
    }

    mutating func confirm(count: UInt32, keyDown: Bool) -> HoldEdge? {
        guard pending else { return nil }
        guard self.count == count, keyDown else { return abort() }
        active = true
        return .began
    }

    mutating func abort() -> HoldEdge? {
        let wasActive = active
        count = nil
        active = false
        blocked = true
        return wasActive ? .interrupted : nil
    }
}

enum ShortcutScope: String {
    case off = "Off", local = "This window only", global = "All apps"
}

// macOS associates the native prompt with the requesting process. The
// prompt is asynchronous, so offer the Settings link on a separate click.
enum InsertionAccess {
    static func begin(allowed: Bool, asked: Bool, request: (CFDictionary) -> Void, open: () -> Void) {
        guard !allowed else { return }
        if asked { open(); return }
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        request([key: true] as CFDictionary)
    }
}

// Ask only for listening, and only from an explicit user action. Existing
// Accessibility access can already allow a listen-only event tap.
enum InputMonitoring {
    static var allowed: Bool {
        AXIsProcessTrusted() || CGPreflightListenEventAccess() ||
            IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    static var denied: Bool {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeDenied
    }

    static func request() {
        _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    }

    // Offer a reference to the running app, never an exported copy in a
    // temporary SwiftUI drag directory that macOS might register separately.
    static func appItem() -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setString(Bundle.main.bundleURL.absoluteString, forType: .fileURL)
        return item
    }

    static func openSettings(open: (URL) -> Bool) -> Bool {
        for pane in ["com.apple.settings.PrivacySecurity.extension", "com.apple.preference.security"] {
            if let url = URL(string: "x-apple.systempreferences:" + pane + "?Privacy_ListenEvent"), open(url) {
                return true
            }
        }
        return false
    }

    // Do not open Settings over a new system prompt. A prior denial can
    // suppress that prompt, so take the user straight to the existing switch.
    static func begin(allowed: Bool, denied: Bool, request: () -> Void, open: () -> Void) {
        guard !allowed else { return }
        request()
        if denied { open() }
    }
}

struct ShortcutTrial {
    private(set) var taps = 0
    private(set) var external = 0
    var passed: Bool { external >= 2 }
    mutating func record(scope: ShortcutScope, outside: Bool) {
        guard scope != .off else { return }
        taps += 1
        if scope == .global && outside { external += 1 }
    }
}

final class Shortcut {
    static let labels = ["⌃ ⌥ Space", "⌃ ⇧ Space", "⌘ ⇧ Return", "⌃ ⌥ D"]
    private static let choices = [(kVK_Space, controlKey | optionKey), (kVK_Space, controlKey | shiftKey),
                           (kVK_Return, cmdKey | shiftKey), (kVK_ANSI_D, controlKey | optionKey)]
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var eventTap: CFMachPort?
    private var eventSource: CFRunLoopSource?
    private(set) var scope = ShortcutScope.off
    private var listeningFor: KeyChord?
    static let rightOption = KeyChord(code: UInt32(kVK_RightOption), modifiers: 0, label: "Right Option")
    static let optionSpace = KeyChord(code: UInt32(kVK_Space), modifiers: UInt32(optionKey), label: "⌥ Space")
    static let rightCommand = KeyChord(code: UInt32(kVK_RightCommand), modifiers: 0, label: "Right Command")
    static var allowed: Bool { InputMonitoring.allowed }
    private var tap = ModifierTap()
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var held = false
    private var generation: UInt32 = 0
    // A transient Escape key and the configured toggle may have the same
    // generation. Distinct signatures keep Carbon events routed separately.
    private let signature: OSType
    init(forCancellation: Bool = false) {
        signature = forCancellation ? 0x4F564B43 : 0x4F564B59
    }
    static let escape = KeyChord(code: UInt32(kVK_Escape), modifiers: 0, label: "Esc")

    // Only generated events may drive a synthetic take while a test window
    // has focus. Keep using AppKit's actual event dispatcher and local monitor.
    private static weak var fixtureEvent: NSEvent?
    @MainActor static func sendFixture(_ event: NSEvent) {
        precondition(fixtureEvent == nil)
        fixtureEvent = event
        defer { fixtureEvent = nil }
        NSApp.sendEvent(event)
    }

    func watchEscape(inAppOnly: Bool) {
        if !inAppOnly, (try? register(Self.escape)) != nil { return }
        // A conflicting system binding must not prevent local cancellation.
        // Self-tests also take this route and never register a global key.
        disable()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self, !inAppOnly || event === Self.fixtureEvent, event.keyCode == UInt16(kVK_Escape),
                  event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return event }
            if !event.isARepeat { self.receive(pressed: event.type == .keyDown) }
            return nil
        }
        if localMonitor != nil { scope = .local }
    }
    var action: (() -> Void)?
    var onHold: ((HoldEdge) -> Void)?
    var usesHold = false {
        didSet {
            if oldValue == usesHold { return }
            resetHold()
            held = false
            tap = ModifierTap()
        }
    }
    private var modifierHold = ModifierHold()
    private var gestureID: UInt32 = 0
    private var holdTimer: DispatchWorkItem?
    private var simulated = false

    private func emit(_ event: HoldEdge?) {
        guard let event else { return }
        if scope == .global {
            let registered = generation, gesture = gestureID
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == registered, self.gestureID == gesture, self.usesHold else { return }
                self.onHold?(event)
            }
        } else { onHold?(event) }
    }

    func discardGesture() {
        resetHold()
        tap = ModifierTap()
        held = false
    }

    private func resetHold() {
        gestureID &+= 1
        holdTimer?.cancel()
        holdTimer = nil
        let wasHolding = modifierHold.active || (held && listeningFor == nil)
        modifierHold = ModifierHold()
        if wasHolding { onHold?(.interrupted) }
    }

    private func modifier(_ code: UInt16, flags: NSEvent.ModifierFlags) {
        guard let choice = listeningFor else { return }
        let target = UInt16(choice.code)
        let pending = modifierHold.pending
        let edge = modifierHold.flags(code: code, target: target, flags: flags,
                                      count: simulated ? 0 : ModifierTap.activityCount)
        if !modifierHold.pending {
            holdTimer?.cancel()
            holdTimer = nil
        } else if !pending {
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.usesHold, self.modifierHold.pending else { return }
                let down = self.simulated || self.scope == .local ||
                    CGEventSource.keyState(.combinedSessionState, key: target)
                let event = self.modifierHold.confirm(count: self.simulated ? 0 : ModifierTap.activityCount, keyDown: down)
                self.emit(event)
            }
            holdTimer = work
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(180), execute: work)
        }
        emit(edge)
    }

    private func modifier(_ event: NSEvent) {
        if usesHold { modifier(event.keyCode, flags: event.modifierFlags) }
        else if simulated {
            // A generated tap must not sample unrelated physical input between
            // events. Mixed-key cancellation has explicit count fixtures.
            deliverModifier(tap.receive(code: event.keyCode, flags: event.modifierFlags,
                                        count: 0, time: event.timestamp))
        } else { deliverModifier(tap.receive(event)) }
    }

    // A missed release must never let a take run to the recording limit.
    func checkHold() {
        guard usesHold, !simulated, scope == .global, modifierHold.active, let choice = listeningFor else { return }
        if !connected || !CGEventSource.keyState(.combinedSessionState, key: UInt16(choice.code)) {
            let event = modifierHold.abort()
            emit(event)
        }
    }

    func interruptedLocalHold() {
        if usesHold && scope == .local { resetHold() }
    }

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

    // In-app modifier taps do not need Accessibility or Input Monitoring. Use
    // one delivery path at a time, even when the foreground application changes.
    var inGesture: Bool { usesHold ? (modifierHold.engaged || held) : tap.inGesture }

    var connected: Bool {
        guard scope == .global && listeningFor != nil else { return scope != .off }
        guard let port = eventTap else { return globalMonitor != nil && localMonitor != nil && AXIsProcessTrusted() }
        return CFMachPortIsValid(port) && CGEvent.tapIsEnabled(tap: port)
    }

    private func deliverModifier(_ key: KeyChord?) {
        guard let choice = listeningFor, key?.code == choice.code else { return }
        // Leave the system event callback before doing anything that can block,
        // such as asking a foreground app for its insertion point.
        if scope == .global {
            let registered = generation, gesture = gestureID
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == registered, self.gestureID == gesture else { return }
                self.action?()
            }
        } else {
            action?()
        }
    }

    private func watchModifiers(inAppOnly: Bool) throws {
        if !inAppOnly && Self.allowed {
            let mask = CGEventMask(1) << CGEventType.flagsChanged.rawValue
            let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                         options: .listenOnly, eventsOfInterest: mask,
                                         callback: { _, kind, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let owner = Unmanaged<Shortcut>.fromOpaque(context).takeUnretainedValue()
                if kind == .tapDisabledByTimeout || kind == .tapDisabledByUserInput {
                    owner.tap = ModifierTap()
                    let event = owner.modifierHold.abort()
                    owner.emit(event)
                    if let port = owner.eventTap { CGEvent.tapEnable(tap: port, enable: true) }
                } else if kind == .flagsChanged {
                    if owner.usesHold {
                        owner.modifier(UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode)),
                                       flags: NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue)))
                    } else {
                        owner.deliverModifier(owner.tap.receive(event))
                    }
                }
                return Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque())
            if let port, let source = CFMachPortCreateRunLoopSource(nil, port, 0) {
                eventTap = port
                eventSource = source
                CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
                CGEvent.tapEnable(tap: port, enable: true)
                if CGEvent.tapIsEnabled(tap: port) {
                    scope = .global
                    return
                }
                removeTap()
            }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            if !inAppOnly || event === Self.fixtureEvent { self?.modifier(event) }
            return event
        }
        guard localMonitor != nil else { throw Problem("Couldn’t listen for modifier taps. Try another shortcut.") }
        scope = .local
        // If an authorised session tap failed to attach, AppKit can still
        // observe modifier changes outside our app. Its global monitor never
        // delivers our own events, so keep the local half in this case.
        if !inAppOnly && AXIsProcessTrusted() {
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                guard let self else { return }
                self.modifier(event)
            }
            if globalMonitor != nil { scope = .global }
        }
    }

    private func removeTap() {
        if let source = eventSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port = eventTap { CFMachPortInvalidate(port) }
        eventSource = nil
        eventTap = nil
    }

    func register(_ choice: KeyChord?, inAppOnly: Bool = false) throws {
        disable()
        guard let choice, choice.valid else { throw Problem("Choose another shortcut.") }
        simulated = inAppOnly
        if choice.modifierOnly {
            listeningFor = choice
            try watchModifiers(inAppOnly: inAppOnly)
            return
        }
        guard !inAppOnly else { throw Problem("Test sessions do not register global keys.") }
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
        scope = .global
    }

    func receive(pressed: Bool) {
        guard pressed != held else { return }
        held = pressed
        if usesHold { emit(pressed ? .began : .ended) }
        else if pressed { action?() }
    }

    func disable() {
        resetHold()
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        globalMonitor = nil
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        removeTap()
        localMonitor = nil
        listeningFor = nil
        scope = .off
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

// Pin the destination when the user finishes speaking. A browser may need
// a few frames to expose its editor after an app switch. Retry only missing
// focus metadata in that process and window, never a rejected selection.
@MainActor final class StopDestination {
    enum Probe { case ready(InsertionTarget), pending, blocked }
    let pid: pid_t
    private var target: InsertionTarget?
    private var retries: Task<InsertionTarget?, Never>?

    init(pid: pid_t, front: @escaping () -> pid_t?, probe: @escaping () -> Probe) {
        self.pid = pid
        guard front() == pid else { return }
        switch probe() {
        case .ready(let value): target = value
        case .blocked: break
        case .pending:
            retries = Task { @MainActor in
                let limit = ContinuousClock.now.advanced(by: .milliseconds(550))
                for milliseconds in [20, 40, 65, 90, 120, 145] {
                    do { try await Task.sleep(for: .milliseconds(milliseconds)) } catch { return nil }
                    guard !Task.isCancelled, ContinuousClock.now < limit, front() == pid else { return nil }
                    switch probe() {
                    // A newly discovered selection was not pinned at Stop.
                    case .ready(let value): return value.replacesSelection ? nil : value
                    case .blocked: return nil
                    case .pending: continue
                    }
                }
                return nil
            }
        }
    }

    static func current(allowPaste: Bool, expectedPID: pid_t? = nil) -> StopDestination? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              expectedPID == nil || expectedPID == pid,
              pid != ProcessInfo.processInfo.processIdentifier, AXIsProcessTrusted() else { return nil }
        var window: AXUIElement?
        var field: AXUIElement?
        return StopDestination(pid: pid, front: { NSWorkspace.shared.frontmostApplication?.processIdentifier }) {
            Cursor.probe(pid: pid, window: &window, pinnedField: &field, allowPaste: allowPaste)
        }
    }

    func invalidate() {
        retries?.cancel()
        retries = nil
        target = nil
    }

    func resolve() async -> InsertionTarget? {
        if let pending = retries {
            let result = await pending.value
            guard retries != nil, !Task.isCancelled else { return nil }
            retries = nil
            target = result
        }
        return target
    }
}

// Target validation uses metadata only. The optional punctuation check below
// is a separate post-recognition step and never requests the whole field.
// Observe only metadata changes on an explicitly selected range. A range
// can return to the same coordinates after an edit or a selection change.
// Some editors do not publish notifications, so always recheck the range.
private final class SelectionWatch {
    private var observer: AXObserver?
    private(set) var changed = false

    private let range: CFRange
    init(pid: pid_t, field: AXUIElement, range: CFRange) {
        self.range = range
        var result: AXObserver?
        guard AXObserverCreate(pid, { _, source, event, context in
            guard let context else { return }
            let watch = Unmanaged<SelectionWatch>.fromOpaque(context).takeUnretainedValue()
            // WebKit delivers queued selection notifications even after
            // exposing the final range. Verify those, fail closed on edits.
            if (event as String) == kAXSelectedTextChangedNotification {
                var value: CFTypeRef?
                var now = CFRange()
                if AXUIElementCopyAttributeValue(source, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
                   let value, CFGetTypeID(value) == AXValueGetTypeID(),
                   AXValueGetValue(value as! AXValue, .cfRange, &now),
                   now.location == watch.range.location, now.length == watch.range.length { return }
            }
            watch.changed = true
        }, &result) == .success, let result else { return }
        observer = result
        let reference = Unmanaged.passUnretained(self).toOpaque()
        for event in [kAXSelectedTextChangedNotification, kAXValueChangedNotification] {
            AXObserverAddNotification(result, field, event as CFString, reference)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(result), .commonModes)
    }
    deinit {
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
    }
}

private struct Cursor {
    let pid: pid_t
    let window: AXUIElement?
    let element: AXUIElement
    let offset: CFIndex
    let length: CFIndex
    let count: Int?
    let writable: Bool

    // WebKit may accept an AXSelectedText assignment but leave the DOM and
    // input handlers untouched. Identify an embedded editor by capability,
    // not by the app name or any field contents.
    var isWebEditor: Bool {
        var attributes: CFArray?
        guard AXUIElementCopyAttributeNames(element, &attributes) == .success,
              let names = attributes as? [String] else { return false }
        return names.contains("AXDOMIdentifier") || names.contains("AXDOMClassList") ||
               names.contains("AXEditableAncestor") || names.contains("AXARIARole")
    }

    private static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
        return result
    }

    private static func element(_ node: AXUIElement, _ key: String) -> AXUIElement? {
        guard let value = attribute(node, key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    // Refuse protected, unfocused or non-editable destinations. Read only
    // the title on an opted-in local take and discard it after filtering.
    @MainActor static func titleForSpelling() -> String? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              pid != ProcessInfo.processInfo.processIdentifier else { return nil }
        var window: AXUIElement?, field: AXUIElement?
        var rejected = false
        guard let cursor = read(pid: pid, window: &window, pinnedField: &field, rejected: &rejected),
              let window, let title = attribute(window, kAXTitleAttribute) as? String, cursor.matches() else { return nil }
        return title
    }

    @MainActor static func probe(pid: pid_t, window: inout AXUIElement?, pinnedField: inout AXUIElement?, allowPaste: Bool) -> StopDestination.Probe {
        var rejected = false
        guard let cursor = read(pid: pid, window: &window, pinnedField: &pinnedField, rejected: &rejected) else {
            return rejected ? .blocked : .pending
        }
        guard cursor.writable || allowPaste else { return .blocked }
        return .ready(InsertionTarget.make(cursor, allowPaste: allowPaste))
    }

    @MainActor private static func read(pid: pid_t, window: inout AXUIElement?, pinnedField: inout AXUIElement?, rejected: inout Bool) -> Self? {
        rejected = true
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        guard let focusedWindow = element(app, kAXFocusedWindowAttribute) else { return nil }
        if let prior = window {
            guard CFEqual(prior, focusedWindow) else { return nil }
        } else { window = focusedWindow }
        rejected = false
        guard let field = element(app, kAXFocusedUIElementAttribute) else { return nil }
        AXUIElementSetMessagingTimeout(field, 0.15)
        var owner: pid_t = 0
        guard AXUIElementGetPid(field, &owner) == .success, owner == pid,
              let role = attribute(field, kAXRoleAttribute) as? String else { return nil }
        let subrole = attribute(field, kAXSubroleAttribute) as? String
        let editable = attribute(field, "AXEditable") as? Bool
        rejected = true
        guard attribute(field, "AXProtectedContent") as? Bool != true,
              attribute(field, kAXEnabledAttribute) as? Bool != false,
              subrole?.localizedCaseInsensitiveContains("secure") != true else { return nil }
        if role == "AXGroup" || role == "AXWindow" || (role == "AXWebArea" && editable != true) {
            rejected = false
            return nil
        }
        // A browser may expose a field before its caret. Never let the
        // retry for that caret land on a second field in the same window.
        if let previous = pinnedField, !CFEqual(previous, field) { return nil }
        pinnedField = field
        guard let range = attribute(field, kAXSelectedTextRangeAttribute),
              CFGetTypeID(range) == AXValueGetTypeID() else {
            rejected = ![kAXTextAreaRole, kAXTextFieldRole, "AXSearchField"].contains(role)
            return nil
        }
        var selection = CFRange()
        guard AXValueGetValue(range as! AXValue, .cfRange, &selection),
              InsertionTarget.accepts(role: role, subrole: subrole, protected: false, disabled: false,
                                      editable: editable, selection: selection) else { return nil }
        var writable = DarwinBoolean(false)
        let direct = AXUIElementIsAttributeSettable(field, kAXSelectedTextAttribute as CFString, &writable) == .success && writable.boolValue
        // Never replace simultaneous selections or an unverifiable native
        // read-only selection. No selected text, AXValue or clipboard read.
        var count: Int?
        if let list = attribute(field, kAXSelectedTextRangesAttribute) {
            guard let ranges = list as? [AnyObject], ranges.count <= 1 else { return nil }
            if !ranges.isEmpty || selection.length > 0 {
                guard ranges.count == 1, CFGetTypeID(ranges[0]) == AXValueGetTypeID() else { return nil }
                var single = CFRange()
                guard AXValueGetValue(ranges[0] as! AXValue, .cfRange, &single),
                      single.location == selection.location, single.length == selection.length else { return nil }
            }
        }
        if selection.length > 0 {
            count = (attribute(field, kAXNumberOfCharactersAttribute) as? NSNumber)?.intValue
            if let count, selection.location + selection.length > count { return nil }
        }
        let cursor = Self(pid: pid, window: window, element: field, offset: selection.location,
                          length: selection.length, count: count, writable: direct)
        if cursor.length > 0 && !direct && editable != true && !cursor.isWebEditor { return nil }
        return cursor
    }

    @MainActor func nearbyBoundary() -> WritingBoundary? {
        // Never fall back to AXValue, selected text, copying or screenshots.
        guard matches(), let count = Self.attribute(element, kAXNumberOfCharactersAttribute) as? NSNumber,
              offset <= count.intValue else { return nil }
        func snippet(_ location: Int, _ length: Int) -> String? {
            if length == 0 { return "" }
            var range = CFRange(location: location, length: length)
            var value: CFTypeRef?
            guard let parameter = AXValueCreate(.cfRange, &range),
                  AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString,
                                                            parameter, &value) == .success,
                  let text = value as? String, text.utf16.count == length, !text.contains("�") else { return nil }
            return text
        }
        let length = min(3, offset)
        guard let left = snippet(offset - length, length),
              let right = snippet(offset, offset == count.intValue ? 0 : 1) else { return nil }
        return WritingBoundary.classify(left: left, right: right)
    }

    @MainActor func matches() -> Bool {
        var expected = window
        var rejected = false
        var pinned: AXUIElement? = element
        guard let now = Self.read(pid: pid, window: &expected, pinnedField: &pinned, rejected: &rejected),
              CFEqual(now.element, element), now.offset == offset, now.length == length, now.count == count,
              !writable || now.writable else { return false }
        return NSWorkspace.shared.frontmostApplication?.processIdentifier == pid && !IsSecureEventInputEnabled()
    }
}

// Correlate only the immediately preceding take, without retaining a draft,
// a transcript or a reader closure. AX offsets count UTF-16 code units.
struct TextPosition: Equatable {
    let pid: pid_t
    let window: CFTypeRef
    let field: CFTypeRef
    let offset: Int
    var length: Int = 0

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.pid == rhs.pid && lhs.offset == rhs.offset && lhs.length == rhs.length &&
            CFEqual(lhs.window, rhs.window) && CFEqual(lhs.field, rhs.field)
    }

    func after(_ text: String) -> TextPosition? {
        let (end, overflow) = offset.addingReportingOverflow(text.utf16.count)
        guard !overflow, offset >= 0 else { return nil }
        return Self(pid: pid, window: window, field: field, offset: end)
    }
}

struct LastInsertion {
    let next: TextPosition
    let boundary: WritingBoundary
    let expires: ContinuousClock.Instant
    init?(point: TextPosition?, payload: String, now: ContinuousClock.Instant = .now) {
        guard let next = point?.after(payload), let boundary = WritingBoundary.classify(left: payload) else { return nil }
        self.next = next
        self.boundary = boundary
        expires = now.advanced(by: .seconds(90))
    }
    func context(at point: TextPosition?, now: ContinuousClock.Instant = .now) -> WritingBoundary? {
        now < expires && next == point ? boundary : nil
    }
}

@MainActor struct InsertionTarget {
    enum Outcome { case inserted, pasteSent, blocked }
    var matches: () -> Bool
    var direct: (String) -> AXError
    var paste: () -> Bool
    var isWebEditor = false
    var position: TextPosition?
    var nearby: (() -> WritingBoundary?)?

    var replacesSelection: Bool { (position?.length ?? 0) > 0 }

    func formatted(_ text: String, settings: Settings, previous: LastInsertion?) -> String {
        guard settings.cleanup == .light, !settings.prompt.wantsEditing, settings.output.inserts,
              let position, !replacesSelection, matches() else { return text }
        let prior = previous?.context(at: position)
        let boundary = settings.useNearbyText ? (nearby?() ?? prior) : prior
        let fragment = NaturalText.insertionFragment(text)
        return boundary?.joining(fragment, dictionary: settings.lexicon) ?? fragment
    }

    static func accepts(role: String, subrole: String?, protected: Bool, disabled: Bool,
                        editable: Bool?, selection: CFRange) -> Bool {
        guard !protected, !disabled, editable != false, selection.location >= 0, selection.length >= 0,
              selection.location < Int.max, selection.length <= Int.max - selection.location,
              subrole != kAXSecureTextFieldSubrole, subrole?.localizedCaseInsensitiveContains("secure") != true else { return false }
        return [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole, "AXSearchField"].contains(role) ||
            (role == "AXWebArea" && editable == true)
    }

    static func current(allowPaste: Bool = true, expectedPID: pid_t? = nil) -> Self? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              expectedPID == nil || expectedPID == pid,
              pid != ProcessInfo.processInfo.processIdentifier else { return nil }
        var window: AXUIElement?
        var field: AXUIElement?
        guard case .ready(let target) = Cursor.probe(pid: pid, window: &window, pinnedField: &field, allowPaste: allowPaste) else { return nil }
        return target
    }

    fileprivate static func make(_ cursor: Cursor, allowPaste: Bool) -> Self {
        let watch = cursor.length > 0 ? SelectionWatch(pid: cursor.pid, field: cursor.element,
                range: CFRange(location: cursor.offset, length: cursor.length)) : nil
        return Self(matches: { watch?.changed != true && cursor.matches() && watch?.changed != true }, direct: { text in
            guard cursor.writable else { return .attributeUnsupported }
            return AXUIElementSetAttributeValue(cursor.element, kAXSelectedTextAttribute as CFString, text as CFString)
        }, paste: {
            guard !IsSecureEventInputEnabled(), CGPreflightPostEventAccess(),
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == cursor.pid,
                  let source = CGEventSource(stateID: .privateState),
                  let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else { return false }
            down.flags = .maskCommand
            up.flags = .maskCommand
            down.postToPid(cursor.pid)
            up.postToPid(cursor.pid)
            return true
        }, isWebEditor: allowPaste && cursor.isWebEditor,
            position: cursor.window.map { TextPosition(pid: cursor.pid, window: $0, field: cursor.element, offset: cursor.offset, length: cursor.length) },
            nearby: { cursor.nearbyBoundary() })
    }

    func insert(_ text: String, fallback: Bool, board: NSPasteboard, copiedAt: Int? = nil) -> Outcome {
        route(text, fallback: fallback, copiedAt: copiedAt, generation: { board.changeCount }) {
            guard let temporary = TemporaryPaste(board, text: text) else { return .blocked }
            guard matches(), temporary.current, paste() else {
                temporary.restore()
                return .blocked
            }
            temporary.restoreAfterPaste()
            return .pasteSent
        }
    }

    // A transport boundary keeps the write policy deterministic with private
    // or in-memory clipboard fixtures, without posting any global events.
    func route(_ text: String, fallback: Bool, copiedAt: Int?, generation: () -> Int,
               temporaryPaste: () -> Outcome) -> Outcome {
        guard !text.isEmpty, matches() else { return .blocked }
        // With a persistent copy or web editor, use the app’s own paste
        // handler first. Never try a second write after sending a command.
        let pasteFirst = fallback && (copiedAt != nil || isWebEditor)
        if !pasteFirst {
            switch direct(text) {
            case .success: return .inserted
            case .attributeUnsupported, .notImplemented: break
            default: return .blocked // A timeout can mean the write happened.
            }
        }
        guard fallback, matches() else { return .blocked }
        if let copiedAt {
            guard generation() == copiedAt else { return .blocked }
            return paste() ? .pasteSent : .blocked
        }
        return temporaryPaste()
    }
}

// Short-lived in-memory backup, never persisted. Refuse concealed, promised,
// oversized or unreadable clipboards instead of destroying their contents.
@MainActor final class TemporaryPaste {
    private static var active: TemporaryPaste?
    private let board: NSPasteboard
    private var previous = [NSPasteboardItem]()
    private var change = -1
    static func owns(_ saved: Int, _ current: Int) -> Bool { saved >= 0 && saved == current }
    static func allowed(_ name: String) -> Bool {
        let type = name.lowercased()
        return !["concealed", "transient", "promis", "password", "file-url", "autogenerated"].contains(where: type.contains)
    }
    var current: Bool { Self.owns(change, board.changeCount) }

    init?(_ board: NSPasteboard, text: String) {
        guard Self.active == nil else { return nil }
        self.board = board
        let original = board.changeCount
        var remaining = 4 * 1024 * 1024
        #if compiler(>=6.1)
        if #available(macOS 15.4, *), board.accessBehavior == .alwaysDeny { return nil }
        #endif
        guard let items = board.pasteboardItems, items.count <= 16,
              !items.isEmpty || board.types?.isEmpty == true else { return nil }
        for item in items {
            let saved = NSPasteboardItem()
            guard !item.types.isEmpty, item.types.allSatisfy({ type in
                Self.allowed(type.rawValue)
            }) else { return nil }
            for type in item.types {
                guard let data = item.data(forType: type), data.count <= remaining, saved.setData(data, forType: type) else { return nil }
                remaining -= data.count
            }
            previous.append(saved)
        }
        let item = NSPasteboardItem()
        guard item.setString(text, forType: .string),
              item.setData(Data(), forType: .init("org.nspasteboard.TransientType")),
              board.changeCount == original else { return nil }
        change = board.prepareForNewContents(with: .currentHostOnly)
        guard board.writeObjects([item]) else { restore(); return nil }
        change = board.changeCount
    }

    func restoreAfterPaste() {
        Self.active = self
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            restore()
        }
    }

    static func finish() { active?.restore() }

    func restore() {
        defer {
            previous.removeAll()
            change = -1
            if Self.active === self { Self.active = nil }
        }
        guard current else { return }
        board.prepareForNewContents(with: .currentHostOnly)
        if !previous.isEmpty { _ = board.writeObjects(previous) }
    }
}


extension InsertionTarget {
    @MainActor static func spellingHints(settings: Settings, testing: Bool) -> [String] {
        guard !testing else { return [] }
        return Spelling.context(settings: settings, secure: IsSecureEventInputEnabled(), title: Cursor.titleForSpelling)
    }
}
