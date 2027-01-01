# loopr

A personal Vercel serverless function that generates a GPX loop route for a run or
walk.

Give it a target distance and a start point, or a
[Runna](https://runna.com) workout description, which it parses to work out the
total distance. Using a small config, it asks the
[Trail Router](https://trailrouter.com) API for a matching loop, picks the
candidate closest to that distance, and converts it to a GPX 1.1 track.

`GET`/`POST` `/api/route` returns JSON by default:

```json
{
  "gpx": "…",
  "filename": "…",
  "targetDistanceKm": 0,
  "route": {},
  "coordinates": [],
  "segments": [],
  "checksum": {},
  "warnings": [],
  "variant": 0
}
```

`variant` is an optional non-negative integer (a body field on `POST`, a query
param on `GET`; anything else is a `400`). Absent or `0` returns the candidate
closest to the target distance, and identical requests return identical routes.
For `variant > 0` the server seeds a PRNG from it, nudges the start Trail Router
is asked about by 40–120 m in a seeded direction, and picks one of the candidates
within ±5% of the target (the closest when none qualify). The same `variant`
repeats the same choice; a different one gives a different loop. The response
carries the applied `variant`.

`waypoints` and `heading` steer the loop (both optional; absent = an unguided
route exactly as above). `waypoints` is up to 3 `[lon, lat]` pins the route
passes through (a body array on `POST`, `lon,lat;lon,lat` on `GET`); the
shortest straight-line round trip from `start` through all of them must be at
most 1.5 × the target distance. `heading` is degrees from 0 to
360 (0 = north, clockwise) that the loop should head toward. Pins alone are
visited in a short tour order; a lone pin still gets a loop, not an
out-and-back. A heading alone makes a triangle loop pointing that way. With
both, the pins are fixed and the heading picks the side the loop bulges toward.
Trail Router only honours pins on point-to-point requests, so the server adds
anchor points and tunes them over up to 8 requests (inside a 15 s budget) until
the length is within ±7% of the target. If the pins alone force a length outside
that, the route is still returned with a `warnings` entry giving the real length.
Invalid pins or heading are a `400`. The response then carries
`guided: { waypoints, heading, requests, distanceMeters }`. `variant` moves the
anchors (bulge position and side, heading spread) without breaking pin-through
routing.

`route.estimatedMinutes` estimates the run's duration: the workout's own timing, or the route distance at `runPace` (decimal minutes per km, default 7.5, i.e. 7:30 min/km; body field or query param) for a plain `targetDistanceKm`. `runPace` is also the pace for run segments without a configured one.

`coordinates` is the chosen route as `[lon, lat, ele?]` points, so a client can
draw it without parsing the GPX. The response also carries a `previewUrl` — a short link
(`/api/preview?id=…`, backed by a KV store, 30-day expiry) to a Leaflet map of
that exact route on OpenStreetMap. `?format=gpx` returns the file directly;
`?format=html` returns the same map page rendered from a fresh route.

`POST` `/api/distance` works out a workout's distance without generating a route.
It takes `workout`, `paces` and `runPace` as `/api/route` does and returns the same
`targetDistanceKm`, `segments`, `checksum` and `warnings`. Text with no distance is
a `422` with `error` and `detail`.

`POST` `/api/paces` learns paces from completed Runna calendar events:

```json
{
  "completed": ["<completed-event notes, newest first>"],
  "upcoming": ["<planned-event notes>"],
  "paces": { "walking": 11 }
}
```

```json
{
  "learned": [{ "phrase": "tempo pace", "minPerKm": 5.5, "runs": 3 }],
  "missing": ["race pace"]
}
```

`paces` is the caller's configured table (decimal minutes per km); its phrases are
recognised in steps ahead of any extracted from the text (`3km at a tempo pace`
→ `tempo pace`, `5km easy run` → `easy run`). A step that states its own pace
(`4:25/km`) has no phrase, nor does one with only a generic word (`5km run`).
Laps pair in order with the planned steps, repeats expanded; extra laps are
ignored. A lap counts only when it is close to plan: within 5% (at least 20 m)
of a distance, or 15% of a duration plus the error from laps being rounded to
0.01 km. A run where fewer than half of the paired laps count is ignored.
`minPerKm` is total time over total distance across the phrase's `runs` most
recent runs (at most 3). `missing` lists the phrases in `upcoming` with neither a
configured nor a learned pace. Phrases are lowercase. `completed` and `upcoming`
each take up to 500 notes of up to 10,000 characters, and `paces` up to 200
phrases; anything else is a `400` with an `error`. Nothing is stored.

A native iOS app in `ios/` reads the subscribed Runna calendar, lists your
upcoming runs, and generates, views, saves and exports a route for each from
`/api/route`. It learns your paces from completed runs on the same calendar; a
pace you type is used until a run teaches one, and phrases an
upcoming run needs a pace for are listed, with a notification. It can also prepare the next route each morning and notify you.
You share the GPX to the Runna app, then attach it there (planned workout → Add
Route → Custom GPX). It also reads a route's distance from a screenshot of a Runna workout — on the
_Generate_ tab, or from the Shortcuts app via Back Tap or the Action Button. See
`docs/feat/ios-app/overview.md`.

## Development

```sh
npm install
npm test          # vitest
npm run typecheck # tsc --noEmit
```

The short `previewUrl` needs a Redis-compatible KV store — add **Upstash for
Redis** (free) from the Vercel dashboard and connect it to the project. Without
it the code falls back to a long inline preview link.

## Telemetry

The API exports OpenTelemetry traces and logs (OTLP/HTTP protobuf) to Grafana
Cloud as `service.namespace=loopr`, `service.name=api`. Each request is a server
span continuing any incoming `traceparent`, with a child client span per Trail
Router call named `GET <host>` (never the URL's path or query) and carrying
`peer.service` and `server.address`, the host; logs record route generation outcomes and timings and Upstash errors,
carrying the trace and span IDs. Every request also logs one `request completed`
record: `http.request.method`, `http.route` (the function path, never the
query), `http.response.status_code` and `duration_ms`, at `INFO`, `WARN` for 4xx
or `ERROR` for 5xx and thrown errors. Export is off unless these are set on the
Vercel project:

- `OTEL_EXPORTER_OTLP_ENDPOINT` — `https://otlp-gateway-prod-<region>.grafana.net/otlp`
- `OTEL_EXPORTER_OTLP_HEADERS` — `Authorization=Basic <base64 instanceId:token>`
- `OTEL_EXPORTER_OTLP_PROTOCOL` — `http/protobuf`

`deployment.environment` and `deployment.environment.name` come from
`VERCEL_ENV` and `service.version` from `VERCEL_GIT_COMMIT_SHA`. View traces in
Grafana's Explore → Tempo and logs in Explore → Loki
(`{service_namespace="loopr"}`; requests:
`{service_namespace="loopr", service_name="api"} |= "request completed"`).

The iOS app (`service.name=ios`) sends its logs and traces to the telemetry
relay (`https://telemetry.willsawyerrrr.dev`), which forwards them to Grafana
Cloud; it holds no credentials. Each route request is a `route.generate` span
whose client span sends `traceparent`, so the API's spans join the app's trace.
MetricKit crashes and hangs arrive as log records, usually at the next launch
(`event_name="app.crash"` or `"app.hang"`). Set `TelemetryEndpoint` in
`ios/project.yml` to an empty string to turn it off.

`grafana/` holds the dashboards and alerts, built with platform's
[`grafana-service`](https://github.com/willsawyerrrr/platform/blob/main/docs/terraform.md)
module (HCP Terraform workspace `loopr-grafana`): `api`, with production
error-ratio and p95-latency alerts, and the native `ios`. CI's `grafana` job
plans on pull requests and applies on merges to `main`; plan locally with
`~/willsawyerrrr.dev/platform/main/scripts/load-env ~/willsawyerrrr.dev/.env -- terraform -chdir=grafana plan`
and never apply outside CI.

## Attribution

Routes via Trail Router, map data © OpenStreetMap contributors, ODbL.
