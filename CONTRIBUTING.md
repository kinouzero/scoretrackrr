# Contributing

Read the [architecture](https://github.com/kinouzero/scoretrackrr/wiki/Developer-Architecture), [game contracts](https://github.com/kinouzero/scoretrackrr/wiki/Developer-Scoring-Engine) and [data compatibility](https://github.com/kinouzero/scoretrackrr/wiki/Backups) before changing behavior. Keep public documentation current when a user flow, configuration or contract changes.

## Toolchain

Use Node 26.13.0 from `.node-version` and pnpm 12.21.0 from `package.json`. Install pnpm separately if it is not available, then run:

```sh
git submodule update --init --recursive
pnpm install --frozen-lockfile
pnpm dev
```

For real offline behavior, use `pnpm build && pnpm preview`. The dev server does not provide production caching. The explicit development-only `/__dev/demo` route creates repeatable synthetic examples in that browser/origin; normal navigation never seeds data. Never use someone’s real browser storage for automated tests.

## Mobile builds

Capacitor packages the static SvelteKit build from `dist/mobile` for phones and tablets. Run `pnpm mobile:sync` after changing the web app or plugins to update both projects. The app uses local IndexedDB, native file sharing and Bluetooth LE. Web installation prompts, service worker registration and PWA updates are disabled. Keep the application ID and local origin stable across upgrades.

- **iOS and iPadOS 16+** — Use full Xcode on macOS. Run `pnpm mobile:ios` for an unsigned device archive check. Set `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` if only Command Line Tools are selected. Run `pnpm exec cap open ios` after syncing for simulator development.
- **Android** — Set `JAVA_HOME` to JDK 21 and `ANDROID_HOME` to an Android SDK with platform 37 and build tools 37. Run `pnpm mobile:android` for a test APK at `android/app/build/outputs/apk/debug/app-debug.apk`.
- **App Store Connect** — The release pipeline checks an unsigned archive, publishes the GitHub release and containers, then signs and uploads the iOS build and submits it to App Review. Update both languages in `ios/AppStore/whats-new.json` for each new version. See the [iOS distribution checklist](ios/AppStore/README.md).

### Mobile storage

The native startup hook opens the existing database before rendering routes. Primary writes use IndexedDB transactions with strict durability where supported. The app batches a secondary copy in its private Library directory and attempts a flush on backgrounding. The copy reuses the validated JSON backup format, adds local device identity, language and saved preferences, and rebuilds projections when restored. Unsaved drafts remain in WebView storage. A failed copy leaves the primary database usable and displays a warning. The same 20 MiB JSON export limit applies to the automatic copy. A damaged recovery file blocks initialization on an empty database to avoid overwriting the only copy.

For a release, check a clean install and an in-place update with saved profiles, teams and matches. Verify an offline relaunch, JSON import and export, Bluetooth scoring and reconnection. Test recovery from missing WebView storage only on a disposable simulator with synthetic data.

## Quality checks

```sh
pnpm check
pnpm lint
pnpm test
python3 -B -m unittest discover -s tests -p granboard_relay_test.py
pnpm build
pnpm exec playwright install chromium webkit
pnpm test:e2e --workers=2
pnpm audit
```

`check` verifies documentation links, ICU parity, generated-validator parity, Svelte/TypeScript and service-worker types. `lint` runs ESLint and Prettier. Tests exercise pure scoring, fake IndexedDB transactions/migrations and the production static build in Chromium/WebKit. Python 3 serves browser fixtures and runs the optional Linux GranBoard relay. Do not rebuild while browser tests are running.

GitHub Actions keeps browser traces for failed attempts and retries in the `browser-failure-diagnostics` artifact for seven days, including when a retry makes the job pass.

After changing trusted engine schemas, run `pnpm generate:engine`. Do not hand-edit generated validators or accept external runtime schemas/code. Keep focused tests for invalid input, state transitions, stale/concurrent commands, replay, compatibility and quota rollback. Do not add cosmetic tests that only lock exact markup/styles.

## Design and localization

- Keep game rules/reducers pure; ESLint rejects storage/framework/browser imports in the domain.
- Let repositories own IndexedDB writes and atomic transactions. Never write totals directly from UI controls.
- Preserve existing immutable definitions, old snapshots and backup readers when adding new rules.
- Reuse shared spacing/tokens, button/select patterns and the typed rounded-outline icon family.
- Keep controls keyboard-accessible with visible names/focus and44px touch targets.
- Add user-visible text to both ICU catalogs; see [translations](https://github.com/kinouzero/scoretrackrr/wiki/Developer-Translations).
- Keep PWA detection separate from explicit activation; preserve running-game, transfer and other-window interlocks.

## Documentation screenshots

Edit the scoreboard and trophy badge in `static/icons/icon.svg`, then run `pnpm generate:icons` with Playwright Chromium. The generator uses the named SVG elements to produce the opaque Apple and inset Android artwork, the monochrome Safari mask, the PNG exports and the multi-size ICO. Keep the element IDs and the 128 × 128 viewBox intact. The smallest favicons use simplified score rows. Review the 16px favicon and the masked launcher icon before committing the generated files.

```sh
pnpm build
pnpm docs:screenshots
```

You need Playwright Chromium, Python 3 and free ports 4178 and 4179. Run the capture separately from browser tests, which also use port 4178.

The script walks through a first Pétanque match in an empty browser, then uses a synthetic backup for the other examples. It captures the production build locally, including a new Yams grid and an update staged with two compiled service workers. It leaves personal browser data and the deployed site untouched.

Review the screenshots listed in `docs/images/manifest.json`, including the favorites filter, paused match, player statistics and Settings. These files stay outside the PWA. Follow [wiki maintenance](https://github.com/kinouzero/scoretrackrr/wiki/Developer-Wiki-Maintenance) to publish them with the guide.

## Delivery scope

The current app uses one device for everyone. Deferred peer transport/UI/diagnostics and old agent prompts are archived separately; historical peer data validators remain for backup integrity. Do not revive retired authoring/import/CSV/archive controls as a refactor side effect.

No hosted-CI, deployment or physical-phone result should be claimed from local browser emulation. Preserve unrelated changes and real data; do not publish, force-push or perform destructive cleanup without authorization.

Release maintainers should follow [version-tag publication](https://github.com/kinouzero/scoretrackrr/wiki/Developer-Releases). The release workflow reuses quality checks and rejects tags outside remote `master` or inconsistent with the package version. Validate workflow edits with `actionlint .github/workflows/ci.yml`; the unit suite covers the Git eligibility gate without creating real releases.

## Benchmarks and gameplay fixtures

Run `pnpm bench` for optional preview/storage benchmarks and `pnpm bench:storage` for native Chromium IndexedDB measurements. See [performance](https://github.com/kinouzero/scoretrackrr/wiki/Developer-Performance) for the reference workloads, limitations and test-fixture policy. Benchmarks stay outside the correctness suite and have no timing thresholds in CI. Preserve unit-file isolation and dedicated UI journeys when streamlining repeated gameplay prerequisites.

Original contributions use the repository's [MIT License](https://github.com/kinouzero/scoretrackrr/blob/master/LICENSE). Third-party dependencies, game names and external rulebooks retain their own rights.

## Documentation source

`docs/` is a Git submodule pointing to the public GitHub wiki. It has its own history and remote. Follow [wiki maintenance](https://github.com/kinouzero/scoretrackrr/wiki/Developer-Wiki-Maintenance) when changing it, and initialize submodules before running documentation checks. The application user manual lives in the wiki; developer and release references are grouped in the separate Developer section of the same wiki.

## Source coverage

Run `pnpm coverage` after installing Playwright Chromium and WebKit. It runs unit coverage, a coverage build, both browser suites and a combined source report with enforced minimums. See [coverage maintenance](https://github.com/kinouzero/scoretrackrr/wiki/Developer-Coverage) for report paths and scope.
