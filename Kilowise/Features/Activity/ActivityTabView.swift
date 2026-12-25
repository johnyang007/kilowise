import SwiftData
import SwiftUI

/// What the car did: one day at a time.
struct ActivityTabView: View {
    enum Section: String, CaseIterable { case all, drives, charges }

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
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
        RootPage(.activity, appliesBarInset: false) {
            WidthReader { isWide in
                let selected = isWide ? timeline.entries.first { $0.id == selection } ?? timeline.entries.first : nil
                HStack(spacing: 0) {
                    column(selected: selected, isWide: isWide)
                        .safeAreaPadding(.bottom, shell.isSearching ? 0 : ShellMetrics.barInset)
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
        .onChange(of: filtered, initial: true) { _, active in shell.hasActiveActivityFilter = active }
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
        let compact = shell.isSearching || verticalSizeClass == .compact || typeSize.isAccessibilitySize
        let isDark = colorScheme == .dark
        let warmDrives = timeline.entries.compactMap { entry -> DriveEntry? in
            if case .drive(let drive) = entry, drive.end != nil { return drive }
            return nil
        }
        return VStack(spacing: 0) {
            ScrollViewReader { scrollProxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        Color.clear.frame(height: 0).id("activity-top")
                        if state == .list {
                            if compact { summaryDetails }
                            ForEach(timeline.days) { day in
                                dayTitle(day)
                                ForEach(day.entries) { row in
                                    TimelineRow(row: row, selected: selected?.id == row.id) {
                                        isSearchFocused = false
                                        if isWide { selection = row.id } else { shell.open(row.event.route) }
                                    }
                                }
                            }
                        } else {
                            placeholder(state)
                        }
                    }
                    .padding(.horizontal, DS.pagePadding)
                    .padding(.bottom, 16)
                    .readableColumn()
                }
                .refreshable { await environment.refreshHistory() }
                .scrollDismissesKeyboard(.immediately)
                .swipeToChangeSegment($section)
                .accessibilityIdentifier(section == .charges ? "charge-history-screen" : "drive-history-screen")
                .onChange(of: shell.scrollToTopCount[.activity]) { _, _ in
                    withAnimation(reduceMotion ? nil : DS.stateAnimation) {
                        scrollProxy.scrollTo("activity-top", anchor: .top)
                    }
                }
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
            .pinnedPageHeader {
                if environment.isOffline, !timeline.entries.isEmpty { OfflineBanner() }
                HStack(alignment: .top) {
                    if state == .list {
                        totals(compact: compact)
                    } else {
                        Spacer(minLength: 0)
                    }
                    SettingsButton()
                }
                .frame(minHeight: 52)
                .swipeToChangeSegment($section)
                if state == .list && !compact { summaryDetails.padding(.bottom, 4) }
            }
            if shell.isSearching { controls }
        }
    }

    private func clear() {
        filter = ActivityFilter()
        section = .all
        isSearchFocused = false
    }

    private var activeFilterBar: some View {
        let trimmedSearch = filter.search.trimmingCharacters(in: .whitespacesAndNewlines)
        return ScrollView(.horizontal) {
            HStack(spacing: 8) {
                if section != .all {
                    filterChip(locale.appString(section == .drives ? "Drives" : "Charging")) {
                        section = .all
                    }
                }
                if !trimmedSearch.isEmpty {
                    filterChip(trimmedSearch) { filter.search = "" }
                }
                if let place = filter.place {
                    filterChip(place) { filter.place = nil }
                }
                if let dateText = activeDateFilterText {
                    filterChip(dateText) {
                        filter.from = nil
                        filter.through = nil
                    }
                }
                if let distanceText = activeDistanceFilterText {
                    filterChip(distanceText) {
                        filter.minimumDistance = nil
                        filter.maximumDistance = nil
                    }
                }
                if let kind = filter.chargeKind {
                    filterChip(locale.appString(kind == .fast ? "Fast" : "AC")) {
                        filter.chargeKind = nil
                    }
                }
                Button { clear() } label: {
                    Text("Clear filters")
                        .textRole(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(Tone.live.text)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 34)
                        .background(Tone.live.wash, in: .capsule)
                        .frame(minHeight: 44)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("activity-clear-active")
            }
        }
        .scrollIndicators(.hidden)
        .padding(.top, 6)
    }

    private func filterChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(verbatim: title)
                    .textRole(.caption)
                    .foregroundStyle(DS.textPrimary)
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(DS.textSecondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 11)
            .frame(minHeight: 34)
            .background(DS.elevated, in: .capsule)
            .overlay { Capsule().strokeBorder(DS.hairline, lineWidth: 1) }
            .frame(minHeight: 44)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityHint("Clear filters")
    }

    private var activeDateFilterText: String? {
        let format = Date.FormatStyle.dateTime.month(.abbreviated).day().locale(locale)
        switch (filter.from, filter.through) {
        case let (from?, through?): return "\(from.formatted(format)) – \(through.formatted(format))"
        case let (from?, nil): return "≥ \(from.formatted(format))"
        case let (nil, through?): return "≤ \(through.formatted(format))"
        case (nil, nil): return nil
        }
    }

    private var activeDistanceFilterText: String? {
        let unit = units.lengthSymbol
        let fmt = { (v: Double) in v.formatted(.number.precision(.fractionLength(0...1))) }
        switch (filter.minimumDistance, filter.maximumDistance) {
        case let (min?, max?): return "\(fmt(min))–\(fmt(max)) \(unit)"
        case let (min?, nil): return "≥ \(fmt(min)) \(unit)"
        case let (nil, max?): return "≤ \(fmt(max)) \(unit)"
        case (nil, nil): return nil
        }
    }

    private func totals(compact: Bool) -> some View {
        let today = timeline.days.first.flatMap { group -> Double? in
            guard let day = group.day, Calendar.current.isDateInToday(day) else { return nil }
            let distances = group.entries.compactMap { row -> Double? in
                if case .drive(let d) = row.event { return d.distance }
                return nil
            }
            return distances.isEmpty ? nil : distances.reduce(0, +)
        }
        let title = today.map { locale.appFormat("Drove %@ today.", ValueFormatting.distance($0, units: units, digits: 0)) }
        return Headline(
            lead: filtered ? locale.appFormat("%@ results", timeline.entries.count.formatted()) : title ?? locale.appString("Timeline"),
            role: compact ? .title : .headline
        )
        .padding(.top, 8)
        .accessibilityIdentifier("activity-totals")
    }

    private var summaryDetails: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                if let vehicleName = environment.selectedVehicle?.name {
                    Text(vehicleName).textRole(.caption).foregroundStyle(DS.textSecondary).lineLimit(1)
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
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
            .accessibilityElement(children: .combine)
            if filtered && !shell.isSearching { activeFilterBar }
        }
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
            HStack(spacing: 8) {
                control("Filter", symbol: "line.3.horizontal.decrease", isOn: filter.driveChoices + filter.chargeChoices > 0) {
                    isSearchFocused = false
                    isFiltering = true
                }.accessibilityIdentifier("activity-filter")
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(DS.textTertiary)
                        .accessibilityHidden(true)
                    TextField("Search places", text: $filter.search)
                        .focused($isSearchFocused)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("activity-search-field")
                    if !filter.search.isEmpty {
                        Button { filter.search = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(DS.textTertiary)
                                .frame(width: 44, height: 44)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, -10)
                        .accessibilityLabel("Clear search")
                    }
                }
                .textRole(.body)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(DS.elevated, in: .capsule)
                .overlay { Capsule().strokeBorder(DS.hairline, lineWidth: 1) }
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
            VStack(spacing: 8) {
                EmptyState(
                    title: "Cannot reach your server",
                    message: "Nothing has been saved on this device yet, so there is nothing to show until it is back.",
                    symbol: "icloud.slash"
                )
                .accessibilityIdentifier("activity-offline")
                Button("Try again") { Task { await environment.refreshHistory() } }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("activity-offline-retry")
            }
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
