import XCTest

/// A charging car is a car somebody has walked away from, so what the page says
/// about when to come back is the whole point of it.
@MainActor
final class LiveChargingUITests: XCTestCase {
    func testTheCardLeadsWithWhenTheChargeWillBeDone() {
        let app = launchDemo("-ui-demo-charging")
        expect("charging-hero-card", in: app)
        expect("charge-completion", in: app)
        expect("charge-kind", in: app)
        expect("live-charge-figures", in: app)
        expect("hero-charge-forecast", in: app)
        XCTAssertFalse(element("parked-hero-card", in: app).exists)
    }

    func testTheCurveAndFiguresFitAboveTheTabsWithoutScrolling() {
        let app = launchDemo("-ui-demo-charging")
        let bar = expect("shell-tabs", in: app).frame
        let plot = expect("charge-forecast-chart", in: app).frame
        let figures = expect("live-charge-figures", in: app).frame
        XCTAssertGreaterThan(plot.height, 70)
        XCTAssertLessThanOrEqual(plot.maxY, figures.minY)
        XCTAssertLessThanOrEqual(figures.maxY + 10, bar.minY)
    }

    /// A chart is one accessibility element, so what it draws is only reachable
    /// through its value, which is also all that VoiceOver has to go on.
    func testTheChartSaysWhenTheCarWasPluggedIn() {
        let app = launchDemo("-ui-demo-charging")
        let chart = scroll(to: "charge-forecast-chart", in: app)
        XCTAssertTrue((chart.value as? String)?.contains("plugged in at") == true, "Got: \(String(describing: chart.value))")
    }

    /// The demo charges on a tapering cabinet from 41% towards a limit of 80%.
    func testEachRoundNumberHasATimeAndNothingPassesTheLimit() {
        let app = launchDemo("-ui-demo-charging")
        expect("charge-milestones", in: app)
        for percent in ["50%", "60%", "70%", "80%"] {
            XCTAssertTrue(milestone(percent, in: app).waitForExistence(timeout: 5), "\(percent) is ahead and has a time")
        }
        XCTAssertFalse(milestone("90%", in: app).exists, "The car stops at 80%")
        scroll(to: labelled("Allowing for the rate falling as the pack fills", in: app), in: app)
    }

    /// What is wrong with the car used to be said only once it had parked.
    func testAChargingCarStillSaysWhatIsWrong() {
        let app = launchDemo("-ui-demo-charging", "-ui-demo-attention")
        expect("now-notice-car", in: app)
        expect("now-notice-tyres", in: app).tap()
        expect("tyre-pressure-screen", in: app)
    }

    func testAChargingCarWithNothingWrongHasNoNotices() {
        let app = launchDemo("-ui-demo-charging")
        expect("charge-completion", in: app)
        XCTAssertFalse(first("now-notice-", in: app).exists)
    }

    func testAParkedCarShowsNoChargeFigures() {
        let app = launchDemo()
        XCTAssertFalse(element("live-charge-figures", in: app).exists)
        XCTAssertFalse(element("hero-charge-forecast", in: app).exists)
    }

    private func milestone(_ percent: String, in app: XCUIApplication) -> XCUIElement {
        element("charge-milestones", in: app).descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", percent)).firstMatch
    }
}
