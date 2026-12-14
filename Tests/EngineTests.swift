import Foundation
import AVFoundation

@main struct EngineTests {
    static func main() async throws {
        let root = URL(fileURLWithPath: ".build/smoke", isDirectory: true).standardizedFileURL
        let catalog = try Catalog.parse(Data(contentsOf: URL(fileURLWithPath: "Resources/models.json")))
        let store = try Store(root)
        let model = catalog.models[0]
        let url = store.models.appendingPathComponent(model.filename)
        if !FileManager.default.fileExists(atPath: url.path) || CommandLine.arguments.contains("--update") {
            try await Library.install(model, from: catalog, in: store.models) { pct in
                if pct == 1 { print("Received the full model") }
            }
        }
        try model.verify(url)
        let audio = try AVAudioFile(forReading: root.appendingPathComponent("sample.wav"))
        let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length))!
        try audio.read(into: buffer)
        let samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        let engine = LocalEngine()
        for _ in 0..<2 {
            let start = Date()
            let result = try await engine.recognize(samples, model: model, path: url)
            print(result, "·", Int(1000 * Date().timeIntervalSince(start)), "ms")
            guard result.lowercased().contains("blue"), result.lowercased().contains("window") else {
                throw Problem("Unexpected transcription.")
            }
        }
        await engine.unload()
        print("PASS · native local model")
    }
}
