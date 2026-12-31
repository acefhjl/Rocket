import Foundation

/// The owner's vault on Rocket's computer (worker/src/features/vault.ts): names and labels only. A value goes there once,
/// from a box in the chat or the Vault page, and never comes back to the phone.
public enum SecretKind: String, Sendable { case secret, login }

/// One password, key or sign-in Rocket has.
public struct VaultItem: Equatable, Identifiable, Sendable {
    /// What the AI uses it by: TELEGRAM_BOT_TOKEN.
    public var name: String
    public var label: String
    public var kind: SecretKind
    public var savedAt: Date?
    /// For a sign-in: the website and who signs in.
    public var site: String?
    public var user: String?
    public var id: String { name }

    public init(name: String, label: String, kind: SecretKind, savedAt: Date? = nil, site: String? = nil, user: String? = nil) {
        self.name = name; self.label = label; self.kind = kind; self.savedAt = savedAt; self.site = site; self.user = user
    }

    /// The line it goes by in the list: a sign-in by its website, a key by what it is.
    public var title: String { kind == .login ? site ?? label : label }
    /// The line under it: who signs in, or the name the AI uses.
    public var subtitle: String { kind == .login ? user ?? label : name }
    /// The letter on a sign-in's tile.
    public var letter: String { (title.hasPrefix("www.") ? String(title.dropFirst(4)) : title).first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() } ?? "•" }

    init?(_ any: Any) {
        guard let o = any as? [String: Any], let name = o["name"] as? String, !name.isEmpty else { return nil }
        self.init(name: name, label: (o["label"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? name,
                  kind: (o["kind"] as? String).flatMap(SecretKind.init) ?? .secret, savedAt: Vault.date(o["at"]),
                  site: Vault.text(o["site"]), user: Vault.text(o["user"]))
    }
}

/// One box in a chat: something the AI needs from the owner. It stays until it's filled in or turned down, also when the
/// run that asked is long over.
public struct SecretAsk: Equatable, Identifiable, Sendable {
    public var id: String
    public var slug: String
    /// The chat it was asked in (the first chat's id is the app's own).
    public var threadId: String
    public var name: String
    public var label: String
    public var kind: SecretKind
    /// What the AI needs it for, in its own words.
    public var why: String
    /// The page where the owner finds it.
    public var page: URL?
    public var site: String?
    /// A code that works one time: used, never kept.
    public var once: Bool
    /// The one in the vault was refused.
    public var again: Bool

    public init(id: String, slug: String, threadId: String, name: String, label: String, kind: SecretKind = .secret, why: String = "", page: URL? = nil,
                site: String? = nil, once: Bool = false, again: Bool = false) {
        self.id = id; self.slug = slug; self.threadId = threadId; self.name = name; self.label = label; self.kind = kind; self.why = why
        self.page = page; self.site = site; self.once = once; self.again = again
    }

    init?(_ any: Any) {
        guard let o = any as? [String: Any], let id = o["id"] as? String, let slug = o["slug"] as? String, let name = o["name"] as? String else { return nil }
        self.init(id: id, slug: slug, threadId: o["threadId"] as? String ?? slug, name: name, label: Vault.text(o["label"]) ?? name,
                  kind: (o["kind"] as? String).flatMap(SecretKind.init) ?? .secret, why: o["why"] as? String ?? "",
                  page: Vault.text(o["where"]).flatMap(URL.init(string:)).flatMap { $0.scheme == "https" && $0.host != nil ? $0 : nil }, site: Vault.text(o["site"]),
                  once: o["once"] as? Bool ?? false, again: o["again"] as? Bool ?? false)
    }

    /// What the owner tells the AI when nothing is running that would hear of it by itself.
    public var goOn: String { Self.goOn(label) }
    public static func goOn(_ label: String) -> String { "I saved this for you: \(label). Go on." }
    /// The line that stays in the chat once it's filled in.
    public var saved: String { once ? "Used once and not kept" : "Saved for next time" }
}

/// Everything in it, and every open box.
public struct Vault: Equatable, Sendable {
    public var items: [VaultItem]
    public var asks: [SecretAsk]
    public init(items: [VaultItem] = [], asks: [SecretAsk] = []) { self.items = items; self.asks = asks }

    /// GET /vault, and the "vault" event.
    public init?(_ o: [String: Any]) {
        guard let items = o["items"] as? [Any], let asks = o["asks"] as? [Any] else { return nil }
        self.init(items: items.compactMap(VaultItem.init), asks: asks.compactMap(SecretAsk.init))
    }

    /// The groups over the list.
    public enum Group: String, CaseIterable, Sendable {
        case all = "All", logins = "Logins", secrets = "Secrets"
        func holds(_ i: VaultItem) -> Bool { self == .all || (i.kind == .login) == (self == .logins) }
    }
    public func count(_ g: Group) -> Int { items.filter(g.holds).count }

    /// The list for a group and what's typed in the search field, by title.
    public func list(_ g: Group = .all, matching query: String = "") -> [VaultItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return items.filter { i in
            g.holds(i) && (q.isEmpty || [i.name, i.name.replacingOccurrences(of: "_", with: " "), i.label, i.site ?? "", i.user ?? ""].contains { $0.lowercased().contains(q) })
        }
        .sorted { ($0.title.lowercased(), $0.name) < ($1.title.lowercased(), $1.name) }
    }

    /// What was typed or pasted, without the space or line break that came along with it.
    public static func clean(_ typed: String) -> String { typed.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// A key of several lines (a certificate) doesn't fit a one-line field, which would run its lines together.
    public static func lines(_ value: String) -> Int { clean(value).split(whereSeparator: \.isNewline).count }

    static func text(_ any: Any?) -> String? { (any as? String).flatMap { $0.isEmpty ? nil : $0 } }
    static func date(_ any: Any?) -> Date? {
        guard let s = any as? String else { return nil }
        return try? Date(s, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }
}
