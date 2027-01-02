import CoreLocation
import MapKit
import SwiftUI

/// Everywhere the car went in a period, on the whole screen.
struct FullScreenFootprintView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("footprint-base-map") private var baseMap = FootprintBaseMap.automatic
    let model: InsightsModel
    @Binding var period: InsightsPeriod
    /// The appearance of the screen that opened the map. Read there, because the
    /// scheme set here would otherwise answer for it and never change again.
    let appearance: ColorScheme
    @State private var detent = DrawerDetent.collapsed
    @State private var camera: FootprintCamera?
    @State private var selection: VisitedPlace.ID?
    @State private var shared: ShareArtifact?

    private var snapshot: InsightsSnapshot {
        model.snapshot ?? InsightsSnapshot(period: period, drives: [], charges: [], units: environment.statusUnits ?? .metricDefaults)
    }

    private var footprint: Footprint? { model.footprint }

    private var segments: [[CoordinateDTO]] {
        if case .ready(let segments) = footprint { return segments }
        return []
    }

    private var selected: VisitedPlace? { snapshot.places.first { $0.id == selection } }
    private var summary: String { FootprintText.summary(snapshot, units: environment.statusUnits, locale: locale) }

    var body: some View {
        GeometryReader { proxy in
            let isWide = proxy.size.width >= DS.wideLayoutWidth
            let insets = proxy.safeAreaInsets
            ZStack(alignment: .bottom) {
                // The tiles run behind the status bar and home indicator. Keep
                // controls and the drawer in the original safe-area layout.
                FootprintMapCanvas(
                    segments: segments, places: snapshot.places, baseMap: baseMap,
                    camera: camera,
                    padding: UIEdgeInsets(
                        top: insets.top + 60,
                        left: insets.leading + (isWide ? 340 + 2 * DS.pagePadding : 8),
                        bottom: insets.bottom + (isWide ? 8 : detent.height(in: proxy.size.height, header: 76).clamped(to: 76...420)),
                        right: insets.trailing + 8
                    ),
                    selection: $selection
                )
                .ignoresSafeArea(.container)
                LinearGradient(
                    colors: [DS.canvas.opacity(0.65), DS.canvas.opacity(0)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: insets.top + 24)
                .frame(maxHeight: .infinity, alignment: .top)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
                if isWide {
                    sidePanel.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                } else {
                    MapDrawer(
                        detent: $detent, available: proxy.size.height,
                        label: FootprintText.spoken(snapshot, footprint: footprint, units: environment.statusUnits, locale: locale)
                    ) { header } content: { list }
                }
                controls(isWide: isWide).frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .pageCanvas()
        .preferredColorScheme(baseMap.scheme(following: appearance))
        .environment(\.colorScheme, baseMap.scheme(following: appearance))
        .sheet(item: $shared) { ShareSheet(artifact: $0) }
        .onAppear { camera = overview }
        .onChange(of: footprint) { if selection == nil { camera = overview } }
        .onChange(of: period) { selection = nil }
        .onChange(of: selection) { _, place in if place != nil { focus() } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("footprint-screen")
    }

    // MARK: - Camera

    private var overview: FootprintCamera? {
        let points = segments.flatMap { $0 }.map(\.mapCoordinate) + snapshot.places.map(\.coordinate)
        guard !points.isEmpty else { return nil }
        return FootprintCamera(region: RoutePicture.region(for: points))
    }

    private func focus() {
        guard let selected else { return }
        withAnimation(reduceMotion ? nil : DS.stateAnimation) {
            if detent != .half { detent = .half }
            camera = FootprintCamera(region: MKCoordinateRegion(
                center: selected.coordinate, latitudinalMeters: 1_600, longitudinalMeters: 1_600
            ))
        }
    }

    // MARK: - Over the map

    private func controls(isWide: Bool) -> some View {
        ShellGlassGroup {
            HStack(spacing: 10) {
                FloatingControl(title: "Close the map", symbol: "xmark") { dismiss() }
                    .accessibilityIdentifier("footprint-close")
                Spacer(minLength: 0)
                InsightsPeriodMenu(period: $period) {
                    HStack(spacing: 5) {
                        Text(locale.appString(period.title))
                            .textRole(.caption)
                            .fontWeight(.semibold)
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(DS.textSecondary)
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(DS.textPrimary)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .modifier(ShellSurface(shape: .capsule, isInteractive: true))
                    .contentShape(.capsule)
                }
                .accessibilityIdentifier("footprint-period")
                Menu {
                    Picker("Map style", selection: $baseMap) {
                        ForEach(FootprintBaseMap.allCases) {
                            Label(locale.appString($0.title), systemImage: $0.symbol).tag($0)
                        }
                    }
                } label: {
                    FloatingControlLabel(symbol: "square.3.layers.3d")
                }
                .accessibilityLabel("Map style")
                .accessibilityValue(locale.appString(baseMap.title))
                .accessibilityIdentifier("footprint-style")
                FloatingControl(title: "Show everything", symbol: "arrow.up.left.and.down.right.magnifyingglass") {
                    Haptics.impact()
                    selection = nil
                    withAnimation(reduceMotion ? nil : DS.stateAnimation) { camera = overview }
                }
                .accessibilityIdentifier("footprint-reset")
            }
        }
        .padding(.leading, isWide ? 340 + 2 * DS.pagePadding : DS.pagePadding)
        .padding(.trailing, DS.pagePadding)
        .padding(.vertical, 8)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(summary)
                    .textRole(.title)
                    .foregroundStyle(DS.textPrimary)
                Spacer(minLength: 8)
                Text(locale.appString(snapshot.period.title)).textRole(.caption).foregroundStyle(DS.textSecondary)
            }
            if let note = FootprintText.note(footprint, locale: locale) {
                Text(note).textRole(.caption).foregroundStyle(Tone.fast.text)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var list: some View {
        FootprintPlaceList(
            places: snapshot.places, newPlaces: snapshot.comparison?.newPlaces ?? [],
            selected: selected,
            origin: origin,
            units: environment.statusUnits,
            canSend: environment.canSendToCar,
            isComplete: detent == .full,
            select: { selection = $0 },
            send: send,
            expand: {
                withAnimation(reduceMotion ? nil : DS.stateAnimation) { detent = .full }
            }
        )
    }

    private var sidePanel: some View {
        ScrollView {
            VStack(spacing: 14) {
                header
                FootprintPlaceList(
                    places: snapshot.places, newPlaces: snapshot.comparison?.newPlaces ?? [], selected: selected, origin: origin, units: environment.statusUnits,
                    canSend: environment.canSendToCar, isComplete: true, select: { selection = $0 }, send: send, expand: nil
                )
            }
            .padding(DS.pagePadding)
        }
        .scrollDismissesKeyboard(.immediately)
        .frame(width: 340)
        .modifier(ShellSurface(shape: .rect(cornerRadius: DS.cardRadius, style: .continuous)))
        .padding(DS.pagePadding)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("footprint-side-panel")
    }

    // MARK: - Sending

    /// Where "nearest" is measured from: the car, or the last place it was seen.
    private var origin: CLLocationCoordinate2D? {
        let point = environment.liveCoordinate ?? environment.status?.carGeodata?.location
        guard let point, point.isReported else { return nil }
        return CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude)
    }

    /// Handed to the share sheet, where the Tesla app is one of the choices. It
    /// does not report back, so nothing here claims the car received it.
    private func send(_ place: VisitedPlace) {
        let destination = CarDestination(place: place)
        shared = ShareArtifact(image: nil, text: destination.shareText, title: destination.name)
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}

/// The chosen place, the places driven to most, and — fully open — all of them.
private struct FootprintPlaceList: View {
    @Environment(\.locale) private var locale
    let places: [VisitedPlace]
    let newPlaces: Set<String>
    let selected: VisitedPlace?
    let origin: CLLocationCoordinate2D?
    let units: UnitsDTO?
    let canSend: Bool
    /// Whether to list everything, with the means to search it.
    let isComplete: Bool
    let select: (VisitedPlace.ID?) -> Void
    let send: (VisitedPlace) -> Void
    let expand: (() -> Void)?
    @State private var order = DestinationOrder.mostVisited
    @State private var search = ""

    private var listed: [CarDestination] {
        isComplete
            ? DestinationShortlist.make(from: places, order: order, filter: search, origin: origin, limit: .max)
            : DestinationShortlist.make(from: places, order: .mostVisited, limit: 8)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let selected { card(selected) }
            if places.isEmpty {
                EmptyState(
                    title: "No places yet",
                    message: "No drive in this period reported where it went.",
                    symbol: "mappin.slash"
                )
            } else {
                if isComplete {
                    controls
                } else {
                    HStack(spacing: 8) {
                        Text("Most visited")
                            .textRole(.caption)
                            .foregroundStyle(DS.textSecondary)
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        if let expand {
                            Button(action: expand) {
                                HStack(spacing: 4) {
                                    Image(systemName: "magnifyingglass")
                                        .font(.caption2.weight(.semibold))
                                        .accessibilityHidden(true)
                                    Text("Search places")
                                        .textRole(.micro)
                                        .fontWeight(.semibold)
                                }
                                .foregroundStyle(Tone.live.text)
                                .padding(.horizontal, 10)
                                .frame(minHeight: 32)
                                .background(Tone.live.wash, in: .capsule)
                                .frame(minHeight: 44)
                                .contentShape(.capsule)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("footprint-expand-search")
                        }
                    }
                }
                rows
            }
        }
    }

    private func card(_ place: VisitedPlace) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(place.name).textRole(.title).foregroundStyle(DS.textPrimary)
                    Text(detail(visits: place.visits, last: place.lastVisit))
                        .textRole(.caption)
                        .foregroundStyle(DS.textSecondary)
                }
                Spacer(minLength: 8)
                Button { select(nil) } label: {
                    Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(DS.textTertiary)
                        .frame(width: 44, height: 44, alignment: .topTrailing)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear the selection")
                .accessibilityIdentifier("footprint-clear-selection")
            }
            if canSend {
                Button { send(place) } label: {
                    Label("Send to car", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.prominent)
                .accessibilityHint("Opens the share sheet. Choose Tesla to send it to the car.")
                .accessibilityIdentifier("footprint-send")
            }
        }
        .padding(14)
        .background(DS.elevated, in: .rect(cornerRadius: DS.insetRadius, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("footprint-selection")
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(DS.textTertiary).accessibilityHidden(true)
                TextField("Search places", text: $search)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("footprint-search")
                if !search.isEmpty {
                    Button { search = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(DS.textTertiary)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, -10)
                    .accessibilityLabel("Clear search")
                }
            }
            .textRole(.body)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(DS.elevated, in: .rect(cornerRadius: DS.insetRadius, style: .continuous))
            SegmentedCapsule(selection: $order, options: DestinationOrder.allCases
                // Without a position to measure from, nearest means nothing.
                .filter { $0 != .nearest || origin != nil }
                .map { .init(value: $0, title: $0.rawValue, name: "order-\($0)") })
        }
    }

    @ViewBuilder private var rows: some View {
        let listed = self.listed
        if listed.isEmpty {
            Text(locale.appFormat("No place matches “%@”.", search))
                .textRole(.body)
                .foregroundStyle(DS.textSecondary)
                .accessibilityIdentifier("footprint-no-matches")
        }
        LazyVStack(spacing: 0) {
            ForEach(listed) { destination in
                Button { select(destination.id) } label: { row(destination) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("footprint-place")
            }
        }
    }

    private func row(_ destination: CarDestination) -> some View {
        HStack(spacing: 12) {
            Circle()
                .fill(destination.id == selected?.id ? Tone.live.fill : DS.textTertiary)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(destination.name).textRole(.body).foregroundStyle(DS.textPrimary).lineLimit(2)
                    if newPlaces.contains(destination.id) { StatusPill(text: "New", tone: .live) }
                }
                Text(
                    isComplete && order == .nearest && origin != nil
                        ? line([FootprintText.visits(destination.visits, locale: locale), away(destination)])
                        : detail(visits: destination.visits, last: destination.lastVisit)
                )
                .textRole(.micro)
                .foregroundStyle(DS.textSecondary)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .contentShape(.rect)
        .overlay(alignment: .bottom) { Rectangle().fill(DS.hairline).frame(height: 1) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(destination.id == selected?.id ? .isSelected : [])
    }

    private func detail(visits: Int, last: Date) -> String {
        line([
            FootprintText.visits(visits, locale: locale),
            locale.appFormat("last on %@", last.formatted(.dateTime.year().month(.abbreviated).day().locale(locale)))
        ])
    }

    /// Measured in metres, so converted here rather than by the formatter, which
    /// expects a figure in the unit the server sends.
    private func away(_ destination: CarDestination) -> String? {
        guard let origin else { return nil }
        let isMiles = (units ?? .metricDefaults).lengthSymbol == "mi"
        let distance = destination.distance(from: origin) / (isMiles ? 1_609.344 : 1_000)
        return locale.appFormat("%@ away", ValueFormatting.number(distance, unit: isMiles ? "mi" : "km"))
    }
}
