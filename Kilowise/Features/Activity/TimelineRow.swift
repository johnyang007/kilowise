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
                .padding(.vertical, 5)
                .padding(.horizontal, 12)
                .multilineTextAlignment(.leading)
                .frame(minHeight: 70)
                .contentShape(.rect)
                .activitySurface(tone: tone, selected: selected)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            .buttonStyle(TapOnlyButtonStyle())
            .accessibilityIdentifier(event.rowID)
            if let minutes = row.parkedMinutes, minutes > 0 {
                HStack(spacing: 8) {
                    Image(systemName: "parkingsign.circle")
                    Text(locale.appFormat("Parked for %@", ValueFormatting.duration(minutes: minutes)))
                }
                .textRole(.micro).foregroundStyle(DS.textSecondary)
                .padding(.top, 6)
            }
        }
        .padding(.bottom, 8)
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

/// All phone entry points present the same draggable detail. Wide timelines keep
/// their existing side-by-side detail, including its own share button.
struct ActivitySheet: View {
    let event: LatestActivity
    @State var detent: PresentationDetent
    var windowHeight: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var detents: Set<PresentationDetent> {
        size.isAccessibilitySize ? [.large] : [.medium, .large]
    }

    private var effectiveDetent: PresentationDetent {
        guard !size.isAccessibilitySize,
              horizontalSizeClass == .compact,
              verticalSizeClass != .compact,
              detent == .medium else {
            return .large
        }
        return .medium
    }

    var body: some View {
        NavigationStack {
            Group {
                switch event {
                case .drive(let drive):
                    DriveDetailView(
                        driveID: drive.id,
                        sheetDetent: effectiveDetent,
                        sheetWindowHeight: windowHeight
                    )
                case .charge(let charge):
                    ChargeDetailView(chargeID: charge.id)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { DismissButton(title: "Close") }
            }
        }
        .presentationDetents(detents, selection: $detent)
        .presentationContentInteraction(.resizes)
        .presentationCornerRadius(36)
        .presentationDragIndicator(.visible)
        .onChange(of: size.isAccessibilitySize, initial: true) { _, isAccessibility in
            if isAccessibility, detent != .large { detent = .large }
        }
    }
}

/// The arc represents the session's change in state of charge. Never infer a missing endpoint.
struct SessionArc: View {
    let start: Int?
    let end: Int?
    let tone: Tone

    var body: some View {
        if let start, let end, (0...100).contains(start), (0...100).contains(end) {
            VStack(spacing: 6) {
                GeometryReader { proxy in
                    let width = proxy.size.width
                    let height = proxy.size.height
                    Path { path in
                        path.move(to: CGPoint(x: 5, y: height))
                        path.addQuadCurve(to: CGPoint(x: width - 5, y: height),
                                          control: CGPoint(x: width / 2, y: -height + 4))
                    }
                    .stroke(tone.fill, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    HStack {
                        Circle().fill(tone.fill).frame(width: 10, height: 10)
                        Spacer()
                        Circle().fill(DS.surface).stroke(tone.fill, lineWidth: 2).frame(width: 10, height: 10)
                    }
                    .offset(y: height - 5)
                }
                .frame(height: 40)
                HStack {
                    Text("\(start)%")
                    Spacer()
                    Label("Battery", systemImage: "battery.75percent").foregroundStyle(DS.textSecondary)
                    Spacer()
                    Text("\(end)%").foregroundStyle(tone.text)
                }
                .textRole(.body)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Battery")
            .accessibilityValue("\(start)% → \(end)%")
        }
    }
}
