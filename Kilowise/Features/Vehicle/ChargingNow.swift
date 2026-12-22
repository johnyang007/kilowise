import SwiftUI

/// The waterline always measures charge against 100%. Only the content
/// boundary moves when the readings need more space than the fill affords.
struct ChargePageLayout {
    let height: CGFloat
    let waterline: CGFloat
    let split: CGFloat
    let fillHeight: CGFloat

    init(height: CGFloat, fraction: Double, times: CGFloat, readings: CGFloat, bottomInset: CGFloat = 0) {
        self.height = max(height, times + readings)
        // Only the colour reaches the bottom of the screen. The layout and
        // its readings end above both the floating tabs and the home indicator.
        let fullHeight = self.height + bottomInset
        fillHeight = fullHeight * CGFloat(min(max(fraction, 0), 1))
        waterline = fullHeight - fillHeight
        split = min(max(waterline, times), self.height - readings)
    }
}

/// Give the timeline and the readings their measured minimums before
/// sharing the rest. The enclosing scroll view handles oversized content.
private struct BatteryLayout: Layout {
    let fraction: Double?
    let bottomInset: CGFloat

    private func measure(_ proposal: ProposedViewSize, _ views: Subviews) -> ChargePageLayout {
        let minimum = ProposedViewSize(width: proposal.width, height: 0)
        let height = proposal.height ?? 0
        return ChargePageLayout(
            height: height.isFinite ? height : 0, fraction: fraction ?? 0,
            times: views[1].sizeThatFits(minimum).height,
            readings: views[2].sizeThatFits(minimum).height,
            bottomInset: bottomInset
        )
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 0
        return CGSize(width: width, height: measure(proposal, subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = measure(ProposedViewSize(bounds.size), subviews)
        subviews[0].place(
            at: CGPoint(x: bounds.minX, y: bounds.minY + layout.waterline),
            proposal: .init(width: bounds.width, height: layout.fillHeight)
        )
        subviews[1].place(at: bounds.origin, proposal: .init(width: bounds.width, height: layout.split))
        subviews[2].place(
            at: CGPoint(x: bounds.minX, y: bounds.minY + layout.split),
            proposal: .init(width: bounds.width, height: layout.height - layout.split)
        )
        // A full-width rule is safe only between blocks, never through text.
        let drawRule = fraction != nil && layout.split == layout.waterline
        subviews[3].place(
            at: CGPoint(x: bounds.midX, y: bounds.minY + layout.waterline), anchor: .center,
            proposal: .init(width: drawRule ? bounds.width : 0, height: 2)
        )
    }
}

/// The fill is drawn behind the scroll view so that only the foreground
/// clips at the tabs. Resolve the anchor again as oversized content scrolls.
private struct ChargeFillBounds: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

extension View {
    func chargeBackground(tone: Tone, bottomInset: CGFloat) -> some View {
        backgroundPreferenceValue(ChargeFillBounds.self) { anchor in
            GeometryReader { proxy in
                if let anchor {
                    let top = proxy[anchor].minY
                    tone.wash
                        .frame(height: max(0, proxy.size.height + bottomInset - top))
                        .overlay(alignment: .top) {
                            HStack {
                                Rectangle().frame(width: 14)
                                Spacer()
                                Rectangle().frame(width: 14)
                            }
                            .foregroundStyle(tone.fill)
                            .frame(height: 2)
                            .offset(y: -1)
                        }
                        .offset(y: top)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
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
    let compact: Bool
    let bottomInset: CGFloat

    private var units: UnitsDTO { environment.statusUnits ?? .metricDefaults }
    private var summary: VehicleHeroSummary { VehicleHeroSummary(status: status) }
    private var tone: Tone { status.isFastCharging ? .fast : .charge }

    var body: some View {
        VStack(spacing: compact ? 6 : 14) {
            headline
                .padding(.horizontal, DS.pagePadding)
                .fixedSize(horizontal: false, vertical: true)
            BatteryLayout(fraction: summary.batteryFraction, bottomInset: bottomInset) {
                Color.clear.anchorPreference(key: ChargeFillBounds.self, value: .bounds) { bounds in
                    summary.batteryFraction == nil ? nil : bounds
                }
                timeline
                readings
                Rectangle().fill(tone.fill).accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("charging-hero-card")
    }

    private var headline: some View {
        let headline = ChargeHeadline(projection: chart.projection, locale: locale)
        return VStack(alignment: .leading, spacing: compact ? 3 : 8) {
            Headline(
                lead: headline?.title ?? locale.appString("Charging now."),
                detail: headline?.detail ?? locale.appString("Working out how long it will take."),
                role: compact ? .conclusion : .headline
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

    private var timeline: some View {
        ZStack {
            Color.clear
            if !isWide, let projection = chart.projection, !projection.isComplete {
                ChargeMilestones(projection: projection, inBattery: true)
                    .padding(.horizontal, DS.pagePadding)
                    .padding(.vertical, compact ? 3 : 8)
            }
        }
    }

    private var readings: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 12) {
            AdaptiveRow(spacing: 12) {
                BatteryFigure(summary: summary, role: compact ? .reading : .hero)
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
            .fixedSize(horizontal: false, vertical: true)
            if !isWide {
                ChargeOutlook(status: status, chart: chart, height: nil)
            }
            if isWide || !chart.isDrawable { Spacer(minLength: 0) }
            figures.fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, DS.pagePadding)
        .padding(.top, compact ? 4 : 10)
        .padding(.bottom, compact ? 6 : 16)
        .frame(maxWidth: .infinity, alignment: .leading)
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
    let height: CGFloat?

    var body: some View {
        VStack(alignment: .leading, spacing: height == nil ? 4 : 12) {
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

/// A ladder of expected times, or a compact timetable when height is tight.
struct ChargeMilestones: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    let projection: ChargeProjection
    var inBattery = false

    var body: some View {
        Group {
            if inBattery {
                ViewThatFits(in: .vertical) {
                    rows
                    compactTimes
                }
            } else {
                rows
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("charge-milestones")
    }

    private var rows: some View {
        VStack(spacing: 0) {
            if inBattery, projection.limit < 100 {
                HStack(spacing: 14) {
                    Text(verbatim: "100%").textRole(.caption).foregroundStyle(DS.textTertiary)
                        .frame(minWidth: 44, alignment: .leading)
                    Hairline()
                }
                .frame(minHeight: 22, maxHeight: .infinity)
                .accessibilityHidden(true)
            }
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
                .frame(minHeight: inBattery ? 26 : 34, maxHeight: inBattery ? .infinity : 64)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var compactTimes: some View {
        let times = projection.milestones()
        return TileLayout(minimumWidth: typeSize.isAccessibilitySize ? .infinity : 100, spacing: 3) {
            ForEach(times) { milestone in
                let isLimit = milestone.percent >= projection.limit
                HStack(spacing: 4) {
                    Text("\(Int(milestone.percent.rounded()))%")
                    if isLimit {
                        Line().stroke(DS.textSecondary, style: .init(dash: [3, 2])).frame(height: 1)
                    } else {
                        Hairline()
                    }
                    Text(milestone.date.appFormatted(date: .omitted, time: .shortened))
                }
                .padding(.horizontal, 3)
                .textRole(times.count > 6 && !typeSize.isAccessibilitySize ? .micro : .caption)
                .fontWeight(isLimit ? .bold : .medium)
                .foregroundStyle(isLimit ? DS.textPrimary : DS.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .accessibilityElement(children: .combine)
            }
        }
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
