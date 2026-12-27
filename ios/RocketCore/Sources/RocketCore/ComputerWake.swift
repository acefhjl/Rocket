import Foundation

/// Waits for Rocket's computer to answer. A sleeping one is back within seconds; one that hangs never answers, and then
/// the owner has to hear that soon instead of reading "Connecting…".
public enum ComputerWake {
    /// How long one ask may take.
    public static let oneAsk = 20.0
    /// The whole wait.
    static let limit = 90.0
    static let every = 2.0
    /// From here on it's no ordinary wake.
    static let slowAfter = 12.0

    public static let silent = "Rocket's computer on Fly.io isn't answering. Your projects are safe on GitHub. Open fly.io, go to Sprites, tap your Rocket computer, then Restart."
    public static let waking = "Waking your computer… it's taking longer than usual."

    /// False when it never answered. `slow` is called once, when it takes longer than a normal wake.
    @MainActor
    public static func wait(ask: @MainActor () async -> Bool,
                            sleep: @MainActor (Double) async throws -> Void,
                            now: @MainActor () -> Date = { Date() },
                            slow: @MainActor () -> Void = {}) async throws -> Bool {
        let start = now()
        var told = false
        while true {
            if await ask() { return true }
            let gone = now().timeIntervalSince(start)
            if gone >= limit { return false }
            if !told, gone >= slowAfter { told = true; slow() }
            try await sleep(every)
        }
    }
}
