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

    // Frequency, gain and delay for each contact. A moving stem, a damped
    // switch housing and a brief spring resonance give each cue its own feel.
    private var contacts: [(Double, Double, Double)] {
        switch self {
        case .down: return [(570, 0.50, 0), (183, 1, 0.010)]
        case .up: return [(284, 0.65, 0), (510, 0.85, 0.014)]
        case .processing: return [(580, 0.30, 0), (680, 0.26, 0.065)]
        case .complete: return [(490, 0.52, 0), (735, 0.60, 0.059)]
        case .failed: return [(254, 0.90, 0), (166, 0.90, 0.109)]
        case .cancel: return [(207, 0.55, 0)]
        }
    }

    var samples: [Float] {
        let layers = contacts
        var seed: UInt32 = 1977
        let tail = self == .complete ? 0.165 : 0.090
        var result = [Float](repeating: 0, count: Int((layers.last!.2 + tail) * Double(PCM.rate)))
        for (hz, gain, delay) in layers {
            var previous = 0.0
            let start = Int(delay * Double(PCM.rate))
            for i in start..<result.count {
                let t = Double(i - start) / Double(PCM.rate)
                seed = seed &* 1664525 &+ 1013904223
                let noise = Double(seed) / Double(UInt32.max) * 2 - 1
                let snap = (noise - previous) * exp(-t * 760) * 0.25 + noise * exp(-t * 235) * 0.14
                previous = noise
                let phase = 2 * Double.pi * hz * t
                let body = sin(phase + 0.23 * (1 - exp(-450 * t))) * exp(-t * 84) * 0.60
                let shell = (sin(phase * 2.37) * 0.29 + sin(phase * 4.79) * 0.17) * exp(-t * 195)
                let spring = sin(phase * 1.001) * exp(-t * 34) * (self == .complete ? 0.40 : 0.07)
                let attack = min(1, t * 4500)
                let fade = min(1, Double(result.count - i - 1) / 70)
                result[i] += Float((body + shell + snap + spring) * gain * attack * fade * 0.72)
            }
        }
        return result.map { min(0.95, max(-0.95, $0)) }
    }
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
