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
    /// Looks during which Rocket was in the background for ten minutes.
    var away: Set<Int> = []
    private var looks = 0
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
                                 sleep: { self.looks += 1; self.clock += self.away.contains(self.looks) ? 600 : $0 }, now: { Date(timeIntervalSince1970: self.clock) })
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

    /// 26 December: the chat stayed on "Updating your computer". Leaving Rocket lets the computer sleep, which cuts an
    /// update off, and it was only asked for once.
    @Test func anUpdateCutOffBySleepIsAskedForAgain() async {
        let c = Computer(takes: [nil, 40])
        c.away = [3]
        #expect(await c.run() == .updated)
        #expect(c.asks == 2)
        #expect(c.clock < 600 + 100)
    }

    @Test func aQuietComputerIsNotAskedAgainWhileItMayJustBeSlow() async {
        let c = Computer(takes: [100])
        #expect(await c.run() == .updated)
        #expect(c.asks == 1)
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
        #expect(c.asks == 1)
        #expect(c.clock < 125)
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
        let c = Computer(takes: [nil, 30])
        c.away = [1, 4, 7]
        #expect(await c.run() == .updated)
        #expect(c.asks == 2)
    }

    /// The owner closed and reopened Rocket, and waited for the same failing update all over again.
    @Test func aFailedUpdateIsNotWaitedForEachTimeRocketOpens() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        let mark = ComputerUpdate.failed("new", at: t)
        #expect(ComputerUpdate.due("new", failed: nil))
        #expect(!ComputerUpdate.due("new", failed: mark, now: t.addingTimeInterval(60)))
        #expect(ComputerUpdate.due("new", failed: mark, now: t.addingTimeInterval(3700)))
        #expect(ComputerUpdate.due("newer", failed: mark, now: t.addingTimeInterval(60)))
        #expect(ComputerUpdate.due("new", failed: "nonsense", now: t))
    }

    @Test func readsWhatTheComputerSays() {
        #expect(ComputerVersion(["commit": "a"]) == ComputerVersion(commit: "a"))
        #expect(ComputerVersion(["commit": "a", "update": ["state": "running"]]).update == .running)
        #expect(ComputerVersion(["commit": "a", "update": ["state": "failed", "error": "x"]]).update == .failed("x"))
        #expect(ComputerVersion(["commit": "a", "update": ["state": "idle"]]).update == .idle)
    }
}
