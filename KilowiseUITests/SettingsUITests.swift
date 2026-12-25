import XCTest

@MainActor
final class SettingsUITests: XCTestCase {
    func testSettingsSectionsAndNavigation() {
        let app = launchDemo()
        openSettings(in: app)
        expect("connect-real-server", in: app)
        expect("leave-demo", in: app)
        XCTAssertFalse(element("server-settings", in: app).exists)
        XCTAssertFalse(element("erase-everything", in: app).exists)

        // Follow the sections from top to bottom. Pulling down at the top dismisses this sheet.
        scroll(to: "live-charts-settings", in: app).tap()
        expect("live-chart-settings", in: app)
        expect("live-chart-toggle-speed", in: app)
        expect("live-chart-window", in: app)
        goBack(in: app)

        scroll(to: "vehicle-archive", in: app).tap()
        expect("vehicle-archive-screen", in: app)
        scroll(to: "vehicle-specification", in: app).tap()
        expect("specification-capacity-field", in: app)
        goBack(in: app)
        scroll(to: "software-updates", in: app).tap()
        expect("software-timeline-screen", in: app)
        expect("software-version-timeline", in: app)
        goBack(in: app)
        goBack(in: app)

        expect("settings-screen", in: app)
        scroll(to: "privacy-settings", in: app).tap()
        expect("privacy-screen", in: app)
        goBack(in: app)

        scroll(to: "about-settings", in: app).tap()
        expect("about-screen", in: app)
        goBack(in: app)

        scroll(to: "settings-version", in: app)
        XCTAssertFalse(element("server-settings", in: app).exists)
        XCTAssertFalse(element("erase-everything", in: app).exists)

        expect("dismiss-button", in: app).tap()
        XCTAssertTrue(waitUntil { !self.element("settings-screen", in: app).exists })

        // Settings also opens from another tab and offers connecting a real server.
        openTab("Insights", in: app)
        openSettings(in: app)
        expect("connect-real-server", in: app).tap()
        expect("connection-url", in: app)
        expect("test-connection", in: app)
    }

    func testSwitchingVehiclesRemainsAvailableAfterSettings() {
        let app = launchDemo("-ui-demo-two-cars")
        openSettings(in: app)
        expect("dismiss-button", in: app).tap()
        expect("vehicle-switcher-button", in: app).tap()
        expect("vehicle-option-2", in: app)
        expect("dismiss-button", in: app).tap()
        expect("vehicle-name", in: app)
    }
}
