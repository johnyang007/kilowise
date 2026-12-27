import XCTest

/// The Vehicle page while the car is moving, and the full-screen view behind it.
@MainActor
final class LiveDrivingUITests: XCTestCase {
    func testDrivingCardFullScreenMapAndInstruments() {
        let app = launchDemo("-ui-demo-driving")
        for identifier in ["driving-hero-card", "vehicle-speed", "vehicle-power", "vehicle-shift-state", "live-drive-totals"] {
            expect(identifier, in: app)
        }
        XCTAssertEqual(expect("self-driving-badge", in: app).label, "Full Self-Driving engaged")

        let map = expect("hero-live-map", in: app)
        XCTAssertLessThanOrEqual(expect("vehicle-power", in: app).frame.maxY, map.frame.minY)
        XCTAssertLessThanOrEqual(map.frame.maxY, expect("live-drive-totals", in: app).frame.minY)
        map.tap()
        expect("live-map-screen", in: app, "The map leads to the map")
        expect("live-map-readout", in: app)
        expect("live-map-follow", in: app)
        for metric in ["speed", "power", "battery", "range", "distance", "energy", "consumption", "outside", "elevation", "heading"] {
            expect("live-metric-\(metric)", in: app, timeout: 3)
        }

        app.segmentedControls.buttons["Instruments"].tap()
        expect("live-instruments", in: app)
        expect("vehicle-speed", in: app)
        scroll(to: "tyre-card", in: app)
        scroll(to: "live-chart-speed", in: app)
        scroll(to: "live-chart-power", in: app)

        expect("live-map-close", in: app).tap()
        expect("driving-hero-card", in: app)
    }

    func testTyrePressuresAreShownWhileDriving() {
        let app = launchDemo("-ui-demo-driving")
        expect("driving-hero-card", in: app)
        let card = scrollClear(to: "tyre-card", in: app)
        XCTAssertTrue(card.label.contains("Front left"), card.label)
        XCTAssertTrue(card.label.contains("Rear right"), card.label)
        card.tap()
        expect("tyre-pressure-screen", in: app)
    }

    func testAMovingCarStillSaysWhatIsWrong() {
        let app = launchDemo("-ui-demo-driving", "-ui-demo-attention")
        expect("now-notice-car", in: app)
        expect("now-notice-tyres", in: app)
        expect("vehicle-speed", in: app)
    }
}
