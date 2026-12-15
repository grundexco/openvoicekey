import Foundation
import CryptoKit

struct Problem: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum Provider: String, CaseIterable, Codable {
    case local = "On device", openAI = "OpenAI", google = "Google"
    var apiModel: String {
        switch self {
        case .local: return "Whisper"
        case .openAI: return "gpt-transcribe"
        case .google: return "gemini-transcribe-1"
        }
    }
}

struct SpeechModel: Codable, Identifiable, Equatable {
    let id, title, detail: String
    let bytes: Int
    let sha256: String
    var filename: String { "ggml-\(id).bin" }
    var size: String { "\(Int(ceil(Double(bytes) / 1e6))) MB" }
    func verify(_ url: URL) throws {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        var count = 0
        while let block = try file.read(upToCount: 1 << 20), !block.isEmpty {
            try Task.checkCancellation()
            hash.update(data: block)
            count += block.count
        }
        let sum = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard count == bytes, sum == sha256 else {
            throw Problem("Model verification failed. The incomplete file was discarded.")
        }
    }
}

struct Catalog: Codable {
    let version: Int
    let revision: String
    let models: [SpeechModel]
    static let updateURL = URL(string: "https://raw.githubusercontent.com/grundexco/openvoicekey/main/Resources/models.json")

    static func parse(_ data: Data) throws -> Catalog {
        let value = try JSONDecoder().decode(Self.self, from: data)
        func matches(_ s: String, _ pattern: String) -> Bool {
            s.range(of: pattern, options: .regularExpression) == s.startIndex..<s.endIndex
        }
        guard (1...32).contains(value.models.count), value.version > 0,
              matches(value.revision, "[a-f0-9]{40}"),
              Set(value.models.map(\.id)).count == value.models.count,
              value.models.allSatisfy({ item in
                  matches(item.id, "[a-z0-9][a-z0-9_.-]{0,59}") &&
                  matches(item.sha256, "[a-f0-9]{64}") &&
                  (1...4_000_000_000).contains(item.bytes) &&
                  item.title.count <= 48 && item.detail.count <= 120
              }) else { throw Problem("Unrecognized catalog. Your existing models are unchanged.") }
        return value
    }

    func downloadURL(_ item: SpeechModel) -> URL {
        URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/\(revision)/\(item.filename)")!
    }
}

enum Cleanup: String, Codable, CaseIterable {
    case faithful = "Faithful", spelling = "Spelling", light = "Light"
    // Keep the on-disk value "Light" readable by previous versions.
    var title: String { self == .light ? "Natural" : rawValue }
    var detail: String {
        switch self {
        case .faithful: return "Model output only. No dictionary or cleanup."
        case .spelling: return "Dictionary only. Keep hesitations."
        case .light: return "Default · Dictionary, fewer fillers, clearer lists and sentences."
        }
    }
}

struct Settings: Codable {
    #if PERSONAL_BUILD
    var personalStyles: [String:String]?
    #endif
    var provider = Provider.local
    var localID = "base.en"
    var cleanup = Cleanup.light
    var retryUncertain: Bool?
    var polished: Bool?
    var titleSpelling: Bool?
    private var adjacentText: Bool?
    var useNearbyText: Bool {
        get { adjacentText ?? false }
        set { adjacentText = newValue ? true : nil }
    }
    var lexicon = ""
    var retention = 7
    var setupCompleted: Bool?
    var setupVersion: String?
    private var closing: WindowCloseAction?
    var onClose: WindowCloseAction {
        get { closing ?? .menuBar }
        set { closing = newValue == .menuBar ? nil : newValue }
    }
    var microphoneUID: String?
    private var hidePreviews: Bool?
    var showMenuPreviews: Bool {
        get { hidePreviews != true }
        set { hidePreviews = newValue ? nil : true }
    }
    var holdToTalk: Bool?
    var activation: Activation {
        get { holdToTalk == true && supportsHold ? .hold : .toggle }
        set { holdToTalk = newValue == .hold && supportsHold ? true : nil }
    }
    var supportsHold: Bool {
        guard let custom = chosenShortcut, custom.modifiers == 0 else { return true }
        return custom.code != 57 && custom.code != 53
    }
    var shortcutEnabled = false
    var shortcut = 0
    var autoInsert = false
    var destination: Destination? = .cursor
    var allowPasteFallback: Bool?
    var indicator: IndicatorOptions?
    var sounds: SoundOptions?
    var customShortcut: KeyChord?
    var useCustomShortcut: Bool?
    var modelPrompts: [String: PromptOptions]?
    var autoCheck = false
    var checked: Date?
}

struct Entry: Codable, Identifiable, Equatable {
    var id = UUID()
    var date = Date()
    let text, model: String
    let seconds: Double

    var menuPreview: String {
        // Keep a single compact line, never split a composed emoji or carry a
        // direction override into a native menu label. Copy the original text.
        let clean = String(text.unicodeScalars.filter { !$0.properties.isBidiControl })
        let line = clean.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !line.isEmpty else { return "Dictation" }
        return line.count > 44 ? String(line.prefix(43)) + "…" : line
    }

    static func recents(last: Entry?, history: [Entry], days: Int, now: Date = Date()) -> [Entry] {
        let head = last.map { [$0] } ?? []
        guard days != 0 else { return head }
        // A lazy Collection may evaluate its predicate repeatedly while
        // forming a prefix. Keep identity checks inside one explicit pass.
        var result = [Entry]()
        for item in Store.retained(head + history, days: days, now: now) {
            if result.contains(where: { $0.id == item.id }) { continue }
            result.append(item)
            if result.count == 4 { break }
        }
        return result
    }
}

struct Store {
    let root: URL
    let fm = FileManager.default
    var models: URL { root.appendingPathComponent("Models", isDirectory: true) }
    func file(_ name: String) -> URL { root.appendingPathComponent(name) }
    init(_ root: URL) throws {
        self.root = root
        for folder in [root, models] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
        }
    }
    func save<T: Encodable>(_ value: T, _ fileName: String) throws {
        let path = file(fileName)
        try JSONEncoder().encode(value).write(to: path, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
    }
    func load<T: Decodable>(_ type: T.Type, _ name: String) throws -> T? {
        guard fm.fileExists(atPath: file(name).path) else { return nil }
        return try JSONDecoder().decode(type, from: Data(contentsOf: file(name)))
    }
    func initialHistory(days: Int) throws -> [Entry] {
        let entries = days == 0 ? [] : try load([Entry].self, "history.json") ?? []
        return try keep(entries, days: days)
    }
    static func retained(_ entries: [Entry], days: Int, now: Date) -> [Entry] {
        guard [1, 7, 30].contains(days) else { return [] }
        return Array(entries.lazy.filter {
            now.timeIntervalSince($0.date) < Double(days) * 86400
        }.prefix(500))
    }
    func keep(_ entries: [Entry], days: Int, now: Date = Date()) throws -> [Entry] {
        let live = Self.retained(entries, days: days, now: now)
        if live.isEmpty {
            if fm.fileExists(atPath: file("history.json").path) { try fm.removeItem(at: file("history.json")) }
        } else {
            try save(live, "history.json")
        }
        return live
    }
}

enum Phase: String { case idle = "Ready", starting = "Starting", listening = "Listening", decoding = "Transcribing" }

struct Session {
    private(set) var phase = Phase.idle
    private(set) var token = UUID()
    mutating func begin() -> UUID? {
        guard phase == .idle else { return nil }
        token = UUID()
        phase = .starting
        return token
    }
    mutating func transition(_ id: UUID, to next: Phase) -> Bool {
        guard id == token else { return false }
        switch (phase, next) {
        case (.starting,.listening), (.listening,.decoding), (.decoding,.idle):
            phase = next
            return true
        default: return false
        }
    }
    mutating func cancel() { token = UUID(); phase = .idle }
}
