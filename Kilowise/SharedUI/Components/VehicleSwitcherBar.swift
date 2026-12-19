import SwiftUI

/// How the top bar lets the owner move between cars.
///
/// Stored by raw value in `UserDefaults`, so renaming a case would silently
/// reset the owner's choice.
enum VehicleSwitcherStyle: String, CaseIterable, Identifiable, Sendable {
    /// Current car in the header, swipe left or right to cycle, tap for the fleet sheet.
    case sheet
    /// Every car laid out along the top header for one-tap switching.
    case tabs

    static let storageKey = "vehicle-switcher-style"

    var id: Self { self }

    var title: String {
        switch self {
        case .sheet: "Menu & swipe"
        case .tabs: "Horizontal bar"
        }
    }
}

/// One car in the switcher: what it is called, how much charge it holds, what it
/// is doing, and since when.
struct VehicleSwitcherItem: Identifiable, Equatable {
    let id: Int
    let name: String
    let modelSubtitle: String?
    let activity: VehicleHeroSummary.Activity
    let state: String?
    let batteryLevel: Int?
    let batteryFraction: Double?
    let chargeLimitFraction: Double?
    let rangeText: String?
    let isFastCharging: Bool
    let readAt: Date?
    let isSelected: Bool
    /// Only the selected car has a stream, so only it can be live.
    let isLive: Bool

    init(
        id: Int,
        name: String,
        modelSubtitle: String? = nil,
        activity: VehicleHeroSummary.Activity = .unavailable,
        state: String?,
        batteryLevel: Int? = nil,
        batteryFraction: Double? = nil,
        chargeLimitFraction: Double? = nil,
        rangeText: String? = nil,
        isFastCharging: Bool = false,
        readAt: Date?,
        isSelected: Bool,
        isLive: Bool
    ) {
        self.id = id
        self.name = name
        self.modelSubtitle = modelSubtitle
        self.activity = activity
        self.state = state
        self.batteryLevel = batteryLevel
        self.batteryFraction = batteryFraction
        self.chargeLimitFraction = chargeLimitFraction
        self.rangeText = rangeText
        self.isFastCharging = isFastCharging
        self.readAt = readAt
        self.isSelected = isSelected
        self.isLive = isLive
    }

    var batteryText: String? {
        batteryLevel.map { "\($0.formatted())%" }
    }

    var batteryTone: Tone {
        BatteryBar.tone(level: batteryFraction, isCharging: activity == .charging, isFast: isFastCharging)
    }

    var stateTone: Tone {
        switch activity {
        case .driving: .live
        case .charging: isFastCharging ? .fast : .charge
        case .pluggedIn: .charge
        case .parked, .asleep, .offline, .unavailable: .neutral
        }
    }

    /// Semantic colour for the streaming dot beside the selected car.
    var liveTone: Tone {
        switch activity {
        case .driving: .live
        case .charging: isFastCharging ? .fast : .charge
        default: .charge
        }
    }

    /// Whether an unselected car is actively moving or taking charge and worth a
    /// quiet colour dot in the horizontal bar.
    var hasActiveDot: Bool {
        activity == .driving || activity == .charging
    }

    /// "Asleep · 4 min ago". The state with its time, never the state alone for a
    /// car nothing is listening to.
    func caption(now: Date, locale: Locale) -> String? {
        guard let state else { return nil }
        guard !isLive, let readAt else { return locale.appString(state) }
        return "\(locale.appString(state)) · \(RelativeTime.short(since: readAt, now: now, locale: locale))"
    }

    /// The vehicle `step` positions away from `selectedID`, wrapping around so a
    /// swipe left or right never hits a dead end.
    static func neighbor(of selectedID: Int?, in items: [VehicleSwitcherItem], step: Int) -> VehicleSwitcherItem? {
        guard items.count > 1,
              let index = items.firstIndex(where: { $0.id == selectedID }) else { return nil }
        let target = ((index + step) % items.count + items.count) % items.count
        return items[target]
    }

    @MainActor
    static func items(in environment: AppEnvironment) -> [VehicleSwitcherItem] {
        environment.vehicles.map { vehicle in
            let isSelected = vehicle.id == environment.selectedVehicle?.id
            let isLive = isSelected && environment.isStreamingLive
            let other = environment.otherVehicleStatuses[vehicle.id]
            let status = isSelected ? environment.status : other?.status
            let summary = status.map { VehicleHeroSummary(status: $0) }
            let units = isSelected
                ? environment.statusUnits
                : (other?.units?.with(preference: environment.unitPreference) ?? environment.statusUnits)
            let model = TeslaModelNaming.displayName(vehicle.model ?? status?.carDetails?.model)
            let trim = vehicle.trim?.nilIfEmpty ?? status?.carDetails?.trimBadging?.nilIfEmpty
            let subtitle = [model, trim].compactMap { $0 }.joined(separator: " · ").nilIfEmpty
            let range = status?.batteryDetails?.displayRange.map {
                ValueFormatting.distance($0.value, units: units, digits: 0)
            }
            return VehicleSwitcherItem(
                id: vehicle.id,
                name: vehicle.name?.nilIfEmpty ?? "Tesla",
                modelSubtitle: subtitle,
                activity: summary?.activity ?? .unavailable,
                state: summary?.stateNoun,
                batteryLevel: status?.batteryDetails?.batteryLevel,
                batteryFraction: summary?.batteryFraction,
                chargeLimitFraction: summary?.chargeLimitFraction,
                rangeText: range,
                isFastCharging: status?.isFastCharging == true,
                // Avoid reading `statusFetchedAt` while streaming live — the caption
                // hides the relative time in live mode, and reading it would redraw
                // this header across all tabs on every telemetry tick.
                readAt: isSelected ? (isLive ? nil : environment.statusFetchedAt) : other?.fetchedAt,
                isSelected: isSelected,
                isLive: isLive
            )
        }
    }
}

/// Which car the whole app is about, pinned to the top of all three tabs.
struct VehicleSwitcherBar: View {
    private struct SwipeDrag: Equatable {
        enum Axis { case horizontal, vertical }
        var axis: Axis?
        var offset: CGFloat = 0
    }

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.presentSettings) private var presentSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @AppStorage(VehicleSwitcherStyle.storageKey) private var style = VehicleSwitcherStyle.sheet
    @Namespace private var namespace

    @State private var isShowingPicker = false
    @State private var swipeEdge: Edge?
    @GestureState(resetTransaction: Transaction(animation: DS.stateAnimation))
    private var swipeDrag = SwipeDrag()

    var body: some View {
        // Redrawn on a clock as well as on readings, or "4 min ago" would stay
        // there for as long as nothing arrived.
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            let items = VehicleSwitcherItem.items(in: environment)
            let selected = items.first(where: \.isSelected) ?? items.first
            HStack(alignment: .center, spacing: 10) {
                if items.count > 1 {
                    switch style {
                    case .sheet:
                        if let selected {
                            sheetHeader(selected, in: items, now: timeline.date)
                        }
                    case .tabs:
                        tabHeader(items, selected: selected, now: timeline.date)
                    }
                } else if let selected {
                    singleHeader(selected, now: timeline.date)
                    Spacer(minLength: 0)
                } else {
                    Spacer(minLength: 0)
                }
                settings
            }
        }
        .padding(.leading, DS.pagePadding - 6)
        .padding(.trailing, DS.pagePadding)
        .padding(.vertical, 6)
        .background(DS.canvas)
        .sheet(isPresented: $isShowingPicker) {
            VehiclePickerSheet { item in
                swipeEdge = nil
                select(item)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("vehicle-switcher")
    }

    // MARK: - Single car

    private func singleHeader(_ item: VehicleSwitcherItem, now: Date) -> some View {
        HStack(spacing: 8) {
            if item.isLive { LiveDot(tone: item.liveTone) }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(item.name)
                        .textRole(.metric)
                        .foregroundStyle(DS.textPrimary)
                        .lineLimit(1)
                    if let battery = item.batteryText {
                        HeaderBatteryBadge(
                            text: battery,
                            isCharging: item.activity == .charging,
                            tone: item.batteryTone
                        )
                    }
                }
                if let caption = item.caption(now: now, locale: locale) {
                    Text(caption)
                        .textRole(.micro)
                        .foregroundStyle(DS.textTertiary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.leading, 6)
        .frame(minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name)
        .accessibilityValue(headerAccessibilityValue(for: item, now: now))
    }

    // MARK: - Style 3: Dropdown sheet + horizontal swipe

    private func sheetHeader(_ item: VehicleSwitcherItem, in items: [VehicleSwitcherItem], now: Date) -> some View {
        let selectedIndex = items.firstIndex(where: \.isSelected) ?? 0
        return Button { isShowingPicker = true } label: {
            ZStack(alignment: .leading) {
                HStack(spacing: 8) {
                    if item.isLive { LiveDot(tone: item.liveTone) }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 7) {
                            Text(item.name)
                                .textRole(.metric)
                                .foregroundStyle(DS.textPrimary)
                                .lineLimit(1)
                            if let battery = item.batteryText {
                                HeaderBatteryBadge(
                                    text: battery,
                                    isCharging: item.activity == .charging,
                                    tone: item.batteryTone
                                )
                            }
                            Image(systemName: "chevron.down")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(DS.textTertiary)
                                .rotationEffect(.degrees(isShowingPicker ? 180 : 0))
                                .animation(reduceMotion ? nil : DS.stateAnimation, value: isShowingPicker)
                                .accessibilityHidden(true)
                        }
                        sheetSubtitle(item: item, count: items.count, selectedIndex: selectedIndex, now: now)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 6)
                .id(item.id)
                .transition(headerTransition)
            }
            .offset(x: reduceMotion ? 0 : swipeDrag.offset)
            .opacity(reduceMotion ? 1 : 1 - min(abs(swipeDrag.offset) / 96, 0.35))
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .clipped()
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .highPriorityGesture(horizontalSwipeGesture(in: items))
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(item.name)
        .accessibilityValue(headerAccessibilityValue(for: item, now: now))
        .accessibilityHint("Opens the vehicle list. Swipe left or right to switch.")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: stepVehicle(by: 1, in: items)
            case .decrement: stepVehicle(by: -1, in: items)
            @unknown default: break
            }
        }
        .accessibilityIdentifier("vehicle-switcher-button")
    }

    @ViewBuilder
    private func sheetSubtitle(item: VehicleSwitcherItem, count: Int, selectedIndex: Int, now: Date) -> some View {
        let caption = item.caption(now: now, locale: locale)
        HStack(spacing: 6) {
            if let caption {
                Text(caption)
                    .textRole(.micro)
                    .foregroundStyle(DS.textTertiary)
                    .lineLimit(1)
            }
            if caption != nil {
                Text("·")
                    .textRole(.micro)
                    .foregroundStyle(DS.textTertiary.opacity(0.6))
                    .accessibilityHidden(true)
            }
            VehiclePageDots(count: count, selectedIndex: selectedIndex)
        }
    }

    private var headerTransition: AnyTransition {
        guard !reduceMotion, let edge = swipeEdge else { return .opacity }
        let exit: Edge = edge == .trailing ? .leading : .trailing
        return .asymmetric(
            insertion: .move(edge: edge).combined(with: .opacity),
            removal: .move(edge: exit).combined(with: .opacity)
        )
    }

    private func horizontalSwipeGesture(in items: [VehicleSwitcherItem]) -> some Gesture {
        DragGesture(minimumDistance: 16)
            .updating($swipeDrag) { value, state, _ in
                let horizontal = value.translation.width
                let vertical = value.translation.height
                if state.axis == nil {
                    state.axis = abs(horizontal) > abs(vertical) ? .horizontal : .vertical
                }
                guard state.axis == .horizontal else { return }
                state.offset = Self.rubberBand(horizontal)
            }
            .onEnded { value in
                let horizontal = value.translation.width
                let vertical = value.translation.height
                guard abs(horizontal) > abs(vertical) else { return }
                let predicted = value.predictedEndTranslation.width
                if horizontal < -32 || predicted < -72 {
                    stepVehicle(by: 1, in: items)
                } else if horizontal > 32 || predicted > 72 {
                    stepVehicle(by: -1, in: items)
                }
            }
    }

    nonisolated static func rubberBand(_ distance: CGFloat, limit: CGFloat = 34) -> CGFloat {
        let magnitude = abs(distance)
        guard magnitude > 0 else { return 0 }
        let damped = (limit * magnitude) / (magnitude + limit * 1.8)
        return distance < 0 ? -damped : damped
    }

    // MARK: - Style 1: Editorial horizontal bar

    private func tabHeader(_ items: [VehicleSwitcherItem], selected: VehicleSwitcherItem?, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(alignment: .bottom, spacing: 18) {
                        ForEach(items) { item in
                            Button {
                                swipeEdge = nil
                                select(item)
                            } label: {
                                tabLabel(item)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(item.isSelected ? .isSelected : [])
                            .accessibilityIdentifier("vehicle-tab-\(item.id)")
                            .id(item.id)
                        }
                    }
                    .padding(.leading, 6)
                    .padding(.trailing, 20)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .mask(
                    HStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: 20)
                    }
                )
                .onChange(of: selected?.id, initial: true) { _, id in
                    if let id {
                        withAnimation(reduceMotion ? nil : DS.stateAnimation) {
                            proxy.scrollTo(id, anchor: .leading)
                        }
                    }
                }
            }
            if let selected, let caption = selected.caption(now: now, locale: locale) {
                Text(caption)
                    .textRole(.micro)
                    .foregroundStyle(DS.textTertiary)
                    .lineLimit(1)
                    .padding(.leading, 6)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }

    private func tabLabel(_ item: VehicleSwitcherItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                if item.isLive {
                    LiveDot(tone: item.liveTone, size: 7)
                } else if !item.isSelected && item.hasActiveDot {
                    Circle()
                        .fill(item.stateTone.fill)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                }
                Text(item.name)
                    .textRole(item.isSelected ? .metric : .title)
                    .foregroundStyle(item.isSelected ? DS.textPrimary : DS.textTertiary)
                    .lineLimit(1)
                if let battery = item.batteryText {
                    if item.isSelected {
                        HeaderBatteryBadge(
                            text: battery,
                            isCharging: item.activity == .charging,
                            tone: item.batteryTone
                        )
                    } else {
                        Text(battery)
                            .textRole(.micro)
                            .foregroundStyle(DS.textTertiary)
                            .lineLimit(1)
                    }
                }
            }
            Group {
                if item.isSelected {
                    Capsule()
                        .fill(DS.textPrimary)
                        .frame(width: 20, height: 2.5)
                        .matchedGeometryEffect(id: "selected-tab", in: namespace)
                } else {
                    Color.clear.frame(width: 20, height: 2.5)
                }
            }
            .accessibilityHidden(true)
        }
        .fixedSize(horizontal: true, vertical: false)
        .frame(minHeight: 34, alignment: .bottom)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name)
        .accessibilityValue([item.batteryText, item.state.map(locale.appString)].compactMap { $0 }.joined(separator: ", "))
    }

    // MARK: - Settings button

    private var settings: some View {
        Button { presentSettings() } label: {
            Image(systemName: "gearshape.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(DS.textSecondary)
                .frame(width: 40, height: 40)
                .background(DS.surface, in: .circle)
                .overlay { Circle().strokeBorder(DS.hairline, lineWidth: 1) }
                .frame(width: 44, height: 44)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Settings")
        .accessibilityIdentifier("open-settings")
    }

    // MARK: - Selection

    private func headerAccessibilityValue(for item: VehicleSwitcherItem, now: Date) -> String {
        [item.batteryText, item.caption(now: now, locale: locale)]
            .compactMap { $0 }
            .joined(separator: ", ")
    }

    private func stepVehicle(by step: Int, in items: [VehicleSwitcherItem]) {
        let currentID = items.first(where: \.isSelected)?.id
        guard let target = VehicleSwitcherItem.neighbor(of: currentID, in: items, step: step) else { return }
        swipeEdge = step > 0 ? .trailing : .leading
        select(target)
    }

    private func select(_ item: VehicleSwitcherItem) {
        guard !item.isSelected,
              let vehicle = environment.vehicles.first(where: { $0.id == item.id }) else { return }
        Haptics.impact()
        withAnimation(reduceMotion ? nil : DS.stateAnimation) {
            environment.selectVehicle(vehicle)
        }
    }
}

// MARK: - Header accents

private struct HeaderBatteryBadge: View {
    let text: String
    let isCharging: Bool
    let tone: Tone

    var body: some View {
        HStack(spacing: 3) {
            if isCharging {
                Image(systemName: "bolt.fill")
                    .imageScale(.small)
                    .accessibilityHidden(true)
            }
            Text(text)
                .rollingNumber(text)
        }
        .textRole(.micro)
        .foregroundStyle(tone.text)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(tone.wash, in: .capsule)
        .fixedSize()
    }
}

private struct VehiclePageDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let count: Int
    let selectedIndex: Int

    var body: some View {
        Group {
            if count <= 6 {
                HStack(spacing: 4) {
                    ForEach(0..<count, id: \.self) { index in
                        let isSelected = index == selectedIndex
                        Capsule()
                            .fill(isSelected ? DS.textSecondary : DS.textTertiary.opacity(0.35))
                            .frame(width: isSelected ? 12 : 4, height: 4)
                    }
                }
                .animation(reduceMotion ? nil : DS.stateAnimation, value: selectedIndex)
            } else {
                Text("\(selectedIndex + 1)/\(count)")
                    .textRole(.micro)
                    .foregroundStyle(DS.textTertiary)
            }
        }
        .fixedSize()
        .accessibilityHidden(true)
    }
}

// MARK: - Fleet picker sheet (Style 3)

private struct VehiclePickerSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    let onSelect: (VehicleSwitcherItem) -> Void

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 30)) { timeline in
                let items = VehicleSwitcherItem.items(in: environment)
                ScrollView {
                    VStack(spacing: DS.cardSpacing) {
                        ForEach(items) { item in
                            Button {
                                onSelect(item)
                                dismiss()
                            } label: {
                                VehiclePickerCard(item: item, now: timeline.date)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(item.isSelected ? .isSelected : [])
                            .accessibilityIdentifier("vehicle-option-\(item.id)")
                        }
                        if items.count > 1 {
                            Text("Swipe left or right on the header to switch vehicles.")
                                .textRole(.caption)
                                .foregroundStyle(DS.textTertiary)
                                .multilineTextAlignment(.center)
                                .padding(.top, 4)
                        }
                    }
                    .padding(.horizontal, DS.pagePadding)
                    .padding(.vertical, 12)
                    .readableColumn()
                }
                .pageCanvas()
            }
            .navigationTitle("Vehicles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { DismissButton() }
            }
            .accessibilityIdentifier("vehicle-picker-sheet")
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task { await environment.refreshOtherVehicles(ifOlderThan: 30) }
    }
}

private struct VehiclePickerCard: View {
    @Environment(\.locale) private var locale
    let item: VehicleSwitcherItem
    let now: Date

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        if item.isLive { LiveDot(tone: item.liveTone, size: 7) }
                        Text(item.name)
                            .textRole(.title)
                            .foregroundStyle(DS.textPrimary)
                            .lineLimit(2)
                        if item.isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Tone.live.text)
                                .accessibilityHidden(true)
                        }
                    }
                    if let subtitle = item.modelSubtitle {
                        Text(subtitle)
                            .textRole(.micro)
                            .foregroundStyle(DS.textTertiary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if let battery = item.batteryText {
                    RowEnd {
                        Text(battery)
                            .textRole(.metric)
                            .foregroundStyle(DS.textPrimary)
                        if let range = item.rangeText {
                            Text(range)
                                .textRole(.micro)
                                .foregroundStyle(DS.textSecondary)
                        }
                    }
                }
            }

            if item.batteryFraction != nil {
                BatteryBar(
                    level: item.batteryFraction,
                    limit: item.chargeLimitFraction,
                    tone: item.batteryTone,
                    isFlowing: item.activity == .charging,
                    height: 7
                )
            }

            AdaptiveRow(spacing: 8) {
                if let state = item.state {
                    StatusPill(text: state, symbol: item.activity.symbol, tone: item.stateTone)
                }
                Spacer(minLength: 0)
                if item.isLive {
                    Text(locale.appString("Live"))
                        .textRole(.micro)
                        .foregroundStyle(item.liveTone.text)
                } else if let readAt = item.readAt {
                    Text(RelativeTime.short(since: readAt, now: now, locale: locale))
                        .textRole(.micro)
                        .foregroundStyle(DS.textTertiary)
                }
            }
        }
        .padding(DS.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.surface, in: shape)
        .overlay {
            shape.strokeBorder(
                item.isSelected ? Tone.live.fill.opacity(0.45) : DS.hairline,
                lineWidth: item.isSelected ? 1.5 : 1
            )
            .allowsHitTesting(false)
        }
        .contentShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name)
        .accessibilityValue(accessibilityValue)
    }

    private var accessibilityValue: String {
        [
            item.modelSubtitle,
            item.batteryText,
            item.rangeText,
            item.caption(now: now, locale: locale)
        ]
        .compactMap { $0 }
        .joined(separator: ", ")
    }
}
