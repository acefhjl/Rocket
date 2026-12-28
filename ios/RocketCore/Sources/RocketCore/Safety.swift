import Foundation

/// Rule 11: custom base URLs must be https and must not point at private, loopback or link-local addresses.
public enum URLSafety {
    public static func check(_ string: String) -> FriendlyError? {
        guard let url = URL(string: string.trimmingCharacters(in: .whitespaces)), let host = url.host?.lowercased() else {
            return FriendlyError("That doesn't look like a web address.", action: "Check the address")
        }
        guard url.scheme?.lowercased() == "https" else {
            return FriendlyError("Only secure (https) addresses are allowed.", action: "Use an https address")
        }
        if isPrivateHost(host) {
            return FriendlyError("That address points inside a private network, which Rocket doesn't allow.", action: "Use a public address")
        }
        return nil
    }

    public static func isPrivateHost(_ rawHost: String) -> Bool {
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") || host.hasSuffix(".internal") { return true }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        if parts.count == 4 && host.split(separator: ".").count == 4 {
            let (a, b) = (parts[0], parts[1])
            if a == 10 || a == 127 || a == 0 { return true }
            if a == 169 && b == 254 { return true }
            if a == 172 && (16...31).contains(b) { return true }
            if a == 192 && b == 168 { return true }
            if a == 100 && (64...127).contains(b) { return true }
            return false
        }
        if host.contains(":") {
            if host == "::1" || host == "::" { return true }
            if host.hasPrefix("fe8") || host.hasPrefix("fe9") || host.hasPrefix("fea") || host.hasPrefix("feb") { return true }
            if host.hasPrefix("fc") || host.hasPrefix("fd") { return true }
            if host.hasPrefix("::ffff:") { return isPrivateHost(String(host.dropFirst(7))) }
        }
        return false
    }
}

/// Rule 1 and 16: scrub anything that looks like a secret before saving or sending text.
public enum SecretScrubber {
    // The same rules as on Rocket's computer (worker/src/security/scrub.ts): change both.
    static let keys: [NSRegularExpression] = [
        #"(?<![A-Za-z0-9])sk-ant-[A-Za-z0-9_\-]{16,}"#,  // Anthropic
        // OpenAI / OneProvider style. Not "task-list-with-reminders": a key starts the word, and holds a digit or one long run.
        #"(?<![A-Za-z0-9])sk-(?=[A-Za-z0-9_\-]*(?:\d|[A-Za-z0-9]{20}))[A-Za-z0-9_\-]{16,}"#,
        #"gh[pousr]_[A-Za-z0-9]{20,}"#,               // GitHub tokens
        #"github_pat_[A-Za-z0-9_]{20,}"#,
        #"e2b_[A-Za-z0-9]{20,}"#,                     // E2B
        #"AIza[0-9A-Za-z_\-]{30,}"#,                  // Google
        #"sbp_[A-Za-z0-9]{20,}"#,                     // Supabase access token
        #"eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}"#, // JWTs
        #"(?<!\d)\d{8,12}:AA[A-Za-z0-9_\-]{30,}"#,    // Telegram bots
        #"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    /// `password: …`, `API_KEY=…`, `"token": "…"`: the name with what's between, a quote when there is one, and the value.
    private static let named = try? NSRegularExpression(pattern: #"((?:api[_-]?key|secret|password|token)["']?\s*[:=]\s*)(["'`]?)([A-Za-z0-9_.+/=\-]{12,})"#, options: .caseInsensitive)
    /// A line of an env file or a shell: DB_PASSWORD=correct-horse-battery. No spaces, so it isn't code.
    private static let env = try? NSRegularExpression(pattern: #"\b((?:[A-Z][A-Z0-9_]*_)?(?:API_?KEY|SECRET|PASSWORD|TOKEN)(?:_[A-Z0-9_]+)?=)(["']?)([A-Za-z0-9_.+/=@!%^*\-]{12,})(?![(\[{$])"#)

    public static func scrub(_ text: String) -> String {
        var out = text
        for re in keys {
            out = re.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "[secret removed]")
        }
        out = replace(env, in: out) { value, _, _ in !isPlaceholder(value) && !isCode(value) }
        return replace(named, in: out, when: readsLikeKey)
    }

    /// Takes the value out of every match that `when` says is a key: (value, in quotes, what comes right after it).
    private static func replace(_ re: NSRegularExpression?, in text: String, when: (String, Bool, String) -> Bool) -> String {
        guard let re else { return text }
        let all = text as NSString, out = NSMutableString(string: text)
        for m in re.matches(in: text, range: NSRange(location: 0, length: all.length)).reversed() {
            let end = m.range.location + m.range.length
            let next = end < all.length ? all.substring(with: NSRange(location: end, length: 1)) : ""
            if when(all.substring(with: m.range(at: 3)), m.range(at: 2).length > 0, next) {
                out.replaceCharacters(in: m.range(at: 3), with: "[secret removed]")
            }
        }
        return out as String
    }

    /// Only a value that reads like a key goes. Code after the same words (`token = localStorage.getItem(…)`,
    /// `apiKey: import.meta.env.VITE_API_KEY`) stays as it is: the chat has to say what was really written.
    private static func readsLikeKey(_ value: String, quoted: Bool, next: String) -> Bool {
        guard has(#"\d"#, value), has("[A-Za-z]", value) else { return false }
        // A call, an index or a longer expression: code, not a value.
        if !quoted, ["(", "[", "{", "$"].contains(next) { return false }
        if isCode(value), !has("[A-Za-z0-9]{24}", value) { return false }
        // Letters and digits mixed through each other, or one long run in small letters, the way keys are and names
        // (sha256Digest, step2Token) aren't.
        let letters = value.unicodeScalars.map { (48...57).contains($0.value) ? 1 : CharacterSet.letters.contains($0) ? 2 : 0 }
        let turns = zip(letters, letters.dropFirst()).filter { $0 != $1 && $0 != 0 && $1 != 0 }.count
        return turns >= 3 || has("^[a-z0-9]{16,}$", value)
    }

    /// name.name.name, or a path.
    private static func isCode(_ v: String) -> Bool { has(#"^[A-Za-z_][\w\-]*(?:[./][A-Za-z_][\w\-]*)+[./]?$"#, v) }
    private static func isPlaceholder(_ v: String) -> Bool { has(#"(?i)^(your|my|the|an?|some|example|change|replace|insert|x{3})[\-_.x]"#, v) }
    private static func has(_ pattern: String, _ v: String) -> Bool { v.range(of: pattern, options: .regularExpression) != nil }

    public static func containsSecret(_ text: String) -> Bool { scrub(text) != text }
}
