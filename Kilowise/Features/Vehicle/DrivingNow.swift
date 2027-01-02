import SwiftUI

/// The car moving: where, how fast, how hard, how far.
struct DrivingNow: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(ShellModel.self) private var shell
    @Environment(\.locale) private var locale
    let status: VehicleStatus
    let isWide: Bool
    let openMap: () -> Void

    private var units: UnitsDTO { environment.statusUnits ?? .metricDefaults }
    private var summary: VehicleHeroSummary {
        VehicleHeroSummary(status: status, placeName: environment.placeName)
    }

    var body: some View {
        VStack(spacing: DS.cardSpacing) {
            VStack(alignment: .leading, spacing: 12) {
                AdaptiveRow(spacing: 8) {
                    Headline(
                        lead: DrivingSentence.text(
                            isStopped: summary.isStoppedInDrive, heading: status.drivingDetails?.heading,
                            place: summary.placeText, locale: locale
                        ),
                        role: .title
                    )
                    .accessibilityIdentifier("now-headline")
                    HStack(spacing: 6) {
                        if let gear = summary.shiftState { ShiftStateBadge(gear: gear) }
                        if let mode = summary.selfDriving { SelfDrivingBadge(mode: mode) }
                    }
                    .layoutPriority(1)
                }
                speed
                PowerBar(power: status.livePower)
            }
            .overviewCard(.live, symbol: "speedometer")
            NowNotices()
            if !isWide {
                DrivingMap(status: status, action: openMap)
                    .frame(height: 200)
                    .pageMap(cornerRadius: DS.cardRadius)
            }
            totals
            tyres
        }
        .padding(.horizontal, DS.pagePadding)
        .padding(.bottom, DS.cardSpacing)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("driving-hero-card")
    }

    private var speed: some View {
        AdaptiveRow(spacing: 8) {
            SpeedFigure(speed: status.liveSpeed, units: units, role: .hero)
                .frame(maxWidth: .infinity, alignment: .leading)
            RowEnd {
                Label(level ?? "—", systemImage: "battery.75percent").textRole(.metric).foregroundStyle(DS.textPrimary)
                Text(locale.appFormat("%@ of range", range)).textRole(.caption).foregroundStyle(DS.textSecondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Battery")
            .accessibilityValue("\(level ?? locale.appString("Unavailable")), \(range)")
        }
    }

    private var level: String? { summary.batteryFraction == nil ? nil : "\(summary.batteryText)%" }
    private var range: String {
        ValueFormatting.distance(status.batteryDetails?.displayRange?.value, units: units, digits: 0)
    }

    private var totals: some View {
        let totals = environment.liveDriveTotals
        return LiveSessionCard(title: "This drive", symbol: "road.lanes", tone: .live) {
            Figure(title: "Distance", value: ValueFormatting.distance(totals.distance, units: units, digits: 1))
            Figure(
                title: "Duration",
                value: totals.elapsed.map { ValueFormatting.duration(minutes: max(Int($0 / 60), 1)) } ?? "—"
            )
            Figure(title: "Energy used", value: ValueFormatting.energy(totals.energyUsed))
            Figure(title: "Consumption", value: LiveMetrics.consumption(totals, units).value)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live-drive-totals")
    }

    /// All four, warned about or not: pressures climb as the tyres warm, and a
    /// slow leak shows here before the car flags it.
    private var tyres: some View {
        let snapshot = environment.tyreSnapshot
        return Button { shell.open(AppRoute.tyres) } label: { CompactTyreWidget(snapshot: snapshot) }
            .buttonStyle(TapOnlyButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(CompactTyreWidget.accessibilityText(snapshot, locale: locale))
            .accessibilityHint("Opens the tyre pressures")
            .accessibilityIdentifier("tyre-card")
    }
}

/// "Heading northeast on Crystal Drive.", with whichever parts are known.
enum DrivingSentence {
    static func text(isStopped: Bool, heading: Double?, place: String?, locale: Locale) -> String {
        // The road without its town: the town has not changed since the last one.
        let road = place?.components(separatedBy: ", ").first?.nilIfEmpty
        if isStopped {
            return road.map { locale.appFormat("Stopped on %@.", $0) } ?? locale.appString("Stopped for the moment.")
        }
        let direction = CompassPoint.direction(for: heading).map(locale.appString)
        return switch (road, direction) {
        case let (road?, direction?): locale.appFormat("Heading %1$@ on %2$@.", direction, road)
        case let (road?, nil): locale.appFormat("Driving on %@.", road)
        case let (nil, direction?): locale.appFormat("Heading %@.", direction)
        case (nil, nil): locale.appString("On the move.")
        }
    }
}

/// The map a drive is watched on. It keeps its place whether or not a reading
/// carried a position: two layouts, one with a map and one without, is what used
/// to make it flash.
struct DrivingMap: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.locale) private var locale
    let status: VehicleStatus
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                DS.elevated
                if let coordinate = environment.liveMapCoordinate {
                    LiveLocationMap(
                        coordinate: coordinate.mapCoordinate,
                        heading: status.drivingDetails?.heading,
                        route: environment.liveMapRoute,
                        cornerRadius: 0
                    )
                }
            }
            .overlay(alignment: .topLeading) {
                MapPill(text: place, symbol: "location.fill")
                    .padding(12)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottomTrailing) {
                FloatingControlLabel(symbol: "arrow.up.left.and.arrow.down.right", isInteractive: false)
                    .padding(.trailing, 12)
                    .padding(.bottom, 12)
                    .allowsHitTesting(false)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("The route driven so far")
        .accessibilityValue(place)
        .accessibilityHint("Opens the full screen map")
        .accessibilityIdentifier("hero-live-map")
    }

    /// "Stopped · Crystal Drive" at a red light, the road otherwise.
    private var place: String {
        let summary = VehicleHeroSummary(status: status, placeName: environment.placeName)
        guard summary.isStoppedInDrive || summary.stateNoun != "Driving" else {
            return summary.placeText ?? locale.appString("Driving")
        }
        return [locale.appString(summary.stateNoun), summary.placeText].compactMap { $0 }.joined(separator: " · ")
    }
}

extension AppEnvironment {
    /// The last position the drive reported, held across readings without one.
    var liveMapCoordinate: CoordinateDTO? {
        [liveCoordinate, status?.carGeodata?.location].lazy.compactMap { $0 }.first(where: \.isReported)
    }
}

/// The speedometer.
struct SpeedFigure: View {
    let speed: Double?
    let units: UnitsDTO
    var role = TextRole.hero

    private var number: String {
        units.displayDistance(speed).map { $0.formatted(.number.precision(.fractionLength(0))) } ?? "—"
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(number).textRole(role).lineLimit(1).minimumScaleFactor(0.65).rollingNumber(number)
            Text(units.speedSymbol).textRole(.metric).foregroundStyle(DS.textSecondary)
        }
        .foregroundStyle(DS.textPrimary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Speed")
        .accessibilityValue(ValueFormatting.speed(speed, units: units, digits: 0))
        .accessibilityIdentifier("vehicle-speed")
    }
}

/// Power either side of nothing: out of the pack to the right, back into it to
/// the left. Nothing is left of centre, since there is less to come back.
struct PowerBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    let power: Double?

    /// How much of its half the bar fills.
    ///
    /// A square root rather than a straight scale: most of a drive happens under
    /// 40 kW, which a bar scaled to 250 would draw as a speck. Regeneration tops
    /// out far lower, so it has a scale of its own.
    static func fraction(_ power: Double) -> Double {
        let ceiling = power < 0 ? 80.0 : 250
        return min((abs(power) / ceiling).squareRoot(), 1)
    }

    private static let zero = 0.35

    private var isRegenerating: Bool { (power ?? 0) < 0 }

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { proxy in
                let zero = proxy.size.width * Self.zero
                let length = (isRegenerating ? zero : proxy.size.width - zero) * Self.fraction(power ?? 0)
                ZStack(alignment: .leading) {
                    Capsule().fill(DS.track)
                    Capsule()
                        .fill(isRegenerating ? Tone.charge.fill : Tone.live.fill)
                        .frame(width: length)
                        .offset(x: isRegenerating ? zero - length : zero)
                        .animation(reduceMotion ? nil : DS.numberAnimation, value: power)
                    Capsule()
                        .fill(DS.textPrimary)
                        .frame(width: 2, height: proxy.size.height + 8)
                        .offset(x: zero - 1)
                }
            }
            .frame(height: 10)
            HStack {
                Text("Regeneration").foregroundStyle(isRegenerating ? DS.textSecondary : DS.textTertiary)
                Spacer(minLength: 4)
                Text(ValueFormatting.number(power, unit: "kW", digits: 0))
                    .foregroundStyle(isRegenerating ? Tone.charge.text : Tone.live.text)
                    .rollingNumber(power)
                Spacer(minLength: 4)
                Text("Acceleration").foregroundStyle(isRegenerating ? DS.textTertiary : DS.textSecondary)
            }
            .textRole(.caption)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isRegenerating ? "Regeneration" : "Power")
        .accessibilityValue(ValueFormatting.number(power.map(abs), unit: "kW", digits: 0))
        .accessibilityIdentifier("vehicle-power")
    }
}

/// What is steering, when the server reports it.
///
/// Drawn only from a reading. Most deployments publish nothing about driving
/// aids, and on those this is never built at all: whether a car is driving
/// itself is not a thing to guess at in either direction.
struct SelfDrivingBadge: View {
    let mode: SelfDrivingMode

    var body: some View {
        StatusPill(text: mode.label, symbol: mode.symbol, tone: mode.isEngaged ? .live : .neutral)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(mode.accessibilityDescription)
            .accessibilityIdentifier("self-driving-badge")
    }
}

/// The gear, in the one letter on the stalk. Reverse and neutral are worth a
/// colour; a car in neutral on a hill is worth noticing.
struct ShiftStateBadge: View {
    let gear: String

    private var letter: String { gear.trimmingCharacters(in: .whitespaces).uppercased() }
    private var spokenName: String {
        switch letter {
        case "P": "Park"
        case "D": "Drive"
        case "R": "Reverse"
        case "N": "Neutral"
        default: letter
        }
    }

    var body: some View {
        StatusPill(text: letter, tone: letter == "R" || letter == "N" ? .fast : .neutral)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Gear")
            .accessibilityValue(Text(LocalizedStringKey(spokenName)))
            .accessibilityIdentifier("vehicle-shift-state")
    }
}

/// Says that readings are arriving as they happen, or that they have stopped.
struct LiveIndicator: View {
    let isStreaming: Bool

    var body: some View {
        HStack(spacing: 6) {
            if isStreaming { LiveDot(tone: .live, size: 7) } else { ProgressView().controlSize(.mini) }
            Text(isStreaming ? "Live" : "Reconnecting")
        }
        .textRole(.micro)
        .foregroundStyle(isStreaming ? Tone.live.text : DS.textSecondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(isStreaming ? Tone.live.wash : DS.elevated, in: .capsule)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("live-indicator")
    }
}
