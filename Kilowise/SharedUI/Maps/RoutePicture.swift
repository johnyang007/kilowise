import Foundation
import MapKit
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
        guard !Task.isCancelled else { return nil }
        if let base = box.snapshot.image.cgImage, isWhiteFootprintBase(base) { return nil }
        return picture(of: box.snapshot, size: size) { context in
            let line = UIColor(Tone.live.fill).resolvedColor(with: traits)
            // Each journey on its own, so a road driven often comes out brighter.
            let paths = lines.map { UIBezierPath($0, on: box.snapshot) }
            for (width, opacity) in [(5.0, 0.16), (1.6, 0.6)] where width < 5 || paths.count <= 400 {
                line.withAlphaComponent(opacity).setStroke()
                for path in paths {
                    path.lineWidth = width
                    path.stroke()
                }
            }
            for dot in dots { marker(at: box.snapshot.point(for: dot), radius: 3, color: line, in: context.cgContext) }
        }
    }

    /// Check before drawing the coloured route, otherwise a blank map can
    /// look like a successful render and stay in the preview cache.
    nonisolated static func isWhiteFootprintBase(_ image: CGImage) -> Bool {
        let width = 48, height = 32
        var pixels = [UInt8](repeating: 255, count: width * height)
        return pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            // Ignore the outer bands where attribution may be the only ink.
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: -8, width: width, height: height + 16))
            return buffer.allSatisfy { $0 >= 253 }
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

    /// Coordinates cancellation, timeout, and completion of one `MKMapSnapshotter`
    /// so the continuation is resumed at most once and the snapshotter is
    /// cancelled whenever the caller leaves or times out.
    private final class SnapshotGate: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<SnapshotBox?, Never>?
        private var result: SnapshotBox??
        private var snapshotter: MKMapSnapshotter?

        init(_ snapshotter: MKMapSnapshotter) {
            self.snapshotter = snapshotter
        }

        /// Returns the snapshotter to start, or `nil` if cancellation already
        /// resolved the gate before the snapshotter was started.
        func attach(_ continuation: CheckedContinuation<SnapshotBox?, Never>) -> MKMapSnapshotter? {
            let outcome: (immediate: SnapshotBox??, snapshotter: MKMapSnapshotter?) = lock.withLock {
                if let resolved = result { return (resolved, nil) }
                self.continuation = continuation
                return (nil, snapshotter)
            }
            if let resolved = outcome.immediate {
                continuation.resume(returning: resolved)
                return nil
            }
            return outcome.snapshotter
        }

        func finish(_ box: SnapshotBox?, cancelSnapshotter: Bool = false) {
            let outcome: (continuation: CheckedContinuation<SnapshotBox?, Never>?, snapshotter: MKMapSnapshotter?) = lock.withLock {
                guard result == nil else { return (nil, nil) }
                result = .some(box)
                let cont = continuation
                continuation = nil
                let snap = cancelSnapshotter ? snapshotter : nil
                snapshotter = nil
                return (cont, snap)
            }
            outcome.snapshotter?.cancel()
            outcome.continuation?.resume(returning: box)
        }
    }

    private nonisolated static func snapshot(_ options: MKMapSnapshotter.Options, timeout: TimeInterval) async -> SnapshotBox? {
        guard !Task.isCancelled else { return nil }
        let gate = SnapshotGate(MKMapSnapshotter(options: options))
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard let snapshotter = gate.attach(continuation) else { return }
                snapshotter.start(with: .global(qos: .userInitiated)) { snapshot, _ in
                    gate.finish(snapshot.map(SnapshotBox.init))
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                    gate.finish(nil, cancelSnapshotter: true)
                }
            }
        } onCancel: {
            gate.finish(nil, cancelSnapshotter: true)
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

/// The parked car and nearby charging sites share the same street-level framing.
enum PlaceMapScale: Double {
    case preview = 300
    case fullScreen = 700

    func region(center: CLLocationCoordinate2D) -> MKCoordinateRegion {
        MKCoordinateRegion(center: center, latitudinalMeters: rawValue, longitudinalMeters: rawValue)
    }

    func region(fitting coordinates: [CLLocationCoordinate2D]) -> MKCoordinateRegion {
        let bounds = RoutePicture.region(for: coordinates, minimumSpan: 0)
        var result = region(center: bounds.center)
        result.span.latitudeDelta = max(result.span.latitudeDelta, bounds.span.latitudeDelta)
        result.span.longitudeDelta = max(result.span.longitudeDelta, bounds.span.longitudeDelta)
        return result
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

/// Bounds concurrent map snapshot renders, prioritises the most recently
/// requested visible rows (LIFO) ahead of background prewarming (FIFO),
/// deduplicates requests for the same key, and optionally lets already-started
/// persistable renders finish so scrolling past a row does not discard work.
actor RouteSnapshotCoordinator {
    static let shared = RouteSnapshotCoordinator()

    enum Priority: Sendable {
        case foreground
        case background
    }

    typealias Renderer = @Sendable () async -> UIImage?
    typealias CompletionHandler = @Sendable (UIImage) -> Void

    private struct Job {
        let id = UUID()
        let key: String
        var priority: Priority
        var keepInFlightOnCancel: Bool
        let render: Renderer
        var onComplete: CompletionHandler?
        var waiters: [UUID: CheckedContinuation<UIImage?, Never>] = [:]
        var task: Task<Void, Never>?
    }

    private let maxConcurrent: Int
    private let maxBackgroundConcurrent: Int
    private var jobs: [String: Job] = [:]
    private var foregroundWaiting: [String] = []
    private var backgroundWaiting: [String] = []
    private var activeJobs: [UUID: Priority] = [:]

    init(maxConcurrent: Int = 5, maxBackgroundConcurrent: Int = 2) {
        let limit = max(1, maxConcurrent)
        self.maxConcurrent = limit
        self.maxBackgroundConcurrent = min(limit, max(1, maxBackgroundConcurrent))
    }

    func render(
        key: String,
        priority: Priority = .foreground,
        keepInFlightOnCancel: Bool = false,
        onComplete: CompletionHandler? = nil,
        work: @escaping Renderer
    ) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        let waiterID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                enqueue(
                    key: key,
                    waiterID: waiterID,
                    priority: priority,
                    keepInFlightOnCancel: keepInFlightOnCancel,
                    onComplete: onComplete,
                    continuation: continuation,
                    work: work
                )
            }
        } onCancel: {
            Task { await self.cancelWaiter(key: key, waiterID: waiterID) }
        }
    }

    /// Cancels queued and in-flight jobs matching `prefix` (or all jobs when
    /// `prefix` is nil), suppressing `onComplete` so purged servers never write
    /// stale thumbnails back to disk.
    func cancelAll(matchingPrefix prefix: String? = nil) {
        let keysToCancel = jobs.keys.filter { key in
            guard let prefix else { return true }
            return key.hasPrefix(prefix)
        }
        for key in keysToCancel {
            guard let job = jobs.removeValue(forKey: key) else { continue }
            removeFromWaiting(key)
            for continuation in job.waiters.values {
                continuation.resume(returning: nil)
            }
            job.task?.cancel()
        }
    }

    /// Stops queued and in-flight background prewarm jobs when the app enters
    /// the background so Metal/MapKit snapshots do not run while suspended.
    func cancelBackgroundJobs() {
        let keysToCancel = jobs.compactMap { key, job -> String? in
            job.priority == .background ? key : nil
        }
        for key in keysToCancel {
            guard let job = jobs.removeValue(forKey: key) else { continue }
            removeFromWaiting(key)
            for continuation in job.waiters.values {
                continuation.resume(returning: nil)
            }
            job.task?.cancel()
        }
    }

    private func enqueue(
        key: String,
        waiterID: UUID,
        priority: Priority,
        keepInFlightOnCancel: Bool,
        onComplete: CompletionHandler?,
        continuation: CheckedContinuation<UIImage?, Never>,
        work: @escaping Renderer
    ) {
        guard !Task.isCancelled else {
            continuation.resume(returning: nil)
            return
        }
        if var existing = jobs[key] {
            existing.waiters[waiterID] = continuation
            existing.keepInFlightOnCancel = existing.keepInFlightOnCancel || keepInFlightOnCancel
            if existing.onComplete == nil, let onComplete {
                existing.onComplete = onComplete
            }
            if priority == .foreground {
                let wasBackground = existing.priority == .background
                existing.priority = .foreground
                if existing.task != nil {
                    activeJobs[existing.id] = .foreground
                } else {
                    if wasBackground {
                        removeFromWaiting(key)
                        foregroundWaiting.append(key)
                    } else if let index = foregroundWaiting.firstIndex(of: key) {
                        foregroundWaiting.remove(at: index)
                        foregroundWaiting.append(key)
                    }
                }
            }
            jobs[key] = existing
            if existing.task == nil, priority == .foreground {
                pump()
            }
            return
        }

        var job = Job(
            key: key,
            priority: priority,
            keepInFlightOnCancel: keepInFlightOnCancel,
            render: work,
            onComplete: onComplete
        )
        job.waiters[waiterID] = continuation
        jobs[key] = job
        switch priority {
        case .foreground:
            foregroundWaiting.append(key)
        case .background:
            backgroundWaiting.append(key)
        }
        pump()
    }

    private func pump() {
        while activeJobs.count < maxConcurrent {
            let nextKey: String?
            if let fgKey = foregroundWaiting.popLast() {
                nextKey = fgKey
            } else if activeJobs.count < maxBackgroundConcurrent, !backgroundWaiting.isEmpty {
                nextKey = backgroundWaiting.removeFirst()
            } else {
                nextKey = nil
            }
            guard let key = nextKey else { break }
            guard var job = jobs[key], job.task == nil else { continue }
            let jobID = job.id
            let render = job.render
            let taskPriority: TaskPriority = job.priority == .foreground ? .userInitiated : .utility
            activeJobs[jobID] = job.priority
            job.task = Task.detached(priority: taskPriority) { [weak self] in
                let image = await render()
                await self?.finish(key: key, jobID: jobID, image: image)
            }
            jobs[key] = job
        }
    }

    private func finish(key: String, jobID: UUID, image: UIImage?) {
        activeJobs.removeValue(forKey: jobID)
        if let existing = jobs[key], existing.id == jobID {
            jobs.removeValue(forKey: key)
            if let image, let onComplete = existing.onComplete {
                onComplete(image)
            }
            for continuation in existing.waiters.values {
                continuation.resume(returning: image)
            }
        }
        pump()
    }

    private func cancelWaiter(key: String, waiterID: UUID) {
        guard var job = jobs[key],
              let continuation = job.waiters.removeValue(forKey: waiterID) else { return }
        continuation.resume(returning: nil)
        if job.waiters.isEmpty {
            if let task = job.task {
                if job.keepInFlightOnCancel {
                    jobs[key] = job
                } else {
                    jobs.removeValue(forKey: key)
                    task.cancel()
                }
            } else {
                jobs.removeValue(forKey: key)
                removeFromWaiting(key)
            }
        } else {
            jobs[key] = job
        }
    }

    private func removeFromWaiting(_ key: String) {
        if let index = foregroundWaiting.firstIndex(of: key) {
            foregroundWaiting.remove(at: index)
        }
        if let index = backgroundWaiting.firstIndex(of: key) {
            backgroundWaiting.remove(at: index)
        }
    }
}
