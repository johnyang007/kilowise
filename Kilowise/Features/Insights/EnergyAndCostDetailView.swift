import Charts
import MapKit
import SwiftUI

/// Two periods on one scale. Keep the actual values beside each bar.
private struct ComparisonBars: View {
    @Environment(\.locale) private var locale
    let period: InsightsPeriod
    let current: Double
    let previous: Double
    let tone: Tone
    let format: (Double) -> String

    var body: some View {
        VStack(spacing: 8) {
            row(locale.appString(period.title), current, tone.fill)
            row(locale.appString("Previous period"), previous, DS.textTertiary)
        }
    }

    private func row(_ title: String, _ value: Double, _ color: Color) -> some View {
        AdaptiveRow {
            Text(title).textRole(.caption).foregroundStyle(DS.textSecondary)
            GeometryReader { proxy in
                Capsule().fill(color)
                    .frame(width: proxy.size.width * max(0, value) / max(current, previous, 0.001))
            }
            .frame(height: 7)
            .accessibilityHidden(true)
            Text(format(value)).textRole(.body).fontWeight(.medium).layoutPriority(1)
        }
        .accessibilityElement(children: .combine)
    }
}

private extension InsightsSnapshot {
    func spending(_ locale: Locale) -> String {
        guard let savings = comparison?.savings, abs(savings) >= 0.01 else {
            return charges.cost.map { locale.appFormat("Spent %@.", ValueFormatting.currency($0)) }
                ?? locale.appString(charges.count > 0 ? "No prices recorded" : "No charges in this period")
        }
        let amount = ValueFormatting.currency(abs(savings))
        return savings > 0 ? locale.appFormat("Saved %@.", amount) : locale.appFormat("Spent %@ more.", amount)
    }

    func consumption(_ locale: Locale, units: UnitsDTO?) -> String {
        guard let current = drives.efficiency, let previous = comparison?.previousDrives.efficiency, previous > 0 else {
            return drives.efficiency == nil ? locale.appString(drives.count == 0 ? "No drives in this period" : "Not recorded")
                : averageUse(drives, units: units)
        }
        let difference = current / previous - 1
        let percent = ValueFormatting.percentage(abs(difference))
        if abs(difference) < 0.0005 { return averageUse(drives, units: units) }
        return difference > 0 ? locale.appFormat("Consumption rose %@.", percent) : locale.appFormat("Consumption fell %@.", percent)
    }
}

struct ChargingLedgerCard: View {
    @Environment(\.locale) private var locale
    let snapshot: InsightsSnapshot

    var body: some View {
        PlainSection("Charging ledger", opens: true) {
            Headline(lead: snapshot.spending(locale), role: .metric)
            if let old = snapshot.comparison, let previous = old.previousCharges.cost, let current = snapshot.charges.cost {
                Text(locale.appFormat("Fast charges: %1$@, previously %2$@.", old.currentFast.formatted(), old.previousFast.formatted()))
                    .textRole(.caption).foregroundStyle(DS.textSecondary)
                ComparisonBars(period: snapshot.period, current: current, previous: previous, tone: .charge) {
                    ValueFormatting.currency($0)
                }
            } else if let share = snapshot.charges.fastShare {
                ChargeKindBar(fastShare: share)
            }
        }
        .multilineTextAlignment(.leading)
    }
}

/// How much of the energy came from which kind of charger.
private struct ChargeKindBar: View {
    @Environment(\.locale) private var locale
    let fastShare: Double

    private func text(_ kind: ChargeKind) -> String {
        let share = kind == .fast ? fastShare : 1 - fastShare
        return "\(locale.appString(kind.title)) \(ValueFormatting.percentage(share, digits: 0))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { proxy in
                let fast = proxy.size.width * fastShare
                HStack(spacing: 2) {
                    if fastShare < 1 { Rectangle().fill(ChargeKind.slow.tone.fill) }
                    if fastShare > 0 { Rectangle().fill(ChargeKind.fast.tone.fill).frame(width: max(fast, 3)) }
                }
                .clipShape(.capsule)
            }
            .frame(height: 10)
            .accessibilityHidden(true)
            ChartKey(items: [(text(.slow), ChargeKind.slow.tone), (text(.fast), ChargeKind.fast.tone)])
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line([text(.slow), text(.fast)]))
    }
}

/// How far, and on how little, on the insights page.
struct DrivingEfficiencyCard: View {
    let snapshot: InsightsSnapshot
    let units: UnitsDTO?

    @Environment(\.locale) private var locale

    var body: some View {
        PlainSection("Driving and consumption", opens: true) {
            Headline(lead: snapshot.consumption(locale, units: units), role: .metric)
            if let old = snapshot.comparison, let previous = old.previousDrives.efficiency, let current = snapshot.drives.efficiency {
                if let change = old.temperatureChange {
                    let formatted = ValueFormatting.number(change, unit: (units ?? .metricDefaults).temperatureSymbol)
                    let signed = change > 0 ? "+\(formatted)" : formatted
                    Text(locale.appFormat("Average temperature change: %@", signed))
                        .textRole(.caption).foregroundStyle(DS.textSecondary)
                }
                ComparisonBars(period: snapshot.period, current: current, previous: previous, tone: .live) {
                    ValueFormatting.efficiency($0, units: units, digits: 0)
                }
            } else { Extremes(snapshot: snapshot, units: units) }
        }
        .multilineTextAlignment(.leading)
    }
}

private func averageUse(_ totals: DriveTotals, units: UnitsDTO?) -> String {
    totals.efficiency.map { ValueFormatting.efficiency($0, units: units, digits: 0) } ?? "—"
}

/// The thriftiest and thirstiest day or month.
private struct Extremes: View {
    @Environment(\.locale) private var locale
    let snapshot: InsightsSnapshot
    let units: UnitsDTO?

    var body: some View {
        if let extremes = InsightsColumn.extremes(snapshot.columns) {
            AdaptiveRow {
                tile("Lowest use", extremes.best)
                tile("Highest use", extremes.worst)
            }
        }
    }

    private func tile(_ title: String, _ column: InsightsColumn) -> some View {
        MetricTile(
            title: title,
            value: averageUse(column.drives, units: units),
            detail: name(of: column, in: snapshot.period, locale: locale),
            isInset: false
        )
    }
}

private func name(of column: InsightsColumn, in period: InsightsPeriod, locale: Locale) -> String {
    let style = Date.FormatStyle.dateTime.locale(locale)
    return column.start.formatted(
        period.column == .day ? style.weekday(.abbreviated).month(.abbreviated).day() : style.month(.wide).year()
    )
}

// MARK: - Charging

struct ChargingLedgerView: View {
    private enum Measure: String, CaseIterable { case cost, energy }

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.locale) private var locale
    let model: InsightsModel
    @Binding var period: InsightsPeriod
    @State private var chosen: Measure?

    var body: some View {
        DetailPage {
            if let snapshot = model.snapshot, snapshot.charges.count > 0 {
                page(snapshot)
            } else {
                VStack(spacing: 12) {
                    EmptyState(
                        title: "No charges in this period",
                        message: "Choose a longer period to see more.",
                        symbol: "bolt.slash"
                    )
                    InsightsPeriodMenu(period: $period) {
                        HStack(spacing: 6) {
                            Text(locale.appString(period.title))
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2.weight(.bold))
                                .accessibilityHidden(true)
                        }
                        .textRole(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(Tone.live.text)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .background(Tone.live.wash, in: .capsule)
                        .contentShape(.capsule)
                    }
                    .accessibilityIdentifier("empty-period-picker")
                }
            }
        }
        .refreshable { await environment.refreshHistory() }
        .navigationTitle("Charging ledger")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                InsightsPeriodMenu(period: $period) {
                    HStack(spacing: 4) {
                        Text(locale.appString(period.title))
                            .textRole(.caption)
                            .fontWeight(.semibold)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2.weight(.bold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(Tone.live.text)
                }
                .accessibilityIdentifier("detail-period-menu")
            }
        }
        .accessibilityIdentifier("charging-ledger-screen")
    }

    @ViewBuilder private func page(_ snapshot: InsightsSnapshot) -> some View {
        let totals = snapshot.charges
        // Many owners have no tariff set up. Opening on a chart of nothing would
        // look broken, so cost leads only where there is some.
        let hasCost = (totals.cost ?? 0) > 0
        let measure = chosen ?? (hasCost ? .cost : .energy)
        Headline(lead: snapshot.spending(locale), detail: locale.appString(snapshot.period.title))
            .overviewCard(.charge, symbol: "bolt.fill")
        PlainSection("Charging type") {
            if let old = snapshot.comparison {
                Text(locale.appFormat("Fast charges: %1$@, previously %2$@.", old.currentFast.formatted(), old.previousFast.formatted()))
                    .textRole(.body)
            }
            if let share = totals.fastShare { ChargeKindBar(fastShare: share) }
        }
        TileGrid {
            MetricTile(title: "Total cost", value: ValueFormatting.chargeCost(totals.cost), isInset: false)
            MetricTile(title: "Energy added", value: ValueFormatting.energy(totals.energyAdded), isInset: false)
            MetricTile(title: "Sessions", value: totals.count.formatted(), isInset: false)
            MetricTile(
                title: "Average price",
                value: hasCost
                    ? totals.pricePerKWh.map { locale.appFormat("%@/kWh", ValueFormatting.currency($0)) } ?? "—" : "—",
                detail: hasCost && totals.pricePerKWh != nil ? "Per kWh drawn" : nil,
                isInset: false
            )
        }
        PlainSection(snapshot.period.column == .day ? "By day" : "By month") {
            SegmentedCapsule(
                selection: Binding(get: { measure }, set: { chosen = $0 }),
                options: [
                    .init(value: .cost, title: "Cost", name: "cost"),
                    .init(value: .energy, title: "Energy", name: "energy")
                ]
            )
            if measure == .cost, !hasCost {
                EmptyState(
                    title: "No prices recorded",
                    message: "Set the price of electricity for a place in TeslaMate, and charges there will have a cost.",
                    symbol: "tag.slash"
                )
            } else {
                chart(snapshot, measure: measure)
            }
        }
        breakdown(snapshot)
        ChargingMapCard(sites: snapshot.sites)
    }

    private func chart(_ snapshot: InsightsSnapshot, measure: Measure) -> some View {
        let charged = snapshot.columns.filter { $0.charges.count > 0 }
        return ColumnChart(
            title: measure == .cost ? "Charging cost" : "Energy added",
            columns: charged.map { column in
                let totals = column.charges
                let fast = totals.energyAdded * (totals.fastShare ?? 0)
                return .init(start: column.start, parts: measure == .cost
                    ? [.init(name: "Cost", tone: .charge, value: totals.cost ?? 0)]
                    : [
                        .init(name: ChargeKind.slow.title, tone: ChargeKind.slow.tone, value: totals.energyAdded - fast),
                        .init(name: ChargeKind.fast.title, tone: ChargeKind.fast.tone, value: fast)
                    ])
            },
            unit: snapshot.period.column,
            summary: measure == .cost
                ? ValueFormatting.chargeCost(snapshot.charges.cost)
                : ValueFormatting.energy(snapshot.charges.energyAdded),
            identifier: "ledger-chart-\(measure.rawValue)",
            format: { measure == .cost ? ValueFormatting.currency($0) : ValueFormatting.energy($0) }
        )
        .id(measure)
    }

    private func breakdown(_ snapshot: InsightsSnapshot) -> some View {
        PlainSection("Breakdown") {
            LazyVStack(spacing: 12) {
                ForEach(snapshot.columns.reversed().filter { $0.charges.count > 0 }) { column in
                    DetailRow(
                        title: name(of: column, in: snapshot.period, locale: locale),
                        value: line([
                            column.charges.count == 1
                                ? locale.appString("1 session")
                                : locale.appFormat("%@ sessions", column.charges.count.formatted()),
                            ValueFormatting.energy(column.charges.energyAdded),
                            (column.charges.cost ?? 0) > 0 ? ValueFormatting.currency(column.charges.cost) : nil
                        ])
                    )
                }
            }
        }
    }
}

/// Where charging energy comes from, weighted by kilowatt-hours.
///
/// Grouped by address, with each place drawn in proportion to what was delivered
/// there. A pin per session would say only where the car stopped.
private struct ChargingMapCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    let sites: [ChargingSite]
    @State private var isShowingMap = false
    @State private var fullScreenPosition = MapCameraPosition.automatic
    @State private var selectedSite: ChargingSite?

    var body: some View {
        PlainSection("Charging places", subtitle: "Sized by the energy added there") {
            if sites.isEmpty {
                ChartNeedsMoreHistory(needs: "a charge that reports where it was")
            } else {
                preview
                    .fullScreenCover(isPresented: $isShowingMap) { fullScreenMap }
                VStack(spacing: 12) {
                    ForEach(sites) { DetailRow(title: $0.name, value: reading($0)) }
                }
            }
        }
    }

    private func overview(_ scale: PlaceMapScale) -> MapCameraPosition {
        .region(scale.region(fitting: sites.map(\.mapCoordinate)))
    }

    private var preview: some View {
        Button {
            selectedSite = nil
            fullScreenPosition = overview(.fullScreen)
            isShowingMap = true
        } label: {
            ZStack {
                DS.elevated
                map(position: .constant(overview(.preview)), interactionModes: [], interactive: false)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .frame(height: 340)
            .overlay(alignment: .topTrailing) {
                FloatingControlLabel(symbol: "arrow.up.left.and.arrow.down.right", isInteractive: false)
                    .padding(12)
                    .allowsHitTesting(false)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .pageMap()
        .accessibilityLabel("Charging places")
        .accessibilityHint("Opens the map full screen")
        .accessibilityIdentifier("charging-map")
    }

    private var fullScreenMap: some View {
        ZStack(alignment: .bottom) {
            map(position: $fullScreenPosition, interactionModes: [.pan, .zoom], interactive: true)
                .ignoresSafeArea()
            if let site = selectedSite {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(site.name).textRole(.title).foregroundStyle(DS.textPrimary)
                            Text(reading(site)).textRole(.caption).foregroundStyle(DS.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Button { selectedSite = nil } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.title3)
                                .foregroundStyle(DS.textTertiary)
                                .frame(width: 44, height: 44, alignment: .topTrailing)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear the selection")
                    }
                }
                .padding(DS.cardPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(ShellSurface(shape: .rect(cornerRadius: DS.cardRadius, style: .continuous)))
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
                .readableColumn()
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("charging-map-selection")
            }
        }
        .onChange(of: sites) {
            selectedSite = nil
            fullScreenPosition = overview(.fullScreen)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            ShellGlassGroup {
                HStack {
                    FloatingControl(title: "Close the map", symbol: "xmark") { isShowingMap = false }
                        .accessibilityIdentifier("charging-map-close")
                    Spacer()
                    FloatingControl(title: "Show everything", symbol: "arrow.up.left.and.down.right.magnifyingglass") {
                        Haptics.impact()
                        selectedSite = nil
                        withAnimation(reduceMotion ? nil : DS.stateAnimation) { fullScreenPosition = overview(.fullScreen) }
                    }
                    .accessibilityIdentifier("charging-map-reset")
                }
            }
            .padding(.horizontal, DS.pagePadding)
            .padding(.vertical, 8)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("charging-map-screen")
    }

    private func map(
        position: Binding<MapCameraPosition>,
        interactionModes: MapInteractionModes,
        interactive: Bool
    ) -> some View {
        Map(position: position, interactionModes: interactionModes) {
            ForEach(sites) { site in
                let isSelected = interactive && selectedSite?.id == site.id
                Annotation(site.name, coordinate: site.mapCoordinate) {
                    if interactive {
                        Button {
                            Haptics.selection()
                            withAnimation(reduceMotion ? nil : DS.stateAnimation) {
                                selectedSite = site
                            }
                        } label: {
                            SiteBubble(share: site.share, isSelected: isSelected)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(.circle)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(site.name)
                        .accessibilityValue(reading(site))
                    } else {
                        SiteBubble(share: site.share, isSelected: false)
                            .accessibilityElement()
                            .accessibilityLabel(site.name)
                            .accessibilityValue(reading(site))
                    }
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
    }

    private func reading(_ site: ChargingSite) -> String {
        line([site.sessions.formatted() + "×", ValueFormatting.energy(site.energyAdded), site.cost.map { ValueFormatting.currency($0) }, ValueFormatting.percentage(site.share, digits: 0)])
    }
}

private extension ChargingSite {
    var mapCoordinate: CLLocationCoordinate2D {
        CoordinateDTO(latitude: latitude, longitude: longitude).mapCoordinate
    }
}

private struct SiteBubble: View {
    let share: Double
    var isSelected = false

    var body: some View {
        // By area, so a place with twice the energy looks twice the size.
        let size = min(max(sqrt(share) * 72, 14), 60)
        Circle()
            .fill(Tone.charge.fill.opacity(isSelected ? 0.55 : 0.35))
            .overlay { Circle().strokeBorder(Tone.charge.fill, lineWidth: isSelected ? 2.5 : 1.5) }
            .frame(width: size, height: size)
    }
}

// MARK: - Driving

struct DrivingEfficiencyView: View {
    private enum Measure: String { case distance, use }

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.locale) private var locale
    let model: InsightsModel
    @Binding var period: InsightsPeriod
    @State private var measure = Measure.distance

    private var units: UnitsDTO { environment.statusUnits ?? .metricDefaults }

    var body: some View {
        DetailPage {
            if let snapshot = model.snapshot, snapshot.drives.count > 0 {
                page(snapshot)
            } else {
                VStack(spacing: 12) {
                    EmptyState(
                        title: "No drives in this period",
                        message: "Choose a longer period to see more.",
                        symbol: "road.lanes"
                    )
                    InsightsPeriodMenu(period: $period) {
                        HStack(spacing: 6) {
                            Text(locale.appString(period.title))
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2.weight(.bold))
                                .accessibilityHidden(true)
                        }
                        .textRole(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(Tone.live.text)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .background(Tone.live.wash, in: .capsule)
                        .contentShape(.capsule)
                    }
                    .accessibilityIdentifier("empty-period-picker")
                }
            }
        }
        .refreshable { await environment.refreshHistory() }
        .navigationTitle("Driving and consumption")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                InsightsPeriodMenu(period: $period) {
                    HStack(spacing: 4) {
                        Text(locale.appString(period.title))
                            .textRole(.caption)
                            .fontWeight(.semibold)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2.weight(.bold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(Tone.live.text)
                }
                .accessibilityIdentifier("detail-period-menu")
            }
        }
        .accessibilityIdentifier("driving-efficiency-screen")
    }

    @ViewBuilder private func page(_ snapshot: InsightsSnapshot) -> some View {
        let totals = snapshot.drives
        Headline(lead: snapshot.consumption(locale, units: units), detail: locale.appString(snapshot.period.title))
            .overviewCard(.live, symbol: "car.fill")
        VStack {
            Extremes(snapshot: snapshot, units: units)
        }
        TileGrid {
            MetricTile(
                title: "Distance", value: ValueFormatting.distance(totals.distance, units: units, digits: 0), isInset: false
            )
            MetricTile(
                title: "Average use", value: averageUse(totals, units: units), detail: "Weighted by distance", isInset: false
            )
            MetricTile(title: "Energy used", value: ValueFormatting.energy(totals.energy), isInset: false)
            MetricTile(
                title: "Time driving", value: ValueFormatting.duration(minutes: totals.minutes),
                detail: totals.count == 1
                    ? locale.appString("1 drive") : locale.appFormat("%@ drives", totals.count.formatted()),
                isInset: false
            )
        }
        PlainSection(snapshot.period.column == .day ? "By day" : "By month") {
            SegmentedCapsule(selection: $measure, options: [
                .init(value: .distance, title: "Distance", name: "distance"),
                .init(value: .use, title: "Consumption", name: "use")
            ])
            chart(snapshot)
        }
        TemperatureChart(bands: snapshot.temperatures, units: units)
    }

    private func chart(_ snapshot: InsightsSnapshot) -> some View {
        let isDistance = measure == .distance
        let columns: [ColumnChart.Column] = snapshot.columns.compactMap { column in
            let value = isDistance
                ? units.displayDistance(column.drives.distance) : units.displayEfficiency(column.drives.efficiency)
            guard let value, value > 0 else { return nil }
            return .init(start: column.start, parts: [
                .init(name: isDistance ? "Distance" : "Consumption", tone: .live, value: value)
            ])
        }
        let symbol = isDistance ? units.lengthSymbol : units.efficiencySymbol
        return ColumnChart(
            title: isDistance ? "Distance" : "Consumption",
            columns: columns,
            unit: snapshot.period.column,
            summary: isDistance
                ? ValueFormatting.distance(snapshot.drives.distance, units: units, digits: 0)
                : averageUse(snapshot.drives, units: units),
            identifier: "driving-chart-\(measure.rawValue)",
            format: { ValueFormatting.number($0, unit: symbol, digits: 0) }
        )
        .id(measure)
    }
}

/// What the weather costs.
private struct TemperatureChart: View {
    @Environment(\.locale) private var locale
    let bands: [TemperatureBand]
    let units: UnitsDTO
    @State private var selected: String?

    private var reading: TemperatureBand? { bands.first { $0.label == selected } }

    private var caption: String {
        if let reading {
            return line([
                reading.label,
                ValueFormatting.efficiency(reading.efficiency, units: units, digits: 0),
                reading.drives == 1
                    ? locale.appString("1 drive") : locale.appFormat("%@ drives", reading.drives.formatted())
            ])
        }
        guard let penalty = TemperatureBand.coldPenalty(bands), penalty.ratio >= 0.01 else {
            return locale.appString("Weighted by distance")
        }
        return locale.appFormat(
            "At %1$@ the car uses %2$@ more than at its thriftiest.",
            penalty.band.label, ValueFormatting.percentage(penalty.ratio, digits: 0)
        )
    }

    var body: some View {
        PlainSection("Consumption by outside temperature") {
            if bands.count < 2 {
                ChartNeedsMoreHistory(needs: "drives in more than one range of temperatures")
            } else {
                Text(caption)
                    .textRole(.micro)
                    .foregroundStyle(reading == nil ? DS.textSecondary : DS.textPrimary)
                Chart(bands) { band in
                    BarMark(
                        x: .value("Temperature", band.label),
                        y: .value("Consumption", units.displayEfficiency(band.efficiency) ?? band.efficiency),
                        width: .ratio(0.62)
                    )
                    .foregroundStyle(Tone.live.fill)
                    .opacity(reading == nil || reading == band ? 1 : 0.4)
                    .cornerRadius(4)
                }
                .chartXSelection(value: $selected)
                .chartXScale(domain: bands.map(\.label))
                .chartXAxis {
                    AxisMarks { _ in AxisValueLabel().font(.caption2).foregroundStyle(DS.textTertiary) }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                        AxisGridLine().foregroundStyle(DS.hairline)
                        AxisValueLabel {
                            if let number = value.as(Double.self) {
                                Text(number.formatted(.number.precision(.fractionLength(0))))
                                    .textRole(.micro)
                                    .foregroundStyle(DS.textTertiary)
                            }
                        }
                    }
                }
                .frame(height: 180)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(locale.appString("Consumption by outside temperature"))
                .accessibilityValue(caption)
                .accessibilityIdentifier("temperature-chart")
                .sensoryFeedback(.selection, trigger: reading?.label) { old, new in old != nil && new != nil }
            }
        }
    }
}

/// Both the preview and the drill-down use the same share of energy added.
struct ChargeRing: View {
    let share: Double
    let selection: ChargeKind?

    var body: some View {
        Chart {
            ForEach(ChargeKind.allCases, id: \.self) { kind in
                let fraction = kind == .fast ? share : 1 - share
                if fraction > 0 {
                    SectorMark(
                        angle: .value("kWh", fraction), innerRadius: .ratio(0.30),
                        outerRadius: .ratio(selection == nil || kind == selection ? 1 : 0.91),
                        angularInset: fraction == 1 ? 0 : 1.6
                    )
                    .cornerRadius(7)
                    .foregroundStyle(kind.tone.fill.opacity(selection == nil || kind == selection ? 1 : 0.52))
                    .annotation(position: .overlay) {
                        if fraction > 0.14 {
                            Image(systemName: kind.symbol).font(.body.bold()).foregroundStyle(.white)
                        }
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .accessibilityHidden(true)
    }
}

struct ChargeLegend: View {
    @Environment(\.locale) private var locale
    let share: Double

    var body: some View {
        ForEach(ChargeKind.allCases, id: \.self) { kind in
            HStack(spacing: 6) {
                Circle().fill(kind.tone.fill).frame(width: 8, height: 8)
                Text(locale.appString(kind.title)).foregroundStyle(DS.textSecondary)
                Spacer(minLength: 0)
                Text(ValueFormatting.percentage(kind == .fast ? share : 1 - share)).fontWeight(.semibold)
            }
            .textRole(.caption)
            .accessibilityElement(children: .combine)
        }
    }
}

struct ChargingMixView: View {
    @Environment(ShellModel.self) private var shell
    @Environment(\.locale) private var locale
    let model: InsightsModel
    @Binding var period: InsightsPeriod
    @State private var selection: ChargeKind?
    @State private var angle: Double?

    var body: some View {
        DetailPage {
            if let snapshot = model.snapshot {
                let sessions = snapshot.sessions.filter { selection == nil || $0.kind == selection }
                GlassCard {
                    VStack(spacing: 8) {
                        Text(line([locale.appString(selection?.title ?? "All"), locale.appString("Energy added")]))
                            .textRole(.caption).foregroundStyle(DS.textSecondary)
                        let measured = sessions.compactMap(\.energyAdded)
                        Text(measured.isEmpty ? "—" : ValueFormatting.energy(measured.reduce(0, +)))
                            .textRole(.reading)
                        if let share = snapshot.charges.fastShare {
                            ChargeRing(share: share, selection: selection)
                                .chartAngleSelection(value: $angle)
                                .onChange(of: angle) { _, value in
                                    guard let value else { return }
                                    choose(share == 1 || value < share ? .fast : .slow)
                                }
                                .aspectRatio(1, contentMode: .fit)
                                .frame(maxWidth: 240)
                            ChargeLegend(share: share)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                ScrollView(.horizontal) {
                    ShellGlassGroup {
                        HStack(spacing: 8) {
                            chip(nil)
                            ForEach(ChargeKind.allCases, id: \.self) { chip($0) }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .scrollIndicators(.hidden)
                HStack {
                    Text("Sessions").textRole(.title)
                    Text(sessions.count.formatted()).textRole(.body).foregroundStyle(DS.textSecondary)
                    Spacer()
                }
                if sessions.isEmpty {
                    EmptyState(title: "No charges in this period", message: "Choose a longer period to see more.", symbol: "bolt.slash")
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(sessions) { session in row(session) }
                    }
                }
            } else {
                SkeletonCard(height: 320)
            }
        }
        .navigationTitle("Charging type")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                InsightsPeriodMenu(period: $period) {
                    HStack(spacing: 4) {
                        Text(locale.appString(period.title)).textRole(.caption)
                        Image(systemName: "chevron.down").font(.caption)
                    }
                }
            }
        }
        .onChange(of: period) { choose(nil) }
    }

    private func choose(_ kind: ChargeKind?) {
        if selection != kind { Haptics.selection() }
        selection = kind
    }

    private func chip(_ kind: ChargeKind?) -> some View {
        Button {
            angle = nil
            choose(kind)
        } label: {
            Label(locale.appString(kind?.title ?? "All"), systemImage: kind?.symbol ?? "square.grid.2x2.fill")
                .textRole(.body)
                .foregroundStyle(selection == kind ? DS.textPrimary : DS.textSecondary)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .modifier(ShellSurface(shape: .capsule, isInteractive: true))
                .overlay { if selection == kind { Capsule().strokeBorder(Tone.live.fill, lineWidth: 1.5) } }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selection == kind ? .isSelected : [])
        .accessibilityIdentifier("mix-\(kind?.rawValue ?? "all")")
    }

    private func row(_ session: ChargeEntry) -> some View {
        let kind = session.kind
        return Button { shell.activity = .charge(session) } label: {
            AdaptiveRow {
                HStack(spacing: 12) {
                    Image(systemName: kind.symbol).foregroundStyle(kind.tone.text)
                        .frame(width: 40, height: 40)
                        .background(DS.surface, in: .rect(cornerRadius: 12))
                        .accessibilityLabel(locale.appString(kind.title))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(session.address ?? locale.appString("Location not reported")).textRole(.title)
                        Text(ValueFormatting.date(session.start)).textRole(.caption).foregroundStyle(DS.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                RowEnd {
                    Text(ValueFormatting.energy(session.energyAdded)).textRole(.title)
                    if let cost = session.cost { Text(ValueFormatting.chargeCost(cost)).textRole(.caption) }
                }
            }
            .padding(14)
            .multilineTextAlignment(.leading)
            .activitySurface(tone: kind.tone)
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(TapOnlyButtonStyle())
        .accessibilityIdentifier("session-\(session.id)")
    }
}
