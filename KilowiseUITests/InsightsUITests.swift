import XCTest

@MainActor
final class InsightsUITests: XCTestCase {
    func testEveryCardOpensItsPage() {
        let app = launchInsights()
        let pages = [
            ("battery-health-card", "battery-health-screen", "capacity-by-mileage-chart"),
            ("charging-ledger-card", "charging-ledger-screen", "ledger-chart-cost"),
            ("driving-efficiency-card", "driving-efficiency-screen", "driving-chart-distance")
        ]
        for (card, page, chart) in pages {
            scroll(to: card, in: app).tap()
            expect(page, in: app)
            scroll(to: chart, in: app)
            goBack(in: app)
            expect("insights-screen", in: app)
        }
    }

    func testThePeriodCanBeChanged() {
        let app = launchInsights()
        for period in ["month", "year", "all"] {
            let segment = expect("segment-\(period)", in: app)
            segment.tap()
            XCTAssertTrue(waitUntil { segment.isSelected }, "\(period) is chosen")
            expect("footprint-card", in: app)
        }
    }

    func testSwipingAcrossTheFootprintStepsThroughPeriods() {
        let app = launchInsights()
        expect("segment-month", in: app).tap()
        let card = expect("footprint-card", in: app)
        for period in ["year", "all"] {
            card.swipeLeft()
            XCTAssertTrue(waitUntil { self.element("segment-\(period)", in: app).isSelected })
        }
        card.swipeRight()
        XCTAssertTrue(waitUntil { self.element("segment-year", in: app).isSelected })
        XCTAssertFalse(element("footprint-screen", in: app).exists)
    }

    func testTheLedgerSwitchesBetweenCostAndEnergy() {
        let app = launchInsights()
        scroll(to: "charging-ledger-card", in: app).tap()
        scroll(to: "segment-energy", in: app).tap()
        expect("ledger-chart-energy", in: app)
        scroll(to: "charging-map", in: app, isContainer: true)
    }

    func testDrivingSwitchesBetweenDistanceAndUse() {
        let app = launchInsights()
        scroll(to: "driving-efficiency-card", in: app).tap()
        scroll(to: "segment-use", in: app).tap()
        expect("driving-chart-use", in: app)
    }
}

/// The full-screen footprint, and sending a place from it to the car.
///
/// Sending is the one thing in the app that hands something on, so the way to
/// the button matters as much as the button.
@MainActor
final class FootprintUITests: XCTestCase {
    private func openFootprint(_ app: XCUIApplication) -> XCUIElement {
        expect("footprint-card", in: app).tap()
        expect("footprint-screen", in: app)
        return expect("map-drawer", in: app)
    }

    /// Drags the drawer from wherever it rests to the top of the screen.
    private func openFully(_ drawer: XCUIElement, in app: XCUIApplication) {
        drawer.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)),
            withVelocity: .default, thenHoldForDuration: 0.2
        )
        expect("footprint-search", in: app)
    }

    func testTheDrawerOpensAndCloses() {
        let app = launchInsights()
        let drawer = openFootprint(app)
        XCTAssertEqual(drawer.value as? String, "Collapsed")
        drawer.tap()
        XCTAssertTrue(waitUntil { drawer.value as? String == "Half open" })
        expect("footprint-place", in: app)
        drawer.tap()
        XCTAssertTrue(waitUntil { drawer.value as? String == "Collapsed" })
        expect("footprint-close", in: app).tap()
        expect("insights-screen", in: app)
    }

    func testEveryPlaceCanBeSearchedAndReordered() {
        let app = launchInsights()
        openFully(openFootprint(app), in: app)
        let recent = expect("segment-order-recent", in: app)
        recent.tap()
        XCTAssertTrue(waitUntil { recent.isSelected })
        let search = element("footprint-search", in: app)
        search.tap()
        search.typeText("zzz")
        expect("footprint-no-matches", in: app, "Matching nothing says so, rather than leaving every place listed")
        XCTAssertFalse(element("footprint-place", in: app).exists)
    }

    func testAPlaceIsSentThroughTheShareSheet() {
        let app = launchInsights()
        openFootprint(app).tap()
        expect("footprint-place", in: app).tap()
        expect("footprint-selection", in: app)
        expect("footprint-send", in: app).tap()
        expectShareSheet(in: app)
    }

    /// The car's own navigation is already running, and a list of places to tap
    /// through is the wrong thing to hand a driver.
    func testNothingIsSentToACarThatIsBeingDriven() {
        let app = launchInsights("-ui-demo-driving")
        openFootprint(app).tap()
        expect("footprint-place", in: app).tap()
        expect("footprint-selection", in: app)
        XCTAssertFalse(element("footprint-send", in: app).exists)
    }
}
