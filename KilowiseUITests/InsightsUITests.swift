import UIKit
import XCTest

@MainActor
final class InsightsUITests: XCTestCase {
    override func tearDown() async throws {
        XCUIDevice.shared.orientation = .portrait
    }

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
        for period in ["month", "year", "pastYear"] {
            let segment = expect("segment-\(period)", in: app)
            segment.tap()
            XCTAssertTrue(waitUntil { segment.isSelected }, "\(period) is chosen")
            expect("footprint-card", in: app)
        }
    }

    func testSwipingAcrossTheFootprintKeepsTheChosenPeriod() {
        let app = launchInsights()
        let year = expect("segment-year", in: app)
        year.tap()
        XCTAssertTrue(waitUntil { year.isSelected })
        let card = expect("footprint-card", in: app)
        card.swipeLeft()
        XCTAssertTrue(year.isSelected)
        card.swipeRight()
        XCTAssertTrue(year.isSelected)
        XCTAssertFalse(element("footprint-screen", in: app).exists)
    }

    func testTheLedgerSwitchesBetweenCostAndEnergy() {
        let app = launchInsights()
        scroll(to: "charging-ledger-card", in: app).tap()
        scroll(to: "segment-energy", in: app).tap()
        expect("ledger-chart-energy", in: app)
    }

    func testChargingPlacesOpenFullScreenAndReturnToTheLedger() {
        let app = launchInsights()
        scroll(to: "charging-ledger-card", in: app).tap()
        let preview = scrollClear(to: "charging-map", in: app)
        XCTAssertGreaterThan(preview.frame.height, 240)
        preview.tap()
        expect("charging-map-screen", in: app)
        expect("charging-map-reset", in: app).tap()
        expect("charging-map-close", in: app).tap()
        XCTAssertTrue(waitUntil { !self.element("charging-map-screen", in: app).exists })
        expect("charging-ledger-screen", in: app)
        XCTAssertTrue(waitUntil { preview.isHittable })
    }

    func testDrivingSwitchesBetweenDistanceAndUse() {
        let app = launchInsights()
        scroll(to: "driving-efficiency-card", in: app).tap()
        scroll(to: "segment-use", in: app).tap()
        expect("driving-chart-use", in: app)
    }

    func testRotatingToLandscapeAndBackKeepsCardsInsideThePortraitWindow() {
        XCUIDevice.shared.orientation = .portrait
        let app = launchInsights()
        let portraitWidth = app.windows.firstMatch.frame.width

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(waitUntil { app.windows.firstMatch.frame.width > portraitWidth })
        expect("footprint-card", in: app)

        XCUIDevice.shared.orientation = .portrait
        let footprint = expect("footprint-card", in: app)
        XCTAssertTrue(waitUntil {
            let window = app.windows.firstMatch.frame
            let frame = footprint.frame
            return abs(window.width - portraitWidth) < 2
                && frame.minX >= window.minX - 1
                && frame.maxX <= window.maxX + 1
        }, "Footprint card stays within the portrait window after rotation")

        let window = app.windows.firstMatch.frame
        let battery = scroll(to: "battery-health-card", in: app).frame
        XCTAssertGreaterThanOrEqual(battery.minX, window.minX - 1)
        XCTAssertLessThanOrEqual(battery.maxX, window.maxX + 1)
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
