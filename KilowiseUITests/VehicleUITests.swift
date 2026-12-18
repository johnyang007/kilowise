import XCTest

/// The Vehicle page of a parked car, and the pages one tap from it.
@MainActor
final class VehicleUITests: XCTestCase {
    func testAParkedCarSaysHowItIsAndWhereItIs() {
        let app = launchDemo()
        for identifier in ["vehicle-battery", "vehicle-range", "vehicle-state-pill", "vehicle-chip-lock", "vehicle-chip-sentry", "vehicle-chip-climate"] {
            expect(identifier, in: app)
        }
        let location = expect("vehicle-location-strip", in: app)
        XCTAssertEqual(location.value as? String, "1350 El Camino Real, Mountain View")
        XCTAssertFalse(element("charging-hero-card", in: app).exists)
        XCTAssertFalse(element("driving-hero-card", in: app).exists)
    }

    func testTheLocationOpensAMapWithDirections() {
        let app = launchDemo()
        expect("vehicle-location-strip", in: app).tap()
        expect("car-location-screen", in: app)
        expect("car-location-directions", in: app)
        expect("car-location-close", in: app).tap()
        expect("vehicle-now-screen", in: app)
    }

    func testTheTyresOpenEachWheel() {
        let app = launchDemo()
        scroll(to: "tyre-card", in: app).tap()
        expect("tyre-pressure-screen", in: app)
        XCTAssertTrue(first("tyre-corner-", in: app).exists)
        let corners = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tyre-corner-'"))
        XCTAssertGreaterThanOrEqual(corners.count, 4)
        goBack(in: app)
        expect("vehicle-now-screen", in: app)
    }

    func testTheLatestActivityOpensItsOwnPage() {
        let app = launchDemo()
        scroll(to: "latest-activity-card", in: app).tap()
        XCTAssertTrue(
            waitUntil { element("drive-detail-screen", in: app).exists || element("charge-detail-screen", in: app).exists },
            "The last thing the car did opens as a drive or a charge"
        )
    }

    /// A sleeping car reports almost nothing. What was read while it was awake
    /// stays, and is said to be old.
    func testASleepingCarKeepsItsLastReadingsAndSaysTheyAreOld() {
        let app = launchDemo("-ui-demo-offline")
        expect("vehicle-battery", in: app)
        expect("vehicle-readings-age", in: app)
        XCTAssertFalse(element("driving-hero-card", in: app).exists)
    }

    func testOneCarNeedsNoSwitcher() {
        let app = launchDemo()
        expect("vehicle-switcher", in: app)
        XCTAssertFalse(first("vehicle-pill-", in: app).exists)
    }

    func testTwoCarsAreATapApart() {
        let app = launchDemo("-ui-demo-two-cars")
        let first = expect("vehicle-pill-1", in: app)
        let second = expect("vehicle-pill-2", in: app)
        XCTAssertTrue(first.isSelected)
        XCTAssertTrue(second.label.contains("Comet"))

        second.tap()
        XCTAssertTrue(waitUntil { second.isSelected && !first.isSelected }, "The other car is the one on screen")
        XCTAssertTrue(waitUntil { self.element("vehicle-battery", in: app).value as? String == "54%" }, "With its own readings")

        // The choice holds on the other pages, and the car without a history says so.
        openTab("Activity", in: app)
        expect("segment-drives", in: app).tap()
        XCTAssertTrue(expect("vehicle-pill-2", in: app).isSelected)
        expect("activity-empty", in: app)
    }

    func testTheThreeTabs() {
        let app = launchDemo()
        openTab("Activity", in: app)
        expect("segment-charges", in: app)
        openTab("Insights", in: app)
        expect("insights-screen", in: app)
        openTab("Vehicle", in: app)
        expect("vehicle-now-screen", in: app)
    }
}
