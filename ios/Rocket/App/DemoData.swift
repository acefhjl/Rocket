import Foundation
import UIKit
import RocketCore

/// Demo mode: launched with -demo by the screenshot tests. No network, no keys.
enum LaunchOptions {
    static var args: [String] { ProcessInfo.processInfo.arguments }
    static var demo: Bool { args.contains("-demo") }
    static func value(_ name: String) -> String? {
        guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
    static var screen: String? { value("-screen") }
    /// Whether the app was started to show this screen, true only the first time it's asked: what opens a sheet by itself
    /// mustn't open it again when the page under it comes back.
    @MainActor static func first(_ name: String) -> Bool { screen == name && shown.insert(name).inserted }
    @MainActor private static var shown: Set<String> = []
    static var appearance: String? { value("-appearance") }
    static var phase: String? { value("-phase") }
}

extension AppModel {
    /// Writes down once a second that Rocket is running: ci/look.sh leaves the app and counts them (is it asleep, or not?).
    private static func heartbeat() {
        let file = URL.cachesDirectory.appending(path: "heartbeat")
        Task {
            while true {
                let line = Data("\(Int(Date().timeIntervalSince1970)) \(StayAwake.shared.playing ? "sound" : "quiet")\n".utf8)
                if let h = try? FileHandle(forWritingTo: file) { _ = try? h.seekToEnd(); try? h.write(contentsOf: line); try? h.close() } else { try? line.write(to: file) }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// A run that's going, as it looks some minutes in.
    private func demoRun(_ title: String, minutes: Double, now: String, for secs: Double, steps: [ChatStep], progress: RunProgress? = nil) {
        let run = LiveRunState()
        for (i, s) in steps.enumerated() { run.steps.add(s, no: i) }
        run.now = RunNow(text: now, since: Date().addingTimeInterval(-secs))
        run.progress = progress
        run.tellsNow = true
        buildComputer.runningJob["club-scores"] = "demo-job"
        buildComputer.jobStarted["demo-job"] = Date().addingTimeInterval(-minutes * 60)
        buildComputer.jobTitles["demo-job"] = title
        buildComputer.runs["demo-job"] = run
        // For the test that the chat stays still meanwhile: thinking comes in word by word, and now and then a step.
        guard LaunchOptions.args.contains("-countRows") else { return }
        Task {
            for i in 1... {
                try? await Task.sleep(for: .seconds(0.1))
                run.thought += "word \(i) "
                if i % 20 == 0 { run.thought = ""; run.steps.add(ChatStep(kind: "tool", name: "read_file", ok: true, target: "file\(i).ts"), no: steps.count + i / 20) }
            }
        }
    }

    func loadDemo() {
        user = GitHubUser(login: "2c2bhdhw9z-cell", id: 1, name: "Ben", avatarUrl: nil)
        token = GitHubToken(accessToken: "demo", kind: "app")
        var s = Settings()
        s.builderModel = "claude-sonnet-5"
        s.sourceLimitsConfirmed = true
        if LaunchOptions.screen == "settings-connections" {
            s.connections = [AIConnection.make(.openrouter)]
            s.backupConnection = "openrouter"; s.backupModel = "anthropic/claude-sonnet-5"
            connectionModels = ["openrouter": ["anthropic/claude-sonnet-5", "openai/gpt-5.5"]]
        }
        settings = s
        flyCatalog = .demo
        spentThisMonth = 12.40
        prepaidFuel = PrepaidFuel(lastSeen: 18.40, afterTopUp: 60)
        buildComputer.models = [
            ("claude-sonnet-5", 2, 10), ("claude-sonnet-5-thinking", 2, 10), ("claude-opus-5-5", 5, 25), ("claude-haiku-5-5", 1, 5), ("claude-opus-5", 5, 25), ("claude-opus-5-thinking", 5, 25),
            ("claude-haiku-4-5", 1, 5), ("gpt-6-sol", 2, 10), ("gpt-5.6-terra", 2, 12), ("gemini-4-neon", 3, 15),
            ("deepseek-v4-pro", 1.32, 3.96), ("grok-4.7", 3, 15), ("qwen3.8-max", 1.2, 6), ("kimi-k3", 0.6, 2.5), ("glm-5.4", 0.6, 2.2),
            ("minimax-m3.1-flash", 0.15, 0.6), ("minimax-m3", 0.3, 1.2), ("mimo-v2.6-pro", 0.435, 0.87), ("mimo-v2.6-flash", 0.14, 0.28),
        ].map { ProviderModel(id: $0.0, contextLength: OneProviderCatalog.models[$0.0]?.context ?? 200_000, price: ModelPrice(input: $0.1, output: $0.2), supportsTools: true) }
        let now = Date()
        projects = ProjectsIndex(projects: [
            Project(slug: "club-scores", name: "Club Scores", repo: "rocket-p-club-scores", pinned: true,
                    updatedAt: now.addingTimeInterval(-3600)),
            Project(slug: "grocery-list", name: "Grocery List", repo: "rocket-p-grocery-list",
                    updatedAt: now.addingTimeInterval(-86400), mode: .quick),
            Project(slug: "pixel-runner", name: "Pixel Runner", repo: "rocket-p-pixel-runner",
                    updatedAt: now.addingTimeInterval(-3 * 86400)),
        ])
        roadmaps["club-scores"] = Roadmap(milestones: [
            Milestone(position: 0, title: "Scoreboard home screen",
                      description: "A home screen listing this season's matches with the score of each. Tapping a match opens its details. Done when the list shows real saved matches, not placeholder rows.",
                      glyphWords: "trophy cup", iconName: "trophy", status: .done, doneBy: .system,
                      mockupBrief: "Scoreboard", mockupPaths: ["projects/club-scores/pictures/demo.png"], commitShas: ["a1b2c3d"]),
            Milestone(position: 1, title: "Add a match",
                      description: "A + button opens a form for the two teams, the date and the final score. Saving adds it to the list at once. Done when a saved match is still there after reopening the app.",
                      glyphWords: "plus sign", iconName: "plus.circle", status: .done, doneBy: .system, commitShas: ["d4e5f6a"]),
            Milestone(position: 2, title: "Player stats",
                      description: "Each player gets a page with goals, assists and matches played, worked out from the saved matches. Done when the numbers match the matches entered; nothing is faked with sample numbers.",
                      glyphWords: "bar chart", iconName: "chart.bar", status: .inProgress, threadId: "t1",
                      mockupBrief: "Player page"),
            Milestone(position: 3, title: "Member logins",
                      description: "Club members sign in with an email code, and only members can add or edit matches. Done when a signed-out visitor can read scores but cannot change them.",
                      glyphWords: "key", iconName: "key"),
            Milestone(position: 4, title: "Share a result",
                      description: "A share button on each match makes a tidy picture of the score to send to the group chat.",
                      glyphWords: "paper plane", iconName: "paperplane"),
        ])
        if LaunchOptions.screen == "workspace-effort" {
            settings.builderModel = "gpt-6-sol"
            thinkingPicks["club-scores"] = "High"
        }
        if LaunchOptions.screen == "workspace-bc-failed" {
            buildComputer.status = .failed("Your build computer didn't answer in time. Check your connection, then try again.")
            buildComputer.failureDetail = "setUp: timed out waiting for the build computer to start (60 s)"
        }
        if LaunchOptions.screen == "roadmap-broken", var r = roadmaps["club-scores"] {
            r.milestones[1].specSlug = "add-a-match"
            r.milestones[1].retestFailed = "npm test failed:\nFAIL src/addMatch.test.ts › saving keeps the match after reopening"
            roadmaps["club-scores"] = r
        }
        threads["club-scores"] = [
            ChatMessage(threadId: "club-scores", parentId: nil, role: .owner, provenance: .owner,
                        text: "Make an app for my five-a-side club to keep scores and player stats."),
            ChatMessage(threadId: "club-scores", parentId: nil, role: .assistant, provenance: .agent,
                        text: "Got it. I've looked around and written a plan in five pieces, starting with the scoreboard."),
        ]
        // Home and the chat show Club Scores building, with its live lines (the screens' building state).
        if ["home", "apps", "workspace", "workspace-model-menu", "workspace-steps", "workspace-newer"].contains(LaunchOptions.screen ?? "") {
            demoRun("Add player stats pages", minutes: 11, now: "Checking the player page on an iPhone", for: 4 * 60, steps: DemoData.steps,
                    progress: RunProgress(now: "Building the player pages", parts: [
                        RunPart("Read the saved matches", .done), RunPart("Work out goals and assists", .done), RunPart("Player pages", .doing),
                        RunPart("Link them from the scoreboard"), RunPart("Try it all on an iPhone"),
                    ]))
            buildComputer.buildJobs.insert("demo-job")
            UserDefaults.standard.set(LaunchOptions.screen == "workspace-steps" ? "yes" : "", forKey: "stepsOpen")
            if LaunchOptions.screen == "workspace-newer" { buildComputer.offline = true }
            threads["club-scores"]! += [
                ChatMessage(threadId: "club-scores", parentId: nil, role: .owner, provenance: .owner, text: "Build the player stats next."),
            ]
        }
        // A long run, asked about twice along the way: the first answer is there, the second is on its way.
        if ["workspace-answers", "roadmap-running"].contains(LaunchOptions.screen ?? "") {
            demoRun("Continue building Club Scores", minutes: 94, now: "Testing the league table on an iPhone", for: 7 * 60, steps: DemoData.steps,
                    progress: RunProgress(now: "Fixing the order of teams with the same points", parts: [
                        RunPart("Scoreboard", .done), RunPart("Add a match", .done), RunPart("Player stats", .done), RunPart("Member logins", .done), RunPart("League table", .doing),
                        RunPart("Share a result"), RunPart("Old seasons"), RunPart("Dark mode"), RunPart("The finished app as a file"),
                    ]))
            UserDefaults.standard.set("", forKey: "stepsOpen")
            threads["club-scores"]! += [
                ChatMessage(threadId: "club-scores", parentId: nil, role: .owner, provenance: .owner, text: "Continue and do everything that’s left"),
                ChatMessage(threadId: "club-scores", parentId: nil, role: .owner, provenance: .owner, text: "Steering: how far are you?"),
                ChatMessage(threadId: "club-scores", parentId: nil, role: .assistant, provenance: .agent,
                            text: "Four of nine parts are done: the scoreboard, adding matches, player stats and logins. I’m on the league table now. Teams with the same points swapped places, that’s what I’m fixing.", aside: true),
                ChatMessage(threadId: "club-scores", parentId: nil, role: .owner, provenance: .owner, text: "Steering: will the old seasons be in there too?"),
            ]
            for i in [2, 3, 4] { roadmaps["club-scores"]?.milestones[i].status = .inProgress }
            roadmaps["club-scores"]?.milestones[4].title = "League table"
        }
        // The vault, and a box in the chat: Rocket needs something and waits for it.
        buildComputer.vault = Vault(items: DemoData.vault)
        if ["workspace-secret", "workspace-secret-saved"].contains(LaunchOptions.screen ?? "") {
            let ask = SecretAsk(id: "demo-ask", slug: "club-scores", threadId: "club-scores", name: "TELEGRAM_BOT_TOKEN", label: "Telegram bot token",
                                why: "So the bot can post each result in your group.", page: URL(string: "https://t.me/BotFather"))
            let given = LaunchOptions.screen == "workspace-secret-saved"
            demoRun("Post results to Telegram", minutes: 3, now: given ? "Sending a test message to your group" : "Needs this from you: Telegram bot token", for: 12, steps: Array(DemoData.steps.prefix(3)),
                    progress: RunProgress(now: "Connecting the bot", parts: [RunPart("Write the message for a result", .done), RunPart("Connect the bot", .doing), RunPart("Send one to try it")]))
            UserDefaults.standard.set("", forKey: "stepsOpen")
            threads["club-scores"]! += [ChatMessage(threadId: "club-scores", parentId: nil, role: .owner, provenance: .owner, text: "Post every result in our Telegram group")]
            if given {
                buildComputer.secretAnswers = [SecretAnswer(id: ask.id, slug: ask.slug, label: ask.label, words: ask.saved, saved: true)]
            } else {
                buildComputer.vault.items.removeAll { $0.name == ask.name }
                buildComputer.vault.asks = [ask]
                var ev = WorkerEvent(type: "needs_secret", text: "", jobId: "demo-job")
                ev.requestId = ask.id
                buildComputer.events["club-scores"] = [ev]
            }
        }
        // The run is long over, and its box still waits: a sign-in, whose saved one was refused.
        if LaunchOptions.screen == "workspace-secret-login" {
            buildComputer.vault.asks = [SecretAsk(id: "demo-login", slug: "club-scores", threadId: "club-scores", name: "LEAGUE", label: "League website sign-in", kind: .login,
                                                  why: "To read this season’s fixtures.", site: "fixtures.example", again: true)]
            threads["club-scores"]! += [
                ChatMessage(threadId: "club-scores", parentId: nil, role: .owner, provenance: .owner, text: "Fill in the fixtures from the league’s website"),
                ChatMessage(threadId: "club-scores", parentId: nil, role: .assistant, provenance: .agent,
                            text: "The fixtures page is ready. The league’s website didn’t take the sign-in I have, so it waits for a new one: League website sign-in.",
                            workedMs: 640_000, title: "Fill in the fixtures", ending: "needs_owner"),
            ]
        }
        // A message with a photo that Rocket is working on: it can be edited meanwhile.
        if ["workspace-edit", "workspace-editing"].contains(LaunchOptions.screen ?? ""),
           let table = DemoData.canvas.items.first(where: { $0.id == "demo-table" }), let shot = DemoData.canvasPicture(table) {
            demoRun("Match the league table", minutes: 1, now: "Looking at your picture", for: 20, steps: Array(DemoData.steps.prefix(3)))
            threads["club-scores"] = [
                ChatMessage(threadId: "club-scores", parentId: nil, role: .owner, provenance: .owner, text: "Add a league table"),
                ChatMessage(threadId: "club-scores", parentId: nil, role: .assistant, provenance: .agent, text: "The league table is on the first screen now, under the scoreboard.", workedMs: 95_000, title: "Add a league table"),
                ChatMessage(id: "demo-edit", threadId: "club-scores", parentId: nil, role: .owner, provenance: .owner, text: "Make the table match this\n📎 1 photo"),
            ]
            SentPhotos.hold([shot], for: "demo-edit")
        }
        if LaunchOptions.screen == "workspace-ready" {
            threads["club-scores"]! += [
                ChatMessage(threadId: "club-scores", parentId: nil, role: .owner, provenance: .owner, text: "Build the player stats next."),
                ChatMessage(threadId: "club-scores", parentId: nil, role: .assistant, provenance: .agent,
                            text: "Each player now has a page with goals, assists and matches played, worked out from your saved matches.\n\nSaved as a checkpoint (4be1c0a).",
                            commitSha: "4be1c0a9d2ffffff", workedMs: 411_000, title: "Add player stats pages"),
            ]
        }
        // A long run that stopped with work left, and put screens on the Canvas: two are here, two are still on their way.
        if ["workspace-unfinished", "workspace-scrolled", "workspace-iphone-app", "workspace-no-alerts"].contains(LaunchOptions.screen ?? "") {
            let added = ["Scoreboard", "League table", "Player page", "Settings"].map { ChatStep(kind: "tool", name: "canvas_add", ok: true, target: $0) }
            threads["club-scores"]! += [
                ChatMessage(threadId: "club-scores", parentId: nil, role: .owner, provenance: .owner, text: "Is there anything on the first screen that doesn’t work yet?"),
                ChatMessage(id: "demo-long", threadId: "club-scores", parentId: nil, role: .assistant, provenance: .agent,
                            text: "Three things on the first screen aren’t there yet:\n\n**Goals**: the scoreboard adds them up, but you can’t say who scored.\n\n**The table**: it sorts by points only, so two teams with the same points swap places each time you open it.\n\n**Old matches**: they show for this season. Last season’s matches are saved, but there’s no way to get to them.\n\nThe rest of the screen works with real matches: adding one, changing the score, and taking one away.", workedMs: 64_000, title: "Check the first screen"),
                ChatMessage(threadId: "club-scores", parentId: nil, role: .owner, provenance: .owner, text: "Just do everything in the plan. I’ll test it all at the end, so I don’t have to install it over and over again."),
                ChatMessage(id: "demo-unfinished", threadId: "club-scores", parentId: nil, role: .assistant, provenance: .agent,
                            text: "The scoreboard, the league table, player pages and settings work together in one app now, and all 34 tests pass.\n\nMember logins and sharing a result aren’t built yet.",
                            steps: added, workedMs: 8_100_000, files: [ChatFile(id: "demo-ipa", name: "ClubScores-5.ipa", size: 776_000)], title: "Finish the whole plan",
                            ending: "unfinished", left: "Member logins and sharing a result",
                            parts: [RunPart("Scoreboard", .done), RunPart("League table", .done), RunPart("Player pages", .done), RunPart("Settings", .done), RunPart("Member logins"), RunPart("Share a result")]),
            ]
            if LaunchOptions.screen == "workspace-iphone-app" { iphoneOnly = ["club-scores"] }
            if LaunchOptions.screen == "workspace-no-alerts" {
                demoRun("Add member logins", minutes: 2, now: "Making the login page", for: 40, steps: Array(DemoData.steps.prefix(3)))
            }
        }
        if ["workspace-newer", "settings-newer"].contains(LaunchOptions.screen ?? "") { newer = NewerVersion(build: 412) }
        if LaunchOptions.screen == "settings" { newerLooked = Date() }
        if LaunchOptions.screen == "workspace-stay-awake" { StayAwake.shared.working = true }
        if LaunchOptions.args.contains("-heartbeat") { Self.heartbeat() }
        if LaunchOptions.screen == "workspace-steer" {
            threads["club-scores"]! += [
                ChatMessage(threadId: "club-scores", parentId: nil, role: .owner, provenance: .owner, text: "Build the scoreboard"),
                ChatMessage(threadId: "club-scores", parentId: nil, role: .owner, provenance: .owner, text: "Steering: make the buttons green"),
            ]
        }
        if LaunchOptions.screen == "workspace-quick-list" {
            let mid = roadmaps["club-scores"]?.milestones.first { $0.status == .inProgress }?.id ?? "t1"
            quickLists[mid] = [
                SpecInfo.Step(n: 1, title: "Show each player's goals and games", done: false, changes: "src/App.tsx, src/players.ts", check: "npm test"),
                SpecInfo.Step(n: 2, title: "Work the numbers out from saved matches", done: false, changes: "src/stats.ts", check: "npm test"),
            ]
        }
        if LaunchOptions.screen == "workspace-plan" {
            // Both replies were written in Plan Mode: the first only talks (no button, and nothing to open), the second is a plan.
            threads["club-scores"] = [
                ChatMessage(threadId: "club-scores", parentId: nil, role: .owner, provenance: .owner, text: "Put the milestones in the plan"),
                ChatMessage(id: "demo-talk", threadId: "club-scores", parentId: nil, role: .assistant, provenance: .agent,
                            text: "Your Plan tab has all five steps now.", steps: [ChatStep(kind: "thought", text: "<!-- -->")], workedMs: 10_000),
                ChatMessage(threadId: "club-scores", parentId: nil, role: .owner, provenance: .owner, text: "Add a page for each player"),
                ChatMessage(id: "demo-plan", threadId: "club-scores", parentId: nil, role: .assistant, provenance: .agent,
                            text: "Here's the plan:\n1. Add a Players list linked from the scoreboard.\n2. Give each player a page with goals, assists and games played.\n3. Work the numbers out from the saved matches, so nothing is typed twice.\nTap Build this plan to build it."),
            ]
        }
        if LaunchOptions.screen == "workspace-chat-tools" {
            threads["club-scores"]! += [
                ChatMessage(threadId: "club-scores", parentId: nil, role: .owner, provenance: .owner, text: "How is the score worked out?"),
                ChatMessage(threadId: "club-scores", parentId: nil, role: .assistant, provenance: .agent,
                            text: "Three points for a win, one for a draw:\n```ts\nexport const points = (us: number, them: number) =>\n  us > them ? 3 : us === them ? 1 : 0\n```\nThe table sorts by points, then goal difference."),
                ChatMessage(threadId: "club-scores", parentId: nil, role: .owner, provenance: .owner, text: "Publish it"),
                ChatMessage(id: "demo-failed", threadId: "club-scores", parentId: nil, role: .assistant, provenance: .agent,
                            text: "OneProvider is busy right now. Wait a minute and try again."),
            ]
        }
        if LaunchOptions.screen == "workspace-run-alerts" {
            threads["club-scores"]! += [
                ChatMessage(threadId: "club-scores", parentId: nil, role: .assistant, provenance: .agent,
                            text: "Players page added.", commitSha: "4be1c0a9d2"),
                ChatMessage(id: "demo-failed", threadId: "club-scores", parentId: nil, role: .assistant, provenance: .agent,
                            text: "The app stopped building after the last change."),
                ChatMessage(id: "demo-finished", threadId: "club-scores", parentId: nil, role: .assistant, provenance: .agent,
                            text: "Step 3 passed. Every milestone in the plan is green."),
            ]
            failedReplies.insert("demo-failed")
            finishedReplies.insert("demo-finished")
            limitPaused["club-scores"] = PausedRun(path: "/specs/build-all", extra: [:])
            liveStopped["club-scores"] = "demo-job"
        }
        if LaunchOptions.screen == "workspace-stopped" {
            threads["club-scores"]! += [
                ChatMessage(threadId: "club-scores", parentId: nil, role: .owner, provenance: .owner, text: "Go through the whole app and write down what’s wrong."),
                ChatMessage(id: "demo-stopped", threadId: "club-scores", parentId: nil, role: .assistant, provenance: .agent, text: "Stopped.",
                            steps: Array(DemoData.steps.prefix(3)), workedMs: 95_000, title: "Check the whole app", ending: "unfinished",
                            parts: [RunPart("Look through the app", .done), RunPart("Write the report")]),
            ]
            failedReplies.insert("demo-stopped")
        }
        if LaunchOptions.screen == "workspace-continued" {
            chatLists["club-scores"] = [
                ChatThread(id: "club-scores", projectSlug: "club-scores", title: "First chat", continuedIn: "c2"),
                ChatThread(id: "c2", projectSlug: "club-scores", title: "First chat (part 2)", continuedFrom: "club-scores",
                           summary: "Goals: a five-a-side score app."),
            ]
            activeChat["club-scores"] = "c2"
            threads["c2"] = [
                ChatMessage(threadId: "c2", parentId: nil, role: .summary, provenance: .agent,
                            text: "Continued from “First chat”.\n\nGoals and instructions: “Make an app for my five-a-side club to keep scores and player stats.” Decisions: scores first, then player pages; green buttons. Work done: scoreboard and the add-a-match form. Open items: player stats."),
                ChatMessage(threadId: "c2", parentId: nil, role: .owner, provenance: .owner, text: "Now the player pages."),
                ChatMessage(threadId: "c2", parentId: nil, role: .assistant, provenance: .agent,
                            text: "Each player now has a page with goals, assists and matches played.", commitSha: "4be1c0a9d2"),
            ]
        }
        if let ps = roadmaps["club-scores"]?.milestones.first(where: { $0.status == .inProgress }) {
            var spec = SpecInfo(specSlug: "player-stats")
            spec.text = [
                "requirements": "## What It Does\n- Each player has a page with **goals**, **assists** and **matches played**.\n- Numbers come from saved matches only.",
                "design": "## How It Looks & Works\n- A list of players sorted by goals.\n- Tapping a player opens their page with three big numbers.",
                "tasks": "- [x] 1. Add a players table\n- [x] 2. Work out goals and assists\n- [ ] 3. Player list screen\n- [ ] 4. Player page",
            ]
            spec.approved = ["requirements", "design", "tasks"]
            spec.tasks = [.init(n: 1, title: "Add a players table", done: true), .init(n: 2, title: "Work out goals and assists", done: true),
                          .init(n: 3, title: "Player list screen", done: false), .init(n: 4, title: "Player page", done: false)]
            specs[ps.id] = spec
        }
        canvases["club-scores"] = DemoData.canvas
        for item in DemoData.canvas.items {
            guard let ref = item.assetRef, let img = DemoData.canvasPicture(item) else { continue }
            CanvasShelf.memory.setObject(img, forKey: ref as NSString)
            canvasShapes[ref] = Double(img.size.width / img.size.height)
        }
        if LaunchOptions.screen == "canvas-chat", let table = DemoData.canvas.items.first(where: { $0.id == "demo-table" }), let shot = DemoData.canvasPicture(table) {
            threads["club-scores"] = [
                ChatMessage(id: "demo-asked", threadId: "club-scores", parentId: nil, role: .owner, provenance: .owner,
                            text: CanvasNote.message(about: table, "Put the team we follow at the top.") + "\n📎 1 photo"),
                ChatMessage(threadId: "club-scores", parentId: nil, role: .assistant, provenance: .agent,
                            text: "Lions now stay at the top of the league table, in bold.",
                            steps: [ChatStep(kind: "tool", name: "canvas_add", ok: true, target: "League table")], workedMs: 48_000),
            ]
            SentPhotos.hold([shot], for: "demo-asked")
        }
        skills = [
            SkillInfo(name: "web-react-vite-tailwind", description: "Build web apps with React, Vite and Tailwind.", scope: "builtin", trust: "builtin", off: false),
            SkillInfo(name: "supabase-logins", description: "Email-code logins and saved data with Supabase.", scope: "builtin", trust: "builtin", off: false),
            SkillInfo(name: "games", description: "Small browser games with a game loop and touch controls.", scope: "builtin", trust: "builtin", off: true),
            SkillInfo(name: "roadmaps-and-checklists", description: "Turn a big idea into milestones and checklists.", scope: "builtin", trust: "builtin", off: false),
            SkillInfo(name: "club-colours", description: "Use the club's green and gold everywhere.", scope: "project", trust: "owner", off: false),
        ]
        dataLayouts["club-scores"] = DataLayout(tables: [.init(name: "matches", columns: ["home", "away", "played_on", "score"]),
                                                         .init(name: "players", columns: ["name", "number"])],
                                                migrations: [.init(name: "20270301_matches.sql", sql: "", destructive: false)])
        supabaseProject = SupabaseProject(id: "demo", name: "rocket-apps", region: "us-east-2", status: "ACTIVE_HEALTHY", organizationId: nil)
        integrations = IntegrationsFile(items: [
            { var i = Integration(id: "linear", kind: .mcp, name: "Linear", url: "https://mcp.linear.app/mcp", projects: ["club-scores"],
                                  pins: ["list_issues": "a", "create_issue": "b"],
                                  allowed: [Allowance(tool: "create_issue", project: "club-scores", until: Date().addingTimeInterval(20 * 3600))]); i.hasKey = true; return i }(),
            Integration(id: "weather", kind: .webapi, name: "Weather", baseUrl: "https://api.weather.gov/", docsUrl: "https://www.weather.gov/documentation/services-web-api"),
        ])
        supabaseUsage = SupabaseUsage(databaseBytes: 38_400_000, fileBytes: 12_100_000)
        keepAliveStatus = KeepAlive.Status(at: Date().addingTimeInterval(-2 * 3600), ok: true, failuresInARow: 0)
        if LaunchOptions.screen == "settings-sign-in-ended" { signInEnded = true }
        switch LaunchOptions.phase {
        case "signIn": user = nil; phase = .signIn
        case "signedInProblem":
            signedInProblem = FriendlyError("Signed in, but Rocket can't reach GitHub right now.", detail: "The Internet connection appears to be offline.")
            phase = .signedInProblem
        case "signInAgain":
            signInEnded = true
            signInProblem = FriendlyError.signInEnded().message
            phase = .signIn
        case "storageMissing", "storageElsewhere":
            let missing = RocketDataRepo.NotFound(login: user?.login ?? "you", elsewhere: LaunchOptions.phase == "storageElsewhere" ? "my-studio" : nil)
            storageMissing = missing
            signedInProblem = missing.friendly
            phase = .signedInProblem
        case "keys": phase = .keys
        case "limits": phase = .limits
        default: phase = .ready
        }
    }
}

/// The sample app's code (no network). Its Canvas is in DemoCanvas.swift.
enum DemoData {
    static let vault: [VaultItem] = [
        VaultItem(name: "TELEGRAM_BOT_TOKEN", label: "Telegram bot token", kind: .secret, savedAt: Date().addingTimeInterval(-3 * 3600)),
        VaultItem(name: "LEAGUE", label: "League website sign-in", kind: .login, savedAt: Date().addingTimeInterval(-5 * 86400), site: "fixtures.example", user: "coach@club.example"),
        VaultItem(name: "WEATHER_API_KEY", label: "Weather key", kind: .secret, savedAt: Date().addingTimeInterval(-9 * 86400)),
        VaultItem(name: "PITCH_BOOKING", label: "Pitch booking", kind: .login, savedAt: Date().addingTimeInterval(-12 * 86400), site: "pitches.example", user: "sunday-five"),
        VaultItem(name: "MAPS_KEY", label: "Maps key", kind: .secret, savedAt: Date().addingTimeInterval(-20 * 86400)),
    ]
    static func files(_ dir: String) -> [RepoEntry] {
        func f(_ n: String, _ s: Int) -> RepoEntry { RepoEntry(name: n, path: dir.isEmpty ? n : "\(dir)/\(n)", type: "file", size: s) }
        func d(_ n: String) -> RepoEntry { RepoEntry(name: n, path: dir.isEmpty ? n : "\(dir)/\(n)", type: "dir") }
        switch dir {
        case "": return RepoEntry.sorted([d("src"), d("public"), d(".rocket"), f("package.json", 812), f("index.html", 420),
                                          f("vite.config.ts", 233), f("README.md", 1290), f("tailwind.config.js", 301)])
        case "src": return RepoEntry.sorted([d("components"), f("App.tsx", 2380), f("main.tsx", 244), f("matches.ts", 1630), f("index.css", 96)])
        case "src/components": return RepoEntry.sorted([f("MatchRow.tsx", 1104), f("ScoreBadge.tsx", 512), f("AddMatchSheet.tsx", 2210)])
        default: return []
        }
    }

    static func fileText(_ path: String) -> String {
        if path.hasSuffix("README.md") { return "# Club Scores\n\nA home screen listing this season's matches with the score of each.\n\nBuilt with Rocket." }
        return "export default function App() {\n  return <MatchList />\n}\n"
    }

    static let checkpoints: [Checkpoint] = [
        Checkpoint(sha: "4be1c0a9d2ffffff", at: Date().addingTimeInterval(-2 * 3600), subject: "Players page added"),
        Checkpoint(sha: "d4e5f6a000000000", at: Date().addingTimeInterval(-86400), subject: "Add a match form"),
        Checkpoint(sha: "a1b2c3d000000000", at: Date().addingTimeInterval(-3 * 86400), subject: "Scoreboard home screen"),
    ]

    static let problems: [Problem] = [
        Problem(at: Date().addingTimeInterval(-900), job: "quick", kind: "build",
                message: "The app stopped building after the last change: npm run build failed on src/App.tsx.", slug: "club-scores"),
        Problem(at: Date().addingTimeInterval(-7200), job: "spec", kind: "check",
                message: "A later milestone's checks failed: saving a match is no longer kept after reopening.", slug: "club-scores"),
    ]
}

extension FlyCatalog {
    /// A few of Fly.io's connectors, for the pictures of every screen.
    static let demo = FlyCatalog(
        available: [
            FlyConnector(provider: "notion", name: "Notion", description: "Pages and databases", categories: ["productivity"]),
            FlyConnector(provider: "slack", name: "Slack", description: "Messages and channels", categories: ["communication"]),
            FlyConnector(provider: "google_workspace", name: "Google Workspace", description: "Mail, calendar and files", categories: ["productivity"]),
            FlyConnector(provider: "github", name: "GitHub", description: "Code, issues and pull requests", categories: ["developer-tools"]),
            FlyConnector(provider: "figma", name: "Figma", description: "Design files", categories: ["design"]),
            FlyConnector(provider: "stripe", name: "Stripe", description: "Payments and customers", categories: ["finance"]),
            FlyConnector(provider: "supabase", name: "Supabase", description: "Databases and logins", categories: ["storage-databases"]),
            FlyConnector(provider: "sentry", name: "Sentry", description: "Errors in your apps", categories: ["developer-tools"]),
            FlyConnector(provider: "openai", name: "OpenAI", description: "GPT models", categories: ["ai-inference"], ai: true),
            FlyConnector(provider: "gemini", name: "Google Gemini", description: "Gemini models", categories: ["ai-inference"], ai: true),
            FlyConnector(provider: "mistral", name: "Mistral", description: "Mistral models", categories: ["ai-inference"], ai: true),
            FlyConnector(provider: "aiven", name: "Aiven", description: "Alerts and backup history", categories: ["storage-databases"]),
            FlyConnector(provider: "airtable", name: "Airtable", description: "Bases, tables and records", categories: ["productivity"]),
            FlyConnector(provider: "asana", name: "Asana", description: "Projects, goals and tasks", categories: ["productivity"]),
            FlyConnector(provider: "bedrock", name: "Amazon Bedrock", description: "Models in your AWS account", categories: ["developer-tools"]),
            FlyConnector(provider: "browserbase", name: "Browserbase", description: "Cloud browser sessions", categories: ["developer-tools"]),
            FlyConnector(provider: "bunny", name: "Bunny.net", description: "DNS zones and records", categories: ["developer-tools"]),
            FlyConnector(provider: "anthropic", name: "Anthropic", description: "Claude models", categories: ["ai-inference"], ai: true),
            FlyConnector(provider: "moonshot_ai", name: "Moonshot AI (Kimi)", description: "Kimi models", categories: ["ai-inference"], ai: true),
        ],
        connected: [
            FlyConnection(id: "demo-notion", provider: "notion", name: "Notion", account: "Riverside FC", categories: ["productivity"], gatewayBaseUrl: "https://example.com"),
            FlyConnection(id: "demo-openai", provider: "openai", name: "OpenAI", categories: ["ai-inference"], gatewayBaseUrl: "https://example.com", ai: true),
            demoVilao,
        ])

    /// A custom connection, which goes by what it points at.
    static let demoVilao: FlyConnection = {
        var c = FlyConnection(id: "demo-vilao", provider: "custom_api", name: "Vilao AI", account: "rocket-ai-api.vilao.ai", gatewayBaseUrl: "https://example.com", manageUrl: "https://fly.io", ai: true)
        c.logo = "vilao"
        return c
    }()
}

extension DemoData {
    /// What a run did so far: said what it was for, or (from an older computer) only the command; with details to open, and without.
    static let steps: [ChatStep] = [
        ChatStep(kind: "thought", text: "The matches are saved already, so the player pages can be worked out from those."),
        ChatStep(kind: "tool", name: "read_file", ok: true, target: "src/matches.ts", about: "Read how matches are saved", input: "src/matches.ts", output: "export type Match = { home: string; away: string; score: [number, number] }"),
        ChatStep(kind: "tool", name: "bash", ok: true, target: "npm test -- stats", about: "Tested the goals and assists", input: "npm test -- stats", output: "12 tests passed"),
        ChatStep(kind: "tool", name: "write_file", ok: true, target: "src/PlayerPage.tsx", about: "Wrote the player page"),
        ChatStep(kind: "note", text: "Goals and assists come out right for all 34 saved matches. Now the page itself."),
        ChatStep(kind: "tool", name: "bash", ok: false, target: "cd ClubScores; cat package.json; npm run build", input: "cd ClubScores; cat package.json; npm run build", output: "error: PlayerPage isn’t exported"),
        ChatStep(kind: "tool", name: "edit_file", ok: true, target: "src/PlayerPage.tsx", about: "Fixed the name of the page"),
        ChatStep(kind: "thought", text: "It builds. Next I’ll open it on an iPhone and look at the longest name."),
    ]
}
