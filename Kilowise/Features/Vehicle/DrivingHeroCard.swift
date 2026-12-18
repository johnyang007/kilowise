import SwiftUI

/// The car moving: how fast, how hard, how far, and where.
struct DrivingHeroCard: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let status: VehicleStatus
    let onOpenMap: () -> Void

    private var units: UnitsDTO { environment.statusUnits ?? .metricDefaults }
    private var summary: VehicleHeroSummary {
        VehicleHeroSummary(status: status, placeName: environment.livePlace.name)
    }

    var body: some View {
        GlassCard(spacing: 14) {
            AdaptiveRow {
                LiveIndicator(isStreaming: environment.isStreamingLive)
                Spacer(minLength: 0)
                if let mode = summary.selfDriving { SelfDrivingBadge(mode: mode) }
                if let gear = summary.shiftState { ShiftStateBadge(gear: gear) }
            }
            speed
            PowerBar(power: status.livePower)
            totals
            map
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("driving-hero-card")
    }

    private var speed: some View {
        AdaptiveRow(spacing: 8) {
            SpeedFigure(speed: status.liveSpeed, units: units)
            Spacer(minLength: 0)
            RowEnd {
                Text(level ?? "—").textRole(.metric).foregroundStyle(DS.textPrimary)
                Text(range)
                    .textRole(.micro)
                    .foregroundStyle(DS.textSecondary)
            }
            .padding(.top, 8)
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
        return AdaptiveRow {
            MetricTile(title: "Distance", value: ValueFormatting.distance(totals.distance, units: units, digits: 1))
            MetricTile(
                title: "Duration",
                value: totals.elapsed.map { ValueFormatting.duration(minutes: max(Int($0 / 60), 1)) } ?? "—"
            )
            MetricTile(title: "Consumption", value: LiveMetrics.consumption(totals, units).value)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live-drive-totals")
    }

    /// The map keeps its place whether or not this reading carried a position.
    /// Two layouts, one with a map and one without, is what used to make it flash.
    private var map: some View {
        let height: CGFloat = dynamicTypeSize.isAccessibilitySize ? 170 : 140
        return Button(action: onOpenMap) {
            ZStack(alignment: .bottomLeading) {
                if let coordinate = environment.liveMapCoordinate {
                    LiveLocationMap(
                        coordinate: coordinate.mapCoordinate,
                        heading: status.drivingDetails?.heading,
                        route: environment.liveMapRoute,
                        height: height
                    )
                } else {
                    RoundedRectangle(cornerRadius: DS.insetRadius, style: .continuous)
                        .fill(DS.elevated)
                        .frame(height: height)
                }
                HStack(spacing: 5) {
                    Text(place).lineLimit(1)
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.caption2.weight(.bold))
                }
                .textRole(.micro)
                .foregroundStyle(DS.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: .capsule)
                .padding(8)
            }
            .contentShape(.rect(cornerRadius: DS.insetRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("The route driven so far")
        .accessibilityValue(place)
        .accessibilityHint("Opens the full screen map")
        .accessibilityIdentifier("hero-live-map")
    }

    /// "Stopped · Crystal Drive" at a red light, the road otherwise.
    private var place: String {
        let place = summary.placeText
        guard summary.isStoppedInDrive || summary.stateNoun != "Driving" else {
            return place ?? locale.appString("Driving")
        }
        return [locale.appString(summary.stateNoun), place].compactMap { $0 }.joined(separator: " · ")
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
            Text(number).textRole(role).rollingNumber(number)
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
/// the left.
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

    private var isRegenerating: Bool { (power ?? 0) < 0 }

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { proxy in
                let half = proxy.size.width / 2
                let length = half * Self.fraction(power ?? 0)
                ZStack(alignment: .leading) {
                    Capsule().fill(DS.track)
                    Capsule()
                        .fill(isRegenerating ? Tone.charge.fill : Tone.live.fill)
                        .frame(width: length)
                        .offset(x: isRegenerating ? half - length : half)
                        .animation(reduceMotion ? nil : DS.numberAnimation, value: power)
                    Capsule()
                        .fill(DS.textPrimary)
                        .frame(width: 2, height: proxy.size.height + 6)
                        .offset(x: half - 1)
                }
            }
            .frame(height: 10)
            HStack {
                Text("Regeneration").foregroundStyle(isRegenerating ? DS.textSecondary : DS.textTertiary)
                Spacer(minLength: 4)
                Text(ValueFormatting.number(power, unit: "kW", digits: 0))
                    .foregroundStyle(DS.textPrimary)
                    .rollingNumber(power)
                Spacer(minLength: 4)
                Text("Acceleration").foregroundStyle(isRegenerating ? DS.textTertiary : DS.textSecondary)
            }
            .textRole(.micro)
            .foregroundStyle(DS.textSecondary)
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
