# Testing

## Deterministic tests

Tests use sanitized fixtures. WireFixtures converts readable inputs into binary Protobuf before they reach the injected HTTP transport. Stream tests exercise a loopback server with length-prefixed binary frames. No external server is required.

GitHub Actions runs everything when started by hand (**Actions → Tests → Run workflow**, `.github/workflows/test.yml`); nothing runs on push or pull request:

1. the checked-in Xcode project matches `project.yml`, regenerated with a pinned XcodeGen;
2. every string is translated (`python3 scripts/check-localizations.py`);
3. unit tests;
4. UI tests on an iPhone simulator;
5. `WideLayoutUITests` on an iPad simulator.

A change is complete when all five pass. With Xcode installed, the same suites run locally:

```sh
xcodegen generate
xcodebuild -project Kilowise.xcodeproj \
  -scheme Kilowise \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' \
  test
```

The two targets can also be run independently while diagnosing failures:

```sh
xcodebuild -project Kilowise.xcodeproj \
  -scheme Kilowise \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' \
  -only-testing:KilowiseTests \
  test

xcodebuild -project Kilowise.xcodeproj \
  -scheme Kilowise \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' \
  -only-testing:KilowiseUITests \
  test
```

The suite covers envelope and snake-case decoding, null/missing/unknown fields, dates and sentinels, mixed units, authentication headers, HTTP error mapping, pagination, cancellation, Keychain abstraction replacement, cached last-known vehicle status, generated demo seeding and relaunch persistence, route simplification, activity filters and totals, insight figures, charging forecasts, history checks, notifications kept apart by vehicle, the 1.x cleanup, colour contrast, string tables, and secret redaction.

## Optional live integration

Live integration must be explicitly enabled outside version control. The helper prompts for the Bearer token without echoing it, injects it into an ephemeral test-run configuration, runs only the live contract tests, and removes the credential configuration immediately afterward:

```sh
./scripts/run-live-tests.sh 'https://protected.example.invalid' 'platform=iOS Simulator,name=iPhone 17 Pro'
```

The Xcode destination is optional when the default simulator exists. No default test performs network requests. Keep real domains and tokens out of fixtures, schemes, `.xcconfig` files, result bundles, screenshots, and CI logs.

## Launch arguments

UI tests start the app in network-free modes. None contains a backend URL, credential, private vehicle name or real location.

| Argument | What it does |
| --- | --- |
| `-ui-demo` | Generated sample data, car parked |
| `-ui-demo-offline` | The same car, asleep and reporting nothing |
| `-ui-demo-charging` | Plugged in to a fast charger, tapering |
| `-ui-demo-charging-slow` | Plugged in to a wall box |
| `-ui-demo-driving` | One frozen instant of a journey |
| `-ui-demo-driving-live` | Advances that journey at the rate a car publishes: an acceleration, a red light at about 26 s, and Full Self-Driving from about 58 s, repeating every two minutes |
| `-ui-demo-gappy-readings` | A third of those readings arrive with no position |
| `-ui-demo-two-cars` | A second vehicle on the same server |
| `-ui-activity`, `-ui-insights` | Open on that tab |
| `-ui-onboarding`, `-ui-preparing` | The first-run screens |
| `-appLanguage <code>` | Start in that language |
| `-app-appearance dark` | Start in that appearance |
| `-vehicle-switcher-style tabs` | Start with the horizontal bar switcher (`sheet` is the default) |

`-ui-demo-driving-live` is the only way to see a screen bound to a stream without a moving car. `-ui-demo-gappy-readings` reproduces a fault where a reading with no position removed the map from the card, so it flashed for the whole drive; `LiveDrivingUITests` holds the map on screen through it.

## Screenshots

The README pictures come from demo mode through `ScreenshotCaptureTests`, which is skipped unless an output directory is set:

```sh
TEST_RUNNER_KILOWISE_SCREENSHOT_DIR=/tmp/shots xcodebuild test \
  -project Kilowise.xcodeproj -scheme Kilowise \
  -only-testing:KilowiseUITests/ScreenshotCaptureTests \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max'
```

Without Xcode, run the **Screenshots** workflow on GitHub Actions and download its artifact.
