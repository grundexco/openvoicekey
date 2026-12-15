import Foundation

/// Fixed sample rate after conversion. Keep a little context only when
/// speech runs continuously through the preferred window boundary.
struct AudioWindows {
    struct Block {
        let samples: [Float]
        let overlap: Bool
    }
    private(set) var pending: [Float] = []
    private(set) var total = 0
    private var overlap = false
    static let localSeconds = 24
    static let tail = PCM.rate
    mutating func add(_ frames: [Float]) {
        total += frames.count
        pending.append(contentsOf: frames)
    }

    mutating func next(final: Bool, seconds: Int = localSeconds) -> Block? {
        let end = seconds * PCM.rate
        guard !pending.isEmpty else { return nil }
        let prior = overlap
        // A long pause separates independent utterances. Keeping their decoder
        // contexts together can carry a negation across unrelated sentences.
        // Use this only for local recognition, never to multiply paid requests.
        // Split the silence and account for all samples without trimming speech.
        let step = PCM.rate / 50
        if seconds == Self.localSeconds && pending.count >= 3*PCM.rate {
            var heard = false
            var silence = 0
            for i in stride(from:0, through:min(end,pending.count)-step, by:step) {
                var power: Float = 0
                for x in pending[i..<(i+step)] { power += x*x }
                if prior && i < Self.tail { continue }
                if power >= 0.00000036 * Float(step) {
                    heard = true
                    silence = 0
                } else if heard {
                    silence += 1
                    if silence >= 100 {
                        let cut = i+step-PCM.rate
                        if final && pending.count <= end && !pending[(i+step)...].contains(where:{ abs($0) > 0.0006 }) { break }
                        let part = Block(samples:Array(pending.prefix(cut)), overlap:prior)
                        pending.removeFirst(cut)
                        overlap = false
                        return part
                    }
                }
            }
        }
        guard final || pending.count >= end else { return nil }
        if final && pending.count <= end {
            let samples = pending
            pending = []
            overlap = false
            // Do not transcribe the previous window's overlap again.
            if prior && samples.count <= Self.tail { return nil }
            return Block(samples: samples, overlap: prior)
        }
        // Choose the middle of a quiet 160 ms interval in the last 6 s.
        var quiet = 0
        var cut = end
        overlap = true
        for i in stride(from: end-step, through: max(0, end-6*PCM.rate), by: -step) {
            var energy: Float = 0
            for x in pending[i..<(i+step)] { energy += x*x }
            quiet = energy < 0.00000036 * Float(step) ? quiet+1 : 0
            if quiet >= 8 { cut = i+4*step; overlap = false; break }
        }
        let result = Block(samples: Array(pending.prefix(cut)), overlap: prior)
        pending.removeFirst(cut - (overlap ? Self.tail : 0))
        return result
    }

    /// Scale quiet, varying signals only. Never turn a stationary noise floor
    /// into speech. No system input gain or other application's route changes.
    static func prepared(_ input: [Float]) -> [Float]? {
        guard input.count >= PCM.rate/5, input.allSatisfy(\.isFinite) else { return nil }
        // Low-frequency rumble or DC offset can dominate a distant voice.
        // Leave clean audio untouched. Compare first-difference energy to
        // signal energy on the fixed 16 kHz stream before filtering.
        var energy: Float = 0, delta: Float = 0, previous = input[0]
        for x in input {
            let dx = x - previous
            delta += dx*dx
            energy += x*x
            previous = x
        }
        guard delta > 0 else { return nil }
        var samples = input
        if delta < 0.013 * energy {
            // Two cascaded one-pole high-pass filters at approximately 75 Hz.
            var last = input[0], first: Float = 0, second: Float = 0
            for i in samples.indices {
                let y = 0.9714 * (first + input[i] - last)
                second = 0.9714 * (second + y - first)
                samples[i] = max(-1, min(1,second))
                last = input[i]
                first = y
            }
        }
        var peak: Float = 0, low: Float = .greatestFiniteMagnitude, high: Float = 0
        var loud = 0
        let step = PCM.rate / 50
        for i in stride(from: 0, through: samples.count-step, by: step) {
            var sum: Float = 0
            for x in samples[i..<(i+step)] {
                peak = max(peak, abs(x))
                sum += x*x
            }
            high = max(high, sum)
            low = min(low, sum)
            if sum > 0.00000001 * Float(step) { loud += 1 }
        }
        guard loud >= 3, peak >= 0.00045, high > 0.00000002 * Float(step) else { return nil }
        guard high > low * 2.25 || (peak > 0.02 && high > low * 1.45) else { return nil }
        if peak >= 0.04 { return samples }
        let gain = min(16, 0.08 / peak)
        return samples.map { max(-1, min(1, $0 * gain)) }
    }
}
