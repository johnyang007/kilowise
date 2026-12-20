import SwiftData
import SwiftUI

/// What the car did: one day at a time.
struct ActivityTabView: View {
    enum Section: String, CaseIterable { case all, drives, charges }

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.locale) private var locale
    @SceneStorage("timeline-scope") private var section = Section.all
    @Environment(ShellModel.self) private var shell
    @State private var drives: [DriveEntry] = []
    @State private var charges: [ChargeEntry] = []
    @State private var hasLoaded = false
    @State private var filter = ActivityFilter()
    @State private var isFiltering = false
    /// What the right-hand column shows on a wide window.
    @State private var selection: String?
    @State private var timeline = BatteryTimeline(drives: [], charges: [])
    @Environment(\.presentSettings) private var settings
    @FocusState private var isSearchFocused: Bool

    private var units: UnitsDTO { environment.statusUnits ?? .metricDefaults }
    private var filtered: Bool { filter != ActivityFilter() || section != .all }

    private func rebuild() {
        timeline = BatteryTimeline(
            drives: section == .charges ? [] : filter.drives(drives, units: units),
            charges: section == .drives ? [] : filter.charges(charges),
            showParking: !filtered
        )
    }

    var body: some View {
        RootPage(.activity) {
            WidthReader { isWide in
                let selected = isWide ? timeline.entries.first { $0.id == selection } ?? timeline.entries.first : nil
                HStack(spacing: 0) {
                    column(selected: selected, isWide: isWide)
                        .frame(maxWidth: isWide ? 390 : .infinity)
                    if isWide {
                        Rectangle().fill(DS.hairline).frame(width: 1).ignoresSafeArea()
                        detail(selected).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .appRoutes()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in rebuild() }
        .onChange(of: filter) { rebuild() }
        .onChange(of: section) { rebuild() }
        .onChange(of: units) { rebuild() }
        .onChange(of: shell.isSearching) { isSearchFocused = shell.isSearching }
        .sheet(isPresented: $isFiltering) {
            ActivityFilterSheet(
                filter: $filter,
                section: section,
                places: ActivityPlaces.frequent(
                    drives.flatMap { [$0.origin, $0.destination] } + charges.map(\.address)
                ),
                units: units
            )
        }
        .task(id: LoadKey(
            car: environment.selectedCar,
            revision: environment.historyRevision,
            placesRevision: environment.placeAddresses.revision
        )) { load() }
        .onChange(of: environment.selectedCar) {
            filter = ActivityFilter()
            shell.isSearching = false
            selection = nil
            section = .all
        }
    }

    private struct LoadKey: Equatable {
        let car: CarIdentity?
        let revision: Int
        let placesRevision: Int
    }

    private struct WarmKey: Equatable {
        let firstKey: String?
        let count: Int
        let isDark: Bool
    }

    private func load() {
        guard let profile = environment.selectedProfile, let vehicle = environment.selectedVehicle else {
            drives = []
            charges = []
            rebuild()
            hasLoaded = false
            return
        }
        let driveRecords = DriveRepository(context: context).cached(serverID: profile.id, carID: vehicle.id, limit: nil)
        let chargeRecords = ChargeRepository(context: context).cached(serverID: profile.id, carID: vehicle.id, limit: nil)
        environment.enqueueMissingPlaceNames(for: driveRecords, charges: chargeRecords)
        let fallback: (CoordinateDTO) -> String? = { [placeAddresses = environment.placeAddresses] coordinate in
            placeAddresses.cachedName(for: coordinate)
        }
        drives = driveRecords.map { DriveEntry($0, fallback: fallback) }
        charges = chargeRecords.map { ChargeEntry($0, fallback: fallback) }
        rebuild()
        hasLoaded = true
    }

    // MARK: - Columns

    private func column(selected: LatestActivity?, isWide: Bool) -> some View {
        let state = state(total: drives.count + charges.count, matching: timeline.entries.count)
        let isDark = colorScheme == .dark
        let warmDrives = timeline.entries.compactMap { entry -> DriveEntry? in
            if case .drive(let drive) = entry, drive.end != nil { return drive }
            return nil
        }
        return VStack(spacing: 0) {
            if environment.isOffline, !timeline.entries.isEmpty {
                OfflineBanner().padding(.horizontal, DS.pagePadding)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if filtered && !shell.isSearching {
                        Button("Clear filters") { clear() }
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("activity-clear-active")
                    }
                    if state == .list {
                        HStack(alignment: .top) {
                            totals
                            SettingsButton()
                        }
                        ForEach(timeline.days) { day in
                            dayTitle(day)
                            ForEach(day.entries) { row in
                                TimelineRow(row: row, selected: selected?.id == row.id) {
                                    isSearchFocused = false
                                    if isWide { selection = row.id } else { shell.open(row.event.route) }
                                }
                            }
                        }
                    } else { placeholder(state) }
                }
                .padding(.horizontal, DS.pagePadding)
                .padding(.bottom, 16)
                .readableColumn()
            }
            .id(section)
            .task(id: WarmKey(firstKey: warmDrives.first?.cacheKey, count: warmDrives.count, isDark: isDark)) {
                let keys = warmDrives
                    .prefix(RouteThumbnailPrewarmer.memoryWarmLimit)
                    .map {
                        RouteSnapshotCache.cacheKey(
                            recordKey: $0.cacheKey,
                            size: RouteThumbnailPrewarmer.listThumbnailSize,
                            isDark: isDark
                        )
                    }
                await RouteSnapshotCache.shared.warmMemory(keys: keys)
            }
            .refreshable { await environment.refreshHistory() }
            .scrollDismissesKeyboard(.immediately)
            .swipeToChangeSegment($section)
            .accessibilityIdentifier(section == .charges ? "charge-history-screen" : "drive-history-screen")
            if shell.isSearching { controls }
        }
    }

    private func clear() {
        filter = ActivityFilter()
        section = .all
        isSearchFocused = false
    }

    private var totals: some View {
        let today = timeline.days.first.flatMap { group -> Double? in
            guard let day = group.day, Calendar.current.isDateInToday(day) else { return nil }
            let distances = group.entries.compactMap { row -> Double? in
                if case .drive(let d) = row.event { return d.distance }
                return nil
            }
            return distances.isEmpty ? nil : distances.reduce(0, +)
        }
        let title = today.map { locale.appFormat("Drove %@ today.", ValueFormatting.distance($0, units: units, digits: 0)) }
        return VStack(alignment: .leading, spacing: 8) {
            Headline(lead: filtered ? locale.appFormat("%@ results", timeline.entries.count.formatted()) : title ?? locale.appString("Timeline"))
            if let vehicleName = environment.selectedVehicle?.name {
                Text(vehicleName).textRole(.caption).foregroundStyle(DS.textSecondary)
            }
            if filtered {
                Text(line([
                    timeline.drives.count > 0 ? ValueFormatting.distance(timeline.drives.distance, units: units) : nil,
                    timeline.drives.efficiency.map { ValueFormatting.efficiency($0, units: units, digits: 0) },
                    timeline.charges.count > 0 ? "+" + ValueFormatting.energy(timeline.charges.energyAdded) : nil,
                    timeline.charges.cost.map { ValueFormatting.currency($0) }
                ])).textRole(.caption)
            }
        }
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("activity-totals")
    }

    private func dayTitle(_ day: ActivityDay<BatteryTimeline.Row>) -> some View {
        let drives = day.entries.compactMap { row -> DriveEntry? in
            if case .drive(let d) = row.event { return d }
            return nil
        }
        let added = day.entries.compactMap { row -> Double? in
            if case .charge(let c) = row.event { return c.energyAdded }
            return nil
        }
        return VStack(spacing: 10) {
            AdaptiveRow {
                Text(ActivityDay<LatestActivity>.title(day.day, locale: locale)).textRole(.title)
                Spacer(minLength: 0)
                Text(line([
                    drives.isEmpty ? nil : ValueFormatting.distance(DriveTotals(drives).distance, units: units),
                    added.isEmpty ? nil : "+" + ValueFormatting.energy(added.reduce(0, +))
                ])).textRole(.caption).foregroundStyle(DS.textSecondary)
            }
            Hairline()
        }
        .padding(.top, 24)
        .padding(.bottom, 6)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func detail(_ selected: LatestActivity?) -> some View {
        switch selected {
        case .drive(let d): DriveDetailView(driveID: d.id, isEmbedded: true).id("drive-\(d.cacheKey)")
        case .charge(let c): ChargeDetailView(chargeID: c.id, isEmbedded: true).id("charge-\(c.cacheKey)")
        case nil: EmptyState(title: "Nothing selected", message: "Choose a drive or a charge to see it here.", symbol: "sidebar.right")
        }
    }

    private var controls: some View {
        VStack(spacing: 6) {
            SegmentedCapsule(selection: $section, options: Section.allCases.map {
                .init(value: $0, title: $0 == .all ? "All" : ($0 == .drives ? "Drives" : "Charging"), name: $0.rawValue)
            })
            HStack(spacing: 6) {
                control("Filter", symbol: "line.3.horizontal.decrease", isOn: filter.driveChoices + filter.chargeChoices > 0) {
                    isSearchFocused = false
                    isFiltering = true
                }.accessibilityIdentifier("activity-filter")
                TextField("Search places", text: $filter.search)
                    .focused($isSearchFocused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("activity-search-field")
                if !filter.search.isEmpty {
                    control("Clear search", symbol: "xmark.circle.fill", isOn: false) { filter.search = "" }
                }
                control("Done", symbol: "checkmark", isOn: true) { shell.isSearching = false }
                    .accessibilityIdentifier("activity-search-done")
            }
        }
        .padding(.horizontal, DS.pagePadding)
        .padding(.vertical, 6)
        .background(.regularMaterial)
        .readableColumn()
    }

    private func control(_ title: String, symbol: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(isOn ? Tone.live.text : DS.textPrimary)
                .frame(width: 44, height: 44)
                .background(isOn ? Tone.live.wash : DS.track, in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(locale.appString(title))
    }

    // MARK: - Nothing to list

    private func state(total: Int, matching: Int) -> ActivityListState {
        .resolve(
            total: total,
            matching: matching,
            isCollecting: !hasLoaded || environment.isSyncingHistory || !environment.fleet.isComplete,
            isOffline: environment.isOffline
        )
    }

    @ViewBuilder private func placeholder(_ state: ActivityListState) -> some View {
        switch state {
        case .list: EmptyView()
        case .collecting:
            VStack(spacing: DS.cardSpacing) {
                EmptyState(
                    title: "Collecting your history",
                    message: "The first pass reads everything your server has recorded. Drives and charges appear here as they arrive.",
                    symbol: "arrow.down.circle"
                )
                .accessibilityIdentifier("activity-collecting")
                ForEach(0..<3, id: \.self) { _ in SkeletonCard() }
            }
        case .offline:
            EmptyState(
                title: "Cannot reach your server",
                message: "Nothing has been saved on this device yet, so there is nothing to show until it is back.",
                symbol: "icloud.slash"
            )
            .accessibilityIdentifier("activity-offline")
        case .noMatches:
            VStack(spacing: 4) {
                EmptyState(
                    title: "Nothing matches",
                    message: "No recorded trip or charge fits this search and these filters.",
                    symbol: "line.3.horizontal.decrease.circle"
                )
                .accessibilityIdentifier("activity-no-matches")
                Button("Clear filters") { clear() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("activity-clear-filters")
            }
        case .empty:
            VStack(alignment: .leading, spacing: 16) {
                Headline(lead: locale.appString("No records yet."), detail: locale.appString("Take your first drive."))
                Text("Drives and charges appear here after your server records them. The first sync includes past activity.")
                    .textRole(.body).foregroundStyle(DS.textSecondary)
                Button("Settings") { settings() }.buttonStyle(.bordered)
            }
            .padding(.top, 32)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("activity-empty")
        }
    }
}
