import SwiftData
import SwiftUI

enum InsightsRoute: Hashable { case battery, charging, driving, mix }

/// What it all adds up to: where the car went, how the pack is ageing, and what
/// the electricity cost and did.
struct InsightsHomeView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(ShellModel.self) private var shell
    @Binding var period: InsightsPeriod
    @State private var day = Calendar.current.startOfDay(for: .now)
    @State private var model = InsightsModel()
    @State private var isShowingFootprint = false

    var body: some View {
        RootPage(.insights) {
            WidthReader { isWide in
                let width = isWide ? DS.wideReadableWidth : DS.readableWidth
                let compact = verticalSizeClass == .compact || typeSize.isAccessibilitySize
                ScrollViewReader { scrollProxy in
                    ScrollView {
                        VStack(spacing: DS.cardSpacing) {
                            Color.clear.frame(height: 0).id("insights-top")
                            if compact, let snapshot = model.snapshot { contextLine(snapshot) }
                            content(isWide: isWide)
                        }
                        .padding(.horizontal, DS.pagePadding)
                        .padding(.bottom, 16)
                        .readableColumn(width)
                    }
                    .refreshable {
                        await environment.refreshStatus()
                        await environment.refreshHistory()
                    }
                    .onChange(of: shell.scrollToTopCount[.insights]) { _, _ in
                        withAnimation(reduceMotion ? nil : DS.stateAnimation) {
                            scrollProxy.scrollTo("insights-top", anchor: .top)
                        }
                    }
                }
                .pinnedPageHeader(readableWidth: width) {
                    if environment.isOffline { OfflineBanner() }
                    HStack(spacing: 10) {
                        InsightsPeriodMenu(period: $period) {
                            HStack(spacing: 8) {
                                Text(locale.appString(period.title)).textRole(.body).lineLimit(1).minimumScaleFactor(0.75)
                                Image(systemName: "chevron.down").font(.caption.bold())
                            }
                            .foregroundStyle(DS.textPrimary)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .modifier(ShellSurface(shape: .capsule))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("insights-period")
                        Spacer(minLength: 0)
                        SettingsButton()
                    }
                    .padding(.vertical, 6)
                    if let snapshot = model.snapshot {
                        Headline(lead: overview(snapshot), role: compact ? .title : .conclusion)
                            .accessibilityIdentifier("insights-overview")
                    }
                    if !compact, let snapshot = model.snapshot { contextLine(snapshot).padding(.vertical, 6) }
                }
            }
            .navigationDestination(for: InsightsRoute.self) { route in
                switch route {
                case .mix: ChargingMixView(model: model, period: $period)
                case .battery: BatteryHealthDetailView(model: model)
                case .charging: ChargingLedgerView(model: model, period: $period)
                case .driving: DrivingEfficiencyView(model: model, period: $period)
                }
            }
            .appRoutes()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("insights-screen")
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            day = Calendar.current.startOfDay(for: .now)
        }
        .task(id: InsightsModel.key(environment, period: period, day: day)) {
            await model.load(environment: environment, context: context, period: period)
        }
        .task(id: FootprintKey(
            car: environment.selectedCar, revision: environment.historyRevision,
            isOffline: environment.isOffline, period: period, day: day
        )) {
            await model.loadFootprint(environment: environment, period: period)
        }
        .fullScreenCover(isPresented: $isShowingFootprint) {
            if model.snapshot != nil {
                FullScreenFootprintView(model: model, period: $period, appearance: colorScheme)
            }
        }
    }

    private struct FootprintKey: Equatable {
        let car: CarIdentity?
        let revision: Int
        /// Coming back online is worth another try.
        let isOffline: Bool
        let period: InsightsPeriod
        let day: Date
    }

    private func contextLine(_ snapshot: InsightsSnapshot) -> some View {
        Text(line([environment.selectedVehicle?.name, locale.appString(snapshot.period.title),
                   snapshot.comparison == nil ? nil : locale.appString("vs. previous period")]))
            .textRole(.caption).foregroundStyle(DS.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func content(isWide: Bool) -> some View {
        if let snapshot = model.snapshot {
            if let coverage = model.coverage { HistoryNotice(text: coverage, vehicle: vehicleKey) }
            FootprintPreviewCard(
                snapshot: snapshot, footprint: model.footprint, height: isWide ? 380 : 260,
                retry: { Task { await model.loadFootprint(environment: environment, period: period) } },
                open: { isShowingFootprint = true }
            )
            if isWide {
                HStack(alignment: .top, spacing: DS.cardSpacing) {
                    VStack(spacing: DS.cardSpacing) { battery; mix(snapshot) }.frame(maxWidth: .infinity)
                    VStack(spacing: DS.cardSpacing) { figures(snapshot) }.frame(maxWidth: .infinity)
                }
            } else {
                figures(snapshot)
                battery
                mix(snapshot)
            }
        } else {
            SkeletonCard(height: 260)
            SkeletonCard(height: 170)
            SkeletonCard(height: 170)
        }
    }

    private func overview(_ snapshot: InsightsSnapshot) -> String {
        if let comparison = snapshot.comparison, comparison.previousDrives.count > 0,
           snapshot.drives.distance > comparison.previousDrives.distance, let savings = comparison.savings, savings > 0 {
            return locale.appString("Drove farther and spent less.")
        }
        if snapshot.drives.count > 0 {
            return locale.appFormat("Drove %@.", ValueFormatting.distance(snapshot.drives.distance, units: environment.statusUnits, digits: 0))
        }
        if snapshot.charges.count > 0 {
            return locale.appFormat("Added %@.", ValueFormatting.energy(snapshot.charges.energyAdded))
        }
        return locale.appString("No records yet.")
    }

    private var vehicleKey: String {
        "\(environment.selectedProfile?.id.uuidString ?? "")-\(environment.selectedVehicle?.id ?? 0)"
    }

    private var battery: some View {
        Button { shell.open(InsightsRoute.battery) } label: {
            BatteryHealthCard(
                health: environment.fleet.battery, trend: model.battery, units: environment.statusUnits
            )
        }
        .buttonStyle(TapOnlyButtonStyle())
        .accessibilityIdentifier("battery-health-card")
    }

    private func mix(_ snapshot: InsightsSnapshot) -> some View {
        Button { shell.open(InsightsRoute.mix) } label: {
            PlainSection("Charging type", opens: true) {
                AdaptiveRow {
                    if let share = snapshot.charges.fastShare {
                        ChargeRing(share: share, selection: nil)
                            .frame(width: 112, height: 112)
                            .allowsHitTesting(false)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text(ValueFormatting.energy(snapshot.charges.energyAdded)).textRole(.metric)
                        if let share = snapshot.charges.fastShare {
                            ChargeLegend(share: share)
                        } else {
                            Text(locale.appString(snapshot.charges.count == 0 ? "No charges in this period" : "Not recorded"))
                                .textRole(.body).foregroundStyle(DS.textSecondary)
                        }
                    }
                }
            }
            .multilineTextAlignment(.leading)
        }
        .buttonStyle(TapOnlyButtonStyle())
        .accessibilityIdentifier("charge-mix-card")
    }

    @ViewBuilder private func figures(_ snapshot: InsightsSnapshot) -> some View {
        Button { shell.open(InsightsRoute.charging) } label: { ChargingLedgerCard(snapshot: snapshot) }
            .buttonStyle(TapOnlyButtonStyle())
            .accessibilityIdentifier("charging-ledger-card")
        Button { shell.open(InsightsRoute.driving) } label: {
            DrivingEfficiencyCard(snapshot: snapshot, units: environment.statusUnits)
        }
        .buttonStyle(TapOnlyButtonStyle())
        .accessibilityIdentifier("driving-efficiency-card")
    }
}

/// Shared period picker menu for Insights subpages and full-screen footprint.
struct InsightsPeriodMenu<Label: View>: View {
    @Environment(\.locale) private var locale
    @Binding var period: InsightsPeriod
    @ViewBuilder let label: Label

    var body: some View {
        Menu {
            ForEach(InsightsPeriod.allCases, id: \.self) { item in
                Button { period = item } label: {
                    if item == period {
                        SwiftUI.Label(locale.appString(item.title), systemImage: "checkmark")
                    } else {
                        Text(locale.appString(item.title))
                    }
                }
                .accessibilityIdentifier("period-\(item.rawValue)")
            }
        } label: { label }
            .accessibilityLabel("Period")
            .accessibilityValue(locale.appString(period.title))
    }
}

/// Why the page looks thin, until it is told to go away.
private struct HistoryNotice: View {
    @Environment(\.locale) private var locale
    let text: String
    @AppStorage private var isDismissed: Bool

    init(text: String, vehicle: String) {
        self.text = text
        _isDismissed = AppStorage(wrappedValue: false, "history-notice-dismissed-\(vehicle)")
    }

    var body: some View {
        if !isDismissed {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "hourglass").foregroundStyle(Tone.live.text).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Still collecting history").textRole(.caption).foregroundStyle(DS.textPrimary)
                    Text(text).textRole(.micro).foregroundStyle(DS.textSecondary)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                Button { isDismissed = true } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(DS.textSecondary)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .padding(-10)
                .accessibilityLabel("Dismiss")
                .accessibilityIdentifier("history-notice-dismiss")
            }
            .padding(14)
            .background(Tone.live.wash, in: .rect(cornerRadius: DS.insetRadius, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("history-notice")
        }
    }
}
