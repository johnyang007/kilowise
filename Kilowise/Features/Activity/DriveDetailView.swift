import MapKit
import SwiftData
import SwiftUI
import UIKit

struct DriveDetailView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.modelContext) private var context
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let driveID: Int
    /// Beside the list on a wide window, where there is no navigation bar to hold
    /// the share button.
    var isEmbedded = false
    /// Active sheet detent when presented in `ActivitySheet`, so the map adapts
    /// between half-screen and full-screen even when UIKit keeps full layout bounds.
    var sheetDetent: PresentationDetent?
    /// Height of the host window when presented in `ActivitySheet`.
    var sheetWindowHeight: CGFloat = 0
    @State private var detail: DriveDetailDTO?
    @State private var route: [CoordinateDTO] = []
    @State private var timeline: DriveTimeline?
    @State private var selection: DriveTimeline.Moment?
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
        GeometryReader { proxy in
            let visibleHeight = DriveDetailLayout.visibleHeight(
                containerHeight: proxy.size.height,
                globalMinY: proxy.frame(in: .global).minY,
                windowHeight: sheetWindowHeight,
                bottomSafeArea: proxy.safeAreaInsets.bottom,
                isMediumSheet: sheetDetent == .medium
            )
            let mapHeight = DriveDetailLayout.mapHeight(visibleHeight: visibleHeight)
            VStack(spacing: 0) {
                if !route.isEmpty {
                    RouteMap(route: route, selection: $selection) { isShowingRoute = true }
                        .frame(height: mapHeight)
                        .pageMap(cornerRadius: DS.cardRadius)
                        .padding(.horizontal, DS.pagePadding)
                }
                readings
            }
            .animation(reduceMotion ? nil : DS.stateAnimation, value: mapHeight)
        }
        .pageCanvas()
        .navigationTitle("Drive")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if detail != nil, !isEmbedded {
                ToolbarItem(placement: .topBarTrailing) { shareButton }
            }
        }
        .sheet(item: $shared) { SummaryCardShareSheet(content: $0) }
        .fullScreenCover(isPresented: $isShowingRoute) { RouteScreen(route: detailedRoute ?? route, selection: selection) }
        // Every sample, only when someone wants to look closely.
        .task(id: isShowingRoute) { if isShowingRoute { await loadFull() } }
        // The charts are worked out in the units on screen, which can change
        // under an open page.
        .task(id: LoadKey(driveID: driveID, units: units)) { await load() }
        .onChange(of: environment.historyRevision) { refreshSummaryEndpoints() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("drive-detail-screen")
    }

    private var readings: some View {
        DetailPage {
            if let detail {
                content(detail)
            } else if let errorMessage {
                Trouble(title: "This drive could not be loaded", message: errorMessage) {
                    self.errorMessage = nil
                    Task { await load() }
                }
                if let preview { content(preview.detail, preview: preview) }
            } else if let preview {
                content(preview.detail, preview: preview)
            } else {
                LoadingPanel(title: "Loading route")
            }
        }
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
                Image(systemName: "car.fill")
                    .font(.title3)
                    .foregroundStyle(Tone.live.text)
                    .frame(width: 42, height: 42)
                    .background(Tone.live.wash, in: .rect(cornerRadius: 12))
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
            SessionArc(start: startLevel, end: endLevel, tone: .live)
            if preview != nil, errorMessage == nil {
                SkeletonCard(height: 240)
            }
        }
        if preview == nil, let timeline {
            GlassCard(spacing: 2) {
                DriveTimelineChart(timeline: timeline, selection: $selection)
            }
        }
        TileGrid {
            MetricTile(
                title: "Distance",
                value: ValueFormatting.distance(detail.odometerDetails?.odometerDistance, units: units),
                detail: figures.averageSpeed.map {
                    locale.appFormat("Average %@", ValueFormatting.speed($0, units: units, digits: 0))
                },
                isInset: false
            )
            MetricTile(
                title: "Duration",
                value: ValueFormatting.duration(minutes: detail.durationMin),
                detail: detail.speedMax.map {
                    locale.appFormat("Top speed %@", ValueFormatting.speed($0, units: units, digits: 0))
                },
                isInset: false
            )
            MetricTile(
                title: "Energy used",
                value: ValueFormatting.number(detail.energyConsumedNet, unit: "kWh"),
                detail: detail.consumptionNet.map { ValueFormatting.efficiency($0, units: units, digits: 0) },
                isInset: false
            )
            MetricTile(
                title: "Battery",
                value: levels(startLevel, endLevel) ?? "Not reported",
                detail: zip(startLevel, endLevel).map {
                    locale.appFormat("%@ points used", "\(max($0 - $1, 0))")
                },
                isInset: false
            )
        }
        if preview == nil, figures.climbed != nil || figures.outsideTemperature != nil {
            PlainSection("Conditions") {
                if let climbed = figures.climbed, let descended = figures.descended {
                    DetailRow(title: "Climbed", value: ValueFormatting.elevation(climbed, units: units))
                    DetailRow(title: "Descended", value: ValueFormatting.elevation(descended, units: units))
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
            guard loaded.isSampled, !Task.isCancelled else { return }
            do {
                if let refreshed = try await repository.refreshLegacySample(
                    client: environment.client(for: profile), serverID: profile.id, carID: vehicle.id, driveID: driveID
                ) {
                    await show(refreshed)
                }
            } catch {
                guard !(error is CancellationError), !Task.isCancelled else { return }
                environment.diagnostics.record(.failure, "Could not refresh cached drive temperatures", detail: error.userFacingMessage)
            }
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
            RouteSimplifier.simplify(points.compactMap(\.routeCoordinate), tolerance: tolerance)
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
            (RouteSimplifier.simplify(drive.driveDetails.compactMap(\.routeCoordinate)), DriveTimeline(drive, units: units))
        }.value
        guard !Task.isCancelled else { return }
        // A full-screen map request can finish while refreshed samples are being prepared.
        if loaded.isSampled, detail?.driveId == drive.driveId, !isSampled { return }
        route = prepared.0
        timeline = prepared.1
        selection = selection.flatMap { prepared.1.nearest(to: $0.date) }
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

/// All traces and the map use the same chronological sample index. Neither the
/// simplified route nor the thinned lines retain every selectable point.
struct DriveTimeline: Sendable {
    /// The pan recognizer starts a new direction lock for each touch.
    struct Drag {
        private var horizontal: Bool?
        private(set) var fraction: Double?

        mutating func move(by translation: CGSize, fraction: Double) {
            if horizontal == nil { horizontal = abs(translation.width) > abs(translation.height) }
            if horizontal == true { self.fraction = min(max(fraction, 0), 1) }
        }
    }

    struct Moment: Sendable {
        let index: Int
        let date: Date
        let coordinate: CoordinateDTO?

        // Climate polls arrive roughly every 15 s among much faster stream frames.
        // Return the original sample so the cursor can distinguish a prior reading.
        func reading(in series: TelemetrySeries) -> ChartSample? {
            let i = series.samples.driveLowerBound { $0.id < index }
            if i < series.samples.count, series.samples[i].id == index { return series.samples[i] }
            guard i > 0, series.id == "inside" || series.id == "outside" else { return nil }
            let previous = series.samples[i - 1]
            return date.timeIntervalSince(previous.date) <= 30 ? previous : nil
        }
    }

    let moments: [Moment]
    let series: [TelemetrySeries]
    let summaries: [String: TelemetrySeries.Summary]

    init(_ drive: DriveDetailDTO, units: UnitsDTO) {
        let dated = drive.driveDetails.compactMap { point in
            point.date?.value.map { (date: $0, point: point) }
        }.sorted { $0.date < $1.date }
        moments = dated.enumerated().map { index, item in
            Moment(index: index, date: item.date, coordinate: item.point.routeCoordinate)
        }
        func readings(_ value: (DrivePointDTO) -> Double?) -> [(Date, Double?)] {
            dated.map { ($0.date, value($0.point)) }
        }
        series = [
            TelemetrySeries(
                id: "speed", title: "Speed", unit: units.speedSymbol, tone: .live,
                readings: readings { units.displaySpeed($0.speed) }
            ),
            TelemetrySeries(id: "power", title: "Power", unit: "kW", tone: .fast, readings: readings(\.power)),
            TelemetrySeries(
                id: "elevation", title: "Elevation", unit: units.elevationSymbol, tone: .neutral, baseline: .focused,
                readings: readings { units.displayElevation($0.elevation) }
            ),
            TelemetrySeries(
                id: "battery", title: "Battery level", unit: "%", tone: .charge, baseline: .focused,
                readings: readings { $0.batteryLevel.map(Double.init) }
            ),
            TelemetrySeries(
                id: "inside", title: "Cabin temperature", unit: units.temperatureSymbol, tone: .live,
                digits: 1, baseline: .focused, readings: readings { units.displayTemperature($0.climateInfo?.insideTemp) }
            ),
            TelemetrySeries(
                id: "outside", title: "Outside temperature", unit: units.temperatureSymbol, tone: .neutral,
                digits: 1, baseline: .focused, readings: readings { units.displayTemperature($0.climateInfo?.outsideTemp) }
            )
        ].filter { !$0.samples.isEmpty }
        // Reuse these when the cursor changes rather than scanning all six logs.
        var computed = Dictionary(uniqueKeysWithValues: series.map { ($0.id, $0.summary) }).compactMapValues { $0 }
        // Reconcile the speed lane with the drive's authoritative summary figures so the
        // average and top speed never contradict the summary tiles on the same screen.
        if let speedSummary = computed["speed"] {
            let figures = DriveFigures(drive)
            let average = units.displaySpeed(figures.averageSpeed) ?? speedSummary.average
            let peak = max(speedSummary.maximum, units.displaySpeed(drive.speedMax) ?? speedSummary.maximum)
            computed["speed"] = TelemetrySeries.Summary(minimum: speedSummary.minimum, average: average, maximum: peak)
        }
        summaries = computed
    }

    func fraction(of date: Date) -> Double {
        guard let start = moments.first?.date, let end = moments.last?.date, end > start else { return 0.5 }
        return date.timeIntervalSince(start) / end.timeIntervalSince(start)
    }

    func moment(at fraction: Double) -> Moment? {
        guard let start = moments.first?.date, let end = moments.last?.date else { return nil }
        return nearest(to: start.addingTimeInterval(fraction * end.timeIntervalSince(start)))
    }

    func nearest(to date: Date) -> Moment? {
        let i = moments.driveLowerBound { $0.date < date }
        guard i > 0 else { return moments.first }
        guard i < moments.count else { return moments.last }
        let before = moments[i - 1], after = moments[i]
        return date.timeIntervalSince(before.date) <= after.date.timeIntervalSince(date) ? before : after
    }
}

/// Both the time axis and each sparse series are sorted once, before scrubbing.
private extension Array {
    func driveLowerBound(_ isBefore: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let mid = low + (high - low) / 2
            if isBefore(self[mid]) { low = mid + 1 } else { high = mid }
        }
        return low
    }
}

private extension DrivePointDTO {
    var routeCoordinate: CoordinateDTO? {
        guard (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        return coordinate.reported
    }
}

/// One time axis, with independent vertical scales so kW and degrees never
/// compete for the same axis. All plot widths stay fixed when the values change.
private struct DriveTimelineChart: View {
    let timeline: DriveTimeline
    @Binding var selection: DriveTimeline.Moment?
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        CardHeader("Along the way") {
            if let selection {
                Button { self.selection = nil } label: {
                    HStack(spacing: 6) {
                        Text(selection.time).textRole(.caption)
                        Image(systemName: "xmark.circle.fill")
                    }
                    .foregroundStyle(Tone.live.text)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear the selection")
                .accessibilityValue(selection.time)
                .accessibilityIdentifier("drive-time-clear")
            } else if !timeline.series.isEmpty {
                Text("Tap or slide on the chart")
                    .textRole(.micro)
                    .foregroundStyle(DS.textSecondary)
                    .frame(minHeight: 44)
            }
        }
        if timeline.series.isEmpty {
            ChartNeedsMoreHistory(needs: "a few more readings")
        } else {
            if let selection, selection.coordinate == nil {
                Text("Location not reported").textRole(.caption).foregroundStyle(DS.textSecondary)
            }
            VStack(spacing: 0) {
                ForEach(timeline.series) { series in
                    if let summary = timeline.summaries[series.id] {
                        row(series, summary)
                    }
                }
                if let first = timeline.moments.first, let last = timeline.moments.last {
                    HStack {
                        Button(action: { selection = first }) {
                            Text(verbatim: first.axisTime)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(.rect)
                        }
                        if last.date != first.date {
                            Spacer(minLength: 6)
                            Button(action: { selection = last }) {
                                Text(verbatim: last.axisTime)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(.rect)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .textRole(.micro)
                    .foregroundStyle(DS.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.leading, stacked ? 0 : labelWidth + gap - 22)
                    .padding(.trailing, stacked ? 0 : rangeWidth + gap - 22)
                }
            }
            .sensoryFeedback(.selection, trigger: selection?.index) { old, new in old != nil && new != nil }
        }
    }

    // Anchor both columns to the plot. A short label or a changed cursor
    // value must never change the time coordinate under the finger.
    @ScaledMetric(relativeTo: .caption2) private var labelWidth: CGFloat = 76
    @ScaledMetric(relativeTo: .caption2) private var rangeWidth: CGFloat = 32
    private let gap: CGFloat = 8
    private let laneHeight: CGFloat = 52
    private var stacked: Bool { typeSize >= .xxLarge }

    private func row(_ series: TelemetrySeries, _ summary: TelemetrySeries.Summary) -> some View {
        let sample = selection?.reading(in: series)
        let average = locale.appFormat("Average %@", series.text(summary.average))
        let reading = sample.map {
            let text = series.text($0.value)
            return $0.id == selection?.index ? text : locale.appFormat("Last %@", text)
        } ?? "—"
        let description = locale.appFormat(
            "Low %1$@ · Average %2$@ · High %3$@",
            series.text(summary.minimum), series.text(summary.average), series.text(summary.maximum)
        )
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: gap))
        return layout {
            VStack(alignment: stacked ? .leading : .trailing, spacing: 3) {
                Text(locale.appString(series.title))
                    .textRole(.caption)
                    .foregroundStyle(DS.textPrimary)
                Text(selection == nil ? (stacked ? description : average) : reading)
                    .textRole(.micro)
                    .monospacedDigit()
                    .foregroundStyle(selection == nil ? DS.textSecondary : series.tone.text)
            }
            .multilineTextAlignment(stacked ? .leading : .trailing)
            .minimumScaleFactor(stacked ? 1 : 0.82)
            .lineLimit(stacked ? nil : 2)
            .frame(width: stacked ? nil : labelWidth, alignment: stacked ? .leading : .trailing)
            .fixedSize(horizontal: false, vertical: true)
            plot(series, summary, sample: sample)
            if !stacked {
                VStack(alignment: .leading, spacing: 0) {
                    Text(ValueFormatting.number(summary.maximum, unit: "", digits: series.digits))
                    if summary.minimum != summary.maximum {
                        Spacer(minLength: 0)
                        Text(ValueFormatting.number(summary.minimum, unit: "", digits: series.digits))
                    }
                }
                .textRole(.micro)
                .foregroundStyle(DS.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .monospacedDigit()
                .frame(width: rangeWidth, height: laneHeight - 4, alignment: .leading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(locale.appString(series.title))
        .accessibilityValue(selection.map { "\($0.time) · \(reading)" } ?? description)
        .accessibilityIdentifier("telemetry-chart-\(series.id)")
        .accessibilityAdjustableAction { direction in
            let last = timeline.moments.count - 1
            guard last >= 0 else { return }
            switch direction {
            case .increment: selection = timeline.moments[min((selection?.index ?? -1) + 1, last)]
            case .decrement: selection = timeline.moments[max((selection?.index ?? last + 1) - 1, 0)]
            @unknown default: break
            }
        }
    }

    private func plot(_ series: TelemetrySeries, _ summary: TelemetrySeries.Summary, sample: ChartSample?) -> some View {
        GeometryReader { geometry in
            let size = geometry.size
            let span = summary.maximum - summary.minimum
            let y = { (v: Double) in span > 0 ? 8 + (size.height - 16) * (summary.maximum - v) / span : size.height / 2 }
            let x = { (date: Date) in size.width * timeline.fraction(of: date) }
            let crossesZero = series.id == "power" && summary.minimum < 0 && summary.maximum > 0
            let line = Path { path in
                // Thinning retains peaks, which may exclude either endpoint.
                guard let first = series.samples.first, let last = series.samples.last else { return }
                path.move(to: CGPoint(x: x(first.date), y: y(first.value)))
                for point in series.drawn {
                    path.addLine(to: CGPoint(x: x(point.date), y: y(point.value)))
                }
                path.addLine(to: CGPoint(x: x(last.date), y: y(last.value)))
            }
            ZStack(alignment: .topLeading) {
                Path { grid in
                    for tick in 1...3 {
                        let position = size.width * CGFloat(tick) / 4
                        grid.move(to: CGPoint(x: position, y: 2))
                        grid.addLine(to: CGPoint(x: position, y: size.height - 2))
                    }
                }
                .stroke(DS.hairline, style: StrokeStyle(lineWidth: 0.75, dash: [2, 3]))
                if crossesZero {
                    Rectangle().fill(DS.textTertiary.opacity(0.4)).frame(height: 1).offset(y: y(0))
                }
                if let first = series.samples.first, let last = series.samples.last, last.date > first.date {
                    Path { area in
                        area.addPath(line)
                        let bottom = crossesZero ? y(0) : size.height - 4
                        area.addLine(to: CGPoint(x: x(last.date), y: bottom))
                        area.addLine(to: CGPoint(x: x(first.date), y: bottom))
                        area.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [series.tone.fill.opacity(0.2), series.tone.fill.opacity(0.035)],
                                         startPoint: .top, endPoint: .bottom))
                }
                line.stroke(series.tone.fill, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                if series.samples.count == 1, let sample = series.samples.first {
                    Circle().fill(series.tone.fill).frame(width: 6, height: 6)
                        .position(x: size.width * timeline.fraction(of: sample.date), y: y(sample.value))
                }
                if let selection {
                    let x = size.width * timeline.fraction(of: selection.date)
                    Rectangle().fill(DS.textPrimary).frame(width: 1).offset(x: x)
                    if let sample {
                        Circle().fill(series.tone.fill).frame(width: 9, height: 9)
                            .overlay { Circle().stroke(DS.surface, lineWidth: 2) }
                            .position(x: size.width * timeline.fraction(of: sample.date), y: y(sample.value))
                    }
                }
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .onTapGesture { point in
                guard size.width > 0 else { return }
                selection = timeline.moment(at: point.x / size.width)
            }
            .gesture(ChartScrub(width: size.width) { fraction in
                guard let moment = timeline.moment(at: fraction), moment.index != selection?.index else { return }
                selection = moment
            })
        }
        .frame(height: laneHeight)
    }
}

/// Reject a vertical pan *before* it can claim the touch from the scroll
/// view. Ignoring vertical updates once a drag has begun is too late.
private struct ChartScrub: UIGestureRecognizerRepresentable {
    let width: CGFloat
    let select: (Double) -> Void

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var drag = DriveTimeline.Drag()

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            drag = DriveTimeline.Drag()
            drag.move(by: CGSize(width: velocity.x, height: velocity.y), fraction: 0)
            return drag.fraction != nil
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        guard pan.state == .began || pan.state == .changed || pan.state == .ended else { return }
        let point = context.converter.localLocation
        guard width > 0 else { return }
        let movement = pan.translation(in: pan.view)
        context.coordinator.drag.move(by: CGSize(width: movement.x, height: movement.y), fraction: point.x / width)
        if let fraction = context.coordinator.drag.fraction { select(fraction) }
    }
}

private extension DriveTimeline.Moment {
    var time: String { date.appFormatted(date: .omitted, time: .standard) }
    var axisTime: String { date.appFormatted(date: .omitted, time: .shortened) }
}

/// Sizing and map-fitting math for `DriveDetailView`, shared between the view
/// and deterministic tests.
enum DriveDetailLayout {
    /// Visible height of the drive detail column.
    ///
    /// At `.medium` detent, UIKit may either shrink the view's layout height or
    /// keep `.large` bounds while shifting the sheet downward; handle both without
    /// double-shrinking or collapsing during slide-in transitions.
    static func visibleHeight(
        containerHeight: CGFloat,
        globalMinY: CGFloat,
        windowHeight: CGFloat,
        bottomSafeArea: CGFloat,
        isMediumSheet: Bool
    ) -> CGFloat {
        guard containerHeight > 0 else { return 0 }
        guard isMediumSheet else { return containerHeight }

        if windowHeight > 0 {
            if containerHeight <= windowHeight * 0.55 {
                return containerHeight
            }
            if globalMinY >= 0 {
                let onScreen = windowHeight - globalMinY - min(max(bottomSafeArea, 0), 44)
                if onScreen > 120, onScreen <= windowHeight * 0.58 {
                    return min(containerHeight, onScreen)
                }
            }
            return min(containerHeight * 0.5, windowHeight * 0.44)
        }

        return containerHeight > 480 ? containerHeight * 0.5 : containerHeight
    }

    /// Map height proportional to the visible detail area: compact enough in a
    /// half-screen sheet to keep the summary card visible, and taller at full screen.
    static func mapHeight(visibleHeight: CGFloat) -> CGFloat {
        guard visibleHeight > 0 else { return 0 }
        let proportional = visibleHeight * 0.34
        let floor = min(120, visibleHeight * 0.42)
        return min(340, max(floor, proportional)).rounded()
    }

    /// Bounding map rect around a route, expanded to a street-scale minimum so
    /// very short drives never over-zoom.
    static func boundingMapRect(
        for coordinates: [CLLocationCoordinate2D],
        minimumMeters: CLLocationDistance = 450
    ) -> MKMapRect? {
        guard let first = coordinates.first else { return nil }
        let origin = MKMapPoint(first)
        var minX = origin.x
        var maxX = origin.x
        var minY = origin.y
        var maxY = origin.y
        for coordinate in coordinates.dropFirst() {
            let point = MKMapPoint(coordinate)
            minX = min(minX, point.x)
            maxX = max(maxX, point.x)
            minY = min(minY, point.y)
            maxY = max(maxY, point.y)
        }
        let centerX = (minX + maxX) / 2
        let centerY = (minY + maxY) / 2
        let centerLatitude = MKMapPoint(x: centerX, y: centerY).coordinate.latitude
        let minSpan = max(minimumMeters, 0) * MKMapPointsPerMeterAtLatitude(centerLatitude)
        let world = MKMapRect.world
        let width = min(max(maxX - minX, minSpan), world.size.width)
        let height = min(max(maxY - minY, minSpan), world.size.height)
        let x = min(max(centerX - width / 2, world.minX), world.maxX - width)
        let y = min(max(centerY - height / 2, world.minY), world.maxY - height)
        return MKMapRect(x: x, y: y, width: width, height: height)
    }

    /// Edge insets for `MKMapView.setVisibleMapRect`, leaving breathing room for
    /// endpoint captions and the Apple Maps mark across half- and full-screen sizes.
    static func mapEdgePadding(for size: CGSize) -> UIEdgeInsets {
        let horizontal = min(max(24, size.width * 0.10), size.width * 0.25)
        let top = min(max(18, size.height * 0.14), size.height * 0.25)
        let bottom = min(max(26, size.height * 0.18), size.height * 0.30)
        return UIEdgeInsets(top: top, left: horizontal, bottom: bottom, right: horizontal)
    }
}

/// The route in the page: a non-interactive map that refits its route whenever
/// its frame changes (e.g. half-screen ↔ full-screen sheet) and opens the full
/// interactive map on tap without blocking vertical sheet drags.
private struct RouteMap: View {
    let route: [CoordinateDTO]
    @Binding var selection: DriveTimeline.Moment?
    let open: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: open) {
            RouteMapCanvas(
                route: route,
                selectedCoordinate: selection?.coordinate,
                startTitle: locale.appString("Start"),
                endTitle: locale.appString("End"),
                isDark: colorScheme == .dark,
                reduceMotion: reduceMotion
            )
            .frame(maxHeight: .infinity)
            .overlay(alignment: .topTrailing) {
                FloatingControlLabel(symbol: "arrow.up.left.and.arrow.down.right", isInteractive: false)
                    .padding(12)
                    .allowsHitTesting(false)
            }
            // Edge to edge like every map in a page, so square at the window's edges.
            .clipped()
            .contentShape(.rect)
            .accessibilityElement(children: .ignore)
        }
        .buttonStyle(TapOnlyButtonStyle())
        .accessibilityLabel("Drive route from start to end")
        .accessibilityValue(selection?.coordinate == nil ? "" : selection?.time ?? "")
        .accessibilityHint("Opens the map full screen")
        .accessibilityIdentifier("drive-route-map")
    }
}

/// `MKMapView` subclass that notifies when its laid-out bounds change so the
/// route always rescales to match the active half- or full-screen map frame.
final class FittingRouteMapView: MKMapView {
    var onBoundsChange: ((CGSize) -> Void)?
    private var lastFittedSize: CGSize = .zero

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = bounds.size
        guard size.width > 1, size.height > 1 else { return }
        if abs(size.width - lastFittedSize.width) > 0.5 || abs(size.height - lastFittedSize.height) > 0.5 {
            lastFittedSize = size
            onBoundsChange?(size)
        }
    }
}

struct RouteMapCanvas: UIViewRepresentable {
    let route: [CoordinateDTO]
    let selectedCoordinate: CoordinateDTO?
    let startTitle: String
    let endTitle: String
    let isDark: Bool
    let reduceMotion: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> FittingRouteMapView {
        let map = FittingRouteMapView()
        let style = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        style.pointOfInterestFilter = .excludingAll
        map.preferredConfiguration = style
        map.isUserInteractionEnabled = false
        map.isScrollEnabled = false
        map.isZoomEnabled = false
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.showsCompass = false
        map.showsScale = false
        map.register(EndpointView.self, forAnnotationViewWithReuseIdentifier: EndpointView.reuseID)
        context.coordinator.attach(to: map)
        return map
    }

    func updateUIView(_ map: FittingRouteMapView, context: Context) {
        map.overrideUserInterfaceStyle = isDark ? .dark : .light
        context.coordinator.update(
            route: route,
            startTitle: startTitle,
            endTitle: endTitle,
            selectedCoordinate: selectedCoordinate,
            isDark: isDark,
            reduceMotion: reduceMotion,
            on: map
        )
    }

    final class EndpointPin: NSObject, MKAnnotation {
        let coordinate: CLLocationCoordinate2D
        let isStart: Bool
        let label: String

        init(coordinate: CLLocationCoordinate2D, isStart: Bool, label: String) {
            self.coordinate = coordinate
            self.isStart = isStart
            self.label = label
        }
    }

    final class EndpointView: MKAnnotationView {
        static let reuseID = "drive-route-endpoint"
        private let dot = UIView()
        private let caption = UILabel()

        override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
            super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
            bounds = CGRect(x: 0, y: 0, width: 12, height: 12)
            clipsToBounds = false
            isUserInteractionEnabled = false
            displayPriority = .required
            collisionMode = .none

            dot.frame = bounds
            dot.layer.cornerRadius = 6
            dot.layer.borderWidth = 2
            dot.layer.borderColor = UIColor.white.cgColor
            dot.isUserInteractionEnabled = false
            addSubview(dot)

            caption.font = .systemFont(ofSize: 11, weight: .semibold)
            caption.textAlignment = .center
            caption.isUserInteractionEnabled = false
            caption.layer.shadowOffset = .zero
            caption.layer.shadowRadius = 2
            caption.layer.shadowOpacity = 0.85
            addSubview(caption)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        func apply(pin: EndpointPin, isDark: Bool) {
            let tone: Tone = pin.isStart ? .charge : .live
            dot.backgroundColor = Coordinator.resolvedColor(tone.fill, isDark: isDark)
            caption.text = pin.label
            caption.textColor = isDark ? .white : UIColor(white: 0.1, alpha: 1)
            caption.layer.shadowColor = (isDark ? UIColor.black : UIColor.white).cgColor
            caption.sizeToFit()
            caption.center = CGPoint(x: bounds.midX, y: bounds.maxY + 2 + caption.bounds.height / 2)
        }
    }

    final class CursorView: UIView {
        private let ring = UIView()
        private let core = UIView()

        override init(frame: CGRect) {
            super.init(frame: CGRect(x: 0, y: 0, width: 32, height: 32))
            isUserInteractionEnabled = false
            isHidden = true

            ring.frame = bounds
            ring.layer.cornerRadius = 16
            ring.isUserInteractionEnabled = false
            addSubview(ring)

            core.frame = CGRect(x: 7, y: 7, width: 18, height: 18)
            core.layer.cornerRadius = 9
            core.layer.borderWidth = 3
            core.layer.borderColor = UIColor.white.cgColor
            core.layer.shadowColor = UIColor.black.cgColor
            core.layer.shadowOpacity = 0.45
            core.layer.shadowRadius = 3
            core.layer.shadowOffset = CGSize(width: 0, height: 1)
            core.isUserInteractionEnabled = false
            addSubview(core)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        func apply(isDark: Bool) {
            let color = Coordinator.resolvedColor(Tone.fast.fill, isDark: isDark)
            ring.backgroundColor = color.withAlphaComponent(0.3)
            core.backgroundColor = color
        }
    }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate {
        private(set) var route: [CoordinateDTO] = []
        private var routeRect: MKMapRect?
        private var halo: MKPolyline?
        private var line: MKPolyline?
        private var pins: [EndpointPin] = []
        private var startTitle = ""
        private var endTitle = ""
        private var isDark = false
        var reduceMotion = false
        private var selectedCoordinate: CoordinateDTO?
        private var hasFitted = false
        let cursorView = CursorView()

        static func resolvedColor(_ color: Color, isDark: Bool) -> UIColor {
            UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: isDark ? .dark : .light))
        }

        func attach(to map: FittingRouteMapView) {
            map.delegate = self
            if cursorView.superview !== map {
                map.addSubview(cursorView)
            }
            map.onBoundsChange = { [weak self, weak map] _ in
                guard let self, let map else { return }
                self.fitRoute(on: map, animated: self.hasFitted && !self.reduceMotion)
            }
        }

        func update(
            route nextRoute: [CoordinateDTO],
            startTitle nextStartTitle: String,
            endTitle nextEndTitle: String,
            selectedCoordinate nextSelection: CoordinateDTO?,
            isDark nextIsDark: Bool,
            reduceMotion nextReduceMotion: Bool,
            on map: MKMapView
        ) {
            reduceMotion = nextReduceMotion
            let appearanceChanged = isDark != nextIsDark
            isDark = nextIsDark
            let titlesChanged = startTitle != nextStartTitle || endTitle != nextEndTitle
            startTitle = nextStartTitle
            endTitle = nextEndTitle
            selectedCoordinate = nextSelection

            let routeChanged = route != nextRoute
            if routeChanged {
                route = nextRoute
                rebuildRoute(on: map)
            } else if titlesChanged {
                rebuildEndpoints(on: map)
            }

            if appearanceChanged || routeChanged {
                applyAppearance(on: map)
            }

            if routeChanged || !hasFitted {
                fitRoute(on: map, animated: false)
            }

            updateCursor(on: map)
        }

        func fitRoute(on map: MKMapView, animated: Bool) {
            guard let routeRect, map.bounds.width > 1, map.bounds.height > 1 else { return }
            let padding = DriveDetailLayout.mapEdgePadding(for: map.bounds.size)
            map.setVisibleMapRect(routeRect, edgePadding: padding, animated: animated)
            hasFitted = true
            updateCursor(on: map)
        }

        func updateCursor(on map: MKMapView) {
            guard let coordinate = selectedCoordinate?.mapCoordinate,
                  map.bounds.width > 1, map.bounds.height > 1 else {
                cursorView.isHidden = true
                return
            }
            if cursorView.superview === map {
                map.bringSubviewToFront(cursorView)
            }
            cursorView.isHidden = false
            cursorView.center = map.convert(coordinate, toPointTo: map)
        }

        private func rebuildRoute(on map: MKMapView) {
            map.removeOverlays(map.overlays)
            halo = nil
            line = nil
            let points = route.map(\.mapCoordinate)
            routeRect = DriveDetailLayout.boundingMapRect(for: points)
            if points.count > 1 {
                let outer = MKPolyline(coordinates: points, count: points.count)
                let inner = MKPolyline(coordinates: points, count: points.count)
                halo = outer
                line = inner
                map.addOverlays([outer, inner], level: .aboveRoads)
            }
            rebuildEndpoints(on: map)
        }

        private func rebuildEndpoints(on map: MKMapView) {
            if !pins.isEmpty {
                map.removeAnnotations(pins)
                pins = []
            }
            let points = route.map(\.mapCoordinate)
            var next: [EndpointPin] = []
            if let first = points.first {
                next.append(EndpointPin(coordinate: first, isStart: true, label: startTitle))
            }
            if points.count > 1, let last = points.last {
                next.append(EndpointPin(coordinate: last, isStart: false, label: endTitle))
            }
            pins = next
            if !next.isEmpty {
                map.addAnnotations(next)
            }
        }

        private func applyAppearance(on map: MKMapView) {
            let stroke = Self.resolvedColor(Tone.live.fill, isDark: isDark)
            if let halo, let renderer = map.renderer(for: halo) as? MKPolylineRenderer {
                renderer.strokeColor = stroke.withAlphaComponent(0.28)
                renderer.setNeedsDisplay()
            }
            if let line, let renderer = map.renderer(for: line) as? MKPolylineRenderer {
                renderer.strokeColor = stroke
                renderer.setNeedsDisplay()
            }
            for pin in pins {
                (map.view(for: pin) as? EndpointView)?.apply(pin: pin, isDark: isDark)
            }
            cursorView.apply(isDark: isDark)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
            guard let polyline = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = MKPolylineRenderer(polyline: polyline)
            let isHalo = polyline === halo
            let stroke = Self.resolvedColor(Tone.live.fill, isDark: isDark)
            renderer.strokeColor = isHalo ? stroke.withAlphaComponent(0.28) : stroke
            renderer.lineWidth = isHalo ? 10 : 4
            renderer.lineCap = .round
            renderer.lineJoin = .round
            return renderer
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
            guard let pin = annotation as? EndpointPin else { return nil }
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: EndpointView.reuseID, for: pin) as? EndpointView
            view?.apply(pin: pin, isDark: isDark)
            return view
        }

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            updateCursor(on: mapView)
        }
    }
}

/// The route on the whole screen, to be moved about and zoomed into.
private struct RouteScreen: View {
    let route: [CoordinateDTO]
    let selection: DriveTimeline.Moment?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var camera = MapCameraPosition.automatic

    var body: some View {
        RouteMapContent(route: route, selection: selection, camera: $camera, interactionModes: .all)
            .ignoresSafeArea()
            .onAppear {
                if let coordinate = selection?.coordinate {
                    camera = .region(PlaceMapScale.fullScreen.region(center: coordinate.mapCoordinate))
                } else {
                    camera = RouteMapContent.overview(of: route)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                ShellGlassGroup {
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
    let selection: DriveTimeline.Moment?
    @Binding var camera: MapCameraPosition
    let interactionModes: MapInteractionModes
    @Environment(\.locale) private var locale

    static func overview(of route: [CoordinateDTO]) -> MapCameraPosition {
        .region(RoutePicture.region(for: route.map(\.mapCoordinate), minimumSpan: 0.004))
    }

    var body: some View {
        let points = route.map(\.mapCoordinate)
        Map(position: $camera, interactionModes: interactionModes) {
            if points.count > 1 {
                MapPolyline(coordinates: points)
                    .stroke(Tone.live.fill.opacity(0.28), style: .init(lineWidth: 10, lineCap: .round, lineJoin: .round))
                MapPolyline(coordinates: points)
                    .stroke(Tone.live.fill, style: .init(lineWidth: 4, lineCap: .round, lineJoin: .round))
            }
            if let first = points.first {
                Annotation(locale.appString("Start"), coordinate: first) { RouteEnd(tone: .charge) }
            }
            if points.count > 1, let last = points.last {
                Annotation(locale.appString("End"), coordinate: last) { RouteEnd(tone: .live) }
            }
            if let selection, let coordinate = selection.coordinate {
                Annotation(selection.time, coordinate: coordinate.mapCoordinate) {
                    RouteCursor()
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
    }
}

/// A bright centre and contrasting rings stay visible over both the blue route
/// and the muted map in either appearance.
private struct RouteCursor: View {
    var body: some View {
        Circle()
            .fill(Tone.fast.fill)
            .frame(width: 18, height: 18)
            .overlay { Circle().strokeBorder(.white, lineWidth: 3) }
            .background { Circle().fill(Tone.fast.fill.opacity(0.3)).frame(width: 32, height: 32) }
            .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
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
