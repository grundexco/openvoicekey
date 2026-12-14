import AVFoundation
import Foundation

// The tap only copies a bounded mono stream. Conversion and inference run after stop.
final class CaptureBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var samples = [Float]()
    private var power: Float = 0
    private let limit: Int
    let rate: Double

    init(rate: Double) {
        self.rate = rate
        limit = Int(rate * Double(PCM.maxSeconds))
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard let channel = buffer.floatChannelData?[0], buffer.format.sampleRate == rate else { return }
        lock.lock()
        defer { lock.unlock() }
        let count = min(Int(buffer.frameLength), limit - samples.count)
        guard count > 0 else { return }
        var sum: Float = 0
        for i in 0..<count {
            let value = channel[i * buffer.stride]
            samples.append(value)
            sum += value * value
        }
        power = sqrt(sum / Float(count))
    }

    func meter() -> (Double, Double) {
        lock.lock()
        defer { lock.unlock() }
        return (Double(samples.count) / rate, min(1, Double(power) * 10))
    }

    func finish() throws -> [Float] {
        lock.lock()
        let input = samples
        samples = []
        lock.unlock()
        guard input.count >= Int(rate * 0.20), input.contains(where: { abs($0) > 0.002 }) else {
            throw Problem("No speech detected. Check your input device and try again.")
        }
        if rate == Double(PCM.rate) { return input }
        guard let source = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let destination = AVAudioFormat(standardFormatWithSampleRate: Double(PCM.rate), channels: 1),
              let converter = AVAudioConverter(from: source, to: destination),
              let raw = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(input.count)),
              let out = AVAudioPCMBuffer(pcmFormat: destination,
                                         frameCapacity: AVAudioFrameCount(ceil(Double(input.count) * destination.sampleRate / rate)) + 16)
        else { throw Problem("Couldn’t convert the microphone format.") }
        raw.frameLength = raw.frameCapacity
        raw.floatChannelData![0].update(from: input, count: input.count)
        var error: NSError?
        var sent = false
        let status = converter.convert(to: out, error: &error) { _, flag in
            if sent { flag.pointee = .endOfStream; return nil }
            sent = true
            flag.pointee = .haveData
            return raw
        }
        guard status != .error, out.frameLength > 0, let data = out.floatChannelData?[0] else {
            throw Problem("Audio conversion failed. Try your built-in microphone.")
        }
        return Array(UnsafeBufferPointer(start: data, count: Int(out.frameLength)))
    }
}

@MainActor final class Microphone {
    private var engine: AVAudioEngine?
    private var stream: CaptureBuffer?
    var meter: (Double, Double) { stream?.meter() ?? (0, 0) }

    func start() throws {
        guard engine == nil, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw Problem("Allow microphone access in System Settings, then try again.")
        }
        let next = AVAudioEngine()
        let input = next.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, (8000...192000).contains(format.sampleRate),
              format.commonFormat == .pcmFormatFloat32 else {
            throw Problem("No compatible microphone. Check your Mac’s sound input.")
        }
        let buffer = CaptureBuffer(rate: format.sampleRate)
        input.installTap(onBus: 0, bufferSize: 1024, format: nil) { chunk, _ in buffer.append(chunk) }
        do { try next.start() }
        catch {
            input.removeTap(onBus: 0)
            throw Problem("Couldn’t start recording. Check the microphone and try again.")
        }
        stream = buffer
        engine = next
    }

    @discardableResult func stop() -> CaptureBuffer? {
        guard let active = engine else { return nil }
        active.stop()
        active.inputNode.removeTap(onBus: 0)
        engine = nil
        defer { stream = nil }
        return stream
    }
}
