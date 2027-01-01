# CLAUDE.md

## Repo purpose

Loopr generates loop routes (GPX) for a run, walk or ride. A Vercel
TypeScript function (`/api/route`) calls Trail Router and picks the candidate
closest to the target distance; a native SwiftUI iOS 27 app drives it.
`/api/paces` learns paces from completed Runna runs; `/api/distance` works out a
workout's distance without a route.

## Layout

- `api/` — Vercel handlers (`route.ts`, `distance.ts`, `paces.ts`, `preview.ts`).
- `src/` — route generation: workout parsing (`workout.ts` is its only owner),
  Trail Router client, guided (pins/heading) tuning, variants, GPX, preview
  rendering and store; `paces.ts` (paces learned from completed runs' laps); and
  `telemetry.ts` (OpenTelemetry: wrap each handler in `withTelemetry`, which
  also logs one `request completed` record per request; log via `log`; a
  no-op unless `OTEL_EXPORTER_OTLP_ENDPOINT` is set, see `README.md`).
- `test/` — Vitest suites, one per `src/` module.
- `grafana/` — Terraform for the `api` and `ios` Grafana dashboards and alerts
  (applied by CI on merge, never locally; see `README.md#telemetry`).
- `ios/` — XcodeGen app (`project.yml`), `Loopr/` UI, `RouteKit/` shared Swift
  package with its own tests.
- `docs/feat/ios-app/overview.md` — iOS app design; `docs/brand/` — icon source.

## Commands

- `npm test`, `npm run typecheck` — API checks.
  CI, local development and production all run Node 26 (`.nvmrc`, `engines`
  `26.x`, `@types/node` `^26`), Vercel's newest supported runtime. Dependabot
  ignores Node major bumps.
- `cd ios/RouteKit && swift test` — RouteKit tests.
- `cd ios && xcodegen generate` — regenerate the uncommitted `.xcodeproj`.
- CI, local development and TestFlight all build with Xcode 27.2
  (`.xcode-version`, which sets CI's `DEVELOPER_DIR`; platform's TestFlight
  workflow pins the same version, so bump them together).
- CI (`.github/workflows/ci.yml`) runs `check`, `routekit`, `build-ios`,
  `pre-commit` and `grafana` (plan on pull requests, apply on `main`); the aggregate `CI Status` job is the only check `main`
  requires. Add new CI jobs to its `needs`. `build-ios` generates the project,
  builds the app for the simulator and runs `LooprTests`; it runs only when a
  change touches `ios/`, `.xcode-version` or `ci.yml` (`changes` decides) and
  counts as passing when skipped. `main`'s ruleset also requires a pull request
  (squash merges only) and blocks force pushes and deletion.

## Conventions

- Change to the API request/response or iOS behaviour updates `README.md` and
  `docs/feat/ios-app/overview.md` in the same PR.
- `RouteConfig` defaults in `src/config.ts` are mirrored by `PaceStore` in
  RouteKit; change both together.
- Bundle ID is `dev.willsawyerrrr.loopr`. `DEVELOPMENT_TEAM` and the
  TestFlight credentials live in the shared Apple Development 1Password
  Environment; `xcodegen` needs `DEVELOPMENT_TEAM` in its environment.
