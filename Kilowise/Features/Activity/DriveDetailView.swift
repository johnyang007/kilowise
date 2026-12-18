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
        // The charts are worked out in the units on screen, which can change
        // under an open page.
        .task(id: LoadKey(driveID: driveID, units: units)) { await load() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("drive-detail-screen")
    }

    private struct LoadKey: Equatable {
        let driveID: Int
        let units: UnitsDTO
    }

    @ViewBuilder private func content(_ detail: DriveDetailDTO) -> some View {
        let figures = DriveFigures(detail)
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
            if route.count > 1 {
                RouteMap(route: route)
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
                value: levels(figures.startLevel, figures.endLevel) ?? "Not reported",
                detail: zip(figures.startLevel, figures.endLevel).map {
                    locale.appFormat("%@ points used", "\(max($0 - $1, 0))")
                },
                isInset: true
            )
        }
        TelemetryChartCard(title: "Along the way", series: charts)
        if figures.climbed != nil || figures.outsideTemperature != nil {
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
        DriveEntry.route(from: detail.startAddress, to: detail.endAddress, locale: locale)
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
        do {
            let loaded = try await DriveRepository(context: context).detail(
                client: environment.client(for: profile), serverID: profile.id, carID: vehicle.id, driveID: driveID
            )
            let units = units
            // Twenty thousand samples, simplified and thinned away from the main actor.
            let prepared = await Task.detached(priority: .userInitiated) {
                (RouteSimplifier.simplify(loaded.driveDetails.map(\.coordinate)), loaded.charts(units: units))
            }.value
            guard !Task.isCancelled else { return }
            (route, charts) = prepared
            detail = loaded
        } catch {
            if error is CancellationError || Task.isCancelled { return }
            errorMessage = error.userFacingMessage
        }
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

/// The route, on a map that can be moved about.
private struct RouteMap: View {
    let route: [CoordinateDTO]
    @Environment(\.locale) private var locale
    @State private var camera = MapCameraPosition.automatic

    var body: some View {
        let points = route.map(\.mapCoordinate)
        Map(position: $camera) {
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
        .onAppear { camera = .region(RoutePicture.region(for: points, minimumSpan: 0.004)) }
        .frame(height: 240)
        .clipShape(.rect(cornerRadius: DS.insetRadius, style: .continuous))
        .accessibilityLabel("Drive route from start to end")
        .accessibilityIdentifier("drive-route-map")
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
