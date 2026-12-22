import XCTest

/// The Vehicle page while the car is moving, and the full-screen view behind it.
@MainActor
final class LiveDrivingUITests: XCTestCase {
    private func openLiveMap(_ app: XCUIApplication) {
        expect("hero-live-map", in: app).tap()
        expect("live-map-screen", in: app, "The map leads to the map")
    }

    func testTheCardShowsSpeedPowerAndTheRoute() {
        let app = launchDemo("-ui-demo-driving")
        for identifier in ["driving-hero-card", "vehicle-speed", "vehicle-power", "vehicle-shift-state", "live-drive-totals"] {
            expect(identifier, in: app)
        }
        XCTAssertEqual(expect("self-driving-badge", in: app).label, "Full Self-Driving engaged")
        // Exercise the actual tap, including the transition to the full map.
        openLiveMap(app)
        expect("live-map-close", in: app).tap()
        expect("driving-hero-card", in: app)
    }

    func testAMovingCarStillSaysWhatIsWrong() {
        let app = launchDemo("-ui-demo-driving", "-ui-demo-attention")
        expect("now-notice-car", in: app)
        expect("now-notice-tyres", in: app)
        expect("vehicle-speed", in: app)
    }

    func testTheFullScreenMapCarriesTheLiveFigures() {
        let app = launchDemo("-ui-demo-driving")
        openLiveMap(app)
        expect("live-map-readout", in: app)
        expect("live-map-follow", in: app)
        for metric in ["speed", "power", "battery", "range", "distance", "energy", "consumption", "outside", "elevation", "heading"] {
            expect("live-metric-\(metric)", in: app, timeout: 3)
        }
        expect("live-map-close", in: app).tap()
        expect("vehicle-now-screen", in: app)
    }

    func testTheInstrumentsHaveTheChartsThatAreOnByDefault() {
        let app = launchDemo("-ui-demo-driving")
        openLiveMap(app)
        app.segmentedControls.buttons["Instruments"].tap()
        expect("live-instruments", in: app)
        expect("vehicle-speed", in: app)
        scroll(to: "live-chart-speed", in: app)
        scroll(to: "live-chart-power", in: app)
    }

    /// The reported bug: the map flashed several times a minute for the whole of a
    /// drive, because one reading without a position swapped the card for a layout
    /// that had no map in it. `-ui-demo-gappy-readings` drops the position from a
    /// third of the readings.
    func testTheMapSurvivesReadingsThatArriveWithoutAPosition() {
        let app = launchDemo("-ui-demo-driving", "-ui-demo-driving-live", "-ui-demo-gappy-readings")
        let map = expect("hero-live-map", in: app)
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            XCTAssertTrue(map.exists, "The map left the screen, which is the flash")
        }
    }

    /// The generated drive stands at a light for eighteen seconds, about half a
    /// minute in.
    func testStandingAtALightSaysSoAndSaysWhere() {
        let app = launchDemo("-ui-demo-driving", "-ui-demo-driving-live")
        let map = expect("hero-live-map", in: app)
        var said = ""
        XCTAssertTrue(waitUntil(90) {
            said = map.value as? String ?? ""
            return said.hasPrefix("Stopped")
        }, "Last said: \(said)")
        XCTAssertTrue(said.contains("·"), "A stopped car has room to say where it is standing. Said: \(said)")
    }

    /// The generated drive reports both, so a badge stuck on would fail too.
    func testTheSelfDrivingBadgeFollowsWhatTheServerReports() {
        let app = launchDemo("-ui-demo-driving", "-ui-demo-driving-live")
        let badge = expect("self-driving-badge", in: app)
        var seen = Set<String>()
        _ = waitUntil(120) {
            if badge.exists { seen.insert(badge.label) }
            return seen.count > 1
        }
        XCTAssertEqual(seen, ["Full Self-Driving engaged", "Driving manually"])
    }
}
