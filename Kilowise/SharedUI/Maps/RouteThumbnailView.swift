import SwiftData
import SwiftUI
import UIKit

/// In-memory cache of rendered route images.
///
/// A scrolling history list used to host one live `Map` per row, and a dozen
/// simultaneous `MKMapView` instances is enough to stall scrolling on any
/// device. Each route is instead rasterised once by `MKMapSnapshotter` and the
/// resulting bitmap is reused, so a row costs one `Image` to draw.
@MainActor
final class RouteSnapshotCache {
    static let shared = RouteSnapshotCache()

    private let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 120
        return cache
    }()

    private init() {}

    func image(forKey key: String) -> UIImage? { cache.object(forKey: key as NSString) }
    func store(_ image: UIImage, forKey key: String) { cache.setObject(image, forKey: key as NSString) }
}

/// A drive's route as a small picture, which loads itself.
///
/// The result is cached by drive, so a row scrolled away and back does no work.
/// The decode and the reduction happen away from the main actor, and a payload
/// already on disk is read as bytes rather than through the repository, which
/// would decode it here and then re-encode it to store what it just read.
struct RouteThumbnailView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.modelContext) private var context
    let cacheKey: String
    let driveID: Int
    var height: CGFloat = 58

    @State private var route: [CoordinateDTO] = []

    init(cacheKey: String, driveID: Int, height: CGFloat = 58) {
        self.cacheKey = cacheKey
        self.driveID = driveID
        self.height = height
    }

    var body: some View {
        RouteSnapshotView(route: route, key: cacheKey, height: height)
            .accessibilityIdentifier("drive-route-preview-\(driveID)")
            .task(id: cacheKey) { await load() }
    }

    private func load() async {
        if let cached = HistoryPreviews.shared.route(for: cacheKey) {
            route = cached
            return
        }
        guard let profile = environment.selectedProfile, let vehicle = environment.selectedVehicle else { return }
        let simplified: [CoordinateDTO]
        if let payload = DriveRepository(context: context).cachedDetailPayload(
            serverID: profile.id, carID: vehicle.id, driveID: driveID
        ) {
            simplified = await HistoryPreviews.route(from: payload)
        } else {
            // Kept as well as drawn: the row has paid for the download already,
            // and opening the drive would otherwise pay for it again.
            guard !environment.isDemoMode, let client = try? environment.client(for: profile),
                  let detail = try? await DriveRepository(context: context).fetchAndKeep(
                      client: client, serverID: profile.id, carID: vehicle.id, driveID: driveID
                  ) else { return }
            simplified = await HistoryPreviews.route(from: detail.drive.driveDetails.map(\.coordinate))
        }
        guard !Task.isCancelled else { return }
        HistoryPreviews.shared.store(route: simplified, for: cacheKey)
        route = simplified
    }
}

/// Static map preview of a drive route.
struct RouteSnapshotView: View {
    let route: [CoordinateDTO]
    /// Names the drawing in the cache. Must be unique across cars and servers.
    let key: String
    var height: CGFloat = 150

    @Environment(\.colorScheme) private var colorScheme
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { proxy in
            let size = CGSize(width: max(proxy.size.width, 1), height: max(proxy.size.height, 1))
            ZStack {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFillFrame()
                } else {
                    DS.elevated
                    Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                        .font(.footnote)
                        .foregroundStyle(DS.textTertiary)
                }
            }
            .frame(width: size.width, height: size.height)
            .task(id: cacheKey(for: size)) { await render(size: size) }
        }
        .frame(height: height)
        .clipShape(.rect(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(route.count > 1 ? "Drive route preview" : "Route preview unavailable")
    }

    private func cacheKey(for size: CGSize) -> String {
        // Colour scheme is part of the key: the snapshot bakes in map styling.
        "\(key):\(route.count):\(Int(size.width))x\(Int(size.height)):\(colorScheme == .dark ? "d" : "l")"
    }

    private func render(size: CGSize) async {
        guard route.count > 1 else {
            image = nil
            return
        }
        let key = cacheKey(for: size)
        if let cached = RouteSnapshotCache.shared.image(forKey: key) {
            image = cached
            return
        }

        // The placeholder stays when there is no map. A route that cannot be
        // pictured is still listed.
        guard let rendered = await RoutePicture.image(route: route, size: size, isDark: colorScheme == .dark),
              !Task.isCancelled else { return }
        RouteSnapshotCache.shared.store(rendered, forKey: key)
        image = rendered
    }
}

private extension Image {
    /// `scaledToFill` without letting the image dictate the layout size.
    func scaledToFillFrame() -> some View {
        aspectRatio(contentMode: .fill)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
    }
}
