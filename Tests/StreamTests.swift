import Foundation
import AVFoundation

@main struct StreamTests {
    static func main() async throws {
        let folder = URL(fileURLWithPath: ".build/smoke", isDirectory: true).standardizedFileURL
        let models = folder.appendingPathComponent("Models")
        let catalog = try Catalog.parse(Data(contentsOf: URL(fileURLWithPath: "Resources/models.json")))
        let engine = LocalEngine()
        let turbo = CommandLine.arguments.contains("--turbo")
        let model = catalog.models[turbo ? 3 : 0]
        let path = models.appendingPathComponent(model.filename)
        try model.verify(path)
        var settings = Settings()
        settings.localID = model.id
        settings.retention = 0
        func clip(_ index: Int) throws -> [Float] {
            let source = try AVAudioFile(forReading: folder.appendingPathComponent("phrases/\(index).wav"))
            guard source.processingFormat.sampleRate == 16000, source.length <= 96000,
                  let buffer = AVAudioPCMBuffer(pcmFormat: source.processingFormat, frameCapacity: 96000) else { throw Problem("Input mismatch.") }
            try source.read(into: buffer)
            let values = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
            return values + Array(repeating:0, count:96000-values.count)
        }
        let phrases = try (1...50).map(clip)
        let n = CommandLine.arguments.contains("--hour") ? 600 : 35
        var sample = [Float]()
        if n < 600 { for i in 0..<n { sample += phrases[i%50] } }
        try await engine.prepare(model:model,path:path)
        func clock() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }
        if !sample.isEmpty {
            let start = clock()
            let baseline = try await engine.decode(sample,model:model,path:path,hint:"")
            print("Single decode ms",clock()-start,"words",baseline.text.split(separator:" ").count,"loop",baseline.needsReview)
            print("BASELINE",baseline.text)
        }
        let take = TakeRecognizer(engine:engine,settings:settings,catalog:catalog,directory:models,hint:"")
        let begin = clock()
        for i in 0..<(n-1) {
            try await take.consume(phrases[i%50],final:false)
            if i%100 == 99 { print("Decoded so far",i+1,await take.completed);fflush(stdout) }
        }
        let interim = await take.completed
        let stop = clock()
        try await take.consume(phrases[(n-1)%50],final:true)
        let (result,seconds) = try await take.finish()
        let duration = clock()-stop
        print("Stream",model.title,seconds,"seconds",interim,"windows before stop",await take.completed,"total. stop ms",duration,"overall ms",clock()-begin,"retries",await take.retries,"review",result.needsReview)
        print("STREAM",result.text)
        fflush(stdout)
        guard seconds == Double(n*6), interim > 0, !result.text.isEmpty else { throw Problem("Lost audio time or result.") }
        for amplitude: Float in [1,0.03,0.003] {
            let audio = phrases[0].map { $0*amplitude }
            let quiet = TakeRecognizer(engine:engine,settings:settings,catalog:catalog,directory:models,hint:"")
            try await quiet.consume(audio,final:true)
            let draft = try await quiet.finish().0.text
            print("Synthetic input amplitude",amplitude,draft)
        }
        let windy = phrases[0].enumerated().map { index, x in
            x * 0.25 + Float(0.2 * sin(Double(index) * 2.0 * Double.pi * 32.0 / 16000.0))
        }
        let rumble = TakeRecognizer(engine:engine,settings:settings,catalog:catalog,directory:models,hint:"")
        try await rumble.consume(windy,final:true)
        let heard = try await rumble.finish().0.text
        print("Synthetic 32 Hz rumble",heard)
        guard heard.lowercased().contains("blue"), heard.lowercased().contains("window") else { throw Problem("Lost voice in rumble.") }
        for level: Float in [0,0.0019,0.8] {
            guard AudioWindows.prepared(Array(repeating:level,count:PCM.rate*8)) == nil else { throw Problem("Constant input accepted.") }
        }
        // Compare identical degraded samples with and without opt-in routing.
        if turbo && n < 600 {
            var config = Settings()
            config.retryUncertain = true
            let base = catalog.models.first { $0.id == config.localID }!
            let basePath = models.appendingPathComponent(base.filename)
            try base.verify(basePath)
            var seed: UInt64 = 42
            var routed = 0
            let levels:[Float] = [0.01,0.025,0.05,0.075,0.10,0.12,0.15,0.18,0.2,0.2,0.22,0.25,0.25,0.3,0.33]
            for (index,level) in zip([0,2,8,11,15,21,7,17,31,19,35,41,46,17,21],levels) {
                let audio = phrases[index].map { x -> Float in
                    seed = 6364136223846793005 &* seed &+ 1
                    return max(-1, min(1, x + level * Float(Int(seed >> 48)-32768)/32768))
                }
                let first = try await engine.decode(audio,model:base,path:basePath,hint:"")
                let adaptive = TakeRecognizer(engine:engine,settings:config,catalog:catalog,directory:models,hint:"")
                guard adaptive.stronger == model else { throw Problem("Larger installed model not selected.") }
                let start = clock()
                try await adaptive.consume(audio,final:true)
                let count = await adaptive.retries
                let second = try? await adaptive.finish().0
                guard count == ((first.needsReview || first.weak) ? 1 : 0) else { throw Problem("Unexpected recheck.") }
                routed += count
                print("Recheck",index+1,"noise",level,"extra passes",count,"adaptive ms",clock()-start,"first",first.text,"final",second?.text ?? "<empty>","review",second?.needsReview ?? true,"alternate",second?.alternate ?? "")
            }
            print("Conditional on-device retries",routed,"out of",levels.count)
        }
        var cloud = settings
        cloud.provider = .openAI
        let remote = TakeRecognizer(engine:engine,settings:cloud,catalog:catalog,directory:models,hint:"")
        var calls = 0
        let stub: Cloud.Transport = { request in
            calls += 1
            guard (request.httpBody?.count ?? 0) < 6_000_000 else { throw Problem("Oversized part.") }
            return (Data(#"{"text":"Check the report."}"#.utf8),200)
        }
        for i in 0..<32 { try await remote.consume(phrases[i],final:false,transport:stub) }
        guard calls == 0 else { throw Problem("Cloud traffic before Stop.") }
        try await remote.consume([],final:true,cloudKey:"fixture",transport:stub)
        let (_,length) = try await remote.finish()
        guard calls == 2 && length == 192 else { throw Problem("Invalid cloud chunking.") }
        let lost = TakeRecognizer(engine:engine,settings:cloud,catalog:catalog,directory:models,hint:"")
        calls = 0
        for i in 0..<64 { try await lost.consume(phrases[i%50],final:false,transport:stub) }
        try await lost.consume([],final:true,cloudKey:"fixture") { request in
            if calls == 0 { return try await stub(request) }
            calls += 1
            return (Data(),503)
        }
        let draft = try await lost.finish().0
        guard calls == 2, draft.needsReview, draft.text == "Check the report." else { throw Problem("Provider failure was not isolated.") }
        let blank = TakeRecognizer(engine:engine,settings:cloud,catalog:catalog,directory:models,hint:"")
        calls = 0
        for i in 0..<64 { try await blank.consume(phrases[i%50],final:false,transport:stub) }
        try await blank.consume([],final:true,cloudKey:"fixture") { request in
            if calls == 0 { return try await stub(request) }
            calls += 1
            return (Data(#"{"text":" "}"#.utf8),200)
        }
        let incomplete = try await blank.finish().0
        print("Blank part requests",calls,"review",incomplete.needsReview)
        guard calls == 2, incomplete.needsReview, incomplete.text == "Check the report." else { throw Problem("Blank part escaped review.") }
        print("PASS · offline, levels, timing, bounded mock uploads after Stop only, partial results held on failure or blank part")
        await engine.shutdown()
    }
}
