import Charts
import SwiftUI

/// Totals per day or per month, as columns, readable under a finger.
struct ColumnChart: View {
    struct Part: Equatable {
        let name: String
        let tone: Tone
        let value: Double
    }

    struct Column: Identifiable, Equatable {
        let start: Date
        /// Stacked from the bottom, in the same order in every column.
        let parts: [Part]
        var id: Date { start }
        var total: Double { parts.map(\.value).reduce(0, +) }
    }

    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    let title: String
    let columns: [Column]
    /// `.day` or `.month`.
    let unit: Calendar.Component
    var height: CGFloat = 190
    /// What to say about all of them when none is chosen.
    let summary: String
    let identifier: String
    let format: (Double) -> String
    @State private var selected: Date?

    private var reading: Column? {
        guard let selected, let start = calendar.dateInterval(of: unit, for: selected)?.start else { return nil }
        return columns.first { $0.start == start }
    }

    /// Up to the last column, with enough lead-in so one or two columns are not
    /// drawn as wide slabs. The spare room goes before the first, never into the future.
    nonisolated static func domain(_ starts: [Date], unit: Calendar.Component, calendar: Calendar) -> ClosedRange<Date>? {
        guard let first = starts.min(), let last = starts.max(),
              let end = calendar.date(byAdding: unit, value: 1, to: last) else { return nil }
        let minimumColumns = starts.count == 1 ? 6 : min(max(starts.count + 1, 4), 6)
        guard let earliest = calendar.date(byAdding: unit, value: -minimumColumns, to: end) else { return nil }
        return min(first, earliest)...end
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if reading != nil {
                Text(caption)
                    .textRole(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(DS.textPrimary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(locale.appString(title))
                        .foregroundStyle(DS.textSecondary)
                    Spacer(minLength: 8)
                    Text(summary)
                        .foregroundStyle(DS.textPrimary)
                        .fontWeight(.semibold)
                }
                .textRole(.caption)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            chart.padding(.top, 6)
            if let parts = columns.first?.parts, parts.count > 1 { ChartKey(items: parts.map { ($0.name, $0.tone) }) }
        }
        .sensoryFeedback(.selection, trigger: reading?.id) { old, new in old != nil && new != nil }
    }

    private var caption: String {
        guard let reading else { return summary }
        let style = Date.FormatStyle.dateTime.locale(locale)
        let date = reading.start.formatted(
            unit == .month ? style.month(.wide).year() : style.weekday(.abbreviated).month(.abbreviated).day()
        )
        let parts = reading.parts.count > 1
            ? reading.parts.map { "\(locale.appString($0.name)) \(format($0.value))" }
            : [format(reading.total)]
        return ([date] + parts).joined(separator: " · ")
    }

    @ViewBuilder private var chart: some View {
        let domain = Self.domain(columns.map(\.start), unit: unit, calendar: calendar)
        let span = domain.map { $0.upperBound.timeIntervalSince($0.lowerBound) } ?? 0
        let year: TimeInterval = 366 * 86_400
        let marks = Chart(columns) { column in
            ForEach(Array(column.parts.enumerated()), id: \.offset) { _, part in
                BarMark(
                    x: .value("Period", column.start, unit: unit),
                    y: .value(title, part.value),
                    width: .ratio(0.62)
                )
                .foregroundStyle(part.tone.fill)
                .opacity(reading == nil || reading?.id == column.id ? 1 : 0.4)
                .cornerRadius(2)
            }
        }
        .chartXSelection(value: $selected)
        .chartXScale(domain: domain ?? Date.now...Date.now.addingTimeInterval(1))
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(DS.hairline)
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(number.formatted(.number.notation(.compactName).precision(.significantDigits(1...3))))
                            .textRole(.micro)
                            .foregroundStyle(DS.textTertiary)
                    }
                }
            }
        }
        .chartXAxis {
            let axisValues: AxisMarkValues = (unit == .month && span <= 220 * 86_400)
                ? .stride(by: .month)
                : .automatic(desiredCount: 5)
            AxisMarks(values: axisValues) { _ in
                AxisValueLabel(
                    format: (unit == .month
                        ? (span > year ? Date.FormatStyle.dateTime.month(.abbreviated).year(.twoDigits) : .dateTime.month(.abbreviated))
                        : .dateTime.month(.abbreviated).day()).locale(locale)
                )
                .font(.caption2)
                .foregroundStyle(DS.textTertiary)
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(locale.appString(title))
        .accessibilityValue(summary)
        .accessibilityIdentifier(identifier)

        // Years of months do not fit a phone; the newest year is in view and the
        // rest is a drag away.
        if span > year * 1.3, let domain {
            marks
                .chartScrollableAxes(.horizontal)
                .chartXVisibleDomain(length: year)
                .chartScrollPosition(initialX: domain.upperBound.addingTimeInterval(-year))
        } else {
            marks
        }
    }
}

/// Which colour is which, for a chart with more than one.
struct ChartKey: View {
    @Environment(\.locale) private var locale
    let items: [(name: String, tone: Tone)]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { entries }
            VStack(alignment: .leading, spacing: 4) { entries }
        }
        .accessibilityHidden(true)
    }

    private var entries: some View {
        ForEach(items, id: \.name) { item in
            HStack(spacing: 5) {
                Circle().fill(item.tone.fill).frame(width: 8, height: 8)
                Text(locale.appString(item.name)).textRole(.micro).foregroundStyle(DS.textSecondary)
            }
        }
    }
}
