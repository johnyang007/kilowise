import XCTest

@MainActor
final class OnboardingUITests: XCTestCase {
    func testTheFirstScreenOffersAServerAndTheDemo() {
        let app = launch(["-ui-onboarding"])
        expect("connection-url", in: app, timeout: 20)
        expect("explore-demo", in: app).tap()
        expect("vehicle-now-screen", in: app, timeout: 20, "The demo needs no server")
        expect("demo-banner", in: app, "And says that it is a demo")
    }

    func testSavingRequiresVerification() {
        let app = launch(["-ui-onboarding"])
        let url = expect("connection-url", in: app, timeout: 20)
        let test = expect("test-connection", in: app)
        XCTAssertFalse(test.isEnabled)
        url.tap()
        url.typeText("https://example.com")
        XCTAssertTrue(waitUntil { test.isEnabled })
        XCTAssertFalse(element("save-profile", in: app).isEnabled)
    }

    /// The seconds between adding a server and its history arriving.
    func testTheFirstSyncShowsWhatItHasReadSoFar() {
        let app = launch(["-ui-preparing"])
        expect("preparing-screen", in: app, timeout: 20)
        XCTAssertTrue(labelled("412", in: app).exists, "The drives read so far are counted on screen")
    }
}
