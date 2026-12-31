import XCTest
@testable import RocketCore

final class VaultTests: XCTestCase {
    private let state: [String: Any] = [
        "type": "vault",
        "items": [
            ["name": "TELEGRAM_BOT_TOKEN", "label": "Telegram bot token", "kind": "secret", "at": "2026-12-31T00:58:43.120Z"],
            ["name": "LEAGUE", "label": "League website", "kind": "login", "at": "2026-12-30T10:00:00.000Z", "site": "league.example", "user": "coach@club.example"],
            ["name": "WEATHER_API_KEY", "label": "Weather key", "kind": "secret", "at": "nonsense"],
            ["label": "No name"], "nonsense",
        ],
        "asks": [
            ["id": "a1", "slug": "club-scores", "threadId": "c2", "name": "MAPS_KEY", "label": "Maps key", "kind": "secret", "why": "To show where a match is.", "at": "2026-12-31T00:58:43.120Z",
             "where": "https://maps.example/keys"],
            ["id": "a2", "slug": "club-scores", "name": "LEAGUE_CODE", "label": "Sign-in code", "kind": "secret", "why": "", "once": true, "where": "javascript:alert(1)"],
            ["id": "a3"],
        ],
    ]

    func testReadsWhatTheComputerSends() throws {
        let v = try XCTUnwrap(Vault(state))
        XCTAssertEqual(v.items.map(\.name), ["TELEGRAM_BOT_TOKEN", "LEAGUE", "WEATHER_API_KEY"])
        XCTAssertEqual(try XCTUnwrap(v.items[0].savedAt).timeIntervalSince1970, 1_798_678_723.12, accuracy: 0.01)
        XCTAssertNil(v.items[2].savedAt)
        XCTAssertEqual(v.asks.map(\.id), ["a1", "a2"])
        XCTAssertEqual(v.asks[0].threadId, "c2")
        XCTAssertEqual(v.asks[0].page?.absoluteString, "https://maps.example/keys")
        // The first chat's id is the app's own; only a real web page is ever a link.
        XCTAssertEqual(v.asks[1].threadId, "club-scores"); XCTAssertNil(v.asks[1].page); XCTAssertTrue(v.asks[1].once)
        XCTAssertEqual(v.asks.map(\.saved), ["Saved for next time", "Used once and not kept"])
        // Something else (an older computer's answer) is not an empty vault.
        XCTAssertNil(Vault(["error": "no such endpoint"]))
    }

    func testTheListGroupsAndSearches() throws {
        let v = try XCTUnwrap(Vault(state))
        XCTAssertEqual(Vault.Group.allCases.map { "\($0.rawValue) \(v.count($0))" }, ["All 3", "Logins 1", "Secrets 2"])
        XCTAssertEqual(v.list().map(\.title), ["league.example", "Telegram bot token", "Weather key"])
        XCTAssertEqual(v.list().map(\.subtitle), ["coach@club.example", "TELEGRAM_BOT_TOKEN", "WEATHER_API_KEY"])
        XCTAssertEqual(v.list(.logins).map(\.letter), ["L"])
        XCTAssertEqual(v.list(.secrets, matching: " bot token ").map(\.name), ["TELEGRAM_BOT_TOKEN"])
        XCTAssertEqual(v.list(.secrets, matching: "coach"), [])
        XCTAssertEqual(v.list(matching: "weather_api").map(\.name), ["WEATHER_API_KEY"])
        XCTAssertEqual(VaultItem(name: "GITHUB", label: "GitHub", kind: .login, site: "www.github.com").letter, "G")
    }

    func testWhatWasPasted() {
        XCTAssertEqual(Vault.clean("  abc-123 \n"), "abc-123")
        XCTAssertEqual(Vault.lines("abc-123\n"), 1)
        XCTAssertEqual(Vault.lines("-----BEGIN KEY-----\nab\ncd\n-----END KEY-----\n"), 4)
    }

    /// The message that goes on with the work names what was saved. It must reach the AI as written: "secret …" and
    /// "password …" are also how a real one looks to the scrubber.
    func testTheMessageAfterSavingStaysWhole() {
        for label in ["Telegram bot token", "Client secret", "GitHub password", "Database password", "Stripe secret key", "OpenAI API key", "Secret", "Password"] {
            let say = SecretAsk(id: "1", slug: "s", threadId: "s", name: "X", label: label).goOn
            XCTAssertEqual(SecretScrubber.scrub(say), say)
        }
    }

    func testAlertsAndCheckIn() {
        let a = AlertPlan.needsSecret(project: "Club Scores", slug: "club-scores", requestId: "r1", label: "Telegram bot token")
        XCTAssertEqual(a.title, "Club Scores needs you")
        XCTAssertEqual(a.body, "Rocket needs this from you: Telegram bot token. Open the chat to add it safely.")
        XCTAssertEqual(CheckIn.read(["status": "running", "waiting": ["requestId": "r1", "action": "Telegram bot token", "deletesData": false, "secret": true]]),
                       .needsSecret(requestId: "r1", label: "Telegram bot token"))
        XCTAssertEqual(StepLines.doing(tool: "ask_secret", about: nil, target: "Telegram bot token"), "Needs this from you: Telegram bot token")
        let step = StepLines.line(ChatStep(kind: "tool", name: "ask_secret", ok: true, target: "Telegram bot token"))
        XCTAssertEqual(step.words, "Asked you for"); XCTAssertEqual(step.detail, "Telegram bot token")
    }
}
