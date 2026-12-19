import SwiftUI

struct DriveListView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.colorScheme) private var colorScheme
    let entries: [DriveEntry]
    /// The row whose detail is open beside the list.
    var selected: Int?
    let open: (Int) -> Void

    private struct WarmKey: Equatable {
        let firstKey: String?
        let count: Int
        let isDark: Bool
    }

    var body: some View {
        let totals = DriveTotals(entries)
        let units = environment.statusUnits
        let isDark = colorScheme == .dark
        LazyVStack(spacing: 8) {
            TotalsStrip(figures: [
                .init(title: "Distance", value: ValueFormatting.distance(totals.distance, units: units, digits: 0)),
                .init(title: "Drives", value: totals.count.formatted()),
                .init(
                    title: "Average use",
                    value: totals.efficiency.map { ValueFormatting.efficiency($0, units: units, digits: 0) } ?? "—"
                )
            ])
            DayGroups(entries: entries, date: \.start) { entry in
                Button { open(entry.id) } label: { DriveRow(entry: entry, isSelected: entry.id == selected) }
                    .buttonStyle(TapOnlyButtonStyle())
                    .accessibilityIdentifier("drive-card-\(entry.id)")
            }
        }
        .task(id: WarmKey(firstKey: entries.first?.cacheKey, count: entries.count, isDark: isDark)) {
            let keys = entries
                .prefix(RouteThumbnailPrewarmer.memoryWarmLimit)
                .filter { $0.end != nil }
                .map {
                    RouteSnapshotCache.cacheKey(
                        recordKey: $0.cacheKey,
                        size: RouteThumbnailPrewarmer.listThumbnailSize,
                        isDark: isDark
                    )
                }
            await RouteSnapshotCache.shared.warmMemory(keys: keys)
        }
    }
}

private struct DriveRow: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.locale) private var locale
    let entry: DriveEntry
    let isSelected: Bool

    var body: some View {
        ActivityRow(isSelected: isSelected) {
            RouteThumbnailView(cacheKey: entry.cacheKey, driveID: entry.id, width: 74, isCompleted: entry.end != nil)
        } content: {
            Text(entry.route(locale: locale)).textRole(.title).foregroundStyle(DS.textPrimary).lineLimit(2)
            Text(line([
                entry.start?.appFormatted(date: .omitted, time: .shortened),
                entry.distance.map { ValueFormatting.distance($0, units: environment.statusUnits) },
                entry.minutes.map { ValueFormatting.duration(minutes: $0) }
            ]))
            .textRole(.caption)
            .foregroundStyle(DS.textSecondary)
            HStack(spacing: 6) {
                if entry.end == nil { StatusPill(text: "In progress", tone: .live) }
                Text(line([
                    entry.efficiency.map { ValueFormatting.efficiency($0, units: environment.statusUnits, digits: 0) },
                    levels(entry.startLevel, entry.endLevel)
                ]))
                .textRole(.caption)
                .foregroundStyle(DS.textTertiary)
            }
        }
    }
}

/// "78% → 64%", when both ends are known.
func levels(_ start: Int?, _ end: Int?) -> String? {
    guard let start, let end else { return nil }
    return "\(start)% → \(end)%"
}

func line(_ parts: [String?]) -> String {
    parts.compactMap { $0 }.joined(separator: " · ")
}

/// A picture on the left, words on the right: the shape both lists share.
struct ActivityRow<Picture: View, Content: View>: View {
    var isSelected = false
    @ViewBuilder let picture: Picture
    @ViewBuilder let content: Content

    var body: some View {
        GlassCard(padding: 12) {
            HStack(alignment: .center, spacing: 12) {
                picture
                VStack(alignment: .leading, spacing: 3) { content }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                DisclosureChevron()
            }
        }
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous)
                    .strokeBorder(Tone.live.fill, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
