import Foundation

enum Activation: String, CaseIterable {
    case toggle = "Toggle", hold = "Hold"
}

enum SetupStep: Int, CaseIterable {
    case microphone, model, output, hotkey, test
    var title: String {
        switch self {
        case .microphone: return "Choose your microphone"
        case .model: return "Choose a speech model"
        case .output: return "Where should your words go?"
        case .hotkey: return "Choose your hotkey"
        case .test: return "Try your hotkey"
        }
    }

    static func launch(settings: Settings, version: String, microphone: Bool, model: Bool,
                       insertion: Bool, global: Bool) -> SetupStep? {
        guard microphone else { return .microphone }
        if settings.setupCompleted != true { return .microphone }
        guard model else { return .model }
        if settings.output.inserts && !insertion { return .output }
        if (settings.output.inserts || settings.shortcutEnabled) && !global { return .hotkey }
        return settings.setupVersion == version ? nil : .test
    }
}

// Stable IDs allow an external microphone to move USB ports or reconnect.
// Keep names out of settings and support summaries.
struct InputDevice: Equatable, Identifiable {
    let id: String
    let name: String
}

struct InputDevices: Equatable {
    var devices: [InputDevice] = []
    var defaultID: String?
    func contains(_ uid: String?) -> Bool {
        guard let id = uid ?? defaultID else { return false }
        return devices.contains { $0.id == id }
    }
    func label(_ uid: String?) -> String {
        let name = devices.first { $0.id == (uid ?? defaultID) }?.name
        if uid != nil { return name ?? "Unavailable microphone" }
        return name.map { "System default · " + $0 } ?? "System default"
    }
}
