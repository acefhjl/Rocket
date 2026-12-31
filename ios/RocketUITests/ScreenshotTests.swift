import XCTest

/// Photographs every main screen in Light and Dark using demo data (rule 49).
/// CI passes SCREENSHOT_DIR; the simulator can write straight to the Mac's disk.
final class ScreenshotTests: XCTestCase {
    let screens: [(name: String, args: [String])] = [
        ("01-sign-in", ["-phase", "signIn"]),
        ("02-keys", ["-phase", "keys"]),
        ("03-signed-in-problem", ["-phase", "signedInProblem"]),
        ("04-hard-limits", ["-phase", "limits"]),
        ("62-sign-in-again", ["-phase", "signInAgain"]),
        ("63-storage-missing", ["-phase", "storageMissing"]),
        ("64-storage-moved", ["-phase", "storageElsewhere"]),
        ("65-github", ["-screen", "settings-github"]),
        ("66-sign-in-ended", ["-screen", "settings-sign-in-ended"]),
        ("05-home", ["-screen", "home"]),
        ("06-workspace-chat", ["-screen", "workspace"]),
        ("07-milestone-chat", ["-screen", "workspace-milestone"]),
        ("09-workspace-preview", ["-screen", "workspace-preview"]),
        ("10-workspace-canvas", ["-screen", "workspace-canvas"]),
        ("11-roadmap", ["-screen", "roadmap"]),
        ("12-settings", ["-screen", "settings"]),
        ("14-import", ["-screen", "home-import"]),
        ("61-import-github-repos", ["-screen", "home-import-github"]),
        ("15-skill-picker", ["-screen", "workspace-skills"]),
        ("16-project-skills", ["-screen", "workspace-project-skills"]),
        ("17-new-chat", ["-screen", "new-chat"]),
        ("18-integrations", ["-screen", "integrations"]),
        ("19-files", ["-screen", "workspace-files"]),
        ("20-context-meter", ["-screen", "workspace-context"]),
        ("21-composer-photos", ["-screen", "workspace-photos"]),
        ("22-model-picker", ["-screen", "workspace-models"]),
        ("23-new-milestone", ["-screen", "roadmap-new"]),
        ("24-continued-chat", ["-screen", "workspace-continued"]),
        ("25-markup", ["-screen", "workspace-markup"]),
        ("26-point-change", ["-screen", "workspace-point"]),
        ("28-add-skill", ["-screen", "integrations-add-skill"]),
        ("29-phone-calendar", ["-screen", "integrations-phone"]),
        ("30-key-expiring", ["-screen", "home-key-expiring"]),
        ("31-rules", ["-screen", "workspace-rules"]),
        ("32-roadmap-broken", ["-screen", "roadmap-broken"]),
        ("33-phone-contacts", ["-screen", "integrations-phone-contacts"]),
        ("34-phone-location", ["-screen", "integrations-phone-location"]),
        ("35-copy-to-rocket", ["-screen", "copy-to-rocket"]),
        ("36-skill-search", ["-screen", "integrations-skill-search"]),
        ("37-canvas-board", ["-screen", "workspace-canvas-board"]),
        ("38-home-large-text", ["-screen", "home", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]),
        ("39-helpers", ["-screen", "workspace-helpers"]),
        ("40-watch-sites", ["-screen", "workspace-watch"]),
        ("41-thinking-effort", ["-screen", "workspace-effort"]),
        ("42-chat-error", ["-screen", "workspace-bc-failed"]),
        ("43-chat-tools", ["-screen", "workspace-chat-tools"]),
        ("44-context-window", ["-screen", "workspace-context-detail"]),
        ("45-plan-mode", ["-screen", "workspace-plan"]),
        ("46-steering", ["-screen", "workspace-steer"]),
        ("47-run-alerts", ["-screen", "workspace-run-alerts"]),
        ("48-home-certificate", ["-screen", "home-cert-expiring"]),
        ("49-home-credit-low", ["-screen", "home-e2b-low"]),
        ("50-backup-ai", ["-screen", "settings-connections"]),
        ("51-skill-from-chat", ["-screen", "workspace-skill-draft"]),
        ("52-delete-all", ["-screen", "settings-delete-all"]),
        ("53-history", ["-screen", "workspace-history"]),
        ("54-problems", ["-screen", "workspace-problems"]),
        ("55-file-editor", ["-screen", "workspace-file-edit"]),
        ("56-allowances", ["-screen", "settings-allowances"]),
        ("58-quick-checklist", ["-screen", "workspace-quick-list"]),
        ("60-model-menu", ["-screen", "workspace-model-menu"]),
        ("67-apps", ["-screen", "apps"]),
        ("68-fuel", ["-screen", "home-fuel"]),
        ("69-app-sheet", ["-screen", "workspace-app-sheet"]),
        ("70-appearance", ["-screen", "settings-appearance"]),
        ("71-storage", ["-screen", "settings-storage"]),
        ("72-ai-services", ["-screen", "settings-keys"]),
        ("77-ai-service", ["-screen", "settings-ai-service"]),
        ("74-skills", ["-screen", "settings-skills"]),
        ("75-this-iphone", ["-screen", "settings-phone"]),
        ("76-build-computer", ["-screen", "settings-computer"]),
        ("80-canvas-open", ["-screen", "canvas-open"]),
        ("81-canvas-draw", ["-screen", "canvas-draw"]),
        ("82-canvas-note", ["-screen", "canvas-note"]),
        ("83-canvas-chat", ["-screen", "canvas-chat"]),
        ("84-canvas-empty", ["-screen", "canvas-empty"]),
        ("85-canvas-write", ["-screen", "canvas-write"]),
        ("86-canvas-large-text", ["-screen", "workspace-canvas-board", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]),
        ("87-chat-ready", ["-screen", "workspace-ready"]),
        ("88-chat-editing", ["-screen", "workspace-editing"]),
        ("89-chat-unfinished", ["-screen", "workspace-unfinished"]),
        ("90-chat-scrolled", ["-screen", "workspace-scrolled"]),
        ("91-notifications", ["-screen", "settings-notifications"]),
        ("92-notifications-on", ["-screen", "settings-notifications-on"]),
        ("93-iphone-app", ["-screen", "workspace-iphone-app"]),
        ("94-notifications-off", ["-screen", "workspace-no-alerts"]),
        ("95-chat-steps", ["-screen", "workspace-steps"]),
        ("96-chat-answers", ["-screen", "workspace-answers"]),
        ("97-newer-version", ["-screen", "workspace-newer"]),
        ("98-plan-running", ["-screen", "roadmap-running"]),
        ("99-settings-newer", ["-screen", "settings-newer"]),
        ("08-secret-box", ["-screen", "workspace-secret"]),
        ("13-secret-login", ["-screen", "workspace-secret-login"]),
        ("27-secret-saved", ["-screen", "workspace-secret-saved"]),
        ("57-vault", ["-screen", "settings-vault"]),
        ("78-vault-item", ["-screen", "settings-vault-item"]),
        ("79-secret-large-text", ["-screen", "workspace-secret", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]),
        ("59-chat-stopped", ["-screen", "workspace-stopped"]),
        ("73-chat-large-text", ["-screen", "workspace", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]),
    ]

    override func setUp() { continueAfterFailure = true }

    /// Setup couldn't finish: the screen says so with Try again, never the Welcome screen.
    func testSignedInProblemIsNotWelcome() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-phase", "signedInProblem"]
        app.launch()
        XCTAssertTrue(app.buttons["tryAgain"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["problemTitle"].exists)
        XCTAssertFalse(app.buttons["Continue with GitHub"].exists)
        app.terminate()
    }

    /// The storage isn't where it was: there's a way to find it, and an empty one is never made without asking.
    func testMissingStorageOffersAWayBack() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-phase", "storageElsewhere"]
        app.launch()
        XCTAssertTrue(app.buttons["useStorage"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["tryAgain"].exists)
        app.buttons["startEmpty"].tap()
        XCTAssertTrue(app.buttons["Start empty"].waitForExistence(timeout: 5))
        app.terminate()
    }

    /// Build this plan belongs to a reply that holds a plan, and "Worked for" opens only when there is something in it.
    func testOnlyARealPlanCanBeBuilt() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-appearance", "dark", "-screen", "workspace-plan"]
        app.launch()
        XCTAssertTrue(app.buttons["implementPlan"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(app.buttons.matching(identifier: "implementPlan").count, 1)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", "Plan, Ready")).count, 1)
        XCTAssertTrue(app.staticTexts["Your Plan tab has all five steps now."].exists)
    }

    /// Your message can be edited while Rocket works on it: it comes back into the box with its photo, and the new one takes
    /// its place. Stop editing puts the box back as it was.
    func testEditAMessageWhileRocketWorksOnIt() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-appearance", "dark", "-screen", "workspace-edit"]
        app.launch()
        let mine = app.staticTexts["Make the table match this"].firstMatch
        XCTAssertTrue(mine.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["Stop"].firstMatch.exists, "Rocket isn't working")
        let words = app.descendants(matching: .any)["chatField"].firstMatch
        let note = app.descendants(matching: .any)["editingNote"].firstMatch
        let photo = app.buttons["Draw on this photo"].firstMatch

        mine.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Edit"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Edit"].firstMatch.tap()
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertEqual(words.value as? String, "Make the table match this")
        XCTAssertTrue(photo.waitForExistence(timeout: 5), "the photo didn't come back")
        app.buttons["Stop editing"].firstMatch.tap()
        XCTAssertTrue(note.waitForNonExistence(timeout: 5))
        XCTAssertFalse(photo.exists)

        mine.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Edit"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Edit"].firstMatch.tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        sleep(1) // the keyboard comes up by itself
        words.typeText(" but in blue")
        app.buttons["Send"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Make the table match this but in blue"].firstMatch.waitForExistence(timeout: 5),
                      "On screen: \(app.staticTexts.allElementsBoundByIndex.map(\.label))")
        XCTAssertFalse(app.staticTexts["Make the table match this"].exists, "the old message is still there")
        XCTAssertTrue(app.descendants(matching: .any)["sentPhotos"].firstMatch.exists)
        XCTAssertFalse(note.exists)
        XCTAssertTrue(app.staticTexts["Add a league table"].firstMatch.exists)
    }

    /// A run that stopped with work left never says Done, and what it put on the Canvas sits side by side in its reply.
    func testUnfinishedWorkIsNotDone() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-appearance", "dark", "-screen", "workspace-unfinished"]
        app.launch()
        let line = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Finish the whole plan'"))
        XCTAssertTrue(line.matching(NSPredicate(format: "label CONTAINS 'Not finished'")).firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(line.matching(NSPredicate(format: "label CONTAINS 'Done'")).count, 0)
        let cards = app.buttons.matching(identifier: "canvasCard").allElementsBoundByIndex
        XCTAssertEqual(cards.map(\.label), ["Scoreboard, on the Canvas", "League table, on the Canvas", "Player page, on the Canvas"])
        XCTAssertEqual(Set(cards.map { $0.frame.minY.rounded() }).count, 1, "They're side by side")
        XCTAssertTrue(cards[0].isEnabled)
        XCTAssertFalse(cards[2].isEnabled, "Its picture isn't here yet")
        XCTAssertTrue(app.buttons["carryOnReply"].firstMatch.exists)
        app.buttons["1 more on the Canvas"].firstMatch.tap()
        XCTAssertTrue(app.textFields["Search the Canvas"].firstMatch.waitForExistence(timeout: 5))
    }

    /// Rocket needs a key: a box pops up in the chat, what's put in it is saved, and the Vault page has it by name. The value
    /// itself is nowhere on screen.
    func testTheBoxInTheChatFillsTheVault() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-appearance", "dark", "-screen", "workspace-secret"]
        app.launch()
        let field = app.secureTextFields["secretValue"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20), "On screen: \(app.staticTexts.allElementsBoundByIndex.map(\.label))")
        XCTAssertTrue(app.staticTexts["Telegram bot token"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Waiting for your answer"].firstMatch.exists)
        let save = app.buttons["saveSecret"].firstMatch
        XCTAssertFalse(save.isEnabled, "There's nothing in the box yet")
        XCTAssertTrue(save.isHittable, "The whole box is in view, above the message box")
        field.tap()
        field.typeText("made-up-value-123")
        XCTAssertTrue(save.isEnabled)
        sleep(1)
        XCTAssertTrue(save.isHittable, "The button is out of sight while you type")
        save.tap()
        let given = app.descendants(matching: .any)["secretGiven"].firstMatch
        XCTAssertTrue(given.waitForExistence(timeout: 5))
        XCTAssertTrue(given.label.contains("Saved for next time"), given.label)
        XCTAssertFalse(field.exists)
        XCTAssertFalse(app.staticTexts["Waiting for your answer"].exists)
        XCTAssertEqual(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'made-up-value' OR value CONTAINS 'made-up-value'")).count, 0)
    }

    /// "Not now" takes the box away, and nothing is saved.
    func testABoxCanWait() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-appearance", "dark", "-screen", "workspace-secret-login"]
        app.launch()
        XCTAssertTrue(app.textFields["secretUser"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["The one in your vault was refused."].firstMatch.exists)
        app.buttons["notNowSecret"].firstMatch.tap()
        XCTAssertTrue(app.textFields["secretUser"].firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["saveSecret"].exists)
    }

    /// The Vault page: groups with counts, search, and an entry that can be deleted.
    func testTheVaultPage() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-appearance", "dark", "-screen", "settings-vault"]
        app.launch()
        let rows = app.buttons.matching(identifier: "vaultItem")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(rows.count, 5)
        app.buttons["Logins 2"].firstMatch.tap()
        XCTAssertTrue(rows.element(boundBy: 2).waitForNonExistence(timeout: 5))
        XCTAssertEqual(rows.count, 2)
        app.buttons["All 5"].firstMatch.tap()
        let search = app.textFields["Search the vault"].firstMatch
        search.tap()
        search.typeText("weather")
        XCTAssertTrue(rows.element(boundBy: 1).waitForNonExistence(timeout: 5))
        XCTAssertTrue(rows.firstMatch.label.contains("WEATHER_API_KEY"), rows.firstMatch.label)
        rows.firstMatch.tap()
        XCTAssertTrue(app.secureTextFields["secretValue"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["deleteSecret"].firstMatch.tap()
        app.alerts.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(app.secureTextFields["secretValue"].firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["All 4"].firstMatch.waitForExistence(timeout: 5))
    }

    /// While it works the chat says where it is: what it's on, the step it's in, how many parts are done. The steps are one
    /// tap away, and none looks switched off.
    func testWhereItIs() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-appearance", "dark", "-screen", "workspace"]
        app.launch()
        let now = app.staticTexts["runNow"].firstMatch
        XCTAssertTrue(now.waitForExistence(timeout: 20), "On screen: \(app.staticTexts.allElementsBoundByIndex.map(\.label))")
        XCTAssertEqual(now.label, "Building the player pages")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Checking the player page on an iPhone · 4m'")).firstMatch.exists)
        XCTAssertEqual(app.staticTexts["runCount"].firstMatch.label, "2 of 5 done")
        XCTAssertTrue(app.descendants(matching: .any)["Player pages, working on it"].firstMatch.exists)
        let every = app.buttons["everyStep"].firstMatch
        XCTAssertEqual(every.label, "Show every step (5)")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Tested the goals and assists'")).firstMatch.exists)
        every.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Tested the goals and assists'")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Wrote the player page'")).firstMatch.exists, "A step without details is plain words, not a button that's off")
        XCTAssertEqual(every.label, "Hide the steps")
        // The newest step is what's in view, above the message box.
        sleep(1)
        let newest = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'It builds. Next'")).firstMatch
        XCTAssertTrue(newest.isHittable, "The steps opened out of sight: \(newest.frame)")
        XCTAssertLessThan(newest.frame.maxY, app.descendants(matching: .any)["chatField"].firstMatch.frame.minY)
        XCTAssertTrue(every.isHittable, "The way to close them went out of sight: \(every.frame)")
    }

    /// Every chat has its own AI model: picking one in a chat leaves the other chats, and what new apps start with, alone.
    func testAModelPickedInOneChatStaysThere() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-appearance", "dark", "-screen", "workspace-continued"]
        app.launch()
        let add = app.buttons["Add photos or files, pick the AI model"].firstMatch, pill = app.buttons["modelPill"].firstMatch
        let scope = app.descendants(matching: .any)["modelScope"].firstMatch
        let row = { (name: String) in app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch }
        let open = {
            add.tap()
            XCTAssertTrue(pill.waitForExistence(timeout: 5))
            pill.tap()
            XCTAssertTrue(scope.waitForExistence(timeout: 5))
            sleep(1)
        }
        let close = { app.buttons["Close"].firstMatch.tap(); XCTAssertTrue(scope.waitForNonExistence(timeout: 5)); sleep(1) }
        XCTAssertTrue(add.waitForExistence(timeout: 20))
        open()
        XCTAssertEqual(scope.label, "Only for this chat. Your other chats keep theirs.")
        XCTAssertTrue(row("Claude Sonnet 5").isSelected)
        let name = "Claude Haiku 5.5"
        row(name).tap()
        XCTAssertTrue(row(name).isSelected)
        XCTAssertFalse(row("Claude Sonnet 5").isSelected)
        close()
        // The chat before it still has its own.
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Continued from'")).firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Continued from'")).firstMatch.waitForNonExistence(timeout: 5))
        open()
        XCTAssertTrue(row("Claude Sonnet 5").isSelected, "The pick went to another chat")
        XCTAssertFalse(row(name).isSelected)
        close()
        // And so does an app about to be made.
        app.buttons["Your apps"].firstMatch.tap()
        app.buttons["New app"].firstMatch.tap()
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        sleep(1)
        open()
        XCTAssertTrue(row("Claude Sonnet 5").isSelected, "The pick went to new apps")
        app.terminate()
    }

    /// Coming into the chat with the steps open: it starts at the newest one, not above the list.
    func testOpenStepsStartAtTheNewest() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-appearance", "dark", "-screen", "workspace-steps"]
        app.launch()
        let newest = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'It builds. Next'")).firstMatch
        XCTAssertTrue(newest.waitForExistence(timeout: 20))
        sleep(2)
        XCTAssertTrue(newest.isHittable, "Out of sight: \(newest.frame)")
        XCTAssertLessThan(newest.frame.maxY, app.descendants(matching: .any)["chatField"].firstMatch.frame.minY)
    }

    /// Typing, the AI's thinking, its steps and the clock draw no message again: on a long chat that made Rocket slow.
    func testTypingDrawsNoMessageAgain() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-appearance", "dark", "-screen", "workspace-answers", "-countRows"]
        app.launch()
        let field = app.descendants(matching: .any)["chatField"].firstMatch, count = app.staticTexts["rowsDrawn"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        sleep(4)
        let before = Int(count.label) ?? -1
        XCTAssertGreaterThan(before, 0)
        field.typeText("Is the table done too")
        sleep(2)
        XCTAssertEqual(Int(count.label), before)
    }

    /// A question sent while it works has its answer in the chat, and one without an answer yet says that it's coming.
    func testAnswersWhileItWorks() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-appearance", "dark", "-screen", "workspace-answers"]
        app.launch()
        XCTAssertTrue(app.staticTexts["waitingForAnswer"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(app.staticTexts.matching(identifier: "waitingForAnswer").count, 1)
        XCTAssertEqual(app.staticTexts.matching(identifier: "sentWhileWorking").count, 1)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Four of nine parts are done'")).firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any)["4 parts done, done"].firstMatch.exists || app.descendants(matching: .any)["League table, working on it"].firstMatch.exists)
    }

    /// Several steps of the plan were started; only the one it's on says Building.
    func testOnlyOneStepIsBuilding() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-appearance", "dark", "-screen", "roadmap-running"]
        app.launch()
        XCTAssertTrue(app.staticTexts["planSummary"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(app.staticTexts["planSummary"].firstMatch.label, "2 of 5 done · 3 started")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Building'")).count, 1)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Started'")).count, 2)
    }

    /// Scrolled, the chat's words stop at the bars: between the buttons at the top there's only the page's own colour.
    func testNoWordsBehindTheBars() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-appearance", "dark", "-screen", "workspace-scrolled"]
        app.launch()
        let pill = app.descendants(matching: .any)["appPill"].firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 20))
        sleep(3)
        let picture = XCUIScreen.main.screenshot().image, menu = app.buttons["Your apps"].firstMatch
        let u = (menu.frame.maxX + pill.frame.minX) / 2 / app.frame.width, bottom = pill.frame.maxY / app.frame.height
        for v in stride(from: 0.066, to: bottom, by: 0.002) { XCTAssertEqual(colour(picture, u, v), [10, 10, 12, 255], "Something shows between the buttons at \(v)") }
        let field = app.descendants(matching: .any)["chatField"].firstMatch
        for v in stride(from: field.frame.maxY / app.frame.height + 0.012, to: 0.999, by: 0.004) { XCTAssertEqual(colour(picture, 0.01, v), [10, 10, 12, 255], "Something shows beside the bottom bar at \(v)") }
    }

    /// Notifications has a page of its own, also reached from the line over the message box when they're off.
    func testNotificationsPage() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-appearance", "dark", "-screen", "workspace-no-alerts"]
        app.launch()
        let turnOn = app.buttons["Turn on"].firstMatch
        XCTAssertTrue(turnOn.waitForExistence(timeout: 20))
        turnOn.tap()
        XCTAssertTrue(app.buttons["turnOnAlerts"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["notificationsOnPhone"].firstMatch.exists)
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(app.buttons["notificationsRow"].firstMatch.waitForExistence(timeout: 5))
        app.terminate()
        app.launchArguments = ["-demo", "-appearance", "dark", "-screen", "settings-notifications-on"]
        app.launch()
        XCTAssertTrue(app.buttons["testAlert"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["turnOnAlerts"].exists)
    }

    /// The Canvas finds a thing by its name, its words or its address.
    func testSearchTheCanvas() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-appearance", "dark", "-screen", "workspace-canvas"]
        app.launch()
        let box = app.textFields["Search the Canvas"].firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["Scoreboard"].firstMatch.exists)
        box.tap()
        box.typeText("season")
        XCTAssertTrue(app.buttons["Scoreboard"].firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["League table"].firstMatch.exists)
        app.buttons["Clear"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Scoreboard"].firstMatch.waitForExistence(timeout: 5))
    }

    /// A short sheet meets the bottom and both sides of the screen, and every way out of it works more than once.
    func testShortSheetsMeetTheEdgesAndClose() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-appearance", "dark", "-screen", "settings-ai-service"]
        app.launch()
        // The sheet's own frame is the whole screen here, so where the card is comes from its X and from the picture.
        let card = app.descendants(matching: .any)["shortSheet"].firstMatch, x = card.buttons["Close"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        sleep(1)
        XCTAssertGreaterThan(x.frame.minY, app.frame.height * 0.3, "It's a short one")
        let picture = XCUIScreen.main.screenshot().image, sheet = colour(picture, 0.02, 0.97)
        for (u, v) in [(0.004, 0.998), (0.5, 0.998), (0.996, 0.998), (0.004, 0.8), (0.996, 0.8)] {
            XCTAssertEqual(colour(picture, u, v), sheet, "Something shows beside or under the sheet at \(u), \(v)")
        }
        let gone = { (how: String) in XCTAssertTrue(card.waitForNonExistence(timeout: 5), "\(how) left its X at \(x.exists ? "\(x.frame)" : "nowhere")") }
        let again = {
            app.buttons.matching(NSPredicate(format: "label CONTAINS 'Vilao AI'")).firstMatch.tap()
            XCTAssertTrue(card.waitForExistence(timeout: 5))
            sleep(1)
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap(); gone("A tap above"); again()
        // A small pull springs back, also one that starts on a button, and doesn't press it.
        let button = x.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        button.press(forDuration: 0.05, thenDragTo: button.withOffset(CGVector(dx: 0, dy: 40)), withVelocity: .slow, thenHoldForDuration: 0.3)
        sleep(1)
        XCTAssertTrue(card.exists)
        let top = button.withOffset(CGVector(dx: 150, dy: 0))
        top.press(forDuration: 0.05, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 330))); gone("A pull down"); again()
        x.tap(); gone("The X"); again()
        x.tap(); gone("The X, once more")
        app.terminate()

        // One with the keyboard up, that closes itself after saving.
        app.launchArguments = ["-demo", "-appearance", "light", "-screen", "roadmap-new"]
        app.launch()
        let name = card.textFields["What to build"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 20))
        let tip = app.buttons["Continue"].firstMatch // the keyboard's own first-time tip
        if tip.waitForExistence(timeout: 2) { tip.tap() }
        name.tap()
        name.typeText("Season table")
        card.buttons["Save"].firstMatch.tap(); gone("Save")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Season table'")).firstMatch.waitForExistence(timeout: 5))
        app.terminate()
    }

    /// The drawer with your apps opens, and a tap beside it closes it. Closed, nothing of it covers the screen.
    func testTheDrawerOpensAndCloses() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-appearance", "dark", "-screen", "workspace-canvas"]
        app.launch()
        let menu = app.buttons["Your apps"].firstMatch, beside = app.buttons["Close your apps"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 20))
        XCTAssertFalse(beside.exists)
        for _ in 0..<2 {
            menu.tap() // fails when something lies over it
            XCTAssertTrue(beside.waitForExistence(timeout: 3))
            sleep(1)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
            XCTAssertTrue(beside.waitForNonExistence(timeout: 3))
        }
        app.terminate()
    }

    /// Open a screen from the Canvas, draw on it, send it: the drawing and the words are in the chat. A note lands on the
    /// wall, and what Rocket put on the Canvas opens from the chat too.
    func testDrawOnTheCanvasAndSendIt() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-appearance", "dark", "-screen", "workspace-canvas"]
        app.launch()
        let tile = app.buttons["Scoreboard"].firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 20))
        // A tap also fails when something lies over the picture, as the closed drawer once did for VoiceOver.
        tile.tap()
        let picture = app.descendants(matching: .any)["canvasPicture"].firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout: 5))
        sleep(3) // it grows, and shows once that it can be drawn on
        let from = picture.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.3))
        from.press(forDuration: 0.05, thenDragTo: picture.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.4)))
        XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 3))
        app.buttons["Undo"].tap()
        XCTAssertTrue(app.buttons["Undo"].waitForNonExistence(timeout: 3))
        from.press(forDuration: 0.05, thenDragTo: picture.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.4)))
        let words = app.descendants(matching: .any)["chatField"].firstMatch
        words.tap()
        words.typeText("Make this bigger")
        app.buttons["Send"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["sentPhotos"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Make this bigger"].exists)

        app.buttons["Canvas"].firstMatch.tap()
        app.buttons["canvasAdd"].firstMatch.tap()
        app.buttons["Note or link"].firstMatch.tap()
        let box = app.descendants(matching: .any)["canvasWords"].firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 5))
        box.typeText("Everyone gets a shirt number")
        app.buttons["Put it on the Canvas"].tap()
        XCTAssertTrue(app.buttons["Note: Everyone gets a shirt number"].waitForExistence(timeout: 5))
        app.terminate()

        app.launchArguments = ["-demo", "-appearance", "dark", "-screen", "canvas-chat"]
        app.launch()
        let card = app.buttons["canvasCard"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        card.tap()
        XCTAssertTrue(picture.waitForExistence(timeout: 5))
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(picture.waitForNonExistence(timeout: 5))
        XCTAssertTrue(card.isHittable)
    }

    /// The colour at a place in the picture, from 0 to 1 across and down.
    private func colour(_ picture: UIImage, _ u: Double, _ v: Double) -> [UInt8] {
        guard let whole = picture.cgImage,
              let dot = whole.cropping(to: CGRect(x: (Double(whole.width - 1) * u).rounded(), y: (Double(whole.height - 1) * v).rounded(), width: 1, height: 1)) else { return [] }
        var rgba = [UInt8](repeating: 0, count: 4)
        rgba.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.draw(dot, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return rgba
    }

    func testPhotographEveryScreen() throws {
        let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] ?? NSTemporaryDirectory() + "rocket-shots"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for mode in ["light", "dark"] {
            for s in screens {
                let app = XCUIApplication()
                app.launchArguments = ["-demo", "-appearance", mode] + s.args
                app.launch()
                XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
                sleep(4)
                let shot = XCUIScreen.main.screenshot()
                let path = "\(dir)/\(s.name)-\(mode).png"
                try shot.pngRepresentation.write(to: URL(fileURLWithPath: path))
                let a = XCTAttachment(screenshot: shot)
                a.name = "\(s.name)-\(mode)"
                a.lifetime = .keepAlways
                add(a)
                app.terminate()
            }
        }
    }

    /// The chat must not move by itself: scroll up, wait, and check every message kept its place.
    func testChatStaysStillAfterScrollingUp() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-appearance", "dark", "-screen", "workspace-continued"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
        sleep(4)
        app.scrollViews.firstMatch.swipeDown()
        sleep(1)
        func frames() -> [CGRect] { app.staticTexts.allElementsBoundByIndex.map { $0.frame } }
        let before = frames()
        sleep(2)
        let after = frames()
        XCTAssertFalse(before.isEmpty)
        XCTAssertEqual(before, after, "The chat moved on its own while idle")
    }
}
