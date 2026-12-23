import MapKit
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

/// The car, now. One page that changes with what the car is doing: a sentence
/// first, then what is behind it.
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
    @Environment(ShellModel.self) private var shell
    @Environment(\.modelContext) private var context
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.presentSettings) private var presentSettings
    @State private var cover: Cover?
    @State private var history = NowHistory()
    @State private var day = Calendar.current.startOfDay(for: .now)

    /// How far the sheet under the map of a drive comes up over it.
    private static let sheetOverlap: CGFloat = 28
    /// How much of that map the name and the settings button take.
    private static let floatingHeader: CGFloat = 60

    var body: some View {
        RootPage(.vehicle, shadesStatusBar: !environment.isLiveDriving) {
            GeometryReader { proxy in
                Group {
                    if proxy.size.width >= DS.wideLayoutWidth {
                        wide(proxy)
                    } else {
                        narrow(proxy)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
            .appRoutes()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("vehicle-now-screen")
            .animation(reduceMotion ? nil : DS.stateAnimation, value: environment.isLiveDriving)
            .animation(reduceMotion ? nil : DS.stateAnimation, value: environment.isLiveCharging)
        }
        .fullScreenCover(item: $cover) { cover in
            switch cover {
            case .liveMap: LiveMapScreen()
            case .location(let coordinate): CarLocationView(coordinate: coordinate)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            day = Calendar.current.startOfDay(for: .now)
        }
        .task(id: HistoryKey(
            day: day,
            car: environment.selectedCar,
            revision: environment.historyRevision,
            placesRevision: environment.placeAddresses.revision
        )) {
            var loaded = NowHistory.load(environment: environment, context: context)
            loaded.standbyPercentPerDay = history.standbyPercentPerDay
            history = loaded
            // Reads every drive there is, so it waits until the page is up.
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            history.standbyPercentPerDay = NowHistory.standby(environment: environment, context: context)
        }
        .onChange(of: environment.selectedCar) { history = NowHistory() }
        // The stream follows one car. The others are asked, now and then, so that
        // the list of them is never an old one.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: AppEnvironment.Cadence.otherVehicles)
                guard !Task.isCancelled else { return }
                await environment.refreshOtherVehicles()
            }
        }
    }

    private struct HistoryKey: Equatable {
        let day: Date
        let car: CarIdentity?
        let revision: Int
        let placesRevision: Int
    }

    // MARK: - Layouts

    @ViewBuilder private func narrow(_ proxy: GeometryProxy) -> some View {
        let size = proxy.size
        let topInset = proxy.safeAreaInsets.top
        if let status = environment.status, environment.isLiveDriving {
            VStack(spacing: -Self.sheetOverlap) {
                DrivingMap(
                    status: status, coveredTop: Self.floatingHeader, coveredBottom: Self.sheetOverlap
                ) { cover = .liveMap }
                    // Taller by the status bar and drawn up under it. Moved there
                    // with `ignoresSafeArea` it kept its height and came away
                    // from the sheet below.
                    .frame(height: size.height * 0.48 + topInset)
                    .padding(.top, -topInset)
                ScrollView {
                    VStack(spacing: 20) {
                        DrivingNow(status: status)
                        demoNote
                    }
                    .padding(.top, 26)
                    .padding(.bottom, 12)
                }
                .refreshable { await refresh() }
                .background {
                    UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .continuous)
                        .fill(DS.canvas)
                        .ignoresSafeArea(edges: .bottom)
                }
            }
            .overlay(alignment: .top) {
                VehicleHeader(isFloating: true)
                    .padding(.horizontal, DS.pagePadding)
            }
            .transition(.opacity)
        } else {
            column(proxy, isWide: false)
        }
    }

    /// The page on the left, and on the right whatever of it is worth the room.
    private func wide(_ proxy: GeometryProxy) -> some View {
        HStack(spacing: 0) {
            column(proxy, isWide: true).frame(width: min(470, proxy.size.width * 0.48))
            side.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func column(_ proxy: GeometryProxy, isWide: Bool) -> some View {
        Group {
            if let status = environment.status, environment.isLiveCharging, !environment.isLiveDriving {
                let compact = proxy.size.height < 640
                ScrollView {
                    VStack(spacing: 0) {
                        header.padding(.bottom, compact ? 6 : 18)
                        ChargingNow(
                            status: status, isWide: isWide, chart: environment.chargeChart,
                            compact: compact, bottomInset: proxy.safeAreaInsets.bottom
                        )
                    }
                    .frame(minHeight: proxy.size.height, alignment: .top)
                }
                .clipped()
                .chargeBackground(
                    tone: status.isFastCharging ? .fast : .charge,
                    bottomInset: proxy.safeAreaInsets.bottom
                )
            } else {
                ScrollViewReader { scrollProxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            Color.clear.frame(height: 0).id("vehicle-top")
                            header.padding(.bottom, 22)
                            page(isWide: isWide)
                        }
                    }
                    .onChange(of: shell.scrollToTopCount[.vehicle]) { _, _ in
                        withAnimation(reduceMotion ? nil : DS.stateAnimation) {
                            scrollProxy.scrollTo("vehicle-top", anchor: .top)
                        }
                    }
                }
            }
        }
        .refreshable { await refresh() }
    }

    private var header: some View {
        VStack(spacing: 0) {
            VehicleHeader(
                caption: caption,
                onOpenTyres: environment.isLiveCharging && environment.tyreSnapshot != nil
                    ? { shell.open(AppRoute.tyres) }
                    : nil
            )
            demoNote
        }
        .padding(.horizontal, DS.pagePadding)
    }

    @ViewBuilder private func page(isWide: Bool) -> some View {
        if let status = environment.status {
            if environment.isLiveDriving {
                DrivingNow(status: status)
            } else {
                ParkedNow(
                    status: status, history: history, isWide: isWide,
                    openTyres: { shell.open(AppRoute.tyres) }, openLocation: openLocation,
                    openActivity: { shell.open($0.route) }
                )
            }
        } else if let message = environment.lastError, !environment.isStatusRefreshing {
            Trouble(title: "Nothing from the car yet.", message: message) { environment.requestStatusRefresh() }
                .padding(.horizontal, DS.pagePadding)
        } else {
            ProgressView("Asking the car…")
                .textRole(.body)
                .foregroundStyle(DS.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 240)
        }
    }

    // MARK: - Beside the page

    @ViewBuilder private var side: some View {
        if let status = environment.status, environment.isLiveDriving {
            DrivingMap(status: status) { cover = .liveMap }.ignoresSafeArea()
        } else if let status = environment.status, environment.isLiveCharging {
            let chart = environment.chargeChart
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if let projection = chart.projection, !projection.isComplete {
                        ChargeMilestones(projection: projection)
                    }
                    ChargeOutlook(status: status, chart: chart, height: 320)
                }
                .padding(32)
            }
            .background { DS.surface.ignoresSafeArea() }
        } else if let coordinate = parkedAt {
            BesideMap(
                coordinate: coordinate,
                text: environment.placeText(history: history, coordinate: coordinate, locale: locale),
                isStale: environment.nowConclusion.isStale, open: openLocation
            )
        } else {
            DS.elevated.ignoresSafeArea()
        }
    }

    // MARK: - Small print

    @ViewBuilder private var demoNote: some View {
        if environment.isDemoMode {
            Button { presentSettings() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles").accessibilityHidden(true)
                    Text("Demo data")
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold)).accessibilityHidden(true)
                    Spacer(minLength: 0)
                }
                .textRole(.caption)
                .foregroundStyle(Tone.live.text)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(.vertical, -8)
            .padding(.horizontal, environment.isLiveDriving ? DS.pagePadding : 0)
            .accessibilityHint("Opens Settings")
            .accessibilityIdentifier("demo-banner")
        }
    }

    /// What stands under the name when the state and its age are not the point.
    private var caption: String? {
        guard let status = environment.status else { return nil }
        if environment.isLiveCharging {
            let kind = locale.appString(status.isFastCharging ? "DC fast charging" : "AC charging")
            let place = environment.placeAlias
                ?? history.stop?.matching(status.carGeodata?.location)?.name
                ?? environment.livePlace.name?.components(separatedBy: ", ").first
            return [place, kind].compactMap { $0 }.joined(separator: " · ")
        }
        if environment.nowConclusion.subject == .carOffline, let seen = environment.readingsDate {
            let time = Calendar.current.isDateInToday(seen)
                ? seen.appFormatted(date: .omitted, time: .shortened)
                : ValueFormatting.date(seen)
            return locale.appFormat("Offline · last online %@", time)
        }
        return nil
    }

    private var parkedAt: CoordinateDTO? {
        [environment.status, environment.lastLiveStatus].lazy
            .compactMap { $0?.carGeodata?.location }
            .first(where: \.isReported)
    }

    private func openLocation() {
        if let parkedAt { cover = .location(parkedAt) }
    }

    private func refresh() async {
        await environment.refreshStatus()
        await environment.refreshHistory()
        await environment.refreshOtherVehicles()
    }
}

/// The map that fills the rest of a wide window.
private struct BesideMap: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let coordinate: CoordinateDTO
    let text: String
    let isStale: Bool
    let open: () -> Void
    @State private var camera: MapCameraPosition = .automatic

    private var home: MapCameraPosition {
        .region(PlaceMapScale.fullScreen.region(center: coordinate.mapCoordinate))
    }

    var body: some View {
        Map(position: $camera) {
            Annotation("", coordinate: coordinate.mapCoordinate) { VehicleMarker(tone: isStale ? .neutral : .live) }
                .annotationTitles(.hidden)
        }
        .mapStyle(.standard(emphasis: .muted))
        .ignoresSafeArea()
        .overlay(alignment: .topLeading) {
            Button(action: open) { MapPill(text: text) }
                .buttonStyle(.plain)
                .padding(20)
                .accessibilityLabel("Vehicle location")
                .accessibilityValue(text)
                .accessibilityIdentifier("vehicle-location-strip")
        }
        .overlay(alignment: .bottomTrailing) {
            FloatingControl(title: "Show the vehicle", symbol: "location") {
                withAnimation(reduceMotion ? nil : DS.stateAnimation) { camera = home }
            }
            .padding(20)
        }
        .onChange(of: coordinate, initial: true) { camera = home }
    }
}
