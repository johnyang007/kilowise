import Charts
import SwiftUI

/// What the charging chart draws, worked out apart from the drawing.
///
/// Three stretches of one line: what must have happened before the app was
/// watching, what it saw, and where that is heading. They are kept apart because
/// only the middle one is a measurement.
struct ChargeChartModel: Equatable {
    struct Point: Identifiable, Equatable {
        let id: Int
        let date: Date
        let percent: Double
        let power: Double?
    }

    struct Reading: Equatable {
        let date: Date
        let percent: Double
        let power: Double?
        let isForecast: Bool
    }

    let observed: [Point]
    let inferred: [Point]
    let forecast: [Point]
    let began: Date?
    let projection: ChargeProjection?
    var limit: Double? { projection?.limit }
    let now: Date

    init(
        session: LiveChargeSession,
        projection: ChargeProjection?,
        chargeStartedAt: Date?,
        energyAdded: Double?,
        usableCapacity: Double?,
        now: Date = .now
    ) {
        let observed = session.samples.enumerated().map {
            Point(id: $0.offset, date: $0.element.date, percent: $0.element.level, power: $0.element.power)
        }
        let start = projection?.start ?? observed.last?.date ?? now
        // The car's own start where it looks sane, the first reading otherwise. A
        // "since" timestamp days old is a state the car has been sitting in, not a
        // charge, and stretching the axis back to it would squash the whole
        // session into the last pixel.
        let began: Date? = chargeStartedAt.flatMap {
            let elapsed = start.timeIntervalSince($0)
            return elapsed > 0 && elapsed < 24 * 3_600 ? $0 : nil
        } ?? session.startedAt

        // Worked back from what had been added by the *first* reading. The latest
        // total also covers everything watched since, which would put the start
        // below where the line begins.
        var inferred: [Point] = []
        if let began, let first = observed.first, first.date.timeIntervalSince(began) > 60,
           let level = LiveChargeSession.inferredStartLevel(
               currentLevel: first.percent,
               energyAdded: session.samples.first?.energyAdded ?? (observed.count == 1 ? energyAdded : nil),
               usableCapacity: usableCapacity
           ) {
            inferred = [
                Point(id: 20_000, date: began, percent: level, power: nil),
                Point(id: 20_001, date: first.date, percent: first.percent, power: nil)
            ]
        }

        self.observed = observed
        self.inferred = inferred
        self.began = began
        self.now = start
        self.projection = projection
        // A wall-box session may last all night. Sample the full interval with a
        // bounded point count and put the last point at the precise ETA.
        if let projection, !projection.isComplete, let end = projection.completesAt {
            let duration = end.timeIntervalSince(projection.start)
            let step = max(300, duration / 72)
            var points = projection.curve(through: duration, step: step)
                .filter { $0.date < end && $0.percent < projection.limit }
                .map { Point(id: 10_000 + $0.id, date: $0.date, percent: $0.percent, power: $0.power) }
            points.append(Point(id: 10_000 + points.count, date: end, percent: projection.limit,
                                power: projection.power(at: projection.limit)))
            forecast = points
        } else {
            forecast = []
        }
    }

    var startIsEstimated: Bool { !inferred.isEmpty }

    var startPercent: Double? {
        if let estimate = inferred.first { return estimate.percent }
        guard let first = observed.first, let began, abs(first.date.timeIntervalSince(began)) <= 60 else { return nil }
        return first.percent
    }

    /// One reading is a dot, not a line; a forecast alone is worth drawing.
    var isDrawable: Bool { observed.count + inferred.count > 1 || forecast.count > 1 }

    /// Never the full nought-to-a-hundred: a charge from 60 to 80 drawn on a
    /// full-height axis is a flat line with nothing to read.
    var chargeDomain: ClosedRange<Double> {
        let levels = (observed + forecast + inferred).map(\.percent) + [limit].compactMap { $0 }
        let low = max((levels.min() ?? 0) - 5, 0)
        let high = min((levels.max() ?? 100) + 5, 100)
        guard high - low >= 15 else { return max(high - 15, 0)...min(max(high - 15, 0) + 15, 100) }
        return low...high
    }

    /// The two end labels face inward, so the plot can end at the actual
    /// completion time without extending the forecast into empty space.
    var timeDomain: ClosedRange<Date> {
        let dates = (observed + forecast).map(\.date) + [began].compactMap { $0 }
        guard let first = dates.min(), let last = dates.max(), last > first else {
            return now.addingTimeInterval(-600)...now.addingTimeInterval(3_600)
        }
        return first...last
    }

    /// What the chart says at a moment: the nearest reading, or the forecast.
    func reading(at date: Date) -> Reading? {
        let drawn = observed.map { (point: $0, isForecast: false) } + forecast.map { (point: $0, isForecast: true) }
        guard let nearest = drawn.min(by: {
            abs($0.point.date.timeIntervalSince(date)) < abs($1.point.date.timeIntervalSince(date))
        }) else { return nil }
        return Reading(
            date: nearest.point.date,
            percent: nearest.point.percent,
            power: nearest.point.power,
            isForecast: nearest.isForecast
        )
    }
}

/// How full the battery has been, is, and will be.
///
/// One axis, for the battery. Power is on the card as a figure and in the readout
/// under a finger: a second scale down the right-hand side makes a reader work
/// out which line belongs to which numbers before either says anything.
struct InteractiveChargeChart: View {
    @Environment(\.locale) private var locale
    let model: ChargeChartModel
    let height: CGFloat
    @Binding var milestone: ChargeProjection.Milestone?
    @State private var selected: Date?

    private var reading: ChargeChartModel.Reading? {
        if let milestone {
            return .init(date: milestone.date, percent: milestone.percent,
                         power: model.projection?.power(at: milestone.percent), isForecast: true)
        }
        return selected.flatMap(model.reading)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            caption
            chart
        }
        .onChange(of: selected) { if selected != nil { milestone = nil } }
        .onChange(of: milestone?.percent) { if milestone != nil { selected = nil } }
        .sensoryFeedback(.selection, trigger: selected) { old, new in old != nil && new != nil }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hero-charge-forecast")
    }

    /// The legend, until a finger is down; then what is under it. Sharing the one
    /// line keeps the chart from moving when it is touched.
    private var caption: some View {
        ZStack(alignment: .leading) {
            HStack(spacing: 14) {
                if !model.inferred.isEmpty { key("Estimated", tone: .neutral, isDashed: true) }
                if !model.observed.isEmpty { key("Measured", tone: .charge, isDashed: false) }
                if !model.forecast.isEmpty { key("Forecast", tone: .live, isDashed: true) }
            }
            .opacity(reading == nil ? 1 : 0)
            if let reading { Text(describe(reading)).foregroundStyle(DS.textPrimary) }
        }
        .textRole(.micro)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func key(_ title: String, tone: Tone, isDashed: Bool) -> some View {
        HStack(spacing: 5) {
            HStack(spacing: 2) {
                ForEach(0..<(isDashed ? 3 : 1), id: \.self) { _ in
                    Capsule().fill(tone.fill).frame(width: isDashed ? 4 : 16, height: 2.5)
                }
            }
            Text(locale.appString(title)).foregroundStyle(DS.textSecondary)
        }
    }

    private func describe(_ reading: ChargeChartModel.Reading) -> String {
        let time = reading.date.appFormatted(date: .omitted, time: .shortened)
        var parts = [time, "\(Int(reading.percent.rounded()))%"]
        if let power = reading.power { parts.append(ValueFormatting.number(power, unit: "kW", digits: 0)) }
        if reading.isForecast { parts.append(locale.appString("Forecast")) }
        return parts.joined(separator: " · ")
    }

    private var chart: some View {
        let domain = model.timeDomain
        let middle = domain.lowerBound.addingTimeInterval(domain.upperBound.timeIntervalSince(domain.lowerBound) / 2)
        return Chart {
            line(model.inferred, series: "before", tone: .neutral, style: .init(lineWidth: 2, lineCap: .round, dash: [1, 4]))
                .opacity(0.6)
            line(model.observed, series: "measured", tone: .charge, style: .init(lineWidth: 2.5, lineCap: .round))
            line(model.forecast, series: "forecast", tone: .live, style: .init(lineWidth: 2.5, lineCap: .round, dash: [5, 4]))

            if let limit = model.limit {
                RuleMark(y: .value("Limit", limit))
                    .foregroundStyle(DS.textTertiary)
                    .lineStyle(.init(lineWidth: 1.5, dash: [3, 4]))
                    .annotation(position: .bottom, alignment: .leading, spacing: 2) {
                        Text(locale.appFormat("Limit %@%%", "\(Int(limit.rounded()))"))
                            .textRole(.micro)
                            .foregroundStyle(DS.textSecondary)
                    }
            }
            if let latest = model.observed.last {
                PointMark(x: .value("Time", latest.date), y: .value("Charge", latest.percent))
                    .symbolSize(64)
                    .foregroundStyle(Tone.charge.fill)
            }
            if let reading {
                RuleMark(x: .value("Time", reading.date))
                    .foregroundStyle(DS.textTertiary)
                    .lineStyle(.init(lineWidth: 1))
                PointMark(x: .value("Time", reading.date), y: .value("Charge", reading.percent))
                    .symbolSize(80)
                    .foregroundStyle(reading.isForecast ? Tone.live.fill : Tone.charge.fill)
            }
        }
        .chartXScale(domain: domain)
        .chartYScale(domain: model.chargeDomain)
        .chartXSelection(value: $selected)
        .chartLegend(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(DS.hairline)
                AxisValueLabel {
                    if let percent = value.as(Double.self) {
                        Text("\(Int(percent))%").textRole(.micro).foregroundStyle(DS.textTertiary)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: [domain.lowerBound, middle, domain.upperBound]) { tick in
                let anchor: UnitPoint = tick.index == 0 ? .topLeading : (tick.index == 2 ? .topTrailing : .top)
                AxisValueLabel(anchor: anchor) {
                    if let time = tick.as(Date.self) {
                        Text(time, format: .dateTime.hour().minute().locale(locale))
                            .font(.caption2)
                            .foregroundStyle(DS.textTertiary)
                            .fixedSize()
                    }
                }
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Charge forecast")
        .accessibilityValue(accessibilityValue)
        .accessibilityIdentifier("charge-forecast-chart")
    }

    /// A series value on every line: without it Swift Charts joins every LineMark
    /// into one line with one style, which draws the forecast as a measurement.
    private func line(
        _ points: [ChargeChartModel.Point], series: String, tone: Tone, style: StrokeStyle
    ) -> some ChartContent {
        ForEach(points) { point in
            LineMark(
                x: .value("Time", point.date),
                y: .value("Charge", point.percent),
                series: .value("Kind", series)
            )
            .interpolationMethod(.monotone)
            .foregroundStyle(tone.fill)
            .lineStyle(style)
        }
    }

    private var accessibilityValue: String {
        let time = { (date: Date) in date.appFormatted(date: .omitted, time: .shortened) }
        if let reading { return describe(reading) }
        var parts: [String] = []
        if let began = model.began { parts.append(locale.appFormat("plugged in at %@", time(began))) }
        if let latest = model.observed.last {
            parts.append(locale.appFormat("%@%% now", "\(Int(latest.percent.rounded()))"))
        }
        if let last = model.forecast.last {
            parts.append(locale.appFormat("%1$@%% at %2$@", "\(Int(last.percent.rounded()))", time(last.date)))
        }
        return parts.joined(separator: ", ")
    }
}
