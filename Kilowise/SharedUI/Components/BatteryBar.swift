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
    /// Striped rather than solid: the level is what it was, not what it is.
    var isStale = false
    @ScaledMetric private var height: CGFloat

    @State private var isVisible = false

    init(
        level: Double?,
        limit: Double? = nil,
        tone: Tone = .neutral,
        isFlowing: Bool = false,
        isStale: Bool = false,
        height: CGFloat = 10
    ) {
        self.level = level
        self.limit = limit
        self.tone = tone
        self.isFlowing = isFlowing
        self.isStale = isStale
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
                    .fill(isStale ? DS.track : tone.fill)
                    .frame(width: max(filled, level == nil ? 0 : height))
                    .overlay { if isStale { Stripes().fill(DS.textTertiary) } }
                    .overlay { if flows { sheen(width: filled) } }
                    .clipShape(.capsule)
                    .opacity(level == nil ? 0 : 1)
                    .animation(reduceMotion ? nil : DS.numberAnimation, value: filled)
            }
            .frame(height: height)
            // An overlay, not a layer of the stack: the notch is taller than the
            // bar, and inside the stack it would stretch the bar to its height.
            .overlay(alignment: .leading) {
                if let limit, limit > 0, limit < 1 {
                    Capsule()
                        .fill(DS.textPrimary)
                        .frame(width: 2, height: height + 8)
                        .offset(x: width * limit - 1)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: height + 8)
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

/// Slanted bands across whatever they are drawn in.
struct Stripes: Shape {
    var band: CGFloat = 5

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let slant = rect.height * 0.6
        for x in stride(from: -slant, to: rect.width + slant, by: band * 2) {
            path.move(to: CGPoint(x: rect.minX + x, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX + x + slant, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX + x + slant + band, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX + x + band, y: rect.maxY))
            path.closeSubpath()
        }
        return path
    }
}
