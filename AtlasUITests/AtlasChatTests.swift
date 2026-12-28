import XCTest

/// The chat behind the Atlas button, with sample data and an assistant that always answers the same.
@MainActor
final class AtlasChatTests: XCTestCase {
    private func open(_ what: String = "") -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["--atlas-isolated-auth", "--atlas-persistent-auth"]
        app.launchEnvironment = ["ATLAS_STAGE": "chat", "ATLAS_SCENE": "multiSport", "ATLAS_OPEN": what]
        app.launch()
        return app
    }

    private func shot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func write(_ text: String, _ app: XCUIApplication) {
        let field = app.descendants(matching: .any).matching(identifier: "ask.text").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(text)
    }

    func testTilesLogAMeal() {
        let app = open(), food = app.buttons["ask.tile.food"]
        XCTAssertTrue(food.waitForExistence(timeout: 20))
        food.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        shot("typing")
        write("2 eggs, toast and a coffee", app)
        app.buttons["ask.send"].tap()
        let save = app.buttons["ask.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        XCTAssertEqual(save.label, "Save 3 entries")
        for _ in 0..<3 where !save.isHittable { app.swipeUp() }
        save.tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))
        XCTAssertFalse(save.exists)
        shot("saved")
    }

    func testAWorkoutAsksForItsLength() {
        let app = open("Did bench 3x8 at 60, then press 3x6 at 40"), save = app.buttons["ask.save"], length = app.buttons["45 min"]
        XCTAssertTrue(length.waitForExistence(timeout: 20))
        shot("workout")
        XCTAssertFalse(save.isEnabled)
        for _ in 0..<3 where !length.isHittable { app.swipeUp() }
        length.tap()
        XCTAssertTrue(save.waitForExistence(timeout: 5) && save.isEnabled)
        for _ in 0..<3 where !save.isHittable { app.swipeUp() }
        shot("length")
        save.tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))
        shot("workout-saved")
    }

    func testAnEntryCanBeChangedFirst() {
        let app = open("had 2 eggs, toast and coffee"), row = app.buttons.matching(NSPredicate(format: "label CONTAINS '2 eggs' AND label CONTAINS '143'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        for _ in 0..<3 where !row.isHittable { app.swipeUp() }
        row.tap()
        let energy = app.textFields["Energy"].firstMatch, done = app.buttons["entry.done"]
        XCTAssertTrue(energy.waitForExistence(timeout: 5))
        shot("edit-food")
        // Behind the number, so that Delete takes its digits.
        energy.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)).tap()
        energy.typeText(XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue + "210")
        done.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS '2 eggs' AND label CONTAINS '210'")).firstMatch.waitForExistence(timeout: 5))
    }

    func testAWorkoutCanBeChangedFirst() {
        let app = open("Did bench 3x8 at 60, 55 min, then press 3x6 at 40"), row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Push day'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        for _ in 0..<3 where !row.isHittable { app.swipeUp() }
        row.tap()
        XCTAssertTrue(app.buttons["Add a set"].firstMatch.waitForExistence(timeout: 5))
        shot("edit-workout")
        app.buttons["Add a set"].firstMatch.tap()
        XCTAssertTrue(app.textFields["Reps in set 4"].waitForExistence(timeout: 5))
        app.buttons["entry.done"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '4 × 8'")).firstMatch.waitForExistence(timeout: 5))
        shot("edited-workout")
    }

    func testOneTapDrinkAndUndo() {
        let app = open(), drink = app.buttons["ask.tile.drink"]
        XCTAssertTrue(drink.waitForExistence(timeout: 20))
        drink.tap()
        let water = app.buttons["Water 250 ml"]
        XCTAssertTrue(water.waitForExistence(timeout: 5))
        shot("drink")
        water.tap()
        let undo = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Undo'")).firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        shot("drink-saved")
        undo.tap()
        XCTAssertTrue(app.buttons["ask.save"].waitForExistence(timeout: 5))
    }

    func testASlashPicksWhatToLog() {
        let app = open(), field = app.descendants(matching: .any).matching(identifier: "ask.text").firstMatch
        write("/fo", app)
        let food = app.buttons["ask.command.food"]
        XCTAssertTrue(food.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["ask.command.weight"].exists)
        shot("slash")
        // The arrow picks the command as well. It never sends half a command as a question.
        app.buttons["ask.send"].tap()
        XCTAssertFalse(food.waitForExistence(timeout: 1))
        field.typeText("2 eggs, toast and a coffee")
        app.buttons["ask.send"].tap()
        XCTAssertTrue(app.buttons["ask.save"].waitForExistence(timeout: 10))
    }

    /// The gray idea in the empty field turns into real words with the space bar.
    func testSpaceTakesTheSuggestion() {
        let app = open(), field = app.descendants(matching: .any).matching(identifier: "ask.text").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["ask.send"].exists && app.buttons["ask.send"].isEnabled)
        shot("suggestion")
        field.typeText(" ")
        XCTAssertGreaterThan((field.value as? String ?? "").count, 5)
        XCTAssertTrue(app.buttons["ask.send"].isEnabled)
        shot("suggestion-taken")
    }

    func testAtlasPlansASessionThatCanBeSaved() {
        let app = open("Build me a push day"), save = app.buttons["routine.save"]
        XCTAssertTrue(app.staticTexts["Push day"].waitForExistence(timeout: 20))
        for _ in 0..<5 where !(save.exists && save.isHittable) { app.swipeUp() }
        shot("routine")
        XCTAssertTrue(app.buttons["routine.start"].exists && save.isHittable)
        write("Make it shorter", app)
        app.buttons["ask.send"].tap()
        XCTAssertTrue(app.staticTexts["Short push day"].waitForExistence(timeout: 10))
        shot("routine-shorter")
    }

    func testPullingUpShowsTheWholeChat() {
        let app = open(), history = app.buttons["ask.history"]
        XCTAssertTrue(app.buttons["ask.tile.food"].waitForExistence(timeout: 20))
        XCTAssertFalse(history.exists)
        app.swipeUp()
        XCTAssertTrue(history.waitForExistence(timeout: 5))
        shot("full")
        history.tap()
        XCTAssertTrue(app.navigationBars["Conversations"].waitForExistence(timeout: 5))
        shot("history")
    }

    func testTheFirstTime() {
        let app = open("intro"), next = app.buttons["intro.continue"]
        XCTAssertTrue(next.waitForExistence(timeout: 20))
        XCTAssertFalse(next.isEnabled)
        app.buttons["Lifting"].firstMatch.tap()
        app.buttons["Running"].firstMatch.tap()
        shot("intro-sports")
        next.tap()
        sleep(1)
        shot("intro-second")
        for _ in 0..<2 where !app.buttons["intro.done"].exists {
            let skip = app.buttons["intro.next"]
            for _ in 0..<4 where !(skip.exists && skip.isHittable) { app.swipeUp() }
            skip.tap()
            sleep(1)
            shot("intro-third")
        }
        let done = app.buttons["intro.done"]
        for _ in 0..<4 where !(done.exists && done.isHittable) { app.swipeUp() }
        shot("intro-sending")
        done.tap()
        XCTAssertTrue(app.buttons["ask.tile.food"].waitForExistence(timeout: 5))
        shot("intro-done")
    }
}
