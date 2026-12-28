import Foundation

/// What the app is being worked on for, in a few words: the big line at the top of the screen and the line over the
/// AI's steps. It changes with every request (27 Dec: the top only ever said the app's name, and the line "Your request").
public enum WorkTitle {
    /// While a run is going, its own title and never the last one's. Afterwards, what the newest reply was about.
    public static func current(running: Bool, live: String?, chat: [ChatMessage]) -> String? {
        let title = running ? live : chat.last { $0.role == .assistant && $0.aside != true }?.title
        return title.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The two lines at the top. `app` is nil when the big line already is the app's name.
    public struct Top: Equatable, Sendable {
        public var title: String
        public var app: String?
        /// How it's doing; nil when there is nothing to say about it.
        public var word: String?
    }

    /// `quiet`: the app is just up to date, which needs no words once the top says what was done.
    public static func top(app: String, task: String?, word: String, quiet: Bool) -> Top {
        guard let task else { return Top(title: app, app: nil, word: word) }
        return Top(title: task, app: app, word: quiet ? nil : word)
    }

    /// How a run ended, for its line in the chat: "Done in 6m 51s" only when it is.
    public static func ended(_ ending: RunEnding?, ms: Int?) -> String {
        let time = ms.flatMap { $0 >= 1000 ? " · " + StepLines.duration(($0 + 500) / 1000) : nil } ?? ""
        switch ending {
        case .unfinished: return "Not finished" + time
        case .needsOwner: return "Needs you" + time
        case .finished, nil: return done(ms: ms)
        }
    }

    /// The end of a finished run's line: "Done in 6m 51s".
    public static func done(ms: Int?) -> String {
        guard let ms, ms >= 1000 else { return "Done" }
        return "Done in " + StepLines.duration((ms + 500) / 1000)
    }
}
