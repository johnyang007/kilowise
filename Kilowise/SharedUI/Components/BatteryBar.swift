import SwiftUI

/// How full the pack is, with a notch where charging will stop.
struct BatteryBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    /// 0...1. Nil draws an empty track: an unknown level is not an empty one.
    let level: Double?
    var limit: Double?
    var tone: Tone = .neutral
    /// Runs a band of light along the filled part while energy is going in.
    var isFlowing = false
    @ScaledMetric private var height: CGFloat

    @State private var isVisible = false

    init(
        level: Double?,
        limit: Double? = nil,
        tone: Tone = .neutral,
        isFlowing: Bool = false,
        height: CGFloat = 14
    ) {
        self.level = level
        self.limit = limit
        self.tone = tone
        self.isFlowing = isFlowing
        _height = ScaledMetric(wrappedValue: height, relativeTo: .body)
    }

    nonisolated static func tone(level: Double?, isCharging: Bool, isFast: Bool = false) -> Tone {
        if isCharging { return isFast ? .fast : .charge }
        guard let level else { return .neutral }
        if level <= 0.1 { return .alert }
        return level <= 0.2 ? .fast : .charge
    }

    private var flows: Bool { isFlowing && isVisible && !reduceMotion && scenePhase == .active }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let filled = width * min(max(level ?? 0, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(DS.track)
                Capsule()
                    .fill(tone.fill)
                    .frame(width: max(filled, level == nil ? 0 : height))
                    .overlay { if flows { sheen(width: filled) } }
                    .clipShape(.capsule)
                    .opacity(level == nil ? 0 : 1)
                    .animation(reduceMotion ? nil : DS.numberAnimation, value: filled)
                if let limit, limit > 0, limit < 1 {
                    Capsule()
                        .fill(DS.textPrimary)
                        .frame(width: 2, height: height + 6)
                        .offset(x: width * limit - 1)
                }
            }
            .frame(height: height)
            .frame(maxHeight: .infinity)
        }
        .frame(height: height + 6)
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
        .accessibilityHidden(true)
    }

    private func sheen(width: CGFloat) -> some View {
        LinearGradient(colors: [.clear, .white.opacity(0.45), .clear], startPoint: .leading, endPoint: .trailing)
            .frame(width: 70)
            .phaseAnimator([false, true]) { band, isAcross in
                band.offset(x: isAcross ? width / 2 + 50 : -width / 2 - 50)
            } animation: { isAcross in
                isAcross ? .linear(duration: 2.2) : .linear(duration: 0.01)
            }
    }
}
