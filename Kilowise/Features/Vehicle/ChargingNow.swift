import SwiftUI

/// A phone trades the space above the fill for more of the curve below it.
/// Move a fraction of a row per percentage point so crossing a ten doesn't
/// move the whole page at once. Six full rows leave the curve below the fold.
struct ChargePageLayout {
    static let rowHeight: CGFloat = 64
    let summaryMinHeight: CGFloat
    let chartHeight: CGFloat

    init(viewport: CGFloat, chart: ChargeChartModel, isWide: Bool) {
        let rows: Double
        if !isWide, chart.isDrawable, let projection = chart.projection {
            let remaining = max(0, projection.limit - projection.level)
            rows = max(0, 6 - remaining / 10)
        } else {
            rows = 0
        }
        let reveal = min(viewport / 2, CGFloat(rows) * Self.rowHeight)
        summaryMinHeight = viewport - reveal
        // Once the legend, graph and estimate fit, grow the graph itself.
        chartHeight = max(150, reveal - 96)
    }
}

/// The car on a charger, which is a car somebody has walked away from: so it
/// leads with when to come back, and fills up from the bottom of the page.
struct ChargingNow: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.locale) private var locale
    let status: VehicleStatus
    /// A wide window has the times and the curve beside the page.
    let isWide: Bool
    let chart: ChargeChartModel

    private var units: UnitsDTO { environment.statusUnits ?? .metricDefaults }
    private var summary: VehicleHeroSummary { VehicleHeroSummary(status: status) }
    private var tone: Tone { status.isFastCharging ? .fast : .charge }

    var body: some View {
        VStack(spacing: 0) {
            headline.padding(.horizontal, DS.pagePadding)
            Group {
                if !isWide, let projection = chart.projection, !projection.isComplete {
                    ChargeMilestones(projection: projection)
                        .padding(.horizontal, DS.pagePadding)
                        .padding(.vertical, 20)
                } else {
                    Spacer(minLength: 28)
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
            fill
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("charging-hero-card")
    }

    private var headline: some View {
        let headline = ChargeHeadline(projection: chart.projection, locale: locale)
        return VStack(alignment: .leading, spacing: 8) {
            Headline(
                lead: headline?.title ?? locale.appString("Charging now."),
                detail: headline?.detail ?? locale.appString("Working out how long it will take.")
            )
            .accessibilityIdentifier("charge-completion")
            if let hourAhead = headline?.hourAhead {
                Text(hourAhead).textRole(.caption).foregroundStyle(DS.textSecondary)
                    .accessibilityIdentifier("charge-hour-ahead")
            }
            NowNotices().padding(.top, 8)
        }
    }

    // MARK: - The fill

    private var fill: some View {
        VStack(alignment: .leading, spacing: 18) {
            AdaptiveRow(spacing: 12) {
                BatteryFigure(summary: summary)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 3) {
                    HStack(spacing: 5) {
                        Image(systemName: "bolt").font(.subheadline.weight(.semibold)).accessibilityHidden(true)
                        Text(ValueFormatting.number(status.chargingDetails?.reportedPower, unit: "kW", digits: 0))
                            .rollingNumber(status.chargingDetails?.reportedPower)
                    }
                    .textRole(.metric)
                    .foregroundStyle(tone.text)
                    Text(locale.appString(kind)).textRole(.caption).foregroundStyle(DS.textSecondary)
                }
                .multilineTextAlignment(.trailing)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("charge-kind")
            }
            figures
        }
        .padding(.horizontal, DS.pagePadding)
        .padding(.top, 14)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The times above give way on a short page, and not the figures, which
        // would shrink to fit.
        .fixedSize(horizontal: false, vertical: true)
        .background(tone.wash)
        .overlay(alignment: .top) { Rectangle().fill(tone.fill).frame(height: 3).accessibilityHidden(true) }
    }

    private var kind: String {
        if chart.projection?.isTapering == true { return "Slowing as it fills" }
        return status.isFastCharging ? "DC fast charging" : "AC charging"
    }

    private var figures: some View {
        let elapsed = chart.began.map { max(Int(chart.now.timeIntervalSince($0) / 60), 1) }
        let start = chart.inferred.first?.percent
        return AdaptiveRow(spacing: 10) {
            Figure(title: "Added", value: energyAdded.map { "+\(ValueFormatting.number($0, unit: "kWh", digits: 1))" } ?? "—", role: .title)
            if let rangeAdded {
                Figure(title: "Range", value: "+\(ValueFormatting.distance(rangeAdded, units: units, digits: 0))", role: .title)
            }
            Figure(title: "Time charging", value: ValueFormatting.duration(minutes: elapsed), role: .title)
            if let start { Figure(title: "Started at", value: "\(Int(start.rounded()))%", role: .title) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live-charge-figures")
    }

    private var energyAdded: Double? {
        environment.liveChargeSession.energyAdded ?? status.chargingDetails?.reportedEnergyAdded
    }

    /// Only what was seen to be added: the car reports its range, not how much of
    /// it came from this charge.
    private var rangeAdded: Double? { environment.liveChargeSession.rangeGained.flatMap { $0 >= 0.5 ? $0 : nil } }
}

/// The charge as a curve, and how good a guess the rest of it is.
struct ChargeOutlook: View {
    @Environment(\.locale) private var locale
    let status: VehicleStatus
    let chart: ChargeChartModel
    let height: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if chart.isDrawable { InteractiveChargeChart(model: chart, height: height) }
            if let projection = chart.projection, !projection.isComplete {
                Text(ChargeMilestones.basis(
                    projection, carHoursToFull: status.chargingDetails?.reportedTimeToFull, locale: locale
                ))
                .textRole(.caption)
                .foregroundStyle(DS.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension AppEnvironment {
    var chargeChart: ChargeChartModel {
        ChargeChartModel(
            session: liveChargeSession,
            projection: chargeProjection,
            chargeStartedAt: status?.stateSince?.value,
            energyAdded: status?.chargingDetails?.reportedEnergyAdded,
            usableCapacity: fleet.battery?.capacityNew
        )
    }
}

/// When each round number arrives, the highest on top: where the fill below is
/// heading.
struct ChargeMilestones: View {
    @Environment(\.locale) private var locale
    let projection: ChargeProjection

    var body: some View {
        VStack(spacing: 0) {
            ForEach(projection.milestones().reversed()) { milestone in
                let isLimit = milestone.percent >= projection.limit
                HStack(spacing: 14) {
                    Text("\(Int(milestone.percent.rounded()))%")
                        .fontWeight(isLimit ? .bold : .medium)
                        .foregroundStyle(isLimit ? DS.textPrimary : DS.textSecondary)
                        .frame(minWidth: 44, alignment: .leading)
                    if isLimit {
                        Line().stroke(DS.textSecondary, style: .init(lineWidth: 2, dash: [4, 3])).frame(height: 2)
                        if projection.limit < 100 {
                            Text("Stops at the limit").textRole(.caption).foregroundStyle(DS.textSecondary)
                        }
                    } else {
                        Hairline()
                    }
                    Text(milestone.date.appFormatted(date: .omitted, time: .shortened))
                        .fontWeight(isLimit ? .bold : .medium)
                        .foregroundStyle(DS.textPrimary)
                }
                .textRole(.body)
                .lineLimit(1)
                // As tall as the page can spare, and still a list on a small phone.
                .frame(minHeight: 34, maxHeight: ChargePageLayout.rowHeight)
                .accessibilityElement(children: .combine)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("charge-milestones")
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            }
        }
    }

    /// Where the times came from. Someone deciding whether to wait for 80% is
    /// entitled to know how good the estimate is, and why it may differ from the
    /// one on the car's own screen.
    static func basis(_ projection: ChargeProjection, carHoursToFull: Double?, locale: Locale) -> String {
        if projection.isLearned { return locale.appString("From this car's own charging history") }
        if projection.isTapering { return locale.appString("Allowing for the rate falling as the pack fills") }
        if let carHoursToFull, carHoursToFull > 0, let mine = projection.completesAt {
            let theirs = projection.start.addingTimeInterval(carHoursToFull * 3_600)
            if abs(theirs.timeIntervalSince(mine)) > 15 * 60 {
                return locale.appFormat(
                    "At the rate it is charging now · the car says %@",
                    theirs.appFormatted(date: .omitted, time: .shortened)
                )
            }
        }
        return locale.appString("At the rate it is charging now")
    }
}
