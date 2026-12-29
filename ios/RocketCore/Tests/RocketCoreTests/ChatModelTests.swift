import XCTest
@testable import RocketCore

/// A model picked in one chat is that chat's own; older chats get the one back that they really worked with.
final class ChatModelTests: XCTestCase {
    private func at(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }
    private func reply(_ s: String, ms: Int?, aside: Bool? = nil) -> ChatMessage {
        ChatMessage(threadId: "t", parentId: nil, role: .assistant, provenance: .agent, text: "Done.", createdAt: at(s), workedMs: ms, aside: aside)
    }
    private func asked(_ s: String) -> ChatMessage {
        ChatMessage(threadId: "t", parentId: nil, role: .owner, provenance: .owner, text: "Continue.", createdAt: at(s))
    }
    private let retold = "551ded1d-0000-4000-8000-000000000001", audit = "0fd1d511-0000-4000-8000-000000000002", stopped = "3eabfeec-0000-4000-8000-000000000003"

    /// 29 December: the chat worked with GPT for days. DeepSeek was picked in another chat, and one "Continue." here
    /// went to it by mistake and was stopped.
    func testAChatGetsTheModelBackThatWroteItsLatestReply() {
        let uses = ChatModels.parse(Data("""
        {"at":"2026-12-27T22:38:00Z","job":"\(retold)","model":"gpt-6.3-astra","usd":0.1,"usage":{"input":1}}
        {"at":"2026-12-27T23:54:05Z","job":"\(retold)","model":"gpt-6.3-astra","usd":0.1}
        {"at":"2026-12-27T23:54:14Z","job":"names","model":"tiny","usd":0.1}
        not a line
        {"at":"2026-12-28T01:35:35Z","job":"\(audit)","model":"deepseek-ai/deepseek-v4.1-flash-1214","usd":0}
        {"at":"2026-12-29T03:37:03Z","job":"\(stopped)","model":"deepseek-ai/deepseek-v4.1-flash-1214","usd":0}
        """.utf8))
        XCTAssertEqual(uses.count, 5)
        let chat = [asked("2026-12-27T22:37:14Z"), reply("2026-12-27T23:54:17Z", ms: 4_624_387), asked("2026-12-29T03:36:52Z")]
        let last = ChatModels.lastReply(chat)
        XCTAssertEqual(last?.id, chat[1].id)
        XCTAssertEqual(ChatModels.wrote(last!, uses: uses), "gpt-6.3-astra")
    }

    /// Two projects at the same time, each with its own model.
    func testAnotherProjectsRunIsNotMixedUp() {
        let uses = [
            ChatModels.Use(at: at("2026-12-29T03:42:45Z"), job: audit, model: "slow"), .init(at: at("2026-12-29T03:49:14Z"), job: audit, model: "slow"),
            .init(at: at("2026-12-29T03:46:57Z"), job: stopped, model: "quick"), .init(at: at("2026-12-29T03:47:19Z"), job: stopped, model: "quick"),
        ]
        XCTAssertEqual(ChatModels.wrote(reply("2026-12-29T03:49:22Z", ms: 403_977), uses: uses), "slow")
        XCTAssertEqual(ChatModels.wrote(reply("2026-12-29T03:47:19Z", ms: 34_833), uses: uses), "quick")
        XCTAssertNil(ChatModels.wrote(reply("2026-12-20T03:47:19Z", ms: 34_833), uses: uses))
    }

    func testOnlyARealReplyCounts() {
        XCTAssertNil(ChatModels.lastReply([asked("2026-12-29T03:36:52Z")]))
        XCTAssertNil(ChatModels.lastReply([reply("2026-12-29T03:36:52Z", ms: nil), reply("2026-12-29T03:36:52Z", ms: 5, aside: true)]))
    }

    func testTheModelIsFoundUnderThePickersId() {
        let ids = ["claude-sonnet-5-thinking", "gpt-6.3-astra", "fly/abc/deepseek-ai/deepseek-v4.1-flash-1214", "fly/abc/gpt-6.3-astra"]
        XCTAssertEqual(ChatModels.find("gpt-6.3-astra", in: ids), "gpt-6.3-astra")
        XCTAssertEqual(ChatModels.find("deepseek-ai/deepseek-v4.1-flash-1214", in: ids), "fly/abc/deepseek-ai/deepseek-v4.1-flash-1214")
        XCTAssertEqual(ChatModels.find("claude-sonnet-5", in: ids), "claude-sonnet-5-thinking")
        XCTAssertNil(ChatModels.find("gone-1", in: ids))
    }

    func testAChatKeepsItsModelInTheSavedList() throws {
        var c = ChatThread(id: "a", projectSlug: "p", title: "A")
        XCTAssertNil(c.pick)
        c.pick = ChatPick(model: "gpt-6.3-astra", thinking: "High")
        let d = try JSONCoding.encoder.encode(ChatsFile(chats: [c]))
        XCTAssertTrue(String(decoding: d, as: UTF8.self).contains("gpt-6.3-astra"))
        XCTAssertEqual(try JSONCoding.decoder.decode(ChatsFile.self, from: d).chats[0].pick, c.pick)
    }
}
