import Charts
import SwiftUI

/// One thing measured over time: what it is, its unit, and the readings.
struct TelemetrySeries: Identifiable, Equatable {
    let id: String
    let title: String
    let unit: String
    let tone: Tone
    var digits = 0
    var baseline: ChartBaseline = .zero
    let samples: [ChartSample]
    /// Samples thinned for drawing; the summary and the readout use them all.
    let drawn: [ChartSample]

    init(
        id: String,
        title: String,
        unit: String,
        tone: Tone,
        digits: Int = 0,
        baseline: ChartBaseline = .zero,
        samples: [ChartSample]
    ) {
        self.id = id
        self.title = title
        self.unit = unit
        self.tone = tone
        self.digits = digits
        self.baseline = baseline
        self.samples = samples
        drawn = downsampled(samples)
    }

    /// From readings that may have holes in them.
    init(
        id: String,
        title: String,
        unit: String,
        tone: Tone,
        digits: Int = 0,
        baseline: ChartBaseline = .zero,
        readings: [(Date, Double?)]
    ) {
        self.init(
            id: id, title: title, unit: unit, tone: tone, digits: digits, baseline: baseline,
            samples: readings.enumerated().compactMap { index, reading in
                reading.1.map { ChartSample(id: index, date: reading.0, value: $0) }
            }
        )
    }

    struct Summary: Equatable {
        let minimum: Double
        let average: Double
        let maximum: Double
    }

    /// The average is of the readings, not weighted by time, which is what a
    /// steadily sampled log gives either way.
    var summary: Summary? {
        guard let low = samples.map(\.value).min(), let high = samples.map(\.value).max() else { return nil }
        return Summary(minimum: low, average: samples.map(\.value).reduce(0, +) / Double(samples.count), maximum: high)
    }

    var isDrawable: Bool { samples.count > 1 }

    func sample(nearest date: Date) -> ChartSample? {
        samples.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }

    func text(_ value: Double) -> String { ValueFormatting.number(value, unit: unit, digits: digits) }
}

extension ChartSample: Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.date == rhs.date && lhs.value == rhs.value
    }
}

/// A single series, readable under a finger.
struct TelemetryLineChart: View {
    @Environment(\.locale) private var locale
    let series: TelemetrySeries
    var height: CGFloat = 170
    var identifier: String?
    /// A level to compare the line with, drawn dashed.
    var reference: Double?
    /// Readings weeks apart, labelled by day rather than by the minute.
    var isCalendar = false
    /// Shared cursor across sibling charts on the same time axis.
    var selection: Binding<Date?>?
    @State private var internalSelected: Date?

    private var selectedDate: Date? { selection?.wrappedValue ?? internalSelected }
    private var selectionBinding: Binding<Date?> { selection ?? $internalSelected }
    private var reading: ChartSample? { selectedDate.flatMap(series.sample(nearest:)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            caption
            chart
        }
        .sensoryFeedback(.selection, trigger: reading?.id) { old, new in old != nil && new != nil }
    }

    private var caption: some View {
        ZStack(alignment: .leading) {
            if let reading {
                Text("\(moment(reading.date)) · \(series.text(reading.value))")
                    .foregroundStyle(DS.textPrimary)
            } else {
                Text(summaryText).foregroundStyle(DS.textSecondary)
            }
        }
        .textRole(.micro)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func moment(_ date: Date) -> String {
        isCalendar
            ? date.formatted(.dateTime.year().month(.abbreviated).day().locale(locale))
            : date.appFormatted(date: .omitted, time: .shortened)
    }

    private var summaryText: String {
        guard let summary = series.summary else { return locale.appString("No readings") }
        return locale.appFormat(
            "Low %1$@ · Average %2$@ · High %3$@",
            series.text(summary.minimum), series.text(summary.average), series.text(summary.maximum)
        )
    }

    private var chart: some View {
        Chart {
            if let reference {
                RuleMark(y: .value("When new", reference))
                    .foregroundStyle(DS.textTertiary)
                    .lineStyle(.init(lineWidth: 1.5, dash: [5, 4]))
            }
            ForEach(series.drawn) { sample in
                if series.baseline == .zero {
                    AreaMark(x: .value("Time", sample.date), y: .value(series.title, sample.value), stacking: .unstacked)
                        .interpolationMethod(.monotone)
                        .foregroundStyle(series.tone.fill.opacity(0.12))
                }
                LineMark(x: .value("Time", sample.date), y: .value(series.title, sample.value))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(series.tone.fill)
                    .lineStyle(.init(lineWidth: 2, lineCap: .round))
            }
            if let reading {
                RuleMark(x: .value("Time", reading.date))
                    .foregroundStyle(DS.textTertiary)
                    .lineStyle(.init(lineWidth: 1))
                PointMark(x: .value("Time", reading.date), y: .value(series.title, reading.value))
                    .symbolSize(80)
                    .foregroundStyle(series.tone.fill)
            }
        }
        .chartXSelection(value: selectionBinding)
        // A date or timestamp is wide and centred under its tick, so the last one needs room.
        .chartXScale(range: .plotDimension(endPadding: isCalendar ? 16 : 20))
        .chartValueDomain(series.baseline == .focused ? focusedChartDomain(for: series.drawn.map(\.value) + [reference].compactMap { $0 }) : nil)
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(DS.hairline)
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(number.formatted(.number.precision(.fractionLength(0...max(series.digits, 1)))))
                            .textRole(.micro)
                            .foregroundStyle(DS.textTertiary)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisValueLabel(format: (isCalendar ? Date.FormatStyle.dateTime.month(.abbreviated).day() : .dateTime.hour().minute()).locale(locale))
                    .font(.caption2)
                    .foregroundStyle(DS.textTertiary)
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(locale.appString(series.title))
        .accessibilityValue(summaryText)
        .accessibilityIdentifier(identifier ?? "telemetry-chart-\(series.id)")
    }
}

/// Several measurements of the same journey, one at a time.
///
/// Switched rather than overlaid: speed, power and elevation share no unit, and
/// a chart with two scales says less than two charts.
struct TelemetryChartCard: View {
    @Environment(\.locale) private var locale
    let title: String
    let series: [TelemetrySeries]
    /// Names the series that a single segment shows, for the empty state.
    var emptyNeeds = "a few more readings"
    @State private var selection: String?

    private var available: [TelemetrySeries] { series.filter(\.isDrawable) }
    private var current: TelemetrySeries? { available.first { $0.id == selection } ?? available.first }

    var body: some View {
        SectionCard(title) {
            if let current {
                if available.count > 1 {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(available) { option in
                                choice(option, isSelected: option.id == current.id)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
                TelemetryLineChart(series: current).id(current.id)
            } else {
                ChartNeedsMoreHistory(needs: emptyNeeds)
            }
        }
    }

    private func choice(_ option: TelemetrySeries, isSelected: Bool) -> some View {
        Button {
            selection = option.id
            Haptics.selection()
        } label: {
            Text(locale.appString(option.title))
                .textRole(.caption)
                .foregroundStyle(isSelected ? DS.textPrimary : DS.textSecondary)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(isSelected ? DS.track : DS.elevated, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("telemetry-option-\(option.id)")
    }
}
