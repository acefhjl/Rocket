import Foundation

/// What Rocket's computer says about its version (GET /status).
public struct ComputerVersion: Equatable, Sendable {
    public enum Update: Equatable, Sendable { case idle, running, failed(String) }
    public var commit: String
    /// How its update is going; nil from computers too old to say.
    public var update: Update?

    public init(commit: String, update: Update? = nil) { self.commit = commit; self.update = update }

    public init(_ json: [String: Any]) {
        commit = json["commit"] as? String ?? ""
        guard let u = json["update"] as? [String: Any] else { return }
        switch u["state"] as? String {
        case "running": update = .running
        case "failed": update = .failed(u["error"] as? String ?? "")
        case "idle": update = .idle
        default: break
        }
    }
}

/// Brings Rocket's computer to the version this app was built from. The computer sleeps when nobody is connected (the
/// owner opens another app), which can cut an update off. So it's asked again when that happens, and the chat never
/// waits for long: after that the computer carries on with the version it has.
public enum ComputerUpdate {
    public enum Outcome: Equatable, Sendable {
        case updated
        /// It can't update right now (it's working on something); the next time the app connects, it's asked again.
        case notNow
        /// It's still on its older version, with what it said about why (empty when it didn't).
        case stillOlder(String)
    }

    static let every = 3.0
    /// A longer gap than this between two looks: Rocket was in the background, and the computer may have slept.
    static let away = 25.0
    /// A computer that doesn't say how it's going gets this long after a sleep before it's asked again. Without a sleep
    /// it's never asked again: that would throw away an update that's only slow.
    static let afterSleep = 40.0
    static let limit = 170.0
    /// A computer that says it's still working stops by itself after 5 minutes.
    static let runningLimit = 330.0
    static let asks = 3

    @MainActor
    public static func run(to commit: String,
                           ask: @MainActor () async throws -> Void,
                           status: @MainActor () async -> ComputerVersion?,
                           sleep: @MainActor (Double) async -> Void,
                           now: @MainActor () -> Date = { Date() },
                           askedAgain: @MainActor () -> Void = {}) async -> Outcome {
        do { try await ask() } catch { return .notNow }
        var asked = 1, since = 0.0, total = 0.0, why = "", running = false, slept = false
        var last = now()
        while total < (running ? runningLimit : limit) {
            await sleep(every)
            let st = await status()
            // While the app is in the background no time passes for it, so a long gap counts as one look.
            let gap = now().timeIntervalSince(last)
            last = now()
            if gap > away { slept = true; since = 0 }
            let step = min(max(gap, every), 15)
            since += step; total += step
            // No answer: it's starting again on the new version, or waking up.
            guard let st else { continue }
            if st.commit == commit { return .updated }
            let again: Bool
            switch st.update {
            case .running: running = true; again = false
            case .idle: running = false; again = true
            case .failed(let w): running = false; why = w; again = true
            case nil: again = slept && since >= afterSleep
            }
            guard again else { continue }
            if asked == asks { break }
            asked += 1; since = 0; slept = false
            askedAgain()
            try? await ask()
        }
        return .stillOlder(why)
    }
}
