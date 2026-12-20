import XCTest

/// The Vehicle page of a parked car, and the pages one tap from it.
@MainActor
final class VehicleUITests: XCTestCase {
    func testAParkedCarSaysHowItIsAndWhereItIs() {
        let app = launchDemo()
        for identifier in ["vehicle-battery", "vehicle-range", "vehicle-name", "now-headline", "tyre-card"] {
            expect(identifier, in: app)
        }
        let location = expect("vehicle-location-strip", in: app)
        XCTAssertFalse((location.value as? String ?? "").isEmpty)
        let readings = expect("tyre-card", in: app).label
        for part in ["Locked", "Sentry", "Cabin"] { XCTAssertTrue(readings.contains(part), readings) }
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
        XCTAssertTrue(expect("tyre-card", in: app).label.contains("last awake"))
        XCTAssertFalse(element("driving-hero-card", in: app).exists)
    }

    func testOneCarNeedsNoSwitcher() {
        let app = launchDemo()
        expect("vehicle-name", in: app)
        XCTAssertFalse(element("vehicle-switcher-button", in: app).exists)
        XCTAssertFalse(first("vehicle-tab-", in: app).exists)
    }

    func testTwoCarsSwitchBySheetAndSwipe() {
        let app = launchDemo("-ui-demo-two-cars")
        let trigger = expect("vehicle-switcher-button", in: app)
        let name = expect("vehicle-name", in: app)
        XCTAssertEqual(name.label, "Aurora")
        XCTAssertTrue((name.value as? String)?.contains("78%") == true)

        trigger.tap()
        expect("vehicle-picker-sheet", in: app)
        let first = expect("vehicle-option-1", in: app)
        let second = expect("vehicle-option-2", in: app)
        XCTAssertTrue(first.isSelected)
        XCTAssertTrue(second.label.contains("Comet"))
        XCTAssertTrue((second.value as? String)?.contains("54%") == true)

        second.tap()
        XCTAssertTrue(waitUntil { !self.element("vehicle-picker-sheet", in: app).exists })
        XCTAssertTrue(waitUntil { self.element("vehicle-name", in: app).label == "Comet" })
        XCTAssertTrue(waitUntil { self.element("vehicle-battery", in: app).value as? String == "54%" }, "With its own readings")

        // The choice holds on the other pages, and the car without a history says so.
        openTab("Activity", in: app)
        expect("activity-search", in: app)
        expect("activity-empty", in: app)

        // Swiping left and right on the header cycles between vehicles directly.
        openTab("Vehicle", in: app)
        let header = expect("vehicle-header", in: app)
        // Stay inside the header so a system edge gesture cannot take the swipe.
        let left = header.coordinate(withNormalizedOffset: CGVector(dx: 0.28, dy: 0.5))
        let right = header.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.5))
        right.press(forDuration: 0.1, thenDragTo: left, withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(waitUntil { self.element("vehicle-name", in: app).label == "Aurora" })
        XCTAssertTrue(waitUntil { self.element("vehicle-battery", in: app).value as? String == "78%" })

        left.press(forDuration: 0.1, thenDragTo: right, withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(waitUntil { self.element("vehicle-name", in: app).label == "Comet" })
        XCTAssertTrue(waitUntil { self.element("vehicle-battery", in: app).value as? String == "54%" })
    }

    func testActionChangesWithTheSelectedPage() {
        let app = launchDemo("-ui-demo-two-cars")
        expect("vehicle-switcher-button", in: app)
        openTab("Activity", in: app)
        expect("activity-search", in: app)
        XCTAssertFalse(element("vehicle-switcher-button", in: app).exists)
        openTab("Insights", in: app)
        expect("insights-period", in: app)
        XCTAssertFalse(element("activity-search", in: app).exists)
    }

    func testTheThreeTabs() {
        let app = launchDemo()
        openTab("Activity", in: app)
        expect("activity-search", in: app)
        openTab("Insights", in: app)
        expect("insights-screen", in: app)
        openTab("Vehicle", in: app)
        expect("vehicle-now-screen", in: app)
    }
}
