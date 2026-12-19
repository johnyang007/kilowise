import SwiftData
import SwiftUI

/// What the car did: its drives on one side, its charges on the other.
struct ActivityTabView: View {
    enum Section: String, CaseIterable { case drives, charges }

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.modelContext) private var context
    @Environment(\.locale) private var locale
    @SceneStorage("activity-section") private var section = Section.drives
    @State private var path = NavigationPath()
    @State private var drives: [DriveEntry] = []
    @State private var charges: [ChargeEntry] = []
    @State private var hasLoaded = false
    @State private var filter = ActivityFilter()
    @State private var isSearching = false
    @State private var isFiltering = false
    /// What the right-hand column shows on a wide window.
    @State private var openDrive: Int?
    @State private var openCharge: Int?
    @FocusState private var isSearchFocused: Bool

    private var units: UnitsDTO { environment.statusUnits ?? .metricDefaults }
    private var choices: Int { section == .drives ? filter.driveChoices : filter.chargeChoices }

    var body: some View {
        let visibleDrives = filter.drives(drives, units: units)
        let visibleCharges = filter.charges(charges)
        RootPage(path: $path) {
            WidthReader { isWide in
                HStack(spacing: 0) {
                    column(drives: visibleDrives, charges: visibleCharges, isWide: isWide)
                        .frame(maxWidth: isWide ? 380 : .infinity)
                    if isWide {
                        Rectangle().fill(DS.hairline).frame(width: 1).ignoresSafeArea()
                        detail(drives: visibleDrives, charges: visibleCharges)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .appRoutes()
        }
        .sheet(isPresented: $isFiltering) {
            ActivityFilterSheet(
                filter: $filter,
                section: section,
                places: ActivityPlaces.frequent(
                    section == .drives ? drives.flatMap { [$0.origin, $0.destination] } : charges.map(\.address)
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
            isSearching = false
            openDrive = nil
            openCharge = nil
        }
    }

    private struct LoadKey: Equatable {
        let car: CarIdentity?
        let revision: Int
        let placesRevision: Int
    }

    private func load() {
        guard let profile = environment.selectedProfile, let vehicle = environment.selectedVehicle else {
            drives = []
            charges = []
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
        hasLoaded = true
    }

    // MARK: - Columns

    private func column(drives visibleDrives: [DriveEntry], charges visibleCharges: [ChargeEntry], isWide: Bool) -> some View {
        VStack(spacing: 0) {
            controls
            if environment.isOffline, !(drives.isEmpty && charges.isEmpty) {
                OfflineBanner().padding(.horizontal, DS.pagePadding).padding(.bottom, 8)
                    .swipeToChangeSegment($section)
            }
            ScrollView {
                Group {
                    switch section {
                    case .drives:
                        let state = state(total: drives.count, matching: visibleDrives.count)
                        if state == .list {
                            DriveListView(entries: visibleDrives, selected: isWide ? shownDrive(visibleDrives) : nil) { id in
                                if isWide { openDrive = id } else { path.append(AppRoute.drive(id)) }
                            }
                        } else {
                            placeholder(state)
                        }
                    case .charges:
                        let state = state(total: charges.count, matching: visibleCharges.count)
                        if state == .list {
                            ChargeListView(entries: visibleCharges, selected: isWide ? shownCharge(visibleCharges) : nil) { id in
                                if isWide { openCharge = id } else { path.append(AppRoute.charge(id)) }
                            }
                        } else {
                            placeholder(state)
                        }
                    }
                }
                .padding(.horizontal, DS.pagePadding)
                .padding(.bottom, 16)
                .readableColumn()
            }
            .id(section)
            .refreshable { await environment.refreshHistory() }
            .scrollDismissesKeyboard(.immediately)
            .swipeToChangeSegment($section)
            .accessibilityIdentifier(section == .drives ? "drive-history-screen" : "charge-history-screen")
        }
    }

    private func shownDrive(_ visible: [DriveEntry]) -> Int? {
        visible.contains { $0.id == openDrive } ? openDrive : visible.first?.id
    }

    private func shownCharge(_ visible: [ChargeEntry]) -> Int? {
        visible.contains { $0.id == openCharge } ? openCharge : visible.first?.id
    }

    @ViewBuilder private func detail(drives: [DriveEntry], charges: [ChargeEntry]) -> some View {
        if section == .drives, let id = shownDrive(drives), let entry = drives.first(where: { $0.id == id }) {
            DriveDetailView(driveID: id, isEmbedded: true).id("drive-\(entry.cacheKey)")
        } else if section == .charges, let id = shownCharge(charges), let entry = charges.first(where: { $0.id == id }) {
            ChargeDetailView(chargeID: id, isEmbedded: true).id("charge-\(entry.cacheKey)")
        } else {
            EmptyState(
                title: "Nothing selected",
                message: "Choose a drive or a charge to see it here.",
                symbol: "sidebar.right"
            )
            .frame(maxHeight: .infinity)
        }
    }

    // MARK: - Controls

    private var controls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                SegmentedCapsule(selection: $section, options: Section.allCases.map {
                    .init(value: $0, title: $0 == .drives ? "Drives" : "Charging", name: $0.rawValue)
                })
                control("Search", symbol: "magnifyingglass", isOn: isSearching) {
                    isSearching.toggle()
                    isSearchFocused = isSearching
                    if !isSearching { filter.search = "" }
                }
                .accessibilityIdentifier("activity-search")
                control("Filter", symbol: "line.3.horizontal.decrease", isOn: choices > 0) { isFiltering = true }
                    .accessibilityValue(choices > 0 ? "\(choices)" : "")
                    .accessibilityIdentifier("activity-filter")
            }
            .swipeToChangeSegment($section)
            if isSearching {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(DS.textTertiary).accessibilityHidden(true)
                    TextField("Search places", text: $filter.search)
                        .focused($isSearchFocused)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("activity-search-field")
                    if !filter.search.isEmpty {
                        Button { filter.search = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(DS.textTertiary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                }
                .textRole(.body)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(DS.elevated, in: .rect(cornerRadius: DS.insetRadius, style: .continuous))
            }
        }
        .padding(.horizontal, DS.pagePadding)
        .padding(.bottom, 10)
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
                Button("Clear filters") { filter = ActivityFilter() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("activity-clear-filters")
            }
        case .empty:
            EmptyState(
                title: section == .drives ? "No drives yet" : "No charges yet",
                message: section == .drives
                    ? "A drive appears here once your server has recorded it."
                    : "A charge appears here once your server has recorded it.",
                symbol: section == .drives ? "road.lanes" : "bolt.car"
            )
            .accessibilityIdentifier("activity-empty")
        }
    }
}

/// The strip above a list: what the rows below it add up to.
struct TotalsStrip: View {
    struct Figure: Identifiable {
        let title: String
        let value: String
        var id: String { title }
    }

    let figures: [Figure]

    var body: some View {
        GlassCard(padding: 14) {
            AdaptiveRow {
                ForEach(figures) { MetricTile(title: $0.title, value: $0.value) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("activity-totals")
    }
}

/// A day's heading, and the rows under it.
struct DayGroups<Entry: Identifiable, Row: View>: View {
    @Environment(\.locale) private var locale
    let entries: [Entry]
    let date: (Entry) -> Date?
    @ViewBuilder let row: (Entry) -> Row

    var body: some View {
        ForEach(ActivityDay.group(entries, by: date)) { day in
            Text(ActivityDay<Entry>.title(day.day, locale: locale))
                .textRole(.caption)
                .foregroundStyle(DS.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 10)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
            ForEach(day.entries) { row($0) }
        }
    }
}
