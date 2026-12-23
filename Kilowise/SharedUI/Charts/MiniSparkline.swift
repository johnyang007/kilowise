import SwiftUI

/// The shape of a run of numbers, with no axis: for a row or a card, where the
/// figures beside it carry the values.
struct MiniSparkline: View {
    let values: [Double]
    var tone: Tone = .live
    /// Keep zero at the foot, for a magnitude. Otherwise the line fills the height.
    var includesZero = false
    /// Prevents tiny measurement noise from filling the full vertical height.
    var minimumSpan: Double = 0

    /// Unit-square points, left to right, with the largest value at the top.
    nonisolated static func points(_ values: [Double], includesZero: Bool, minimumSpan: Double = 0) -> [CGPoint] {
        guard values.count > 1, let top = values.max(), let bottom = values.min() else { return [] }
        let floor: Double
        let ceiling: Double
        if includesZero {
            floor = min(bottom, 0)
            ceiling = max(top, floor + max(minimumSpan, 0))
        } else if minimumSpan > 0, top - bottom < minimumSpan {
            let middle = (top + bottom) / 2
            floor = middle - minimumSpan / 2
            ceiling = middle + minimumSpan / 2
        } else {
            floor = bottom
            ceiling = top
        }
        let span = ceiling - floor
        return values.enumerated().map { index, value in
            CGPoint(
                x: Double(index) / Double(values.count - 1),
                y: span > 0 ? 1 - (value - floor) / span : 0.5
            )
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let inset: CGFloat = 1.5
            let size = CGSize(width: proxy.size.width - inset * 2, height: proxy.size.height - inset * 2)
            let points = Self.points(values, includesZero: includesZero, minimumSpan: minimumSpan).map {
                CGPoint(x: inset + $0.x * size.width, y: inset + $0.y * size.height)
            }
            ZStack {
                Path { path in
                    guard let first = points.first, let last = points.last else { return }
                    path.addLines(points)
                    path.addLine(to: CGPoint(x: last.x, y: proxy.size.height))
                    path.addLine(to: CGPoint(x: first.x, y: proxy.size.height))
                    path.closeSubpath()
                }
                .fill(tone.fill.opacity(0.12))
                Path { $0.addLines(points) }
                    .stroke(tone.fill, style: .init(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
        }
        .accessibilityHidden(true)
    }
}
