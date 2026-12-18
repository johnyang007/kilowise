import XCTest

@MainActor
final class OnboardingUITests: XCTestCase {
    func testTheFirstScreenOffersAServerAndTheDemo() {
        let app = launch(["-ui-onboarding"])
        expect("configure-server", in: app, timeout: 20)
        expect("explore-demo", in: app).tap()
        expect("vehicle-now-screen", in: app, timeout: 20, "The demo needs no server")
        expect("demo-banner", in: app, "And says that it is a demo")
    }

    func testTheServerStepCanBeLeftAgain() {
        let app = launch(["-ui-onboarding"])
        expect("configure-server", in: app, timeout: 20).tap()
        expect("connection-url", in: app)
        expect("onboarding-back", in: app).tap()
        expect("explore-demo", in: app)
    }

    /// The seconds between adding a server and its history arriving.
    func testTheFirstSyncShowsWhatItHasReadSoFar() {
        let app = launch(["-ui-preparing"])
        expect("preparing-screen", in: app, timeout: 20)
        XCTAssertTrue(labelled("412", in: app).exists, "The drives read so far are counted on screen")
    }
}
