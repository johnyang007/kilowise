# Architecture

Kilowise is a Swift 6, SwiftUI, iOS 18 application organized around user-facing features and replaceable core services.

## Layers

- `App`: composition, app lifecycle, selected server and vehicle, foreground status polling
- `Core/API`: the `VehicleDataAPI` protocol and its Kilowise Server client, authentication injection, validation, retry, cancellation
- `Core/Authentication`: Keychain protocol and Security-framework implementation
- `Core/Models`: defensive transport and domain models
- `Core/Persistence`: SwiftData records keyed by server, car, record kind, and backend ID
- `Core/Synchronization`: repository protocols, newest-page refresh, incremental history, immutable-detail cache
- `Core/Analytics`: documented calculations and trapezoidal sample integration
- `Core/Intelligence`: deterministic checks for notable changes in the synchronized history
- `Core/Activity`, `Core/Insights`: filtering, grouping and the figures behind the Activity and Insights tabs
- `Core/Notifications`: local-notification planning and isolated scheduling
- `Features`: `Shell` (tabs, vehicle switcher), `Vehicle`, `Activity`, `Insights`, `Settings`, `Onboarding`
- `SharedUI`: design tokens, components, charts, maps and summary-card sharing; see `design-system.md`

## Data lifecycle

Current status is volatile. While the app is in the foreground it follows the [binary Protobuf stream](api-compatibility.md) and uses polling when live readings are unavailable. It stops when backgrounded, never asks for a wake-up, and marks the previous reading as old after a network failure. Other vehicles on the same server refresh every five minutes; switching shows the last reading for that vehicle at once.

A successful history sync also runs the checks in `Core/Intelligence` and hands anything notable to `Core/Notifications`. Notification identifiers carry the server and vehicle, so one car's update never cancels another's. Demo mode schedules nothing.

Drive and charge summaries are fetched newest-first in pages of 30 and upserted by stable backend ID. SwiftData stores the original Protobuf replies for completed drives, charges and track segments. Local demo records use the same encoding. A full drive replaces its sampled copy. In-progress charge details are not treated as immutable. Battery-health estimates refresh after approximately one day.

All cache keys include the server UUID and car ID. Credentials are never part of a SwiftData model.

## Concurrency

Networking uses async/await and cancellation-aware retry. UI and SwiftData repositories run on the main actor. Immutable `Sendable` history samples cross into a dedicated actor for the history checks. Local-notification scheduling is isolated in a separate actor. Large route simplification runs in a detached task before MapKit overlays are built. DTOs are `Sendable`.

## Security boundaries

Authentication headers are created immediately before a request. No request or response logging includes sensitive headers or body content. TLS remains under URLSession’s standard trust evaluation. `401` maps to bad credentials while `403` remains a distinct forbidden/disabled result.

The app only reads. It makes only `GET` requests and has no code path that sends a command to a vehicle or wakes one.
