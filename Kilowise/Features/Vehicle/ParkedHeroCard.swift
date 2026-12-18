import MapKit
import SwiftUI

/// The car at rest: how much charge, how far that goes, and whether it is safe
/// where it is.
struct ParkedHeroCard: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.locale) private var locale
    let status: VehicleStatus
    let onOpenLocation: () -> Void

    private var units: UnitsDTO { environment.statusUnits ?? .metricDefaults }
    private var summary: VehicleHeroSummary { VehicleHeroSummary(status: status) }
    private var readings: VehicleReadings {
        VehicleReadings(
            status: status,
            lastAwake: environment.lastLiveStatus,
            lastAwakeAt: environment.lastLiveStatusAt,
            units: units,
            locale: locale
        )
    }

    var body: some View {
        let readings = readings
        GlassCard(spacing: 14) {
            AdaptiveRow {
                StatusPill(
                    text: summary.stateNoun,
                    symbol: summary.activity.symbol,
                    tone: summary.activity == .pluggedIn ? .charge : .neutral
                )
                .accessibilityIdentifier("vehicle-state-pill")
                Spacer(minLength: 0)
                UpdatedLabel(date: environment.statusFetchedAt, isStreaming: environment.isStreamingLive)
            }

            charge
            BatteryBar(
                level: summary.batteryFraction,
                limit: summary.chargeLimitFraction,
                tone: BatteryBar.tone(level: summary.batteryFraction, isCharging: false)
            )
            chips(readings)

            if let coordinate = readings.coordinate {
                LocationStrip(coordinate: coordinate, name: environment.livePlace.name, action: onOpenLocation)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("parked-hero-card")
    }

    private var charge: some View {
        AdaptiveRow(spacing: 8) {
            BatteryFigure(summary: summary)
            Spacer(minLength: 0)
            RowEnd {
                Text(ValueFormatting.distance(status.batteryDetails?.displayRange?.value, units: units, digits: 0))
                    .textRole(.metric)
                    .foregroundStyle(DS.textPrimary)
                    .rollingNumber(status.batteryDetails?.displayRange?.value)
                Text(locale.appString(status.batteryDetails?.displayRange?.label ?? "range"))
                    .textRole(.micro)
                    .foregroundStyle(DS.textSecondary)
                if let limit = status.chargingDetails?.reportedChargeLimit {
                    Text(locale.appFormat("Limit %@%%", "\(limit)"))
                        .textRole(.micro)
                        .foregroundStyle(DS.textTertiary)
                }
            }
            .padding(.top, 8)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("vehicle-range")
        }
    }

    private func chips(_ readings: VehicleReadings) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            FlowRow(spacing: 6) {
                ForEach(readings.chips) { chip in
                    StatusPill(text: chip.text, symbol: chip.symbol, tone: chip.tone)
                        .accessibilityIdentifier("vehicle-chip-\(chip.id)")
                }
            }
            if let readAt = readings.readWhileAwakeAt {
                Text(locale.appFormat("Read when it was last awake, %@", RelativeTime.short(since: readAt, locale: locale)))
                    .textRole(.micro)
                    .foregroundStyle(DS.textTertiary)
                    .accessibilityIdentifier("vehicle-readings-age")
            }
        }
    }
}

/// The big percentage every hero leads with.
struct BatteryFigure: View {
    @Environment(\.locale) private var locale
    let summary: VehicleHeroSummary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(summary.batteryText).textRole(.hero).rollingNumber(summary.batteryText)
            if summary.batteryFraction != nil { Text(verbatim: "%").textRole(.metric).foregroundStyle(DS.textSecondary) }
        }
        .foregroundStyle(DS.textPrimary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery")
        .accessibilityValue(summary.batteryFraction == nil ? locale.appString("Unavailable") : "\(summary.batteryText)%")
        .accessibilityIdentifier("vehicle-battery")
    }
}

/// When this was read. Ticks on its own, so it cannot go on saying "just now".
struct UpdatedLabel: View {
    @Environment(\.locale) private var locale
    let date: Date?
    var isStreaming = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            HStack(spacing: 6) {
                if isStreaming { LiveDot(size: 6) }
                Text(date.map { RelativeTime.short(since: $0, now: timeline.date, locale: locale) }
                    ?? locale.appString("Waiting for vehicle data"))
            }
            .textRole(.micro)
            .foregroundStyle(DS.textTertiary)
        }
        .accessibilityIdentifier("vehicle-updated")
    }
}

/// A strip of map with the car on it, naming the place.
private struct LocationStrip: View {
    @Environment(\.locale) private var locale
    let coordinate: CoordinateDTO
    let name: String?
    let action: () -> Void

    private var region: MKCoordinateRegion {
        MKCoordinateRegion(center: coordinate.mapCoordinate, latitudinalMeters: 300, longitudinalMeters: 300)
    }

    var body: some View {
        Button(action: action) {
            Map(position: .constant(.region(region)), interactionModes: []) {
                Annotation("", coordinate: coordinate.mapCoordinate) { VehicleMarker() }
                    .annotationTitles(.hidden)
            }
            .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
            .allowsHitTesting(false)
            // Centres the car below the name, which was drawn across it.
            .safeAreaPadding(.top, 36)
            .frame(height: 88)
            // The top corner: the bottom one is where the map credits its source.
            .overlay(alignment: .topLeading) {
                HStack(spacing: 5) {
                    Text(name ?? locale.appString("Vehicle location")).lineLimit(1)
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold))
                }
                .textRole(.micro)
                .foregroundStyle(DS.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: .capsule)
                .padding(8)
            }
            .clipShape(.rect(cornerRadius: DS.insetRadius, style: .continuous))
            .contentShape(.rect(cornerRadius: DS.insetRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Vehicle location")
        .accessibilityValue(name ?? "")
        .accessibilityIdentifier("vehicle-location-strip")
    }
}

/// The car on a map.
struct VehicleMarker: View {
    var heading: Double?

    var body: some View {
        ZStack {
            Circle().fill(Tone.live.fill.opacity(0.25)).frame(width: 34, height: 34)
            Circle().fill(.white).frame(width: 18, height: 18)
            if let heading {
                Image(systemName: "location.north.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Tone.live.fill)
                    .rotationEffect(.degrees(heading))
            } else {
                Circle().fill(Tone.live.fill).frame(width: 12, height: 12)
            }
        }
    }
}

/// Lays its children out left to right and wraps them.
struct FlowRow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let arranged = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? arranged.width, height: arranged.height)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        for (subview, frame) in zip(subviews, arrange(subviews, width: bounds.width).frames) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (frames: [CGRect], width: CGFloat, height: CGFloat) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: width.isFinite ? width : nil, height: nil))
            if x > 0, x + size.width > width {
                x = 0
                y += line + spacing
                line = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return (frames, widest, y + line)
    }
}
