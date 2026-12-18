import SwiftUI

/// A state, in a capsule. The symbol is there so the colour is never the only
/// thing that says it.
struct StatusPill: View {
    @Environment(\.locale) private var locale
    let text: String
    var symbol: String?
    var tone: Tone = .neutral

    var body: some View {
        HStack(spacing: 5) {
            if let symbol {
                Image(systemName: symbol).accessibilityHidden(true)
            }
            Text(locale.appString(text))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .textRole(.micro)
        .foregroundStyle(tone.text)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(tone.wash, in: .capsule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(locale.appString(text))
    }
}

/// The breathing dot beside a connected car.
///
/// Breathes only while it is on screen and the app is in front; a repeating
/// animation left running behind a lock screen is battery spent on nobody.
struct LiveDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var isVisible = false
    var tone: Tone = .charge
    var size: CGFloat = 8

    private var breathes: Bool { isVisible && !reduceMotion && scenePhase == .active }

    var body: some View {
        Circle()
            .fill(tone.fill)
            .frame(width: size, height: size)
            .background {
                if breathes {
                    Circle()
                        .fill(tone.fill)
                        .phaseAnimator([false, true]) { dot, isExpanded in
                            dot.scaleEffect(isExpanded ? 2.2 : 1).opacity(isExpanded ? 0 : 0.5)
                        } animation: { isExpanded in
                            isExpanded ? .easeOut(duration: 1.6) : .linear(duration: 0.01)
                        }
                }
            }
            .onAppear { isVisible = true }
            .onDisappear { isVisible = false }
            .accessibilityHidden(true)
    }
}
