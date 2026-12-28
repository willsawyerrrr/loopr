# iOS app

A native SwiftUI iOS 27 app that generates, views, saves and exports routes by
calling `POST /api/route`. It reads the subscribed Runna calendar itself, so
upcoming runs turn into routes. It is a personal app built for a free Apple
developer team: no App Groups, iCloud/CloudKit or app extensions.

## Layout

```
ios/
  project.yml            XcodeGen spec for the app (the .xcodeproj is generated, not committed)
  Loopr/                 SwiftUI app target (Assets.xcassets holds the app icon)
  RouteKit/              Swift package: API client, models, GPX, SwiftData store
docs/brand/loopr-icon.svg  Source of the app icon (rendered to 1024 px in the asset catalog)
```

- **`RouteKit`** holds everything the UI and the App Intents share:
  - `RouteService` — `generate(_:)` posts either a manual target distance or a
    Runna workout (`workout`, `title`, `date`, `paces`), plus the start
    `[lon, lat]` and the hills/green preferences. `RouteRequest.regenerated()`
    adds a random `variant` (1–1,000,000) so the server returns a different loop
    than the last one; first generations send none.
  - `RouteShape` — the start (with an optional name), the pins (at most 3) and
    rough heading (degrees clockwise from north, normalised to `[0, 360)`;
    `CompassPoint` maps `N`…`NW` to and from degrees) that steer a loop. Shapes
    saved without a start decode without one. `applied(to:)` sets the
    request's `waypoints` and `heading`, both omitted when empty;
    `unreachablePins(from:targetKm:)` flags pins beyond the distance the server
    accepts.
  - `StartPlace` / `DefaultStartStore` — a chosen start (point and optional
    name) and the _Default start_ from Settings, kept in `UserDefaults`.
  - `RunPlan` / `CalendarEvent` / `PlannedRun` — the pure calendar logic, with no
    EventKit import: picks all-day runs in `[start of today, +8 days)`
    earliest first, selects the completed runs' notes, builds the workout request from an event, chooses the
    calendar (`Runna`, case-insensitive contains, unless one is chosen) and
    computes the next 06:00.
  - `PaceTable` / `PaceStore` — the run pace and the pace table (phrase to
    min/km) in `UserDefaults`: typed paces, seeded with the defaults from
    `src/config.ts`, learned paces with their run counts, and pinned phrases. The
    effective table every route request sends is the typed paces overridden by the learned
    ones, except for pinned phrases.
  - `PaceFormatStyle` — shows and reads a pace as `M:SS`. Stored paces and API
    fields are decimal minutes per km.
  - `PaceSync` — sends completed and upcoming runs' notes to `POST /api/paces`
    and saves the paces learned and the phrases still missing one; see _Learned
    paces_ and _Pending paces_.
  - `RouteResponse` — decodes `gpx`, `filename`, `route`, `warnings`,
    `previewUrl`, `coordinates`, `segments` and `checksum`. `resolvedPoints()`
    uses `coordinates` when the API returns them and otherwise parses the
    points out of `gpx`.
  - `OCRLayout` / `WorkoutText` / `WorkoutOutline` / `ScreenshotRoutePipeline` —
    the screenshot logic (see below), pure and free of Vision.
  - `SavedRoute` — the SwiftData model (metadata, estimated minutes, coordinates, server warnings,
    the shape used, where it started from and, for calendar runs, the event key); `SavedRoute.makeContainer()` opens
    the on-device store.
  - `GPXWriter` / `GPXParser` / `GPXFile` — GPX 1.1 output matching the server
    and a `Transferable` that shares a `.gpx` file.
  - `RouteDistance` — converts a `Measurement<UnitLength>` to km and enforces
    the 1–50 km range.
  - `StartResolver` / `LastStartStore` — picks the start for a request: the
    route's own chosen start, else the default start, else a fresh location fix
    if one arrives within 8 s, else the last device location, else a clear
    error. A chosen or default start never asks for the location.
    `LastStartStore` holds the last device location only: a chosen or default
    start never overwrites it, a real fix always does.
  - `RouteFormat` — the shared distance / name / subtitle strings.
- **`Loopr`** is the UI: a _Runs_ tab (upcoming Runna runs, and a _From
  screenshot_ button), a _Generate_ tab
  (distance, hills, green, shape, map, save, share GPX; the route starts at the chosen or default start, else the current location) and
  a _Saved_ tab (list, detail map, swipe to delete, share GPX). The _Shape route_
  sheet (`ShapeSheet`) is shared by the _Generate_ tab and the run detail. The EventKit
  adapter (`RunCalendar`), route generation for a run (`RunPreparation`) and the
  background refresh (`MorningRefresh`) live here, as does the calendar side of
  learning paces (`PaceLearning`), as do the Vision and
  Foundation Models code for screenshots (`ScreenshotOCR`, `WorkoutRewriter`). Generating again on the
  _Generate_ tab, _Regenerate_ on a run and the snippet's **Regenerate** all send
  a fresh `variant`.

## Runs tab

Lists the runs on the Runna calendar from the start of today through the next 8
days: all-day events whose title starts with 🏃, earliest first. Runna's other
workouts, such as strength (🏋️) and stretching (🧎‍♂️), are left out here, in the
morning refresh and in pending paces. Each row shows the title and date;
once a route exists it also shows the distance and a checkmark.

- **Calendar access:** the app asks for full calendar access
  (`requestFullAccessToEvents()`) from a button on the tab. If access is denied
  the tab says so and offers a button that opens the system Settings.
- **Calendar:** the calendar whose title contains `Runna` (case-insensitive). If
  there is none, the tab prompts you to choose one under _Settings → Calendar_;
  the choice is kept and takes precedence.
- **Tapping a run** opens its detail. With no saved route it shows the run's
  title, date and workout notes, the _Hills_ and _Green_ sliders (the same values as
  the _Generate_ tab and Settings), the _Shape route_ row and a **Generate route**
  button; nothing is generated until the button is tapped. Generating sends the
  workout text (the event's Notes) with the title, the date (`yyyy-MM-dd`), the
  start point, the shape, the hills/green preferences and the pace table. The
  start is the shape's chosen start, else the default start, else the current
  location, else the last start point used. Once a route
  exists the map, where it started from, stats (distance, estimated time, climb — kept with the saved route), warnings (verbatim), _Share GPX_
  and _Regenerate_ are shown. A run with no Notes reports that it has no workout.
- **Saving:** a generated route is saved automatically, once per event (keyed by
  event identifier plus date), and appears in _Saved_ too. _Regenerate_ sends a
  fresh `variant` and updates that same saved route with a different loop.

## Shape sheet

A **Shape route** row on the _Generate_ tab and on a run's detail opens a sheet
with a map centred on the start. The row shows the current shape (`Custom start ·
2 pins · NE`, or `Off`).

- **Start:** a _Start and finish_ row above the pins shows where the loop starts
  and ends: _Current location_ unless a start is chosen or a default start is
  set. Search for a place or address in the sheet's search field (suggestions
  come from `MKLocalSearchCompleter`) and pick one, or tap _Set start_ and tap
  the map. The start marker (the runner) is draggable once chosen, and a dropped
  start is named after what is there when that can be looked up. _Reset_ returns
  to the default start, or the current location. The map recentres on the start.
  Choosing a start needs no location access; the device location is only asked
  for while no start is chosen and there is no default start.

- **Pins:** tap the map to drop up to 3 numbered pins, drag one to move it, and
  remove it from its context menu or the minus button beneath the map. The loop
  passes through the pins in a sensible order.
- **Heading:** _Any_, `N`, `NE`, `E`, `SE`, `S`, `SW`, `W` or `NW` picks the direction
  the loop should head toward. With pins, it chooses which side the loop bulges
  and the visiting order.
- **Clear** removes the pins and the heading; **Done** keeps them.
- The shape is sent as `waypoints` and `heading` with every request from that
  screen, including regenerations; its start is sent as the request's `start`.
  The result map numbers the pins and marks the start.
- On a run, the shape defaults to the one the saved route was generated with and
  is saved with the route, so _Regenerate_ keeps it. A run with no route
  can be shaped before it is first generated. Morning refresh reuses the saved
  shape, or none.
- Siri and Shortcuts requests are not shaped and use the default start, if any.
- The _From screenshot_ screen has no shape either: it uses the default start.

Limits:

- Pins whose shortest straight-line round trip from the start is longer than
  1.5 × the target distance can't be part of a loop of that length, however close
  each is on its own. The trip starts from the chosen start (else the default
  start, else the device location). The pins turn orange and the server rejects
  the request; move them closer together or raise the distance.
- When the pins force a length well off the target, the route is still returned
  and the server adds a warning giving its real length.
- Trail Router isn't guaranteed to follow pins exactly: a route passes near each
  pin, on the nearest routable path, and may not be a clean loop.

## Settings

A gear on the _Runs_ tab opens:

- **Calendar** — pick which calendar holds the runs (default: automatic).
- **Default start** — an optional place (search, or tap the map) that routes
  start and finish at when they have no start of their own; _Clear_ removes it.
  It is stored as a name and coordinate. When set it is the start for the
  morning refresh, Siri and Shortcuts, the screenshot flow and any generation
  without a per-route start; a shape's own start overrides it. When unset,
  routes start from the current location as usual.
- **Route preferences** — the hills and green sliders, the same values the
  _Generate_ tab and Siri use.
- **Paces** — an editable table of Runna pace phrase to min/km, seeded with the
  server defaults and sent as `paces` with each workout. A learned pace shows how many
  runs it comes from; editing it pins your value, and _Use learned pace_ returns
  it to automatic. Paces are shown and typed as
  `M:SS` (`5:30`); a field left on anything else reverts, and leaving a pace unchanged
  keeps its unrounded value. Deleting a phrase forgets its typed and learned paces, and a
  completed run that uses it teaches it again. When the server warns
  that a pace isn't configured, enter it on the _Runs_ tab or add the phrase here, then regenerate. _Run pace_
  (default 7:30 min/km) is sent as `runPace` with every request: it paces run
  segments without a configured phrase and estimates a plain-distance run's time.
- **Prepare routes each morning** — off by default; see below.

## Learned paces

Completed runs are timed events on the Runna calendar whose notes list
`♻️ Laps:`. The app sends the notes of the latest 30 from the last 180 days,
newest first, with the listed upcoming runs' notes and the typed paces to
`POST /api/paces`, which does all the parsing, and saves the paces it returns.

- A typed pace is an estimate used until a run teaches one. The learned pace then
  takes over and follows later runs. Editing a learned pace pins it.
- A phrase the server returns no pace for keeps the one learned earlier.
- It runs when the _Runs_ tab refreshes and before the morning refresh generates
  a route, and is skipped while the notes, typed paces and pins match the last
  success.
- A failure is only logged; routes use the paces already saved. The request times
  out after 5 s, and the morning refresh gives the route request what is left of
  its 28 s.
- Notes over the server's 10,000-character limit are left out.

## Pending paces

A phrase an upcoming run uses with no typed or learned pace is pending. The
_Runs_ tab lists pending phrases above the runs, each with a field to enter a
pace as `M:SS`, and a run's detail lists the ones its workout uses. Loopr can also learn the
pace from the run itself. A phrase clears once a pace is entered or learned, or
no upcoming run needs it.

- The phrases come from the last successful sync. `walking` and
  `conversational pace` are never pending, as `/api/route` has defaults for them.
- A step with only a generic word (`5km run`) has no phrase to list. Its route
  still warns, and the prompt under the warning opens Settings, where _Run pace_
  applies.
- The morning refresh notifies about each newly pending phrase once, even when the
  route already exists; tapping the notification opens the _Runs_ tab. A phrase that
  is resolved and goes missing again is notified about again.

## Morning refresh

With _Prepare routes each morning_ on, the app schedules a background app
refresh (`BGAppRefreshTask`, `dev.willsawyerrrr.loopr.refresh`) for the next
06:00 local. When it runs, it generates the route for today's run (or the next
one) if it doesn't have one, after notifying about pending paces, saves it, and posts a notification "Route ready:
`<title>` · `<distance>`". Tapping it opens the route in _Saved_ with the share
sheet showing, ready to pick Runna. Turning the setting on asks for notification
permission. The request is submitted each time the app moves to the background
(the scene's handler must be registered first, so it is never submitted while
launching), and each run reschedules the next.

iOS decides when background refreshes happen and may run them late or not at
all, notably if the app is rarely opened or Low Power Mode is on. It starts at
the default start when one is set. Otherwise, without a location fix in the
background it uses the last device location, so open the app where you run from. A run's _Generate route_ button always generates a missing route.

## Siri and Shortcuts

The intents live in the app target (`Loopr/Intents/`) and run in the app's
own process, so they share the SwiftData store with the UI. No entitlements
beyond the location usage string are needed.

| Intent                            | What it does                                                                                                                                                                                              |
| --------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `CreateRouteOfDistanceIntent`     | Backs the phrases that say the distance aloud. Takes a whole-kilometre `DistanceEntity` (1–50 km) and otherwise behaves like `CreateRouteIntent`.                                                         |
| `CreateRouteIntent`               | Takes a distance, generates a loop from the default start (or the current location, or the last start point), and returns a map snippet with **Save** and **Regenerate** buttons. Runs in the background. |
| `CreateRouteFromScreenshotIntent` | Takes a screenshot of a Runna workout, reads its distance and returns the same map snippet. Not a Siri phrase; see _Route from a screenshot_.                                                             |
| `OpenRouteIntent`                 | Opens a saved route in the app.                                                                                                                                                                           |

Say the distance in the phrase — _"Create a 10 km route in Loopr"_,
_"Make me a 10 km route with Loopr"_ or _"Plan a 10 km run in
Loopr"_ (1–50 whole kilometres; "a" or "an", so _"Create an 8 km route…"_
works too). Siri phrases can only embed an `AppEntity` /
`AppEnum`, not a `Measurement`, so the spoken distance is a `DistanceEntity`.
Leave the distance out — _"Create a route in Loopr"_, _"Make me a route
with Loopr"_, _"Generate a run route with Loopr"_ or _"Plan a run
in Loopr"_ — and Siri asks _"How far do you want to run?"_, accepting any
length in km or miles (also the parameter when the action is used in a
Shortcut). _"Open `<route>` in Loopr"_ opens a saved route.

- **Snippet:** the map is a `MKMapSnapshotter` image with the route drawn on it
  (a live `Map` renders blank in a snippet). **Save** stores the route without
  opening the app; **Regenerate** produces a different loop for the same distance (a fresh `variant` each tap).
  Generated routes are held in memory until saved, so a route that has sat
  unsaved after the app process exits must be re-requested.
- **Start point:** the default start from _Settings_ when set, otherwise the
  current location when a fix arrives in time, otherwise the last device
  location (recorded whenever the app or an intent gets a fix). With none of
  these, the intent asks you to open the app once and allow location, or set a
  default start. The spoken line names the start ("… route from Home.") unless
  it was the current location, and the snippet does the same; **Regenerate**
  keeps the start.
- **Preferences:** hills and green use the values set on the _Generate_ tab
  (or in _Settings_).
- **Time budget:** the API call times out after 25 s to stay inside the
  ~30 s background limit.
- **Saved routes** are `AppEntity` / `IndexedEntity` values, indexed in
  Spotlight when saved and removed when deleted, and matched by name for
  Siri.

## Route from a screenshot

A screenshot of the Runna workout screen turns into a route the same way a
calendar run does: the recognised text is sent to `POST /api/route` as
`workout`, and the server's parser works out the distance.

**Getting the image.** iOS has no API to capture another app's screen, and
Siri's on-screen awareness only exposes an app's own content, so Siri can't read
Runna. "The current Runna screen" therefore means a screenshot:

- **In the app:** on the _Runs_ tab, _From screenshot_ opens a sheet with a
  `PhotosPicker` limited to screenshots (newest first, no Photos permission
  needed) and a paste button for an image on the clipboard. The sheet shows the
  recognised text in an editor; correct it and _Make route from this text_ to
  regenerate. The result is the same as everywhere else: map, stats, warnings,
  _Save route_ and _Share GPX_.
- **From Shortcuts, Back Tap or the Action Button:** `CreateRouteFromScreenshotIntent`
  takes an image (`IntentFile`) and runs in the background. Build a one-action
  shortcut, _Take Screenshot_ followed by _Create Route from Screenshot_, then
  bind it under _Settings → Accessibility → Touch → Back Tap_, or to the Action
  Button. With Runna's workout screen showing, a double tap makes the route and
  shows the usual map snippet with **Save** and **Regenerate**. It is not an App
  Shortcut phrase: Siri can't supply the image, so it appears only in the
  Shortcuts app. Its optional _Distance_ parameter is used instead of the
  workout when given, and is what the shortcut asks for when the workout can't
  be confirmed.
- There is no Share Extension. Sharing a screenshot into Loopr would need an
  App Group to hand the image to the app, which a free Apple team doesn't get.

**Reading the screen.** `ScreenshotOCR` runs Vision's `RecognizeTextRequest`
(accurate level, English) and turns each observation into an `OCRFragment` with
its position. `OCRLayout` orders them top to bottom and joins fragments that
share a row, first dropping the step numbers in the left gutter and the `WALK` /
`RUN` badges at the right of each step. `WorkoutText.read` then produces the
Notes-style text:

- only the steps between the `Description` heading and the `Start Workout`
  button are kept; the title, status bar, briefing card, quick actions, coach
  card and any completed-activity card sit outside them;
- section headers separate blocks with a blank line; a `Repeat xN` header
  (also `Repeat ×N`, `Repeat Nx`, a leading icon glyph) becomes `N reps of:` and
  each row until the next header becomes a bullet, as in the calendar Notes;
- common OCR confusions are fixed (`O`/`o` as `0` and `I`/`l` as `1` in
  quantities, `2,5km`, `60S`, `60 secs`, `4:25 /km`), the info glyph after
  `pace` is dropped and wrapped lines are joined.

The `Type • Nkm` line under the title is not sent. That figure counts only the
running, so the server's checksum, which compares it with the whole workout,
would flag a correct parse. It is checked separately instead (below).

**Checks and fallbacks.** `ScreenshotRoutePipeline` accepts the response only
when:

1. `checksum.ok` is true, and
2. when the screen states a running distance, the parsed running steps
   (`segments` with `activity == "run"`) agree with it to within 0.3 km or 10 %.

If either fails, or the server can't derive a distance (422), and the on-device
model is available (`SystemLanguageModel.default.availability == .available`),
Foundation Models rewrites the recognised lines into structured steps
(`@Generable`: blocks of `repeats` and `steps`, rendered to Notes-style text by
`WorkoutOutline`) and the request is retried once. If that doesn't pass either,
or the model is unavailable, or there isn't time left in an intent's budget, the
problems are shown verbatim, the recognised text stays editable, and a manual
distance (prefilled with the best guess) generates a loop from the existing
manual request. In the intent this is the _Distance_ parameter's prompt. A route
with a wrong distance is never returned silently.

A workout with no stated running distance (a time-based walk/run) has nothing to
check against, so its route is returned with a note that the distance comes from
the steps at the pace settings. A rewritten workout is noted too. Edited text is
sent as written, without a rewrite.

**Limits.**

- The intent shares the ~30 s background budget: location and recognition
  overlap and the requests together get 20 s, so the rewrite retry is skipped
  when less than 8 s remains.
- The recognition fixtures are Vision's output (macOS) for real screenshots of a
  distance-based continuous run and a distance-based walk/run with a repeat,
  plus the structure of a time-based walk/run. Other layouts (long workouts that
  scroll, other step types, light mode, a different Runna version) are
  unverified, and the steps must be fully visible in the screenshot. A simulator
  test also reads a rendered workout image through the app's Vision helper.
- The rewrite fallback and the intent's background timing were not run on a
  device.

## Telemetry

`Loopr/Telemetry/` is a verbatim copy of the platform Swift template
([`templates/swift`](https://github.com/willsawyerrrr/platform/tree/main/templates/swift));
change it there. `LooprApp.init` bootstraps it as `service.namespace=loopr`,
`service.name=ios`, exporting OpenTelemetry logs and traces to the telemetry
relay, flushed when the app enters the background and after a morning
refresh. Every `RouteService` the app builds comes from `RouteService.traced`
(`RouteTelemetry`): each `POST /api/route` runs in a `route.generate` span with
a client span carrying `traceparent`, and logs its outcome with the kind
(distance or workout), requested, target and generated distances, pin and
heading use, status and duration, never coordinates or places. Failures in
the UI, the morning refresh and the route store are logged through `Log`.
MetricKit crash, hang, CPU, disk-write and slow-launch diagnostics are
reported as log records (`event.name` `app.crash`, `app.hang`, …) with
unsymbolicated stack traces, usually at the next launch.
View them in Grafana's Explore → Loki (`{service_namespace="loopr",
service_name="ios"}`) and Tempo.

## Run it

```sh
brew install xcodegen
cd ios
xcodegen generate
open Loopr.xcodeproj
```

`xcodegen` reads the signing team from `DEVELOPMENT_TEAM` in its environment. Then pick your device (or a simulator) and run. Calendar runs
need a device (or simulator) with the Runna calendar subscribed. On a device with a
free team the install expires after 7 days; re-run from Xcode to renew it.

### Install without Xcode

The shared `deploy-to-device` and `install-deploy-agent` scripts in
[`willsawyerrrr/platform`](https://github.com/willsawyerrrr/platform/blob/main/docs/ios-device-deploy.md)
pull `main`, build with `xcodebuild` and install on the paired iPhone, skipping
unless `main` has new commits or the last install is older than 5 days. From
the platform `main` worktree, run:

```sh
scripts/install-deploy-agent --name loopr --repo <loopr main worktree> --scheme Loopr
```

The agent runs `xcodegen`, so it needs `DEVELOPMENT_TEAM` in its environment.

This installs a launchd agent that runs it hourly and at login, keeping a free
team's 7-day install fresh. Logs: `~/Library/Logs/loopr-deploy.log`.

### TestFlight

`.github/workflows/deploy-ios.yml` calls the platform repo's
[`ios-testflight`](https://github.com/willsawyerrrr/platform/blob/main/docs/ios-testflight.md)
workflow on every push to `main` that touches `ios/`, uploading a build to
TestFlight (build number = run number); `ITSAppUsesNonExemptEncryption` is `false` in `Info.plist`, so builds skip the export compliance question). It needs the
`OP_SERVICE_ACCOUNT_TOKEN` repository secret (a 1Password service account
scoped to the Environments), the `OP_ENVIRONMENT_IDS` repository variable
(the Apple Development and Loopr Environment IDs, shared first), the Apple
Development Environment containing `DEVELOPMENT_TEAM`, `ASC_KEY_ID`,
`ASC_ISSUER_ID` and `ASC_KEY_P8`, and a Loopr app record in App Store Connect
(`dev.willsawyerrrr.loopr`).

In the simulator, set a location first (_Features → Location_, or
`xcrun simctl location booted set <lat>,<lon>`).

## Tests

```sh
cd ios/RouteKit
swift test
```

Covers response decoding (with and without `coordinates`), GPX writing and
parsing, request encoding (manual and workout), route shapes (pin cap, heading
normalisation, compass points, request fields, reach check, the start and
decoding shapes saved without one, persistence on saved routes), server error
handling, the SwiftData store, distance conversion, start-point resolution
(chosen, default and device starts and the last-used store), the default start
store, the display
strings, run selection and request building from calendar events, calendar
choice, the morning schedule time, completed-run selection, pace formatting and parsing, the pace table's
learn, pin and edit rules, the pace sync, and which pending paces are listed and notified about.

Also covers the screenshot pipeline: OCR fixtures of real Runna screens
(fragments with positions and plain lines) to the expected Notes-style text,
OCR confusions, wrapped lines, repeat variants, and the pipeline's accept,
rewrite and manual-distance decisions with a mocked transport.
`test/screenshot-workout.test.ts` feeds the same expected texts to the server's
parser. The image-to-text step is checked by `ScreenshotOCRTests` in the app
target, which renders a workout screen and runs it through Vision (it compiles
`ScreenshotOCR.swift` into the test bundle rather than launching the app, and
Vision is slow in the simulator, about a minute):

```sh
cd ios && xcodegen generate
xcodebuild test -project Loopr.xcodeproj -scheme Loopr \
  -destination 'platform=iOS Simulator,name=iPhone 17'
```

CI's `build-ios` job runs the same build and tests on every change to `ios/`.

The EventKit adapter is a thin wrapper over that logic and is not unit-tested.
Voice invocation, background location inside an intent, calendar access and
background refresh only behave like production on a device; check them there
after installing.

## Importing into Runna

Sharing a route produces a `.gpx` file. Pick **Runna** in the share sheet, then
**Import**: the route joins Runna's Custom GPX library. If Runna isn't in the app
row, it's under **More**, where **Edit** adds it to the favourites. Then attach the
route: planned workout → **Add Route** → **Custom GPX** → pick it → **Select**.

Runna names the route after the file, so a calendar run's file name starts with
its date (`2026-12-28-easy-run-1km.gpx`). Runna's library shows no way to delete a
route, and _Remove route_ on a workout only detaches it.

The imported route draws on Apple Watch in the Run app for a structured
workout (warm-up, distance intervals, timed walk, cool-down), including during
the interval blocks.
