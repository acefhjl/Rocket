import Foundation

/// The AI services' models as last seen, kept on the phone. They were only in memory: right after opening Rocket nobody
/// knew what a model reads, costs or where it's reached, and a message sent then went to the wrong service (27 Dec).
public struct KnownModels: Codable, Equatable, Sendable {
    /// How a provider connected through Fly.io is reached.
    public struct Route: Codable, Equatable, Sendable {
        public var wire: String, baseURL: String, name: String
        public init(wire: String, baseURL: String, name: String) { self.wire = wire; self.baseURL = baseURL; self.name = name }
    }
    public var own: [ProviderModel] = []
    public var fly: [ProviderModel] = []
    public var routes: [String: Route] = [:]
    public init() {}

    /// A fresh list: what it leaves out this time (its marketplace didn't answer) stays what it was.
    public static func filled(_ fresh: [ProviderModel], from known: [ProviderModel]) -> [ProviderModel] {
        let had = Dictionary(known.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return fresh.map { m in
            guard let k = had[m.id] else { return m }
            var out = m
            out.contextLength = m.contextLength ?? k.contextLength
            out.price = m.price ?? k.price
            out.reasoningEfforts = m.reasoningEfforts ?? k.reasoningEfforts
            return out
        }
    }

    /// Every provider's models after asking them all. One that couldn't be asked keeps what it had; one that's no longer
    /// connected goes.
    public mutating func update(connected: Set<String>, answered: [String: (route: Route, models: [ProviderModel])]) {
        var next: [ProviderModel] = [], nextRoutes: [String: Route] = [:]
        for c in connected.sorted() {
            let had = fly.filter { FlyModels.split($0.id)?.connection == c }
            if let a = answered[c] {
                nextRoutes[c] = a.route
                next += Self.filled(a.models, from: had)
            } else {
                nextRoutes[c] = routes[c]
                next += had
            }
        }
        fly = next; routes = nextRoutes
    }
}
