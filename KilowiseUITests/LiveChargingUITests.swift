import XCTest

/// A charging car is a car somebody has walked away from, so what the page says
/// about when to come back is the whole point of it.
@MainActor
final class LiveChargingUITests: XCTestCase {
    func testChargingCardForecastMilestonesAndCleanState() {
        let app = launchDemo("-ui-demo-charging")
        expect("charging-hero-card", in: app)
        expect("charge-completion", in: app)
        expect("charge-kind", in: app)
        expect("live-charge-figures", in: app)
        expect("hero-charge-forecast", in: app)
        XCTAssertFalse(element("parked-hero-card", in: app).exists)
        XCTAssertFalse(first("now-notice-", in: app).exists)

        let bar = expect("shell-tabs", in: app).frame
        let chart = expect("charge-forecast-chart", in: app)
        let plot = chart.frame
        let figures = expect("live-charge-figures", in: app).frame
        XCTAssertGreaterThan(plot.height, 70)
        let battery = expect("vehicle-battery", in: app)
        XCTAssertLessThanOrEqual(battery.frame.maxY, figures.minY)
        XCTAssertLessThanOrEqual(figures.maxY, plot.minY)
        XCTAssertLessThanOrEqual(figures.maxY + 10, bar.minY)
        XCTAssertTrue((chart.value as? String)?.contains("plugged in at") == true, "Got: \(String(describing: chart.value))")

        expect("charge-milestones", in: app)
        for percent in ["50%", "60%", "70%", "80%"] {
            XCTAssertTrue(milestone(percent, in: app).waitForExistence(timeout: 5), "\(percent) is ahead and has a time")
        }
        XCTAssertFalse(milestone("90%", in: app).exists, "The car stops at 80%")
        let target = scrollClear(to: "charge-target-80", in: app)
        target.tap()
        XCTAssertTrue(waitUntil { target.isSelected && (chart.value as? String)?.contains("80%") == true })
        target.tap()
        XCTAssertTrue(waitUntil { !target.isSelected })
        scroll(to: labelled("Allowing for the rate falling as the pack fills", in: app), in: app)
    }

    /// What is wrong with the car used to be said only once it had parked.
    func testAChargingCarStillSaysWhatIsWrong() {
        let app = launchDemo("-ui-demo-charging", "-ui-demo-attention")
        expect("now-notice-car", in: app)
        expect("now-notice-tyres", in: app).tap()
        expect("tyre-pressure-screen", in: app)
    }

    private func milestone(_ percent: String, in app: XCUIApplication) -> XCUIElement {
        element("charge-milestones", in: app).descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", percent)).firstMatch
    }
}
