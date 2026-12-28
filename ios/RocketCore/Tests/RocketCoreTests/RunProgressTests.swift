import XCTest
@testable import RocketCore

/// 27 Dec: "Should be able to tell where the … it's at … half the shit is blacked out, shit isn't showing, then it'll show,
/// then go back to not showing."
final class RunProgressTests: XCTestCase {
    private func tool(_ about: String?, _ cmd: String = "npm test", out: String? = nil) -> ChatStep {
        ChatStep(kind: "tool", name: "bash", ok: true, target: cmd, about: about, input: cmd, output: out)
    }

    // MARK: Where it is

    func testProgressReadsWhatTheComputerSends() {
        let p = RunProgress(["type": "progress", "now": "Building the page reader", "parts": [["title": "Library", "state": "done"], ["title": "Reader", "state": "doing"], ["title": "Export", "state": "something new"], ["title": ""]]] as [String: Any])
        XCTAssertEqual(p, RunProgress(now: "Building the page reader", parts: [RunPart("Library", .done), RunPart("Reader", .doing), RunPart("Export")]))
        XCTAssertEqual(p?.line, "Building the page reader · 1 of 3 done")
        XCTAssertEqual(RunProgress(now: "Testing", parts: []).line, "Testing")
        XCTAssertNil(RunProgress(["parts": []] as [String: Any]))
        XCTAssertNil(RunProgress(nil as Any?))
    }

    func testAShortListIsShownWhole() {
        let parts = [RunPart("A", .done), RunPart("B", .done), RunPart("C", .doing), RunPart("D")]
        XCTAssertEqual(RunProgress.rows(parts), parts.map(RunProgress.Row.part))
    }

    func testALongListAlwaysShowsThePartItsOn() {
        let parts = (1...5).map { RunPart("done \($0)", .done) } + [RunPart("six"), RunPart("seven", .doing)] + (8...14).map { RunPart("\($0)") }
        let rows = RunProgress.rows(parts)
        XCTAssertLessThanOrEqual(rows.count, 7)
        XCTAssertEqual(rows.first, .finished(5))
        XCTAssertTrue(rows.contains(.part(RunPart("seven", .doing))))
        // In the order they come, and every part is counted.
        XCTAssertEqual(rows, [.finished(5), .part(RunPart("six")), .part(RunPart("seven", .doing)), .part(RunPart("8")), .part(RunPart("9")), .part(RunPart("10")), .later(4)])
        // Nearly finished: nothing is left out.
        let end = (1...8).map { RunPart("\($0)", .done) } + [RunPart("last", .doing)]
        XCTAssertEqual(RunProgress.rows(end), [.finished(8), .part(RunPart("last", .doing))])
    }

    func testWhatItsDoingNow() {
        XCTAssertEqual(StepLines.doing(tool: "bash", about: "Testing the reader on an iPhone", target: "cd x && y"), "Testing the reader on an iPhone")
        XCTAssertEqual(StepLines.doing(tool: "edit_file", about: nil, target: "ios/App/LibraryView.swift"), "Writing LibraryView.swift")
        XCTAssertEqual(StepLines.doing(tool: "milestone_status", about: nil, target: nil), "Updating the plan")
        let at = 1_798_400_000_000.0
        XCTAssertEqual(RunNow(["name": "wait", "about": "Waiting for “Testing on an iPhone”", "at": at] as [String: Any]), RunNow(text: "Waiting for “Testing on an iPhone”", since: Date(timeIntervalSince1970: at / 1000)))
        XCTAssertNil(RunNow(nil as Any?))
    }

    /// The rows of the 27 December screenshots, which all began with "Ran cd CultivationMMO; cat …".
    func testACommandIsSaidInPlainWords() {
        let did: [String: String] = [
            "cd CultivationMMO; cat ios/App/ReaderView.swift | head -80": "Looked through the code",
            "cd CultivationMMO && git log --oneline -5": "Looked through the code",
            "sed -n 1,80p App.swift": "Looked through the code",
            "sed -i 's/a/b/' App.swift": "Changed the code",
            "cd app && python3 - <<'EOF'\nopen('x','w').write('y')\nEOF": "Changed the code",
            "cd CultivationMMO; gh run view 123 --json status": "Checked GitHub’s Mac",
            "cd worker && npx vitest run": "Ran the tests",
            "xcodebuild test -scheme App": "Ran the tests",
            "xcodebuild -scheme App build": "Built the app",
            "npm ci": "Installed what it needs",
            "git add -A && git commit -m x && git push origin main": "Sent the code to GitHub",
            "sleep 60": "Waited for something slow",
            "echo hi": "Worked on Rocket’s computer",
        ]
        for (cmd, words) in did { XCTAssertEqual(StepLines.line(tool(nil, cmd)).words, words, cmd) }
        XCTAssertEqual(StepLines.line(tool("Testing the reader", "npm test")).words, "Testing the reader")
        XCTAssertEqual(StepLines.line(ChatStep(kind: "tool", name: "write_file", target: "src/deep/App.tsx")).detail, "App.tsx")
        XCTAssertNil(StepLines.line(ChatStep(kind: "tool", name: "milestone_status", target: "2f1c")).detail)
    }

    // MARK: Steps that stay

    func testReadingTheListBackNeverTakesAnythingAway() {
        var live = LiveSteps()
        let long = String(repeating: "x", count: 3000)
        live.add(ChatStep(kind: "thought", text: "First " + long), no: 0)
        live.add(tool("Testing", out: long), no: 1)
        live.add(ChatStep(kind: "note", text: "Half done"), no: 2)
        // One arrives while the list is on its way.
        live.add(tool("Building"), no: 3)
        // The computer has shortened its oldest ones.
        live.read([ChatStep(kind: "thought", text: "First xx…"), tool("Testing", out: "…x"), ChatStep(kind: "note", text: "Half done")], total: 3)
        XCTAssertEqual(live.items.map(\.id), [0, 1, 2, 3])
        XCTAssertEqual(live.items[0].step.text?.count, 3006)
        XCTAssertEqual(live.items[1].step.output?.count, 3000)
        XCTAssertEqual(live.items[3].step.about, "Building")
    }

    func testStepsMissedMeanwhileComeIn() {
        var live = LiveSteps()
        live.add(tool("One"), no: 0)
        live.read([tool("One"), tool("Two"), tool("Three")], total: 3)
        // The same step again, by its event: not twice.
        live.add(tool("Three"), no: 2)
        live.add(tool("Four"), no: 3)
        XCTAssertEqual(live.items.compactMap(\.step.about), ["One", "Two", "Three", "Four"])
        // Out of order (two connections for a moment).
        live.add(tool("Six"), no: 5)
        live.add(tool("Five"), no: 4)
        XCTAssertEqual(live.items.map(\.id), Array(0...5))
    }

    func testAVeryLongRunKeepsWhatThisPhoneHas() {
        var live = LiveSteps()
        for i in 0..<10 { live.add(tool("\(i)"), no: i) }
        live.read((5..<12).map { tool("\($0)") }, total: 12)
        XCTAssertEqual(live.items.map(\.id), Array(0..<12))
    }

    func testAnOlderComputerThatSendsNoNumbers() {
        var live = LiveSteps()
        live.add(tool("One"), no: nil)
        live.add(ChatStep(kind: "thought", text: "<!-- -->"), no: nil)
        live.add(tool("Two"), no: nil)
        XCTAssertEqual(live.items.map(\.id), [0, 1])
        live.read([tool("One"), tool("Two"), tool("Three")], total: nil)
        XCTAssertEqual(live.items.compactMap(\.step.about), ["One", "Two", "Three"])
        // Once numbered, an unnumbered one is nothing the computer keeps.
        live.add(tool("Four"), no: 3)
        live.add(tool("stray"), no: nil)
        XCTAssertEqual(live.items.count, 4)
    }

    // MARK: The plan

    private func step(_ title: String, _ status: MilestoneStatus, _ updated: TimeInterval = 0) -> Milestone {
        Milestone(id: title, position: 0, title: title, description: "", status: status, updatedAt: Date(timeIntervalSince1970: updated))
    }

    func testOnlyTheStepItsOnSaysBuilding() {
        let steps = [step("Library", .done)] + (1...7).map { step("Step \($0)", .inProgress, 1000) } + [step("Reader", .inProgress, 5000), step("Export", .pending)]
        XCTAssertEqual(PlanNow.building(steps, doing: "step 3", since: nil), "Step 3")
        XCTAssertEqual(PlanNow.building(steps, doing: "The reader", since: nil), "Reader")
        // The AI hasn't said: the one it marked in this run.
        XCTAssertEqual(PlanNow.building(steps, doing: nil, since: Date(timeIntervalSince1970: 4000)), "Reader")
        // It marked none: nothing is claimed.
        XCTAssertNil(PlanNow.building(steps, doing: nil, since: Date(timeIntervalSince1970: 9000)))
        XCTAssertEqual(PlanNow.building([step("Only", .inProgress)], doing: nil, since: nil), "Only")
        XCTAssertNil(PlanNow.building([step("Later", .pending)], doing: nil, since: nil))
        XCTAssertEqual(PlanNow.summary(steps), "1 of 10 done · 8 started")
        XCTAssertEqual(PlanNow.summary([step("A", .done)]), "1 of 1 done")
    }

    // MARK: A newer Rocket

    func testANewerVersionIsNoticed() {
        let release: [String: Any] = ["name": "Rocket - build 261", "assets": [["name": "Rocket.ipa"]]]
        XCTAssertEqual(NewerVersion.read(release, current: "254")?.build, 261)
        XCTAssertNil(NewerVersion.read(release, current: "261"))
        XCTAssertNil(NewerVersion.read(release, current: "300"))
        // Being replaced right now, or no answer: nothing is said. A build made by hand (1) never asks.
        XCTAssertNil(NewerVersion.read(["name": "Rocket - build 261", "assets": []], current: "254"))
        XCTAssertNil(NewerVersion.read(["message": "Not Found"], current: "254"))
        XCTAssertNil(NewerVersion.read(nil, current: "254"))
        XCTAssertNil(NewerVersion.read(release, current: "1"))
    }

    // MARK: In the chat

    func testAnAnswerOnTheWayIsNotTheReply() throws {
        let json = #"{"id":"a","thread_id":"t","role":"assistant","provenance":"agent","text":"Three parts are left.","aside":true,"parts":[{"title":"Reader","state":"done"}],"created_at":"2026-12-28T00:00:00Z"}"#
        let answer = try JSONCoding.decoder.decode(ChatMessage.self, from: Data(json.utf8))
        XCTAssertEqual(answer.aside, true)
        XCTAssertEqual(answer.parts, [RunPart("Reader", .done)])
        let chat = [
            ChatMessage(id: "q", threadId: "t", parentId: nil, role: .owner, provenance: .owner, text: "Build it all"),
            ChatMessage(id: "s", threadId: "t", parentId: nil, role: .owner, provenance: .owner, text: "Steering: so?"),
            answer,
        ]
        let reply = ChatMessage(id: "r", threadId: "t", parentId: nil, role: .assistant, provenance: .agent, text: "Done.", title: "Build Retold")
        // The title at the top stays the work's own; asking again takes the whole of it.
        XCTAssertEqual(WorkTitle.current(running: false, live: nil, chat: chat + [reply, answer]), "Build Retold")
        XCTAssertEqual(OwnerWords.question(before: "r", in: chat + [reply])?.ids, ["q", "s", "a", "r"])
        XCTAssertEqual(OwnerWords.question(before: "r", in: chat + [reply])?.text, "Build it all\n\nso?")
    }
}
