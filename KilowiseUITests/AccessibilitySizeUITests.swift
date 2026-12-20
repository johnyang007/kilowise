import XCTest

/// German runs longer than English and Japanese sets taller. At accessibility
/// sizes both meet a layout designed around neither.
///
/// These prove that the pages still work: every control is there, has a real size
/// and can be tapped. A glyph drawn over its neighbour is invisible to a query and
/// has to be looked for, so a passing run is necessary and not sufficient.
@MainActor
final class AccessibilitySizeUITests: XCTestCase {
    /// Larger than the default and short of the largest, where most people who
    /// need bigger type are.
    private static let size = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]

    private func launch(_ language: String, _ arguments: String...) -> XCUIApplication {
        let app = launch(["-ui-demo", "-appLanguage", language] + Self.size + arguments)
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30))
        return app
    }

    private func assertUsable(_ identifier: String, in app: XCUIApplication, _ language: String) {
        let found = scroll(to: identifier, in: app, isContainer: true)
        // A control squeezed to nothing is present and useless.
        XCTAssertGreaterThan(found.frame.height, 12, "\(identifier) collapsed in \(language)")
        XCTAssertGreaterThan(found.frame.width, 12, "\(identifier) collapsed in \(language)")
        let window = app.windows.firstMatch.frame
        XCTAssertLessThanOrEqual(found.frame.maxX, window.maxX + 1, "\(identifier) runs off the side in \(language)")
    }

    func testTheParkedCarInGermanAndJapanese() {
        for language in ["de", "ja"] {
            let app = launch(language)
            expect("vehicle-now-screen", in: app, timeout: 30)
            for identifier in ["vehicle-battery", "vehicle-range", "now-headline", "vehicle-location-strip", "tyre-card"] {
                assertUsable(identifier, in: app, language)
            }
        }
    }

    func testTheChargingCarInGermanAndJapanese() {
        for language in ["de", "ja"] {
            let app = launch(language, "-ui-demo-charging")
            expect("charging-hero-card", in: app, timeout: 30)
            for identifier in ["charge-completion", "live-charge-figures", "charge-forecast-chart", "charge-milestones"] {
                assertUsable(identifier, in: app, language)
            }
        }
    }

    func testTheListsAndTheInsightsInGermanAndJapanese() {
        for language in ["de", "ja"] {
            var app = launch(language, "-ui-activity")
            expect("activity-search", in: app, timeout: 30).tap()
            expect("segment-drives", in: app).tap()
            for identifier in ["segment-charges", "activity-filter", "activity-totals"] { assertUsable(identifier, in: app, language) }
            expect("activity-search-done", in: app).tap()
            scroll(to: first("drive-card-", in: app), in: app).tap()
            expect("drive-detail-screen", in: app)

            app = launch(language, "-ui-insights")
            expect("insights-screen", in: app, timeout: 30)
            for identifier in ["footprint-card", "battery-health-card", "charging-ledger-card", "driving-efficiency-card"] {
                assertUsable(identifier, in: app, language)
            }
        }
    }

    func testTheLanguageAndUnitPickersAreUsable() {
        for language in ["de", "ja"] {
            let app = launch(language)
            expect("vehicle-now-screen", in: app, timeout: 30)
            openSettings(in: app)
            for identifier in ["language-picker", "unit-picker"] { assertUsable(identifier, in: app, language) }
        }
    }
}
