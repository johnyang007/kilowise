import UIKit
import XCTest

@MainActor
final class InsightsUITests: XCTestCase {
    override func tearDown() async throws {
        XCUIDevice.shared.orientation = .portrait
    }

    func testChargeMixFiltersAndOpensASession() {
        let app = launchInsights()
        scrollClear(to: "charge-mix-card", in: app).tap()
        expect("mix-slow", in: app).tap()
        XCTAssertTrue(expect("mix-slow", in: app).isSelected)
        expect("mix-all", in: app).tap()
        scroll(to: first("session-", in: app), in: app).tap()
        expect("charge-detail-screen", in: app)
        expect("dismiss-button", in: app).tap()
        expect("mix-all", in: app)
    }

    func testInsightsPeriodAndDetailPages() {
        let app = launchInsights()
        for period in ["This year", "30 days", "Past year"] {
            choosePeriod(period, in: app)
            expect("footprint-card", in: app)
        }

        scroll(to: "battery-health-card", in: app).tap()
        expect("battery-health-screen", in: app)
        scroll(to: "capacity-by-mileage-chart", in: app)
        goBack(in: app)
        expect("insights-screen", in: app)

        scroll(to: "charging-ledger-card", in: app).tap()
        expect("charging-ledger-screen", in: app)
        scroll(to: "ledger-chart-cost", in: app)
        scroll(to: "segment-energy", in: app).tap()
        expect("ledger-chart-energy", in: app)

        let preview = scrollClear(to: "charging-map", in: app)
        XCTAssertGreaterThan(preview.frame.height, 240)
        preview.tap()
        expect("charging-map-screen", in: app, timeout: 15)
        expect("charging-map-reset", in: app).tap()
        expect("charging-map-close", in: app).tap()
        XCTAssertTrue(waitUntil { !self.element("charging-map-screen", in: app).exists })
        expect("charging-ledger-screen", in: app)
        goBack(in: app)
        expect("insights-screen", in: app)

        scroll(to: "driving-efficiency-card", in: app).tap()
        expect("driving-efficiency-screen", in: app)
        scroll(to: "driving-chart-distance", in: app)
        scroll(to: "segment-use", in: app).tap()
        expect("driving-chart-use", in: app)
        goBack(in: app)
        expect("insights-screen", in: app)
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
        assertPinnedHeader("insights-overview", above: footprint, in: app)
    }
}

/// The full-screen footprint, and sending a place from it to the car.
@MainActor
final class FootprintUITests: XCTestCase {
    private func openFootprint(_ app: XCUIApplication) -> XCUIElement {
        expect("footprint-card", in: app).tap()
        expect("footprint-screen", in: app)
        return expect("map-drawer", in: app)
    }

    private func openFully(_ drawer: XCUIElement, in app: XCUIApplication) {
        drawer.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)),
            withVelocity: .default, thenHoldForDuration: 0.2
        )
        expect("footprint-search", in: app)
    }

    func testFootprintDrawerSearchAndShare() {
        let app = launchInsights()
        let drawer = openFootprint(app)
        XCTAssertEqual(drawer.value as? String, "Collapsed")
        drawer.tap()
        XCTAssertTrue(waitUntil { drawer.value as? String == "Half open" })
        expect("footprint-place", in: app)
        drawer.tap()
        XCTAssertTrue(waitUntil { drawer.value as? String == "Collapsed" })

        openFully(drawer, in: app)
        let recent = expect("segment-order-recent", in: app)
        recent.tap()
        XCTAssertTrue(waitUntil { recent.isSelected })
        let search = expect("footprint-search", in: app)
        let focused = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'footprint-search' AND hasKeyboardFocus == 1")
        ).firstMatch
        for _ in 0..<3 {
            if focused.exists { break }
            search.tap()
            if focused.waitForExistence(timeout: 5) { break }
        }
        XCTAssertTrue(focused.exists, "footprint-search should gain keyboard focus")
        search.typeText("zzz")
        expect("footprint-no-matches", in: app, "Matching nothing says so, rather than leaving every place listed")
        XCTAssertFalse(element("footprint-place", in: app).exists)

        expect("footprint-close", in: app).tap()
        expect("insights-screen", in: app)

        openDrawerHalf(app)
        tapFirstPlace(in: app)
        expect("footprint-selection", in: app)
        expect("footprint-send", in: app).tap()
        expectShareSheet(in: app)
    }

    /// The car's own navigation is already running, and a list of places to tap
    /// through is the wrong thing to hand a driver.
    func testNothingIsSentToACarThatIsBeingDriven() {
        let app = launchInsights("-ui-demo-driving")
        openDrawerHalf(app)
        tapFirstPlace(in: app)
        expect("footprint-selection", in: app)
        XCTAssertFalse(element("footprint-send", in: app).exists)
    }

    @discardableResult
    private func openDrawerHalf(_ app: XCUIApplication) -> XCUIElement {
        let drawer = openFootprint(app)
        drawer.tap()
        XCTAssertTrue(waitUntil { drawer.value as? String == "Half open" })
        return drawer
    }

    private func tapFirstPlace(in app: XCUIApplication) {
        let place = expect("footprint-place", in: app)
        if waitUntil(5, { place.isHittable }) {
            place.tap()
        } else {
            let frame = place.frame
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: frame.midX, dy: frame.midY))
                .tap()
        }
    }
}
