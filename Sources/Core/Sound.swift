import Foundation

enum Cue: String, CaseIterable, Codable {
    case down = "Start", up = "Stop", processing = "Processing", complete = "Done", failed = "Error", cancel = "Cancel"
    var symbol: String {
        switch self {
        case .down: return "mic"
        case .up: return "stop"
        case .processing: return "ellipsis"
        case .complete: return "checkmark"
        case .failed: return "exclamationmark.triangle"
        case .cancel: return "xmark"
        }
    }

    var filename: String { rawValue + ".wav" }
}

enum SoundProfile: String, Codable, CaseIterable {
    case felt = "Felt", glass = "Glass", ceramic = "Ceramic"
    func file(_ cue: Cue) -> String { (self == .felt ? "" : rawValue + "-") + cue.filename }
}

struct SoundOptions: Codable, Equatable {
    var enabled = true
    var volume = 0.42
    var processing = true
    // Optional for settings saved before profiles were introduced.
    private(set) var selectedProfile: SoundProfile?
    var profile: SoundProfile {
        get { selectedProfile ?? .felt }
        set { selectedProfile = newValue }
    }
}

extension Settings {
    var sound: SoundOptions {
        get { sounds ?? SoundOptions() }
        set { sounds = newValue }
    }
}
