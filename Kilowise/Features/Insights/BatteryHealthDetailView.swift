import Charts
import SwiftUI

/// The card on the insights page: how much of the pack is left.
struct BatteryHealthCard: View {
    @Environment(\.locale) private var locale
    let health: FleetStatistics.BatteryHealth?
    let trend: BatteryTrend
    let units: UnitsDTO?

    var body: some View {
        PlainSection("Battery health", subtitle: "All history", opens: true) {
            if let percent = health?.healthPercent {
                AdaptiveRow {
                    BatteryHealthFigure(percent: percent)
                    if trend.medians.count > 2 {
                        MiniSparkline(
                            values: trend.medians.map(\.capacity),
                            tone: .charge,
                            minimumSpan: max((health?.capacityNew ?? 60) * 0.08, 4)
                        )
                            .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44)
                    }
                }
                if let drain = trend.standbyPercentPerDay {
                    Text(locale.appFormat("Loses about %@%% a day parked", drain.formatted(.number.precision(.fractionLength(1)))))
                        .textRole(.caption).foregroundStyle(DS.textSecondary)
                }
            } else {
                ChartNeedsMoreHistory(needs: "a few charges that report a range")
            }
        }
    }
}

private struct BatteryHealthFigure: View {
    @Environment(\.locale) private var locale
    let percent: Double

    static func tone(_ percent: Double) -> Tone { percent >= 80 ? .charge : percent >= 70 ? .fast : .alert }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(ValueFormatting.percentage(percent / 100))
                .textRole(.reading)
                .foregroundStyle(DS.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text("Estimated").textRole(.micro).foregroundStyle(DS.textTertiary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(locale.appString("Estimated battery health"))
        .accessibilityValue(ValueFormatting.percentage(percent / 100))
    }
}

struct BatteryHealthDetailView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.locale) private var locale
    let model: InsightsModel

    private var health: FleetStatistics.BatteryHealth? { environment.fleet.battery }
    private var units: UnitsDTO { environment.statusUnits ?? .metricDefaults }

    var body: some View {
        DetailPage {
            if let percent = health?.healthPercent {
                summary(percent).overviewCard(BatteryHealthFigure.tone(percent), symbol: "battery.100percent")
            } else {
                VStack {
                    EmptyState(
                        title: "Battery health unavailable",
                        message: "Not enough charging history yet.",
                        symbol: "battery.0percent"
                    )
                }
            }
            CapacityChart(trend: model.battery, capacityNew: health?.capacityNew, units: units)
            rangeChart
            StandbyChart(periods: model.battery.standby)
            figures
            specification
        }
        .refreshable { await environment.refreshHistory() }
        .navigationTitle("Battery health")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("battery-health-screen")
    }

    private func summary(_ percent: Double) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            AdaptiveRow {
                BatteryHealthFigure(percent: percent).frame(maxWidth: .infinity, alignment: .leading)
                StatusPill(text: "All history")
            }
            BatteryBar(level: percent / 100, tone: BatteryHealthFigure.tone(percent))
            if let date = health?.observedAt {
                Text(locale.appFormat("From charging and range readings, updated %@", ValueFormatting.date(date)))
                    .textRole(.micro)
                    .foregroundStyle(DS.textTertiary)
            }
        }
    }

    private var figures: some View {
        TileGrid {
            MetricTile(
                title: "Capacity now",
                value: ValueFormatting.number(health?.capacityNow, unit: "kWh"),
                detail: loss(health?.capacityLost) { ValueFormatting.number($0, unit: "kWh") },
                isInset: false
            )
            MetricTile(
                title: "Capacity when new",
                value: ValueFormatting.number(health?.capacityNew, unit: "kWh"),
                detail: health?.isSpecificationOverridden == true ? "Your figure" : "Derived from history",
                isInset: false
            )
            MetricTile(
                title: "Range at 100%",
                value: ValueFormatting.distance(health?.maxRangeNow, units: units, digits: 0),
                detail: loss(health?.rangeLost) { ValueFormatting.distance($0, units: units, digits: 0) },
                isInset: false
            )
            MetricTile(
                title: "Range when new",
                value: ValueFormatting.distance(health?.maxRangeNew, units: units, digits: 0),
                isInset: false
            )
            MetricTile(
                title: "Full charges",
                value: cycles.map { $0.formatted(.number.precision(.fractionLength(0))) } ?? "—",
                detail: cycles == nil ? "Needs charging history" : "Energy charged over capacity",
                isInset: false
            )
            MetricTile(
                title: "Standby drain",
                value: model.battery.standbyPercentPerDay.map {
                    locale.appFormat("%@ a day", ValueFormatting.percentage($0 / 100))
                } ?? "—",
                detail: model.battery.standbyRangePerDay.map {
                    locale.appFormat("%@ a day", ValueFormatting.distance($0, units: units))
                } ?? (model.battery.standbyPercentPerDay == nil ? "Needs longer parked spells" : nil),
                isInset: false
            )
        }
    }

    private func loss(_ lost: Double?, _ format: (Double) -> String) -> String? {
        lost.map { $0 < 0.5 ? "No measurable loss" : "−\(format($0))" }
    }

    /// The server's count where it has one, since it sees history this device may
    /// not have.
    private var cycles: Double? {
        if let reported = environment.fleet.charging.serverCycles { return reported }
        guard let capacity = health?.capacityNew, capacity > 0, model.battery.energyAdded > 0 else { return nil }
        return model.battery.energyAdded / capacity
    }

    private var rangeChart: some View {
        let points = model.battery.projectedRange
        return PlainSection("Range at a full charge", subtitle: "Weekly, as the car rates it") {
            if points.count > 2 {
                TelemetryLineChart(
                    series: TelemetrySeries(
                        id: "projected-range", title: "Range at a full charge", unit: units.lengthSymbol, tone: .live,
                        baseline: .focused, readings: points.map { ($0.date, units.displayDistance($0.projectedRange)) }
                    ),
                    identifier: "projected-range-chart",
                    reference: units.displayDistance(health?.maxRangeNew),
                    isCalendar: true
                )
                if health?.maxRangeNew != nil { ReferenceKey() }
            } else {
                ChartNeedsMoreHistory(needs: "three weeks of range readings")
            }
        }
    }

    private var specification: some View {
        VStack(alignment: .leading, spacing: 14) {
            Hairline()
            NavigationLink { VehicleSpecificationView() } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Correct the factory figures").textRole(.title).foregroundStyle(DS.textPrimary)
                        Text("If recording began after the pack had aged, its capacity when new is underestimated.")
                            .textRole(.caption)
                            .foregroundStyle(DS.textSecondary)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    DisclosureChevron()
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("battery-specification")
        }
    }
}

private struct ReferenceKey: View {
    var body: some View {
        HStack(spacing: 6) {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 1))
                path.addLine(to: CGPoint(x: 18, y: 1))
            }
            .stroke(DS.textTertiary, style: .init(lineWidth: 1.5, dash: [5, 4]))
            .frame(width: 18, height: 2)
            Text("When new").textRole(.micro).foregroundStyle(DS.textSecondary)
        }
        .accessibilityHidden(true)
    }
}

/// Modelled capacity against distance driven. One charge says little; the median
/// through them is the line to read.
private struct CapacityChart: View {
    @Environment(\.locale) private var locale
    let trend: BatteryTrend
    let capacityNew: Double?
    let units: UnitsDTO
    @State private var selected: Double?

    private func distance(_ point: CapacityObservation) -> Double { units.displayDistance(point.odometer) ?? point.odometer }

    private var reading: CapacityObservation? {
        selected.flatMap { wanted in
            trend.medians.min { abs(distance($0) - wanted) < abs(distance($1) - wanted) }
        }
    }

    private var caption: String {
        if let reading {
            return line([
                ValueFormatting.distance(reading.odometer, units: units, digits: 0),
                ValueFormatting.number(reading.capacity, unit: "kWh")
            ])
        }
        let charges = locale.appFormat("From %@ charges", trend.observations.count.formatted())
        guard let latest = trend.medians.last?.capacity, let capacityNew, capacityNew > 0 else { return charges }
        return line([charges, locale.appFormat("%@ of new", ValueFormatting.percentage(min(latest / capacityNew, 1)))])
    }

    var body: some View {
        PlainSection("Capacity by distance driven", subtitle: "Estimated at the end of each charge") {
            if trend.observations.count < 4 {
                ChartNeedsMoreHistory(
                    needs: "4 charges that each report a range",
                    have: locale.appFormat("%@ recorded so far.", "\(trend.observations.count)")
                )
            } else {
                Text(caption)
                    .textRole(.micro)
                    .foregroundStyle(reading == nil ? DS.textSecondary : DS.textPrimary)
                chart
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) { legend }
                    VStack(alignment: .leading, spacing: 4) { legend }
                }
                .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder private var legend: some View {
        HStack(spacing: 5) {
            Circle().fill(Tone.charge.fill.opacity(0.35)).frame(width: 7, height: 7)
            Text("One charge").textRole(.micro).foregroundStyle(DS.textSecondary)
        }
        HStack(spacing: 5) {
            Capsule().fill(Tone.charge.fill).frame(width: 16, height: 2.5)
            Text("Half-month median").textRole(.micro).foregroundStyle(DS.textSecondary)
        }
        if capacityNew != nil { ReferenceKey() }
    }

    private var chart: some View {
        Chart {
            if let capacityNew {
                RuleMark(y: .value("When new", capacityNew))
                    .foregroundStyle(DS.textTertiary)
                    .lineStyle(.init(lineWidth: 1.5, dash: [5, 4]))
            }
            ForEach(trend.observations) { point in
                PointMark(x: .value("Distance", distance(point)), y: .value("Capacity", point.capacity))
                    .foregroundStyle(Tone.charge.fill.opacity(0.35))
                    .symbolSize(28)
            }
            ForEach(trend.medians) { point in
                LineMark(x: .value("Distance", distance(point)), y: .value("Median", point.capacity))
                    .foregroundStyle(Tone.charge.fill)
                    .interpolationMethod(.monotone)
                    .lineStyle(.init(lineWidth: 2.5, lineCap: .round))
            }
            if let reading {
                RuleMark(x: .value("Distance", distance(reading)))
                    .foregroundStyle(DS.textTertiary)
                    .lineStyle(.init(lineWidth: 1))
                PointMark(x: .value("Distance", distance(reading)), y: .value("Median", reading.capacity))
                    .foregroundStyle(Tone.charge.fill)
                    .symbolSize(80)
            }
        }
        .chartXSelection(value: $selected)
        .chartValueDomain(focusedChartDomain(
            for: trend.observations.map(\.capacity) + trend.medians.map(\.capacity) + [capacityNew].compactMap { $0 }
        ))
        .chartXScale(
            domain: focusedChartDomain(for: trend.observations.map(distance)) ?? 0...1,
            // Room for the last label, which is centred under its tick.
            range: .plotDimension(startPadding: 4, endPadding: 24)
        )
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 2)) { value in
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text("\(number.formatted(.number.precision(.fractionLength(0)))) \(units.lengthSymbol)")
                            .textRole(.micro)
                            .foregroundStyle(DS.textTertiary)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(DS.hairline)
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(number.formatted(.number.precision(.fractionLength(0...1))))
                            .textRole(.micro)
                            .foregroundStyle(DS.textTertiary)
                    }
                }
            }
        }
        .frame(height: 210)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery capacity by distance driven")
        .accessibilityValue(caption)
        .accessibilityIdentifier("capacity-by-mileage-chart")
        .sensoryFeedback(.selection, trigger: reading?.id) { old, new in old != nil && new != nil }
    }
}

/// What the pack lost while the car stood still, spell by spell.
private struct StandbyChart: View {
    @Environment(\.locale) private var locale
    let periods: [StandbyPeriod]
    @State private var selected: Date?

    private var median: Double? { StandbyDrainModel.medianPercentPerDay(periods) }
    private var reading: StandbyPeriod? {
        selected.flatMap { date in
            periods.min { abs($0.start.timeIntervalSince(date)) < abs($1.start.timeIntervalSince(date)) }
        }
    }

    private var caption: String {
        if let reading {
            return line([
                reading.start.formatted(.dateTime.month(.abbreviated).day().locale(locale)),
                ValueFormatting.duration(minutes: Int(reading.hours * 60)),
                locale.appFormat("%@ a day", ValueFormatting.percentage(reading.percentPerDay / 100))
            ])
        }
        return line([
            locale.appFormat("%@ parked spells", periods.count.formatted()),
            median.map { locale.appFormat("typically %@ a day", ValueFormatting.percentage($0 / 100)) }
        ])
    }

    var body: some View {
        PlainSection("Standby drain", subtitle: "Spells of six hours or more without driving or charging") {
            if periods.count < 3 {
                ChartNeedsMoreHistory(needs: "three parked spells of six hours or more")
            } else {
                Text(caption)
                    .textRole(.micro)
                    .foregroundStyle(reading == nil ? DS.textSecondary : DS.textPrimary)
                Chart {
                    ForEach(periods) { period in
                        PointMark(x: .value("Parked from", period.start), y: .value("Loss a day", period.percentPerDay))
                            .foregroundStyle(Tone.live.fill.opacity(reading == nil || reading == period ? 0.75 : 0.25))
                            .symbolSize(reading == period ? 90 : 34)
                    }
                    if let median {
                        RuleMark(y: .value("Typical", median))
                            .foregroundStyle(DS.textTertiary)
                            .lineStyle(.init(lineWidth: 1.5, dash: [5, 4]))
                    }
                }
                .chartXSelection(value: $selected)
                .chartYScale(domain: 0...max(1, (periods.map(\.percentPerDay).max() ?? 1) * 1.1))
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day().locale(locale))
                            .font(.caption2)
                            .foregroundStyle(DS.textTertiary)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                        AxisGridLine().foregroundStyle(DS.hairline)
                        AxisValueLabel {
                            if let number = value.as(Double.self) {
                                Text("\(number.formatted(.number.precision(.fractionLength(0...1))))%")
                                    .textRole(.micro)
                                    .foregroundStyle(DS.textTertiary)
                            }
                        }
                    }
                }
                .frame(height: 170)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Standby drain")
                .accessibilityValue(caption)
                .accessibilityIdentifier("standby-drain-chart")
                .sensoryFeedback(.selection, trigger: reading?.id) { old, new in old != nil && new != nil }
            }
        }
    }
}
