import SwiftUI

/// The one thing a screen is asking to be done.
///
/// The text takes the canvas colour rather than white: in the dark appearance the
/// blue is bright, and white on it cannot be read.
struct ProminentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .textRole(.title)
            .multilineTextAlignment(.center)
            .foregroundStyle(isEnabled ? DS.canvas : DS.textTertiary)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(
                isEnabled ? Tone.live.text : DS.track,
                in: .rect(cornerRadius: DS.insetRadius, style: .continuous)
            )
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(.rect)
    }
}

/// The other thing it could do instead.
struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .textRole(.title)
            .multilineTextAlignment(.center)
            .foregroundStyle(DS.textPrimary)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(DS.elevated, in: .rect(cornerRadius: DS.insetRadius, style: .continuous))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(.rect)
    }
}

extension ButtonStyle where Self == ProminentButtonStyle {
    static var prominent: ProminentButtonStyle { ProminentButtonStyle() }
}

extension ButtonStyle where Self == QuietButtonStyle {
    static var quiet: QuietButtonStyle { QuietButtonStyle() }
}
