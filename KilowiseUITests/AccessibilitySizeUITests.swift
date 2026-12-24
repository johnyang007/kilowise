import XCTest

/// German runs longer than English and Japanese sets taller. At accessibility
/// sizes both meet a layout designed around neither.
@MainActor
final class AccessibilitySizeUITests: XCTestCase {
    private static let size = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]

    private func launch(_ language: String, _ arguments: String...) -> XCUIApplication {
        let app = launch(["-ui-demo", "-appLanguage", language] + Self.size + arguments)
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30))
        return app
    }

    private func assertUsable(_ identifier: String, in app: XCUIApplication, _ language: String) {
        let found = scroll(to: identifier, in: app, isContainer: true)
        XCTAssertGreaterThan(found.frame.height, 12, "\(identifier) collapsed in \(language)")
        XCTAssertGreaterThan(found.frame.width, 12, "\(identifier) collapsed in \(language)")
        let window = app.windows.firstMatch.frame
        XCTAssertLessThanOrEqual(found.frame.maxX, window.maxX + 1, "\(identifier) runs off the side in \(language)")
    }

    func testGermanAccessibilityXLAcrossMainPages() {
        let app = launch("de")
        expect("vehicle-now-screen", in: app, timeout: 30)
        openSettings(in: app)
        for identifier in ["language-picker", "unit-picker"] { assertUsable(identifier, in: app, "de") }
        expect("dismiss-button", in: app).tap()
        expect("vehicle-now-screen", in: app)

        for identifier in ["vehicle-battery", "vehicle-range", "now-headline", "vehicle-location-strip", "tyre-card"] {
            assertUsable(identifier, in: app, "de")
        }
        assertPinnedHeader("vehicle-header", above: expect("now-headline", in: app), in: app)

        openTab("Activity", in: app)
        expect("activity-search", in: app, timeout: 30)
        assertUsable("activity-totals", in: app, "de")

        openTab("Insights", in: app)
        expect("insights-screen", in: app, timeout: 30)
        for identifier in ["footprint-card", "battery-health-card", "charging-ledger-card", "driving-efficiency-card"] {
            assertUsable(identifier, in: app, "de")
        }
    }

    func testJapaneseAccessibilityXLWhileCharging() {
        let app = launch("ja", "-ui-demo-charging")
        expect("charging-hero-card", in: app, timeout: 30)
        for identifier in ["charge-completion", "live-charge-figures", "charge-forecast-chart", "charge-milestones"] {
            assertUsable(identifier, in: app, "ja")
        }
        assertPinnedHeader("vehicle-header", above: expect("charge-completion", in: app), in: app)
    }
}
