import XCTest

/// What every UI test here needs: the demo, a way to find things by name, and a
/// way to bring them on screen.
///
/// Elements are looked up by identifier and whatever type they turn out to be.
/// A card that becomes a button is the same card to a reader, and should be to a
/// test.
@MainActor
extension XCTestCase {
    @discardableResult
    func launch(_ arguments: [String]) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        return app
    }

    /// The generated demo, opened on the Vehicle page.
    func launchDemo(_ arguments: String..., file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        let app = launch(["-ui-demo"] + arguments)
        expect("vehicle-now-screen", in: app, timeout: 30, "The demo opens on the Vehicle page", file: file, line: line)
        return app
    }

    func launchActivity(_ arguments: String..., file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        let app = launch(["-ui-demo", "-ui-activity"] + arguments)
        expect("activity-search", in: app, timeout: 30, file: file, line: line)
        chooseScope("drives", in: app)
        expect("drive-history-screen", in: app, file: file, line: line)
        return app
    }

    func chooseScope(_ scope: String, in app: XCUIApplication) {
        if !element("activity-search-done", in: app).exists { expect("activity-search", in: app).tap() }
        expect("segment-\(scope)", in: app).tap()
        expect("activity-search-done", in: app).tap()
        expect("activity-search", in: app)
    }

    /// `shown` is the title as the app writes it, when it is not running in English.
    func choosePeriod(_ title: String, shown: String? = nil, in app: XCUIApplication) {
        let menu = expect("insights-period", in: app)
        menu.tap()
        let period = ["This year": "year", "30 days": "month", "Past year": "pastYear"][title]!
        expect("period-\(period)", in: app).tap()
        XCTAssertTrue(waitUntil { (menu.value as? String)?.contains(shown ?? title) == true })
    }

    func launchInsights(_ arguments: String..., file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        let app = launch(["-ui-demo", "-ui-insights"] + arguments)
        expect("insights-screen", in: app, timeout: 30, "The demo opens on the Insights page", file: file, line: line)
        return app
    }

    func element(_ identifier: String, in app: XCUIElement) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// The first element whose identifier starts this way: one row of a list.
    func first(_ prefix: String, in app: XCUIElement) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
            .firstMatch
    }

    func labelled(_ text: String, in app: XCUIElement) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    @discardableResult
    func expect(
        _ identifier: String, in app: XCUIElement, timeout: TimeInterval = 10, _ message: String = "",
        file: StaticString = #filePath, line: UInt = #line
    ) -> XCUIElement {
        let found = element(identifier, in: app)
        XCTAssertTrue(found.waitForExistence(timeout: timeout), "\(identifier) is missing. \(message)", file: file, line: line)
        return found
    }

    /// Scrolls until the element is laid out and, unless it is only a container,
    /// can be touched. A container is never hittable itself, even when everything
    /// inside it is on screen.
    @discardableResult
    func scroll(
        to element: XCUIElement, in app: XCUIApplication, isContainer: Bool = false, swipes: Int = 14,
        file: StaticString = #filePath, line: UInt = #line
    ) -> XCUIElement {
        for _ in 0..<swipes {
            if element.exists, isContainer || element.isHittable { return element }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(element.exists && (isContainer || element.isHittable), "Not reachable by scrolling: \(element)", file: file, line: line)
        return element
    }

    @discardableResult
    func scroll(
        to identifier: String, in app: XCUIApplication, isContainer: Bool = false,
        file: StaticString = #filePath, line: UInt = #line
    ) -> XCUIElement {
        scroll(to: element(identifier, in: app), in: app, isContainer: isContainer, file: file, line: line)
    }

    /// Scrolls until none of the element is off screen or behind the tab bar. The
    /// bar floats over the page, so something can count as hittable by its top edge
    /// while a press on its middle lands on a tab.
    @discardableResult
    func scrollClear(
        to identifier: String, in app: XCUIApplication, swipes: Int = 6,
        file: StaticString = #filePath, line: UInt = #line
    ) -> XCUIElement {
        let found = scroll(to: identifier, in: app, file: file, line: line)
        let bar = element("shell-tabs", in: app)
        let window = app.windows.firstMatch.frame
        let floor = bar.exists && bar.frame.midY > window.midY ? bar.frame.minY : window.maxY
        for _ in 0..<swipes where found.frame.maxY > floor { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(found.frame.maxY <= floor && found.isHittable, "\(identifier) is not clear of the tab bar", file: file, line: line)
        return found
    }

    func waitUntil(_ timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return condition()
    }

    func openTab(_ name: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        expect("tab-\(name.lowercased())", in: app, file: file, line: line).tap()
    }

    func openSettings(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        expect("open-settings", in: app, file: file, line: line).tap()
        expect("settings-screen", in: app, file: file, line: line)
    }

    /// A stationary header alone would also pass if scrolling were broken.
    func assertPinnedHeader(
        _ identifier: String, above content: XCUIElement, in app: XCUIApplication,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let header = expect(identifier, in: app, file: file, line: line)
        let settings = expect("open-settings", in: app, file: file, line: line)
        let headerY = header.frame.minY
        let settingsY = settings.frame.minY
        XCTAssertTrue(content.exists, file: file, line: line)
        let start = content.frame.minY
        app.swipeUp(velocity: .slow)
        XCTAssertTrue(waitUntil { !content.exists || content.frame.minY < start - 10 }, file: file, line: line)
        XCTAssertEqual(header.frame.minY, headerY, accuracy: 1, file: file, line: line)
        XCTAssertEqual(settings.frame.minY, settingsY, accuracy: 1, file: file, line: line)
        XCTAssertTrue(settings.isHittable, file: file, line: line)
    }

    func goBack(in app: XCUIApplication) { app.navigationBars.buttons.firstMatch.tap() }

    /// The system share sheet lives in another process, so its appearance is the
    /// only proof there is that something was handed to it.
    func expectShareSheet(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let appeared = waitUntil(25) {
            app.otherElements["ActivityListView"].exists || app.buttons["Copy"].exists || app.cells["Copy"].exists
        }
        XCTAssertTrue(appeared, "The share sheet should open", file: file, line: line)
    }
}
