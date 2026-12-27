import XCTest
@testable import RocketCore

/// The top of the screen and the line over the steps say what the AI is working on.
final class WorkTitleTests: XCTestCase {
    private func reply(_ title: String?) -> ChatMessage {
        ChatMessage(threadId: "c", parentId: nil, role: .assistant, provenance: .agent, text: "ok", title: title)
    }
    private let asked = ChatMessage(threadId: "c", parentId: nil, role: .owner, provenance: .owner, text: "Now what.")

    func testItChangesWithEveryRequest() {
        let chat = [asked, reply("Clone CultivationMMO"), asked, reply("Fix the file picker"), asked]
        XCTAssertEqual(WorkTitle.current(running: true, live: "Fix movement in Yellow", chat: chat), "Fix movement in Yellow")
        // A new run that has no title yet doesn't wear the last one's.
        XCTAssertNil(WorkTitle.current(running: true, live: nil, chat: chat))
        XCTAssertEqual(WorkTitle.current(running: false, live: nil, chat: chat), "Fix the file picker")
        // The newest reply counts: an older title would be about something else.
        XCTAssertNil(WorkTitle.current(running: false, live: nil, chat: chat + [reply(nil)]))
        XCTAssertNil(WorkTitle.current(running: false, live: nil, chat: []))
    }

    func testTheTopKeepsTheAppsName() {
        XCTAssertEqual(WorkTitle.top(app: "Cultivationmmo", task: "Fix movement in Yellow", word: "Working", quiet: false),
                       .init(title: "Fix movement in Yellow", app: "Cultivationmmo", word: "Working"))
        XCTAssertEqual(WorkTitle.top(app: "Cultivationmmo", task: "Fix movement in Yellow", word: "Up to date", quiet: true),
                       .init(title: "Fix movement in Yellow", app: "Cultivationmmo", word: nil))
        XCTAssertEqual(WorkTitle.top(app: "Cultivationmmo", task: nil, word: "Up to date", quiet: true),
                       .init(title: "Cultivationmmo", app: nil, word: "Up to date"))
    }

    func testDoneSaysHowLong() {
        XCTAssertEqual(WorkTitle.done(ms: 411_000), "Done in " + StepLines.duration(411))
        XCTAssertEqual(WorkTitle.done(ms: 300), "Done")
        XCTAssertEqual(WorkTitle.done(ms: nil), "Done")
    }

    func testTitlesComeFromTheSavedChatAndTheComputer() throws {
        let line = #"{"id":"m1","thread_id":"c","role":"assistant","provenance":"agent","text":"ok","created_at":"2026-12-27T02:15:00Z","worked_ms":411000,"title":"Fix movement in Yellow"}"#
        XCTAssertEqual(try JSONCoding.decoder.decode(ChatMessage.self, from: Data(line.utf8)).title, "Fix movement in Yellow")
        // Chats from before have none.
        let old = line.replacingOccurrences(of: #","title":"Fix movement in Yellow""#, with: "")
        XCTAssertNil(try JSONCoding.decoder.decode(ChatMessage.self, from: Data(old.utf8)).title)
        let runs = LiveRun.list([["id": "j1", "slug": "new-app", "kind": "quick", "title": "Fix movement in Yellow"], ["id": "j2", "slug": "shop", "kind": "quick", "title": NSNull()]])
        XCTAssertEqual(runs.map(\.title), ["Fix movement in Yellow", nil])
    }
}
