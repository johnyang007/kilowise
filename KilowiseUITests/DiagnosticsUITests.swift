import XCTest

/// Debug mode: hidden behind five taps on the version number, and hidden again
/// when it is turned off. Both halves matter.
@MainActor
final class DiagnosticsUITests: XCTestCase {
    func testDebugModeUnlockInspectAndLock() {
        // Reset, so a previous run's unlocked state is not what this one sees.
        let app = launchDemo("-diagnosticsUnlocked", "NO", "-diagnosticsRecordsLiveEvents", "NO")
        openSettings(in: app)
        let version = scroll(to: "settings-version", in: app)
        XCTAssertFalse(element("settings-diagnostics", in: app).exists)

        // Resolve once so slow simulators do not re-query the accessibility tree between taps.
        let target = version.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        for _ in 0..<5 { target.tap() }
        let open = app.buttons["Open"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 5), "Five taps should say something happened")
        open.tap()

        expect("diagnostics-screen", in: app)
        expect("diagnostics-record-toggle", in: app)
        expect("diagnostics-event-count", in: app)
        scroll(to: "diagnostics-raw-status", in: app).tap()
        expect("diagnostics-entry-screen", in: app)
        goBack(in: app)

        scroll(to: "diagnostics-lock", in: app).tap()
        expect("settings-version", in: app)
        XCTAssertFalse(element("diagnostics-screen", in: app).exists)
        XCTAssertFalse(element("settings-diagnostics", in: app).exists)
    }
}
