import MapKit
import SwiftUI

/// The car at rest: whether anything needs doing, how far it would go, and where
/// it is. What is in order is one line. What is not gets the page.
struct ParkedNow: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    let status: VehicleStatus
    @Environment(ShellModel.self) private var shell
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expandedID: String?
    let history: NowHistory
    /// A wide window has the map beside the page, and room for the whole day.
    let isWide: Bool
    let openTyres: () -> Void
    let openLocation: () -> Void
    let openActivity: (LatestActivity) -> Void

    /// The rest of the day is on the timeline, one tab away.
    private static let phoneActivityLimit = 6

    private var units: UnitsDTO { environment.statusUnits ?? .metricDefaults }
    private var summary: VehicleHeroSummary { VehicleHeroSummary(status: status) }

    var body: some View {
        let conclusion = environment.nowConclusion
        let readings = VehicleReadings(
            status: status, lastAwake: environment.lastLiveStatus, lastAwakeAt: environment.lastLiveStatusAt,
            units: units, locale: locale
        )
        let range = status.batteryDetails?.displayRange.map { ValueFormatting.distance($0.value, units: units, digits: 0) }
        let tyreWarning: TyreSnapshot? = if case .tyres = conclusion.subject { environment.tyreSnapshot } else { nil }
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                TimelineView(.periodic(from: .now, by: 30)) { timeline in
                    Headline(
                        lead: conclusion.lead(locale: locale),
                        detail: conclusion.detail(range: range, readAt: environment.readingsDate, now: timeline.date, locale: locale),
                        role: .metric, tone: conclusion.tone
                    )
                }
                .accessibilityIdentifier("now-headline")
                .padding(.bottom, tyreWarning == nil ? 6 : 12)

                if let snapshot = tyreWarning {
                    warning(snapshot: snapshot)
                    stateRow(readings, omitsTyres: true)
                    Hairline()
                    compactBattery(range: range).padding(.vertical, 10)
                } else {
                    battery(conclusion, range: range).padding(.bottom, 8)
                    stateRow(readings, omitsTyres: false)
                        .padding(.horizontal, 11)
                        .background(DS.textPrimary.opacity(0.048), in: .rect(cornerRadius: DS.insetRadius))
                }
            }
            .overviewCard(conclusion.tone ?? .live, symbol: "car.fill", verticalPadding: 13)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("parked-hero-card")

            if !isWide, let coordinate = readings.coordinate {
                PlaceMap(
                    coordinate: coordinate,
                    text: environment.placeText(history: history, coordinate: coordinate, locale: locale),
                    isStale: conclusion.isStale, height: 136, action: openLocation
                )
                .pageMap(cornerRadius: DS.cardRadius)
            }
            if conclusion.subject == .serverUnreachable {
                GlassCard(padding: 12) { ServerOfflineNote() }
            }
            events
        }
        .padding(.horizontal, DS.pagePadding)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Charge

    private func battery(_ conclusion: NowConclusion, range: String?) -> some View {
        VStack(spacing: 2) {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(alignment: .lastTextBaseline, spacing: 12))
            layout {
                BatteryFigure(summary: summary, isStale: conclusion.isStale)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
                    ForEach(notes(conclusion, range: range), id: \.self) { Text($0) }
                }
                .textRole(.caption)
                .foregroundStyle(DS.textSecondary)
                .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("vehicle-range")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            BatteryBar(
                level: summary.batteryFraction, limit: conclusion.isStale ? nil : summary.chargeLimitFraction,
                tone: BatteryBar.tone(level: summary.batteryFraction, isCharging: false), isStale: conclusion.isStale, height: 6
            )
        }
    }

    private func notes(_ conclusion: NowConclusion, range: String?) -> [String] {
        if conclusion.isStale {
            return [
                range.map { locale.appFormat("%@ of range then", $0) },
                locale.appString("May be a little less by now")
            ].compactMap { $0 }
        }
        return [
            status.chargingDetails?.reportedChargeLimit.map { locale.appFormat("Charges to %@%%", "\($0)") },
            history.standbyPercentPerDay.flatMap {
                $0 >= 0.05 ? locale.appFormat("Loses about %@%% a day parked", $0.formatted(.number.precision(.fractionLength(1)))) : nil
            }
        ].compactMap { $0 }
    }

    private func compactBattery(range: String?) -> some View {
        VStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(summary.batteryFraction == nil ? "—" : "\(summary.batteryText)%")
                    .textRole(.metric)
                    .foregroundStyle(DS.textPrimary)
                    .accessibilityLabel("Battery")
                    .accessibilityValue(summary.batteryFraction == nil ? locale.appString("Unavailable") : "\(summary.batteryText)%")
                    .accessibilityIdentifier("vehicle-battery")
                Spacer(minLength: 8)
                if let range {
                    Text(locale.appFormat("%@ of range", range)).textRole(.caption).foregroundStyle(DS.textSecondary)
                        .accessibilityIdentifier("vehicle-range")
                }
            }
            BatteryBar(
                level: summary.batteryFraction, limit: summary.chargeLimitFraction,
                tone: BatteryBar.tone(level: summary.batteryFraction, isCharging: false), height: 6
            )
        }
    }

    // MARK: - State

    @ViewBuilder private func warning(snapshot: TyreSnapshot) -> some View {
        Button(action: openTyres) { TyreDiagram(snapshot: snapshot, height: 200) }
            .buttonStyle(TapOnlyButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Tyres")
            .accessibilityValue(CompactTyreWidget.summary(snapshot, locale: locale))
            .accessibilityIdentifier("tyre-diagram")
            .padding(.bottom, 12)
        Hairline()
        VStack(alignment: .leading, spacing: 3) {
            Text("The car has flagged a soft tyre").textRole(.title).foregroundStyle(DS.textPrimary)
            Text([
                snapshot.readAt.map { locale.appFormat("Read %@.", RelativeTime.full(since: $0, locale: locale)) },
                locale.appString("Pressures fall as the tyres cool.")
            ].compactMap { $0 }.joined(separator: " "))
                .textRole(.caption)
                .foregroundStyle(DS.textSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 10)
        Hairline()
    }

    /// The way to the tyres, unless they already have the page above this, when
    /// it is only a line to read.
    @ViewBuilder private func stateRow(_ readings: VehicleReadings, omitsTyres: Bool) -> some View {
        let state = VehicleStateLine(
            readings: readings, tyres: omitsTyres ? nil : environment.tyreSnapshot, locale: locale
        )
        let age = readings.readWhileAwakeAt.map {
            locale.appFormat("Read when it was last awake, %@", RelativeTime.short(since: $0, locale: locale))
        }
        let label = Text(verbatim: line([state.text, state.climate, age]))
        if omitsTyres {
            stateLabel(state, age: age, opens: false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityIdentifier("vehicle-state")
        } else {
            Button(action: openTyres) { stateLabel(state, age: age, opens: true) }
                .buttonStyle(TapOnlyButtonStyle())
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(label)
                .accessibilityHint("Opens the tyre pressures")
                .accessibilityIdentifier("tyre-card")
        }
    }

    private func stateLabel(_ state: VehicleStateLine, age: String?, opens: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: state.symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(state.tone.text)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(state.text)
                    .textRole(.body)
                    .foregroundStyle(state.tone == .alert ? state.tone.text : DS.textPrimary)
                if let climate = state.climate {
                    Text(climate).textRole(.caption).foregroundStyle(DS.textSecondary)
                }
                if let age { Text(age).textRole(.micro).foregroundStyle(DS.textTertiary) }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if opens { DisclosureChevron() }
        }
        .padding(.vertical, 6)
        .frame(minHeight: 44)
    }

    // MARK: - What it did

    @ViewBuilder private var events: some View {
        if let summary = history.summary(limit: isWide ? nil : Self.phoneActivityLimit) {
            let items = summary.activities
            let expanded = items.first(where: { $0.id == expandedID }) ?? items.first
            let gradients = LatestActivity.stackGradients(for: items)
            GlassCard(padding: 12, spacing: 6) {
                Button { shell.page = .activity } label: {
                    HStack(spacing: 6) {
                        Text(locale.appString(summary.isToday ? "Today" : "Latest activity"))
                            .textRole(.title)
                        Image(systemName: "rectangle.stack").font(.caption)
                            .padding(5).background(DS.canvas, in: .capsule)
                        Spacer()
                        DisclosureChevron()
                    }
                    .foregroundStyle(DS.textSecondary)
                    .padding(.horizontal, 4)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .padding(.vertical, -6)
                .accessibilityIdentifier("show-timeline")
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, activity in
                        let isOpen = activity.id == expanded?.id
                        let overlaps = index < items.count - 1
                        Button {
                            if isOpen {
                                openActivity(activity)
                            } else {
                                Haptics.selection()
                                withAnimation(reduceMotion ? nil : DS.stateAnimation) { expandedID = activity.id }
                            }
                        } label: {
                            ActivityLine(
                                activity: activity,
                                showsTime: summary.isToday,
                                expanded: isOpen,
                                overlaps: overlaps,
                                stacked: index > 0,
                                gradient: gradients[index]
                            )
                        }
                        .buttonStyle(TapOnlyButtonStyle())
                        .accessibilityAddTraits(isOpen ? .isSelected : [])
                        .accessibilityIdentifier(activity == history.latest ? "latest-activity-card" : "activity-\(activity.id)")
                    }
                }
            }
            .onChange(of: items.first?.id) { expandedID = nil }
        }
    }
}

/// Locked, watched, tyres: in order, in one line. Whatever is not comes first
/// and changes the symbol.
struct VehicleStateLine: Equatable {
    let text: String
    let climate: String?
    let symbol: String
    let tone: Tone

    init(readings: VehicleReadings, tyres: TyreSnapshot?, locale: Locale = AppText.locale) {
        let lock = readings.chips.first { $0.id == "lock" }
        let tyreText: String? = switch tyres?.verdict {
        case .fine: locale.appString("Tyres normal")
        case .warning(let corners): NowConclusion(subject: .tyres(corners)).warning(locale: locale)
        // No opinion of the figures, since the car gave none.
        case .unstated: tyres?.pressureText.map { locale.appFormat("Tyres %@", $0) }
        case nil: nil
        }
        text = [lock?.text, readings.chips.first { $0.id == "sentry" }?.text, tyreText].compactMap { $0 }.joined(separator: " · ")
        climate = readings.chips.first { $0.id == "climate" }?.text
        if case .warning? = tyres?.verdict {
            (symbol, tone) = ("exclamationmark.triangle", .fast)
        } else if lock?.tone == .charge {
            // A tick is a claim about now. What was locked last night is a lock.
            (symbol, tone) = readings.readWhileAwakeAt == nil ? ("checkmark", .charge) : ("lock", .neutral)
        } else {
            (symbol, tone) = (lock?.symbol ?? "lock.slash", lock?.tone ?? .neutral)
        }
    }
}

/// What is wrong with the car, on a page that leads with something else.
struct NowNotices: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(ShellModel.self) private var shell
    @Environment(\.locale) private var locale

    var body: some View {
        let notices = environment.nowNotices
        if !notices.isEmpty {
            VStack(spacing: 8) { ForEach(notices, id: \.self) { row($0) } }
        }
    }

    @ViewBuilder private func row(_ subject: NowConclusion.Subject) -> some View {
        let text = NowConclusion(subject: subject).warning(locale: locale) ?? ""
        if case .tyres = subject {
            Button { shell.open(AppRoute.tyres) } label: { label(text, tone: .fast, opens: true) }
                .buttonStyle(TapOnlyButtonStyle())
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(text)
                .accessibilityHint("Opens the tyre pressures")
                .accessibilityIdentifier("now-notice-tyres")
        } else {
            label(text, tone: .alert, opens: false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(text)
                .accessibilityIdentifier("now-notice-car")
        }
    }

    private func label(_ text: String, tone: Tone, opens: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 15, weight: .semibold))
                .accessibilityHidden(true)
            Text(text)
                .textRole(.body)
                .fontWeight(.semibold)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if opens { DisclosureChevron() }
        }
        .foregroundStyle(tone.text)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 44)
        .background(tone.wash, in: .rect(cornerRadius: DS.insetRadius, style: .continuous))
    }
}

/// Why the server cannot be reached, and the way to ask again.
private struct ServerOfflineNote: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        layout {
            Text("What was synchronized is still here. It updates by itself once the server answers.")
                .textRole(.caption)
                .foregroundStyle(DS.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { environment.requestStatusRefresh() } label: {
                Label("Try again", systemImage: "arrow.clockwise")
                    .textRole(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(Tone.live.text)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(Tone.live.wash, in: .capsule)
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .fixedSize()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("offline-banner")
    }
}

extension AppEnvironment {
    var nowConclusion: NowConclusion {
        NowConclusion(status: status, lastAwake: lastLiveStatus, tyres: tyreSnapshot, isServerUnreachable: isOffline)
    }

    /// What to put under the headline of a charge or a drive. Nothing while the
    /// server is away: what was open then may be closed by now.
    var nowNotices: [NowConclusion.Subject] {
        isOffline ? [] : NowConclusion.notices(status: status, tyres: tyreSnapshot, isMoving: isLiveDriving)
    }

    /// When what is on screen was true. A car that is offline still has a server
    /// answering for it every few seconds, and that is not when it was read.
    var readingsDate: Date? {
        if isOffline { return statusFetchedAt }
        if status?.state?.lowercased() == "offline" { return status?.stateSince?.value ?? lastLiveStatusAt }
        return statusFetchedAt
    }

    /// "Home · stopped 14:32", "Last position · Home", or just the address.
    func placeText(history: NowHistory, coordinate: CoordinateDTO, locale: Locale) -> String {
        let stop = history.stop?.matching(coordinate)
        let place = placeAlias ?? stop?.name ?? livePlace.name ?? locale.appString("Vehicle location")
        if nowConclusion.isStale { return locale.appFormat("Last position · %@", place) }
        guard let stop else { return place }
        let time = stop.at.appFormatted(date: .omitted, time: .shortened)
        guard !Calendar.current.isDateInToday(stop.at) else { return locale.appFormat("%1$@ · stopped %2$@", place, time) }
        return locale.appFormat("%1$@ · stopped %2$@", place, "\(ActivityDay<DriveEntry>.title(stop.at, locale: locale)) \(time)")
    }
}

/// The big percentage a page leads with.
struct BatteryFigure: View {
    @Environment(\.locale) private var locale
    let summary: VehicleHeroSummary
    /// What the car last said rather than what it says now.
    var isStale = false
    var role = TextRole.hero

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(summary.batteryText).textRole(role).rollingNumber(summary.batteryText)
            if summary.batteryFraction != nil { Text(verbatim: "%").textRole(.metric).foregroundStyle(DS.textSecondary) }
        }
        .foregroundStyle(isStale ? DS.textSecondary : DS.textPrimary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery")
        .accessibilityValue(summary.batteryFraction == nil ? locale.appString("Unavailable") : "\(summary.batteryText)%")
        .accessibilityIdentifier("vehicle-battery")
    }
}

/// The car on a map from one edge of the page to the other, naming the place.
struct PlaceMap: View {
    let coordinate: CoordinateDTO
    let text: String
    var isStale = false
    var height: CGFloat = 184
    let action: () -> Void

    private var region: MKCoordinateRegion {
        PlaceMapScale.preview.region(center: coordinate.mapCoordinate)
    }

    var body: some View {
        Button(action: action) {
            Map(position: .constant(.region(region)), interactionModes: []) {
                Annotation("", coordinate: coordinate.mapCoordinate) { VehicleMarker(tone: isStale ? .neutral : .live) }
                    .annotationTitles(.hidden)
            }
            .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
            .allowsHitTesting(false)
            // Centres the car below the name, which was drawn across it.
            .safeAreaPadding(.top, 32)
            .frame(height: height)
            // The top corner: the bottom one is where the map credits its source.
            .overlay(alignment: .topLeading) {
                MapPill(text: text).padding(.leading, 12).padding(.trailing, 12).padding(.top, 10)
            }
            .clipped()
        }
        .buttonStyle(TapOnlyButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Vehicle location")
        .accessibilityValue(text)
        .accessibilityIdentifier("vehicle-location-strip")
    }
}

/// The car on a map.
struct VehicleMarker: View {
    var heading: Double?
    var tone = Tone.live

    var body: some View {
        ZStack {
            Circle().fill(tone.fill.opacity(0.25)).frame(width: 34, height: 34)
            Circle().fill(DS.surface).frame(width: 18, height: 18)
            if let heading {
                Image(systemName: "location.north.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(tone.fill)
                    .rotationEffect(.degrees(heading))
            } else {
                Circle().fill(tone.fill).frame(width: 12, height: 12)
            }
        }
    }
}
