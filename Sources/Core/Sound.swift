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
    case glass = "Glass", ceramic = "Ceramic"

    init(from decoder: Decoder) throws {
        let data = try decoder.singleValueContainer()
        let value = try data.decode(String.self)
        // Keep the rest of the profile intact when upgrading a retired sound.
        if value == "Felt" { self = .glass; return }
        guard let profile = Self(rawValue: value) else {
            throw DecodingError.dataCorruptedError(in: data, debugDescription: "Unknown sound profile")
        }
        self = profile
    }

    func file(_ cue: Cue) -> String { rawValue + "-" + cue.filename }
}

struct SoundOptions: Codable, Equatable {
    var enabled = true
    var volume = 0.42
    var processing = true
    // Optional for settings saved before profiles were introduced.
    private(set) var selectedProfile: SoundProfile?
    var profile: SoundProfile {
        get { selectedProfile ?? .glass }
        set { selectedProfile = newValue }
    }
}

extension Settings {
    var sound: SoundOptions {
        get { sounds ?? SoundOptions() }
        set { sounds = newValue }
    }
}
