# Scoretrackrr

**Keep score, pass the phone, enjoy the game.**

Scoretrackrr keeps score for tabletop and outdoor games on one shared phone or tablet. Save players and teams, pause a game, pick it up later and play offline. No account is required.

**iPhone and iPad** · [Join the Scoretrackrr beta on TestFlight](https://testflight.apple.com/join/fxhfFbtt). If the beta is full or closed, you can still [use the web app](https://github.com/kinouzero/scoretrackrr/wiki/Install-and-Update).

![Scoretrackrr home screen](https://raw.githubusercontent.com/wiki/kinouzero/scoretrackrr/images/home-desktop.png)

## iPhone and iPad

You can [add the website to your Home Screen](https://github.com/kinouzero/scoretrackrr/wiki/Install-and-Update). The native app includes the games and can connect directly to a GranBoard over Bluetooth.

The website and the app have separate storage. To move your games, open **Settings** on the website, export a JSON backup, and save it in Files. Open **Settings** in the app and import that file.

To [sync an iPhone and iPad](https://github.com/kinouzero/scoretrackrr/wiki/Install-and-Update#sync-an-iphone-and-ipad), use the same Apple Account with iCloud Drive enabled. In each app, turn on **Settings → iCloud → Use iCloud Drive**. Save your score and pause the match. Tap **Send to iCloud** on the device with the games you want, then **Retrieve from iCloud** on the other. Check the date and counts before confirming each step. Each transfer replaces the entire destination library.

After that first transfer on each device, sync runs automatically while the app is open. Pause or finish your match and let it sync before switching screens. If you edit both copies separately, sync pauses so you can choose which library to keep. Scores never merge.

The mobile app keeps a private recovery copy on the device. It checks for missing local data before loading the game list and restores a valid copy if the database is empty. This also works offline. If you see a recovery warning, export your data and check available space. Always save a JSON backup outside the app before deleting it or changing devices. See the [privacy policy](static/privacy.html).

## Install the website

First host Scoretrackrr at an HTTPS address your phone can reach. Download and extract the Compose bundle from the [latest GitHub release](https://github.com/kinouzero/scoretrackrr/releases/latest). In the extracted directory, run:

```sh
docker compose pull
docker compose up -d --no-build
```

The Compose bundle pulls the corresponding web image from GitHub Container Registry. Open **http://127.0.0.1:8090** on the host computer, then configure your HTTPS reverse proxy to forward to that address. The local HTTP endpoint alone is not sufficient for installing the PWA on another device.

See [website installation](https://github.com/kinouzero/scoretrackrr/wiki/Hosting) for HTTPS setup, ports, updates and a static-hosting alternative. Once the HTTPS site is reachable, follow [phone installation](https://github.com/kinouzero/scoretrackrr/wiki/Install-and-Update).

## Start playing

1. Open Scoretrackrr. If you use the website, connect to the internet for the first visit.
2. On the web, you can add Scoretrackrr to your Home Screen.
3. Open **Players** to add people. To create a team, choose the **Teams** tab on the same page.
4. Open **Games** and tap the play button on a card. Choose the settings and participants, drag the names into playing order, then tap **Create match** and **Start match**.
5. In turn-based games, confirm a score to move to the next player. **Matches** takes you back to the current game. Tap **Pause** to see your match list.
6. After a match, open [Stats](https://github.com/kinouzero/scoretrackrr/wiki/Stats). Tap a player or team to see their win rate, recent results and head-to-head record.

Use your own dice, cards, darts or outdoor equipment. Scoretrackrr records the results. [Follow a first match with pictures](https://github.com/kinouzero/scoretrackrr/wiki/First-Match).

## Supported games

421 · 5000 / 10000 · 6 qui prend! · Cricket · Flip 7 · Mölkky · Pétanque · Skull King · Time's Up! · X01 · Yams

Skyjo · Belote / Coinche · Tarot · Rummy · UNO / UNO Flip · Scrabble · 7 Wonders · Qwixx · Très Futé ! · Dominoes

Each game has its own score-entry screen and a rules section. Compare player counts in the [game catalog](https://github.com/kinouzero/scoretrackrr/wiki/Game-Catalog).

In X01 and Cricket, tap **GranBoard** to connect a GranBoard 3s. The board starts scoring as soon as it connects. The native iPhone and iPad app and Chrome on Android support direct Bluetooth. For an iPhone or iPad browser, use the [optional Linux relay](https://github.com/kinouzero/scoretrackrr/wiki/Hosting#optional-granboard-relay-for-iphone).

## Your games, on your device

Once the app has downloaded, scoring and saved matches work offline. You can correct an entry, pause or cancel a match, review earlier results and take a rematch. Language and appearance follow your device by default, with French and English available.

Save a JSON backup in **Settings** before clearing browser data or changing the website address. The website and Android app store data locally. On iPhone and iPad, you can also [sync your library through iCloud](https://github.com/kinouzero/scoretrackrr/wiki/Install-and-Update#sync-an-iphone-and-ipad).

## Help

- [User manual and menu guide](https://github.com/kinouzero/scoretrackrr/wiki/Home#find-your-way-around).
- [Install on a phone](https://github.com/kinouzero/scoretrackrr/wiki/Install-and-Update).
- [Players, teams and matches](https://github.com/kinouzero/scoretrackrr/wiki/User-Guide).
- [Standings, win rates and head-to-head results](https://github.com/kinouzero/scoretrackrr/wiki/Stats).
- [Game-by-game instructions](https://github.com/kinouzero/scoretrackrr/wiki/Games).
- [Save and restore a backup](https://github.com/kinouzero/scoretrackrr/wiki/Backups).
- [Privacy](https://github.com/kinouzero/scoretrackrr/wiki/Privacy).

For a problem or suggestion, open a [GitHub issue](https://github.com/kinouzero/scoretrackrr/issues) with the steps to reproduce it. Avoid sharing a personal backup publicly.

## Contribute or host the app

To host the site, follow [website installation](https://github.com/kinouzero/scoretrackrr/wiki/Hosting). Developers can use [Contributing](https://github.com/kinouzero/scoretrackrr/blob/master/CONTRIBUTING.md) and the separate [maintainer documentation](https://github.com/kinouzero/scoretrackrr/wiki/Developer-Home). The user manual does not require programming knowledge.

Scoretrackrr's source code and original documentation use the [MIT License](https://github.com/kinouzero/scoretrackrr/blob/master/LICENSE). Game names, trademarks, dependencies and publishers' rulebooks retain their own rights.
