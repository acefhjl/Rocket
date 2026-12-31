import SwiftUI
import RocketCore

/// How one app is doing, in the words the whole app uses. "Needs you" only when a question or the last reply really waits for an answer.
extension AppModel {
    struct AppState: Equatable {
        var word: String
        var pulse: Pulse? = nil
        /// Nothing is going on, so its word can be left out where there's something better to say.
        var quiet = false
    }

    /// Questions the AI is waiting on (Ask First, deleting data, paying).
    func openQuestions(_ slug: String) -> [WorkerEvent] {
        guard let job = buildComputer.runningJob[slug] else { return [] }
        return (buildComputer.events[slug] ?? []).filter { $0.jobId == job && $0.type == "needs_answer" }
    }

    func state(of slug: String) -> AppState {
        if buildComputer.runningJob[slug] != nil {
            if !openQuestions(slug).isEmpty || waitsForSecret(slug) { return AppState(word: "Needs you", pulse: .need) }
            return AppState(word: buildComputer.isBuilding(slug) ? "Building" : "Working", pulse: .busy)
        }
        if limitPaused[slug] != nil { return AppState(word: "Paused", pulse: .need) }
        // A box for a password or key is still open in the chat.
        if !secretAsks(slug).isEmpty { return AppState(word: "Needs you", pulse: .need) }
        // The last reply left work open, or waits for an answer: then nothing is "up to date".
        if let last = visibleThread(slug).last, last.role == .assistant, let ending = last.ending.flatMap(RunEnding.init) {
            if failedReplies.contains(last.id), RunEnd.stopped(last.text) { return AppState(word: "Stopped", quiet: true) }
            if ending == .needsOwner { return AppState(word: "Needs you", pulse: .need) }
            if ending == .unfinished { return AppState(word: "Not finished", pulse: .need) }
        }
        if published[slug] != nil { return AppState(word: "On the web") }
        return AppState(word: "Up to date", quiet: true)
    }

    /// What this app is being worked on for right now, or what the open chat's newest reply was about.
    func workTitle(_ slug: String) -> String? {
        let bc = buildComputer, job = bc.runningJob[slug]
        // A plan step is called what it's called in the plan.
        let step = job.map { bc.buildJobs.contains($0) } == true ? roadmap(for: slug).milestones.first { $0.status == .inProgress }?.title : nil
        return WorkTitle.current(running: job != nil, live: job.flatMap { bc.jobTitles[$0] } ?? step, chat: threads[chatKey(slug)] ?? [])
    }

    /// Where a running app is, in one line: "Building the page reader · 3 of 8 done".
    func whereItIs(_ slug: String) -> String? {
        buildComputer.runningJob[slug].flatMap { buildComputer.runs[$0]?.progress?.line }
    }

    /// Fuel is nearly gone (the gauge at the top turns amber).
    var fuelLow: Bool { (prepaidFuel.fraction ?? 1) <= 0.1 || keyBalance?.warning() != nil }

    /// The one thing worth knowing before you send, if there is one.
    var quietWarning: String? {
        keyBalance?.warning() ?? (BuildComputer.machineURLSet ? nil : e2bCredit.warning) ?? spendGap
    }
}
