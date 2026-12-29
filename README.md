# Scoretrackrr

Keep score for **21 games** on an iPhone, iPad, Android phone or tablet. Save players and teams, play offline and pick up a match where you left off. You can play without a Scoretrackrr account.

- **iPhone and iPad** · [Install the beta with TestFlight](https://github.com/kinouzero/scoretrackrr/wiki/Install-and-Update#try-the-beta-on-iphone-or-ipad) when enrollment is open.
- **Android** · [Join a Google Play test by invitation or install the signed APK from GitHub](https://github.com/kinouzero/scoretrackrr/wiki/Install-and-Update#android-phones-and-tablets) when a build is available. You can also [build a test APK](CONTRIBUTING.md#mobile-builds).
- **Getting started** · [Keep score for your first match](https://github.com/kinouzero/scoretrackrr/wiki/First-Match).

![X01 on a tablet](https://raw.githubusercontent.com/wiki/kinouzero/scoretrackrr/images/darts-tablet.png)

## Moving to 0.3.0

Version 0.3.0 has new native screens for iOS, iPadOS and Android. All 21 games run on the device. X01 and Cricket can connect directly to a GranBoard 3s over Bluetooth.

**Coming from the 0.2.0 beta?** The 0.3.0 app has a separate library. Keep the old app installed if you still need its scores.

## Keep scores on your devices

Sync is optional. On iPhone and iPad, use iCloud Drive with the same Apple Account. On Android, sign in with the same Google Account to use Scoretrackrr’s private space in Google Drive.

In **Settings**, [choose which library to keep](https://github.com/kinouzero/scoretrackrr/wiki/Backups#set-up-sync) and confirm the first transfer on each device. **Sending replaces the cloud copy. Retrieving replaces the local copy.** After setup, changes sync automatically while the app is open and no match is active. If both copies change, sync pauses for you to choose one. The app never merges them.

## Start playing

Scoretrackrr opens on **Games**. If a match is in progress, tap the play button beside it to continue.

1. Open **Players** to add names. Switch to **Teams** on that screen to create a team.
2. In **Games**, search for a game and tap its name. Select the participants, arrange the playing order and tap **Create match**.
3. Enter scores as you play. In turn-based games, the app highlights the next player. Use **Undo** to fix an entry or **Pause** to take a break.
4. Open **Matches** to return to the current match. To find an earlier one, tap the clock in **Games**. **Stats** shows standings and head-to-head results.

Use your own cards, dice, darts or board. Scoretrackrr keeps track of the results. [See the user guide](https://github.com/kinouzero/scoretrackrr/wiki/Home).

## Play more than one game

Open **Games → Game nights & tournaments**. A game night keeps a running total as you switch games. Choose a league, knockout, group stage with playoffs or Swiss tournament. In **Rotating pairs**, partners change after every match and players keep their own points. Scoretrackrr sets up each matchup. Tap **Standings** after a result to see who plays next.

Save a regular lineup under **Players → Friend groups**. When several games are running on one device, open **Game tables** to seat different players and switch between scorecards.

Tap the lightning bolt next to a game to reuse a lineup. During play, the app keeps unfinished entries on the same device. You can correct an earlier score in **Action history** and share a picture of the final result.

## Pick a game for your group

Open **Games → What shall we play?** and select the people at the table and your available time. Start a suggested game with that lineup, or build balanced teams from four or more players. People can join or leave a game night between matches. Share the podium when you finish.

- [Darts lab](https://github.com/kinouzero/scoretrackrr/wiki/Darts#darts-lab) lets you replay past visits against yourself, practice missed doubles and follow a timed light challenge on your GranBoard.
- [Seasons and awards](https://github.com/kinouzero/scoretrackrr/wiki/Stats#seasons-and-awards) compares results within one game and date range. Open a match to see how the lead changed.
- [Live scores](https://github.com/kinouzero/scoretrackrr/wiki/User-Guide#live-scores) can appear on a connected display or on your lock screen. On supported iPhones, you can also follow the match in the Dynamic Island. Spoken scores and confirmed voice commands are optional.

You can check dice with the camera in 421, Yams and 5000 / 10000. Pétanque has an optional distance estimate using an A4 sheet. Time's Up! can use a deck you type on the device, with taps or tilt gestures to play.

## Show scores on a second screen

Turn on **External display** in **Settings → Live scores** on iOS or **Settings → Live match** on Android. Connect a display that supports a separate picture and keep the match open on your phone or tablet. Screen mirroring can reveal everything on your device.

The scoreboard highlights the active player and adapts to the game. Follow checkout suggestions and recent visits in X01, marks in Cricket, or the countdown and remaining cards in Time's Up! Player names are visible. Photos, Skull King bids and the words on Time's Up! cards stay private. The result stays on screen until you close it.

## Games

- **Darts and outdoor games** · X01, Cricket, Mölkky and Pétanque
- **Dice** · 421, 5000 / 10000, Yams, Qwixx and That's Pretty Clever!
- **Cards** · 6 nimmt!, Belote / Coinche, Flip 7, Rummy, Skyjo, Skull King, Tarot and UNO / UNO Flip
- **Board and party games** · 7 Wonders, Dominoes, Scrabble and Time's Up!

[Compare player counts](https://github.com/kinouzero/scoretrackrr/wiki/Game-Catalog) or [read the game guides](https://github.com/kinouzero/scoretrackrr/wiki/Games).

## Help and development

- [Installation and updates](https://github.com/kinouzero/scoretrackrr/wiki/Install-and-Update) · [Sync and recovery](https://github.com/kinouzero/scoretrackrr/wiki/Backups) · [Privacy](https://github.com/kinouzero/scoretrackrr/wiki/Privacy)
- [Report an issue](https://github.com/kinouzero/scoretrackrr/issues). Use sample names and hide personal details in screenshots.
- [Contributing](CONTRIBUTING.md) · [Developer documentation](https://github.com/kinouzero/scoretrackrr/wiki/Developer-Home)

The source code and original documentation use the [MIT License](LICENSE). Game names, trademarks, dependencies and publishers' rulebooks retain their own rights.
