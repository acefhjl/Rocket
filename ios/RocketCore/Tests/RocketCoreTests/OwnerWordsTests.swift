import XCTest
@testable import RocketCore

/// Edit and Try again (27 Dec: Edit was gone while the AI worked, and an edited message lost its photos).
final class OwnerWordsTests: XCTestCase {
    private func m(_ id: String, _ role: Role, _ text: String) -> ChatMessage {
        ChatMessage(id: id, threadId: "t", parentId: nil, role: role, provenance: role == .owner ? .owner : .agent, text: text)
    }

    func testWhatIsTypedIsWhatComesBackToEdit() {
        XCTAssertEqual(OwnerWords.typed("make it blue"), "make it blue")
        XCTAssertEqual(OwnerWords.typed(OwnerWords.shown("like this\nplease", photos: 2, files: ["a.pdf"])), "like this\nplease")
        XCTAssertEqual(OwnerWords.typed("Steering: not in yellow\n📎 1 photo"), "not in yellow")
        XCTAssertEqual(OwnerWords.attached("like this\n📎 2 photos\n📎 a.pdf"), ["2 photos", "a.pdf"])
        // The photo itself was the message: the box starts empty.
        XCTAssertEqual(OwnerWords.typed(OwnerWords.shown(OwnerWords.standIn(photos: 1), photos: 1)), "")
        XCTAssertEqual(OwnerWords.typed(OwnerWords.shown(OwnerWords.standIn(photos: 3), photos: 3)), "")
        XCTAssertEqual(OwnerWords.typed(OwnerWords.shown(OwnerWords.standIn(photos: 1, files: ["a.pdf", "b.zip"]), photos: 1, files: ["a.pdf", "b.zip"])), "")
        XCTAssertEqual(OwnerWords.typed("(a.pdf) is wrong\n📎 a.pdf"), "(a.pdf) is wrong")
    }

    func testAMessageAboutTheCanvasStaysAboutIt() {
        let item = CanvasItem(id: "abcdefgh-1", kind: .picture, title: "Scoreboard")
        let sent = CanvasNote.message(about: item, "bigger")
        XCTAssertEqual(OwnerWords.typed(sent + "\n📎 1 photo"), "bigger")
        XCTAssertEqual(OwnerWords.rewritten(sent + "\n📎 1 photo", as: " much bigger "), CanvasNote.message(about: item, "much bigger"))
        XCTAssertEqual(OwnerWords.rewritten("hello", as: "bye"), "bye")
    }

    func testTryAgainAsksEverythingThatWasAsked() {
        let chat = [m("1", .owner, "one"), m("2", .assistant, "ok"), m("3", .owner, "two\n📎 1 photo"), m("4", .owner, "Steering: in blue"), m("5", .assistant, "It didn't work")]
        let q = OwnerWords.question(before: "5", in: chat)
        XCTAssertEqual(q?.text, "two\n\nin blue")
        XCTAssertEqual(q?.from.map(\.id), ["3", "4"])
        XCTAssertEqual(q?.ids, ["3", "4", "5"])
        XCTAssertNil(OwnerWords.question(before: "9", in: chat))
        XCTAssertNil(OwnerWords.question(before: "2", in: [chat[1]]))
    }

    func testAnEditTakesAlongTheReplyThatCameInSince() {
        let chat = [m("1", .owner, "one"), m("2", .owner, "Steering: x"), m("3", .assistant, "Stopped.")]
        XCTAssertEqual(OwnerWords.after("1", in: chat), ["1", "2", "3"])
        XCTAssertEqual(OwnerWords.after("2", in: chat), ["2", "3"])
        XCTAssertEqual(OwnerWords.after("9", in: chat), [])
    }

    func testSearchingTheCanvas() {
        let a = CanvasItem(kind: .note, title: "Season rules", text: "Three points for a win"), b = CanvasItem(kind: .link, title: "Fifa", summary: "Official results", url: "https://www.fifa.com/x")
        XCTAssertTrue(a.matches("points WIN"))
        XCTAssertTrue(a.matches("  "))
        XCTAssertFalse(a.matches("points fifa"))
        XCTAssertTrue(b.matches("fifa.com"))
        XCTAssertTrue(b.matches("official"))
    }
}
