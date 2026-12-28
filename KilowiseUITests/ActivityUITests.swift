import UIKit
import XCTest

/// Both lists, finding something in them, and the page behind each row.
@MainActor
final class ActivityUITests: XCTestCase {
    private func openFirstDrive(_ app: XCUIApplication) {
        scroll(to: first("drive-card-", in: app), in: app).tap()
        expect("drive-detail-screen", in: app)
        expect("telemetry-chart-speed", in: app, timeout: 15)
    }

    func testCalendarYearMonthAndReturnToFilteredList() {
        let app = launchActivity()
        expect("activity-calendar", in: app).tap()
        expect("segment-year", in: app).tap()
        expect("calendar-previous", in: app).tap()
        expect("calendar-today", in: app).tap()
        expect("calendar-selection", in: app)
        goBack(in: app)
        expect("activity-clear-active", in: app)
        XCTAssertFalse(first("charge-card-", in: app).exists)
    }

    func testTimelineScopesSearchAndFilters() {
        let app = launchActivity()
        expect("activity-totals", in: app)
        XCTAssertTrue(first("drive-card-", in: app).exists)

        expect("activity-clear-active", in: app).tap()
        expect("activity-totals", in: app)
        scroll(to: first("drive-card-", in: app), in: app)
        scroll(to: first("charge-card-", in: app), in: app)
        XCTAssertFalse(element("activity-clear-active", in: app).exists)

        chooseScope("charges", in: app)
        expect("charge-history-screen", in: app)
        expect("activity-totals", in: app)
        XCTAssertTrue(first("charge-card-", in: app).exists)

        expect("activity-search", in: app).tap()
        expect("activity-filter", in: app).tap()
        expect("filter-place", in: app)
        scroll(to: "filter-charge-kind", in: app, isContainer: true)
        XCTAssertFalse(element("filter-distance-minimum", in: app).exists)
        expect("dismiss-button", in: app).tap()

        expect("segment-drives", in: app).tap()
        expect("activity-filter", in: app).tap()
        expect("filter-place", in: app)
        scroll(to: "filter-distance-minimum", in: app)
        XCTAssertFalse(element("filter-charge-kind", in: app).exists)
        expect("dismiss-button", in: app).tap()

        let field = expect("activity-search-field", in: app)
        field.tap()
        field.typeText("zzz")
        expect("activity-no-matches", in: app)
        XCTAssertFalse(first("drive-card-", in: app).exists)
        expect("activity-clear-filters", in: app).tap()
        XCTAssertTrue(first("drive-card-", in: app).waitForExistence(timeout: 5))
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

        let drive = first("drive-card-", in: app)
        XCTAssertTrue(drive.waitForExistence(timeout: 5))
        assertPinnedHeader("activity-totals", above: element(drive.identifier, in: app), in: app)
        XCTAssertTrue(expect("activity-clear-active", in: app).isHittable)
        XCTAssertFalse(first("charge-card-", in: app).exists)
    }

    func testDriveDetailTimelineRouteAndShare() throws {
        let app = launchActivity()
        openFirstDrive(app)
        let map = expect("drive-route-map", in: app)
        let rows = ["speed", "power", "elevation", "battery", "inside", "outside"].map {
            expect("telemetry-chart-\($0)", in: app)
        }
        let speed = scrollClear(to: "telemetry-chart-speed", in: app)
        // The first third of the row now reaches into the plot, even with the
        // average visible. Selecting a reading must not move the time axis.
        // The accessibility bounds include the variable-width label. Anchor
        // the second tap to the screen so we check the actual selected time.
        let point = speed.coordinate(withNormalizedOffset: CGVector(dx: 0.32, dy: 0.5)).screenPoint
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let fixed = origin.withOffset(CGVector(dx: point.x - origin.screenPoint.x, dy: point.y - origin.screenPoint.y))
        fixed.tap()
        let firstSelection = expect("drive-time-clear", in: app)
        let time = try XCTUnwrap(firstSelection.value as? String)
        XCTAssertEqual(map.value as? String, time)
        fixed.tap()
        XCTAssertEqual(firstSelection.value as? String, time)
        XCTAssertEqual(map.value as? String, time)
        firstSelection.tap()
        XCTAssertTrue(waitUntil { !firstSelection.exists })
        let left = speed.coordinate(withNormalizedOffset: CGVector(dx: 0.43, dy: 0.5))
        let right = speed.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        left.press(forDuration: 0.15, thenDragTo: right, withVelocity: .slow, thenHoldForDuration: 0.3)

        let clear = expect("drive-time-clear", in: app)
        let later = try XCTUnwrap(clear.value as? String)
        XCTAssertFalse(later.isEmpty)
        XCTAssertEqual(map.value as? String, later)
        for row in rows {
            XCTAssertTrue((row.value as? String)?.hasPrefix(later) == true)
        }
        XCTAssertTrue((rows[4].value as? String)?.contains("°") == true)
        XCTAssertTrue((rows[5].value as? String)?.contains("°") == true)

        right.press(forDuration: 0.15, thenDragTo: left, withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(waitUntil {
            guard let earlier = clear.value as? String else { return false }
            return earlier != later && (map.value as? String) == earlier
                && (speed.value as? String)?.hasPrefix(earlier) == true
        })
        let earlier = try XCTUnwrap(clear.value as? String)

        map.tap()
        expect("drive-route-screen", in: app)
        expect("drive-route-reset", in: app).tap()
        expect("drive-route-close", in: app).tap()
        XCTAssertTrue(waitUntil { !self.element("drive-route-screen", in: app).exists }, "Closing returns to the drive")
        XCTAssertTrue(waitUntil { clear.isHittable && (map.value as? String) == earlier })

        clear.tap()
        XCTAssertTrue(waitUntil { !clear.exists })
        XCTAssertTrue((speed.value as? String)?.contains("Average") == true)

        expect("share-drive", in: app).tap()
        expect("summary-card", in: app)
        let share = expect("share-summary-card", in: app)
        XCTAssertTrue(waitUntil(20) { share.isEnabled }, "The card waits for its map")
        share.tap()
        expectShareSheet(in: app)
    }

    func testDriveDetailSheetPullsBetweenHalfAndFullScreenAndResizesMap() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "Bottom sheet detents apply to compact phone sheets")
        let app = launchActivity()
        openFirstDrive(app)
        let map = expect("drive-route-map", in: app)
        let window = app.windows.firstMatch.frame
        let fullHeight = map.frame.height
        let fullMinY = map.frame.minY
        XCTAssertGreaterThan(fullHeight, 160)

        // Pull down directly from the map area to snap the sheet to half screen without opening the full-screen map.
        let pullDownStart = map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        let pullDownEnd = pullDownStart.withOffset(CGVector(dx: 0, dy: window.height * 0.42))
        pullDownStart.press(forDuration: 0.1, thenDragTo: pullDownEnd, withVelocity: .slow, thenHoldForDuration: 0.25)

        XCTAssertFalse(element("drive-route-screen", in: app).exists, "Dragging on the map moves the sheet instead of opening full screen")
        XCTAssertTrue(element("drive-detail-screen", in: app).exists, "Pulling down stops at the middle detent")
        XCTAssertTrue(waitUntil {
            map.exists && map.frame.minY > fullMinY + 120 && map.frame.height < fullHeight * 0.72
        }, "Map should move down and shrink at the half-screen detent (full: \(fullHeight), now: \(map.frame.height))")
        let halfHeight = map.frame.height
        let halfMinY = map.frame.minY

        // Pull back up from the map area to restore full screen and grow the map again.
        let pullUpStart = map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let pullUpEnd = pullUpStart.withOffset(CGVector(dx: 0, dy: -window.height * 0.42))
        pullUpStart.press(forDuration: 0.1, thenDragTo: pullUpEnd, withVelocity: .slow, thenHoldForDuration: 0.2)

        XCTAssertFalse(element("drive-route-screen", in: app).exists)
        XCTAssertTrue(waitUntil {
            map.exists && map.frame.minY < halfMinY - 120 && map.frame.height > halfHeight * 1.4
        }, "Map should expand back to full height when pulled up (half: \(halfHeight), now: \(map.frame.height))")
        XCTAssertEqual(map.frame.height, fullHeight, accuracy: 8)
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
