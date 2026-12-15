import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation

// The tap copies mono audio. A worker periodically drains the buffered audio.
// Meter duration is independent of the amount already transcribed.
final class CaptureBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var samples = [Float]()
    private var frames = 0
    private var power: Float = 0
    private var pendingPeak: Float = 0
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
        let count = min(Int(buffer.frameLength), limit - frames)
        guard count > 0 else { return }
        var sum: Float = 0
        for i in 0..<count {
            let sample = channel[i * buffer.stride]
            let value = sample.isFinite ? max(-1, min(1, sample)) : 0
            samples.append(value)
            sum += value * value
        }
        frames += count
        power = sqrt(sum / Float(count))
        pendingPeak = max(pendingPeak, power)
    }

    func meter() -> (Double, Double) {
        lock.lock()
        defer { lock.unlock() }
        // Preserve short syllables between UI frames. Give quiet speech
        // enough range to be visible, clamping room noise and overload.
        let rms = max(pendingPeak, power)
        pendingPeak = 0
        let dB = 20 * log10(max(0.000001, Double(rms)))
        return (Double(frames) / rate, min(1, max(0, (dB + 56) / 44)))
    }

    var pendingSeconds: Double {
        lock.lock()
        defer { lock.unlock() }
        return Double(samples.count) / rate
    }

    func drain() throws -> [Float] {
        lock.lock()
        let input = samples
        samples = []
        lock.unlock()
        return input.isEmpty ? [] : try convert(input)
    }

    func finish() throws -> [Float] {
        lock.lock()
        let input = samples
        samples = []
        frames = 0
        power = 0
        pendingPeak = 0
        lock.unlock()
        guard input.count >= Int(rate * 0.20), input.contains(where: { abs($0) > 0.002 }) else {
            throw Problem("No speech detected. Check your input device and try again.")
        }
        return try convert(input)
    }

    private func convert(_ input: [Float]) throws -> [Float] {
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

// Metadata only. Query devices after microphone permission, never during tests.
// Binding the input audio unit is private to this engine. The system default
// input and other apps' routes must remain unchanged.
enum AudioInputs {
    private static func address(_ key: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: key, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func string(_ id: AudioObjectID, _ key: AudioObjectPropertySelector) -> String? {
        var property = address(key)
        var ref: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: ref))
        guard AudioObjectGetPropertyData(id, &property, 0, nil, &size, &ref) == noErr else { return nil }
        return ref?.takeRetainedValue() as String?
    }

    private static func available() -> [(AudioDeviceID, InputDevice)] {
        var property = address(kAudioHardwarePropertyDevices)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var bytes: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &property, 0, nil, &bytes) == noErr, bytes > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(bytes) / MemoryLayout<AudioObjectID>.stride)
        let result = ids.withUnsafeMutableBytes { buffer in
            AudioObjectGetPropertyData(system, &property, 0, nil, &bytes, buffer.baseAddress!)
        }
        guard result == noErr else { return [] }
        return ids.compactMap { id in
            var input = address(kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeInput)
            var size: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &input, 0, nil, &size) == noErr, size > 0,
                  let uid = string(id, kAudioDevicePropertyDeviceUID), !uid.isEmpty,
                  let name = string(id, kAudioObjectPropertyName) else { return nil }
            return (id, InputDevice(id: uid, name: name))
        }
    }

    static func devices() -> InputDevices {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return InputDevices() }
        let pairs = available()
        var property = address(kAudioHardwarePropertyDefaultInputDevice)
        var id = AudioDeviceID(kAudioObjectUnknown)
        var bytes = UInt32(MemoryLayout.size(ofValue: id))
        let result = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &bytes, &id)
        return InputDevices(devices: pairs.map { $0.1 },
                            defaultID: result == noErr ? pairs.first { $0.0 == id }?.1.id : nil)
    }

    static func matches(_ uid: String, node: AVAudioInputNode) -> Bool {
        guard let unit = node.audioUnit else { return false }
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout.size(ofValue: id))
        return AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                    &id, &size) == noErr && string(id, kAudioDevicePropertyDeviceUID) == uid
    }

    static func bind(_ uid: String, to node: AVAudioInputNode) throws {
        guard var id = available().first(where: { $0.1.id == uid })?.0, let unit = node.audioUnit else {
            throw Problem("Microphone unavailable. Choose an input in Settings → General.")
        }
        let bytes = UInt32(MemoryLayout.size(ofValue: id))
        guard AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, bytes) == noErr,
              matches(uid, node: node) else { throw Problem("Couldn’t use that microphone. Choose another input in Settings → General.") }
    }
}

// Build and start the audio graph off the main thread. Ownership transfers
// once, from the opening task to the main actor, after the tap is running.
private final class LiveInput: @unchecked Sendable {
    let engine: AVAudioEngine
    let stream: CaptureBuffer
    let selectedUID: String?
    var routeValid: Bool { selectedUID.map { AudioInputs.matches($0, node: engine.inputNode) } ?? true }
    init(deviceUID: String?) throws {
        try Task.checkCancellation()
        let next = AVAudioEngine()
        let input = next.inputNode
        if let deviceUID { try AudioInputs.bind(deviceUID, to: input) }
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, (8000...192000).contains(format.sampleRate),
              format.commonFormat == .pcmFormatFloat32 else {
            throw Problem("No compatible microphone. Check your Mac’s sound input.")
        }
        let buffer = CaptureBuffer(rate: format.sampleRate)
        input.installTap(onBus: 0, bufferSize: 1024, format: nil) { chunk, _ in buffer.append(chunk) }
        do {
            try Task.checkCancellation()
            try next.start()
        } catch is CancellationError {
            input.removeTap(onBus: 0)
            throw CancellationError()
        }
        catch {
            input.removeTap(onBus: 0)
            throw Problem("Couldn’t start recording. Check the microphone and try again.")
        }
        stream = buffer
        engine = next
        selectedUID = deviceUID
        guard routeValid else {
            stop()
            throw Problem("The selected microphone changed. Check Settings → General.")
        }
    }

    func stop() {
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
    }
}

@MainActor final class Microphone {
    private var opening: Task<LiveInput, Error>?
    private var active: LiveInput?
    var routeValid: Bool { active?.routeValid ?? false }
    var stream: CaptureBuffer? { active?.stream }
    var meter: (Double, Double) { active?.stream.meter() ?? (0, 0) }

    func start(deviceUID: String?) async throws {
        guard active == nil, opening == nil, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw Problem("Allow microphone access in System Settings, then try again.")
        }
        let request = Task.detached(priority: .userInitiated) { try LiveInput(deviceUID: deviceUID) }
        opening = request
        defer { if opening == request { opening = nil } }
        let input = try await request.value
        guard !Task.isCancelled, !request.isCancelled, opening == request else {
            input.stop()
            throw CancellationError()
        }
        active = input
    }

    @discardableResult func stop() -> CaptureBuffer? {
        opening?.cancel()
        opening = nil
        guard let input = active else { return nil }
        active = nil
        input.stop()
        return input.stream
    }
}
