import SwiftUI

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
    /// What somebody should see to, in a few words.
    let warning: String?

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
        isLive: Bool,
        warning: String? = nil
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
        self.warning = warning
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
    static func items(in environment: AppEnvironment, locale: Locale = AppText.locale) -> [VehicleSwitcherItem] {
        environment.vehicles.map { vehicle in
            let isSelected = vehicle.id == environment.selectedVehicle?.id
            let isLive = isSelected && environment.hasLiveVehicleData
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
                isLive: isLive,
                warning: NowConclusion(
                    status: status,
                    lastAwake: isSelected ? environment.lastLiveStatus : nil,
                    tyres: isSelected ? environment.tyreSnapshot : TyreSnapshot(
                        current: status?.tpmsDetails, currentAt: other?.fetchedAt,
                        lastAwake: nil, lastAwakeAt: nil, units: units
                    )
                ).warning(locale: locale)
            )
        }
    }
}

/// The top of the Now page: which car this is, when it was last heard from, and
/// the way into the settings. A swipe across it is the next car.
struct VehicleHeader: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(ShellModel.self) private var shell
    @Environment(\.locale) private var locale
    /// Said instead of the state and its age.
    var caption: String?
    /// Over a map, where each half needs a surface of its own to be read on.
    var isFloating = false
    /// Shortcut to tyres when the page does not already show a tyre row.
    var onOpenTyres: (() -> Void)? = nil

    var body: some View {
        // Redrawn on a clock as well as on readings, or "4 min ago" would stay
        // there for as long as nothing arrived.
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            let items = VehicleSwitcherItem.items(in: environment, locale: locale)
            HStack(alignment: .center, spacing: 8) {
                if let selected = items.first(where: \.isSelected) ?? items.first {
                    name(selected, count: items.count, now: timeline.date)
                }
                Spacer(minLength: 0)
                if let onOpenTyres {
                    Button(action: onOpenTyres) {
                        Image(systemName: "tirepressure")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(isFloating ? DS.textPrimary : DS.textSecondary)
                            .frame(width: 44, height: 44)
                            .background { if isFloating { Color.clear.modifier(ShellSurface(shape: .circle)) } }
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Tyres")
                    .accessibilityHint("Opens the tyre pressures")
                    .accessibilityIdentifier("charging-tyres-button")
                }
                SettingsButton(isFloating: isFloating)
            }
            .frame(minHeight: 52)
        }
        .modifier(VehicleSwipe())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("vehicle-header")
    }

    @ViewBuilder private func name(_ item: VehicleSwitcherItem, count: Int, now: Date) -> some View {
        let caption = caption ?? item.caption(now: now, locale: locale)
        let label = Group {
            if isFloating {
                HStack(spacing: 8) {
                    title(item.name, opens: count > 1)
                    if item.isLive { LiveDot(tone: item.liveTone, size: 7) }
                    if let caption {
                        Text(item.isLive ? locale.appString("Live") : caption)
                            .textRole(.caption)
                            .foregroundStyle(DS.textSecondary)
                    }
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .modifier(ShellSurface(shape: .capsule))
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    title(item.name, opens: count > 1)
                    HStack(spacing: 6) {
                        if item.isLive { LiveDot(tone: item.liveTone, size: 7) }
                        if let caption { Text(caption).textRole(.caption).foregroundStyle(DS.textSecondary) }
                    }
                }
                .frame(minHeight: 44)
            }
        }
        .lineLimit(1)
        .contentTransition(.opacity)
        let value = [item.batteryText, caption].compactMap { $0 }.joined(separator: ", ")

        if count > 1 {
            // A tap opens the list. A drag is left to the swipe across the header.
            Button { shell.isChoosingVehicle = true } label: { label }
                .buttonStyle(TapOnlyButtonStyle())
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(item.name)
                .accessibilityValue(value)
                .accessibilityIdentifier("vehicle-name")
                .accessibilityAction { shell.isChoosingVehicle = true }
                .accessibilityHint("Swipe up or down to switch vehicles.")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: environment.stepVehicle(by: 1)
                    case .decrement: environment.stepVehicle(by: -1)
                    @unknown default: break
                    }
                }
        } else {
            label
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(item.name)
                .accessibilityValue(value)
                .accessibilityIdentifier("vehicle-name")
        }
    }

    private func title(_ name: String, opens: Bool) -> some View {
        HStack(spacing: 5) {
            Text(name).textRole(.title).foregroundStyle(DS.textPrimary)
            if opens {
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(DS.textSecondary)
            }
        }
    }
}

struct SettingsButton: View {
    @Environment(\.presentSettings) private var presentSettings
    var isFloating = false

    var body: some View {
        Button { presentSettings() } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(isFloating ? DS.textPrimary : DS.textSecondary)
                .frame(width: 44, height: 44)
                .background { if isFloating { Color.clear.modifier(ShellSurface(shape: .circle)) } }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        // The glyph lines up with the edge of the page, its target reaches past it.
        .padding(.trailing, isFloating ? 0 : -11)
        .accessibilityLabel("Settings")
        .accessibilityIdentifier("open-settings")
    }
}

extension AppEnvironment {
    /// The next car along, or the one before. Wraps round.
    func stepVehicle(by step: Int) {
        let items = VehicleSwitcherItem.items(in: self)
        guard let target = VehicleSwitcherItem.neighbor(of: selectedVehicle?.id, in: items, step: step) else { return }
        switchVehicle(to: target.id)
    }

    func switchVehicle(to id: Int) {
        guard id != selectedVehicle?.id, let vehicle = vehicles.first(where: { $0.id == id }) else { return }
        Haptics.impact()
        withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : DS.stateAnimation) { selectVehicle(vehicle) }
    }
}

/// Only the header owns this gesture. A drag over the map, a history row or
/// controls further down the page must never switch cars.
private struct VehicleSwipe: ViewModifier {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .offset(x: reduceMotion ? 0 : offset)
            .contentShape(.rect)
            .gesture(HeaderPan(enabled: environment.vehicles.count > 1) { translation, state in
                switch state {
                case .began, .changed:
                    offset = rubberBand(translation.width)
                default:
                    withAnimation(reduceMotion ? nil : DS.stateAnimation) { offset = 0 }
                    guard state == .ended,
                          let step = vehicleStep(translation: translation, layoutDirection: layoutDirection) else { return }
                    environment.stepVehicle(by: step)
                }
            })
    }
}

private struct HeaderPan: UIGestureRecognizerRepresentable {
    let enabled: Bool
    let action: (CGSize, UIGestureRecognizer.State) -> Void

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: nil)
            return vehicleStep(translation: CGSize(width: velocity.x, height: velocity.y), minimum: 0) != nil
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        pan.isEnabled = enabled
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        if pan.isEnabled != enabled { pan.isEnabled = enabled }
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        // Measure in the window so the header's feedback does not change the translation.
        let delta = pan.translation(in: nil)
        action(CGSize(width: delta.x, height: delta.y), pan.state)
    }
}

/// Which way a swipe goes, or nil for a drag that was not one.
func vehicleStep(translation: CGSize, minimum: CGFloat = 40, layoutDirection: LayoutDirection = .leftToRight) -> Int? {
    let distance = abs(translation.width)
    guard distance >= minimum, distance > abs(translation.height) * 1.5 else { return nil }
    return (translation.width < 0) == (layoutDirection == .leftToRight) ? 1 : -1
}

/// Follows the finger a little way and then no further.
func rubberBand(_ distance: CGFloat, limit: CGFloat = 34) -> CGFloat {
    let magnitude = abs(distance)
    guard magnitude > 0 else { return 0 }
    let damped = (limit * magnitude) / (magnitude + limit * 1.8)
    return distance < 0 ? -damped : damped
}

// MARK: - The list of cars

struct VehiclePickerSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var height: CGFloat = 420

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            let items = VehicleSwitcherItem.items(in: environment, locale: locale)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Headline(lead: title(items), role: .conclusion)
                    Text("Swiping sideways on the car name on Now switches cars too.")
                        .textRole(.caption)
                        .foregroundStyle(DS.textSecondary)
                        .padding(.top, 4)
                        .padding(.bottom, 16)
                    ForEach(items) { item in
                        Hairline()
                        Button {
                            environment.switchVehicle(to: item.id)
                            dismiss()
                        } label: { VehiclePickerRow(item: item, now: timeline.date) }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(item.isSelected ? .isSelected : [])
                            .accessibilityIdentifier("vehicle-option-\(item.id)")
                    }
                    Button("Close") { dismiss() }
                        .buttonStyle(.quiet)
                        .clipShape(.capsule)
                        .padding(.top, 10)
                        .accessibilityIdentifier("dismiss-button")
                }
                .padding(.horizontal, DS.pagePadding)
                .padding(.top, 28)
                .padding(.bottom, 12)
                .readableColumn()
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(DS.surface)
        .presentationDetents([.height(height), .large])
        .presentationCornerRadius(34)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("vehicle-picker-sheet")
        .task { await environment.refreshOtherVehicles(ifOlderThan: 30) }
    }

    /// Says which car to look at when one needs it, and nothing it cannot know
    /// when none does.
    private func title(_ items: [VehicleSwitcherItem]) -> String {
        let flagged = items.filter { $0.warning != nil }
        return switch flagged.count {
        case 0: locale.appString("Choose a car.")
        case 1: locale.appFormat("%@ needs a look.", flagged[0].name)
        default: locale.appFormat("%@ cars need a look.", "\(flagged.count)")
        }
    }
}

private struct VehiclePickerRow: View {
    @Environment(\.locale) private var locale
    let item: VehicleSwitcherItem
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            AdaptiveRow(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) { names }.lineLimit(1)
                        VStack(alignment: .leading, spacing: 0) { names }
                    }
                    state
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                RowEnd {
                    if let battery = item.batteryText {
                        Text(battery).textRole(.metric).foregroundStyle(DS.textPrimary)
                    }
                    if let range = item.rangeText {
                        Text(range).textRole(.caption).foregroundStyle(DS.textSecondary)
                    }
                }
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Tone.live.text)
                    .frame(width: 24)
                    .opacity(item.isSelected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            if item.batteryFraction != nil {
                BatteryBar(
                    level: item.batteryFraction, limit: item.chargeLimitFraction, tone: item.batteryTone,
                    isFlowing: item.activity == .charging, height: 6
                )
            }
        }
        .padding(.vertical, 16)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name)
        .accessibilityValue(
            [item.modelSubtitle, item.batteryText, item.rangeText, item.warning, item.caption(now: now, locale: locale)]
                .compactMap { $0 }
                .joined(separator: ", ")
        )
    }

    @ViewBuilder private var names: some View {
        Text(item.name).textRole(.metric).foregroundStyle(DS.textPrimary)
        if let model = item.modelSubtitle {
            Text(model).textRole(.caption).foregroundStyle(DS.textSecondary)
        }
    }

    @ViewBuilder private var state: some View {
        let caption = item.caption(now: now, locale: locale)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let warning = item.warning {
                Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
                Text([warning, caption].compactMap { $0 }.joined(separator: " · "))
            } else if let caption {
                Text(caption)
            }
        }
        .textRole(.caption)
        .foregroundStyle(item.warning == nil ? DS.textSecondary : Tone.fast.text)
        .fixedSize(horizontal: false, vertical: true)
    }
}
