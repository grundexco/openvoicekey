import AppKit

@MainActor final class Feedback {
    private let directory: URL?
    private var bank = [Cue: NSSound]()
    private(set) var activeProfile: SoundProfile?

    // Full catalog validation belongs to the bundle self-test. Normal sessions
    // only prepare the six clips that the selected pack can actually play.
    var loaded: Bool { SoundProfile.allCases.allSatisfy { load($0).count == Cue.allCases.count } }

    private var pending: Task<Void, Never>?

    private let output: (Cue, NSSound) -> Bool

    init(directory: URL? = Bundle.main.resourceURL?.appendingPathComponent("Sounds"), output: @escaping (Cue, NSSound) -> Bool = { _, sound in sound.play() }) {
        self.output = output
        self.directory = directory
    }

    private func load(_ profile: SoundProfile) -> [Cue: NSSound] {
        var sounds = [Cue: NSSound]()
        for cue in Cue.allCases {
            if let url = directory?.appendingPathComponent(profile.file(cue)),
               let data = try? Data(contentsOf: url), let sound = NSSound(data: data), sound.duration > 0 {
                sounds[cue] = sound
            }
        }
        return sounds
    }

    func prepare(_ profile: SoundProfile) {
        guard profile != activeProfile else { return }
        silence()
        bank = load(profile)
        activeProfile = profile
    }

    func silence() {
        pending?.cancel()
        pending = nil
        for sound in bank.values where sound.isPlaying { sound.stop() }
    }

    func play(_ cue: Cue, _ options: SoundOptions) {
        pending?.cancel()
        pending = nil
        // Let a different cue finish its natural decay when taps are rapid.
        guard options.enabled, options.volume > 0 else { return }
        prepare(options.profile)
        guard let sound = bank[cue] else { return }
        sound.volume = Float(min(1, options.volume))
        if sound.isPlaying { sound.stop() }
        sound.currentTime = 0
        _ = output(cue, sound)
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
        guard options.enabled, options.volume > 0 else { return }
        prepare(options.profile)
        let remaining = max(0, (bank[.up]?.duration ?? 0.15) + 0.012 - elapsed)
        if remaining == 0 { play(cue, options); return }
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            self?.play(cue, options)
        }
    }
}
