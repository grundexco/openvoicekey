import AVFoundation
import Foundation

@main struct DesktopTests {
    @MainActor static func main() throws {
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
