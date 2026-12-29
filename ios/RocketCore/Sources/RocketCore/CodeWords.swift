import Foundation

/// Words in backticks, in text that's still being written. The chat shows only the end of a long thought. That end used
/// to begin wherever it fell, also in the middle of a code word, and from there on every pair of backticks was the wrong
/// one: plain words in the code font, code in the plain one, and the spaces between them gone ("rewriteAUDIT_REPORT.mdto",
/// 29 December).
public enum CodeWords {
    /// The backtick pairs of one line, from the first backtick to behind the last; and the backticks without a partner.
    private static func pairs(_ line: Substring) -> (code: [Range<String.Index>], single: [Range<String.Index>]) {
        var runs: [Range<String.Index>] = [], i = line.startIndex
        while i < line.endIndex {
            guard line[i] == "`" else { i = line.index(after: i); continue }
            var j = i
            while j < line.endIndex, line[j] == "`" { j = line.index(after: j) }
            runs.append(i..<j); i = j
        }
        var code: [Range<String.Index>] = [], single: [Range<String.Index>] = [], n = 0
        while n < runs.count {
            let size = line[runs[n]].count
            if let m = runs.indices.first(where: { $0 > n && line[runs[$0]].count == size }) { code.append(runs[n].lowerBound..<runs[m].upperBound); n = m + 1 }
            else { single.append(runs[n]); n += 1 }
        }
        return (code, single)
    }

    private static func isFence(_ line: Substring) -> Bool { line.drop { $0 == " " }.hasPrefix("```") && pairs(line).code.isEmpty }

    /// The end of a long text, beginning at a line, or at a word that isn't inside code.
    public static func end(of text: String, most: Int = 1200) -> String {
        guard text.count > most else { return text }
        var at = text.index(text.endIndex, offsetBy: -most)
        let near = text.index(at, offsetBy: min(300, most / 2))
        if let line = text[at..<near].firstIndex(of: "\n") { at = text.index(after: line) }
        else {
            let start = text[..<at].lastIndex(of: "\n").map { text.index(after: $0) } ?? text.startIndex
            let stop = text[at...].firstIndex(of: "\n") ?? text.endIndex
            if let inside = pairs(text[start..<stop]).code.first(where: { $0.lowerBound < at && $0.upperBound > at }) { at = inside.upperBound }
            else if let space = text[at..<stop].firstIndex(of: " ") { at = pairs(text[start..<stop]).code.first { $0.lowerBound < space && $0.upperBound > space }?.lowerBound ?? space }
        }
        // Inside a block of code it still is one.
        let inBlock = text[..<at].split(separator: "\n", omittingEmptySubsequences: false).filter(isFence).count % 2 == 1
        return (inBlock ? "…\n```\n" : "…") + text[at...]
    }

    /// Every backtick with its partner on its own line, so one without can't turn all the words behind it around. A block
    /// of code (```), also one that isn't finished yet, becomes a code line for each of its lines.
    public static func paired(_ text: String) -> String {
        guard text.contains("`") else { return text }
        var out: [String] = [], block = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if isFence(line) { block.toggle(); continue }
            if block {
                guard line.contains(where: { !$0.isWhitespace }) else { out.append(""); continue }
                var most = 0, run = 0
                for c in line { run = c == "`" ? run + 1 : 0; most = max(most, run) }
                let mark = String(repeating: "`", count: most + 1)
                out.append("\(mark) \(line) \(mark)")
                continue
            }
            var fixed = String(line)
            for r in pairs(Substring(fixed)).single.reversed() { fixed.replaceSubrange(r, with: String(repeating: "\\`", count: fixed[r].count)) }
            out.append(fixed)
        }
        return out.joined(separator: "\n")
    }
}
