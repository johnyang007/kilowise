import SwiftData
import SwiftUI

struct ChargeListView: View {
    @Environment(\.locale) private var locale
    let entries: [ChargeEntry]
    var selected: Int?
    let open: (Int) -> Void

    var body: some View {
        let totals = ChargeTotals(entries)
        LazyVStack(spacing: 8) {
            TotalsStrip(figures: [
                .init(title: "Energy added", value: ValueFormatting.energy(totals.energyAdded, digits: 0)),
                .init(title: "Cost", value: ValueFormatting.chargeCost(totals.cost)),
                .init(
                    title: "Average price",
                    value: totals.pricePerKWh.map { locale.appFormat("%@/kWh", ValueFormatting.currency($0)) } ?? "—"
                )
            ])
            DayGroups(entries: entries, date: \.start) { entry in
                Button { open(entry.id) } label: { ChargeRow(entry: entry, isSelected: entry.id == selected) }
                    .buttonStyle(ActivityRowButtonStyle())
                    .accessibilityIdentifier("charge-card-\(entry.id)")
            }
        }
    }
}

extension ChargeKind {
    var title: String { self == .fast ? "DC fast charging" : "AC charging" }
    var symbol: String { self == .fast ? "bolt.fill" : "powerplug.fill" }
    var tone: Tone { self == .fast ? .fast : .charge }
}

private struct ChargeRow: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.modelContext) private var context
    @Environment(\.locale) private var locale
    let entry: ChargeEntry
    let isSelected: Bool
    @State private var preview: ChargePreview?

    private var kind: ChargeKind { preview?.kind ?? entry.kind }

    var body: some View {
        ActivityRow(isSelected: isSelected) {
            picture
        } content: {
            Text(entry.address ?? locale.appString("Location not reported"))
                .textRole(.title)
                .foregroundStyle(DS.textPrimary)
                .lineLimit(2)
            Text(line([
                entry.start?.appFormatted(date: .omitted, time: .shortened),
                entry.energyAdded.map { "+\(ValueFormatting.number($0, unit: "kWh"))" },
                levels(entry.startLevel, entry.endLevel)
            ]))
            .textRole(.caption)
            .foregroundStyle(DS.textSecondary)
            HStack(spacing: 6) {
                if entry.end == nil { StatusPill(text: "In progress", tone: .charge) }
                Text(line([
                    power,
                    entry.minutes.map { ValueFormatting.duration(minutes: $0) },
                    entry.cost.map { ValueFormatting.currency($0) } ?? locale.appString("Cost not recorded")
                ]))
                .textRole(.caption)
                .foregroundStyle(DS.textTertiary)
            }
        }
        .task(id: entry.cacheKey) { await load() }
    }

    private var picture: some View {
        ZStack(alignment: .bottom) {
            if let preview, preview.power.count > 2 {
                MiniSparkline(values: preview.power, tone: kind.tone, includesZero: true).frame(height: 30)
            }
            Image(systemName: kind.symbol)
                .font(preview == nil ? .title2 : .footnote)
                .foregroundStyle(kind.tone.text)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: preview == nil ? .center : .topLeading)
                .padding(preview == nil ? 0 : 8)
        }
        .frame(width: 74, height: 58)
        .background(kind.tone.wash, in: .rect(cornerRadius: 12, style: .continuous))
        .clipShape(.rect(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(locale.appString(kind.title))
    }

    /// The peak once the session's detail has been read; until then the average,
    /// and said to be one.
    private var power: String? {
        if let peak = preview?.peakPower ?? entry.peakPower {
            return locale.appFormat("%@ peak", ValueFormatting.number(peak, unit: "kW", digits: 0))
        }
        return entry.averagePower.map {
            locale.appFormat("%@ average", ValueFormatting.number($0, unit: "kW", digits: $0 < 10 ? 1 : 0))
        }
    }

    /// Cached by session: a recycled row runs its task again, and the shape of a
    /// finished charge does not change.
    private func load() async {
        if let cached = HistoryPreviews.shared.charge(for: entry.cacheKey) {
            preview = cached
            return
        }
        preview = nil
        guard let profile = environment.selectedProfile, let vehicle = environment.selectedVehicle,
              let detail = try? await ChargeRepository(context: context).detail(
                  client: environment.client(for: profile), serverID: profile.id, carID: vehicle.id, chargeID: entry.id
              ) else { return }
        guard !Task.isCancelled else { return }
        let loaded = ChargePreview(detail)
        if entry.end != nil { HistoryPreviews.shared.store(charge: loaded, for: entry.cacheKey) }
        preview = loaded
    }
}
