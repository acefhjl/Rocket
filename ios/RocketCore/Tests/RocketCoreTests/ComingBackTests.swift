import XCTest
@testable import RocketCore

/// 27 Dec: the AI worked all night with Rocket closed, and in the morning the app said "128K", "100% full" and "Done".
final class ComingBackTests: XCTestCase {
    private let astra = "fly/c1/tinb/gpt-6.3-astra"

    private func night() -> KnownModels {
        var k = KnownModels()
        var m = ProviderModel(id: astra, contextLength: 872_000, price: ModelPrice(input: 2, output: 10))
        m.reasoningEfforts = ["low", "high"]
        k.update(connected: ["c1"], answered: ["c1": (.init(wire: "openai", baseURL: "https://gw/c1/v1", name: "Vilao AI"), [m])])
        return k
    }

    func testTheModelsAreStillKnownAfterReopening() throws {
        let k = try JSONDecoder().decode(KnownModels.self, from: JSONEncoder().encode(night()))
        XCTAssertEqual(ChatContext.window(model: astra, listed: k.own + k.fly), 872_000)
        XCTAssertEqual(k.routes["c1"]?.baseURL, "https://gw/c1/v1")
        XCTAssertEqual(ChatContext.fraction(used: 226_000, window: 872_000)!, 0.259, accuracy: 0.001)
    }

    func testAListWithoutTheSizeOrNoAnswerDoesNotTakeItAway() {
        var k = night()
        // Vilao's marketplace didn't answer this time: the list comes without the size and the price.
        k.update(connected: ["c1"], answered: ["c1": (.init(wire: "openai", baseURL: "https://gw/c1/v1", name: "Vilao AI"), [ProviderModel(id: astra)])])
        XCTAssertEqual(k.fly.first?.contextLength, 872_000)
        XCTAssertEqual(k.fly.first?.price?.output, 10)
        XCTAssertEqual(k.fly.first?.reasoningEfforts, ["low", "high"])
        // It didn't answer at all.
        k.update(connected: ["c1"], answered: [:])
        XCTAssertEqual(k.fly.map(\.id), [astra])
        XCTAssertNotNil(k.routes["c1"])
        // No longer connected: gone.
        k.update(connected: [], answered: [:])
        XCTAssertTrue(k.fly.isEmpty && k.routes.isEmpty)
    }

    func testARunThatStoppedHalfwayNeverReadsAsDone() {
        let end = CheckIn.read(["status": "done", "text": "Engine tests **passed**.", "title": "Finish the Retold plan", "ending": "unfinished", "left": "the Mac build and online play"])
        guard case .ended(let e) = end else { return XCTFail("\(end)") }
        let a = AlertPlan.ended(project: "Retold", slug: "retold", job: "j", e)
        XCTAssertEqual(a.title, "Retold: not finished")
        XCTAssertEqual(a.body, "Finish the Retold plan: still open: the Mac build and online play")
        XCTAssertEqual(WorkTitle.ended(e.ending, ms: 8_100_000), "Not finished · " + StepLines.duration(8100))
        XCTAssertEqual(WorkTitle.ended(.needsOwner, ms: nil), "Needs you")
        XCTAssertEqual(WorkTitle.ended(.finished, ms: 411_000), "Done in " + StepLines.duration(411))
        XCTAssertEqual(WorkTitle.ended(nil, ms: 300), "Done")
    }

    func testAlertsSayItInPlainWords() {
        func body(_ e: RunEnd) -> AlertPlan { AlertPlan.ended(project: "Retold", slug: "retold", job: "j", e) }
        XCTAssertEqual(body(RunEnd(failed: false, text: "The **whole** story is in, see [the plan](https://x.y).")).body, "The whole story is in, see the plan.")
        XCTAssertEqual(body(RunEnd(failed: false, text: "Hi", ending: .needsOwner, left: "which color")).title, "Retold needs you")
        XCTAssertEqual(body(RunEnd(failed: true, text: "No money left.", title: "Fix it")).body, "Fix it: No money left.")
    }

    func testAReplyKeepsHowItEnded() throws {
        let d = JSONDecoder(); d.keyDecodingStrategy = .convertFromSnakeCase; d.dateDecodingStrategy = .iso8601
        let line = #"{"id":"a","thread_id":"t","parent_id":null,"role":"assistant","provenance":"agent","text":"x","commit_sha":null,"created_at":"2026-12-27T08:23:00Z","worked_ms":8100000,"ending":"unfinished","left":"the build"}"#
        let m = try d.decode(ChatMessage.self, from: Data(line.utf8))
        XCTAssertEqual(m.ending.flatMap(RunEnding.init), .unfinished)
        XCTAssertEqual(m.left, "the build")
    }

    func testThePartsAddUpToTheRealCount() {
        let p = ChatContext.parts(["instructions": 4_000, "rules": 6_000, "chat": 10_000, "work": 300_000, "tools": 20_000], measured: 534_122, since: 100)
        XCTAssertEqual(p.values.reduce(0, +), 534_222, accuracy: 5)
        XCTAssertLessThan(p["instructions"]!, 8_000)
        XCTAssertEqual(ChatContext.parts([:], measured: 5), [:])
    }
}
