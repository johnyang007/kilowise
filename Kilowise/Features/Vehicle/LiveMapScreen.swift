import SwiftUI

/// The drive in progress, given the whole screen: as a map, or as instruments.
///
/// Read from a phone on a mount, so the figures stay where they are and the map
/// is what moves.
struct LiveMapScreen: View {
    enum Mode: String, CaseIterable, Identifiable {
        case map = "Map"
        case instruments = "Instruments"
        var id: Self { self }
    }

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("live-screen-mode") private var mode = Mode.map

    /// Off as soon as the map is dragged: a camera that snaps back to the car
    /// every second makes the map impossible to look ahead on.
    @State private var followsCar = true
    @State private var readoutHeight: CGFloat = 0
    @State private var isShowingChartSettings = false
    @State private var driveEnded = false

    private var status: VehicleStatus? { environment.status }
    private var units: UnitsDTO { environment.statusUnits ?? .metricDefaults }

    var body: some View {
        ZStack {
            DS.canvas.ignoresSafeArea()
            switch mode {
            case .map: map
            case .instruments: LiveInstruments(status: status, units: units)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 8) {
                header
                if driveEnded { driveEndedBanner }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if mode == .map {
                readout
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { readoutHeight = $0 }
            }
        }
        .sheet(isPresented: $isShowingChartSettings) {
            NavigationStack {
                LiveChartSettingsView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { DismissButton() } }
            }
        }
        .onAppear { environment.setLiveMapActive(true) }
        .onDisappear { environment.setLiveMapActive(false) }
        .onChange(of: environment.isLiveDriving) { wasDriving, isDriving in
            if wasDriving, !isDriving {
                Haptics.impact()
                driveEnded = true
            } else if isDriving {
                driveEnded = false
            }
        }
        // Contained rather than named outright: an identifier on a view wrapping
        // controls is inherited by all of them, and the close button ends up
        // called after the screen.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live-map-screen")
    }

    @ViewBuilder private var map: some View {
        if let coordinate = environment.liveMapCoordinate {
            LiveLocationMap(
                coordinate: coordinate.mapCoordinate,
                heading: status?.drivingDetails?.heading,
                route: environment.liveMapRoute,
                isInteractive: true,
                followsCar: followsCar,
                coveredTop: 64,
                coveredBottom: readoutHeight + 16
            )
            .ignoresSafeArea()
            // A drag is the only reliable statement that the reader wants to look
            // somewhere other than at the car.
            .simultaneousGesture(DragGesture().onChanged { _ in followsCar = false })
        } else {
            EmptyState(
                title: "No position",
                message: "The vehicle has not reported a location for this drive yet.",
                symbol: "mappin.slash"
            )
        }
    }

    private var header: some View {
        ShellGlassGroup {
            HStack(spacing: 10) {
                FloatingControl(title: "Close the map", symbol: "xmark") { dismiss() }
                    .accessibilityIdentifier("live-map-close")
                Picker("View", selection: $mode) {
                    ForEach(Mode.allCases) { Text(locale.appString($0.rawValue)).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 320)
                .modifier(LiveMapSegmentedSurface())
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("live-screen-mode")
                if mode == .map {
                    FloatingControl(
                        title: "Follow the vehicle",
                        symbol: followsCar ? "location.fill" : "location",
                        isOn: followsCar
                    ) { followsCar = true }
                        .disabled(followsCar)
                        .accessibilityIdentifier("live-map-follow")
                } else {
                    FloatingControl(title: "Live charts", symbol: "slider.horizontal.3") {
                        isShowingChartSettings = true
                    }
                    .accessibilityIdentifier("live-chart-settings-button")
                }
            }
        }
        .padding(.horizontal, DS.pagePadding)
        .padding(.vertical, 8)
    }

    private var driveEndedBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "flag.checkered")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Tone.charge.text)
                .accessibilityHidden(true)
            Text("Drive ended")
                .textRole(.body)
                .fontWeight(.semibold)
                .foregroundStyle(DS.textPrimary)
            Spacer(minLength: 0)
            Button("Close") { dismiss() }
                .textRole(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(Tone.live.text)
                .padding(.horizontal, 12)
                .frame(minHeight: 34)
                .background(Tone.live.wash, in: .capsule)
                .contentShape(.capsule)
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .modifier(ShellSurface(shape: .capsule))
        .padding(.horizontal, DS.pagePadding)
        .readableColumn()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live-drive-ended")
    }

    /// On a material rather than a solid card: the road under it is still worth a
    /// glance.
    private var readout: some View {
        let metrics = LiveMetrics.expanded(status: status, totals: environment.liveDriveTotals, units: units)
        let largeText = typeSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                LiveIndicator(isStreaming: environment.hasLiveVehicleData)
                    .layoutPriority(1)
                if let place = environment.placeName {
                    Text(place)
                        .textRole(.caption)
                        .foregroundStyle(DS.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                Spacer(minLength: 0)
                if !largeText, let heading = metrics.first(where: { $0.id == "heading" }) {
                    Text(heading.value)
                        .textRole(.caption)
                        .foregroundStyle(DS.textPrimary)
                        .fixedSize()
                        .accessibilityLabel(locale.appString(heading.label))
                        .accessibilityValue(heading.value)
                        .accessibilityIdentifier("live-metric-heading")
                }
            }
            if largeText {
                ScrollView {
                    LiveMetricGrid(metrics: metrics)
                }
                .frame(maxHeight: 210)
            } else {
                LiveMetricGrid(metrics: metrics.filter { $0.id != "heading" }, compact: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .modifier(ShellSurface(shape: .rect(cornerRadius: DS.cardRadius, style: .continuous)))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .readableColumn()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live-map-readout")
    }
}

/// Native Liquid Glass capsule backing on iOS 26+, matching the legacy segmented shape earlier.
private struct LiveMapSegmentedSurface: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: .capsule)
        } else {
            content.background {
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.regularMaterial)
            }
        }
    }
}

/// Large figures and the last few minutes, for a glance rather than a read.
private struct LiveInstruments: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.locale) private var locale
    @AppStorage(LiveChartPreferences.metricsKey) private var storedMetrics = LiveChartPreferences.defaultEncodedMetrics
    @AppStorage(LiveChartPreferences.windowKey) private var storedWindow = LiveChartPreferences.defaultWindowMinutes
    let status: VehicleStatus?
    let units: UnitsDTO

    private var preferences: LiveChartPreferences {
        LiveChartPreferences.decode(metrics: storedMetrics, windowMinutes: storedWindow)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.cardSpacing) {
                VStack(alignment: .leading, spacing: 14) {
                    AdaptiveRow {
                        LiveIndicator(isStreaming: environment.hasLiveVehicleData)
                        Spacer(minLength: 0)
                        if let mode = status?.selfDrivingMode { SelfDrivingBadge(mode: mode) }
                        if let gear = status?.drivingDetails?.shiftState?.nilIfEmpty { ShiftStateBadge(gear: gear) }
                    }
                    SpeedFigure(speed: status?.liveSpeed, units: units).frame(maxWidth: .infinity)
                    PowerBar(power: status?.livePower)
                }
                .overviewCard(.live, symbol: "speedometer")
                GlassCard { LiveMetricGrid(metrics: metrics) }
                CompactTyreWidget(snapshot: environment.tyreSnapshot, showsDisclosure: false)
                charts
            }
            .padding(.horizontal, DS.pagePadding)
            .padding(.vertical, 12)
            .readableColumn()
        }
        .accessibilityIdentifier("live-instruments")
    }

    /// Everything the dials above do not already say.
    private var metrics: [LiveMetric] {
        LiveMetrics.expanded(status: status, totals: environment.liveDriveTotals, units: units)
            .filter { !["speed", "power"].contains($0.id) }
    }

    @ViewBuilder private var charts: some View {
        let samples = environment.liveTelemetry.plotted(within: preferences.window)
        ForEach(preferences.metrics) { metric in
            let series = metric.series(from: samples, units: units)
            PlainSection(metric.title, subtitle: locale.appFormat("Last %@ min", "\(preferences.windowMinutes)")) {
                if series.isDrawable {
                    TelemetryLineChart(series: series, height: 140, identifier: "live-chart-\(metric.rawValue)")
                } else {
                    ChartNeedsMoreHistory(needs: "a few more readings")
                }
            }
        }
    }
}

extension LiveChartMetric {
    func series(from samples: [LiveTelemetrySample], units: UnitsDTO) -> TelemetrySeries {
        let unit: String
        let tone: Tone
        switch self {
        case .speed: (unit, tone) = (units.speedSymbol, .live)
        case .power: (unit, tone) = ("kW", .fast)
        case .batteryLevel: (unit, tone) = ("%", .charge)
        case .elevation: (unit, tone) = (units.elevationSymbol, .neutral)
        }
        return TelemetrySeries(
            id: rawValue,
            title: title,
            unit: unit,
            tone: tone,
            baseline: self == .speed || self == .power ? .zero : .focused,
            readings: samples.map { sample in
                let value: Double? = switch self {
                case .speed: units.displaySpeed(reading(of: sample))
                case .elevation: units.displayElevation(reading(of: sample))
                default: reading(of: sample)
                }
                return (sample.date, value)
            }
        )
    }
}

/// One live figure: a value, what it is, and an icon.
private struct LiveMetricTile: View {
    @Environment(\.locale) private var locale
    let metric: LiveMetric

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(locale.appString(metric.value))
                .textRole(.title)
                .foregroundStyle(DS.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .rollingNumber(metric.value)
            Text(locale.appString(metric.label)).textRole(.micro).foregroundStyle(DS.textSecondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(locale.appString(metric.label))
        .accessibilityValue(locale.appString(metric.value))
        .accessibilityIdentifier("live-metric-\(metric.id)")
    }
}

struct LiveMetricGrid: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let metrics: [LiveMetric]
    var compact = false

    var body: some View {
        let minimum: CGFloat = dynamicTypeSize.isAccessibilitySize ? 150 : 92
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minimum), spacing: 8)], spacing: compact ? 5 : 10) {
            ForEach(metrics) { LiveMetricTile(metric: $0) }
        }
    }
}
