import AppKit
import AVFoundation
import Foundation

@main struct DesktopTests {
    @MainActor static func main() async throws {
        // Exercise the production sounds and scheduler without sending audio to speakers.
        var played = [Cue]()
        let feedback = Feedback { cue, sound in
            precondition(sound.duration > 0 && sound.duration < 0.4)
            precondition(abs(sound.volume - 0.42) < 0.01)
            played.append(cue)
            return false
        }
        let options = SoundOptions()
        for cue in Cue.allCases { feedback.play(cue, options) }
        precondition(played == Cue.allCases)
        played.removeAll()
        feedback.play(.down, SoundOptions(enabled: false))
        feedback.play(.down, SoundOptions(volume: 0))
        feedback.afterStop(options)
        feedback.finish(.complete, options, elapsed: 0.01)
        precondition(played == [.up])
        try await Task.sleep(for: .milliseconds(800))
        precondition(played == [.up, .complete])
        feedback.afterStop(options)
        try await Task.sleep(for: .milliseconds(800))
        feedback.finish(.failed, options, elapsed: 0.8)
        precondition(played == [.up, .complete, .up, .processing, .failed])
        feedback.afterStop(options)
        feedback.play(.cancel, options)
        try await Task.sleep(for: .milliseconds(800))
        precondition(played == [.up, .complete, .up, .processing, .failed, .up, .cancel])
        print("PASS · six decoded sounds, mute, release timing, delayed processing and cancellation")
        let bare = Shortcut.capture(code: 0, flags: [], characters: "a")!
        precondition(bare.modifiers == 0 && bare.label == "A")
        let chord = Shortcut.capture(code: 2, flags: [.option, .control], characters: "d")!
        var settings = Settings()
        settings.shortcut = 3
        precondition(Shortcut.chord(for: settings) == chord)
        settings.customShortcut = bare
        settings.useCustomShortcut = true
        precondition(Shortcut.chord(for: settings) == bare)
        precondition(Shortcut.capture(code: 54, flags: [.command], characters: nil) == nil)
        precondition(Shortcut.capture(code: 122, flags: [.function], characters: nil)?.label == "F1")
        precondition(Shortcut.capture(code: 49, flags: [.shift], characters: " ")?.label == "⇧ Space")
        precondition(Shortcut.capture(code: 0, flags: [.function], characters: "a") == nil)
        var taps = ModifierTap()
        precondition(taps.receive(code: 61, flags: .option, count: 3, time: 0) == nil)
        precondition(taps.receive(code: 61, flags: [], count: 3, time: 0.1)?.label == "Right Option")
        precondition(taps.receive(code: 61, flags: .option, count: 3, time: 1) == nil)
        precondition(taps.receive(code: 61, flags: [], count: 4, time: 1.1) == nil)
        precondition(taps.receive(code: 63, flags: .function, count: 4, time: 2) == nil)
        precondition(taps.receive(code: 63, flags: [], count: 4, time: 2.9)?.label == "Fn / Globe")
        precondition(taps.receive(code: 58, flags: .option, count: 4, time: 3) == nil)
        precondition(taps.receive(code: 56, flags: [.shift, .option], count: 4, time: 3.1) == nil)
        precondition(taps.receive(code: 58, flags: .shift, count: 4, time: 3.2) == nil)
        precondition(taps.receive(code: 56, flags: [], count: 4, time: 3.3) == nil)
        precondition(taps.receive(code: 61, flags: .option, count: 6, time: 4) == nil)
        precondition(taps.receive(code: 61, flags: [], count: 6, time: 6) == nil)
        precondition(Shortcut.rightOption.code == 61 && Shortcut.rightOption.modifierOnly)
        let shortcut = Shortcut()
        var toggles = 0
        shortcut.action = { toggles += 1 }
        for _ in 0..<100 {
            shortcut.receive(pressed: true)
            shortcut.receive(pressed: true)
            shortcut.receive(pressed: false)
        }
        precondition(toggles == 100)
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let audio = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000)!
        audio.frameLength = audio.frameCapacity
        let channel = audio.floatChannelData![0]
        channel.initialize(repeating: 0, count: 48000)
        let silent = CaptureBuffer(rate: 48000)
        silent.append(audio)
        precondition((try? silent.finish()) == nil)
        for i in 0..<48000 { channel[i] = sin(Float(i) * 0.03) * 0.2 }
        let voice = CaptureBuffer(rate: 48000)
        voice.append(audio)
        precondition(voice.meter().0 == 1)
        let signal = try voice.finish()
        precondition(abs(signal.count - 16000) < 32 && signal.contains { $0 > 0.1 })
        precondition(voice.meter().0 == 0)
        print("PASS · simulated key repeat, silent input rejection and 48 kHz conversion")
    }
}
