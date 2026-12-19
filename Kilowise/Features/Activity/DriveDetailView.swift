import MapKit
import SwiftData
import SwiftUI

struct DriveDetailView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.modelContext) private var context
    @Environment(\.locale) private var locale
    let driveID: Int
    /// Beside the list on a wide window, where there is no navigation bar to hold
    /// the share button.
    var isEmbedded = false
    @State private var detail: DriveDetailDTO?
    @State private var route: [CoordinateDTO] = []
    @State private var charts: [TelemetrySeries] = []
    @State private var errorMessage: String?
    @State private var shared: SummaryCardContent?
    @State private var isShowingRoute = false
    /// What the list knows about the drive, shown until its samples arrive.
    @State private var preview: Preview?
    /// Whether `detail` has thinned samples, so the full-screen map should fetch
    /// every one.
    @State private var isSampled = false
    /// The route from every sample, simplified finely enough to zoom into. Only
    /// once the full-screen map has asked for it.
    @State private var detailedRoute: [CoordinateDTO]?
    /// Summary addresses and endpoint coordinates from `DriveRecord`, used both
    /// when a cached `DetailCacheRecord` pre-dates a server address backfill and
    /// as coordinates for client-side fallback geocoding.
    @State private var summaryEndpoints = SummaryEndpoints()

    private struct SummaryEndpoints {
        var startAddress: String?
        var endAddress: String?
        var startCoordinate: CoordinateDTO?
        var endCoordinate: CoordinateDTO?
    }

    private var units: UnitsDTO { environment.statusUnits ?? .metricDefaults }

    var body: some View {
        DetailPage {
            if let detail {
                content(detail)
            } else if let errorMessage {
                ErrorCard(title: "This drive could not be loaded", message: errorMessage) {
                    self.errorMessage = nil
                    Task { await load() }
                }
            } else if let preview {
                content(preview.detail, preview: preview)
            } else {
                LoadingPanel(title: "Loading route")
            }
        }
        .navigationTitle("Drive")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if detail != nil, !isEmbedded {
                ToolbarItem(placement: .topBarTrailing) { shareButton }
            }
        }
        .sheet(item: $shared) { SummaryCardShareSheet(content: $0) }
        .fullScreenCover(isPresented: $isShowingRoute) { RouteScreen(route: detailedRoute ?? route) }
        // Every sample, only when someone wants to look closely.
        .task(id: isShowingRoute) { if isShowingRoute { await loadFull() } }
        // The charts are worked out in the units on screen, which can change
        // under an open page.
        .task(id: LoadKey(driveID: driveID, units: units)) { await load() }
        .onChange(of: environment.historyRevision) { refreshSummaryEndpoints() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("drive-detail-screen")
    }

    private struct LoadKey: Equatable {
        let driveID: Int
        let units: UnitsDTO
    }

    @ViewBuilder private func content(_ detail: DriveDetailDTO, preview: Preview? = nil) -> some View {
        let figures = DriveFigures(detail)
        let startLevel = preview?.startLevel ?? figures.startLevel
        let endLevel = preview?.endLevel ?? figures.endLevel
        GlassCard {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title(detail))
                        .textRole(.metric)
                        .foregroundStyle(DS.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(times(detail)).textRole(.caption).foregroundStyle(DS.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                if detail.endDate?.value == nil { StatusPill(text: "In progress", tone: .live) }
                if isEmbedded { shareButton.labelStyle(.iconOnly).buttonStyle(.bordered).buttonBorderShape(.circle) }
            }
            if preview != nil {
                RoundedRectangle(cornerRadius: DS.insetRadius, style: .continuous)
                    .fill(DS.track)
                    .frame(height: 240)
                    .overlay { ProgressView() }
                    .accessibilityLabel("Loading route")
            } else if route.count > 1 {
                RouteMap(route: route) { isShowingRoute = true }
            }
        }
        TileGrid {
            MetricTile(
                title: "Distance",
                value: ValueFormatting.distance(detail.odometerDetails?.odometerDistance, units: units),
                detail: figures.averageSpeed.map {
                    locale.appFormat("Average %@", ValueFormatting.speed($0, units: units, digits: 0))
                },
                isInset: true
            )
            MetricTile(
                title: "Duration",
                value: ValueFormatting.duration(minutes: detail.durationMin),
                detail: detail.speedMax.map {
                    locale.appFormat("Top speed %@", ValueFormatting.speed($0, units: units, digits: 0))
                },
                isInset: true
            )
            MetricTile(
                title: "Energy used",
                value: ValueFormatting.number(detail.energyConsumedNet, unit: "kWh"),
                detail: detail.consumptionNet.map { ValueFormatting.efficiency($0, units: units, digits: 0) },
                isInset: true
            )
            MetricTile(
                title: "Battery",
                value: levels(startLevel, endLevel) ?? "Not reported",
                detail: zip(startLevel, endLevel).map {
                    locale.appFormat("%@ points used", "\(max($0 - $1, 0))")
                },
                isInset: true
            )
        }
        if preview != nil {
            SkeletonCard(height: 220)
        } else {
            TelemetryChartCard(title: "Along the way", series: charts)
        }
        if preview == nil, figures.climbed != nil || figures.outsideTemperature != nil {
            SectionCard("Conditions") {
                if let climbed = figures.climbed, let descended = figures.descended {
                    DetailRow(title: "Climbed", value: ValueFormatting.number(climbed, unit: "m", digits: 0))
                    DetailRow(title: "Descended", value: ValueFormatting.number(descended, unit: "m", digits: 0))
                }
                if let outside = figures.outsideTemperature {
                    DetailRow(title: "Outside temperature", value: ValueFormatting.temperature(outside, units: units))
                }
            }
        }
    }

    private var shareButton: some View {
        Button { shared = summary } label: { Label("Share", systemImage: "square.and.arrow.up") }
            .accessibilityIdentifier("share-drive")
    }

    private var summary: SummaryCardContent? {
        guard let detail else { return nil }
        let figures = DriveFigures(detail)
        let figure = { (label: String, value: String) in
            SummaryCardContent.Figure(label: locale.appString(label), value: locale.appString(value))
        }
        return SummaryCardContent(
            id: "drive-\(driveID)",
            title: title(detail),
            subtitle: SummaryCardContent.subtitle(car: environment.selectedVehicle?.name, date: detail.startDate?.value),
            figures: [
                figure("Distance", ValueFormatting.distance(detail.odometerDetails?.odometerDistance, units: units)),
                figure("Duration", ValueFormatting.duration(minutes: detail.durationMin)),
                detail.consumptionNet.map { figure("Average use", ValueFormatting.efficiency($0, units: units, digits: 0)) }
                    ?? detail.energyConsumedNet.map { figure("Energy used", ValueFormatting.number($0, unit: "kWh")) },
                levels(figures.startLevel, figures.endLevel).map { figure("Battery", $0) }
            ].compactMap { $0 },
            picture: .route(route)
        )
    }

    private func title(_ detail: DriveDetailDTO) -> String {
        let startCoordinate = summaryEndpoints.startCoordinate ?? detail.driveDetails.first?.coordinate.reported
        let endCoordinate = detail.endDate?.value != nil
            ? (summaryEndpoints.endCoordinate ?? detail.driveDetails.last?.coordinate.reported)
            : nil
        let origin = detail.startAddress?.nilIfEmpty
            ?? summaryEndpoints.startAddress?.nilIfEmpty
            ?? environment.cachedPlaceName(for: startCoordinate)
        let destination = detail.endAddress?.nilIfEmpty
            ?? summaryEndpoints.endAddress?.nilIfEmpty
            ?? environment.cachedPlaceName(for: endCoordinate)
        return DriveEntry.route(from: origin, to: destination, locale: locale)
    }

    private func refreshSummaryEndpoints() {
        guard let profile = environment.selectedProfile, let vehicle = environment.selectedVehicle,
              let record = DriveRepository(context: context).record(serverID: profile.id, carID: vehicle.id, driveID: driveID) else { return }
        summaryEndpoints = SummaryEndpoints(
            startAddress: record.startAddress,
            endAddress: record.endAddress,
            startCoordinate: record.startCoordinate,
            endCoordinate: record.endCoordinate
        )
    }

    /// "Mon, Dec 14 at 08:20 – 08:46"
    private func times(_ detail: DriveDetailDTO) -> String {
        guard let start = detail.startDate?.value else { return locale.appString("Date not reported") }
        let opening = start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute().locale(AppText.locale))
        guard let end = detail.endDate?.value else { return opening }
        return "\(opening) – \(end.appFormatted(date: .omitted, time: .shortened))"
    }

    private func load() async {
        guard let profile = environment.selectedProfile, let vehicle = environment.selectedVehicle else { return }
        let repository = DriveRepository(context: context)
        if let record = repository.record(serverID: profile.id, carID: vehicle.id, driveID: driveID) {
            summaryEndpoints = SummaryEndpoints(
                startAddress: record.startAddress,
                endAddress: record.endAddress,
                startCoordinate: record.startCoordinate,
                endCoordinate: record.endCoordinate
            )
            if detail == nil, preview == nil {
                preview = Preview(record)
            }
            environment.enqueueMissingPlaceName(serverAddress: record.startAddress, coordinate: record.startCoordinate)
            if record.endDate != nil {
                environment.enqueueMissingPlaceName(serverAddress: record.endAddress, coordinate: record.endCoordinate)
            }
        }
        do {
            let loaded = try await repository.detail(
                client: environment.client(for: profile), serverID: profile.id, carID: vehicle.id, driveID: driveID
            )
            await show(loaded)
        } catch {
            if error is CancellationError || Task.isCancelled { return }
            errorMessage = error.userFacingMessage
        }
    }

    /// Replaces a sampled drive with every sample. A failure leaves the sampled
    /// one on screen: it is the same route, just less of it.
    private func loadFull() async {
        guard var drive = detail, isSampled || detailedRoute == nil else { return }
        if isSampled {
            guard let profile = environment.selectedProfile, let vehicle = environment.selectedVehicle,
                  let full = try? await DriveRepository(context: context).fullDetail(
                      client: environment.client(for: profile), serverID: profile.id, carID: vehicle.id, driveID: driveID
                  ) else { return }
            await show(full)
            drive = full.drive
        }
        guard !Task.isCancelled else { return }
        let points = drive.driveDetails, tolerance = Self.detailedTolerance
        let route = await Task.detached(priority: .userInitiated) {
            RouteSimplifier.simplify(points.map(\.coordinate), tolerance: tolerance)
        }.value
        guard !Task.isCancelled else { return }
        detailedRoute = route
    }

    /// About a metre: close to what a phone shows zoomed in on a street.
    private static let detailedTolerance = 0.00001

    private func show(_ loaded: DriveDetailResult) async {
        let units = units
        let drive = loaded.drive
        // Twenty thousand samples, simplified and thinned away from the main actor.
        let prepared = await Task.detached(priority: .userInitiated) {
            (RouteSimplifier.simplify(drive.driveDetails.map(\.coordinate)), drive.charts(units: units))
        }.value
        guard !Task.isCancelled else { return }
        (route, charts) = prepared
        detail = drive
        isSampled = loaded.isSampled
        preview = nil
        let startAddress = drive.startAddress?.nilIfEmpty ?? summaryEndpoints.startAddress?.nilIfEmpty
        let endAddress = drive.endAddress?.nilIfEmpty ?? summaryEndpoints.endAddress?.nilIfEmpty
        let startCoordinate = summaryEndpoints.startCoordinate ?? drive.driveDetails.first?.coordinate.reported
        let endCoordinate = summaryEndpoints.endCoordinate ?? drive.driveDetails.last?.coordinate.reported
        environment.enqueueMissingPlaceName(serverAddress: startAddress, coordinate: startCoordinate)
        if drive.endDate?.value != nil {
            environment.enqueueMissingPlaceName(serverAddress: endAddress, coordinate: endCoordinate)
        }
    }
}

/// The drive as the list has it: every figure but the samples.
private struct Preview {
    let detail: DriveDetailDTO
    let startLevel: Int?
    let endLevel: Int?

    @MainActor init(_ record: DriveRecord) {
        detail = DriveDetailDTO(
            driveId: record.driveID,
            startDate: record.startDate.map { FlexibleDate($0) },
            endDate: record.endDate.map { FlexibleDate($0) },
            startAddress: record.startAddress,
            endAddress: record.endAddress,
            odometerDetails: OdometerDetailsDTO(
                odometerStart: record.odometerStart, odometerEnd: record.odometerEnd, odometerDistance: record.distance
            ),
            durationMin: record.durationMinutes,
            durationStr: nil,
            speedMax: record.speedMax,
            speedAvg: record.speedAverage,
            energyConsumedNet: record.energy,
            consumptionNet: record.efficiency,
            driveDetails: []
        )
        startLevel = record.startLevel
        endLevel = record.endLevel
    }
}

/// Both, or nothing.
private func zip<A, B>(_ a: A?, _ b: B?) -> (A, B)? {
    guard let a, let b else { return nil }
    return (a, b)
}

extension DriveDetailDTO {
    /// In the units on screen, so the chart's axis agrees with the tiles above it.
    func charts(units: UnitsDTO) -> [TelemetrySeries] {
        func readings(_ value: (DrivePointDTO) -> Double?) -> [(Date, Double?)] {
            driveDetails.compactMap { point in point.date?.value.map { ($0, value(point)) } }
        }
        return [
            TelemetrySeries(
                id: "speed", title: "Speed", unit: units.speedSymbol, tone: .live,
                readings: readings { units.displaySpeed($0.speed) }
            ),
            TelemetrySeries(id: "power", title: "Power", unit: "kW", tone: .fast, readings: readings(\.power)),
            TelemetrySeries(
                id: "elevation", title: "Elevation", unit: "m", tone: .neutral, baseline: .focused,
                readings: readings(\.elevation)
            ),
            TelemetrySeries(
                id: "battery", title: "Battery level", unit: "%", tone: .charge, baseline: .focused,
                readings: readings { $0.batteryLevel.map(Double.init) }
            )
        ]
    }
}

/// The route in the page: a picture of the map that opens the full one.
///
/// Not movable here. A map that pans inside a scrolling page catches the scroll,
/// and at this size there is little to look at closely anyway.
private struct RouteMap: View {
    let route: [CoordinateDTO]
    let open: () -> Void
    @State private var camera = MapCameraPosition.automatic

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DS.insetRadius, style: .continuous)
        Button(action: open) {
            RouteMapContent(route: route, camera: $camera, interactionModes: [])
                .onAppear { camera = RouteMapContent.overview(of: route) }
                .frame(height: 240)
                .overlay(alignment: .topTrailing) {
                    FloatingControlLabel(symbol: "arrow.up.left.and.arrow.down.right").padding(10)
                }
                .clipShape(shape)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Drive route from start to end")
        .accessibilityHint("Opens the map full screen")
        .accessibilityIdentifier("drive-route-map")
    }
}

/// The route on the whole screen, to be moved about and zoomed into.
private struct RouteScreen: View {
    let route: [CoordinateDTO]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var camera = MapCameraPosition.automatic

    var body: some View {
        RouteMapContent(route: route, camera: $camera, interactionModes: .all)
            .ignoresSafeArea()
            .onAppear { camera = RouteMapContent.overview(of: route) }
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack(spacing: 10) {
                    FloatingControl(title: "Close the map", symbol: "xmark") { dismiss() }
                        .accessibilityIdentifier("drive-route-close")
                    Spacer(minLength: 0)
                    FloatingControl(title: "Show everything", symbol: "arrow.up.left.and.down.right.magnifyingglass") {
                        Haptics.impact()
                        withAnimation(reduceMotion ? nil : DS.stateAnimation) { camera = RouteMapContent.overview(of: route) }
                    }
                    .accessibilityIdentifier("drive-route-reset")
                }
                .padding(.horizontal, DS.pagePadding)
                .padding(.vertical, 8)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("drive-route-screen")
    }
}

/// The line, its two ends, and the muted base map, shared by both sizes.
private struct RouteMapContent: View {
    let route: [CoordinateDTO]
    @Binding var camera: MapCameraPosition
    let interactionModes: MapInteractionModes
    @Environment(\.locale) private var locale

    static func overview(of route: [CoordinateDTO]) -> MapCameraPosition {
        .region(RoutePicture.region(for: route.map(\.mapCoordinate), minimumSpan: 0.004))
    }

    var body: some View {
        let points = route.map(\.mapCoordinate)
        Map(position: $camera, interactionModes: interactionModes) {
            MapPolyline(coordinates: points)
                .stroke(Tone.live.fill.opacity(0.28), style: .init(lineWidth: 10, lineCap: .round, lineJoin: .round))
            MapPolyline(coordinates: points)
                .stroke(Tone.live.fill, style: .init(lineWidth: 4, lineCap: .round, lineJoin: .round))
            if let first = points.first {
                Annotation(locale.appString("Start"), coordinate: first) { RouteEnd(tone: .charge) }
            }
            if let last = points.last {
                Annotation(locale.appString("End"), coordinate: last) { RouteEnd(tone: .live) }
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
    }
}

private struct RouteEnd: View {
    let tone: Tone
    var body: some View {
        Circle()
            .fill(tone.fill)
            .frame(width: 12, height: 12)
            .overlay { Circle().strokeBorder(.white, lineWidth: 2) }
    }
}
