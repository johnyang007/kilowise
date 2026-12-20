import SwiftData
import SwiftUI

/// "78% → 64%", when both ends are known.
func levels(_ start: Int?, _ end: Int?) -> String? {
    guard let start, let end else { return nil }
    return "\(start)% → \(end)%"
}

func line(_ parts: [String?]) -> String {
    parts.compactMap { $0 }.joined(separator: " · ")
}

extension ChargeKind {
    var title: String { self == .fast ? "DC fast charging" : "AC charging" }
    var symbol: String { self == .fast ? "bolt.fill" : "powerplug.fill" }
    var tone: Tone { self == .fast ? .fast : .charge }
}

struct TimelineRow: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.modelContext) private var context
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var size
    let row: BatteryTimeline.Row
    let selected: Bool
    let open: () -> Void
    @State private var chargePreview: ChargePreview?
    @State private var loadedChargeKey: String?

    private struct ChargePreviewKey: Equatable {
        let cacheKey: String
        let ongoingRevision: Int?
    }

    private var event: LatestActivity { row.event }

    private var chargeLoadKey: ChargePreviewKey? {
        guard case .charge(let c) = event else { return nil }
        return ChargePreviewKey(cacheKey: c.cacheKey, ongoingRevision: c.end == nil ? environment.historyRevision : nil)
    }

    private func resolvedChargePreview(for charge: ChargeEntry) -> ChargePreview? {
        if let chargePreview, loadedChargeKey == charge.cacheKey { return chargePreview }
        return HistoryPreviews.shared.charge(for: charge.cacheKey)
    }

    private func chargeKind(for charge: ChargeEntry) -> ChargeKind {
        resolvedChargePreview(for: charge)?.kind ?? charge.kind
    }

    private var tone: Tone {
        switch event {
        case .drive: .live
        case .charge(let c): chargeKind(for: c).tone
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Button(action: open) {
                HStack(alignment: .center, spacing: 12) {
                    if !size.isAccessibilitySize { thumbnail }
                    AdaptiveRow(spacing: 6) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(place).textRole(.title).foregroundStyle(DS.textPrimary)
                                .lineLimit(size.isAccessibilitySize ? nil : 2)
                            Text(details).textRole(.caption).foregroundStyle(DS.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: size.isAccessibilitySize ? .leading : .trailing, spacing: 4) {
                            Text(amount).textRole(.title).foregroundStyle(tone.text)
                            if let percent = levels(event.levels.start, event.levels.end) {
                                Text(percent).textRole(.caption).foregroundStyle(DS.textSecondary)
                            }
                        }
                        .layoutPriority(1)
                    }
                    .padding(.vertical, 6)
                }
                .padding(.vertical, 6)
                .multilineTextAlignment(.leading)
                .frame(minHeight: 70)
                .contentShape(.rect)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(tone.wash)
                            .padding(.horizontal, -8)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            .buttonStyle(TapOnlyButtonStyle())
            .accessibilityIdentifier(event.rowID)
            if let minutes = row.parkedMinutes {
                HStack(spacing: 8) {
                    if minutes > 0 {
                        Text(locale.appFormat("Parked for %@", ValueFormatting.duration(minutes: minutes)))
                            .textRole(.micro).foregroundStyle(DS.textSecondary).padding(.vertical, 3)
                    }
                    Hairline()
                }
                .frame(minHeight: 6)
            }
        }
        .task(id: chargeLoadKey) { await loadChargePreview() }
    }

    @ViewBuilder private var thumbnail: some View {
        switch event {
        case .drive(let d):
            RouteThumbnailView(
                cacheKey: d.cacheKey,
                driveID: d.id,
                width: RouteThumbnailPrewarmer.listThumbnailSize.width,
                height: RouteThumbnailPrewarmer.listThumbnailSize.height,
                isCompleted: d.end != nil
            )
        case .charge(let c):
            chargeThumbnail(for: c)
        }
    }

    private func chargeThumbnail(for charge: ChargeEntry) -> some View {
        let preview = resolvedChargePreview(for: charge)
        let kind = preview?.kind ?? charge.kind
        let hasCurve = (preview?.power.count ?? 0) > 2
        return ZStack(alignment: .bottom) {
            if let preview, hasCurve {
                MiniSparkline(values: preview.power, tone: kind.tone, includesZero: true).frame(height: 30)
            }
            Image(systemName: kind.symbol)
                .font(hasCurve ? .footnote : .title2)
                .foregroundStyle(kind.tone.text)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: hasCurve ? .topLeading : .center)
                .padding(hasCurve ? 8 : 0)
        }
        .frame(
            width: RouteThumbnailPrewarmer.listThumbnailSize.width,
            height: RouteThumbnailPrewarmer.listThumbnailSize.height
        )
        .background(kind.tone.wash, in: .rect(cornerRadius: 12, style: .continuous))
        .clipShape(.rect(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(locale.appString(kind.title))
    }

    private func loadChargePreview() async {
        guard case .charge(let entry) = event else { return }
        if let cached = HistoryPreviews.shared.charge(for: entry.cacheKey) {
            chargePreview = cached
            loadedChargeKey = entry.cacheKey
            return
        }
        guard let profile = environment.selectedProfile, let vehicle = environment.selectedVehicle,
              let detail = try? await ChargeRepository(context: context).detail(
                  client: environment.client(for: profile),
                  serverID: profile.id,
                  carID: vehicle.id,
                  chargeID: entry.id
              ) else { return }
        guard !Task.isCancelled else { return }
        let loaded = ChargePreview(detail)
        if entry.end != nil { HistoryPreviews.shared.store(charge: loaded, for: entry.cacheKey) }
        chargePreview = loaded
        loadedChargeKey = entry.cacheKey
    }

    private var place: String {
        switch event {
        case .drive(let d): d.route(locale: locale)
        case .charge(let c): c.address ?? locale.appString("Location not reported")
        }
    }

    private var details: String {
        let time = event.start?.appFormatted(date: .omitted, time: .shortened)
        let ongoing = event.end == nil ? locale.appString("In progress") : nil
        switch event {
        case .drive(let d):
            return line([time, ongoing, d.minutes.map { ValueFormatting.duration(minutes: $0) },
                         d.efficiency.map { ValueFormatting.efficiency($0, units: environment.statusUnits, digits: 0) }])
        case .charge(let c):
            let kind = chargeKind(for: c)
            return line([time, ongoing, locale.appString(kind.title), c.minutes.map { ValueFormatting.duration(minutes: $0) },
                         c.cost.map { ValueFormatting.currency($0) }])
        }
    }

    private var amount: String {
        switch event {
        case .drive(let d): ValueFormatting.distance(d.distance, units: environment.statusUnits)
        case .charge(let c): c.energyAdded.map { "+" + ValueFormatting.energy($0) } ?? "—"
        }
    }
}
