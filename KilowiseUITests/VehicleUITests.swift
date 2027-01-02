import XCTest

/// The Vehicle page of a parked car, and the pages one tap from it.
@MainActor
final class VehicleUITests: XCTestCase {
    func testParkedCarOverviewAndNavigation() {
        let app = launchDemo()
        for identifier in ["vehicle-battery", "vehicle-range", "vehicle-name", "now-headline", "tyre-card"] {
            expect(identifier, in: app)
        }
        let hero = expect("parked-hero-card", in: app)
        let location = expect("vehicle-location-strip", in: app)
        XCTAssertFalse((location.value as? String ?? "").isEmpty)
        let latest = expect("latest-activity-card", in: app)
        if location.frame.minX < hero.frame.maxX {
            XCTAssertGreaterThanOrEqual(location.frame.minY, hero.frame.maxY - 1, "Map sits below the hero card")
            XCTAssertLessThanOrEqual(location.frame.maxY, latest.frame.minY + 1, "Map sits above the activity card")
        }
        let readings = expect("tyre-card", in: app).label
        for part in ["Locked", "Sentry", "Tyres", "Cabin"] { XCTAssertTrue(readings.contains(part), readings) }
        for absent in ["charging-hero-card", "driving-hero-card", "live-charge-figures", "hero-charge-forecast", "vehicle-switcher-button"] {
            XCTAssertFalse(element(absent, in: app).exists)
        }
        let settings = expect("open-settings", in: app)
        let tabs = expect("shell-tabs", in: app)
        let addServer = expect("shell-add-server", in: app)
        XCTAssertLessThan(settings.frame.maxX, tabs.frame.minX)
        XCTAssertLessThan(tabs.frame.maxX, addServer.frame.minX)
        XCTAssertEqual(settings.frame.midY, tabs.frame.midY, accuracy: 2)
        XCTAssertEqual(addServer.frame.midY, tabs.frame.midY, accuracy: 2)
        XCTAssertFalse(first("vehicle-tab-", in: app).exists)

        scrollClear(to: "vehicle-location-strip", in: app).tap()
        expect("car-location-screen", in: app)
        expect("car-location-directions", in: app)
        expect("car-location-close", in: app).tap()
        expect("vehicle-now-screen", in: app)

        openTab("Vehicle", in: app)
        scroll(to: "tyre-card", in: app).tap()
        expect("tyre-pressure-screen", in: app)
        XCTAssertTrue(first("tyre-corner-", in: app).exists)
        let corners = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tyre-corner-'"))
        XCTAssertGreaterThanOrEqual(corners.count, 4)
        goBack(in: app)
        expect("vehicle-now-screen", in: app)

        scrollClear(to: "latest-activity-card", in: app).tap()
        XCTAssertTrue(
            waitUntil { self.element("drive-detail-screen", in: app).exists || self.element("charge-detail-screen", in: app).exists },
            "The last thing the car did opens as a drive or a charge"
        )
        expect("dismiss-button", in: app).tap()
        expect("vehicle-now-screen", in: app)

        openTab("Activity", in: app)
        expect("activity-search", in: app)
        openTab("Insights", in: app)
        expect("insights-screen", in: app)
        openTab("Vehicle", in: app)
        expect("vehicle-now-screen", in: app)
    }

    /// A sleeping car reports almost nothing. What was read while it was awake
    /// stays, and is said to be old.
    func testASleepingCarKeepsItsLastReadingsAndSaysTheyAreOld() {
        let app = launchDemo("-ui-demo-offline")
        expect("vehicle-battery", in: app)
        XCTAssertTrue(expect("tyre-card", in: app).label.contains("last awake"))
        XCTAssertFalse(element("offline-banner", in: app).exists)
        XCTAssertFalse(element("driving-hero-card", in: app).exists)
    }

    func testTwoCarsSwitchAndKeepChoiceAcrossTabs() {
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

        // The car name itself also opens the picker.
        name.tap()
        expect("vehicle-option-1", in: app).tap()
        XCTAssertTrue(waitUntil { self.element("vehicle-name", in: app).label == "Aurora" })
        name.tap()
        expect("vehicle-option-2", in: app).tap()
        XCTAssertTrue(waitUntil { self.element("vehicle-name", in: app).label == "Comet" })

        // The choice holds on the other pages, and the action adapts per tab.
        openTab("Activity", in: app)
        expect("activity-search", in: app)
        XCTAssertFalse(element("vehicle-switcher-button", in: app).exists)
        expect("activity-empty", in: app)

        openTab("Insights", in: app)
        expect("insights-period", in: app)
        XCTAssertFalse(element("activity-search", in: app).exists)

        // Swiping left and right on the header cycles between vehicles directly.
        openTab("Vehicle", in: app)
        func swipe(from start: CGFloat, to end: CGFloat, car: String, battery: String) {
            let header = expect("vehicle-header", in: app)
            let origin = header.coordinate(withNormalizedOffset: CGVector(dx: start, dy: 0.5))
            let destination = header.coordinate(withNormalizedOffset: CGVector(dx: end, dy: 0.5))
            origin.press(forDuration: 0.1, thenDragTo: destination, withVelocity: .slow, thenHoldForDuration: 0.1)
            let charge = self.element("vehicle-battery", in: app)
            let switched = waitUntil { name.label == car && charge.value as? String == battery }
            if !switched {
                add(XCTAttachment(screenshot: app.screenshot()))
                XCTFail("Expected \(car) at \(battery), got \(name.label) at \(charge.value as? String ?? "?") in \(header.frame)")
            }
        }
        swipe(from: 0.78, to: 0.28, car: "Aurora", battery: "78%")
        swipe(from: 0.28, to: 0.78, car: "Comet", battery: "54%")
    }
}
