import SwiftData
import SwiftUI

/// Everything that can be pushed inside a tab.
enum AppRoute: Hashable {
    case tyres
    case drive(Int)
    case charge(Int)
}

extension View {
    func appRoutes() -> some View {
        navigationDestination(for: AppRoute.self) { route in
            switch route {
            case .tyres: TyrePressureView()
            case .drive(let id): DriveDetailView(driveID: id)
            case .charge(let id): ChargeDetailView(chargeID: id)
            }
        }
    }
}

/// The car, now. One card that changes with what it is doing, its tyres, and the
/// last thing it did.
struct VehicleNowView: View {
    private enum Cover: Identifiable {
        case liveMap
        case location(CoordinateDTO)
        var id: String {
            switch self {
            case .liveMap: "live"
            case .location: "location"
            }
        }
    }

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.presentSettings) private var presentSettings
    @Environment(ShellModel.self) private var shell
    @State private var cover: Cover?
    @State private var latest: LatestActivity?

    var body: some View {
        RootPage(.vehicle) {
            WidthReader { isWide in
                ScrollView {
                    VStack(spacing: DS.cardSpacing) {
                        VehicleHeader()
                        banners
                        if isWide {
                            HStack(alignment: .top, spacing: DS.cardSpacing) {
                                hero(includesMilestones: false).frame(maxWidth: .infinity)
                                VStack(spacing: DS.cardSpacing) {
                                    milestones
                                    below
                                }
                                .frame(maxWidth: .infinity)
                            }
                        } else {
                            hero(includesMilestones: true)
                            below
                        }
                    }
                    .padding(.horizontal, DS.pagePadding)
                    .padding(.bottom, 16)
                    .readableColumn(isWide ? DS.wideReadableWidth : DS.readableWidth)
                }
                .refreshable { await refresh() }
                .swipeToSwitchVehicle()
            }
            .appRoutes()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("vehicle-now-screen")
        }
        .fullScreenCover(item: $cover) { cover in
            switch cover {
            case .liveMap: LiveMapScreen()
            case .location(let coordinate): CarLocationView(coordinate: coordinate)
            }
        }
        .task(id: LatestKey(
            car: environment.selectedCar,
            revision: environment.historyRevision,
            placesRevision: environment.placeAddresses.revision
        )) {
            latest = LatestActivity.load(environment: environment, context: context)
        }
        // The stream follows one car. The others are asked, now and then, while
        // somebody is looking at the row of them.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: AppEnvironment.Cadence.otherVehicles)
                guard !Task.isCancelled else { return }
                await environment.refreshOtherVehicles()
            }
        }
    }

    private struct LatestKey: Equatable {
        let car: CarIdentity?
        let revision: Int
        let placesRevision: Int
    }

    // MARK: - Cards

    @ViewBuilder private var banners: some View {
        if environment.isDemoMode {
            Button { presentSettings() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles").accessibilityHidden(true)
                    Text("Demo data")
                    Spacer(minLength: 8)
                    DisclosureChevron()
                }
                .textRole(.caption)
                .foregroundStyle(Tone.live.text)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(Tone.live.wash, in: .rect(cornerRadius: DS.insetRadius, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens Settings")
            .accessibilityIdentifier("demo-banner")
        }
        if environment.isOffline { OfflineBanner() }
    }

    @ViewBuilder private func hero(includesMilestones: Bool) -> some View {
        ZStack(alignment: .top) {
            if let status = environment.status {
                if environment.isLiveDriving {
                    DrivingHeroCard(status: status) { cover = .liveMap }.transition(.opacity)
                } else if environment.isLiveCharging {
                    ChargingHeroCard(status: status, includesMilestones: includesMilestones).transition(.opacity)
                } else {
                    ParkedHeroCard(status: status) { openLocation() }.transition(.opacity)
                }
            } else if let message = environment.lastError, !environment.isStatusRefreshing {
                ErrorCard(title: "Status not available yet", message: message) { environment.requestStatusRefresh() }
            } else {
                LoadingPanel(title: "Updating status")
            }
        }
        .animation(reduceMotion ? nil : DS.stateAnimation, value: environment.isLiveDriving)
        .animation(reduceMotion ? nil : DS.stateAnimation, value: environment.isLiveCharging)
    }

    @ViewBuilder private var milestones: some View {
        if environment.isLiveCharging, let projection = environment.chargeProjection, !projection.isComplete {
            SectionCard("When it reaches") {
                ChargeMilestones(
                    projection: projection,
                    carHoursToFull: environment.status?.chargingDetails?.reportedTimeToFull,
                    isFoldable: false
                )
            }
        }
    }

    @ViewBuilder private var below: some View {
        Button { shell.open(AppRoute.tyres) } label: { CompactTyreWidget(snapshot: environment.tyreSnapshot) }
            .buttonStyle(.plain)
        if let latest {
            Button { shell.open(latest.route) } label: { LatestActivityCard(activity: latest) }
                .buttonStyle(.plain)
        }
    }

    private func openLocation() {
        let coordinate = [environment.status, environment.lastLiveStatus].lazy
            .compactMap { $0?.carGeodata?.location }
            .first(where: \.isReported)
        if let coordinate { cover = .location(coordinate) }
    }

    private func refresh() async {
        await environment.refreshStatus()
        await environment.refreshHistory()
        await environment.refreshOtherVehicles()
    }
}

/// The last thing the car finished doing.
///
/// Values, not store records: this is held on screen across a sync, and reading
/// a record after a server or the demo has been deleted ends the app.
enum LatestActivity: Equatable {
    case drive(DriveEntry)
    case charge(ChargeEntry)

    var route: AppRoute {
        switch self {
        case .drive(let entry): .drive(entry.id)
        case .charge(let entry): .charge(entry.id)
        }
    }

    static func latest(
        drive: DriveRecord?,
        charge: ChargeRecord?,
        fallback: (CoordinateDTO) -> String? = { _ in nil }
    ) -> LatestActivity? {
        switch (drive, charge) {
        case let (drive?, charge?):
            (drive.endDate ?? .distantPast) >= (charge.endDate ?? .distantPast)
                ? .drive(DriveEntry(drive, fallback: fallback))
                : .charge(ChargeEntry(charge, fallback: fallback))
        case let (drive?, nil): .drive(DriveEntry(drive, fallback: fallback))
        case let (nil, charge?): .charge(ChargeEntry(charge, fallback: fallback))
        case (nil, nil): nil
        }
    }

    @MainActor
    static func load(environment: AppEnvironment, context: ModelContext) -> LatestActivity? {
        guard let profile = environment.selectedProfile, let vehicle = environment.selectedVehicle else { return nil }
        let drive = DriveRepository(context: context).latest(serverID: profile.id, carID: vehicle.id)
        let charge = ChargeRepository(context: context).latest(serverID: profile.id, carID: vehicle.id)
        environment.enqueueMissingPlaceNames(
            for: drive.map { [$0] } ?? [],
            charges: charge.map { [$0] } ?? []
        )
        return latest(drive: drive, charge: charge) { environment.placeAddresses.cachedName(for: $0) }
    }
}

private struct LatestActivityCard: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.locale) private var locale
    let activity: LatestActivity

    var body: some View {
        GlassCard(padding: 12) {
            HStack(spacing: 12) {
                picture
                VStack(alignment: .leading, spacing: 3) {
                    Text(kicker).textRole(.micro).foregroundStyle(DS.textTertiary)
                    Text(title).textRole(.title).foregroundStyle(DS.textPrimary).lineLimit(2)
                    Text(detail).textRole(.caption).foregroundStyle(DS.textSecondary).lineLimit(2)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                DisclosureChevron()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("latest-activity-card")
    }

    @ViewBuilder private var picture: some View {
        switch activity {
        case .drive(let entry):
            RouteThumbnailView(cacheKey: entry.cacheKey, driveID: entry.id, width: 74, isCompleted: entry.end != nil)
        case .charge(let entry):
            Image(systemName: entry.kind.symbol)
                .font(.title2)
                .foregroundStyle(entry.kind.tone.text)
                .frame(width: 58, height: 58)
                .background(entry.kind.tone.wash, in: .rect(cornerRadius: DS.insetRadius, style: .continuous))
                .accessibilityHidden(true)
        }
    }

    private var kicker: String {
        switch activity {
        case .drive(let entry):
            "\(locale.appString("Latest drive")) · \(ValueFormatting.date(entry.end))"
        case .charge(let entry):
            "\(locale.appString("Latest charge")) · \(ValueFormatting.date(entry.end))"
        }
    }

    private var title: String {
        switch activity {
        case .drive(let entry): entry.route(locale: locale)
        case .charge(let entry): entry.address ?? locale.appString("Location not reported")
        }
    }

    private var detail: String {
        switch activity {
        case .drive(let entry):
            [
                ValueFormatting.distance(entry.distance, units: environment.statusUnits),
                ValueFormatting.duration(minutes: entry.minutes),
                entry.efficiency.map { ValueFormatting.efficiency($0, units: environment.statusUnits, digits: 0) }
            ].compactMap { $0 }.joined(separator: " · ")
        case .charge(let entry):
            [
                entry.energyAdded.map { "+\(ValueFormatting.number($0, unit: "kWh"))" },
                ValueFormatting.duration(minutes: entry.minutes),
                entry.cost.map { ValueFormatting.currency($0) }
            ].compactMap { $0 }.joined(separator: " · ")
        }
    }
}
