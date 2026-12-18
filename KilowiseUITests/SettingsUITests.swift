import XCTest

@MainActor
final class SettingsUITests: XCTestCase {
    func testSettingsOpenFromEveryTabAndClose() {
        let app = launchDemo()
        for tab in ["Vehicle", "Activity", "Insights"] {
            openTab(tab, in: app)
            openSettings(in: app)
            expect("dismiss-button", in: app).tap()
            XCTAssertTrue(waitUntil { !self.element("settings-screen", in: app).exists })
        }
    }

    func testTheVehicleFileLeadsToItsRatingAndItsSoftware() {
        let app = launchDemo()
        openSettings(in: app)
        expect("vehicle-archive", in: app).tap()
        expect("vehicle-archive-screen", in: app)

        scroll(to: "vehicle-specification", in: app).tap()
        expect("specification-capacity-field", in: app)
        goBack(in: app)

        scroll(to: "software-updates", in: app).tap()
        expect("software-timeline-screen", in: app)
        expect("software-version-timeline", in: app)
    }

    func testTheLiveChartsAreChosenHere() {
        let app = launchDemo()
        openSettings(in: app)
        scroll(to: "live-charts-settings", in: app).tap()
        expect("live-chart-settings", in: app)
        expect("live-chart-toggle-speed", in: app)
        expect("live-chart-window", in: app)
    }

    func testPrivacyAndAboutOpen() {
        let app = launchDemo()
        openSettings(in: app)
        scroll(to: "privacy-settings", in: app).tap()
        expect("privacy-screen", in: app)
        goBack(in: app)
        scroll(to: "about-settings", in: app).tap()
        expect("about-screen", in: app)
    }

    /// The demo has no server, so nothing about servers, about browsers signed in
    /// to one, or about erasing what came from one is offered.
    func testTheDemoOffersAServerInsteadOfSettingsForOne() {
        let app = launchDemo()
        openSettings(in: app)
        expect("connect-real-server", in: app)
        expect("leave-demo", in: app)
        for _ in 0..<5 {
            for identifier in ["server-settings", "paired-browsers-settings", "erase-everything"] {
                XCTAssertFalse(element(identifier, in: app).exists, "\(identifier) has nothing to act on in the demo")
            }
            app.swipeUp()
        }
        XCTAssertTrue(element("settings-version", in: app).exists, "That was the whole page")
    }

    func testAServerCanBeConnectedFromTheDemo() {
        let app = launchDemo()
        openSettings(in: app)
        expect("connect-real-server", in: app).tap()
        expect("connection-url", in: app)
        expect("test-connection", in: app)
    }

    func testVehicleSwitcherStyleCanBeChangedInSettings() {
        let app = launchDemo("-ui-demo-two-cars")
        expect("vehicle-switcher-button", in: app)

        openSettings(in: app)
        scroll(to: "vehicle-switcher-picker", in: app).tap()
        let horizontal = labelled("Horizontal bar", in: app)
        XCTAssertTrue(horizontal.waitForExistence(timeout: 5))
        horizontal.tap()
        expect("dismiss-button", in: app).tap()

        expect("vehicle-tab-1", in: app)
        expect("vehicle-tab-2", in: app)

        // Restore the default style so later UI tests start from a clean slate.
        openSettings(in: app)
        scroll(to: "vehicle-switcher-picker", in: app).tap()
        let menuAndSwipe = labelled("Menu & swipe", in: app)
        XCTAssertTrue(menuAndSwipe.waitForExistence(timeout: 5))
        menuAndSwipe.tap()
        expect("dismiss-button", in: app).tap()

        expect("vehicle-switcher-button", in: app)
    }
}
