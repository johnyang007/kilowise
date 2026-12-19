# Kilowise Server v2

The canonical schema is [kilowise.proto](https://github.com/johnyang007/kilowise-server/blob/main/proto/kilowise.proto).
Regenerate both bindings with the [server instructions](https://github.com/johnyang007/kilowise-server/blob/main/docs/api-design.md).
The iOS project pins SwiftProtobuf 1.32.0 and checks in `Kilowise/Core/API/kilowise.pb.swift`.

The app uses GET with path and query parameters. All business endpoints use
`/v2` and `application/protobuf`. Each ordinary success returns a `Reply` with
one typed body. HTTP failures may include a `ProblemBody`. Health checks retain
JSON. There is no v1 fallback or migration for old detail and track payloads.

Each batch item is a serialized single-drive reply. The client stores original
bytes for ended sessions, including the sampling mode. Timestamps use signed
Unix microseconds. Missing optional readings stay nil. A track segment contains
interleaved latitude and longitude values.

The stream uses a four-byte big-endian byte count followed by a `Frame`.
Zero indicates a heartbeat. Lengths over 1 MiB cause a reconnect. The first
frame is a full snapshot. Each delta replaces present nested sections and
inherits absent ones. Every frame carries authoritative metadata and top-level
state fields. After a sequence gap, the client reconnects for a new snapshot.

## Historical TeslaMateApi mapping

**The app no longer speaks TeslaMateApi.** Its client was removed in 1.6.0 once
Kilowise Server covered every endpoint it had; keeping two clients meant two
code paths for one job and every fix made twice. See `docs/architecture.md` for
the current shape.

This document is kept because the DTOs still mirror the field names below.
`BackendModels.swift` maps the backend's own response shapes onto them, so this is
the reference for why `odometerDetails`, `batteryDetails` and their siblings are
named and nested the way they are.

The original model review was performed against TeslaMateApi `main` commit
`3e158df077165237130072c82d07878ab448f4f8` on August 19, 2026.

Former read endpoints included the following.

- `GET /api/ping`
- `GET /api/v1/cars` and `/cars/{id}`
- `GET /api/v1/cars/{id}/status`
- `GET /api/v1/cars/{id}/battery-health`
- `GET /api/v1/cars/{id}/drives` and `/drives/{driveId}`
- `GET /api/v1/cars/{id}/charges`, `/charges/current`, and `/charges/{chargeId}`
- `GET /api/v1/cars/{id}/updates`
- `GET /api/v1/globalsettings`

List pagination is one-indexed. Kilowise sends `page` and `show=30`, plus supported date and location filters. Drive distance filters are part of the API contract and can be added to the filter UI without changing transport architecture.

The decoder uses one global `.convertFromSnakeCase` strategy and a reusable `Envelope<T>`. Optional transport fields tolerate `null`, absence, and unknown future keys. Date parsing accepts RFC 3339 offsets and ISO 8601 with or without fractional seconds, but rejects years before 1900 and the known invalid scheduled-charging sentinel.

Every request sends an explicit `Kilowise/<version>` User-Agent because some protected deployments reject unidentified clients at the reverse-proxy edge. A successful `/charges/current` response containing a top-level `error` instead of `data` is treated as no active charging session rather than as incompatible JSON.

TeslaMateApi versions and database completeness differ. Upstream response structs sometimes expose non-optional primitives for data that may be absent in practice; Kilowise deliberately models display-only values as optional and never substitutes zero for missing values.

TeslaMateApi command, wake-up, and logging-control endpoints are not represented in the app.
