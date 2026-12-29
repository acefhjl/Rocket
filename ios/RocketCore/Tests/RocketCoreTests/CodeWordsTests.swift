import XCTest
@testable import RocketCore

/// 29 December: "I should rewriteAUDIT_REPORT.mdto cover", with plain words in the code font and code in the plain one.
final class CodeWordsTests: XCTestCase {
    /// What the chat makes of it: the words, with [ ] around the ones in the code font.
    private func shown(_ s: String) throws -> String {
        let text = CodeWords.paired(s)
        #if canImport(Darwin)
        let a = try AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        return a.runs.map { r in r.inlinePresentationIntent?.contains(.code) == true ? "[\(String(a[r.range].characters))]" : String(a[r.range].characters) }.joined()
        #else
        // The same rules, for where Apple's reader isn't: a run of backticks ends at the next one of its length, and one
        // space on both sides belongs to the marks.
        let c = Array(text.replacingOccurrences(of: "**", with: ""))
        var out = "", i = 0
        while i < c.count {
            if c[i] == "\\", i + 1 < c.count, c[i + 1] == "`" { out.append("`"); i += 2; continue }
            guard c[i] == "`" else { out.append(c[i]); i += 1; continue }
            var j = i; while j < c.count, c[j] == "`" { j += 1 }
            var k = j, end: Int?
            while k < c.count, end == nil {
                guard c[k] == "`" else { k += 1; continue }
                var m = k; while m < c.count, c[m] == "`" { m += 1 }
                if m - k == j - i { end = k } else { k = m }
            }
            guard let end else { out += String(c[i..<j]); i = j; continue }
            var code = c[j..<end]
            if code.first == " ", code.last == " ", code.contains(where: { $0 != " " }) { code = code.dropFirst().dropLast() }
            out += "[\(String(code))]"; i = end + (j - i)
        }
        return out
        #endif
    }

    /// The bug itself, so the test would notice it: cut in the middle of a code word.
    func testACutInACodeWordTurnsEverythingAround() throws {
        let cut = "…REPORT.md` to `worker/src/alerts.ts` and the `state()` call"
        XCTAssertEqual(try shown(cut), "…REPORT.md[to]worker/src/alerts.ts[and the]state()` call")
    }

    func testTheEndOfALongThoughtNeverBeginsInsideACodeWord() throws {
        let words = "I should rewrite `AUDIT_REPORT.md` to cover `worker/src/alerts.ts` and the `state()` call. "
        let long = String(repeating: words, count: 40)
        for most in 1100...1300 {
            let s = try shown(CodeWords.end(of: long, most: most))
            XCTAssertTrue(s.hasSuffix("I should rewrite [AUDIT_REPORT.md] to cover [worker/src/alerts.ts] and the [state()] call. "), "\(most): \(s.suffix(120))")
            XCTAssertFalse(s.contains("[ "), "\(most): \(s.prefix(200))")
            XCTAssertFalse(s.contains("`"), "\(most): \(s.prefix(200))")
            XCTAssertTrue(s.hasPrefix("…"))
        }
        XCTAssertEqual(CodeWords.end(of: words), words)
    }

    func testItBeginsAtALineWhenOneIsNear() {
        let long = (1...200).map { "Line \($0) with `code`." }.joined(separator: "\n")
        let end = CodeWords.end(of: long, most: 500)
        XCTAssertNotNil(end.range(of: #"^…Line \d+ with"#, options: .regularExpression), String(end.prefix(40)))
    }

    /// What it reads while it's still being written: the last backtick has no partner yet.
    func testABacktickWithoutAPartnerTurnsNothingAround() throws {
        XCTAssertEqual(try shown("Look at `one` and `two"), "Look at [one] and `two")
        XCTAssertEqual(try shown("A stray ` here\nthen `code` and words\nand `more` words"), "A stray ` here\nthen [code] and words\nand [more] words")
        XCTAssertEqual(try shown("Two ``a ` b`` marks"), "Two [a ` b] marks")
        XCTAssertEqual(try shown("No code **here**"), "No code here")
    }

    func testABlockOfCodeIsCodeAlsoWhileItIsWritten() throws {
        XCTAssertEqual(try shown("Like this:\n```ts\nconst a = `x`\n\n  go()\n```\nThen `b`."), "Like this:\n[const a = `x`]\n\n[  go()]\nThen [b].")
        XCTAssertEqual(try shown("Like this:\n```ts\nconst a = 1"), "Like this:\n[const a = 1]")
        let long = "Start\n```\n" + (1...100).map { "row \($0)" }.joined(separator: "\n") + "\n```\nand `end` here"
        XCTAssertTrue(try shown(CodeWords.end(of: long, most: 200)).hasSuffix("[row 99]\n[row 100]\nand [end] here"))
    }
}
