import XCTest
@testable import RocketCore

final class AlertsTests: XCTestCase {
    func testNotificationsGroupPerProjectAndSayWhatToDo() {
        let d = AlertPlan.ended(project: "Club Scores", slug: "club-scores", job: "j1", RunEnd(failed: false, text: "Added the match list."))
        XCTAssertEqual(d.thread, "club-scores"); XCTAssertEqual(d.kind, .done); XCTAssertEqual(d.title, "Club Scores: done")
        let f = AlertPlan.ended(project: "Club Scores", slug: "club-scores", job: "j2", RunEnd(failed: true, text: ""))
        XCTAssertEqual(f.body, "Open Rocket to see why.")
        let said = AlertPlan.answered(project: "Club Scores", slug: "club-scores", id: "m1", text: "**Four** of nine parts are done.")
        XCTAssertEqual(said, AlertPlan(kind: .answer, title: "Club Scores: an answer", body: "Four of nine parts are done.", thread: "club-scores", id: "said-m1"))
        let a = AlertPlan.needsYou(project: "P", slug: "p", requestId: "r", action: "delete table", deletesData: true)
        XCTAssertTrue(a.body.contains("only be approved inside Rocket"))
        XCTAssertEqual(AlertPlan.approvedFollowUp(project: "P", slug: "p", requestId: "r", ok: true, approved: true).body, "Approved, building again.")
        XCTAssertTrue(AlertPlan.approvedFollowUp(project: "P", slug: "p", requestId: "r", ok: false, approved: true).body.hasPrefix("Couldn't reach your build computer"))
        XCTAssertEqual(AlertPlan.ended(project: "P", slug: "p", job: "j", RunEnd(failed: false, text: String(repeating: "x", count: 300))).body.count, 200)
    }

    func testCertificateWarnings() {
        XCTAssertNil(CertificateWarning.message(daysLeft: 31))
        XCTAssertNil(CertificateWarning.message(daysLeft: nil))
        XCTAssertEqual(CertificateWarning.message(daysLeft: 1), "Your signing certificate ends tomorrow. Get a new certificate, then do the Welcome back steps.")
        XCTAssertTrue(CertificateWarning.message(daysLeft: 12)!.contains("in 12 days"))
        XCTAssertEqual(CertificateWarning.step(daysLeft: 20), 30); XCTAssertEqual(CertificateWarning.step(daysLeft: 5), 7); XCTAssertEqual(CertificateWarning.step(daysLeft: 0), 1)
    }

    func testCheckInReadsTheJob() {
        XCTAssertEqual(CheckIn.read(nil), .gone)
        XCTAssertEqual(CheckIn.read(["status": "running"]), .running)
        XCTAssertEqual(CheckIn.read(["status": "done", "text": "Built."]), .ended(RunEnd(failed: false, text: "Built.")))
        XCTAssertEqual(CheckIn.read(["status": "failed", "error": "No"]), .ended(RunEnd(failed: true, text: "No")))
        XCTAssertEqual(CheckIn.read(["status": "running", "waiting": ["requestId": "r", "actionHash": "h", "action": "write file", "deletesData": false]]),
                       .waiting(requestId: "r", actionHash: "h", action: "write file", deletesData: false))
    }

    func testCapPause() {
        XCTAssertTrue(CapPause.resumesJob(path: "/specs/build-all"))
        XCTAssertFalse(CapPause.resumesJob(path: "/quick-build"))
    }
}
