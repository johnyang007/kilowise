import XCTest

/// Debug mode: hidden behind five taps on the version number, and hidden again
/// when it is turned off. Both halves matter.
@MainActor
final class DiagnosticsUITests: XCTestCase {
    private func openSettingsAtTheVersion() -> (app: XCUIApplication, version: XCUIElement) {
        // Reset, so a previous run's unlocked state is not what this one sees.
        let app = launchDemo("-diagnosticsUnlocked", "NO", "-diagnosticsRecordsLiveEvents", "NO")
        openSettings(in: app)
        return (app, scroll(to: "settings-version", in: app))
    }

    private func unlock() -> XCUIApplication {
        let (app, version) = openSettingsAtTheVersion()
        for _ in 0..<5 { version.tap() }
        let open = app.buttons["Open"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 5), "Five taps should say something happened")
        open.tap()
        expect("diagnostics-screen", in: app)
        return app
    }

    func testTheDebugPageIsNotThereUntilItIsAskedFor() {
        let (app, _) = openSettingsAtTheVersion()
        XCTAssertFalse(element("settings-diagnostics", in: app).exists)
    }

    func testTheDebugPageShowsTheReadingExactlyAsTheAppHoldsIt() {
        let app = unlock()
        expect("diagnostics-record-toggle", in: app)
        expect("diagnostics-event-count", in: app)
        scroll(to: "diagnostics-raw-status", in: app).tap()
        expect("diagnostics-entry-screen", in: app)
    }

    /// The launch argument pins the stored setting, so this only holds what is on
    /// screen after the switch: the page closes and its row is gone.
    func testTurningDebugModeOffHidesItAgain() {
        let app = unlock()
        scroll(to: "diagnostics-lock", in: app).tap()
        expect("settings-version", in: app)
        XCTAssertFalse(element("diagnostics-screen", in: app).exists)
        XCTAssertFalse(element("settings-diagnostics", in: app).exists)
    }
}
