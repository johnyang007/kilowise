import SwiftUI

/// A colour with a value for each appearance.
///
/// Kept as numbers rather than as asset-catalogue entries so a unit test can do
/// the contrast arithmetic on exactly what ships.
struct ColorToken: Hashable, Sendable {
    let dark: UInt32
    let light: UInt32
    var darkOpacity: Double = 1
    var lightOpacity: Double = 1

    var color: Color {
        let token = self
        return Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(hex: token.dark, opacity: token.darkOpacity)
                : UIColor(hex: token.light, opacity: token.lightOpacity)
        })
    }
}

private extension UIColor {
    convenience init(hex: UInt32, opacity: Double) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: opacity
        )
    }
}

/// Two opaque stops for an activity card so white text stays legible where cards overlap.
struct CardGradient: Hashable, Sendable {
    let start: ColorToken
    let end: ColorToken

    var colors: [Color] { [start.color, end.color] }
}

/// The raw palette. `docs/design-system.md` explains it; this is where it lives.
enum Palette {
    static let canvas = ColorToken(dark: 0x000000, light: 0xF4F5F6)
    static let surfacePrimary = ColorToken(dark: 0x121316, light: 0xFFFFFF)
    static let surfaceElevated = ColorToken(dark: 0x1B1D22, light: 0xEEF1F5)
    static let surfaceTrack = ColorToken(dark: 0x252830, light: 0xE2E8F0)
    static let hairline = ColorToken(dark: 0xFFFFFF, light: 0x16171B, darkOpacity: 0.12, lightOpacity: 0.10)
    static let textPrimary = ColorToken(dark: 0xF8FAFC, light: 0x16171B)
    static let textSecondary = ColorToken(dark: 0x94A3B8, light: 0x53565F)
    static let textTertiary = ColorToken(dark: 0x8491A5, light: 0x60636D)

    static let chargeGreenFill = ColorToken(dark: 0x30D158, light: 0x16A34A)
    static let chargeGreenText = ColorToken(dark: 0x30D158, light: 0x166534)
    static let electricBlueFill = ColorToken(dark: 0x52C8FF, light: 0x0080FF)
    static let electricBlueText = ColorToken(dark: 0x52C8FF, light: 0x005BD8)

    // Opaque stops keep the white trip details legible even where cards overlap.
    // Drives rotate through six Wallet-style hues that reserve green for AC charging,
    // amber for DC fast charging and red for real alerts.
    static let driveCards: [CardGradient] = [
        CardGradient(
            start: ColorToken(dark: 0x1955CF, light: 0x1559EC),
            end: ColorToken(dark: 0x006BB5, light: 0x0075C9)
        ),
        CardGradient(
            start: ColorToken(dark: 0x5D2BC2, light: 0x6D35DE),
            end: ColorToken(dark: 0x7D2AB3, light: 0x9132CC)
        ),
        CardGradient(
            start: ColorToken(dark: 0x0A5775, light: 0x0B6487),
            end: ColorToken(dark: 0x086885, light: 0x097899)
        ),
        CardGradient(
            start: ColorToken(dark: 0x313C4D, light: 0x3D495C),
            end: ColorToken(dark: 0x455266, light: 0x526075)
        ),
        CardGradient(
            start: ColorToken(dark: 0x3433A8, light: 0x3D3CC2),
            end: ColorToken(dark: 0x4746C2, light: 0x5352DB)
        ),
        CardGradient(
            start: ColorToken(dark: 0x842070, light: 0x9A2682),
            end: ColorToken(dark: 0x9C257A, light: 0xB32B8D)
        )
    ]
    static let driveCardStart = driveCards[0].start
    static let driveCardEnd = driveCards[0].end

    static let chargeCards: [CardGradient] = [
        CardGradient(
            start: ColorToken(dark: 0x0C5F36, light: 0x0E6E3F),
            end: ColorToken(dark: 0x116E41, light: 0x14804B)
        ),
        CardGradient(
            start: ColorToken(dark: 0x164B29, light: 0x1C5932),
            end: ColorToken(dark: 0x205E36, light: 0x276E3F)
        )
    ]
    static let fastChargeCards: [CardGradient] = [
        CardGradient(
            start: ColorToken(dark: 0x91400A, light: 0xA3480C),
            end: ColorToken(dark: 0xA34C0D, light: 0xB4550E)
        ),
        CardGradient(
            start: ColorToken(dark: 0x6D410D, light: 0x7D4B10),
            end: ColorToken(dark: 0x804E11, light: 0x915A14)
        )
    ]

    static let superchargeAmberFill = ColorToken(dark: 0xFF9F0A, light: 0xD97706)
    static let superchargeAmberText = ColorToken(dark: 0xFF9F0A, light: 0x92400E)
    static let alertRedFill = ColorToken(dark: 0xFF5147, light: 0xDC2626)
    static let alertRedText = ColorToken(dark: 0xFF5147, light: 0xB91C1C)
}

/// What a colour means. Each meaning has a fill and a text colour, because the
/// fill that reads well as a bar is too pale to read as a word on white.
enum Tone: String, CaseIterable, Sendable {
    /// Charging, home charging, a healthy pack, regenerated energy.
    case charge
    /// Driving, tracks on a map, and anything that responds to a tap.
    case live
    /// Fast charging, Sentry, a tyre warning.
    case fast
    /// A real alert: low battery, an unlocked car.
    case alert
    case neutral

    var fillToken: ColorToken {
        switch self {
        case .charge: Palette.chargeGreenFill
        case .live: Palette.electricBlueFill
        case .fast: Palette.superchargeAmberFill
        case .alert: Palette.alertRedFill
        case .neutral: Palette.textSecondary
        }
    }

    var textToken: ColorToken {
        switch self {
        case .charge: Palette.chargeGreenText
        case .live: Palette.electricBlueText
        case .fast: Palette.superchargeAmberText
        case .alert: Palette.alertRedText
        case .neutral: Palette.textSecondary
        }
    }

    var fill: Color { fillToken.color }
    var text: Color { textToken.color }
    /// The tint behind a pill, at the opacity the contrast test is run at.
    var wash: Color { fill.opacity(Tone.washOpacity) }

    static let washOpacity = 0.12
}

/// Colours, geometry and motion used by every screen.
enum DS {
    static let canvas = Palette.canvas.color
    static let surface = Palette.surfacePrimary.color
    static let elevated = Palette.surfaceElevated.color
    static let track = Palette.surfaceTrack.color
    static let hairline = Palette.hairline.color
    static let textPrimary = Palette.textPrimary.color
    static let textSecondary = Palette.textSecondary.color
    static let textTertiary = Palette.textTertiary.color

    static let cardRadius: CGFloat = 26
    static let insetRadius: CGFloat = 16
    static let pagePadding: CGFloat = 20
    static let cardSpacing: CGFloat = 12
    static let cardPadding: CGFloat = 16

    /// At or above this width a page lays itself out in two columns. Measured on
    /// the container, never inferred from the device: an iPad window can be any
    /// width its owner drags it to.
    static let wideLayoutWidth: CGFloat = 780
    static let readableWidth: CGFloat = 720
    static let wideReadableWidth: CGFloat = 1_120

    static let numberAnimation = Animation.snappy(duration: 0.35)
    static let stateAnimation = Animation.spring(response: 0.42, dampingFraction: 0.86)
}

/// The type scale. Sizes are the values at the default text size; each follows a
/// system text style from there, so nothing is fixed.
enum TextRole: CaseIterable, Sendable {
    /// The speedometer, read from an arm's length.
    case speed
    /// The one number a page is about.
    case hero
    /// The sentence a root page opens with, and the one a detail page does.
    case headline, pageTitle
    /// The sentence a section opens with.
    case conclusion
    case reading, metric, title, body, caption, micro

    var size: CGFloat {
        switch self {
        case .speed: 84
        case .hero: 52
        case .headline: 27
        case .pageTitle: 28
        case .conclusion: 21
        case .reading: 34
        case .metric: 19
        case .title: 16
        case .body: 16
        case .caption: 13
        case .micro: 11
        }
    }

    var weight: Font.Weight {
        switch self {
        case .speed, .hero, .headline, .pageTitle, .conclusion, .reading: .bold
        case .metric, .title, .micro: .semibold
        case .body, .caption: .medium
        }
    }

    var style: Font.TextStyle {
        switch self {
        case .speed, .hero, .reading, .headline: .largeTitle
        case .pageTitle: .title
        case .conclusion: .title3
        case .metric: .title3
        case .title: .headline
        case .body: .subheadline
        case .caption: .footnote
        case .micro: .caption2
        }
    }

    var tracking: CGFloat {
        switch self {
        case .speed: -3
        case .hero: -2
        case .headline, .reading: -0.6
        case .pageTitle: -0.5
        case .conclusion: -0.3
        case .metric, .title, .body, .caption: 0
        case .micro: 0.3
        }
    }
}

private struct TextRoleModifier: ViewModifier {
    let role: TextRole
    @ScaledMetric private var size: CGFloat

    init(role: TextRole) {
        self.role = role
        _size = ScaledMetric(wrappedValue: role.size, relativeTo: role.style)
    }

    func body(content: Content) -> some View {
        content
            .font(.system(size: size, weight: role.weight).monospacedDigit())
            .tracking(role.tracking)
    }
}

/// Rolls a changing number, or swaps it plainly when motion is reduced.
private struct RollingNumber<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let value: Value

    func body(content: Content) -> some View {
        content
            .contentTransition(reduceMotion ? .identity : .numericText())
            .animation(reduceMotion ? nil : DS.numberAnimation, value: value)
    }
}

extension View {
    func textRole(_ role: TextRole) -> some View { modifier(TextRoleModifier(role: role)) }

    func rollingNumber<Value: Equatable>(_ value: Value) -> some View {
        modifier(RollingNumber(value: value))
    }
}
