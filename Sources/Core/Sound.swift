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

struct SoundOptions: Codable, Equatable {
    var enabled = true
    var volume = 0.42
    var processing = true
}

extension Settings {
    var sound: SoundOptions {
        get { sounds ?? SoundOptions() }
        set { sounds = newValue }
    }
}
