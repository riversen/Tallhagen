import XCTest

// UI tests drive the real app on an iPad simulator. Puzzles are random, so the tests read the
// numbers shown on screen (through accessibility identifiers) and act on them. The level is
// pinned per test through UserDefaults launch arguments; nothing is changed in the app for tests.

final class TallhagenUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        // A simulator keeps its last orientation; the flows below assume portrait.
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        // On an iPadOS 17.0 simulator without a Norwegian voice the speech framework logs without end after the first
        // sentence. When the system then cuts the process's log off, XCTest's own hook for that message
        // (`runtime_issue_os_log_fault_callback`) crashes the app. No test reads the log, so the app keeps none.
        app.launchEnvironment["OS_ACTIVITY_MODE"] = "disable"
    }

    override func tearDownWithError() throws {
        XCUIDevice.shared.orientation = .portrait
    }

    // MARK: Helpers

    /// Launches silent and at rest unless told otherwise: speech and sound cues off (`quiet`), the music off
    /// (`music`), and nothing that starts by itself (`still`: no count after a solve, no homecoming, no replay).
    /// `probe` asks for the test-only element whose label lists what the stage has played. A level given here is
    /// pinned through the UserDefaults argument domain for this process only; the solved counter is never pinned,
    /// because an argument value would shadow the app's own writes for the whole run.
    private func launch(level: LearningLevel? = nil, quiet: Bool = true, still: Bool = true, probe: Bool = false,
                        music: Bool = false) {
        // Most tests silence speech and sound cues through the argument domain; a test that presses one of the
        // switches must not, because that argument would shadow the app's own default and its writes.
        if quiet {
            app.launchArguments += ["-speakNorwegian", "0"]
        }
        if !music {
            app.launchArguments += ["-musicOn", "0"]
        }
        if still {
            app.launchArguments += ["-stillGarden"]
        }
        if probe {
            app.launchArguments += ["-stageProbe"]
        }
        if let level {
            app.launchArguments += ["-learningLevel", "\(level.rawValue)"]
        }
        app.launch()
        waitForHome()
    }

    private func waitForHome() {
        // A fresh install opens the level chooser first; pick Til 20 so the home screen appears.
        let firstChoice = app.buttons["start.level.2"]
        if firstChoice.waitForExistence(timeout: 2) {
            firstChoice.tap()
        }
        // Generous: a cold launch on a busy Mac (a parallel build, two simulators) can take a while.
        XCTAssertTrue(app.staticTexts["Velg en lek"].waitForExistence(timeout: 20), "Home screen")
    }

    /// Looks at once and waits only when the element is not there yet: `waitForExistence` alone spends a second
    /// before its first look, which is longer than some of what the garden plays.
    private func appears(_ element: XCUIElement, within seconds: TimeInterval) -> Bool {
        element.exists || element.waitForExistence(timeout: seconds)
    }

    /// Any element carrying an accessibility identifier, whatever its element type.
    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private enum LearningLevel: Int { case start = 1, practice, challenge, advanced, hundred }

    private func open(_ game: String) {
        let card = app.buttons["home.game.\(game)"]
        tapScrollingIfNeeded(card)
        XCTAssertTrue(app.buttons["game.back"].waitForExistence(timeout: 5), "Game screen opened")
    }

    /// Leaves the app and waits until it is in the background, so that the last value it stored has been handed
    /// over before the process is ended: a tap that is followed by the end at once can lose its write.
    private func putAppAway() {
        XCUIDevice.shared.press(.home)
        let away = XCTNSPredicateExpectation(predicate: NSPredicate { app, _ in
            (app as? XCUIApplication)?.state != .runningForeground
        }, object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [away], timeout: 10), .completed, "The app has gone to the background")
    }

    /// Ends the process and starts it again with the same launch arguments.
    private func relaunch() {
        putAppAway()
        app.terminate()
        app.launch()
        waitForHome()
    }

    /// Scrolls the game content towards the element until it is hittable and clear of the grass, then taps it.
    private func tapScrollingIfNeeded(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(scrollUntilItExists(element), "Element exists: \(element)", file: file, line: line)
        scrollUntilHittable(element)
        scrollClearOfTheGrass(element)
        XCTAssertTrue(element.isHittable, "Element hittable: \(element)", file: file, line: line)
        let sound = app.buttons["sound.toggle"]
        if sound.exists {
            XCTAssertLessThanOrEqual(element.frame.maxY, sound.frame.minY, "Clear of the grass: \(element)", file: file, line: line)
        }
        let startsNewTask = element.identifier == "game.next"
        element.tap()
        // A new task takes no touch for its first 0.4 s, so that a double tap on the button cannot answer it.
        if startsNewTask { usleep(600_000) }
    }

    /// Gives the element the time to appear, then looks for it along the page: on a small screen a card of a lazy
    /// grid does not exist until the page has come near it. First towards the end, then back past the start.
    private func scrollUntilItExists(_ element: XCUIElement) -> Bool {
        if appears(element, within: 5) { return true }
        for attempt in 0..<12 {
            if attempt < 4 { app.swipeUp() } else { app.swipeDown() }
            if appears(element, within: 1) { return true }
        }
        return false
    }

    /// Swipes down when the element sits above the viewport and up when it sits below.
    private func scrollUntilHittable(_ element: XCUIElement) {
        var attempts = 0
        while !element.isHittable, attempts < 8 {
            if element.exists, element.frame.minY < app.frame.minY + 40 {
                app.swipeDown()
            } else {
                app.swipeUp()
            }
            attempts += 1
        }
    }

    /// Moves the page up by the least that brings the whole element above the sound button. The grass strip takes no
    /// touches, so an element behind it counts as hittable although a child cannot see it, and a tap there does not
    /// reach it on every system. Nothing moves when the element is clear already.
    private func scrollClearOfTheGrass(_ element: XCUIElement) {
        let sound = app.buttons["sound.toggle"]
        guard sound.exists else { return }
        var attempts = 0
        while attempts < 6 {
            let overlap = element.frame.maxY - sound.frame.minY
            guard overlap > 0 else { return }
            // Along the page's left margin, where no piece can be picked up, and held at the end so that it stops there.
            let window = app.frame
            let distance = min(overlap + 24, window.height * 0.5)
            let start = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: 14, dy: window.height * 0.75))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -distance)),
                        withVelocity: .default, thenHoldForDuration: 0.1)
            attempts += 1
        }
    }

    /// Turns the simulator on its side and waits until the window has followed.
    private func turnToLandscape() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let turned = XCTNSPredicateExpectation(predicate: NSPredicate { app, _ in
            guard let frame = (app as? XCUIApplication)?.frame else { return false }
            return frame.width > frame.height
        }, object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [turned], timeout: 5), .completed, "The window is in landscape")
    }

    /// The stage's probe while its list of events matches `pattern` ("*" stands for anything). Only a launch with
    /// `probe: true` has the element.
    private func stage(_ pattern: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'stage.probe' AND label LIKE %@", pattern)).firstMatch
    }

    /// What the stage has played since the launch, in order.
    private func stageEvents() -> [String] {
        element("stage.probe").label.split(separator: " ").map(String.init)
    }

    /// Brings a lazily rendered card grid on screen (its header is hittable) before counting cards.
    private func revealGrid(headed header: String) {
        let heading = app.staticTexts[header]
        XCTAssertTrue(heading.waitForExistence(timeout: 5), "Grid header \(header)")
        scrollUntilHittable(heading)
    }

    /// Keeps a full screenshot in the result bundle (section 10 lists the screens checked this way).
    private func keepScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func numbers(in text: String) -> [Int] {
        text.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
    }

    private func firstNumber(of element: XCUIElement) -> Int {
        XCTAssertTrue(element.waitForExistence(timeout: 5), "Element with a number: \(element)")
        guard let value = numbers(in: element.label).first else {
            XCTFail("No number in label '\(element.label)'")
            return 0
        }
        return value
    }

    private func solvedTotalOnHome() -> Int {
        firstNumber(of: element("home.solvedTotal"))
    }

    /// The garden's sentence for a solved count: a flower for every task, a bush for ten and a tree for a hundred.
    /// The garden has room for 999.
    private func gardenSentence(solved total: Int) -> String {
        let solved = min(total, 999)
        func plants(_ count: Int, one: String, several: String) -> String? {
            count == 0 ? nil : count == 1 ? one : "\(count) \(several)"
        }
        let parts = [
            plants(solved / 100, one: "ett tre", several: "trær"),
            plants(solved / 10 % 10, one: "1 busk", several: "busker"),
            plants(solved % 10, one: "1 blomst", several: "blomster"),
        ].compactMap { $0 }
        guard let last = parts.last else { return "Hagen er tom." }
        return parts.count == 1 ? "Hagen: \(last)." : "Hagen: \(parts.dropLast().joined(separator: ", ")) og \(last)."
    }

    // MARK: Home and settings

    func testHomeShowsFourActivitiesAndLevel() {
        launch(level: .practice)
        let expected = [
            "build": "Bygg tallet", "pair": "Finn tallvennen", "split": "Del opp", "workshop": "Tallverkstedet",
        ]
        for (key, title) in expected {
            let card = app.buttons["home.game.\(key)"]
            XCTAssertTrue(card.exists, "Activity \(title) is listed")
            XCTAssertTrue(card.label.hasPrefix(title), "Card label starts with \(title): \(card.label)")
        }
        XCTAssertTrue(element("home.level").exists)
        XCTAssertEqual(element("home.level").label, "Valgt nivå: Til 20")
    }

    func testSettingsOffersFourLevelsAndPersistsAcrossRelaunch() {
        launch()
        app.buttons["home.settings"].tap()
        XCTAssertTrue(app.navigationBars["Innstillinger"].waitForExistence(timeout: 5))
        for title in ["Til 10", "Til 20", "Til 30", "Til 40"] {
            XCTAssertTrue(app.buttons[title].exists, "Level choice \(title)")
        }
        app.buttons["Til 30"].tap()
        XCTAssertTrue(element("settings.levelDetail").label.contains("Til 30"))
        app.buttons["settings.done"].tap()
        XCTAssertTrue(element("home.level").waitForExistence(timeout: 5))
        XCTAssertEqual(element("home.level").label, "Valgt nivå: Til 30")

        // The arguments of the first launch name no level, so what the home screen shows now is what was stored.
        relaunch()
        XCTAssertTrue(element("home.level").waitForExistence(timeout: 10))
        XCTAssertEqual(element("home.level").label, "Valgt nivå: Til 30", "Level survives relaunch")

        // Leave the device on the default level for the next test run.
        app.buttons["home.settings"].tap()
        app.buttons["Til 20"].tap()
        app.buttons["settings.done"].tap()
        putAppAway()
    }

    func testSettingsOffersTheMusicSwitch() {
        // Neither switch is pinned: both must really be stored. What an earlier run left is read, not assumed.
        launch(quiet: false, music: true)
        openSettings()
        let speech = app.switches["settings.speech"]
        let music = app.switches["settings.music"]
        let reset = app.buttons["settings.resetMap"]
        XCTAssertTrue(reset.isHittable, "The map's reset is on screen without scrolling")
        XCTAssertTrue(music.waitForExistence(timeout: 5), "The music switch")
        XCTAssertLessThan(reset.frame.maxY, speech.frame.minY, "The sound switch lies below the map's reset")
        XCTAssertLessThan(speech.frame.maxY, music.frame.minY + 1, "The music switch lies below the sound switch")

        let initialSpeech = value(of: speech)
        let initialMusic = value(of: music)
        let flippedMusic = initialMusic == "1" ? "0" : "1"
        if initialSpeech == "0" { flip(speech, to: "1") }                // the music switch follows only while sound is on
        flip(music, to: flippedMusic)

        // With sound off the music switch is out of play. A disabled control still reports itself enabled, so
        // its value is what tells.
        flip(speech, to: "0")
        tapSwitch(music)
        usleep(500_000)                                                  // a flip would show by now
        XCTAssertEqual(value(of: music), flippedMusic, "Without sound the music switch does not move")
        app.buttons["settings.done"].tap()

        // Started again with sound off, so that the home screen reads nothing aloud.
        relaunch()
        XCTAssertEqual(app.buttons["sound.toggle"].label, "Lyd er av", "The sound setting survives a relaunch")
        openSettings()
        XCTAssertEqual(value(of: speech), "0", "The sound switch shows the stored setting")
        XCTAssertEqual(value(of: music), flippedMusic, "The music setting survives a relaunch")

        flip(speech, to: "1")
        flip(music, to: initialMusic)
        if initialSpeech == "0" { flip(speech, to: "0") }
        XCTAssertEqual(value(of: music), initialMusic, "The music setting is as it was found")
        XCTAssertEqual(value(of: speech), initialSpeech, "And so is the sound setting")
        app.buttons["settings.done"].tap()
        putAppAway()
    }

    private func openSettings() {
        app.buttons["home.settings"].tap()
        XCTAssertTrue(app.navigationBars["Innstillinger"].waitForExistence(timeout: 5))
    }

    private func value(of control: XCUIElement) -> String {
        control.value as? String ?? ""
    }

    /// Taps a Form row where its switch is drawn: a tap on the middle of the row need not flip it.
    private func tapSwitch(_ row: XCUIElement) {
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
    }

    private func flip(_ row: XCUIElement, to expected: String, file: StaticString = #filePath, line: UInt = #line) {
        tapSwitch(row)
        let flipped = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expected), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [flipped], timeout: 3), .completed,
                       "The switch goes to \(expected): \(value(of: row))", file: file, line: line)
    }

    /// On its side the home page is longer than the window. `isHittable` stays true for a card that is half behind
    /// the grass, so the frames are compared.
    func testHomePageEndsClearOfTheGrassInLandscape() {
        launch(level: .practice)
        turnToLandscape()
        let solved = element("home.solvedTotal")
        XCTAssertTrue(solved.waitForExistence(timeout: 5))
        var last = CGFloat.infinity
        var swipes = 0
        while solved.frame.maxY < last, swipes < 8 {
            last = solved.frame.maxY
            app.swipeUp()
            swipes += 1
        }
        XCTAssertGreaterThan(swipes, 1, "The page has been scrolled")
        XCTAssertGreaterThanOrEqual(app.buttons["sound.toggle"].frame.minY - solved.frame.maxY, 90,
                                    "The progress card ends clear of the grass")
    }

    func testLevelChooserOffersThreeRangesAndSoundButtonToggles() {
        // Neither the level nor the sound setting is pinned: the stored values must really change.
        // The simulator keeps the app's stored sound setting between runs, so the test starts
        // from whatever it finds, flips it and restores it; the on-by-default behaviour of a
        // fresh install is a manual acceptance check (agent.md section 11).
        launch(quiet: false)
        let sound = app.buttons["sound.toggle"]
        XCTAssertTrue(sound.waitForExistence(timeout: 5), "Sound button is on screen")
        let initialSound = sound.label
        XCTAssertTrue(["Lyd er på", "Lyd er av"].contains(initialSound), "Sound button states its setting")
        let flippedSound = initialSound == "Lyd er på" ? "Lyd er av" : "Lyd er på"
        sound.tap()
        XCTAssertEqual(sound.label, flippedSound, "One tap flips the sound setting")
        if flippedSound == "Lyd er på" {
            sound.tap()
            XCTAssertEqual(sound.label, "Lyd er av", "And the next tap flips it back")
        }
        relaunch()
        XCTAssertEqual(sound.label, "Lyd er av", "The sound setting survives a relaunch")

        app.buttons["home.chooseLevel"].tap()
        for id in ["start.level.2", "start.level.4", "start.level.5"] {
            XCTAssertTrue(app.buttons[id].waitForExistence(timeout: 5), "Choice \(id)")
        }
        XCTAssertTrue(app.buttons["start.level.5"].label.hasPrefix("Til 100"))
        app.buttons["start.level.5"].tap()
        XCTAssertTrue(element("home.level").waitForExistence(timeout: 5))
        XCTAssertEqual(element("home.level").label, "Valgt nivå: Til 100", "Chooser stores Til 100")

        open("workshop")
        let instruction = element("workshop.instruction")
        XCTAssertTrue(instruction.waitForExistence(timeout: 5))
        XCTAssertTrue(instruction.label.contains("opp til 100"), "Workshop cap follows the new level")
        tapScrollingIfNeeded(app.buttons["game.back"])

        // Put the device back the way most tests expect it.
        app.buttons["home.chooseLevel"].tap()
        XCTAssertTrue(app.buttons["start.level.2"].waitForExistence(timeout: 5))
        app.buttons["start.level.2"].tap()
        XCTAssertEqual(element("home.level").label, "Valgt nivå: Til 20")
        if initialSound == "Lyd er på" { sound.tap() }
        XCTAssertEqual(sound.label, initialSound, "Sound setting restored")
        relaunch()
        XCTAssertEqual(sound.label, initialSound, "The restored sound setting is the stored one")
    }

    // MARK: Tallverkstedet

    func testWorkshopReachesExactlyFortyAndNeverFortyOne() {
        launch(level: .advanced)
        open("workshop")

        let firstPlus = app.buttons["workshop.first.increase"]
        let secondPlus = app.buttons["workshop.second.increase"]
        let secondMinus = app.buttons["workshop.second.decrease"]
        let equation = element("workshop.equation")
        XCTAssertTrue(equation.waitForExistence(timeout: 5))
        XCTAssertEqual(equation.label, "3 pluss 4 er 7.")

        var guardCount = 0
        while firstPlus.isEnabled, guardCount < 60 {
            firstPlus.tap()
            guardCount += 1
        }
        XCTAssertEqual(equation.label, "36 pluss 4 er 40.", "Increments stop exactly at 40")
        XCTAssertFalse(firstPlus.isEnabled, "First + is disabled at 40")
        XCTAssertFalse(secondPlus.isEnabled, "Second + is disabled at 40")

        for _ in 0..<3 { secondMinus.tap() }
        XCTAssertEqual(equation.label, "36 pluss 1 er 37.")
        XCTAssertFalse(secondMinus.isEnabled, "Second number cannot go below 1")
        for _ in 0..<3 { firstPlus.tap() }
        XCTAssertEqual(equation.label, "39 pluss 1 er 40.", "39 + 1 = 40 is accepted")
        XCTAssertFalse(firstPlus.isEnabled, "39 + 2 = 41 is impossible")
        XCTAssertTrue(app.buttons["workshop.speak"].exists)
    }

    func testWorkshopRespectsLowerLevelCap() {
        launch(level: .start)
        open("workshop")
        let firstPlus = app.buttons["workshop.first.increase"]
        var guardCount = 0
        while firstPlus.isEnabled, guardCount < 20 {
            firstPlus.tap()
            guardCount += 1
        }
        XCTAssertEqual(element("workshop.equation").label, "6 pluss 4 er 10.", "Til 10 caps the total at 10")
    }

    /// The sum can be played: a tool like the reading beside it, which changes nothing.
    func testWorkshopPlaysTheSum() {
        launch(level: .practice, probe: true)
        open("workshop")
        let equation = element("workshop.equation")
        XCTAssertTrue(equation.waitForExistence(timeout: 5))
        let sum = equation.label
        let play = app.buttons["workshop.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 5), "The button that plays the sum")
        tapScrollingIfNeeded(play)
        XCTAssertTrue(appears(stage("*count*"), within: 2), "The sum counts itself")
        XCTAssertEqual(equation.label, sum, "Playing the sum changes nothing")

        tapScrollingIfNeeded(app.buttons["workshop.first.increase"])
        XCTAssertEqual(equation.label, "4 pluss 4 er 8.", "A step still changes the sum")
    }

    // MARK: Finn tallvennen

    func testPairWrongAnswerKeepsPuzzleActiveAndCorrectAnswerSolves() {
        launch(level: .advanced)
        let solvedBefore = solvedTotalOnHome()
        open("pair")

        // The equation is one accessibility element: "18 pluss hvilket tall er 40".
        let equation = element("pair.equation")
        XCTAssertTrue(equation.waitForExistence(timeout: 5))
        let parts = numbers(in: equation.label)
        XCTAssertEqual(parts.count, 2, "Unsolved equation shows the given number and the target")
        let given = parts[0]
        let target = parts[1]
        let answer = target - given
        XCTAssertTrue(answer >= 1 && answer <= 39, "Missing number \(answer) is positive and below 40")
        XCTAssertTrue(target <= 40, "Target \(target) is at most 40")

        revealGrid(headed: "Velg riktig tall")
        let choices = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'pair.choice.'"))
        XCTAssertTrue(choices.element(boundBy: 3).waitForExistence(timeout: 5), "Four choices rendered")
        XCTAssertEqual(choices.count, 4, "Exactly four choices")
        let wrong = (0..<choices.count).map { choices.element(boundBy: $0) }
            .first { numbers(in: $0.identifier).first != answer }
        XCTAssertNotNil(wrong)
        tapScrollingIfNeeded(wrong!)
        let feedback = element("game.feedback")
        XCTAssertTrue(feedback.waitForExistence(timeout: 5))
        XCTAssertTrue(feedback.label.hasPrefix("Prøv igjen."), "Wrong answer invites another try")
        XCTAssertFalse(app.buttons["game.next"].exists, "Puzzle stays active after a wrong answer")

        tapScrollingIfNeeded(app.buttons["pair.choice.\(answer)"])
        XCTAssertTrue(app.buttons["game.next"].waitForExistence(timeout: 5), "Correct answer unlocks the next puzzle")
        XCTAssertEqual(feedback.label, "Riktig! \(given) pluss \(answer) er \(target).")
        XCTAssertEqual(equation.label, "\(given) pluss \(answer) er \(target)", "Missing number is revealed")

        tapScrollingIfNeeded(app.buttons["game.next"])
        XCTAssertFalse(app.buttons["game.next"].exists, "A fresh puzzle starts unsolved")

        tapScrollingIfNeeded(app.buttons["game.back"])
        XCTAssertEqual(solvedTotalOnHome(), solvedBefore + 1, "One solved puzzle is counted exactly once")
    }

    // MARK: Del opp

    func testSplitGuidesTowardsTheWantedGroupAndCountsOnce() {
        launch(level: .advanced)
        let solvedBefore = solvedTotalOnHome()
        open("split")

        let total = firstNumber(of: element("split.total"))
        let wanted = firstNumber(of: element("split.wanted"))
        XCTAssertTrue(total >= 5 && total <= 40, "Total \(total) within Til 40")
        XCTAssertTrue(wanted >= 1 && wanted < total, "Wanted \(wanted) keeps both groups non-empty")

        var left = firstNumber(of: element("split.left"))
        let right = firstNumber(of: element("split.right"))
        XCTAssertEqual(left + right, total, "Groups add up to the total")
        XCTAssertNotEqual(left, wanted, "Never starts on the answer")

        tapScrollingIfNeeded(app.buttons["split.check"])
        let feedback = element("game.feedback")
        XCTAssertTrue(feedback.waitForExistence(timeout: 5))
        XCTAssertTrue(feedback.label.contains(left < wanted ? "flere" : "færre"), "Guidance points the right way")
        XCTAssertFalse(app.buttons["game.next"].exists)

        let button = app.buttons[left < wanted ? "split.increase" : "split.decrease"]
        while left != wanted {
            tapScrollingIfNeeded(button)
            left += left < wanted ? 1 : -1
        }
        XCTAssertEqual(firstNumber(of: element("split.left")), wanted)
        XCTAssertEqual(firstNumber(of: element("split.right")), total - wanted)

        tapScrollingIfNeeded(app.buttons["split.check"])
        XCTAssertTrue(app.buttons["game.next"].waitForExistence(timeout: 5))
        XCTAssertEqual(feedback.label, "Kjempebra! \(total) er \(wanted) og \(total - wanted) sammen.")
        XCTAssertFalse(app.buttons["split.increase"].isEnabled, "Controls lock after solving")

        tapScrollingIfNeeded(app.buttons["game.back"])
        XCTAssertEqual(solvedTotalOnHome(), solvedBefore + 1)
    }

    // MARK: Bygg tallet

    func testBuildAcceptsTheHintedPairAndRejectsOvershooting() {
        launch(level: .advanced)
        let solvedBefore = solvedTotalOnHome()
        open("build")

        let target = firstNumber(of: element("build.target"))
        XCTAssertTrue(target >= 8 && target <= 40, "Target \(target) within Til 40")

        revealGrid(headed: "Tallbrikker")
        let pieces = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'build.piece.'"))
        XCTAssertTrue(pieces.element(boundBy: 4).waitForExistence(timeout: 5), "Five pieces rendered")
        XCTAssertEqual(pieces.count, 5, "Five pieces are offered")
        let values = (0..<pieces.count).compactMap { numbers(in: pieces.element(boundBy: $0).identifier).first }
        XCTAssertTrue(values.allSatisfy { $0 >= 1 && $0 < target }, "All pieces below target")

        // Ask for a hint and follow it: "Prøv A og B."
        tapScrollingIfNeeded(app.buttons["build.hint"])
        let hint = element("game.feedback")
        XCTAssertTrue(hint.waitForExistence(timeout: 5))
        let pair = numbers(in: hint.label)
        XCTAssertEqual(pair.count, 2, "Hint names two pieces")
        XCTAssertEqual(pair[0] + pair[1], target, "Hinted pieces add up to the target")

        tapScrollingIfNeeded(app.buttons["build.piece.\(pair[0])"].firstMatch)
        XCTAssertEqual(firstNumber(of: element("build.currentTotal")), pair[0])
        XCTAssertTrue(app.buttons["build.selected.\(pair[0])"].exists, "Piece moved to the answer area")

        // A piece larger than what is missing must be refused without changing the total.
        // Re-read the live query: the placed piece is no longer offered.
        let remaining = target - pair[0]
        let stillOffered = (0..<pieces.count).compactMap { numbers(in: pieces.element(boundBy: $0).identifier).first }
        if let tooBig = stillOffered.first(where: { $0 > remaining }) {
            tapScrollingIfNeeded(app.buttons["build.piece.\(tooBig)"].firstMatch)
            XCTAssertEqual(firstNumber(of: element("build.currentTotal")), pair[0], "Overshoot rejected")
            XCTAssertEqual(hint.label, "Det blir for mange. Prøv en mindre brikke!")
        }

        tapScrollingIfNeeded(app.buttons["build.piece.\(pair[1])"].firstMatch)
        XCTAssertTrue(app.buttons["game.next"].waitForExistence(timeout: 5), "Target reached")
        XCTAssertEqual(firstNumber(of: element("build.currentTotal")), target)
        XCTAssertTrue(hint.label.hasSuffix("er \(target). Bra jobbet!"), "Success feedback names the total")

        tapScrollingIfNeeded(app.buttons["game.back"])
        XCTAssertEqual(solvedTotalOnHome(), solvedBefore + 1)
    }

    /// Asks for a hint and reads the two pieces it names.
    private func hintedPair(file: StaticString = #filePath, line: UInt = #line) -> (first: Int, second: Int) {
        tapScrollingIfNeeded(app.buttons["build.hint"], file: file, line: line)
        let hint = element("game.feedback")
        XCTAssertTrue(hint.waitForExistence(timeout: 5), "Hint", file: file, line: line)
        let pair = numbers(in: hint.label)
        guard pair.count == 2 else {
            XCTFail("Hint names two pieces: \(hint.label)", file: file, line: line)
            return (0, 0)
        }
        return (pair[0], pair[1])
    }

    private func tapPiece(_ value: Int, file: StaticString = #filePath, line: UInt = #line) {
        tapScrollingIfNeeded(app.buttons["build.piece.\(value)"].firstMatch, file: file, line: line)
    }

    /// Waits until the laid card has left the five. It is still found while it fades out, and when both pieces of a
    /// hint have the same value a tap on "the other one" would go to its old place, where the next card is by then.
    private func waitForTheLaidPieceToLeave(file: StaticString = #filePath, line: UInt = #line) {
        let pieces = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'build.piece.'"))
        let deadline = Date().addingTimeInterval(3)
        while pieces.count != 4, Date() < deadline { usleep(100_000) }
        XCTAssertEqual(pieces.count, 4, "The laid piece is no longer offered", file: file, line: line)
    }

    /// Follows the hint of the Bygg tallet task on screen. Nothing may hold back the way on: `game.next` is asked
    /// for without a wait, whatever the garden is celebrating.
    private func solveBuildTaskByTheHint(file: StaticString = #filePath, line: UInt = #line) {
        let pair = hintedPair(file: file, line: line)
        tapPiece(pair.first, file: file, line: line)
        waitForTheLaidPieceToLeave(file: file, line: line)
        tapPiece(pair.second, file: file, line: line)
        let next = app.buttons["game.next"]
        XCTAssertTrue(next.exists, "The next task is offered at the instant of the solve", file: file, line: line)
        XCTAssertTrue(next.isHittable, "The next task can be tapped at once", file: file, line: line)
    }

    func testSolveCelebratesWithoutDelayingNext() {
        launch(level: .practice, still: false, probe: true)
        let solvedBefore = solvedTotalOnHome()
        open("build")
        solveBuildTaskByTheHint()
        XCTAssertTrue(appears(stage("*puff*"), within: 2), "The grass celebrates")
        XCTAssertTrue(appears(stage("*puff*count*"), within: 3), "The solution counts itself")

        let next = app.buttons["game.next"]
        tapScrollingIfNeeded(next)
        XCTAssertFalse(next.exists, "One tap is enough")
        // The new target may be the old number again, so what tells a new task is that nothing is laid yet.
        let target = firstNumber(of: element("build.target"))
        XCTAssertEqual(element("build.targetDots").label, "\(target) prikker", "The dots show the new target in one colour")
        XCTAssertEqual(firstNumber(of: element("build.currentTotal")), 0, "Nothing is laid yet")

        tapScrollingIfNeeded(app.buttons["game.back"])
        let garden = element("home.garden")
        XCTAssertTrue(garden.waitForExistence(timeout: 5), "The garden on the home screen")
        XCTAssertEqual(garden.label, gardenSentence(solved: solvedBefore + 1), "The garden's sentence does not wait for its growth")
        XCTAssertEqual(solvedTotalOnHome(), solvedBefore + 1)
        XCTAssertTrue(appears(stage("*home*"), within: 2), "The homecoming plays")
        // The probe tells of a stop only when a count was running, so this holds the order of the two screens (the
        // one that appears ends what ran before it starts anything), not every way of cutting a homecoming short.
        XCTAssertFalse(appears(stage("*home*stop*"), within: 2), "The screen that was left does not stop it")
    }

    /// On its side the page is longer than the window at Til 100, and what a solve adds would end behind the grass.
    /// The page brings the way on into view by itself.
    func testSolveBringsNextIntoViewInLandscape() {
        launch(level: .hundred, still: false)
        turnToLandscape()
        open("build")
        solveBuildTaskByTheHint()
        let next = app.buttons["game.next"]
        let sound = app.buttons["sound.toggle"]
        // Read until the page has come to rest; nothing here moves it but the app. Where the way to the button would
        // take the counted dots out of view, the page waits for the count first, for six seconds at the most.
        let deadline = Date().addingTimeInterval(9)
        while next.frame.maxY > sound.frame.minY, Date() < deadline { usleep(100_000) }
        XCTAssertLessThanOrEqual(next.frame.maxY, sound.frame.minY, "The next task is offered clear of the grass")
        XCTAssertGreaterThanOrEqual(next.frame.minY, app.frame.minY, "The whole button is in the window")
        next.tap()
        XCTAssertFalse(next.exists, "One tap is enough")
        XCTAssertEqual(firstNumber(of: element("build.currentTotal")), 0, "A new task")
        // The page returns to its top with the new task, so its number has not been left above the window.
        let back = app.buttons["game.back"]
        let settled = Date().addingTimeInterval(3)
        while back.frame.minY < app.frame.minY, Date() < settled { usleep(100_000) }
        XCTAssertGreaterThanOrEqual(back.frame.minY, app.frame.minY, "The page is back at its top")
        let target = element("build.target")
        XCTAssertGreaterThanOrEqual(target.frame.minY, app.frame.minY, "The new number is whole in the window")
        XCTAssertLessThanOrEqual(target.frame.maxY, sound.frame.minY, "The new number is clear of the grass")
    }

    func testTargetDotsCountOnTapWithoutChangingTheTask() {
        // At Til 10 a dot at a time is counted, so every count runs for more than two seconds: long enough to stop.
        launch(level: .start, still: false, probe: true)
        open("build")
        let target = firstNumber(of: element("build.target"))
        // The hint comes first: from here on nothing has to be scrolled or read between two taps.
        let pair = hintedPair()
        let piece = app.buttons["build.piece.\(pair.first)"].firstMatch
        scrollUntilHittable(piece)
        scrollClearOfTheGrass(piece)
        let dots = element("build.targetDots")
        XCTAssertTrue(dots.isHittable, "The dots and the pieces are on screen together")
        let pieces = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'build.piece.'"))
        let offered = (0..<pieces.count).map { pieces.element(boundBy: $0).identifier }
        XCTAssertEqual(offered.count, 5, "Five pieces are offered")

        dots.tap()
        XCTAssertTrue(appears(stage("count"), within: 2), "A tap counts the dots")
        dots.tap()
        XCTAssertTrue(appears(stage("count stop"), within: 2), "A second tap stops the count")
        XCTAssertEqual(firstNumber(of: element("build.currentTotal")), 0, "Counting lays nothing")
        XCTAssertEqual(firstNumber(of: element("build.target")), target, "Counting keeps the target")
        XCTAssertEqual((0..<pieces.count).map { pieces.element(boundBy: $0).identifier }, offered,
                       "The same five pieces are in place")

        dots.tap()
        piece.tap()
        XCTAssertTrue(appears(stage("count stop count stop"), within: 2), "A step stops the count")
        XCTAssertEqual(firstNumber(of: element("build.currentTotal")), pair.first, "The step itself counts")

        waitForTheLaidPieceToLeave()
        tapPiece(pair.second)
        XCTAssertTrue(app.buttons["game.next"].waitForExistence(timeout: 5), "The task can be solved")
        XCTAssertEqual(firstNumber(of: element("build.currentTotal")), target)
    }

    /// The one run of the real audio path, short on purpose. It cannot hear anything: it shows that the count notes,
    /// the chime, the guide's cell and the bed's changes of place go through the engine and that the app answers.
    func testPlaysWithSoundAndMusicOn() {
        app.launchArguments += ["-speakNorwegian", "1", "-musicOn", "1"]
        launch(level: .start, quiet: false, still: false, probe: true, music: true)
        XCTAssertEqual(app.buttons["sound.toggle"].label, "Lyd er på")
        open("build")
        solveBuildTaskByTheHint()
        // The count waits for the success sentence, and right after a start of the device a voice can take
        // seconds to begin. Where no voice can speak Norwegian the count does not wait.
        XCTAssertTrue(appears(stage("*puff*count*done*"), within: 20), "The solution is counted after the sentence")

        let next = app.buttons["game.next"]
        tapScrollingIfNeeded(next)
        XCTAssertFalse(next.exists, "A new task")
        for _ in 0..<2 {
            tapScrollingIfNeeded(app.buttons["game.back"])
            XCTAssertTrue(element("home.garden").waitForExistence(timeout: 5), "Home again")
            XCTAssertTrue(appears(stage("*home*"), within: 2), "The homecoming has played its notes")
            XCTAssertEqual(homecomings(), 1, "Only the first return brought something new")
            open("build")
            XCTAssertTrue(element("build.target").waitForExistence(timeout: 5), "In the game again")
            XCTAssertEqual(firstNumber(of: element("build.currentTotal")), 0)
        }
        tapScrollingIfNeeded(app.buttons["game.back"])
        XCTAssertTrue(app.staticTexts["Velg en lek"].waitForExistence(timeout: 5), "The app still answers")
    }

    // MARK: Talløyene

    /// The simulator keeps the map's stars between runs, so a test that needs a locked second
    /// node clears them first through the Settings control. The Talløyene section sits right
    /// under the level picker, so it is on screen without scrolling the sheet; whether there is
    /// anything to reset is read from the stars sentence (a disabled Form button still reports
    /// itself as enabled).
    private func resetMapProgress() {
        openSettings()
        let stars = element("settings.mapStars")
        XCTAssertTrue(stars.waitForExistence(timeout: 5), "Map stars sentence in Settings")
        if !stars.label.hasPrefix("Ingen stjerner") {
            let reset = app.buttons["settings.resetMap"]
            XCTAssertTrue(reset.waitForExistence(timeout: 5))
            XCTAssertTrue(reset.isHittable, "Reset control is on screen without scrolling")
            reset.tap()
            let confirm = app.buttons["Nullstill Talløyene"]
            XCTAssertTrue(confirm.waitForExistence(timeout: 5))
            confirm.tap()
            // The sentence updates once the dialog has gone; wait for it rather than reading at once.
            let cleared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH 'Ingen stjerner'"), object: stars)
            XCTAssertEqual(XCTWaiter.wait(for: [cleared], timeout: 5), .completed, "Reset clears the stars: \(stars.label)")
        }
        app.buttons["settings.done"].tap()
        XCTAssertTrue(app.buttons["home.map"].waitForExistence(timeout: 5))
    }

    /// Solves the bar-building task on screen by tapping bars whose values add up to the target.
    /// The last task of a node is followed by the completion card, which covers the game, so
    /// that call only waits for the card.
    private func solveBarBuildTaskByTapping(expectingCompletion: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        let target = firstNumber(of: element("bar.target"))
        let bars = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'bar.piece.'"))
        XCTAssertTrue(bars.element(boundBy: 3).waitForExistence(timeout: 5), "At least four bars on the shelf", file: file, line: line)
        let values = (0..<bars.count).compactMap { numbers(in: bars.element(boundBy: $0).identifier).first }
        guard let subset = subsetSum(values, target: target) else {
            XCTFail("No bars add up to \(target) among \(values)", file: file, line: line)
            return
        }
        for value in subset {
            tapScrollingIfNeeded(app.buttons["bar.piece.\(value)"].firstMatch)
        }
        if expectingCompletion {
            XCTAssertTrue(app.buttons["challenge.toMap"].waitForExistence(timeout: 8), "Completion card after the last task", file: file, line: line)
        } else {
            XCTAssertTrue(app.buttons["game.next"].waitForExistence(timeout: 5), "Task solved", file: file, line: line)
            XCTAssertEqual(firstNumber(of: element("bar.currentTotal")), target, "The zone holds the target", file: file, line: line)
        }
    }

    /// The first subset (in index order) whose values add up to the target.
    private func subsetSum(_ values: [Int], target: Int) -> [Int]? {
        guard !values.isEmpty, values.count <= 12 else { return nil }
        for mask in 1..<(1 << values.count) {
            var sum = 0
            var chosen: [Int] = []
            for index in values.indices where mask & (1 << index) != 0 {
                sum += values[index]
                chosen.append(values[index])
            }
            if sum == target { return chosen }
        }
        return nil
    }

    func testHomeShowsTheMapCardAndTheMapOpens() {
        launch(level: .practice)
        let card = app.buttons["home.map"]
        XCTAssertTrue(card.waitForExistence(timeout: 5), "Map card on the home screen")
        XCTAssertTrue(card.label.hasPrefix("Talløyene"), "Card label: \(card.label)")
        tapScrollingIfNeeded(card)
        XCTAssertTrue(element("map.title").waitForExistence(timeout: 5), "Map title")
        XCTAssertTrue(element("map.stars").label.contains("av 69"), "Star total names the 69 possible stars: \(element("map.stars").label)")
        XCTAssertTrue(app.buttons["map.node.bars-build-5"].waitForExistence(timeout: 5), "First node")
        XCTAssertTrue(app.buttons["map.node.bars-build-5"].isEnabled, "The first node is always open")
        keepScreenshot("Talløyene, portrait, fresh")
        app.buttons["map.back"].tap()
        XCTAssertTrue(app.buttons["home.map"].waitForExistence(timeout: 5), "Back on the home screen")
    }

    func testIslandMapNodeCompletionUnlocksTheNextNodeAndResetLocksItAgain() {
        launch(level: .practice)
        resetMapProgress()
        tapScrollingIfNeeded(app.buttons["home.map"])
        playTheFirstStone()
        cutBarsOnTheSecondStone(1)

        app.buttons["map.back"].tap()
        resetLocksTheMapAgain()
    }

    /// From the home screen: the reset in Settings locks everything but the first node again.
    private func resetLocksTheMapAgain() {
        XCTAssertTrue(app.buttons["home.settings"].waitForExistence(timeout: 5))
        resetMapProgress()
        tapScrollingIfNeeded(app.buttons["home.map"])
        let second = app.buttons["map.node.bars-split-6"]
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertFalse(second.isEnabled, "Reset locks node 2 again")
        XCTAssertTrue(app.buttons["map.node.bars-build-5"].isEnabled, "Node 1 stays open")
    }

    /// The same journey with everything that version 14 lets move: the card's breeze, the map's replay, the guides
    /// and the homecomings. Then it leaves screens in the middle of all that. On iPadOS 17.0 a clock or an animator
    /// that keeps running under a covered screen freezes the app, and one of the waits below runs out.
    func testIslandMapStaysResponsiveWhileTheGardenMoves() {
        launch(level: .practice, still: false, probe: true)
        resetMapProgress()
        tapScrollingIfNeeded(app.buttons["home.map"])
        playTheFirstStone {
            XCTAssertTrue(self.stage("*breeze*").exists, "The breeze runs above the card")
        }
        XCTAssertTrue(appears(stage("*breeze*replay*"), within: 2), "The map replays what was gained")
        cutBarsOnTheSecondStone(1)

        // The first return home brings five solved tasks, and the map is opened while they grow in the garden.
        for _ in 0..<3 {
            app.buttons["map.back"].tap()
            tapScrollingIfNeeded(app.buttons["home.map"])
            XCTAssertTrue(element("map.title").waitForExistence(timeout: 5), "On the map again")
        }
        XCTAssertEqual(homecomings(), 1, "Only the first return brought something new")

        app.buttons["map.node.bars-split-6"].tap()
        XCTAssertTrue(element("challenge.progress").waitForExistence(timeout: 5), "The second stone's task")
        tapScrollingIfNeeded(app.buttons["challenge.back"])
        XCTAssertTrue(element("map.title").waitForExistence(timeout: 5), "Back on the map")
        // Three solved tasks grow for about a second and a half at the next return: long enough to leave in the middle.
        cutBarsOnTheSecondStone(3)

        app.buttons["map.back"].tap()
        open("build")
        XCTAssertEqual(homecomings(), 2, "A homecoming was playing when the game was opened")
        for task in 1...3 {
            solveBuildTaskByTheHint()
            if task < 3 { tapScrollingIfNeeded(app.buttons["game.next"]) }
        }
        tapScrollingIfNeeded(app.buttons["game.back"])
        open("build")
        XCTAssertEqual(homecomings(), 3, "And so was the next one")
        XCTAssertEqual(firstNumber(of: element("build.currentTotal")), 0, "The game answers")

        tapScrollingIfNeeded(app.buttons["game.back"])
        resetLocksTheMapAgain()
    }

    private func homecomings() -> Int {
        stageEvents().filter { $0 == "home" }.count
    }

    /// From a map without stars: solves the four tasks of the first stone, taps through the completion card
    /// (`onCard` runs while it stands) and reads the map at once, whatever is still moving on it.
    private func playTheFirstStone(onCard: () -> Void = {}) {
        let first = app.buttons["map.node.bars-build-5"]
        let second = app.buttons["map.node.bars-split-6"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(first.isEnabled, "First node open")
        XCTAssertTrue(second.exists, "Second node drawn")
        XCTAssertFalse(second.isEnabled, "Second node locked before the first is complete")
        XCTAssertTrue(second.label.contains("Låst"), "Locked label: \(second.label)")

        first.tap()
        let progress = element("challenge.progress")
        XCTAssertTrue(progress.waitForExistence(timeout: 5), "Status strip")
        XCTAssertEqual(progress.label, "0 av 4 oppgaver løst")
        XCTAssertEqual(element("challenge.node").label, "Oppgave 1. Bygg med stolper til 5.")

        for task in 0..<4 {
            solveBarBuildTaskByTapping(expectingCompletion: task == 3)
            if task < 3 {
                XCTAssertEqual(progress.label, "\(task + 1) av 4 oppgaver løst")
                tapScrollingIfNeeded(app.buttons["game.next"])
            }
        }
        let toMap = app.buttons["challenge.toMap"]
        XCTAssertTrue(toMap.exists, "Completion card after the fourth task")
        XCTAssertTrue(toMap.isHittable, "The way back to the map is on screen")
        onCard()
        let result = element("challenge.stars").label
        XCTAssertTrue(result.hasPrefix("Du fikk"), "Stars sentence: \(result)")
        XCTAssertFalse(element("challenge.island").exists, "One stone of four does not finish the island")
        keepScreenshot("Completion card after node 1")
        // The card's buttons take no touches for its first second, although they count as hittable.
        usleep(1_200_000)
        toMap.tap()

        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertTrue(second.isEnabled, "Completing node 1 unlocks node 2")
        XCTAssertTrue(first.label.contains("stjerne"), "Node 1 shows its stars: \(first.label)")
        let total = element("map.stars").label
        XCTAssertEqual(numbers(in: total).first, numbers(in: result).first, "The total holds the new stars: \(total)")
        XCTAssertTrue(total.contains("av 69"), "Star total: \(total)")
        XCTAssertFalse(app.buttons["map.node.bars-build-10"].isEnabled, "Node 3 stays locked")
        keepScreenshot("Talløyene after node 1: stars and an opened padlock")
    }

    /// From the map: opens the second stone, cuts bars with the tap alternative (markers) instead of the swipe,
    /// and returns to the map after that many tasks (fewer than the stone's four).
    private func cutBarsOnTheSecondStone(_ tasks: Int) {
        app.buttons["map.node.bars-split-6"].tap()
        XCTAssertTrue(element("bar.target").waitForExistence(timeout: 5))
        for task in 1...tasks {
            let parts = numbers(in: element("bar.target").label)
            XCTAssertEqual(parts.count, 3, "Prompt names the bar and both parts: \(element("bar.target").label)")
            let total = parts[0]
            XCTAssertEqual(parts[1] + parts[2], total, "Parts add up to the bar")
            tapScrollingIfNeeded(app.buttons["bar.piece.\(total)"].firstMatch)
            if task == 1 { keepScreenshot("Del stolpen with cut markers") }
            tapScrollingIfNeeded(app.buttons["bar.cut.\(parts[1])"])
            let feedback = element("game.feedback")
            XCTAssertTrue(feedback.waitForExistence(timeout: 5))
            XCTAssertTrue(feedback.label.hasSuffix("Kjempebra!"), "Cutting at the wanted place solves the task: \(feedback.label)")
            XCTAssertTrue(app.buttons["game.next"].exists)
            XCTAssertEqual(element("challenge.progress").label, "\(task) av 4 oppgaver løst")
            if task < tasks { tapScrollingIfNeeded(app.buttons["game.next"]) }
        }
        tapScrollingIfNeeded(app.buttons["challenge.back"])
        XCTAssertTrue(element("map.title").waitForExistence(timeout: 5), "Back on the map")
    }

    /// Three of the first island's stones are pinned as done; the one that is left is a building task, which
    /// finishes the island.
    func testCompletionCardNamesAFinishedIsland() {
        app.launchArguments += ["-islandStars", "bars-build-5=3,bars-split-6=3,bars-split-10=3"]
        launch(level: .practice)
        tapScrollingIfNeeded(app.buttons["home.map"])
        let node = app.buttons["map.node.bars-build-10"]
        XCTAssertTrue(node.waitForExistence(timeout: 5), "The island's last stone")
        XCTAssertTrue(node.isEnabled, "Open, because the stone before it is done")
        node.tap()
        XCTAssertTrue(element("challenge.progress").waitForExistence(timeout: 5), "Status strip")
        for task in 0..<4 {
            solveBarBuildTaskByTapping(expectingCompletion: task == 3)
            if task < 3 { tapScrollingIfNeeded(app.buttons["game.next"]) }
        }
        let island = element("challenge.island")
        XCTAssertTrue(island.exists, "The card names the finished island")
        XCTAssertTrue(island.label.contains("Stolpeøya"), "Island sentence: \(island.label)")
        keepScreenshot("Completion card that names the finished island")
        // The card's buttons take no touches for its first second, although they count as hittable.
        usleep(1_200_000)
        app.buttons["challenge.toMap"].tap()
        XCTAssertTrue(element("map.title").waitForExistence(timeout: 5), "Back on the map")

        // The pin hides the stored stars from the app but does not keep it from storing new ones: they are
        // cleared in a launch without it.
        putAppAway()
        app.terminate()
        app.launchArguments = []
        launch(level: .practice)
        resetMapProgress()
        putAppAway()
    }

    /// The four bar nodes of the first island at three stars, pinned through the argument domain
    /// for one launch, so the second island is open without playing the bars first.
    private let firstIslandComplete = ["bars-build-5", "bars-split-6", "bars-build-10", "bars-split-10"]
        .map { "\($0)=3" }
        .joined(separator: ",")

    /// A classic game inside a map node plays at the node's range, whatever level is stored,
    /// shows the status strip instead of its title row, and counts the solved task.
    func testClassicGameInsideAMapNodeKeepsTheNodeRangeAndCountsTheTask() {
        app.launchArguments += ["-islandStars", firstIslandComplete]
        launch(level: .hundred)
        tapScrollingIfNeeded(app.buttons["home.map"])
        let node = app.buttons["map.node.build-20"]
        XCTAssertTrue(node.waitForExistence(timeout: 5), "Node 5 on the map")
        XCTAssertTrue(node.isEnabled, "Open once the first island is complete")
        node.tap()

        let progress = element("challenge.progress")
        XCTAssertTrue(progress.waitForExistence(timeout: 5), "Status strip")
        XCTAssertEqual(progress.label, "0 av 4 oppgaver løst")
        XCTAssertFalse(app.buttons["game.back"].exists, "The strip replaces the title row")
        let target = firstNumber(of: element("build.target"))
        XCTAssertTrue((8...20).contains(target), "Target \(target) within the node's Til 20, not the stored Til 100")

        tapScrollingIfNeeded(app.buttons["build.hint"])
        let pair = numbers(in: element("game.feedback").label)
        XCTAssertEqual(pair.count, 2, "Hint names two pieces: \(element("game.feedback").label)")
        guard pair.count == 2 else { return }
        tapPiece(pair[0])
        waitForTheLaidPieceToLeave()
        tapPiece(pair[1])
        XCTAssertTrue(app.buttons["game.next"].waitForExistence(timeout: 5), "Task solved")
        XCTAssertEqual(progress.label, "1 av 4 oppgaver løst", "The node counts the solved task")
        keepScreenshot("Bygg tallet inside node 5 after one task")

        tapScrollingIfNeeded(app.buttons["challenge.back"])
        XCTAssertTrue(element("map.title").waitForExistence(timeout: 5), "Back on the map")
    }

    /// Every node of the first four islands at three stars, pinned through the argument domain
    /// for one launch, so a later island is open without playing the whole map.
    private let firstFourIslandsComplete = [
        "bars-build-5", "bars-split-6", "bars-build-10", "bars-split-10", "build-20", "pair-20", "split-20",
        "bars-build-20", "build-40", "pair-40", "split-40", "build-100", "pair-100", "split-100",
    ].map { "\($0)=3" }.joined(separator: ",")

    func testPlaceValueNodeShowsANumberWithBlocksFromTheTray() {
        app.launchArguments += ["-islandStars", firstFourIslandsComplete]
        launch(level: .practice)
        tapScrollingIfNeeded(app.buttons["home.map"])
        let node = app.buttons["map.node.place-show-19"]
        XCTAssertTrue(node.waitForExistence(timeout: 5), "Place-value node on the map")
        XCTAssertTrue(node.isEnabled, "Open once the first four islands are complete")
        node.tap()

        let target = firstNumber(of: element("place.target"))
        XCTAssertTrue((11...19).contains(target), "Teens target \(target)")
        XCTAssertTrue(app.buttons["place.tray.1"].waitForExistence(timeout: 5), "Tens bin")
        tapScrollingIfNeeded(app.buttons["place.tray.1"])
        XCTAssertEqual(firstNumber(of: element("place.number")), 10, "One ten placed")
        for _ in 0..<(target - 10) {
            tapScrollingIfNeeded(app.buttons["place.tray.0"])
        }
        XCTAssertEqual(firstNumber(of: element("place.number")), target, "The blocks show the target")
        XCTAssertTrue(app.buttons["game.next"].waitForExistence(timeout: 5), "Task solved")
        XCTAssertTrue(element("game.feedback").label.hasSuffix("Flott!"), "Solved feedback: \(element("game.feedback").label)")
        XCTAssertEqual(element("challenge.progress").label, "1 av 4 oppgaver løst")
        keepScreenshot("Plassverdi: a teen number built from the tray")
        tapScrollingIfNeeded(app.buttons["challenge.back"])
        XCTAssertTrue(element("map.title").waitForExistence(timeout: 5), "Back on the map")
    }

    /// Every node of the first five islands at three stars (see `firstFourIslandsComplete`).
    private var firstFiveIslandsComplete: String {
        firstFourIslandsComplete + "," + [
            "place-show-19", "place-show-99", "place-read-99", "place-away-99", "place-show-999", "place-read-9999",
        ].map { "\($0)=3" }.joined(separator: ",")
    }

    func testBalanceNodeFollowsTheHintsToTheHiddenNumber() {
        // Node 22 opens once node 21 (the first balance board) has stars too.
        app.launchArguments += ["-islandStars", firstFiveIslandsComplete + ",balance-pictures=3"]
        launch(level: .practice)
        tapScrollingIfNeeded(app.buttons["home.map"])
        let node = app.buttons["map.node.balance-hybrid"]
        XCTAssertTrue(node.waitForExistence(timeout: 5), "Balance node on the map")
        XCTAssertTrue(node.isEnabled, "Open once the first five islands and the first balance board are complete")
        node.tap()

        let symbols = element("balance.symbols")
        XCTAssertTrue(symbols.waitForExistence(timeout: 5), "The board is described as a sentence")
        XCTAssertTrue(symbols.label.hasPrefix("knoppen pluss"), "Hybrid board sentence: \(symbols.label)")
        let feedback = element("game.feedback")
        var moves = 0
        while !app.buttons["game.next"].exists, moves < 6 {
            tapScrollingIfNeeded(app.buttons["balance.hint"])
            XCTAssertTrue(feedback.waitForExistence(timeout: 5))
            let words = feedback.label.split(separator: " ").map(String.init)
            XCTAssertEqual(words.first, "Legg", "Hint names a card: \(feedback.label)")
            let polarity = words[1] == "minus" ? "minus" : "plus"
            let value = numbers(in: feedback.label).first ?? 0
            tapScrollingIfNeeded(app.buttons["balance.card.\(polarity).\(value)"])
            moves += 1
        }
        XCTAssertTrue(app.buttons["game.next"].waitForExistence(timeout: 5), "Following the hints opens the bud")
        XCTAssertTrue(feedback.label.hasPrefix("Knoppen åpnet seg"), "Solved feedback: \(feedback.label)")
        XCTAssertEqual(element("balance.stars").label, "3 stjerner", "The shortest solution earns three stars")
        // A single move is written out, because a Norwegian voice would read the digit in the wrong gender.
        XCTAssertEqual(element("balance.moves").label, moves == 1 ? "ett trekk brukt" : "\(moves) trekk brukt", "Move count on screen")
        keepScreenshot("Likevekt: the bud has opened")
        tapScrollingIfNeeded(app.buttons["challenge.back"])
        XCTAssertTrue(element("map.title").waitForExistence(timeout: 5), "Back on the map")
    }

    func testBuildUndoAndRestart() throws {
        launch(level: .practice)
        open("build")
        revealGrid(headed: "Tallbrikker")
        let pieces = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'build.piece.'"))
        XCTAssertTrue(pieces.element(boundBy: 4).waitForExistence(timeout: 5), "Five pieces rendered")
        let smallest = try XCTUnwrap(
            (0..<pieces.count)
                .compactMap { numbers(in: pieces.element(boundBy: $0).identifier).first }
                .min(),
            "At least one piece is offered"
        )
        tapScrollingIfNeeded(app.buttons["build.piece.\(smallest)"].firstMatch)
        XCTAssertEqual(firstNumber(of: element("build.currentTotal")), smallest)

        tapScrollingIfNeeded(app.buttons["build.selected.\(smallest)"])
        XCTAssertEqual(firstNumber(of: element("build.currentTotal")), 0, "Undo removes the piece")
        XCTAssertEqual(pieces.count, 5, "Piece is available again")

        tapScrollingIfNeeded(app.buttons["build.piece.\(smallest)"].firstMatch)
        tapScrollingIfNeeded(app.buttons["build.restart"])
        XCTAssertEqual(firstNumber(of: element("build.currentTotal")), 0, "Restart clears the selection")
    }
}
