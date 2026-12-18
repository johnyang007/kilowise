import SwiftUI

/// The car on a charger, which is a car somebody has walked away from: so it
/// leads with when to come back.
struct ChargingHeroCard: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.locale) private var locale
    let status: VehicleStatus
    /// False in a wide window, where the times have a card of their own.
    var includesMilestones = true

    private var units: UnitsDTO { environment.statusUnits ?? .metricDefaults }
    private var summary: VehicleHeroSummary { VehicleHeroSummary(status: status) }
    private var tone: Tone { status.isFastCharging ? .fast : .charge }

    var body: some View {
        let projection = environment.chargeProjection
        let headline = ChargeHeadline(projection: projection, locale: locale)
        GlassCard(spacing: 14) {
            AdaptiveRow {
                StatusPill(
                    text: status.isFastCharging ? "DC fast charging" : "AC charging",
                    symbol: "bolt.fill",
                    tone: tone
                )
                .accessibilityIdentifier("charge-kind")
                Spacer(minLength: 0)
                UpdatedLabel(date: environment.statusFetchedAt, isStreaming: environment.isStreamingLive)
            }

            AdaptiveRow(spacing: 8) {
                BatteryFigure(summary: summary)
                Spacer(minLength: 0)
                if let headline {
                    RowEnd {
                        Text(headline.title)
                            .textRole(.metric)
                            .foregroundStyle(DS.textPrimary)
                            .rollingNumber(headline.title)
                        Text(headline.detail).textRole(.micro).foregroundStyle(DS.textSecondary)
                    }
                    .padding(.top, 8)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("charge-completion")
                }
            }

            BatteryBar(
                level: summary.batteryFraction,
                limit: summary.chargeLimitFraction,
                tone: tone,
                isFlowing: true
            )

            if let hourAhead = headline?.hourAhead {
                StatusPill(text: hourAhead, symbol: "clock", tone: .live)
                    .accessibilityIdentifier("charge-hour-ahead")
            }

            figures(projection)
            chart(projection)

            if includesMilestones, let projection, !projection.isComplete {
                ChargeMilestones(projection: projection, carHoursToFull: status.chargingDetails?.reportedTimeToFull)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("charging-hero-card")
    }

    private func figures(_ projection: ChargeProjection?) -> some View {
        AdaptiveRow {
            MetricTile(
                title: "Power",
                value: ValueFormatting.number(status.chargingDetails?.reportedPower, unit: "kW", digits: 0),
                detail: projection?.isTapering == true ? "Slowing" : nil,
                tone: tone
            )
            MetricTile(
                title: "Added",
                value: energyAdded.map { "+\(ValueFormatting.number($0, unit: "kWh", digits: 1))" } ?? "—",
                tone: .charge
            )
            MetricTile(
                title: "Range",
                value: rangeAdded.map { "+\(ValueFormatting.distance($0, units: units, digits: 0))" } ?? "—",
                tone: .charge
            )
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

    @ViewBuilder private func chart(_ projection: ChargeProjection?) -> some View {
        let model = ChargeChartModel(
            session: environment.liveChargeSession,
            projection: projection,
            chargeStartedAt: status.stateSince?.value,
            energyAdded: status.chargingDetails?.reportedEnergyAdded,
            usableCapacity: environment.fleet.battery?.capacityNew
        )
        if model.isDrawable { InteractiveChargeChart(model: model) }
    }
}

/// When each round number arrives, folded away until asked for.
struct ChargeMilestones: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let projection: ChargeProjection
    /// The car's own time to the limit, mentioned only where it disagrees.
    var carHoursToFull: Double?
    var isFoldable = true
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isFoldable {
                Button {
                    Haptics.selection()
                    withAnimation(reduceMotion ? nil : DS.stateAnimation) { isExpanded.toggle() }
                } label: {
                    HStack {
                        Text("When it reaches").textRole(.title).foregroundStyle(DS.textPrimary)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(DS.textTertiary)
                            .rotationEffect(.degrees(isExpanded ? 180 : 0))
                    }
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
                .accessibilityIdentifier("charge-milestones-toggle")
            }
            if isExpanded || !isFoldable { rows }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("charge-milestones")
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(projection.milestones()) { milestone in
                HStack(alignment: .firstTextBaseline) {
                    Text("\(Int(milestone.percent.rounded()))%").textRole(.body).foregroundStyle(DS.textPrimary)
                    Spacer(minLength: 8)
                    Text(wait(milestone)).textRole(.caption).foregroundStyle(DS.textSecondary)
                    Text(milestone.date.appFormatted(date: .omitted, time: .shortened))
                        .textRole(.body)
                        .foregroundStyle(DS.textPrimary)
                        .frame(minWidth: 72, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
            }
            Text(basis).textRole(.micro).foregroundStyle(DS.textTertiary)
        }
    }

    private func wait(_ milestone: ChargeProjection.Milestone) -> String {
        let minutes = Int(milestone.date.timeIntervalSince(projection.start) / 60)
        return minutes < 1
            ? locale.appString("now")
            : locale.appFormat("in %@", ValueFormatting.duration(minutes: minutes))
    }

    /// Where the times came from. Someone deciding whether to wait for 80% is
    /// entitled to know how good the estimate is, and why it may differ from the
    /// one on the car's own screen.
    private var basis: String {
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
