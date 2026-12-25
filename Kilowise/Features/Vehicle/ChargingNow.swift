import SwiftUI

/// Keep the live state together, regardless of whether the pack is at 5% or 95%.
struct ChargingNow: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.locale) private var locale
    let status: VehicleStatus
    let isWide: Bool
    let chart: ChargeChartModel

    private var units: UnitsDTO { environment.statusUnits ?? .metricDefaults }
    private var summary: VehicleHeroSummary { VehicleHeroSummary(status: status) }
    private var tone: Tone { status.isFastCharging ? .fast : .charge }

    var body: some View {
        VStack(spacing: DS.cardSpacing) {
            hero
            NowNotices()
            session
            if !isWide { ChargeOutlook(status: status, chart: chart, height: 152) }
        }
        .padding(.horizontal, DS.pagePadding)
        .padding(.bottom, DS.cardSpacing)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("charging-hero-card")
    }

    private var hero: some View {
        let complete = chart.projection?.isComplete == true
        let power = status.chargingDetails?.reportedPower
        let estimate = ChargeHeadline(projection: chart.projection, now: chart.now, locale: locale)
        return VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Battery").textRole(.caption).foregroundStyle(DS.textSecondary)
                    BatteryFigure(summary: summary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                RowEnd {
                    StatusPill(text: kind, symbol: status.isFastCharging ? "bolt.fill" : "powerplug.fill", tone: tone)
                    Text(ValueFormatting.number(power, unit: "kW", digits: 0))
                        .textRole(.conclusion).foregroundStyle(tone.text)
                        .rollingNumber(power)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("charge-kind")
            }
            BatteryBar(level: summary.batteryFraction, limit: summary.chargeLimitFraction,
                       tone: tone, isFlowing: !complete && (power ?? 0) > 0, height: 7)
            HStack(spacing: 10) {
                Image(systemName: complete ? "checkmark.circle.fill" : "clock.fill")
                    .font(.title3).foregroundStyle(tone.text)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(estimate?.title ?? locale.appString(complete ? "Charge complete" : "Charging now."))
                        .textRole(.metric)
                    if let estimate {
                        Text(line([estimate.detail, estimate.hourAhead]))
                            .textRole(.caption).foregroundStyle(DS.textSecondary)
                    } else if !complete {
                        let limit = status.chargingDetails?.reportedChargeLimit.map { locale.appFormat("Limit %@%%", "\($0)") }
                        Text(line([limit, locale.appString("Working out how long it will take.")]))
                            .textRole(.caption).foregroundStyle(DS.textSecondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(DS.surface.opacity(0.72), in: .rect(cornerRadius: DS.insetRadius))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("charge-completion")
        }
        .overviewCard(tone, symbol: "bolt.fill")
    }

    private var kind: String {
        if chart.projection?.isTapering == true { return "Slowing as it fills" }
        return status.isFastCharging ? "DC fast charging" : "AC charging"
    }

    private var session: some View {
        let elapsed = chart.began.map { max(Int(chart.now.timeIntervalSince($0) / 60), 0) }
        let energy = environment.liveChargeSession.energyAdded ?? status.chargingDetails?.reportedEnergyAdded
        let start = chart.startPercent.map { (chart.startIsEstimated ? "≈" : "") + "\(Int($0.rounded()))%" }
        let observed = environment.liveChargeSession.rangeGained.flatMap { gain in
            gain >= 0.5 ? locale.appFormat("Observed range gain: %@", ValueFormatting.distance(gain, units: units, digits: 0)) : nil
        }
        return LiveSessionCard(title: "This charge", symbol: "bolt.circle.fill", tone: tone, note: observed) {
            Figure(title: "Added", value: energy.map { "+" + ValueFormatting.energy($0) } ?? "—")
            Figure(title: "Time charging", value: elapsed.map { ValueFormatting.duration(minutes: $0) } ?? "—")
            Figure(title: "Started at", value: start ?? "—")
            Figure(title: "Range", value: ValueFormatting.distance(status.batteryDetails?.displayRange?.value, units: units, digits: 0))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live-charge-figures")
    }
}

/// The same two-column summary on both live pages. At large text sizes the
/// layout stacks without shrinking long durations into unreadable figures.
struct LiveSessionCard<Content: View>: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var size
    let title: String
    let symbol: String
    let tone: Tone
    var note: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        GlassCard(spacing: 14) {
            HStack(spacing: 7) {
                Image(systemName: symbol).foregroundStyle(tone.text).accessibilityHidden(true)
                Text(locale.appString(title)).textRole(.title).foregroundStyle(DS.textSecondary)
                    .accessibilityAddTraits(.isHeader)
            }
            TileLayout(minimumWidth: size.isAccessibilitySize ? 260 : 116, spacing: 14) { content }
            if let note { Text(note).textRole(.caption).foregroundStyle(DS.textSecondary) }
        }
    }
}

/// A selected target follows new forecasts by percentage, even when its ETA moves.
struct ChargeOutlook: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var size
    @State private var target: Double?
    let status: VehicleStatus
    let chart: ChargeChartModel
    let height: CGFloat

    var body: some View {
        let times = chart.projection?.milestones() ?? []
        let highlighted = Binding<ChargeProjection.Milestone?>(
            get: { times.first { $0.percent == target } },
            set: { target = $0?.percent }
        )
        if chart.isDrawable {
            GlassCard(spacing: 14) {
                CardHeader("Charge forecast")
                InteractiveChargeChart(model: chart, height: height, milestone: highlighted)
                if !times.isEmpty {
                    targets(times)
                }
                if let projection = chart.projection, !projection.isComplete {
                    Text(Self.basis(projection, carHoursToFull: status.chargingDetails?.reportedTimeToFull, locale: locale))
                        .textRole(.caption)
                        .foregroundStyle(DS.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .onChange(of: times.map(\.percent)) {
                if highlighted.wrappedValue == nil { target = nil }
            }
        }
    }

    private func targets(_ times: [ChargeProjection.Milestone]) -> some View {
        TileLayout(minimumWidth: size.isAccessibilitySize ? 150 : 68, spacing: 6) {
            ForEach(times) { time in
                let selected = time.percent == target
                let limit = time.percent == chart.limit
                let value = "\(Int(time.percent.rounded()))%"
                let clock = time.date.appFormatted(date: .omitted, time: .shortened)
                Button {
                    Haptics.selection()
                    target = selected ? nil : time.percent
                } label: {
                    VStack(spacing: 4) {
                        Text(value).textRole(.title)
                        Text(clock).textRole(.caption).lineLimit(1).minimumScaleFactor(0.72)
                    }
                    .foregroundStyle(selected ? DS.canvas : (limit ? Tone.live.text : DS.textPrimary))
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .padding(.vertical, 4)
                    .background(selected ? Tone.live.text : (limit ? Tone.live.wash : DS.canvas),
                                in: .rect(cornerRadius: 14, style: .continuous))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(value)
                .accessibilityValue(line([clock, limit ? locale.appString("Stops at the limit") : nil]))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("charge-target-\(Int(time.percent.rounded()))")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("charge-milestones")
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
