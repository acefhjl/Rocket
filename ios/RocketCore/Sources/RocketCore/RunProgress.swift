import Foundation

/// One part of what was asked for, as the AI lists it while it works ("Page reader": being built).
public struct RunPart: Codable, Equatable, Hashable, Sendable {
    public enum State: String, Codable, Sendable { case open, doing, done }
    public var title: String
    public var state: State

    public init(_ title: String, _ state: State = .open) { self.title = title; self.state = state }

    private enum CodingKeys: String, CodingKey { case title, state }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        state = (try? c.decode(State.self, forKey: .state)) ?? .open
    }

    public static func list(_ any: Any?) -> [RunPart]? {
        guard let arr = any as? [Any], !arr.isEmpty, let d = try? JSONSerialization.data(withJSONObject: arr) else { return nil }
        let parts = ((try? JSONDecoder().decode([RunPart].self, from: d)) ?? []).filter { !$0.title.isEmpty }
        return parts.isEmpty ? nil : parts
    }
}

/// Where a run is: what it's doing now, and the parts of what was asked. On 27 Dec a run of 5½ hours showed 316 rows of
/// commands and nothing that said any of this.
public struct RunProgress: Equatable, Sendable {
    public var now: String
    public var parts: [RunPart]

    public init(now: String, parts: [RunPart]) { self.now = now; self.parts = parts }
    /// The computer's own record of it (an event, or `progress` on GET /jobs/<id>).
    public init?(_ any: Any?) {
        guard let o = any as? [String: Any], let now = o["now"] as? String, !now.isEmpty else { return nil }
        self.init(now: now, parts: RunPart.list(o["parts"]) ?? [])
    }

    /// "3 of 8 done"
    public static func count(_ parts: [RunPart]) -> String? {
        parts.isEmpty ? nil : "\(parts.filter { $0.state == .done }.count) of \(parts.count) done"
    }
    /// One line for the Lock Screen: "Building the page reader · 3 of 8 done".
    public var line: String { [now, Self.count(parts)].compactMap { $0 }.joined(separator: " · ") }

    /// The list as it's shown. A long one folds what's finished into one row, and what comes much later into another, so
    /// the part it's on is always there.
    public enum Row: Equatable, Hashable, Sendable { case finished(Int), part(RunPart), later(Int) }
    public static func rows(_ parts: [RunPart], most: Int = 7) -> [Row] {
        guard parts.count > most else { return parts.map(Row.part) }
        let done = parts.filter { $0.state == .done }, rest = parts.filter { $0.state != .done }
        var out: [Row] = done.isEmpty ? [] : done.count == 1 ? [.part(done[0])] : [.finished(done.count)]
        let room = most - out.count
        if rest.count <= room { return out + rest.map(Row.part) }
        // What it's on comes before what's only waiting.
        let doing = rest.filter { $0.state == .doing }
        let shown = Set((doing + rest.filter { $0.state == .open }).prefix(room - 1))
        out += rest.filter { shown.contains($0) }.map(Row.part)
        let later = rest.count - rest.filter { shown.contains($0) }.count
        return later > 0 ? out + [.later(later)] : out
    }
}

/// The step a run is on, with a clock, from its start to its end: a test on a Mac can take half an hour.
public struct RunNow: Equatable, Sendable {
    /// Nil while the AI thinks.
    public var text: String?
    public var since: Date

    public init(text: String? = nil, since: Date = Date()) { self.text = text; self.since = since }
    /// `now` on GET /jobs/<id>.
    public init?(_ any: Any?) {
        guard let o = any as? [String: Any], let name = o["name"] as? String else { return nil }
        self.init(text: StepLines.doing(tool: name, about: o["about"] as? String, target: o["target"] as? String),
                  since: (o["at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) } ?? Date())
    }
}

/// The steps of a run that's going, as the phone keeps them. After every pause in the connection they're read back from
/// Rocket's computer. That used to replace the whole list, so details went, words went, and what arrived in that moment
/// was lost (27 Dec: "it'll show, then go back to not showing"). Now nothing that was shown ever goes.
public struct LiveSteps: Equatable, Sendable {
    /// `id`: the step's number in the run.
    public struct Item: Identifiable, Equatable, Sendable {
        public let id: Int
        public var step: ChatStep
    }
    public private(set) var items: [Item] = []
    private var numbered = false

    public init() {}

    /// A step as it happens. `no`: its number; an older computer sends none.
    public mutating func add(_ step: ChatStep, no: Int?) {
        if no != nil { numbered = true }
        // With numbers, one without is nothing the computer keeps (an empty thought, the same words twice).
        guard let id = no ?? (numbered ? nil : (items.last?.id ?? -1) + 1), !StepLines.isBlank(step) || no != nil else { return }
        guard let last = items.last, last.id >= id else { items.append(Item(id: id, step: step)); return }
        if let i = items.firstIndex(where: { $0.id == id }) { items[i].step = Self.fuller(items[i].step, step) }
        else { items.insert(Item(id: id, step: step), at: items.firstIndex { $0.id > id } ?? items.endIndex) }
    }

    /// The computer's own list, read back. `total`: how many steps there have been, the last of `saved` being the newest.
    public mutating func read(_ saved: [ChatStep], total: Int?) {
        if total != nil { numbered = true }
        let first = max(0, (total ?? saved.count) - saved.count), end = first + saved.count
        let mine = Dictionary(items.map { ($0.id, $0.step) }, uniquingKeysWith: { a, _ in a })
        items = items.filter { $0.id < first }
            + saved.enumerated().map { i, s in Item(id: first + i, step: mine[first + i].map { Self.fuller($0, s) } ?? s) }
            // Newer than the list that was read: they came while it was on its way.
            + (total == nil ? [] : items.filter { $0.id >= end })
    }

    /// The computer shortens the oldest steps of a long run; this phone keeps what it already had.
    private static func fuller(_ mine: ChatStep, _ theirs: ChatStep) -> ChatStep {
        guard mine.kind == theirs.kind, mine.name == theirs.name else { return theirs }
        func longer(_ a: String?, _ b: String?) -> String? { (a?.count ?? 0) > (b?.count ?? 0) ? a : b }
        var s = theirs
        s.text = longer(mine.text, theirs.text); s.input = longer(mine.input, theirs.input); s.output = longer(mine.output, theirs.output)
        return s
    }

    /// How many a reader would see.
    public var shown: [Item] { items.filter { !StepLines.isBlank($0.step) } }
}

/// The plan while something is being built: only the step that's worked on says so (27 Dec: seven of nine said "Building").
public enum PlanNow {
    /// `doing`: the part the AI says it's on. `since`: when the run started.
    public static func building(_ steps: [Milestone], doing: String?, since: Date?) -> String? {
        let started = steps.filter { $0.status == .inProgress }
        guard started.count > 1 || started.first != nil else { return nil }
        func plain(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        if let doing = doing.map(plain), !doing.isEmpty, let m = started.first(where: { plain($0.title) == doing || plain($0.title).contains(doing) || doing.contains(plain($0.title)) }) { return m.id }
        if started.count == 1 { return started[0].id }
        // The one it marked last, when it marked one in this run.
        guard let last = started.max(by: { $0.updatedAt < $1.updatedAt }), let since, last.updatedAt >= since.addingTimeInterval(-60) else { return nil }
        return last.id
    }

    /// "2 of 9 done · 3 started"
    public static func summary(_ steps: [Milestone]) -> String {
        let done = steps.filter { $0.status == .done }.count, started = steps.filter { $0.status == .inProgress }.count
        return "\(done) of \(steps.count) done" + (started > 0 ? " · \(started) started" : "")
    }
}

/// Whether a newer Rocket is out. The one on the phone never said so: on 27 Dec six screenshots of "still buggy" came from
/// the version before the one with the fixes, seven hours after it was out.
public struct NewerVersion: Equatable, Sendable {
    public var build: Int
    public var url: URL

    public init(build: Int, url: URL = NewerVersion.download) { self.build = build; self.url = url }

    /// Always the same place, whichever version it holds.
    public static let download = URL(string: "https://github.com/2c2bhdhw9z-cell/Rocket/releases/download/ipa-latest/Rocket.ipa")!
    public static let address = URL(string: "https://api.github.com/repos/2c2bhdhw9z-cell/Rocket/releases/tags/ipa-latest")!
    /// Asked at most this often.
    public static let every: TimeInterval = 30 * 60

    /// The published release ("Rocket - build 260"), when it's newer than this app and its file is there.
    public static func read(_ release: [String: Any]?, current: String) -> NewerVersion? {
        guard let mine = Int(current), mine > 1, let name = release?["name"] as? String,
              let r = name.range(of: #"build (\d+)"#, options: .regularExpression), let build = Int(name[r].dropFirst("build ".count)), build > mine,
              let assets = release?["assets"] as? [[String: Any]], assets.contains(where: { $0["name"] as? String == "Rocket.ipa" }) else { return nil }
        return NewerVersion(build: build)
    }
}
