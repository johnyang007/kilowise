import XCTest
@testable import Kilowise

/// Contrast, worked out on the numbers that ship rather than judged by eye.
final class DesignTokenTests: XCTestCase {
    private enum Appearance: CaseIterable { case dark, light }

    private func channels(_ token: ColorToken, _ appearance: Appearance) -> [Double] {
        let hex = appearance == .dark ? token.dark : token.light
        return [16, 8, 0].map { Double((hex >> UInt32($0)) & 0xFF) / 255 }
    }

    private func blend(_ top: [Double], over bottom: [Double], opacity: Double) -> [Double] {
        zip(top, bottom).map { $0 * opacity + $1 * (1 - opacity) }
    }

    private func luminance(_ rgb: [Double]) -> Double {
        let linear = rgb.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }

    private func contrast(_ first: [Double], _ second: [Double]) -> Double {
        let values = [luminance(first), luminance(second)].sorted()
        return (values[1] + 0.05) / (values[0] + 0.05)
    }

    private let surfaces: [(String, ColorToken)] = [
        ("canvas", Palette.canvas),
        ("surfacePrimary", Palette.surfacePrimary),
        ("surfaceElevated", Palette.surfaceElevated)
    ]

    func testContrastArithmeticAgreesWithAKnownPair() {
        XCTAssertEqual(contrast([0, 0, 0], [1, 1, 1]), 21, accuracy: 0.01)
    }

    func testTextIsReadableOnEverySurface() {
        let texts: [(String, ColorToken)] = [
            ("textPrimary", Palette.textPrimary),
            ("textSecondary", Palette.textSecondary),
            ("textTertiary", Palette.textTertiary)
        ] + Tone.allCases.map { ("\($0.rawValue) text", $0.textToken) }

        for appearance in Appearance.allCases {
            for (textName, text) in texts {
                for (surfaceName, surface) in surfaces {
                    let ratio = contrast(channels(text, appearance), channels(surface, appearance))
                    XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(textName) on \(surfaceName), \(appearance)")
                }
            }
        }
    }

    func testPillTextIsReadableOnItsOwnWash() {
        for appearance in Appearance.allCases {
            for tone in Tone.allCases {
                for (surfaceName, surface) in surfaces {
                    let wash = blend(
                        channels(tone.fillToken, appearance),
                        over: channels(surface, appearance),
                        opacity: Tone.washOpacity
                    )
                    let ratio = contrast(channels(tone.textToken, appearance), wash)
                    XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(tone.rawValue) pill on \(surfaceName), \(appearance)")
                }
            }
        }
    }

    /// The main button is canvas-coloured text on the interaction colour.
    func testTheMainButtonCanBeRead() {
        for appearance in Appearance.allCases {
            let ratio = contrast(
                channels(Palette.canvas, appearance), channels(Tone.live.textToken, appearance)
            )
            XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(appearance)")
        }
    }

    func testDrivingCardGradientKeepsWhiteLabelsReadable() {
        for appearance in Appearance.allCases {
            for stop in [Palette.driveCardStart, Palette.driveCardEnd] {
                XCTAssertGreaterThanOrEqual(contrast([1, 1, 1], channels(stop, appearance)), 4.5)
            }
        }
    }

    func testDrivingBarIsVisibleAgainstItsTrack() {
        for appearance in Appearance.allCases {
            let ratio = contrast(channels(Tone.live.fillToken, appearance), channels(Palette.surfaceTrack, appearance))
            XCTAssertGreaterThanOrEqual(ratio, 3)
        }
    }

    /// Bars and lines are graphics, which need 3:1 rather than 4.5:1.
    func testFillsStandOutFromTheCardTheySitOn() {
        for appearance in Appearance.allCases {
            for tone in Tone.allCases {
                let ratio = contrast(
                    channels(tone.fillToken, appearance),
                    channels(Palette.surfacePrimary, appearance)
                )
                XCTAssertGreaterThanOrEqual(ratio, 3, "\(tone.rawValue) fill, \(appearance)")
            }
        }
    }
}
