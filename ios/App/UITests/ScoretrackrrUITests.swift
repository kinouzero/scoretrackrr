import XCTest

@MainActor
final class ScoretrackrrUITests: XCTestCase {
  private let app = XCUIApplication()

  private func launch(language: String = "en") {
    continueAfterFailure = false
    app.launchArguments = ["-AppleLanguages", "(\(language))", "-language", language]
    app.launch()
    check(app.buttons[language == "fr" ? "Jeux" : "Games"])
  }

  private func check(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(
      element.exists || element.waitForExistence(timeout: 10), element.description, file: file,
      line: line)
  }

  private func tap(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
    let control = app.buttons[name].firstMatch
    check(control, file: file, line: line)
    control.tap()
  }

  private func enter(_ value: String, in name: String) {
    let field = app.textFields[name].firstMatch
    check(field)
    field.tap()
    field.typeText(value)
    if !value.hasSuffix("\n") {
      // iPad can accept text before its keyboard finishes moving the form.
      // A hardware keyboard can leave the software keys hidden throughout.
      _ = app.keyboards.keys.firstMatch.waitForExistence(timeout: 5)
      XCTAssertEqual(field.value as? String, value)
    }
  }

  private func capture(_ name: String) {
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.name = name
    shot.lifetime = .keepAlways
    add(shot)
  }

  func testCatalogOpensEveryGameWithoutStartingAMatch() {
    launch()
    let names = [
      "421", "5000 / 10000", "6 nimmt!", "7 Wonders", "Belote / Coinche", "Cricket",
      "Dominoes", "Flip 7", "Mölkky", "Pétanque", "Qwixx", "Rummy", "Scrabble",
      "Skull King", "Skyjo", "Tarot", "That’s Pretty Clever!", "Time’s Up!", "UNO / UNO Flip",
      "X01", "Yams",
    ]
    for name in names {
      let play = app.buttons["Play " + name]
      for _ in 0..<4 {
        if play.exists { break }
        app.swipeUp(velocity: .slow)
      }
      check(play)
      play.tap()
      let create = app.buttons["Create match"]
      check(create)
      XCTAssertFalse(create.isEnabled, name)
      tap("Cancel")
    }
    check(app.buttons["Play Yams"])
  }

  func testLastGameRemainsReachableWhenRotating() {
    launch()
    defer { XCUIDevice.shared.orientation = .portrait }
    let last = app.buttons["Play Yams"]
    for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
      XCUIDevice.shared.orientation = orientation
      // Scroll in the new layout before querying hit points from the previous orientation.
      for _ in 0..<10 {
        app.swipeUp(velocity: .fast)
        if last.isHittable { break }
      }
      let frame = app.windows.firstMatch.frame
      XCTAssertEqual(frame.width > frame.height, orientation.isLandscape)
      XCTAssertTrue(last.isHittable)
      capture(orientation.isLandscape ? "Catalog landscape" : "Catalog portrait")
      last.tap()
      check(app.buttons["Create match"])
      tap("Cancel")
    }
  }

  func testNavigation() {
    launch()
    tap("Players")
    tap("Teams")
    check(app.buttons["Create team"])
    tap("Matches")
    check(app.staticTexts["Search matches"])
    tap("Stats")
    check(app.staticTexts["Statistics"])
    tap("Settings")
    check(app.staticTexts["General"])
    tap("Games")
    check(app.buttons["Favorites"])
  }

  func testFrenchCatalogAndSavedFavorite() {
    launch(language: "fr")
    enter("Zzzzzz\n", in: "Rechercher un jeu")
    check(app.staticTexts["Aucun jeu trouvé"])
    tap("Réinitialiser les filtres")
    enter("Yams\n", in: "Rechercher un jeu")
    let star = app.buttons["Favori · Yams"]
    check(star)
    if star.value as? String == "Activé" { star.tap() }
    star.tap()
    XCTAssertEqual(star.value as? String, "Activé")
    app.terminate()
    launch(language: "fr")
    tap("Favoris")
    check(app.buttons["Jouer à Yams"])
    XCTAssertEqual(star.value as? String, "Activé")
    capture("Favoris")
    star.tap()
    check(app.staticTexts["Aucun jeu trouvé"])
    tap("Réinitialiser les filtres")
    check(app.buttons["Favoris"])
  }

  private let players = ["Ada", "Ben"]

  private func openRoster() {
    launch()
    tap("Players")
    for name in players {
      let edit = app.buttons["Edit player · " + name]
      if edit.exists { continue }
      tap("Add player")
      let save = app.buttons["Save profile"]
      check(save)
      check(app.textFields["Email (optional)"])
      XCTAssertFalse(
        app.switches.matching(NSPredicate(format: "label BEGINSWITH 'Guest'")).firstMatch.exists)
      XCTAssertFalse(save.isEnabled)
      enter(name, in: "Name")
      XCTAssertTrue(save.isEnabled)
      tap("Save profile")
      check(edit)
    }
  }

  private func startMatch(_ game: String, search: String? = nil) {
    openRoster()
    tap("Games")
    enter((search ?? game) + "\n", in: "Search games")
    tap("Play " + game)
    let start = app.buttons["Create match"]
    check(start)
    XCTAssertFalse(start.isEnabled)
    for name in players { tap(name) }
    XCTAssertTrue(start.isEnabled)
    tap("Create match")
    check(app.buttons["Undo"])
    XCTAssertFalse(app.buttons["Undo"].isEnabled)
  }

  func testOptionalProfileEmailCanBeAddedLater() {
    openRoster()
    let edit = "Edit player · Ada"
    tap(edit)
    let email = "Email (optional)"
    enter("ada@example.org", in: email)
    tap("Save profile")
    check(app.buttons[edit])
    app.terminate()
    launch()
    tap("Players")
    tap(edit)
    check(app.textFields[email])
    XCTAssertEqual(app.textFields[email].value as? String, "ada@example.org")
    tap("Cancel")
  }

  func testScoreUndoAndResumeAfterRelaunch() {
    startMatch("Mölkky", search: "Molkky")
    check(app.staticTexts["Throw 1"])
    tap("+ 7")
    tap("Record throw")
    check(app.staticTexts["Throw 2"])
    check(app.staticTexts["7"])
    tap("Undo")
    tap("Confirm")
    check(app.staticTexts["Throw 1"])
    XCTAssertFalse(app.buttons["Undo"].isEnabled)
    tap("+ 9")
    tap("Record throw")
    check(app.staticTexts["Throw 2"])
    tap("Pause")
    check(app.buttons["Resume"].firstMatch)
    app.terminate()
    launch()
    tap("Matches")
    tap("Resume")
    check(app.staticTexts["Throw 2"])
    check(app.staticTexts["9"])
    capture("Resumed game")
    tap("+ 4")
    tap("Record throw")
    check(app.staticTexts["Throw 3"])
    check(app.staticTexts["9"])
    check(app.staticTexts["4"])
    tap("Pause")
    check(app.buttons["Resume"].firstMatch)
  }

  func testTeamRequiresANameAndMembers() {
    openRoster()
    capture("Players")
    tap("Teams")
    tap("Create team")
    let save = app.buttons["Save team"]
    check(save)
    XCTAssertFalse(save.isEnabled)
    for name in players { tap(name) }
    XCTAssertFalse(save.isEnabled)
    enter("Duo", in: "Team name")
    tap("Save team")
    check(app.buttons["Edit team · Duo"].firstMatch)
    capture("Team")
  }

  private func liveActivitiesSwitch() -> XCUIElement {
    tap("Settings")
    let activity = app.switches["Live Activities"].firstMatch
    for _ in 0..<4 {
      if activity.isHittable { break }
      app.swipeUp()
    }
    XCTAssertTrue(activity.isHittable)
    // SwiftUI exposes the labeled row and the switch inside it separately.
    let control = activity.switches.firstMatch
    return control.exists ? control : activity
  }

  func testLiveActivityLinkReopensTheCurrentScore() {
    launch()
    let activity = liveActivitiesSwitch()
    let wasEnabled = activity.value as? String == "1"
    if !wasEnabled { activity.tap() }
    check(app.staticTexts["The Lock Screen shows scores without player names."])
    app.terminate()
    startMatch("Mölkky", search: "Molkky")
    tap("+ 7")
    tap("Record throw")
    check(app.staticTexts["Throw 2"])
    XCUIDevice.shared.press(.home)
    // Give the system time to render the activity after leaving the scorecard.
    _ = app.wait(for: .runningBackgroundSuspended, timeout: 6)
    XCTAssertTrue([.runningBackground, .runningBackgroundSuspended].contains(app.state))
    capture("Live score")
    app.terminate()
    app.open(URL(string: "scoretrackrr://resume")!)
    check(app.staticTexts["Throw 2"])
    check(app.staticTexts["7"])
    tap("Pause")
    check(app.buttons["Resume"].firstMatch)
    if !wasEnabled { liveActivitiesSwitch().tap() }
  }

  func testX01RejectsTripleBullAndScoresTripleTwenty() {
    startMatch("X01")
    check(app.buttons["GranBoard"])
    tap("Bull (25)")
    XCTAssertFalse(app.buttons["Triple"].isEnabled)
    tap("20")
    tap("Triple")
    tap("Record dart")
    check(app.staticTexts["241"].firstMatch)
    check(app.staticTexts["T20"].firstMatch)
    capture("X01")
    tap("Pause")
    check(app.buttons["Resume"].firstMatch)
  }

  func testYamsPermitsOnlyLegalScoresForTheCurrentPlayer() {
    startMatch("Yams")
    tap("Ada · Twos")
    XCTAssertFalse(app.buttons["Ben · Twos"].exists)
    // The points grid is lazy and sits below the full score sheet on smaller displays.
    for _ in 0..<4 {
      if app.buttons["yams.points.4"].isHittable { break }
      app.swipeUp()
    }
    for points in [0, 2, 4, 6, 8, 10] {
      check(app.buttons["yams.points.\(points)"])
    }
    XCTAssertFalse(app.buttons["yams.points.3"].exists)
    tap("yams.points.4")
    tap("yams.submit")
    check(app.buttons["Ben · Twos"])
    XCTAssertFalse(app.buttons["Ada · Ones"].exists)
    capture("Yams")
    tap("Pause")
    check(app.buttons["Resume"].firstMatch)
  }
}
