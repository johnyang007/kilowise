import Charts
import SwiftUI

/// Whether a chart's value axis has to include zero.
///
/// A magnitude — speed, power, energy, distance — is read against zero, so the
/// axis keeps it and an area fill under the line means something. For a reading
/// where zero is not a meaningful floor, anchoring there spends the plot on a
/// range the data never visits: a pack that sits at 400 V, an elevation of 15 m,
/// or an outside temperature of 18 °C all collapse to a flat line against zero.
enum ChartBaseline: Sendable {
    /// Keep zero on the axis and fill the area beneath the line.
    case zero
    /// Frame the observed range instead, and draw the line alone.
    case focused
}

/// A padded domain over the observed values, for `ChartBaseline.focused`.
///
/// Returns nil when there is nothing to frame, which leaves the automatic domain
/// in place rather than inventing one.
func focusedChartDomain(for values: [Double]) -> ClosedRange<Double>? {
    guard let low = values.min(), let high = values.max() else { return nil }
    guard high > low else {
        // A constant series still needs a visible band, or the line lands on the
        // axis edge and reads as missing data.
        let padding = max(abs(low) * 0.01, 0.5)
        return (low - padding)...(high + padding)
    }
    let padding = (high - low) * 0.1
    return (low - padding)...(high + padding)
}

extension View {
    /// Applies a value-axis domain when there is one, and otherwise leaves the
    /// automatic domain alone.
    @ViewBuilder
    func chartValueDomain(_ domain: ClosedRange<Double>?) -> some View {
        if let domain {
            chartYScale(domain: domain)
        } else {
            self
        }
    }
}

/// One sample of a metric, paired with when it was recorded.
///
/// It carries its own identity rather than being keyed by date. Two samples can
/// legitimately share a timestamp — and when a parser loses sub-second precision
/// hundreds of them do — and a duplicate id in a `Chart` silently drops marks
/// instead of drawing them, which truncates the trace partway across the plot.
struct ChartSample: Identifiable, Sendable {
    let id: Int
    let date: Date
    let value: Double
}

/// Reduces a dense series to at most `limit` samples, keeping its extremes.
///
/// A drive logs several samples a second — 747 for a four-minute trip — into a
/// plot a few hundred points wide, so most marks land on a pixel another one
/// already occupies. Bucketing by position and keeping each bucket's lowest and
/// highest value caps the work without smoothing away the peaks that a mean
/// would: a hard acceleration stays visible.
func downsampled(_ samples: [ChartSample], limit: Int = 240) -> [ChartSample] {
    guard limit >= 4, samples.count > limit else { return samples }
    let buckets = limit / 2
    var reduced: [ChartSample] = []
    reduced.reserveCapacity(limit)
    for bucket in 0..<buckets {
        let start = samples.count * bucket / buckets
        let end = samples.count * (bucket + 1) / buckets
        guard start < end else { continue }
        let slice = samples[start..<end]
        guard let lowest = slice.min(by: { $0.value < $1.value }),
              let highest = slice.max(by: { $0.value < $1.value }) else { continue }
        // In recording order, so the line reads left to right.
        if lowest.id == highest.id {
            reduced.append(lowest)
        } else if lowest.id < highest.id {
            reduced.append(lowest)
            reduced.append(highest)
        } else {
            reduced.append(highest)
            reduced.append(lowest)
        }
    }
    return reduced
}
