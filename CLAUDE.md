# CLAUDE.md

Re-TCAT: a Flutter app (Android + iOS) to follow the buses of TCAT, the Troyes Champagne Métropole bus network, live.
Unofficial. The UI is in French. The data rules (service days, delays, what counts as a departure) are the
[contract](https://github.com/Eylexander/tcat-api/blob/main/contract/README.md) shared with
[tcat-api](https://github.com/Eylexander/tcat-api) (TypeScript) and
[ha-tcat](https://github.com/Eylexander/ha-tcat) (Python). To change a rule, change it there first, then copy its
`contract/` (`gtfs.zip`, `cases.json`, `live/`) over `test/contract/` and adapt the three.

## Toolchain

Flutter 3.47.7 (Dart 3.13). On the Linux PC: Flutter in `~/.bin/flutter`, Android SDK in `~/development/android-sdk`
(adb in `platform-tools`, AVD `ytdlp_api36`, x86_64). There is no Mac: iOS only builds in CI.

```sh
flutter analyze
flutter test                                       # contract_test.dart: the shared cases; feed_test.dart: the rest
node docs/contract.test.mjs                        # the same cases on the web page's rules
dart format -l 120 lib test                        # 120-col lines
flutter build apk --debug --target-platform android-x64     # emulator
flutter build apk --release --target-platform android-arm64 # → build/app/outputs/flutter-apk/app-release.apk
```

## Releasing (same scheme as LLLearner and Audio Cutter)

- Package / bundle id `com.eylexander.retcat`, distributed through the user's F-Droid repo (`../fdroid`, GitHub
  `Eylexander/fdroid`), listing in `../fdroid/metadata/com.eylexander.retcat/{fr-FR,en-US}/`.
- Push a `v*` tag. `.github/workflows/release.yml` runs the shared `Eylexander/fdroid/.github/workflows/flutter-apk.yml`
  (analyze, test, arm64 APK, GitHub release; versionCode = run number, so keep the file's name) and an `ios` job on
  macOS that builds the app unsigned (`--no-codesign`), checks the widget extension is embedded, and attaches
  `re-tcat-vX-unsigned.ipa` for sideloading.
- Release key: `.secrets/release.p12` + `.secrets/password.txt` (git-ignored), or `RELEASE_KEYSTORE` /
  `RELEASE_KEYSTORE_PASS` in CI (secrets `RELEASE_KEYSTORE_BASE64` / `RELEASE_KEYSTORE_PASS`). SHA-256 `db171ead…`,
  shared with LLLearner and Audio Cutter. `.secrets/` is git-ignored, so a fresh clone has none: copy it over from
  another PC, never take another project's `.secrets` on faith (check `fingerprint.txt`), and never regenerate or
  lose it. Phones refuse an update signed with another key. Debug builds are
  `com.eylexander.retcat.debug` ("Re-TCAT (dev)").
- `android/app/proguard-rules.pro` keeps what shared_preferences_android 2.5.0 looks up through JNI: without it, R8
  renames it and release builds hang on the splash screen (debug builds are fine). Check a release build after
  upgrading plugins that use Pigeon JNI / jnigen.
- The launcher icon is an adaptive vector only (`res/drawable/ic_launcher_*.xml`), hence `minSdk = 26`.
  `tool/icon.svg` has the same paths and the commands for the iOS and F-Droid PNGs.
- geolocator bundles the Play services location client (`NonFreeDep` in the listing). It is never called:
  `locate()` forces Android's `LocationManager`.

`.github/workflows/tests.yml` runs all of that on pull requests, on `main` and every Monday, then again with tcat-api's
current contract.

## Data

- **Timetable**: TCAT's GTFS (`gtfsUrl`, transport.data.gouv.fr, ODbL). Each file is valid a few weeks only, so the
  app downloads it (2.5 MB) instead of bundling it: at first launch, then when it changes (checked every 6 hours,
  `Store.checkTimetable`). `gtfsUrl` never changes and answers HEAD with the file's own headers (200, no `Location`:
  only GET redirects to the dated file), so the version is its ETag; the app also re-downloads when the loaded
  timetable has no service day left (`Gtfs.expired`), or every stop shows "aucun bus dans les 4 prochaines heures". `importGtfs` (in an isolate) writes `gtfs.db` aside, then renames it over.
  - Agency `MASQUE` (internal routes) is dropped. Stops are grouped into **stations** by `parent_station` (both sides
    of the street); a trip's last stop (and `pickup_type = 1`) has `last = 1`: nobody boards there.
  - Service days start at "noon minus 12 h" (`Gtfs.base`), times can exceed 24 h, so departures look at yesterday,
    today and tomorrow. All of it, and every time shown, is Troyes' time (`paris`), whatever the device's time zone.
  - CSV: UTF-8 with BOM, else Windows-1252 (TCAT's export used to be); quotes are handled (`parseCsvLine`).
  - An empty timetable is never swapped in (`importGtfs` throws).
- **Realtime**: three GTFS-RT feeds (`lib/realtime.dart`), polled every 15 s while the app is in the foreground
  (`Store.refresh`, alerts every 2 min). The data.gouv.fr links redirect to `http://94.143.218.42:13486/…`: plain HTTP
  on an IP, hence `usesCleartextTraffic` (Android) and `NSAllowsArbitraryLoads` (iOS). The redirect is resolved once
  per run. `Msg` is a small protobuf wire reader (no protobuf dependency); field numbers are from gtfs-realtime.proto.
  - Vehicle positions: `current_stop_sequence` is always 0 in TCAT's feed, so the bus's place on its trip comes from
    `stop_id` + `current_status`.
  - Trip updates have no `start_date`: an update only applies to the run of the trip within ±3 h, and for 5 minutes
    (`TripUpdate.appliesTo`). `TripUpdate.delayAt`: own time or delay (departure, else arrival), else the closest
    earlier stop's delay, else the trip's; `gone` when canceled, skipped (TCAT marks detoured stops), or when the
    update only lists later stops (passed).
  - Before a trip starts, its update gives many stops the feed's timestamp: a time shared by several stops of an
    update is ignored (`_placeholders`), or departures read "à l'arrêt, -14 min".
  - Live updates sometimes list extra stops with `stop_sequence = 0` (detours): they match no GTFS stop and are ignored.

## Architecture

- **State**: one global `store` (`ChangeNotifier`, `lib/store.dart`). `Shell` (`main.dart`) rebuilds the tabs in a
  `ListenableBuilder`; the tab widgets there must **not be const**, or they never redraw (that bug happened). Pushed
  pages (`StopPage`, `LinePage`, `FollowPage`) listen to `store` themselves. Favorites and the widget's stop are in
  SharedPreferences.
- **Map** (`lib/map.dart`): `LiveMap` (flutter_map, OSM tiles, inverted in dark mode; CARTO now needs an API key).
  Buses glide between positions (1.5 s animation per update); with `follow`, the camera tracks the animated
  position, kept above the bottom sheet (`padding`). A drag stops following. Stations show from zoom 15.
  - Tabs: Carte (all buses, line filter chips), Arrêts (search, favorites with next buses, nearby), Lignes (running
    lines first, then all, then on-demand). `FollowPage` = map + the trip's stops timeline with live times.
- **Widgets** (`lib/widget.dart`, format in its doc comment): "Prochains bus" (list), "Prochain bus" (next bus, 2×1)
  and "Prochain bus · 2 arrêts". Each widget asks for its stops when added: a stop, optionally one line and one
  direction (`direction_id`, else terminus: `Gtfs.dirKey`), stored as a pick `station|route|dir`. At every poll the
  app writes each pick in use's next 8 departures to `dep_<pick>`; native widgets only draw it. Kinds / provider
  classes: `widgetNames`. A stop chosen in the app (old `widgetStation` pref) is migrated to the Android widgets.
  - Android: providers in `DeparturesWidget.kt` (RemoteViews, rows added per available height); `config_<id>` holds a
    widget's picks. `WidgetConfigActivity` (`android:configure`, reconfigurable) runs the app's Dart, which shows
    `lib/setup.dart` for the configure intent; a widget without picks opens it when tapped. The app schedules a
    redraw at each departure (`scheduleWidgetUpdates`, `HomeWidgetScheduledUpdateReceiver`) so buses that left drop
    off; a redraw of data older than 10 min or missing, or the refresh button, runs `widgetCallback` in a background
    Dart isolate (fetches the trip updates, recomputes from `gtfs.db`). Use `qualifiedAndroidName` (debug builds
    have another package).
  - iOS: `ios/DeparturesWidget/` (WidgetKit extension, one `WidgetBundle`, deployment target 17 for
    `AppIntentConfiguration`; the app stays at 15). Settings pick from `picks`, which the app writes; the app can't
    read the settings, so the widget notes its picks in `seen` and the app serves them from its next poll. App Group
    `group.com.eylexander.retcat`, timeline entry at each departure, no live refresh while the app is closed. Never
    compiled locally: check it with "Run workflow" (CI). The extension target was added to `Runner.xcodeproj` with
    the `xcodeproj` gem; it uses `DeparturesWidget/Widget.xcconfig` (Flutter's version numbers without CocoaPods
    settings) and its embed phase must stay before "Thin Binary".
  - App Group: re-signing tools rename it (xtool: `group.XTL-<id>.…`), so the app (`iosAppGroup`) and the widget read
    the real one from their `embedded.mobileprovision`. CI ad-hoc signs the `.ipa` with the entitlements because
    xtool takes them from the existing signature. xtool strips App Groups on free Apple IDs (`isFree: false` in its
    source): there the app works but the widget stays empty; a paid account is needed for the widget.
- **iPhone from Linux**: the `.ipa` comes from CI (Flutter can't build iOS without macOS), then
  `~/.local/bin/xtool install re-tcat-vX-unsigned.ipa` signs it with the user's Apple ID and installs it over USB
  (needs `usbmuxd` and a one-time `xtool auth login`).
  - Tapping a widget opens `retcat://stop?station=…` (`&homeWidget` on iOS, for home_widget), handled in `_ShellState`.
- **Web** (`docs/index.html`): stops and departures in the browser, without a phone — one static
  file (Leaflet inlined CSS, no server, no build step), map + stop search + departures. Timetable only: browsers refuse
  TCAT's live feeds (plain HTTP, no cross-origin permission), and the page has no server to fetch them. For live buses in
  a browser, see Eylexander/tcat-web. Its `script id="tcat"`
  block is the app's data rules (GTFS-RT reader, timetable, `departures`, `delayAt`) in JavaScript: keep it in
  agreement with `lib/`. `node docs/selftest.mjs` runs that block against the live feeds (delay rules, then a real
  load). It reads the data.gouv.fr `r/` links, the only ones that allow cross-origin reads. Hosted with GitHub Pages
  (branch `main`, folder `/docs`); `python -m http.server --directory docs` to try it (a `file://` page cannot fetch).

- **Theme** (`lib/theme.dart`): Material 3 seeded by the wallpaper (`dynamic_color` 1.x: 2.x targets the separate
  `material_ui` package and its types don't match `flutter/material.dart`), else `seed`. Line colors come from GTFS.
