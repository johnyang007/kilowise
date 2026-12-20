import UIKit
import XCTest

/// What changes when there is room for two columns. Runs on an iPad in landscape,
/// and is left out of the phone run.
@MainActor
final class WideLayoutUITests: XCTestCase {
    override func setUp() async throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Needs an iPad")
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    func testTheVehiclePageUsesBothColumns() {
        let app = launchDemo()
        let hero = expect("parked-hero-card", in: app).frame
        let location = expect("vehicle-location-strip", in: app).frame
        XCTAssertGreaterThan(location.minX, hero.maxX, "The map stands beside the readings")
        XCTAssertLessThan(location.minY, hero.maxY)
    }

    /// With a column of their own there is no reason to fold them away.
    func testTheChargingTimesAreOpenBesideTheChart() {
        let app = launchDemo("-ui-demo-charging")
        let hero = expect("charging-hero-card", in: app).frame
        let milestones = expect("charge-milestones", in: app).frame
        XCTAssertGreaterThan(milestones.minX, hero.maxX)
        XCTAssertFalse(element("charge-milestones-toggle", in: app).exists)
    }

    func testTheListStaysWhileTheDriveBesideItChanges() {
        let app = launchActivity()
        expect("drive-detail-screen", in: app, timeout: 15, "The newest drive is open without being asked for")
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'drive-card-'"))
        XCTAssertGreaterThan(rows.count, 1)
        let second = rows.element(boundBy: 1)
        second.tap()
        XCTAssertTrue(waitUntil { second.isSelected }, "The row that is open is marked")
        expect("drive-detail-screen", in: app)
        expect("share-drive", in: app)

        chooseScope("charges", in: app)
        expect("charge-detail-screen", in: app, timeout: 15)
    }

    func testTheInsightsCardsStandSideBySide() {
        let app = launchInsights()
        let battery = scroll(to: "battery-health-card", in: app).frame
        let ledger = expect("charging-ledger-card", in: app).frame
        XCTAssertGreaterThan(ledger.minX, battery.maxX)
    }

    func testTheFootprintListsItsPlacesBesideTheMap() {
        let app = launchInsights()
        expect("footprint-card", in: app).tap()
        expect("footprint-side-panel", in: app)
        XCTAssertFalse(element("map-drawer", in: app).exists)
        expect("footprint-search", in: app, "Everything is listed, so it can be searched straight away")
        expect("footprint-place", in: app).tap()
        expect("footprint-send", in: app)
    }

    func testThePortraitWindowStillWorks() {
        XCUIDevice.shared.orientation = .portrait
        let app = launchDemo()
        expect("vehicle-battery", in: app)
        openTab("Insights", in: app)
        expect("insights-screen", in: app)
        openSettings(in: app)
    }
}
