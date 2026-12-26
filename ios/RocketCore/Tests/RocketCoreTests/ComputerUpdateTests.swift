import Foundation
import Testing
@testable import RocketCore

/// Rocket's computer in a test: an update takes `takes` seconds unless it's cut off, which leaves the old version running.
@MainActor
private final class Computer {
    var clock = 0.0
    var commit = "old"
    var asks = 0
    /// How long each asked-for update takes; nil: it never finishes (the computer fell asleep in the middle).
    var takes: [Double?]
    var speaks: Bool
    var fails: String?
    private var doneAt: Double?
    private var stopped = true

    init(takes: [Double?], speaks: Bool = false, fails: String? = nil) { self.takes = takes; self.speaks = speaks; self.fails = fails }

    func ask() {
        let t = asks < takes.count ? takes[asks] : nil
        asks += 1
        doneAt = t.map { clock + $0 }
        stopped = t == nil
    }

    func status() -> ComputerVersion? {
        if let d = doneAt, clock >= d { commit = "new" }
        guard speaks else { return ComputerVersion(commit: commit) }
        if let f = fails { return ComputerVersion(commit: commit, update: .failed(f)) }
        return ComputerVersion(commit: commit, update: stopped ? .idle : .running)
    }

    func run() async -> ComputerUpdate.Outcome {
        await ComputerUpdate.run(to: "new", ask: { self.ask() }, status: { self.status() },
                                 sleep: { self.clock += $0 }, now: { Date(timeIntervalSince1970: self.clock) })
    }
}

@MainActor
@Suite("Updating Rocket's computer")
struct ComputerUpdateTests {
    @Test func anUpdateThatWorksIsAskedForOnce() async {
        let c = Computer(takes: [40])
        #expect(await c.run() == .updated)
        #expect(c.asks == 1)
        #expect(c.clock < 50)
    }

    /// 26 December: leaving Rocket during the update let the computer sleep, the update never finished, and the chat
    /// stayed on "Updating your computer" because it was only asked for once.
    @Test func anUpdateCutOffBySleepIsAskedForAgain() async {
        let c = Computer(takes: [nil, 40])
        #expect(await c.run() == .updated)
        #expect(c.asks == 2)
        #expect(c.clock < 130)
    }

    @Test func aComputerThatSaysNothingIsRunningIsAskedAgainAtOnce() async {
        let c = Computer(takes: [nil, 40], speaks: true)
        #expect(await c.run() == .updated)
        #expect(c.asks == 2)
        #expect(c.clock < 50)
    }

    @Test func aSlowUpdateIsLeftToFinish() async {
        let c = Computer(takes: [240], speaks: true)
        #expect(await c.run() == .updated)
        #expect(c.asks == 1)
    }

    @Test func theChatNeverWaitsForLong() async {
        let c = Computer(takes: [])
        #expect(await c.run() == .stillOlder(""))
        #expect(c.asks == 3)
        #expect(c.clock < 180)
    }

    @Test func aFailedUpdateSaysWhy() async {
        let c = Computer(takes: [], speaks: true, fails: "No space left")
        #expect(await c.run() == .stillOlder("No space left"))
        #expect(c.asks == 3)
        #expect(c.clock < 20)
    }

    @Test func aBusyComputerIsLeftAlone() async {
        let out = await ComputerUpdate.run(to: "new", ask: { throw FriendlyError("Rocket is working on something; it updates after.") },
                                           status: { ComputerVersion(commit: "old") }, sleep: { _ in })
        #expect(out == .notNow)
    }

    @Test func timeInAnotherAppDoesNotUseUpTheWait() async {
        let c = Computer(takes: [nil, nil, 30])
        // Every look comes ten minutes after the last: Rocket was in the background in between.
        let out = await ComputerUpdate.run(to: "new", ask: { c.ask() }, status: { c.status() },
                                           sleep: { _ in c.clock += 600 }, now: { Date(timeIntervalSince1970: c.clock) })
        #expect(out == .updated)
    }

    @Test func readsWhatTheComputerSays() {
        #expect(ComputerVersion(["commit": "a"]) == ComputerVersion(commit: "a"))
        #expect(ComputerVersion(["commit": "a", "update": ["state": "running"]]).update == .running)
        #expect(ComputerVersion(["commit": "a", "update": ["state": "failed", "error": "x"]]).update == .failed("x"))
        #expect(ComputerVersion(["commit": "a", "update": ["state": "idle"]]).update == .idle)
    }
}
