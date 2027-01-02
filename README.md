# Scoretrackrr

Keep score for **32 games** and practice darts on an iPhone, iPad, Android phone or tablet. Save players and teams, play offline and pick up a match where you left off. You can play without a Scoretrackrr account.

- **iPhone and iPad** · [Download on the App Store in France](https://apps.apple.com/fr/app/scoretrackrr/id6853679433) or [try the beta with TestFlight](https://github.com/kinouzero/scoretrackrr/wiki/Install-and-Update#try-the-beta-on-iphone-or-ipad) when enrollment is open.
- **Android** · [Join the Google Play closed test in France](ANDROID-BETA.md) or [install a signed APK from GitHub](https://github.com/kinouzero/scoretrackrr/wiki/Install-and-Update#android-phones-and-tablets) when available. You can also [build a test APK](CONTRIBUTING.md#mobile-builds).
- **Getting started** · [Keep score for your first match](https://github.com/kinouzero/scoretrackrr/wiki/First-Match).

![X01 on a tablet](https://raw.githubusercontent.com/wiki/kinouzero/scoretrackrr/images/darts-tablet.png)

## Moving to 0.3.0

Version 0.3.0 has new native screens for iOS, iPadOS and Android. All 32 games run on the device. X01, Cricket and Darts practice can connect directly to a GranBoard 3s over Bluetooth.

**Coming from the 0.2.0 beta?** The 0.3.0 app has a separate library. Keep the old app installed if you still need its scores.

## Keep scores on your devices

Sync is optional. On iPhone and iPad, use iCloud Drive with the same Apple Account. On Android, sign in with the same Google Account to use Scoretrackrr’s private space in Google Drive.

Both services sync your game collection, saved setups, playing order, match goals and preferences such as colors and sounds. Your primary profile, device permissions, imported audio, pack assignments, effects volume and silent mode stay on each device. The two services keep separate libraries.

In **Settings → iCloud** or **Settings → Google Drive**, [choose which library to keep](https://github.com/kinouzero/scoretrackrr/wiki/Backups#set-up-sync) and confirm the first transfer on each device. **Sending replaces the cloud copy. Retrieving replaces the local copy.** After setup, changes sync automatically while the app is open and no match is active. If both copies change, sync pauses for you to choose one. The app never merges them.

## Start playing

Scoretrackrr opens on **Games**. Your last game appears first, followed by the other games in alphabetical order. If a match is in progress, tap the play button beside it to continue.

1. Open **Players** to add names. Use **Teams** to share a score or **Groups** to save a regular lineup.
2. In **Games**, search for a game and tap its name. Check **Match settings**, select the participants and arrange the playing order. Tap **Create match** at the bottom.
3. Enter scores as you play. In turn-based games, the app highlights the next player. Tap **Undo** right after saving, or **Correct score** later. Use **Pause** to take a break.
4. Open **Matches** to return to the current match. To find an earlier one, tap the clock in **Games**. Expand **Match series** to find a rematch.

Press and hold the app icon to resume a match, open favorites or start darts practice. You can also [save named setups, pick who is here and replay a game night](https://github.com/kinouzero/scoretrackrr/wiki/User-Guide). Try outdoor mode for larger scores in Pétanque and Mölkky, or suspense mode for a gradual reveal at the end of a card game.

Use your own cards, dice, darts or board. Scoretrackrr keeps track of the results. [See the user guide](https://github.com/kinouzero/scoretrackrr/wiki/Home).

## Follow your own results

In **Players**, edit your profile and turn on **Primary profile**. The app selects you for new individual games on this device. Open **Stats → General** for your results, daily challenge, 30-day goal and [year in review](https://github.com/kinouzero/scoretrackrr/wiki/Stats#my-progress-and-daily-challenges). Use **Head-to-head** to compare opponents. In **Progress**, choose 3, 6 or 12 months and tap a bar for that month’s results.

Use the search field in **Games** to find a player, game or match. Clear the search to bring back the shortcuts. In **Players → Groups**, search by group or member name. Long lists of games or players include a search field. In **Matches**, use **Reset filters** to clear both the search and the match status. For left-handed score controls, open **Settings → General** on iOS or **Settings → Language** on Android.

## Play more than one game

Open **Games → Events** (called **Game nights & tournaments** on larger screens). In a game night, pass the phone around to vote for the next game. The standings carry over between games. Choose a weekly championship for a regular group, or try a league, knockout, group stage with playoffs or Swiss tournament. In **Rotating pairs**, partners change after every match and players keep their own points. Scoretrackrr sets up each matchup. Tap **Standings** after a result to see who plays next.

Save a lineup under **Players → Groups** and tap its name during match setup. When several games are running on one device, open **Tables** or **Game tables** to seat different players and switch between scorecards.

Check the lineup and settings beside the lightning bolt, then tap it to play again. Tap **Rematch** after a result to keep a running tally of wins and draws. During play, the app keeps unfinished entries on the same device. You can correct an earlier score in **Action history** and share a picture of the final result.

## Pick a game for your group

Open **Games → Ideas** (also called **What shall we play?**) and select the people at the table and your available time. Start a suggested game with that lineup, or build balanced teams from four or more players. People can join or leave a game night between matches. Share the podium when you finish.

- Open **Games → [Darts practice](https://github.com/kinouzero/scoretrackrr/wiki/Darts)** for Around the Clock, Shanghai, Killer, Halve-It and Baseball. See your practice history, play an adaptive opponent or try a timed light challenge with a GranBoard. Open **Stats → General → Darts** for X01 and Cricket averages, finishes and hit maps.
- [Seasons and awards](https://github.com/kinouzero/scoretrackrr/wiki/Stats#seasons-and-awards) shows separate Elo standings for players and teams. Pick a game and date range to see ranks and points gained or lost in the last match. Expand a row to see up to five recent changes, oldest first. Open a match to see how the lead changed.
- [Live scores](https://github.com/kinouzero/scoretrackrr/wiki/User-Guide#live-scores) can appear on a connected display or on your lock screen. On supported iPhones, you can also follow the match in the Dynamic Island. You can enter scores by voice and confirm them before saving.

You can check dice with the camera in 421, Yams and 5000 / 10000. Pétanque has an optional distance estimate using an A4 sheet. Time's Up! can use a deck you type on the device, with taps or tilt gestures to play.

## Choose sounds for each game

Open **Settings → Audio → Sound packs by game**. Select a game, then choose **Classic** for traditional sound effects, **Fun** for crowd reactions or **Arcade** for electronic effects. Preview an event before playing. Game sounds play without spoken announcements.

For a personal pack, pick an event and select one to three audio files, or [import a ZIP with a manifest](AUDIO_CREDITS.md#make-a-personal-pack). Only import sounds you have permission to use. Imported files stay on this device. Use **Effects volume** to adjust playback. **Silent mode** mutes all game audio, including timer alerts.

## Show scores on a second screen

Turn on **External display** in **Settings → Live scores** on iOS or **Settings → Live match** on Android. Connect a display that supports a separate picture and keep the match open on your phone or tablet. Screen mirroring can reveal everything on your device.

The scoreboard highlights the active player and adapts to the game. Follow checkout suggestions and recent visits in X01, marks in Cricket, or the countdown and remaining cards in Time's Up! Player names are visible. Photos, Skull King bids and the words on Time's Up! cards stay private. The result stays on screen until you close it.

**Darts practice** opens in the game screen. Start a challenge to show its target, scores and any countdown on the second display. Close practice to clear the display. Reopen it to continue where you left off. Timed challenges keep counting down while you are away.

## Games

- **Darts and outdoor games** · X01, Cricket, Mölkky and Pétanque
- **Dice** · 421, 5000 / 10000, Yams, Qwixx and That's Pretty Clever!
- **Cards** · 6 nimmt!, Belote / Coinche, CABO, Flip 7, Poker, Punto, Rummy, Skyjo, Skull King, Tarot, Trio and UNO / UNO Flip
- **Board and party games** · 7 Wonders, Azul, Carcassonne, Dominoes, Scrabble, Splendor, Ticket to Ride and Time's Up!
- **Billiards** · American pool, English pool and Snooker

[Compare player counts](https://github.com/kinouzero/scoretrackrr/wiki/Game-Catalog) or [read the game guides](https://github.com/kinouzero/scoretrackrr/wiki/Games).

## Help and development

- [Installation and updates](https://github.com/kinouzero/scoretrackrr/wiki/Install-and-Update) · [Sync and recovery](https://github.com/kinouzero/scoretrackrr/wiki/Backups) · [Privacy](https://github.com/kinouzero/scoretrackrr/wiki/Privacy)
- [Report an issue](https://github.com/kinouzero/scoretrackrr/issues). Use sample names and hide personal details in screenshots.
- [Contributing](CONTRIBUTING.md) · [Developer documentation](https://github.com/kinouzero/scoretrackrr/wiki/Developer-Home)

The source code and original documentation use the [MIT License](LICENSE). Game names, trademarks, dependencies and publishers' rulebooks retain their own rights.

The **Crowd** sound style plays 36 short clips offline. The [audio credits](AUDIO_CREDITS.md) list their sources and licensing information. The first miss reaction is available under CC0.
