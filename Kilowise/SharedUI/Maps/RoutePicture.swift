import MapKit
import os
import SwiftUI

/// A route drawn over a map, as a bitmap.
///
/// For the lists, where a live map per row would stall a scroll, and for the
/// share card, where `ImageRenderer` cannot draw a `Map` at all.
enum RoutePicture {
    /// Nil when the map did not arrive in time. `MKMapSnapshotter` has no timeout
    /// of its own and waits for as long as the network takes.
    nonisolated static func image(
        route: [CoordinateDTO], size: CGSize, isDark: Bool, timeout: TimeInterval = 8
    ) async -> UIImage? {
        let points = route.map(\.mapCoordinate)
        guard points.count > 1 else { return nil }
        let traits = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
        guard let box = await map(of: points, size: size, traits: traits, timeout: timeout) else { return nil }
        return draw(points, on: box.snapshot, size: size, traits: traits)
    }

    /// Everywhere the car has been, for the card that opens the footprint map.
    nonisolated static func footprint(
        segments: [[CoordinateDTO]], places: [CoordinateDTO], size: CGSize, isDark: Bool, timeout: TimeInterval = 8
    ) async -> UIImage? {
        let lines = segments.map { $0.map(\.mapCoordinate) }
        let dots = places.map(\.mapCoordinate)
        guard !(lines.isEmpty && dots.isEmpty) else { return nil }
        let traits = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
        guard let box = await map(of: lines.flatMap { $0 } + dots, size: size, traits: traits, timeout: timeout) else {
            return nil
        }
        return picture(of: box.snapshot, size: size) { context in
            let line = UIColor(Tone.live.fill).resolvedColor(with: traits)
            // Each journey on its own, so a road driven often comes out brighter.
            for (width, opacity) in [(5.0, 0.16), (1.6, 0.6)] {
                line.withAlphaComponent(opacity).setStroke()
                for coordinates in lines {
                    let path = UIBezierPath(coordinates, on: box.snapshot)
                    path.lineWidth = width
                    path.stroke()
                }
            }
            for dot in dots { marker(at: box.snapshot.point(for: dot), radius: 3, color: line, in: context.cgContext) }
        }
    }

    private nonisolated static func map(
        of points: [CLLocationCoordinate2D], size: CGSize, traits: UITraitCollection, timeout: TimeInterval
    ) async -> SnapshotBox? {
        let options = MKMapSnapshotter.Options()
        options.region = region(for: points)
        options.size = size
        let configuration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        configuration.pointOfInterestFilter = .excludingAll
        options.preferredConfiguration = configuration
        options.traitCollection = traits
        return await snapshot(options, timeout: timeout)
    }

    private nonisolated static func picture(
        of snapshot: MKMapSnapshotter.Snapshot, size: CGSize, drawing: (UIGraphicsImageRendererContext) -> Void
    ) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = snapshot.image.scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            snapshot.image.draw(at: .zero)
            drawing(context)
        }
    }

    /// `Snapshot` is not `Sendable`, but exactly one task reads this one, after
    /// the callback that made it has returned.
    private struct SnapshotBox: @unchecked Sendable {
        let snapshot: MKMapSnapshotter.Snapshot
    }

    private nonisolated static func snapshot(_ options: MKMapSnapshotter.Options, timeout: TimeInterval) async -> SnapshotBox? {
        let snapshotter = MKMapSnapshotter(options: options)
        return await withCheckedContinuation { continuation in
            let hasResumed = OSAllocatedUnfairLock(initialState: false)
            @Sendable func finish(_ box: SnapshotBox?) {
                let isFirst = hasResumed.withLock { resumed in
                    defer { resumed = true }
                    return !resumed
                }
                if isFirst { continuation.resume(returning: box) }
            }
            snapshotter.start(with: .global(qos: .userInitiated)) { snapshot, _ in
                finish(snapshot.map(SnapshotBox.init))
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { finish(nil) }
        }
    }

    private nonisolated static func draw(
        _ route: [CLLocationCoordinate2D], on snapshot: MKMapSnapshotter.Snapshot, size: CGSize, traits: UITraitCollection
    ) -> UIImage {
        picture(of: snapshot, size: size) { context in
            let path = UIBezierPath(route, on: snapshot)

            // The line thins with the picture: the same stroke on a 74-point
            // thumbnail would bury the road it follows.
            let weight = min(max(size.height / 46, 1.8), 3.5)
            let line = UIColor(Tone.live.fill).resolvedColor(with: traits)
            UIColor.black.withAlphaComponent(traits.userInterfaceStyle == .dark ? 0.45 : 0.18).setStroke()
            path.lineWidth = weight + 2.5
            path.stroke()
            line.setStroke()
            path.lineWidth = weight
            path.stroke()

            let radius = min(max(size.height / 26, 2.6), 5.5)
            if let first = route.first {
                let start = UIColor(Tone.charge.fill).resolvedColor(with: traits)
                marker(at: snapshot.point(for: first), radius: radius, color: start, in: context.cgContext)
            }
            if let last = route.last {
                marker(at: snapshot.point(for: last), radius: radius, color: line, in: context.cgContext)
            }
        }
    }

    private nonisolated static func marker(at point: CGPoint, radius: CGFloat, color: UIColor, in context: CGContext) {
        let rect = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
        context.setFillColor(color.cgColor)
        context.fillEllipse(in: rect)
        context.setStrokeColor(UIColor.white.cgColor)
        context.setLineWidth(radius * 0.36)
        context.strokeEllipse(in: rect)
    }

    /// Holds every point with a margin, and never closer in than a few streets: a
    /// drive round one car park spans almost nothing.
    nonisolated static func region(for coordinates: [CLLocationCoordinate2D], minimumSpan: Double = 0.012) -> MKCoordinateRegion {
        let latitudes = coordinates.map(\.latitude), longitudes = coordinates.map(\.longitude)
        let south = latitudes.min() ?? 0, north = latitudes.max() ?? 0
        let west = longitudes.min() ?? 0, east = longitudes.max() ?? 0
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (south + north) / 2, longitude: (west + east) / 2),
            span: MKCoordinateSpan(
                latitudeDelta: min(max((north - south) * 1.5, minimumSpan), 170),
                longitudeDelta: min(max((east - west) * 1.5, minimumSpan), 350)
            )
        )
    }
}

private extension UIBezierPath {
    convenience init(_ coordinates: [CLLocationCoordinate2D], on snapshot: MKMapSnapshotter.Snapshot) {
        self.init()
        for (index, coordinate) in coordinates.enumerated() {
            let point = snapshot.point(for: coordinate)
            index == 0 ? move(to: point) : addLine(to: point)
        }
        lineJoinStyle = .round
        lineCapStyle = .round
    }
}

/// The route alone, with no map under it: what a share card draws when the map
/// could not be fetched.
struct RouteTrace: Shape {
    let route: [CoordinateDTO]

    /// Points in `rect`, keeping the route's own proportions. A degree of
    /// longitude is shorter than one of latitude away from the equator.
    static func points(_ route: [CoordinateDTO], in rect: CGRect) -> [CGPoint] {
        guard route.count > 1,
              let south = route.map(\.latitude).min(), let north = route.map(\.latitude).max(),
              let west = route.map(\.longitude).min(), let east = route.map(\.longitude).max() else { return [] }
        let squeeze = max(cos((south + north) / 2 * .pi / 180), 0.01)
        let width = (east - west) * squeeze, height = north - south
        let scale = min(
            width > 0 ? rect.width / width : .infinity,
            height > 0 ? rect.height / height : .infinity
        )
        guard scale.isFinite else { return [] }
        return route.map {
            CGPoint(
                x: rect.midX + (($0.longitude - west) * squeeze - width / 2) * scale,
                y: rect.midY - (($0.latitude - south) - height / 2) * scale
            )
        }
    }

    func path(in rect: CGRect) -> Path {
        Path { $0.addLines(Self.points(route, in: rect)) }
    }
}
