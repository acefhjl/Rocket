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
        #"(?<![A-Za-z0-9])[rs]k_(?:live|test)_[A-Za-z0-9]{10,}"#, // Stripe
        #"(?<![A-Za-z0-9])whsec_[A-Za-z0-9+/=]{20,}"#,
        #"(?<![A-Za-z0-9])(?:AKIA|ASIA)[0-9A-Z]{16}(?![A-Za-z0-9])"#, // Amazon
        #"(?<![A-Za-z0-9])xox[abeoprs]-[A-Za-z0-9\-]{16,}"#, // Slack
        #"(?<![A-Za-z0-9])npm_[A-Za-z0-9]{36}"#,
        #"(?<![A-Za-z0-9])glpat-[A-Za-z0-9_\-]{20,}"#,  // GitLab
        #"(?<![A-Za-z0-9])hf_[A-Za-z0-9]{30,}"#,       // Hugging Face
        #"(?<![A-Za-z0-9])SG\.[A-Za-z0-9_\-]{16,}\.[A-Za-z0-9_\-]{16,}"#, // SendGrid
        #"(?<![A-Za-z0-9])fm[12][ar]?_[A-Za-z0-9+/=_\-]{20,}"#, // Fly.io
        #"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    /// Group 1: the name with what's between. Group 2: a quote when there is one. Group 3: the value.
    private static func rule(_ p: String, _ o: NSRegularExpression.Options = .caseInsensitive) -> NSRegularExpression? { try? NSRegularExpression(pattern: p, options: o) }
    /// `password: …`, `API_KEY=…`, `"token": "…"`
    private static let named = rule(#"((?:api[_-]?key|secret|password|token)["']?\s*[:=]\s*)(["'`]?)([A-Za-z0-9_.+/=\-]{12,})"#)
    /// A line of an env file or a shell: DB_PASSWORD=correct-horse-battery, PGPASSWORD=… No spaces, so it isn't code.
    private static let env = rule(#"\b((?:[A-Z][A-Z0-9_]*)?(?:API_?KEY|SECRET|PASSWORD|TOKEN)(?:_[A-Z0-9_]+)?=)(["']?)([A-Za-z0-9_.+/=@!%^*\-]{12,})(?![(\[{$])"#, [])
    /// Any other KEY=: STORAGE_KEY=list.v2 is a name, so only what reads like a key goes.
    private static let envKey = rule(#"\b([A-Z][A-Z0-9_]*_KEY(?:_[A-Z0-9_]+)?=)(["']?)([A-Za-z0-9_.+/=\-]{12,})"#, [])
    /// Amazon's secret keys hold slashes, so they look like a path. They are always 40 characters.
    private static let aws = rule(#"(secret_?access_?key\\?["']?\s*[:=]\s*)(\\?["'`]?)([A-Za-z0-9/+]{40})(?![A-Za-z0-9/+=])"#)
    /// `Authorization: Bearer …`, in a header, a command or code.
    private static let bearer = rule(#"(authorization\\?["'`]?\s*[:=,]\s*)(\\?["'`]?(?:bearer|basic|token|apikey)\s+)([A-Za-z0-9_.~+/=\-]{12,})"#)
    /// postgres://user:password@host
    private static let login = rule(#"(\b[a-z][a-z0-9+.\-]*://)([^\s:/@"'`<>]*:)([^\s@/"'`]{3,})(?=@)"#)
    /// Server=db;User=sa;Password=…; the line programs use to reach a database.
    private static let connection = rule(#"(\b(?:server|host|data source|user(?: ?id)?|uid|database|initial catalog)\s*=[^;"'`\r\n]{1,200};(?:[^;"'`\r\n]{1,200};){0,20}?\s*(?:password|pwd)\s*=\s*)()([^\s;"'`\\]{3,200})"#)
    /// A password in quotes, with signs in it: "MyPassword123!".
    private static let quoted = rule(#"((?:api[_-]?key|secret|password|passwd|passphrase|token)\\?["']?\s*[:=]\s*)(\\?["'`])([^\s"'`\\]{8,200})(?=\\?["'`])"#)
    /// The same without quotes, at the end of a line (YAML, a note): password: MyPassword123!
    private static let line = rule(#"((?:password|passwd|passphrase)\s*[:=]\s*)()([^\s"'`\\.;,]{8,200})(?=[ \t]*(?:\r?\n|$))"#)

    public static func scrub(_ text: String) -> String {
        var out = text
        for re in keys {
            out = re.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "[secret removed]")
        }
        out = replace(aws, in: out) { _, _, _ in true }
        out = replace(login, in: out) { value, _, _ in !isExampleLogin(value) }
        out = replace(connection, in: out) { value, _, _ in !isExampleLogin(value) && !isPlaceholder(value) }
        out = replace(bearer, in: out) { value, _, _ in !isPlaceholder(value) && (readsLikeKey(value, quoted: true, next: "") || has("[A-Za-z0-9]{20}", value)) }
        out = replace(env, in: out) { value, _, _ in !isPlaceholder(value) && !isCode(value) }
        out = replace(envKey, in: out, when: readsLikeKey)
        out = replace(named, in: out, when: readsLikeKey)
        for re in [quoted, line] { out = replace(re, in: out) { value, _, _ in readsLikePassword(value) } }
        out = replace(wordAndNumber, in: out) { value, _, _ in value.count >= 8 && has(#"^(?:[A-Z][a-z]+)+\d{2,}$"#, value) }
        for re in [phrase, secretPhrase] {
            out = replace(re, in: out) { value, _, _ in
                has(#"^(?:[A-Z][a-z]+){4,}\d*$"#, value) && !has("Pass|Token|Secret|Login|Sign|Error|Invalid|Required|Field|Input|Label|Placeholder|Button|Screen|View|Page|Title|Text", value)
            }
        }
        return out
    }

    /// Fluffy2019, only for something that's called a password.
    private static let wordAndNumber = rule(#"(pass(?:word|wd|phrase)\\?["']?\s*[:=]\s*)(\\?["'`]?)([A-Za-z]{2,200}\d{2,20})(?=\\?["'`]|[ \t]*(?:\r?\n|$))"#)

    /// Only after the name of a password or a secret: four words or more run together, the way passphrases are, and none of them a word
    /// from a screen or a message.
    private static let phrase = rule(#"(pass(?:word|wd|phrase)\\?["']?\s*[:=]\s*)(\\?["'`]?)([A-Za-z]{12,200}\d*)(?=\\?["'`]|[ \t]*(?:\r?\n|$))"#)
    private static let secretPhrase = rule(#"(secret\\?["']?\s*[:=]\s*)(\\?["'`])([A-Za-z]{12,200}\d*)(?=\\?["'`])"#)

    /// A password people make up: letters, digits and a sign. Not a pattern or a template (brackets), an address, a mail
    /// address, or a selector (#password2).
    private static func readsLikePassword(_ v: String) -> Bool {
        has(#"[!@#$%^&*?~]"#, v) && has("[A-Za-z]", v) && has(#"\d"#, v)
            && !has(#"[()\[\]{}<>|]|://"#, v) && !has(#"^[#.@&$%:][\w\-]+$"#, v) && !has(#"^[\w.+\-]+@[\w\-]+(?:\.[\w\-]+)+$"#, v)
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
    /// What everyone writes in an example address, and what a program fills in.
    private static func isExampleLogin(_ v: String) -> Bool { has(#"(?i)^(?:pass(?:word|wd)?|pw|postgres|mysql|root|admin|user|secret|token|test|example|change-?me|x+|\*+|\.+)$|[$<>{}]"#, v) }
    private static func has(_ pattern: String, _ v: String) -> Bool { v.range(of: pattern, options: .regularExpression) != nil }

    public static func containsSecret(_ text: String) -> Bool { scrub(text) != text }
}
