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
      "421", "5000 / 10000", "6 nimmt!", "7 Wonders", "American pool", "Azul",
      "Belote / Coinche", "CABO", "Carcassonne", "Cricket", "Dominoes", "English pool",
      "Flip 7", "Mölkky", "Pétanque", "Poker", "Punto", "Qwixx", "Rummy", "Scrabble",
      "Skull King", "Skyjo", "Snooker", "Splendor", "Tarot", "That’s Pretty Clever!",
      "Ticket to Ride", "Time’s Up!", "Trio", "UNO / UNO Flip", "X01", "Yams",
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

  func testSettingsFoldWithoutLosingSelection() {
    launch()
    enter("Yams\n", in: "Games, players, matches")
    tap("Play Yams")
    check(app.buttons["Match settings"].firstMatch)
    XCTAssertFalse(app.switches["Joker"].exists)
    capture("Setup summary")
    tap("Match settings")
    let row = app.switches["Joker"].firstMatch
    check(row)
    let toggle = row.switches.firstMatch.exists ? row.switches.firstMatch : row
    let before = toggle.value as? String
    toggle.tap()
    tap("Match settings")
    XCTAssertFalse(row.exists)
    XCTAssertTrue(app.buttons["Create match"].isHittable)
    tap("Match settings")
    check(row)
    XCTAssertNotEqual(toggle.value as? String, before)
    tap("Cancel")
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

  private func openPracticeSetup(search: Bool = true) {
    launch()
    if search {
      enter("practice\n", in: "Games, players, matches")
    } else {
      let practice = app.buttons["Play Darts practice"]
      for _ in 0..<4 {
        if practice.exists && practice.isHittable { break }
        app.swipeUp(velocity: .slow)
      }
    }
    tap("Play Darts practice")
    check(app.staticTexts["Darts practice"])
    XCTAssertFalse(app.sheets.firstMatch.exists)
    if app.buttons["New session"].exists {
      tap("New session")
      let replace = app.alerts.buttons["New session"]
      if replace.waitForExistence(timeout: 1) { replace.tap() }
    }
  }

  private func checkFirstGame(_ name: String) {
    let first = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Play '")).firstMatch
    check(first)
    XCTAssertEqual(first.label, "Play " + name)
    XCTAssertTrue(first.isHittable)
  }

  func testPracticeHomeShortcut() {
    launch()
    XCUIDevice.shared.press(.home)
    let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let icon = home.icons["Scoretrackrr"].firstMatch
    if !icon.waitForExistence(timeout: 2) || !icon.isHittable { home.swipeLeft() }
    check(icon)
    icon.press(forDuration: 1.1)
    let shortcut = home.descendants(matching: .any)["Darts practice"].firstMatch
    check(shortcut)
    shortcut.tap()
    check(app.staticTexts["Darts practice"])
    XCTAssertFalse(app.sheets.firstMatch.exists)
    tap("Done")
  }

  func testTargetPracticeScoresOnlyTheSelectedRing() {
    openPracticeSetup()
    tap("Challenge")
    tap("Target practice")
    check(app.buttons["Start practice"])
    XCTAssertFalse(app.buttons["Start practice"].isEnabled)
    tap("Double")
    tap("20")
    tap("Start practice")
    check(app.staticTexts["D20"].firstMatch)
    tap("20")
    tap("Single")
    tap("20")
    tap("Miss")
    check(app.staticTexts["Finished"])
    check(app.staticTexts["1/3"].firstMatch)
    tap("Undo")
    check(app.staticTexts["1/2"].firstMatch)
    tap("Miss")
    tap("New session")
    tap("Done")
  }

  func testShanghaiRecordsPracticeHistory() {
    openPracticeSetup()
    tap("Challenge")
    tap("Shanghai")
    tap("Start practice")
    tap("1")
    tap("Double")
    tap("1")
    tap("Triple")
    tap("1")
    check(app.staticTexts["Finished"])
    check(app.staticTexts["Practice history"])
    capture("Completed Shanghai")
    tap("Undo")
    check(app.segmentedControls.buttons["Triple"].firstMatch)
    XCTAssertFalse(app.staticTexts["Practice history"].exists)
    tap("Triple")
    tap("1")
    check(app.staticTexts["Finished"])
    tap("New session")
    check(app.buttons["Start practice"])
    check(app.staticTexts["Practice history"])
    tap("Done")
  }

  func testPracticeSurvivesOpeningDartsStatistics() {
    openPracticeSetup(search: false)
    tap("Challenge")
    tap("Bob’s 27")
    capture("Darts setup")
    tap("Start practice")
    check(app.staticTexts["27"])
    tap("1")
    // The external scoreboard can show the same number in a second window.
    let score = app.scrollViews.staticTexts["29"]
    check(score)
    XCTAssertFalse(app.buttons["Games"].exists)
    // Tap the side margin beside the read-only score, clear of the keypad on phones.
    let scoreY = score.frame.midY - app.frame.minY
    app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 6, dy: scoreY)).tap()
    check(score)
    capture("Bob’s 27")
    tap("Done")
    checkFirstGame("Darts practice")
    tap("Stats")
    tap("Darts")
    check(app.navigationBars["Darts statistics"])
    capture("Darts statistics")
    tap("Close")
    tap("Games")
    tap("Play Darts practice")
    check(score)
    tap("Undo")
    check(app.staticTexts["27"])
    tap("Done")
    app.terminate()
    launch()
    checkFirstGame("Darts practice")
  }

  // Large layouts keep the sections side by side. Compact ones push a detail page.
  private func settingsSection(_ name: String, french: Bool = false) {
    let index = app.buttons[french ? "Apparence" : "Appearance"].firstMatch
    if !index.exists, app.navigationBars.firstMatch.buttons.firstMatch.exists {
      app.navigationBars.firstMatch.buttons.firstMatch.tap()
      check(index)
    }
    if index.exists { tap(name) }
  }

  func testAccentChangesInPlace() throws {
    launch()
    tap("Settings")
    let general = app.buttons["General"].firstMatch
    let original = general.exists ? general.screenshot().image.pngData() : nil
    settingsSection("Appearance")
    let color = app.buttons["Gold"].isSelected ? "Cyan" : "Gold"
    tap(color)
    XCTAssertTrue(app.buttons[color].isSelected)
    check(app.staticTexts[color])
    if let original {
      // Only the accent icon changes in this row when returning from Appearance.
      app.navigationBars.firstMatch.buttons.firstMatch.tap()
      check(general)
      XCTAssertNotEqual(try XCTUnwrap(general.screenshot().image.pngData()), original)
    }
  }

  func testSitcomSoundPreviews() throws {
    launch()
    tap("Settings")
    settingsSection("Darts")
    let style = try XCTUnwrap(app.buttons["Sound style"].firstMatch.value as? String)
    let row = app.switches["Sound effects"].firstMatch
    check(row)
    let toggle = row.switches.firstMatch.exists ? row.switches.firstMatch : row
    let enabled = toggle.value as? String == "1"
    if !enabled { toggle.tap() }
    tap("Sound style")
    tap("Crowd")
    for cue in ["Miss", "Bust", "Turn change"] {
      tap("Preview a reaction")
      tap(cue)
    }
    toggle.tap()
    XCTAssertFalse(app.buttons["Preview a reaction"].firstMatch.isEnabled)
    if enabled { toggle.tap() }
    tap("Sound style")
    tap(style)
  }

  func testAppearanceAndAudioSettingsPersist() {
    launch()
    defer { XCUIDevice.shared.orientation = .portrait }
    let tablet = UIDevice.current.userInterfaceIdiom == .pad
    if tablet { XCUIDevice.shared.orientation = .landscapeLeft }
    tap("Settings")
    settingsSection("Darts")
    tap("Sound style")
    tap("Crystal")
    settingsSection("Appearance")
    let color = app.buttons["Gold"].isSelected ? "Cyan" : "Gold"
    tap(color)
    tap("Game theme")
    tap("Lagoon")
    settingsSection("Live scores")
    tap("Male")
    tap("Personality")
    tap("Enthusiastic")
    let spoken = app.switches["Spoken scores"].firstMatch
    check(spoken)
    let control = spoken.switches.firstMatch.exists ? spoken.switches.firstMatch : spoken
    let wasEnabled = control.value as? String == "1"
    if !wasEnabled { control.tap() }
    check(app.buttons["Preview announcement"])
    XCTAssertTrue(app.buttons["Preview announcement"].isEnabled)
    if tablet { capture("Settings landscape") }
    XCTAssertTrue(app.buttons["Male"].isSelected)
    if !wasEnabled { control.tap() }
    app.terminate()
    XCUIDevice.shared.orientation = .portrait
    launch()
    tap("Settings")
    settingsSection("Appearance")
    check(app.buttons[color])
    XCTAssertTrue(app.buttons[color].isSelected)
    for (section, menu, value) in [
      ("Appearance", "Game theme", "Lagoon"), ("Darts", "Sound style", "Crystal"),
      ("Live scores", "Personality", "Enthusiastic"),
    ] {
      if section != "Appearance" { settingsSection(section) }
      let choice = app.buttons[menu].firstMatch
      check(choice)
      XCTAssertEqual(choice.value as? String, value)
    }
    check(app.buttons["Male"])
    XCTAssertTrue(app.buttons["Male"].isSelected)
    capture("Settings portrait")
    if tablet {
      app.terminate()
      launch(language: "fr")
      XCUIDevice.shared.orientation = .landscapeLeft
      tap("Réglages")
      check(app.buttons["Personnalité"].firstMatch)
      XCTAssertEqual(app.buttons["Personnalité"].firstMatch.value as? String, "Enthousiaste")
      XCTAssertEqual(app.buttons["Thème de jeu"].firstMatch.value as? String, "Lagon")
      let sample = app.buttons["Écouter un exemple"].firstMatch
      check(sample)
      XCTAssertEqual(sample.isEnabled, wasEnabled)
      let french = app.switches["Annonces vocales"].firstMatch
      let toggle = french.switches.firstMatch.exists ? french.switches.firstMatch : french
      if !wasEnabled { toggle.tap() }
      XCTAssertTrue(sample.isEnabled)
      capture("Réglages")
      if !wasEnabled { toggle.tap() }
    }
  }

  func testAnnouncementPersonalities() {
    launch(language: "fr")
    let tablet = UIDevice.current.userInterfaceIdiom == .pad
    defer { XCUIDevice.shared.orientation = .portrait }
    if tablet { XCUIDevice.shared.orientation = .landscapeLeft }
    tap("Réglages")
    settingsSection("Scores en direct", french: true)
    func toggle(_ key: String) -> XCUIElement {
      let element = app.switches[key].firstMatch
      check(element)
      return element.switches.firstMatch.exists ? element.switches.firstMatch : element
    }
    let speech = toggle("Annonces vocales")
    let original = speech.value as? String == "1"
    if !original { speech.tap() }
    tap("Masculine")
    XCTAssertTrue(app.buttons["Masculine"].isSelected)
    tap("Féminine")
    XCTAssertTrue(app.buttons["Féminine"].isSelected)
    tap("Personnalité")
    for option in ["Naturelle", "Posée", "Enthousiaste", "Taquine"] {
      check(app.buttons[option].firstMatch)
    }
    capture("Personnalités")
    tap("Taquine")
    let replies = toggle("Répliques")
    if replies.value as? String != "1" { replies.tap() }
    tap("Écouter un exemple")
    capture("Répliques")
    replies.tap()
    app.terminate()
    XCUIDevice.shared.orientation = .portrait
    launch()
    tap("Settings")
    settingsSection("Live scores")
    check(app.buttons["Personality"].firstMatch)
    XCTAssertEqual(app.buttons["Personality"].firstMatch.value as? String, "Playful")
    let saved = toggle("Reactions")
    XCTAssertEqual(saved.value as? String, "0")
    saved.tap()
    tap("Personality")
    tap("Natural")
    XCTAssertFalse(app.switches["Reactions"].firstMatch.exists)
    if !original { toggle("Spoken scores").tap() }
    tap("Male")
    app.terminate()
    launch(language: "fr")
    tap("Réglages")
    settingsSection("Scores en direct", french: true)
    check(app.buttons["Féminine"])
    XCTAssertTrue(app.buttons["Féminine"].isSelected)
  }

  func testNavigation() {
    func openTablesAndReturn() {
      check(app.buttons["Game nights & tournaments"])
      tap("Game tables")
      check(app.navigationBars["Game tables"])
      tap("Close")
      check(app.buttons["Game tables"])
    }

    launch()
    check(app.buttons["What shall we play?"])
    XCTAssertFalse(app.buttons["Darts lab"].exists)
    capture("Games")
    openTablesAndReturn()
    tap("Players")
    check(app.buttons["Friend groups"])
    capture("Players")
    enter("Zzzzzz\n", in: "Name or email")
    tap("Reset filters")
    check(app.buttons["Add player"])
    tap("Teams")
    check(app.buttons["Create team"])
    tap("Matches")
    check(app.staticTexts["Search matches"])
    capture("Matches")
    openTablesAndReturn()
    check(app.staticTexts["Search matches"])
    tap("Stats")
    check(app.staticTexts["Statistics"])
    check(app.buttons["Seasons and awards"])
    capture("Statistics")
    tap("Settings")
    check(app.descendants(matching: .any)["General"].firstMatch)
    capture("Settings")
    tap("Games")
    check(app.buttons["Favorites"])
  }

  func testFrenchCatalogAndSavedFavorite() {
    launch(language: "fr")
    capture("Jeux")
    enter("Zzzzzz\n", in: "Jeux, joueurs, parties")
    check(app.staticTexts["Aucun jeu trouvé"])
    tap("Réinitialiser les filtres")
    enter("Yams\n", in: "Jeux, joueurs, parties")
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

  func testPracticeIsPlayableFromFavorites() {
    launch(language: "fr")
    enter("entrainement\n", in: "Jeux, joueurs, parties")
    let star = app.buttons["Favori · Entraînement fléchettes"]
    check(star)
    if star.value as? String != "Activé" { star.tap() }
    tap("Favoris")
    tap("Jouer à Entraînement fléchettes")
    check(app.staticTexts["Entraînement fléchettes"])
    XCTAssertFalse(app.sheets.firstMatch.exists)
    XCTAssertFalse(app.buttons["Créer la partie"].exists)
    tap("Terminer")
    star.tap()
    check(app.staticTexts["Aucun jeu trouvé"])
  }

  private let players = ["Ada", "Ben"]

  private func addPlayer(_ name: String) {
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
    check(app.buttons["Edit player · " + name])
  }

  private func openRoster(adding extraPlayers: [String] = []) {
    launch()
    tap("Players")
    for name in players + extraPlayers where !app.buttons["Edit player · " + name].exists {
      addPlayer(name)
    }
  }

  func testCancelingBulkDeletionKeepsSelectedPlayersAccessibleInFrench() {
    openRoster()
    app.terminate()
    launch(language: "fr")
    tap("Joueurs")
    tap("Sélectionner")
    for name in players { tap(name) }
    tap("Supprimer la sélection")
    let alert = app.alerts.firstMatch
    check(alert.staticTexts["Joueurs · 2"])
    alert.buttons["Annuler"].tap()
    for name in players {
      let player = app.buttons[name]
      XCTAssertTrue(player.isHittable)
      XCTAssertTrue(player.isSelected)
    }
    capture("Selected players")
  }

  func testPlayerDeletionFromSearchCanBeCanceledAndConfirmed() {
    launch()
    tap("Players")
    let name = "Robin \(UUID().uuidString.prefix(6))"
    let edit = app.buttons["Edit player · " + name]
    addPlayer(name)
    enter(name, in: "Name or email")
    tap("Delete · " + name)
    capture("Player deletion")
    let alert = app.alerts.firstMatch
    check(alert.staticTexts[name])
    XCTAssertTrue(alert.buttons["Delete"].isHittable)
    XCTAssertTrue(alert.buttons["Cancel"].isHittable)
    alert.buttons["Cancel"].tap()
    check(edit)
    XCTAssertEqual(app.textFields["Name or email"].value as? String, name)
    tap("Delete · " + name)
    check(alert.buttons["Delete"])
    alert.buttons["Delete"].tap()
    tap("Reset filters")
    XCTAssertFalse(edit.exists)
  }

  private func startMatch(_ game: String, search: String? = nil, suspense: Bool = false) {
    openRoster()
    tap("Games")
    enter((search ?? game) + "\n", in: "Games, players, matches")
    tap("Play " + game)
    if suspense {
      tap("Match settings")
      let hidden = app.switches["Suspense mode · hide totals"].firstMatch
      check(hidden)
      let control = hidden.switches.firstMatch.exists ? hidden.switches.firstMatch : hidden
      if control.value as? String != "1" { control.tap() }
      XCTAssertEqual(control.value as? String, "1")
      tap("Match settings")
    }
    let start = app.buttons["Create match"]
    check(start)
    XCTAssertFalse(start.isEnabled)
    for name in players { tap(name) }
    XCTAssertTrue(start.isEnabled)
    tap("Create match")
    check(app.buttons["Correct score"])
    XCTAssertFalse(app.buttons["Correct score"].isEnabled)
    check(app.buttons["Show navigation"])
    XCTAssertFalse(app.buttons["Games"].exists)
  }

  func testPrimaryProfileDefaultsToMyStats() {
    openRoster()
    func setPrimary(_ label: String, _ enabled: Bool) {
      let option = app.switches[label].firstMatch
      check(option)
      let toggle = option.switches.firstMatch.exists ? option.switches.firstMatch : option
      if (toggle.value as? String == "1") != enabled { toggle.tap() }
    }
    func checkSelection(_ label: String, _ expected: String) {
      let filter = app.buttons[label].firstMatch
      check(filter)
      XCTAssertEqual(filter.value as? String, expected)
    }

    tap("Edit player · Ada")
    setPrimary("Primary profile", true)
    capture("Primary profile")
    tap("Save profile")
    check(app.buttons["Edit player · Ada"])
    capture("Primary player list")
    tap("Edit player · Ben")
    setPrimary("Primary profile", true)
    tap("Cancel")
    tap("Stats")
    checkSelection("Player", "Ada")
    check(app.staticTexts["Daily challenge"])
    tap("My progress")
    check(app.staticTexts["Previous 30 days"])
    capture("Primary stats")
    tap("Games")
    tap("Play 421")
    let create = app.buttons["Create match"]
    check(create)
    XCTAssertFalse(create.isEnabled)
    tap("Ben")
    XCTAssertTrue(create.isEnabled, "Ada should already be in the playing order")
    tap("Cancel")
    tap("Stats")
    tap("Player")
    tap("All players")
    tap("Games")
    tap("Stats")
    checkSelection("Player", "All players")
    app.terminate()
    launch(language: "fr")
    tap("Stats")
    checkSelection("Joueur", "Ada")
    tap("Jeux")
    tap("Joueurs")
    tap("Modifier le joueur · Ben")
    setPrimary("Profil principal", true)
    capture("Profil principal")
    tap("Enregistrer le profil")
    check(app.buttons["Modifier le joueur · Ben"])
    capture("Liste de joueurs")
    tap("Stats")
    checkSelection("Joueur", "Ben")
    tap("Jeux")
    tap("Joueurs")
    tap("Modifier le joueur · Ben")
    setPrimary("Profil principal", false)
    tap("Enregistrer le profil")
    check(app.buttons["Modifier le joueur · Ben"])
    tap("Stats")
    check(app.staticTexts["Statistiques"])
    if app.buttons["Joueur"].firstMatch.exists {
      checkSelection("Joueur", "Tous")
    } else {
      check(app.staticTexts["Terminez une partie pour consulter vos statistiques."])
    }
  }

  func testNewProfileKeepsItsProposedColor() throws {
    launch()
    tap("Players")
    tap("Add player")
    app.swipeUp()
    let picker = app.buttons["customColor"]
    check(picker)
    let color = try XCTUnwrap(picker.value as? String)
    XCTAssertTrue(color.hasPrefix("#"))
    let name = "Robin \(UUID().uuidString.prefix(6))"
    enter(name, in: "Name")
    XCTAssertEqual(picker.value as? String, color)
    tap("Save profile")
    tap("Edit player · " + name)
    check(picker)
    XCTAssertEqual(picker.value as? String, color)
    tap("Cancel")
    tap("Delete · " + name)
    let delete = app.alerts.firstMatch.buttons["Delete"]
    check(delete)
    delete.tap()
  }

  func testOptionalProfileEmailCanBeAddedLater() {
    openRoster()
    let edit = "Edit player · Ada"
    tap(edit)
    tap("Red")
    XCTAssertTrue(app.buttons["Red"].isSelected)
    let email = "Email (optional)"
    enter("ada@example.org", in: email)
    tap("Save profile")
    check(app.buttons[edit])
    app.terminate()
    launch()
    enter("Ada\n", in: "Games, players, matches")
    tap(edit)
    check(app.textFields[email])
    XCTAssertEqual(app.textFields[email].value as? String, "ada@example.org")
    XCTAssertTrue(app.buttons["Red"].isSelected)
    tap("Cancel")
  }

  func testScoreUndoAndResumeAfterRelaunch() {
    startMatch("Mölkky", search: "Molkky")
    tap("match.outdoor")
    check(app.staticTexts["Throw 1"])
    tap("+ 7")
    tap("Record throw")
    check(app.staticTexts["Throw 2"])
    check(app.staticTexts["7"].firstMatch)
    capture("Score saved")
    tap("score.quickUndo")
    check(app.staticTexts["Throw 1"])
    XCTAssertFalse(app.buttons["Correct score"].isEnabled)
    XCTAssertFalse(app.buttons["score.quickUndo"].exists)
    tap("Show navigation")
    check(app.buttons["Games"])
    tap("Hide navigation")
    XCTAssertFalse(app.buttons["Games"].exists)
    tap("+ 9")
    tap("Record throw")
    check(app.staticTexts["Throw 2"])
    tap("Pause")
    check(app.buttons["Resume"].firstMatch)
    app.terminate()
    launch()
    checkFirstGame("Mölkky")
    tap("Matches")
    tap("Resume")
    check(app.staticTexts["Throw 2"])
    check(app.staticTexts["9"])
    check(app.staticTexts["Back in play"])
    capture("Resumed game")
    tap("match.outdoor")
    tap("+ 4")
    tap("Record throw")
    check(app.staticTexts["Throw 3"])
    XCTAssertFalse(app.staticTexts["Back in play"].exists)
    check(app.staticTexts["9"])
    check(app.staticTexts["4"].firstMatch)
    tap("history.toggle")
    check(app.buttons["Collapse history"])
    tap("history.toggle")
    tap("Correct score")
    tap("Confirm")
    check(app.staticTexts["Throw 2"])
    tap("Pause")
    check(app.buttons["Resume"].firstMatch)
    tap("Games")
    tap("Recent matches")
    tap("Full history")
    check(app.staticTexts["Search matches"])
    check(app.buttons["Resume"].firstMatch)
  }

  func testResultsRematchAndMonthlyProgress() {
    startMatch("Mölkky", search: "Molkky")
    for score in [12, 1, 12, 1, 12, 1, 12, 1, 2] {
      tap("+ " + String(score))
      tap("Record throw")
    }
    check(app.staticTexts["Score entries · 9"].firstMatch)
    capture("Results")
    tap("Rematch")
    check(app.staticTexts["Throw 1"])
    tap("Pause")
    tap("Match series · 2")
    check(app.buttons["View"].firstMatch)
    check(app.buttons["Resume"].firstMatch)
    capture("Match series")

    tap("Stats")
    if !app.buttons["Progress"].exists { tap("General") }
    tap("Progress")
    tap("12 months")
    let month = app.buttons.matching(NSPredicate(format: "value == %@", "Matches · 1")).firstMatch
    check(month)
    month.tap()
    XCTAssertTrue(month.isSelected)
    capture("Monthly progress")
    let game = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Mölkky")).firstMatch
    check(game)
    game.tap()
    check(app.buttons["All months"])
    XCTAssertTrue(month.isSelected)
    tap("3 months")
    XCTAssertTrue(app.buttons["3 months"].isSelected)
  }

  func testCompetitionSetup() {
    openRoster()
    app.terminate()
    launch(language: "fr")
    tap("Soirées et tournois")
    // Repeat runs on the same simulator can already have saved events.
    if app.buttons["Nouvel événement"].exists { tap("Nouvel événement") }
    let save = app.buttons["Enregistrer"]
    check(save)
    XCTAssertFalse(save.isEnabled)
    XCTAssertFalse(app.buttons["Jeu"].exists)
    capture("Game night setup")

    let name = app.textFields["Nom"]
    check(name)
    XCUIDevice.shared.orientation = .landscapeLeft
    defer { XCUIDevice.shared.orientation = .portrait }
    name.tap()
    name.typeText("Samedi")
    if app.keyboards.keys.firstMatch.waitForExistence(timeout: 3) {
      let bar = app.navigationBars["Nouvel événement"]
      XCTAssertGreaterThanOrEqual(name.frame.minY, bar.frame.maxY)
      XCTAssertLessThanOrEqual(name.frame.maxY, app.keyboards.firstMatch.frame.minY)
    }
    capture("Event keyboard in landscape")
    name.typeText("\n")
    XCUIDevice.shared.orientation = .portrait

    func saveEvent(_ title: String) {
      for player in players {
        let candidate = app.buttons[player].firstMatch
        for _ in 0..<4 {
          if candidate.isHittable { break }
          app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(candidate.isHittable)
        candidate.tap()
      }
      XCTAssertTrue(save.isEnabled && save.isHittable)
      save.tap()
      check(app.navigationBars[title])
    }

    tap("Format")
    tap("Championnat permanent")
    check(app.staticTexts["Première journée"])
    tap("Format")
    tap("Championnat")
    XCTAssertFalse(app.staticTexts["Première journée"].exists)
    tap("Jeu")
    // On iPad the menu's collection frame extends outside its popover.
    // Start the gesture on a visible row so it cannot dismiss the menu.
    let x01 = app.buttons["X01"].firstMatch
    if !x01.exists || !x01.isHittable {
      let row = app.buttons["CABO"].firstMatch
      check(row)
      XCTAssertTrue(row.isHittable)
      // XCTest can report a partially clipped row as hittable. Scroll from a fixed
      // point inside the menu until X01 stops moving at the end of the list.
      let point = row.frame
      let start = app.coordinate(withNormalizedOffset: .zero)
        .withOffset(CGVector(dx: point.midX, dy: point.midY))
      var lastY: CGFloat?
      for _ in 0..<6 {
        start.press(
          forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -210)),
          withVelocity: .fast, thenHoldForDuration: 0.2)
        guard x01.exists && x01.isHittable else { continue }
        let currentY = x01.frame.midY
        if let lastY, abs(currentY - lastY) < 1 { break }
        lastY = currentY
      }
    }
    XCTAssertTrue(x01.isHittable)
    x01.tap()
    XCTAssertEqual(app.buttons["Jeu"].value as? String, "X01")
    capture("Tournament setup")
    saveEvent("Samedi")
    check(app.buttons["Jouer à · X01"])
    tap("Retour")
    check(app.buttons["Nouvel événement"])
    capture("Saved events")
    tap("Nouvel événement")
    check(name)
    XCTAssertFalse(app.buttons["Jeu"].exists)
    enter("Dimanche\n", in: "Nom")
    saveEvent("Dimanche")
    check(app.buttons["Jeu"])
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

  func testRandomTeamsUseOnlyThePlayersChosenForTheDraw() throws {
    openRoster(adding: ["Chris"])
    tap("Select")
    for name in players { tap(name) }
    tap("Draw random teams")
    let draw = app.buttons["Draw teams"].firstMatch
    check(draw)
    for name in players { XCTAssertTrue(app.buttons[name].firstMatch.isSelected) }
    XCTAssertFalse(app.buttons["Chris"].firstMatch.isSelected)
    tap("Cancel")
    tap("Done")

    tap("Teams")
    tap("Draw random teams")
    check(draw)
    XCTAssertFalse(draw.isEnabled)
    XCTAssertFalse(app.buttons["Clear selection"].isEnabled)
    tap("Ada")
    XCTAssertFalse(draw.isEnabled)
    enter("Ben\n", in: "Name or email")
    tap("Ben")
    XCTAssertTrue(draw.isEnabled)
    draw.tap()
    // The short sheet can leave previously saved teams visible behind the preview.
    let preview = app.scrollViews.containing(.textField, identifier: "Team name").firstMatch
    check(preview.staticTexts["Ada"].firstMatch)
    check(preview.staticTexts["Ben"].firstMatch)
    XCTAssertFalse(preview.staticTexts["Chris"].exists)

    tap("Change participants")
    tap("Ben")
    XCTAssertFalse(draw.isEnabled)
    XCTAssertFalse(app.buttons["Create teams"].exists)
    tap("Chris")
    capture("Selected players for the draw")
    draw.tap()
    check(app.buttons["Create teams"])
    tap("Shuffle")
    check(preview.staticTexts["Chris"].firstMatch)
    check(preview.staticTexts["Ada"].firstMatch)
    XCTAssertFalse(preview.staticTexts["Ben"].exists)
    capture("Team preview")
    let names = try (0..<2).map {
      try XCTUnwrap(preview.textFields.matching(identifier: "Team name").element(boundBy: $0).value as? String)
    }
    tap("Create teams")
    let saved = names.map { name in
      // The directory loads rows lazily. Search by name even when other teams already exist.
      enter(name + "\n", in: "Team or player name")
      let row = app.buttons["Edit team · " + name].firstMatch
      check(row)
      let members = row.value as? String ?? ""
      tap("Clear search")
      return members
    }.joined(separator: ", ")
    XCTAssertTrue(saved.contains("Ada") && saved.contains("Chris"))
    XCTAssertFalse(saved.contains("Ben"))
  }

  func testTeamDrawAdjustsTheTeamCountAfterPlayersLeave() {
    let others = ["Camille", "Sacha"]
    openRoster(adding: others)
    app.terminate()
    launch(language: "fr")
    tap("Joueurs")
    tap("Équipes")
    tap("Tirer au sort des équipes")
    for name in players + others { tap(name) }
    let stepper = app.steppers.firstMatch
    check(stepper)
    capture("Participants")
    tap("Tirer au sort")
    let save = app.buttons["Créer les équipes"]
    check(save)
    capture("Proposition")
    let preview = app.scrollViews.containing(.textField, identifier: "Nom de l’équipe").firstMatch
    let fields = preview.textFields.matching(identifier: "Nom de l’équipe")
    XCTAssertEqual(fields.count, 2)
    tap("Changer les participants")
    stepper.buttons.element(boundBy: 1).tap()
    tap("Tirer au sort")
    check(save)
    XCTAssertEqual(fields.count, 3)
    tap("Changer les participants")
    for name in others { tap(name) }
    tap("Tirer au sort")
    check(save)
    XCTAssertEqual(fields.count, 2)
    for name in players { check(preview.staticTexts[name].firstMatch) }
    for name in others { XCTAssertFalse(preview.staticTexts[name].exists) }
  }

  func testTeamLineupsStayVisibleDuringTimedTurns() {
    let partners = ["Dana", "Chris"]
    openRoster(adding: partners)
    let teams = [("Red", Array(players.reversed())), ("Blue", partners)]
    tap("Teams")
    for (name, members) in teams where !app.buttons["Edit team · " + name].exists {
      tap("Create team")
      for member in members { tap(member) }
      enter(name, in: "Team name")
      tap("Save team")
      check(app.buttons["Edit team · " + name])
    }
    tap("Games")
    enter("Time\n", in: "Games, players, matches")
    tap("Play Time’s Up!")
    for (name, members) in teams { tap(name + " · " + members.joined(separator: ", ")) }
    tap("Create match")

    func checkLineups() {
      for (_, members) in teams {
        let names = app.staticTexts[members.joined(separator: " · ")]
        check(names)
        XCTAssertTrue(names.isHittable)
      }
      let active = app.descendants(matching: .any)["match.currentPlayer"].firstMatch
      check(active)
      XCTAssertTrue(active.label.contains("Red") && active.label.contains("Ben"), active.label)
    }
    checkLineups()
    tap("Start timer")
    check(app.buttons["Pause timer"])
    checkLineups()
    capture("Team lineups during countdown")
  }

  private func liveActivitiesSwitch() -> XCUIElement {
    tap("Settings")
    settingsSection("Live scores")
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
    let firstDart = app.buttons["darts.correct.1"].firstMatch
    check(firstDart)
    XCTAssertEqual(firstDart.value as? String, "T20")
    capture("X01")
    let quick = app.switches["darts.quickEntry"].firstMatch
    check(quick)
    quick.tap()
    XCTAssertFalse(app.buttons["Record dart"].exists)
    tap("Triple")
    XCTAssertFalse(app.buttons["Bull (25)"].isEnabled)
    tap("19")
    check(app.staticTexts["184"].firstMatch)
    tap("score.quickUndo")
    check(app.staticTexts["241"].firstMatch)
    quick.tap()
    check(app.buttons["Record dart"])
    firstDart.tap()
    check(app.buttons["history.save"])
    // The scorecard's pad remains mounted beneath the correction sheet.
    guard let double = app.buttons.matching(identifier: "Double").allElementsBoundByIndex.last(where: \.isHittable)
    else { return XCTFail("The correction pad is not accessible") }
    double.tap()
    check(app.staticTexts["Updated scores"])
    tap("history.save")
    check(app.staticTexts["261"].firstMatch)
    XCTAssertEqual(firstDart.value as? String, "D20")
    tap("Show navigation")
    tap("Games")
    if app.buttons["Clear search"].exists { tap("Clear search") }
    let resume = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Resume")).firstMatch
    check(resume)
    XCTAssertTrue(resume.isHittable)
    capture("Current match in Games")
    resume.tap()
    check(app.staticTexts["261"].firstMatch)
    tap("Pause")
    check(app.buttons["Resume"].firstMatch)
  }

  func testSuspenseRevealsRankingFromLastToFirst() {
    startMatch("6 nimmt!", search: "nimmt", suspense: true)
    check(app.staticTexts["Totals hidden"].firstMatch)
    let fields = app.textFields
    fields.element(boundBy: 0).tap()
    fields.element(boundBy: 0).typeText("70")
    tap("score.nextField")
    app.typeText("4")
    tap("score.finishFields")
    tap("Record penalties")
    check(app.buttons["match.reveal"])
    XCTAssertFalse(app.buttons["Rematch"].exists)
    capture("Suspense")
    tap("match.reveal")
    check(app.staticTexts["#2 Ada, 70"].firstMatch)
    XCTAssertFalse(app.buttons["Rematch"].exists)
    tap("match.reveal")
    check(app.buttons["Rematch"])
  }

  func testRoundFieldsFollowPlayerOrder() {
    startMatch("6 nimmt!", search: "nimmt")
    let fields = app.textFields
    check(fields.element(boundBy: 1))
    fields.element(boundBy: 0).tap()
    fields.element(boundBy: 0).typeText("3")
    tap("score.nextField")
    XCTAssertFalse(app.buttons["score.nextField"].exists)
    app.typeText("7")
    capture("Round entry")
    tap("score.finishFields")
    XCTAssertFalse(app.buttons["score.finishFields"].exists)
    XCTAssertEqual(fields.element(boundBy: 0).value as? String, "3")
    XCTAssertEqual(fields.element(boundBy: 1).value as? String, "7")
    tap("Pause")
    check(app.buttons["Resume"].firstMatch)
  }

  func testYamsPermitsOnlyLegalScoresForTheCurrentPlayer() {
    startMatch("Yams")
    XCTAssertFalse(app.buttons["Ada · Ones"].isSelected)
    tap("Ada · Twos")
    XCTAssertFalse(app.buttons["Ben · Twos"].exists)
    check(app.buttons["yams.points.4"])
    XCTAssertTrue(app.buttons["yams.points.4"].isHittable)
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

  func testNamedSetupsSearch() {
    openRoster()
    tap("Games")
    enter("Qwixx\n", in: "Games, players, matches")
    tap("Play Qwixx")
    for player in players where !app.buttons["Remove · " + player].exists { tap(player) }
    XCTAssertTrue(app.buttons["Create match"].isEnabled)
    tap("Save setup")
    enter("Midweek", in: "Setup name")
    tap(app.buttons["Replace setup"].exists ? "Replace setup" : "Save")
    check(app.buttons["Saved"].firstMatch)
    tap("Cancel")
    app.terminate()
    launch()
    enter("Midweek\n", in: "Games, players, matches")
    tap("Midweek · Qwixx")
    check(app.buttons["Create match"])
    XCTAssertTrue(app.buttons["Create match"].isEnabled)
    for player in players { check(app.buttons["Remove · " + player]) }
    tap("Cancel")
  }
}
