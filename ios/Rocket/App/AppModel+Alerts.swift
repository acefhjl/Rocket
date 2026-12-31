import Foundation
import UIKit
import RocketCore

/// A job to run again: its endpoint and its own fields.
struct PausedRun {
    var path: String
    var extra: [String: Any]
}

/// Notifications, Lock Screen answers, background check-ins, the banner that ended early, and the cap pause.
extension AppModel {
    func projectName(_ slug: String) -> String { projects.projects.first { $0.slug == slug }?.name ?? slug }

    /// Opens a project on a tab (from a notification).
    func open(_ slug: String, tab: WorkspaceTab) {
        openTabRequest = tab
        openRequest = slug
    }

    private var away: Bool { UIApplication.shared.applicationState != .active }

    /// How a run ended: a notification when Rocket isn't on screen ("done" comes with the preview's picture). Rocket's
    /// computer hears that the owner knows; when it doesn't, it sends the alert itself.
    func tell(slug: String, job: String, _ end: RunEnd) {
        guard !demo, notified.insert("end-\(job)").inserted else { return }
        // Stop is the owner's own doing.
        guard away, !(end.failed && RunEnd.stopped(end.text)) else { Task { await self.told(job) }; return }
        let plan = AlertPlan.ended(project: projectName(slug), slug: slug, job: job, end)
        Task { if await Notifier.shared.post(plan, picture: plan.kind == .done ? PreviewShots.latest(slug) : nil) { await self.told(job) } }
    }

    /// An answer to something the owner asked along the way, when Rocket isn't on screen.
    func tellAnswer(_ slug: String, id: String, text: String) {
        guard !demo, away, notified.insert("said-\(id)").inserted else { return }
        let plan = AlertPlan.answered(project: projectName(slug), slug: slug, id: id, text: text)
        Task { _ = await Notifier.shared.post(plan) }
    }

    /// The owner saw it on this phone (a run's end, or a question), so no alert has to come from Rocket's computer.
    private func told(_ id: String) async { _ = try? await buildComputer.call("POST", "/told/\(id)") }

    /// "Needs you" with Approve / Not now on the Lock Screen. Deleting data only gets "Open Rocket".
    func askIfAway(slug: String, requestId: String, actionHash: String, action: String, deletesData: Bool) {
        guard !demo, notified.insert("ask-\(requestId)").inserted else { return }
        guard away else { Task { await self.told(requestId) }; return }
        let plan = AlertPlan.needsYou(project: projectName(slug), slug: slug, requestId: requestId, action: action, deletesData: deletesData)
        Task {
            if await Notifier.shared.post(plan, info: ["requestId": requestId, "actionHash": actionHash], category: deletesData ? "needs_you_in_app" : nil) { await self.told(requestId) }
        }
    }

    /// "Needs you" for a password or key: it only opens Rocket, where the box is.
    func askForSecretIfAway(slug: String, requestId: String, label: String) {
        guard !demo, notified.insert("ask-\(requestId)").inserted else { return }
        guard away else { Task { await self.told(requestId) }; return }
        let plan = AlertPlan.needsSecret(project: projectName(slug), slug: slug, requestId: requestId, label: label)
        Task { if await Notifier.shared.post(plan, category: "needs_you_in_app") { await self.told(requestId) } }
    }

    /// Approve / Not now from the Lock Screen (Face ID already asked by iOS). Retries once, then always says what happened.
    func answerFromLockScreen(slug: String, requestId: String, actionHash: String, approve: Bool) async {
        let body: [String: Any] = ["approve": approve, "actionHash": actionHash, "fromLockScreen": true]
        var ok = false
        for attempt in 0..<2 {
            if attempt == 1 { _ = await buildComputer.ensureReady(self) }
            if (try? await buildComputer.call("POST", "/approvals/\(requestId)", body)) != nil { ok = true; break }
        }
        await Notifier.shared.post(.approvedFollowUp(project: projectName(slug), slug: slug, requestId: requestId, ok: ok, approved: approve),
                             category: ok ? nil : "needs_you_in_app")
    }

    /// Background check-in (iOS decides when): reads each running job and posts done / didn't work / needs you.
    func checkIn() async {
        guard !demo, !buildComputer.runningJob.isEmpty else { return }
        for (slug, job) in buildComputer.runningJob {
            let r = try? await buildComputer.call("GET", "/jobs/\(job)")
            switch CheckIn.read(r) {
            // The run stays marked until Rocket is open again, when catch-up puts its reply in the chat.
            case .ended(let end): tell(slug: slug, job: job, end)
            case .waiting(let rid, let hash, let action, let deletes): askIfAway(slug: slug, requestId: rid, actionHash: hash, action: action, deletesData: deletes)
            case .needsSecret(let rid, let label): askForSecretIfAway(slug: slug, requestId: rid, label: label)
            case .running, .gone: break
            }
        }
    }

    /// "Go back to last working": the newest checkpoint in this chat that came from a reply that worked.
    func goBackToLastWorking(_ slug: String) async {
        let list = threads[chatKey(slug)] ?? []
        guard let m = list.last(where: { $0.commitSha != nil && !failedReplies.contains($0.id) }) else {
            problem = FriendlyError("There's no earlier working checkpoint in this chat yet.", action: "OK")
            return
        }
        await goBack(slug, to: m)
    }

    /// The Lock Screen banner ended: stopping needs a deliberate tap; Keep going just hides the note.
    func stopLiveBuild(_ slug: String) async {
        if let job = liveStopped.removeValue(forKey: slug) { _ = try? await buildComputer.call("POST", "/jobs/\(job)/stop") }
    }

    /// Carry on after a run hit its own limit: a guided run resumes from its saved step, a chat with a short note.
    func carryOnAfterLimit(_ slug: String) async {
        guard let run = limitPaused.removeValue(forKey: slug) else { return }
        if CapPause.resumesJob(path: run.path) {
            await startJob(slug, run.path, run.extra, say: CapPause.carryOn)
        } else {
            await sendChat(CapPause.carryOn, slug: slug, milestoneId: currentChat(slug)?.milestoneId)
        }
    }
}

// MARK: Alerts with Rocket closed

/// Rocket's computer sends these itself, through Apple, to the "Rocket alerts" page on the Home Screen (alerts.ts).
struct AlertSetup: Codable, Equatable {
    /// A phone gets them.
    var on: Bool
    /// What Apple said last time, when it wasn't yes.
    var problem: String?

    static var saved: AlertSetup? {
        get { LaunchOptions.demo ? nil : UserDefaults.standard.data(forKey: "alertSetup").flatMap { try? JSONDecoder().decode(AlertSetup.self, from: $0) } }
        set { if !LaunchOptions.demo { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "alertSetup") } }
    }
    init(on: Bool, problem: String? = nil) { self.on = on; self.problem = problem }
    init(_ r: [String: Any]) { on = r["on"] as? Bool ?? false; problem = r["problem"] as? String }
}

extension AppModel {
    func openAlertSettings() {
        settingsPage = .notifications
        settingsOpen = true
        Task { await loadAlerts() }
    }

    func loadAlerts() async {
        guard !demo, await buildComputer.ensureReady(self), let r = try? await buildComputer.call("GET", "/alerts") else { return }
        alerts = AlertSetup(r)
    }

    /// The page to put on the Home Screen, with this phone's own link.
    func alertsLink() async -> URL? {
        guard await buildComputer.ensureReady(self) else { return nil }
        do { return (try await buildComputer.call("POST", "/alerts/link")["url"] as? String).flatMap(URL.init(string:)) }
        catch let f as FriendlyError where f.detail.contains("HTTP 404") {
            problem = FriendlyError("Rocket’s computer is still getting this version. It does that by itself when nothing is running. Try again in a few minutes.", action: "OK")
        } catch { show(error) }
        return nil
    }

    /// True when Apple took it.
    func testAlert() async -> Bool {
        guard await buildComputer.ensureReady(self), let r = try? await buildComputer.call("POST", "/alerts/test") else { return false }
        alerts = AlertSetup(r)
        return r["sent"] as? Bool ?? false
    }

    func alertsOff() async {
        guard await buildComputer.ensureReady(self), let r = try? await buildComputer.call("POST", "/alerts/off") else { return }
        alerts = AlertSetup(r)
    }
}
