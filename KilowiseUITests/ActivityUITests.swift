import XCTest

/// Both lists, finding something in them, and the page behind each row.
@MainActor
final class ActivityUITests: XCTestCase {
    private func openFirstDrive(_ app: XCUIApplication) {
        scroll(to: first("drive-card-", in: app), in: app).tap()
        expect("drive-detail-screen", in: app)
        expect("telemetry-chart-speed", in: app, timeout: 15)
    }

    func testBothListsSumThemselvesUp() {
        let app = launchActivity()
        expect("activity-totals", in: app)
        XCTAssertTrue(first("drive-card-", in: app).exists)
        element("segment-charges", in: app).tap()
        expect("charge-history-screen", in: app)
        expect("activity-totals", in: app)
        XCTAssertTrue(first("charge-card-", in: app).exists)
    }

    func testDraggingWithinACardDoesNotOpenItButTappingStillDoes() {
        let app = launchActivity()
        func drag(_ card: XCUIElement, by points: CGFloat) {
            let center = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            center.press(forDuration: 0.1, thenDragTo: center.withOffset(CGVector(dx: points, dy: 0)))
            XCTAssertFalse(element("drive-detail-screen", in: app).exists)
            XCTAssertFalse(element("charge-detail-screen", in: app).exists)
        }

        let drive = scroll(to: first("drive-card-", in: app), in: app)
        drag(drive, by: -28)
        XCTAssertTrue(drive.isHittable)
        drag(drive, by: -85)
        let charge = scroll(to: first("charge-card-", in: app), in: app)
        drag(charge, by: -85)
        XCTAssertTrue(charge.isHittable)
        drag(charge, by: 85)
        expect("drive-history-screen", in: app)
        drive.tap()
        expect("drive-detail-screen", in: app)
    }

    func testSwipingAcrossTheListChangesSectionWithoutWrapping() {
        let app = launchActivity()
        scroll(to: first("drive-card-", in: app), in: app).swipeLeft()
        expect("charge-history-screen", in: app)
        XCTAssertTrue(element("segment-charges", in: app).isSelected)
        let charge = scroll(to: first("charge-card-", in: app), in: app)
        charge.swipeLeft()
        XCTAssertTrue(charge.isHittable)
        charge.swipeRight()
        expect("drive-history-screen", in: app)
        XCTAssertTrue(element("segment-drives", in: app).isSelected)

        let totals = expect("activity-totals", in: app)
        let start = totals.frame.minY
        app.swipeUp()
        XCTAssertTrue(waitUntil { !totals.exists || totals.frame.minY < start })
        XCTAssertTrue(element("segment-drives", in: app).isSelected)
    }

    func testASearchThatFindsNothingSaysSoAndCanBeCleared() {
        let app = launchActivity()
        expect("activity-search", in: app).tap()
        let field = expect("activity-search-field", in: app)
        field.tap()
        field.typeText("zzz")
        expect("activity-no-matches", in: app)
        XCTAssertFalse(first("drive-card-", in: app).exists)
        expect("activity-clear-filters", in: app).tap()
        XCTAssertTrue(first("drive-card-", in: app).waitForExistence(timeout: 5))
    }

    func testEachListIsFilteredByWhatItHas() {
        let app = launchActivity()
        expect("activity-filter", in: app).tap()
        expect("filter-place", in: app)
        scroll(to: "filter-distance-minimum", in: app)
        XCTAssertFalse(element("filter-charge-kind", in: app).exists)
        expect("dismiss-button", in: app).tap()

        expect("segment-charges", in: app).tap()
        expect("activity-filter", in: app).tap()
        expect("filter-place", in: app)
        scroll(to: "filter-charge-kind", in: app, isContainer: true)
        XCTAssertFalse(element("filter-distance-minimum", in: app).exists)
    }

    func testADriveHasItsRouteAndItsCurves() {
        let app = launchActivity()
        openFirstDrive(app)
        expect("drive-route-map", in: app)
        let power = scroll(to: "telemetry-option-power", in: app)
        power.tap()
        expect("telemetry-chart-power", in: app)
        XCTAssertTrue(power.isSelected)
    }

    func testADrivesRouteOpensFullScreenAndCloses() {
        let app = launchActivity()
        openFirstDrive(app)
        expect("drive-route-map", in: app).tap()
        expect("drive-route-screen", in: app)
        expect("drive-route-reset", in: app).tap()
        expect("drive-route-close", in: app).tap()
        XCTAssertTrue(waitUntil { !self.element("drive-route-screen", in: app).exists }, "Closing returns to the drive")
        expect("drive-detail-screen", in: app)
    }

    /// The system's own way back, by button and by the edge of the screen.
    func testBothWaysBackFromADrive() {
        let app = launchActivity()
        openFirstDrive(app)
        goBack(in: app)
        XCTAssertTrue(first("drive-card-", in: app).waitForExistence(timeout: 5))

        openFirstDrive(app)
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.0, dy: 0.5))
        edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
        XCTAssertTrue(waitUntil { !self.element("drive-detail-screen", in: app).exists }, "Swiping from the edge goes back")
    }

    /// What the finger reads is only drawn while it is down, which no query can
    /// see. This holds the rest: the press belongs to the chart, not to the page.
    func testAChartCanBeHeldWithoutLeavingThePage() {
        let app = launchActivity()
        openFirstDrive(app)
        let chart = scrollClear(to: "telemetry-chart-speed", in: app)
        XCTAssertTrue((chart.value as? String)?.contains("Average") == true)
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)).press(forDuration: 1.0)
        XCTAssertTrue(chart.isHittable)
        XCTAssertTrue(element("drive-detail-screen", in: app).exists)
    }

    func testADriveIsSharedAsACard() {
        let app = launchActivity()
        openFirstDrive(app)
        expect("share-drive", in: app).tap()
        expect("summary-card", in: app)
        let share = expect("share-summary-card", in: app)
        XCTAssertTrue(waitUntil(20) { share.isEnabled }, "The card waits for its map")
        share.tap()
        expectShareSheet(in: app)
    }

    func testAChargeHasItsCurveAndItsCard() {
        let app = launchActivity()
        expect("segment-charges", in: app).tap()
        scroll(to: first("charge-card-", in: app), in: app).tap()
        expect("charge-detail-screen", in: app)
        XCTAssertTrue(first("telemetry-chart-", in: app).waitForExistence(timeout: 15))
        expect("share-charge", in: app).tap()
        expect("summary-card", in: app)
    }
}
