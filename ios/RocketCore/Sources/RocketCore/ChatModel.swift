import Foundation

/// The AI model one chat works with, and how hard it thinks (the label of a `ThinkingChoice`; nil: that model's usual).
public struct ChatPick: Codable, Equatable, Hashable, Sendable {
    public var model: String
    public var thinking: String?
    public init(model: String, thinking: String? = nil) { self.model = model; self.thinking = thinking }
}

extension ChatThread {
    /// What this chat has for itself; nil until its first message, while it goes with the model for new chats.
    public var pick: ChatPick? {
        get { model.map { ChatPick(model: $0, thinking: thinking) } }
        set { model = newValue?.model; thinking = newValue?.thinking }
    }
}

/// Every chat used to work with one shared model, so a pick in one chat changed them all (29 December). For chats from
/// then: which model really wrote the latest reply, read from the list of what every AI call cost.
public enum ChatModels {
    /// One AI call (a line of usage/<month>/<n>.jsonl).
    public struct Use: Decodable, Equatable, Sendable {
        public var at: Date
        public var job: String?
        public var model: String?
        public init(at: Date, job: String?, model: String?) { self.at = at; self.job = job; self.model = model }
    }

    public static func parse(_ data: Data) -> [Use] {
        data.split(separator: UInt8(ascii: "\n")).compactMap { try? JSONCoding.decoder.decode(Use.self, from: Data($0)) }
    }

    /// The latest reply that says how long its run took. A run that was stopped leaves none, so a model the owner
    /// didn't want and stopped right away doesn't count.
    public static func lastReply(_ messages: [ChatMessage]) -> ChatMessage? {
        messages.last { $0.role == .assistant && $0.aside != true && $0.workedMs != nil }
    }

    /// The model of the run that wrote `reply`: the one whose calls fit best between its start and its end.
    /// (Another project's run can go on at the same time, with another model.)
    public static func wrote(_ reply: ChatMessage, uses: [Use]) -> String? {
        let end = reply.createdAt.addingTimeInterval(5)
        let start = reply.createdAt.addingTimeInterval(-Double(reply.workedMs ?? 0) / 1000 - 5)
        var runs: [String: (first: Date, last: Date, model: String)] = [:]
        for u in uses {
            guard let job = u.job, UUID(uuidString: job) != nil, let m = u.model else { continue }
            if var r = runs[job] {
                r.first = min(r.first, u.at)
                if u.at >= r.last { r.last = u.at; r.model = m }
                runs[job] = r
            } else { runs[job] = (u.at, u.at, m) }
        }
        return runs.values.filter { $0.first >= start && $0.last <= end }
            .min { $0.first.timeIntervalSince(start) + end.timeIntervalSince($0.last) < $1.first.timeIntervalSince(start) + end.timeIntervalSince($1.last) }?.model
    }

    /// The id the model picker knows it by: the list of calls has the provider's own id, without the connection.
    public static func find(_ plain: String, in ids: [String]) -> String? {
        let id = Thinking.base(plain)
        return ids.first { Thinking.base($0) == id } ?? ids.first { FlyModels.split($0).map { Thinking.base($0.model) } == id }
    }
}

extension RocketDataRepo {
    /// Every AI call of the month `date` is in.
    public func uses(_ date: Date, timeZone: String) async throws -> [ChatModels.Use] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: timeZone) ?? .current
        let d = cal.dateComponents([.year, .month], from: date)
        let folder = "usage/" + String(format: "%04d-%02d", d.year ?? 0, d.month ?? 0)
        var out: [ChatModels.Use] = []
        for f in try await api.listDirectory(owner: owner, repo: Self.name, path: folder) where f.name.hasSuffix(".jsonl") {
            if let file = try await api.getFile(owner: owner, repo: Self.name, path: f.path) { out += ChatModels.parse(file.content) }
        }
        return out
    }
}
