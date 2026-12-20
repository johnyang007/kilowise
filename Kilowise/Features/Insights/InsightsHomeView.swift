import SwiftData
import SwiftUI

enum InsightsRoute: Hashable { case battery, charging, driving }

/// What it all adds up to: where the car went, how the pack is ageing, and what
/// the electricity cost and did.
struct InsightsHomeView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var colorScheme
    @SceneStorage("insights-period") private var period = InsightsPeriod.month
    @State private var day = Calendar.current.startOfDay(for: .now)
    @State private var model = InsightsModel()
    @State private var path = NavigationPath()
    @State private var isShowingFootprint = false

    var body: some View {
        RootPage(path: $path) {
            WidthReader { isWide in
                ScrollView {
                    VStack(spacing: DS.cardSpacing) {
                        SegmentedCapsule(selection: $period, options: InsightsPeriod.allCases.map {
                            .init(value: $0, title: $0.title, name: $0.rawValue)
                        })
                        .frame(maxWidth: 480)
                        if environment.isOffline { OfflineBanner() }
                        content(isWide: isWide)
                    }
                    .padding(.horizontal, DS.pagePadding)
                    .padding(.bottom, 16)
                    .readableColumn(isWide ? DS.wideReadableWidth : DS.readableWidth)
                }
                .refreshable {
                    await environment.refreshStatus()
                    await environment.refreshHistory()
                }
            }
            .navigationDestination(for: InsightsRoute.self) { route in
                switch route {
                case .battery: BatteryHealthDetailView(model: model)
                case .charging: ChargingLedgerView(model: model)
                case .driving: DrivingEfficiencyView(model: model)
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
            if let snapshot = model.snapshot {
                FullScreenFootprintView(snapshot: snapshot, footprint: model.footprint, appearance: colorScheme)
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
                    battery.frame(maxWidth: .infinity)
                    VStack(spacing: DS.cardSpacing) { figures(snapshot) }.frame(maxWidth: .infinity)
                }
            } else {
                battery
                figures(snapshot)
            }
        } else {
            SkeletonCard(height: 260)
            SkeletonCard(height: 170)
            SkeletonCard(height: 170)
        }
    }

    private var vehicleKey: String {
        "\(environment.selectedProfile?.id.uuidString ?? "")-\(environment.selectedVehicle?.id ?? 0)"
    }

    private var battery: some View {
        Button { path.append(InsightsRoute.battery) } label: {
            BatteryHealthCard(
                health: environment.fleet.battery, trend: model.battery, units: environment.statusUnits
            )
        }
        .buttonStyle(TapOnlyButtonStyle())
        .accessibilityIdentifier("battery-health-card")
    }

    @ViewBuilder private func figures(_ snapshot: InsightsSnapshot) -> some View {
        Button { path.append(InsightsRoute.charging) } label: { ChargingLedgerCard(totals: snapshot.charges) }
            .buttonStyle(TapOnlyButtonStyle())
            .accessibilityIdentifier("charging-ledger-card")
        Button { path.append(InsightsRoute.driving) } label: {
            DrivingEfficiencyCard(snapshot: snapshot, units: environment.statusUnits)
        }
        .buttonStyle(TapOnlyButtonStyle())
        .accessibilityIdentifier("driving-efficiency-card")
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
