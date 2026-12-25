import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest

/// Takes the README pictures from the demo.
///
/// A test rather than a manual pass: the set has to be taken again for every
/// device class and every time the pages change. Demo data is deliberate, because
/// the pictures are published and a real car's addresses must never be in them.
///
/// Skipped unless `KILOWISE_SCREENSHOT_DIR` is set, so a normal run is
/// unaffected. `.github/workflows/screenshots.yml` sets it.
@MainActor
final class ScreenshotCaptureTests: XCTestCase {
    private func directory() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["KILOWISE_SCREENSHOT_DIR"], !path.isEmpty else {
            throw XCTSkip("Set KILOWISE_SCREENSHOT_DIR to take the pictures.")
        }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        XCUIDevice.shared.orientation = UIDevice.current.userInterfaceIdiom == .pad ? .landscapeLeft : .portrait
        return url
    }

    /// The demo as the README shows it: in Chinese, like the text around the
    /// pictures, and light whatever the simulator is set to.
    private func open(_ screen: String, _ arguments: String...) -> XCUIApplication {
        let app = launch(["-ui-demo", "-appLanguage", "zh-Hans", "-app-appearance", "light"] + arguments)
        expect(screen, in: app, timeout: 30)
        return app
    }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    func testTheVehiclePage() throws {
        let directory = try directory()
        var app = open("vehicle-now-screen")
        expect("parked-hero-card", in: app)
        try capture("parked", in: directory)

        app = open("vehicle-now-screen", "-ui-demo-charging")
        expect("charge-forecast-chart", in: app)
        try capture("charging", in: directory)
        app = open("vehicle-now-screen", "-ui-demo-charging", "-ui-demo-charging-slow")
        expect("charge-completion", in: app)
        try capture("charging-ac", in: directory)

        app = open("vehicle-now-screen", "-ui-demo-driving")
        expect("hero-live-map", in: app)
        try capture("driving", in: directory, settling: 6)

        expect("hero-live-map", in: app).tap()
        expect("live-map-readout", in: app)
        try capture("live-map", in: directory, settling: 8)
    }

    func testTheLists() throws {
        let directory = try directory()
        let app = open("activity-search", "-ui-activity")
        chooseScope("all", in: app)
        XCTAssertTrue(first("drive-card-", in: app).waitForExistence(timeout: 10))
        try capture("drives", in: directory, settling: 5)

        first("drive-card-", in: app).tap()
        expect("drive-route-map", in: app, timeout: 15)
        try capture("drive-detail", in: directory, settling: 6)
        let speed = expect("telemetry-chart-speed", in: app)
        if !isPad {
            let start = speed.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -125)),
                        withVelocity: .slow, thenHoldForDuration: 0.4)
        }
        try capture("drive-changes", in: directory)
        speed.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).tap()
        expect("drive-time-clear", in: app)
        try capture("drive-selected", in: directory)
        if !isPad {
            expect("dismiss-button", in: app).tap()
            XCTAssertTrue(waitUntil { !self.element("drive-detail-screen", in: app).exists })
            XCTAssertTrue(waitUntil { self.element("activity-search", in: app).isHittable })
        }

        chooseScope("charges", in: app)
        XCTAssertTrue(first("charge-card-", in: app).waitForExistence(timeout: 10))
        expect("activity-search", in: app).tap()
        expect("activity-search-field", in: app)
        try capture("search", in: directory)
        expect("activity-search-done", in: app).tap()
        expect("activity-search", in: app)

        if !isPad { first("charge-card-", in: app).tap() }
        XCTAssertTrue(first("telemetry-chart-", in: app).waitForExistence(timeout: 15))
        try capture("charge-detail", in: directory)
    }

    func testTheInsights() throws {
        let directory = try directory()
        var app = open("insights-screen", "-ui-insights")
        choosePeriod("This year", shown: "今年", in: app)
        try capture("insights", in: directory, settling: 8)

        expect("footprint-card", in: app).tap()
        expect("footprint-screen", in: app)
        if !isPad { expect("map-drawer", in: app).tap() }
        try capture("footprint", in: directory, settling: 8)
        expect("footprint-close", in: app).tap()

        scroll(to: "battery-health-card", in: app).tap()
        expect("battery-health-screen", in: app)
        try capture("battery", in: directory)

        // Launched again rather than sent back: an iPad on its side keeps the
        // sidebar open, and the first button in a navigation bar is then the one
        // that hides the sidebar, not the one that goes back.
        app = open("insights-screen", "-ui-insights")
        choosePeriod("This year", shown: "今年", in: app)
        scroll(to: "charging-ledger-card", in: app).tap()
        expect("charging-ledger-screen", in: app)
        try capture("ledger", in: directory)
    }

    func testSettingsAndFullScreenFootprint() throws {
        let directory = try directory()
        for appearance in ["light", "dark"] {
            let app = launchInsights("-appLanguage", "zh-Hans", "-app-appearance", appearance)
            openSettings(in: app)
            expect("vehicle-archive", in: app)
            try capture("settings-\(appearance)", in: directory)
            expect("dismiss-button", in: app).tap()
            expect("footprint-card", in: app).tap()
            expect("footprint-close", in: app)
            try capture("footprint-\(appearance)", in: directory, settling: 7)
        }
    }

    /// Writes the whole screen at the device's own resolution. `settling` is how
    /// long a map is given to fetch its tiles.
    private func capture(_ name: String, in directory: URL, settling: TimeInterval = 2) throws {
        RunLoop.current.run(until: Date().addingTimeInterval(settling))
        let screenshot = XCUIScreen.main.screenshot()
        try uprightPNG(screenshot.image).write(to: directory.appendingPathComponent("\(name).png"))
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Drawn again the right way up: a landscape screenshot is the portrait pixels
    /// and a note to turn them, and a PNG does not keep the note.
    ///
    /// Written through a bitmap with no alpha channel: a screenshot has nothing
    /// transparent, and an opaque `UIGraphicsImageRenderer` still writes one.
    private func uprightPNG(_ image: UIImage) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = true
        let upright = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in image.draw(at: .zero) }
        let source = try XCTUnwrap(upright.cgImage)
        let bitmap = try XCTUnwrap(CGContext(
            data: nil, width: source.width, height: source.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        bitmap.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
        let data = NSMutableData()
        let file = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(file, try XCTUnwrap(bitmap.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(file))
        return data as Data
    }
}
