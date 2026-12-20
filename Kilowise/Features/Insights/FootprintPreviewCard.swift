import SwiftUI

/// Where the car went in the chosen period, as a picture that opens the map.
struct FootprintPreviewCard: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    let snapshot: InsightsSnapshot
    let footprint: Footprint?
    let height: CGFloat
    let retry: () -> Void
    let open: () -> Void
    @State private var picture: Picture?
    @State private var size = CGSize.zero

    private final class Picture {
        let image: UIImage
        let key: FootprintPictureKey

        init(image: UIImage, key: FootprintPictureKey) {
            self.image = image
            self.key = key
        }
    }

    private static let cache: NSCache<NSString, Picture> = {
        let cache = NSCache<NSString, Picture>()
        cache.countLimit = 12
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()

    private var drawing: FootprintDrawing? { FootprintDrawing(footprint, snapshot: snapshot) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous)
        let request = FootprintPreviewRequest(
            key: pictureKey, isActive: scenePhase == .active, revision: environment.historyRevision
        )
        Button(action: open) {
            FootprintPreviewSurface(
                image: picture.flatMap { $0.key.drawing.canStandIn(for: drawing) ? $0.image : nil },
                segments: drawing?.segments ?? [],
                height: height
            )
            .onGeometryChange(for: CGSize.self, of: \.size) { size = $0 }
            .overlay(alignment: .topTrailing) {
                FloatingControlLabel(symbol: "arrow.up.left.and.arrow.down.right").padding(12)
            }
            .overlay(alignment: .topLeading) { if footprint == nil { ProgressView().padding(20) } }
            .overlay(alignment: .bottomLeading) {
                // Clear of the map's attribution, which has to stay readable.
                badge.padding(.leading, 12).padding(.bottom, 30)
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(DS.hairline, lineWidth: 1) }
            .contentShape(shape)
        }
        .buttonStyle(TapOnlyButtonStyle())
        .accessibilityLabel("Footprint")
        .accessibilityValue([summary, note].compactMap { $0 }.joined(separator: ". "))
        .accessibilityHint("Opens the map full screen")
        .accessibilityIdentifier("footprint-card")
        .task(id: request) {
            if let request { await draw(request) }
        }
        if case .failed = footprint {
            Button("Try again", action: retry).buttonStyle(.bordered).accessibilityIdentifier("footprint-retry")
        }
    }

    private var pictureKey: FootprintPictureKey? {
        drawing.map { FootprintPictureKey(size: size, isDark: colorScheme == .dark, drawing: $0) }
    }

    private func draw(_ request: FootprintPreviewRequest) async {
        let key = request.key
        guard !Task.isCancelled, picture?.key != key else { return }
        let id = String(key.hashValue) as NSString
        if let hit = Self.cache.object(forKey: id), hit.key == key {
            picture = hit
            return
        }
        let image = await request.render {
            await RoutePicture.footprint(
                segments: key.drawing.segments, places: key.drawing.places, size: key.size, isDark: key.isDark
            )
        }
        guard !Task.isCancelled else { return }
        guard let image else {
            // A resize or appearance change can still use the same route.
            if picture?.key.drawing != key.drawing { picture = nil }
            return
        }
        let rendered = Picture(image: image, key: key)
        let bytes = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        Self.cache.setObject(rendered, forKey: id, cost: bytes)
        picture = rendered
    }

    private var summary: String {
        FootprintText.summary(snapshot, units: environment.statusUnits, locale: locale)
    }

    private var note: String? { FootprintText.note(footprint, locale: locale) }

    private var badge: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Footprint").textRole(.micro).foregroundStyle(DS.textSecondary)
            if let added = snapshot.comparison?.newPlaces, !added.isEmpty {
                Text(locale.appFormat("New places: %@", added.count.formatted())).textRole(.caption).foregroundStyle(Tone.live.text)
            }
            Text(summary).textRole(.title).foregroundStyle(DS.textPrimary)
            if let note {
                Label(note, systemImage: "icloud.slash").textRole(.micro).foregroundStyle(Tone.fast.text)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: .rect(cornerRadius: DS.insetRadius, style: .continuous))
    }
}

/// The map picture (or fallback trace), sized strictly by the card container.
///
/// Drawing the `scaledToFill` bitmap in an `overlay` keeps a wide landscape
/// snapshot from widening the card — and the scroll column around it — after
/// rotating back to portrait, so `onGeometryChange` sees the portrait width and
/// redraws the snapshot.
struct FootprintPreviewSurface: View {
    let image: UIImage?
    let segments: [[CoordinateDTO]]
    let height: CGFloat

    var body: some View {
        DS.elevated
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                } else {
                    FootprintTrace(segments: segments)
                }
            }
            .clipped()
    }
}

struct FootprintPictureKey: Hashable {
    let size: CGSize
    let isDark: Bool
    let drawing: FootprintDrawing
}

/// Resume an interrupted snapshot on activation and retry a missing one on
/// refresh. Neither event changes the identity of a successfully drawn image.
struct FootprintPreviewRequest: Equatable {
    let key: FootprintPictureKey
    let revision: Int

    init?(key: FootprintPictureKey?, isActive: Bool, revision: Int) {
        guard isActive, let key, key.size.width > 1, key.size.height > 1, !key.drawing.isEmpty else { return nil }
        self.key = key
        self.revision = revision
    }

    @MainActor
    func render(retryDelay: Duration = .seconds(1), using snapshot: () async -> UIImage?) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        if let image = await snapshot() { return image }
        do { try await Task.sleep(for: retryDelay) } catch { return nil }
        guard !Task.isCancelled else { return nil }
        return await snapshot()
    }
}

/// What the picture on the card is a picture of.
///
/// Kept with the image, because drawing one takes seconds and can fail: without
/// it, the path for all time stayed up under the heading of the last 30 days.
struct FootprintDrawing: Hashable, Sendable {
    let period: InsightsPeriod
    let segments: [[CoordinateDTO]]
    let places: [CoordinateDTO]
    var isEmpty: Bool { segments.isEmpty && places.isEmpty }

    /// Nil while the path is still being fetched. Having none to show, offline or
    /// after a failure, is an answer, and the places are drawn without it.
    init?(_ footprint: Footprint?, snapshot: InsightsSnapshot) {
        guard let footprint else { return nil }
        period = snapshot.period
        if case .ready(let segments) = footprint { self.segments = segments } else { segments = [] }
        places = snapshot.places.prefix(40).map { CoordinateDTO(latitude: $0.latitude, longitude: $0.longitude) }
    }

    /// Whether this may stay up while the next one is drawn: a drive having
    /// arrived since is fine, another period is not, nor is a path that is gone.
    func canStandIn(for next: FootprintDrawing?) -> Bool {
        guard let next, !next.isEmpty else { return false }
        return next.period == period && (segments.isEmpty || !next.segments.isEmpty)
    }
}

enum FootprintText {
    /// "17 places · 1,248 km"
    static func summary(_ snapshot: InsightsSnapshot, units: UnitsDTO?, locale: Locale) -> String {
        let count = snapshot.places.count
        let places = count == 1 ? locale.appString("1 place") : locale.appFormat("%@ places", count.formatted())
        return "\(places) · \(ValueFormatting.distance(snapshot.drives.distance, units: units, digits: 0))"
    }

    /// Why the path is missing. The places are worked out on the device and stay.
    static func note(_ footprint: Footprint?, locale: Locale) -> String? {
        switch footprint {
        case .offline: locale.appString("Offline, only the past-year footprint is available")
        case .failed(let message): message
        case .ready, nil: nil
        }
    }

    /// The panel over the map, for VoiceOver, which reads the whole of it as one.
    static func spoken(_ snapshot: InsightsSnapshot, footprint: Footprint?, units: UnitsDTO?, locale: Locale) -> String {
        [summary(snapshot, units: units, locale: locale), locale.appString(snapshot.period.title), note(footprint, locale: locale)]
            .compactMap { $0 }
            .joined(separator: ", ")
    }

    static func visits(_ count: Int, locale: Locale) -> String {
        count == 1 ? locale.appString("1 visit") : locale.appFormat("%@ visits", count.formatted())
    }
}
