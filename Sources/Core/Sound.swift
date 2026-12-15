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
}

enum SoundProfile: String, Codable, CaseIterable {
    case luma = "Luma", undertow = "Undertow", kite = "Kite", honey = "Honey"
    case viola = "Viola", vesper = "Vesper", aurora = "Aurora", parallax = "Parallax"
    case prism = "Prism", arc = "Arc", daybreak = "Daybreak"
    case glass = "Glass", ceramic = "Ceramic"

    static let standard: Self = .luma
    var classic: Bool { self == .glass || self == .ceramic }

    func file(_ cue: Cue) -> String {
        rawValue + "-" + cue.rawValue + (classic ? ".wav" : ".flac")
    }
}

struct SoundOptions: Equatable {
    var enabled = true
    var volume = 0.42
    var processing = true
    var profile = SoundProfile.standard
}

extension SoundOptions: Codable {
    // Earlier apps reject unfamiliar selectedProfile values and can't then
    // open settings. Give newer choices a separate optional key for rollback.
    private enum Keys: String, CodingKey { case enabled, volume, processing, selectedProfile, pack }

    init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: Keys.self)
        enabled = try data.decode(Bool.self, forKey: .enabled)
        volume = try data.decode(Double.self, forKey: .volume)
        processing = try data.decode(Bool.self, forKey: .processing)
        if let pack = try data.decodeIfPresent(String.self, forKey: .pack) {
            profile = SoundProfile(rawValue: pack) ?? .standard
        } else if let earlier = try data.decodeIfPresent(String.self, forKey: .selectedProfile), earlier != "Felt" {
            profile = try data.decode(SoundProfile.self, forKey: .selectedProfile)
        }
    }

    func encode(to encoder: Encoder) throws {
        var data = encoder.container(keyedBy: Keys.self)
        try data.encode(enabled, forKey: .enabled)
        try data.encode(volume, forKey: .volume)
        try data.encode(processing, forKey: .processing)
        try data.encode(profile, forKey: profile.classic ? .selectedProfile : .pack)
    }
}

extension Settings {
    var sound: SoundOptions {
        get { sounds ?? SoundOptions() }
        set { sounds = newValue }
    }
}
