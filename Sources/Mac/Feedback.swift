import AppKit

@MainActor final class Feedback {
    private var bank = [Cue: NSSound]()
    private var playing: NSSound?
    private var pending: Task<Void, Never>?

    private let output: (Cue, NSSound) -> Bool

    init(output: @escaping (Cue, NSSound) -> Bool = { _, sound in sound.play() }) {
        self.output = output
        for cue in Cue.allCases {
            bank[cue] = NSSound(data: PCM.wave(cue.samples))
        }
    }

    func silence() {
        pending?.cancel()
        pending = nil
        playing?.stop()
        playing = nil
    }

    func play(_ cue: Cue, _ options: SoundOptions) {
        silence()
        guard options.enabled, options.volume > 0, let sound = bank[cue] else { return }
        sound.volume = Float(min(1, options.volume))
        sound.currentTime = 0
        if output(cue, sound) { playing = sound }
    }

    func afterStop(_ options: SoundOptions) {
        play(.up, options)
        guard options.enabled, options.volume > 0, options.processing else { return }
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
            self?.play(.processing, options)
        }
    }

    // Fast local runs should still let the release sound finish.
    func finish(_ cue: Cue, _ options: SoundOptions, elapsed: TimeInterval) {
        pending?.cancel()
        guard options.enabled else { return }
        let remaining = max(0, 0.112 - elapsed)
        if remaining == 0 { play(cue, options); return }
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            self?.play(cue, options)
        }
    }
}
