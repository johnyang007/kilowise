import SwiftUI

/// One car in the switcher: what it is called, what it is doing, since when.
struct VehicleSwitcherItem: Identifiable, Equatable {
    let id: Int
    let name: String
    let state: String?
    let readAt: Date?
    let isSelected: Bool
    /// Only the selected car has a stream, so only it can be live.
    let isLive: Bool

    /// "Asleep · 4 min ago". The state with its time, never the state alone for a
    /// car nothing is listening to.
    func caption(now: Date, locale: Locale) -> String? {
        guard let state else { return nil }
        guard !isLive, let readAt else { return locale.appString(state) }
        return "\(locale.appString(state)) · \(RelativeTime.short(since: readAt, now: now, locale: locale))"
    }

    @MainActor
    static func items(in environment: AppEnvironment) -> [VehicleSwitcherItem] {
        environment.vehicles.map { vehicle in
            let isSelected = vehicle.id == environment.selectedVehicle?.id
            let other = environment.otherVehicleStatuses[vehicle.id]
            let status = isSelected ? environment.status : other?.status
            return VehicleSwitcherItem(
                id: vehicle.id,
                name: vehicle.name?.nilIfEmpty ?? "Tesla",
                state: status.map { VehicleHeroSummary(status: $0).stateNoun },
                readAt: isSelected ? environment.statusFetchedAt : other?.fetchedAt,
                isSelected: isSelected,
                isLive: isSelected && environment.isStreamingLive
            )
        }
    }
}

/// Which car the whole app is about, pinned to the top of all three tabs.
struct VehicleSwitcherBar: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.presentSettings) private var presentSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @Namespace private var namespace

    var body: some View {
        // Redrawn on a clock as well as on readings, or "4 min ago" would stay
        // there for as long as nothing arrived.
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            let items = VehicleSwitcherItem.items(in: environment)
            HStack(spacing: 10) {
                if items.count > 1 {
                    switcher(items, now: timeline.date)
                } else if let item = items.first {
                    label(item, now: timeline.date).padding(.leading, 4)
                    Spacer(minLength: 0)
                } else {
                    Spacer(minLength: 0)
                }
                settings
            }
        }
        .padding(.horizontal, DS.pagePadding)
        .padding(.vertical, 6)
        .background(DS.canvas)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("vehicle-switcher")
    }

    private func switcher(_ items: [VehicleSwitcherItem], now: Date) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    ForEach(items) { item in
                        Button { select(item) } label: {
                            label(item, now: now)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .background {
                                    if item.isSelected {
                                        Capsule()
                                            .fill(DS.elevated)
                                            .overlay { Capsule().strokeBorder(DS.hairline, lineWidth: 1) }
                                            .matchedGeometryEffect(id: "selected", in: namespace)
                                    }
                                }
                                .contentShape(.capsule)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(item.isSelected ? .isSelected : [])
                        .accessibilityIdentifier("vehicle-pill-\(item.id)")
                        .id(item.id)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onChange(of: items.first(where: \.isSelected)?.id, initial: true) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    private func label(_ item: VehicleSwitcherItem, now: Date) -> some View {
        HStack(spacing: 8) {
            if item.isLive { LiveDot() }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .textRole(.title)
                    .foregroundStyle(item.isSelected ? DS.textPrimary : DS.textSecondary)
                if let caption = item.caption(now: now, locale: locale) {
                    Text(caption).textRole(.micro).foregroundStyle(DS.textTertiary)
                }
            }
            .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name)
        .accessibilityValue(item.caption(now: now, locale: locale) ?? "")
    }

    private var settings: some View {
        Button { presentSettings() } label: {
            Image(systemName: "gearshape.fill")
                .font(.body.weight(.semibold))
                .foregroundStyle(DS.textSecondary)
                .frame(width: 44, height: 44)
                .background(DS.elevated, in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Settings")
        .accessibilityIdentifier("open-settings")
    }

    private func select(_ item: VehicleSwitcherItem) {
        guard !item.isSelected, let vehicle = environment.vehicles.first(where: { $0.id == item.id }) else { return }
        Haptics.impact()
        withAnimation(reduceMotion ? nil : DS.stateAnimation) { environment.selectVehicle(vehicle) }
    }
}
