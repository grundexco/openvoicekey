import Foundation

// Tasks and disk I/O live in Controller. This value owns slot admission,
// independent progress and which explicit user choice should take effect.
struct ModelTransfers {
    struct Item: Identifiable, Equatable {
        let model: SpeechModel
        let token = UUID()
        var progress: Double = 0
        var id: String { model.id }
        var label: String {
            if progress == 0 { return "Connecting…" }
            if progress >= 1 { return "Verifying…" }
            if progress < 0.01 { return "Downloading · <1%" }
            return "Downloading · " + String(Int(progress * 100)) + "%"
        }
    }

    static let limit = 2
    private(set) var active: [Item] = []
    private(set) var errors: [String: String] = [:]
    private(set) var preferredID: String?
    var hasCapacity: Bool { active.count < Self.limit }
    subscript(id: String) -> Item? { active.first { $0.id == id } }
    var preferred: SpeechModel? { preferredID.flatMap { self[$0]?.model } }

    @discardableResult mutating func start(_ model: SpeechModel) -> Item? {
        guard hasCapacity, self[model.id] == nil else { return nil }
        let job = Item(model: model)
        active.append(job)
        preferredID = model.id
        errors[model.id] = nil
        return job
    }

    mutating func prefer(_ id: String?) {
        guard id == nil || active.contains(where: { $0.id == id }) else { return }
        preferredID = id
    }

    mutating func report(_ value: Double, for job: Item) {
        guard value.isFinite, let index = active.firstIndex(where: { $0.token == job.token }),
              value > active[index].progress else { return }
        active[index].progress = min(1, value)
    }

    mutating func finish(_ job: Item, error: String? = nil) {
        guard let index = active.firstIndex(where: { $0.token == job.token }) else { return }
        active.remove(at: index)
        if preferredID == job.id { preferredID = nil }
        errors[job.id] = error
    }

    mutating func dismissError(_ id: String) { errors[id] = nil }
}
