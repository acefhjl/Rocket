import Foundation

/// The owner's messages as the chat shows them: their own words, what went along with them, and what goes to the AI
/// again after Edit or Try again.
public enum OwnerWords {
    /// In front of a message sent while the AI worked.
    public static let along = "Steering: "
    private static let clip = "📎 "

    /// How a message looks in the chat: the words, then a line for the photos and one for each file.
    public static func shown(_ words: String, photos: Int = 0, files: [String] = [], earlier: [String] = []) -> String {
        let what = (photos == 0 ? [] : ["\(photos) photo\(photos == 1 ? "" : "s")"]) + files + earlier
        return ([words] + what.map { clip + $0 }).joined(separator: "\n")
    }

    /// What stands in for words when only photos or files were sent.
    public static func standIn(photos: Int, files: [String] = [], earlier: [String] = []) -> String {
        if files.isEmpty, earlier.isEmpty { return photos == 1 ? "(photo)" : "(\(photos) photos)" }
        return "(\((files + earlier).joined(separator: ", ")))"
    }

    /// What went along ("2 photos", "report.pdf").
    public static func attached(_ shown: String) -> [String] {
        shown.components(separatedBy: "\n").filter { $0.hasPrefix(clip) }.map { String($0.dropFirst(clip.count)) }
    }

    /// The message without those lines and without the mark of one sent along the way. A stand-in for words is no words.
    public static func asked(_ shown: String) -> String {
        let lines = shown.components(separatedBy: "\n").filter { !$0.hasPrefix(clip) }.joined(separator: "\n")
        let words = (lines.hasPrefix(along) ? String(lines.dropFirst(along.count)) : lines).trimmingCharacters(in: .whitespacesAndNewlines)
        let files = attached(shown).filter { $0.range(of: #"^\d+ photos?$"#, options: .regularExpression) == nil }
        let onlyPhotos = words.range(of: #"^\((\d+ )?photos?\)$"#, options: .regularExpression) != nil
        return onlyPhotos || (!files.isEmpty && words == standIn(photos: 0, files: files)) ? "" : words
    }

    /// Only what they typed: for a message about something on the Canvas, without the line that says what it's about.
    public static func typed(_ shown: String) -> String {
        let words = asked(shown)
        return CanvasNote.parse(words)?.words ?? words
    }

    /// The same message with other words. One about something on the Canvas stays about it.
    public static func rewritten(_ shown: String, as words: String) -> String {
        let before = asked(shown), clean = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard CanvasNote.parse(before) != nil, let line = before.components(separatedBy: "\n").first else { return clean }
        return "\(line)\n\(clean)"
    }

    /// What a reply answered: the message, and what was added while the AI worked on it.
    public struct Question: Equatable, Sendable {
        public var text: String
        /// The messages it's made of, for their photos and files.
        public var from: [ChatMessage]
        /// Everything that leaves the chat when it's asked again.
        public var ids: [String]
    }

    public static func question(before reply: String, in chat: [ChatMessage]) -> Question? {
        guard let end = chat.firstIndex(where: { $0.id == reply }) else { return nil }
        let before = chat[..<end]
        guard let start = before.lastIndex(where: { $0.role == .owner && !$0.text.hasPrefix(along) }) ?? before.lastIndex(where: { $0.role == .owner }) else { return nil }
        let from = before[start...].filter { $0.role == .owner }
        return Question(text: from.map { asked($0.text) }.filter { !$0.isEmpty }.joined(separator: "\n\n"), from: Array(from), ids: chat[start...].map(\.id))
    }

    /// Everything that leaves the chat with an edited message, replies that came in since included.
    public static func after(_ id: String, in chat: [ChatMessage]) -> [String] {
        guard let i = chat.firstIndex(where: { $0.id == id }) else { return [] }
        return chat[i...].map(\.id)
    }
}
