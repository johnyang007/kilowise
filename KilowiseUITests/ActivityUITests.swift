import XCTest

/// Both lists, finding something in them, and the page behind each row.
@MainActor
final class ActivityUITests: XCTestCase {
    private func openFirstDrive(_ app: XCUIApplication) {
        scroll(to: first("drive-card-", in: app), in: app).tap()
        expect("drive-detail-screen", in: app)
        expect("telemetry-chart-speed", in: app, timeout: 15)
    }

    func testTheCombinedTimelineShowsBothKindsAndClearsItsFilter() {
        let app = launchActivity()
        expect("activity-clear-active", in: app).tap()
        expect("activity-totals", in: app)
        scroll(to: first("drive-card-", in: app), in: app)
        scroll(to: first("charge-card-", in: app), in: app)
        XCTAssertFalse(element("activity-clear-active", in: app).exists)
    }

    func testBothListsSumThemselvesUp() {
        let app = launchActivity()
        expect("activity-totals", in: app)
        XCTAssertTrue(first("drive-card-", in: app).exists)
        chooseScope("charges", in: app)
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
        XCTAssertFalse(first("drive-card-", in: app).exists)
        let charge = scroll(to: first("charge-card-", in: app), in: app)
        charge.swipeLeft()
        XCTAssertTrue(charge.isHittable)
        charge.swipeRight()
        expect("drive-history-screen", in: app)
        XCTAssertFalse(first("charge-card-", in: app).exists)

        let totals = expect("activity-totals", in: app)
        let start = totals.frame.minY
        app.swipeUp()
        XCTAssertTrue(waitUntil { !totals.exists || totals.frame.minY < start })
        XCTAssertFalse(first("charge-card-", in: app).exists)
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
        expect("activity-search", in: app).tap()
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

    func testDriveTimelineSelectsTheSameTimeOnEveryRowAndTheMap() throws {
        let app = launchActivity()
        openFirstDrive(app)
        let map = expect("drive-route-map", in: app)
        let rows = ["speed", "power", "elevation", "battery", "inside", "outside"].map {
            expect("telemetry-chart-\($0)", in: app)
        }
        let speed = scrollClear(to: "telemetry-chart-speed", in: app)
        speed.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).tap()
        let clear = expect("drive-time-clear", in: app)
        let time = try XCTUnwrap(clear.value as? String)
        XCTAssertFalse(time.isEmpty)
        XCTAssertEqual(map.value as? String, time)
        for row in rows {
            XCTAssertTrue((row.value as? String)?.hasPrefix(time) == true)
        }
        XCTAssertTrue((rows[4].value as? String)?.contains("°") == true)
        XCTAssertTrue((rows[5].value as? String)?.contains("°") == true)
        speed.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
        XCTAssertTrue(waitUntil {
            guard let next = clear.value as? String else { return false }
            return next != time && (map.value as? String) == next
        })
        let nextTime = try XCTUnwrap(clear.value as? String)
        map.tap()
        expect("drive-route-close", in: app).tap()
        XCTAssertTrue(waitUntil { clear.isHittable && (map.value as? String) == nextTime })
        clear.tap()
        XCTAssertTrue(waitUntil { !clear.exists })
        XCTAssertTrue((speed.value as? String)?.contains("Average") == true)
    }

    func testScrubbingTheDriveMovesTheMapSelectionInBothDirections() throws {
        let app = launchActivity()
        openFirstDrive(app)
        let map = expect("drive-route-map", in: app)
        let speed = scrollClear(to: "telemetry-chart-speed", in: app)
        let left = speed.coordinate(withNormalizedOffset: CGVector(dx: 0.43, dy: 0.5))
        let right = speed.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        left.press(forDuration: 0.15, thenDragTo: right, withVelocity: .slow, thenHoldForDuration: 0.3)
        let clear = expect("drive-time-clear", in: app)
        let later = try XCTUnwrap(clear.value as? String)
        XCTAssertFalse(later.isEmpty)
        XCTAssertEqual(map.value as? String, later)
        right.press(forDuration: 0.15, thenDragTo: left, withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(waitUntil {
            guard let earlier = clear.value as? String else { return false }
            return earlier != later && (map.value as? String) == earlier
                && (speed.value as? String)?.hasPrefix(earlier) == true
        })
        clear.tap()
        XCTAssertTrue(waitUntil { !clear.exists })
        let mapY = map.frame.minY
        let initialY = speed.frame.minY
        right.press(forDuration: 0.1, thenDragTo: right.withOffset(CGVector(dx: 0, dy: -120)))
        XCTAssertTrue(waitUntil { speed.frame.minY < initialY - 20 })
        XCTAssertEqual(map.frame.minY, mapY, accuracy: 2)
        XCTAssertFalse(clear.exists)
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
        chooseScope("charges", in: app)
        scroll(to: first("charge-card-", in: app), in: app).tap()
        expect("charge-detail-screen", in: app)
        XCTAssertTrue(first("telemetry-chart-", in: app).waitForExistence(timeout: 15))
        expect("share-charge", in: app).tap()
        expect("summary-card", in: app)
    }
}
