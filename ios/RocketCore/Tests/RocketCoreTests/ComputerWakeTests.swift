import XCTest
@testable import RocketCore

/// Waiting for Rocket's computer to answer: quick when it does, and an end when it doesn't.
@MainActor
final class ComputerWakeTests: XCTestCase {
    private var clock = Date(timeIntervalSince1970: 0)
    private var asks = 0
    private var slow = 0

    /// `answers`: whether it answers at the nth ask; `takes`: how long each ask takes.
    private func wait(takes: Double, answers: @escaping (Int) -> Bool) async throws -> Bool {
        try await ComputerWake.wait(ask: { self.asks += 1; self.clock += takes; return answers(self.asks) },
                                    sleep: { self.clock += $0 }, now: { self.clock }, slow: { self.slow += 1 })
    }

    func testAnswersAtOnce() async throws {
        let ok = try await wait(takes: 0.2) { _ in true }
        XCTAssertTrue(ok); XCTAssertEqual(asks, 1); XCTAssertEqual(slow, 0)
    }

    func testWakesAfterAWhile() async throws {
        let ok = try await wait(takes: 5) { $0 == 4 }
        XCTAssertTrue(ok); XCTAssertEqual(slow, 1)
    }

    /// 27 December: it never answered, and each ask waited its full minute, so "Connecting…" could stay for half an hour.
    func testNeverAnswersEndsSoon() async throws {
        let ok = try await wait(takes: ComputerWake.oneAsk) { _ in false }
        XCTAssertFalse(ok)
        XCTAssertLessThanOrEqual(clock.timeIntervalSince1970, 120)
    }

    /// Refused at once each time (no network): it still gets the whole wait.
    func testRefusedAtOnceKeepsTrying() async throws {
        let ok = try await wait(takes: 0) { $0 == 20 }
        XCTAssertTrue(ok)
    }
}
