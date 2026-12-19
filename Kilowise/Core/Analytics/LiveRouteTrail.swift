import Foundation

/// The route drawn on the live map, held still between readings.
///
/// The route used to be rebuilt from the buffer on every render: the samples were
/// thinned by taking every *n*th of them, where *n* grew with the buffer. One
/// extra reading could change *n* from 2 to 3, which replaces every point on the
/// map with a different one — the whole line jumps, and at two or three readings
/// a second that reads as a flashing route rather than a moving car.
///
/// So the route is stored rather than derived, and thinned by distance instead of
/// by index. A point that has been drawn stays drawn in the same place, new
/// positions are appended to the end, and `revision` changes only when the line
/// actually differs — which is what lets the map skip rebuilding an overlay that
/// has not moved.
struct LiveRouteTrail: Equatable, Sendable {
    /// How far apart two points must be to both be worth drawing, in degrees.
    /// Roughly ten metres, which is under a pixel on a map framing a whole drive.
    static let minimumSeparation = 0.0001
    /// The most points the line is ever drawn with.
    static let maximumPoints = 1_500

    private(set) var coordinates: [CoordinateDTO] = []
    /// Bumped only when `coordinates` changed. A map can key its overlay on this
    /// and rebuild nothing while the car sits at a light.
    private(set) var revision = 0
    private var currentSeparation = minimumSeparation
    private var hasTrailingTip = false

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.coordinates == rhs.coordinates && lhs.revision == rhs.revision
    }

    var isEmpty: Bool { coordinates.isEmpty }

    /// Rebuilds the route from the fetched path and the streamed positions,
    /// leaving it untouched when the result is the same line as before.
    mutating func update(seed: [CoordinateDTO], live: [CoordinateDTO]) {
        let reduced = Self.decimatedWithMetadata(LiveRoutePath.joined(seed: seed, live: live))
        guard reduced.coordinates != coordinates else { return }
        coordinates = reduced.coordinates
        currentSeparation = reduced.separation
        hasTrailingTip = reduced.hasTrailingTip
        revision &+= 1
    }

    /// Extends the drawn route with a single streamed coordinate in O(1)
    /// amortised time, keeping already-drawn anchors fixed and only coarsening
    /// when the point count exceeds `budget`.
    mutating func appendLive(_ point: CoordinateDTO, budget: Int = maximumPoints) {
        guard !coordinates.isEmpty else {
            coordinates = [point]
            currentSeparation = Self.minimumSeparation
            hasTrailingTip = false
            revision &+= 1
            return
        }
        if coordinates[coordinates.count - 1] == point { return }

        let anchorIndex = hasTrailingTip && coordinates.count >= 2
            ? coordinates.count - 2
            : coordinates.count - 1
        let anchor = coordinates[anchorIndex]
        let dLat = point.latitude - anchor.latitude
        let dLon = point.longitude - anchor.longitude
        let threshold = currentSeparation * currentSeparation

        if dLat * dLat + dLon * dLon >= threshold {
            if hasTrailingTip {
                coordinates[coordinates.count - 1] = point
                hasTrailingTip = false
            } else {
                coordinates.append(point)
            }
        } else if point == anchor {
            if hasTrailingTip {
                coordinates.removeLast()
                hasTrailingTip = false
            } else {
                return
            }
        } else if hasTrailingTip {
            coordinates[coordinates.count - 1] = point
        } else {
            coordinates.append(point)
            hasTrailingTip = true
        }

        if coordinates.count > budget {
            var separation = currentSeparation
            var kept = coordinates
            var trailing = hasTrailingTip
            while kept.count > budget, separation < 1 {
                separation *= 2
                let result = Self.reducedWithMetadata(kept, separation: separation)
                kept = result.coordinates
                trailing = result.hasTrailingTip
            }
            coordinates = kept
            currentSeparation = separation
            hasTrailingTip = trailing
        }
        revision &+= 1
    }

    mutating func reset() {
        guard !coordinates.isEmpty else { return }
        coordinates = []
        currentSeparation = Self.minimumSeparation
        hasTrailingTip = false
        revision &+= 1
    }

    /// Drops points closer together than the map can tell apart.
    ///
    /// Widening the separation is the only way this ever discards a point that
    /// survived a previous pass, and it takes a doubling of the route's length to
    /// do it — where index striding reshuffled the whole line every few seconds.
    static func decimated(_ points: [CoordinateDTO], budget: Int = maximumPoints) -> [CoordinateDTO] {
        decimatedWithMetadata(points, budget: budget).coordinates
    }

    private struct DecimatedResult {
        let coordinates: [CoordinateDTO]
        let separation: Double
        let hasTrailingTip: Bool
    }

    private static func decimatedWithMetadata(_ points: [CoordinateDTO], budget: Int = maximumPoints) -> DecimatedResult {
        var separation = minimumSeparation
        var reduced = reducedWithMetadata(points, separation: separation)
        // Bounded: each pass halves the point count at worst, so a route of any
        // length reaches the budget in a few dozen doublings.
        while reduced.coordinates.count > budget, separation < 1 {
            separation *= 2
            reduced = reducedWithMetadata(points, separation: separation)
        }
        return DecimatedResult(
            coordinates: reduced.coordinates,
            separation: separation,
            hasTrailingTip: reduced.hasTrailingTip
        )
    }

    private static func reducedWithMetadata(
        _ points: [CoordinateDTO],
        separation: Double
    ) -> (coordinates: [CoordinateDTO], hasTrailingTip: Bool) {
        guard let first = points.first else { return ([], false) }
        let threshold = separation * separation
        var kept = [first]
        for point in points.dropFirst() {
            let anchor = kept[kept.count - 1]
            let latitude = point.latitude - anchor.latitude
            let longitude = point.longitude - anchor.longitude
            if latitude * latitude + longitude * longitude >= threshold { kept.append(point) }
        }
        // The end of the line is where the car is. Rounding it back to the last
        // point far enough away would leave the route trailing behind the pin.
        var hasTrailingTip = false
        if let last = points.last, kept[kept.count - 1] != last {
            kept.append(last)
            hasTrailingTip = true
        }
        return (kept, hasTrailingTip)
    }
}
