import MapKit
import SwiftUI

/// The drive so far, with the car at the end of it pointing the way it is facing.
///
/// A drive is the one time a map earns space on the home screen: the number on
/// the speedometer says how fast, and only the map says where. A pin alone barely
/// earns it — a coordinate is a place, and the road taken to get there is what
/// makes the place mean something.
struct LiveLocationMap: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let coordinate: CLLocationCoordinate2D
    var heading: Double?
    /// The route, already stabilised. Passed as the whole value rather than as a
    /// coordinate array so the view can tell "the same line as last time" from "a
    /// line with a point added" without walking either of them.
    var route = LiveRouteTrail()
    var height: CGFloat?
    var cornerRadius = DS.insetRadius
    var isInteractive = false
    var followsCar = true
    /// What is drawn over the map's top and bottom. The road runs on under it, and
    /// the camera keeps the car out of it.
    var coveredTop: CGFloat = 0
    var coveredBottom: CGFloat = 0

    @State private var camera: MapCameraPosition = .automatic
    /// What the camera was last pointed at, so it only moves when that changes.
    @State private var framing: LiveMapFraming?
    /// The drawn line, held as one MapKit object across redraws.
    ///
    /// `MapPolyline(coordinates:)` builds a new overlay from a new array every
    /// time the body runs — which, on a screen bound to a stream, is several times
    /// a second — and MapKit tears the old overlay down to put the new one up.
    /// That teardown is the flash. Holding the overlay and replacing it only when
    /// the route's revision changes means a redraw of the surrounding card costs
    /// the map nothing.
    @State private var line: MKPolyline?

    var body: some View {
        Map(position: $camera, interactionModes: isInteractive ? .all : []) {
            if let line, line.pointCount > 1 {
                // Under the coloured line, so the route reads against both a pale
                // and a dark map without either being tinted to suit it.
                MapPolyline(line)
                    .stroke(DS.surface.opacity(0.85), style: .init(lineWidth: 6, lineCap: .round, lineJoin: .round))
                MapPolyline(line)
                    .stroke(
                        Tone.live.fill,
                        style: .init(lineWidth: 3.5, lineCap: .round, lineJoin: .round)
                    )
            }
            if let start = route.coordinates.first, route.coordinates.count > 1 {
                Annotation("", coordinate: start.mapCoordinate) {
                    Circle()
                        .fill(Tone.live.fill.opacity(0.55))
                        .frame(width: 9, height: 9)
                        .overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1.5))
                }
                .annotationTitles(.hidden)
            }
            Annotation("", coordinate: coordinate) {
                VehicleMarker(heading: heading)
            }
            .annotationTitles(.hidden)
        }
        .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
        // Inside the clip, which would otherwise cut the map down to what is left.
        .safeAreaPadding(.top, coveredTop)
        .safeAreaPadding(.bottom, coveredBottom)
        .frame(height: height)
        .clipShape(.rect(cornerRadius: isInteractive ? 0 : cornerRadius, style: .continuous))
        .allowsHitTesting(isInteractive)
        // Keyed on the revision, not on the coordinates: a reading that repeats
        // the car's position leaves both the overlay and the camera alone.
        .onChange(of: route.revision, initial: true) { _, _ in rebuildLine() }
        .onChange(of: coordinate.latitude) { _, _ in follow() }
        .onChange(of: coordinate.longitude) { _, _ in follow() }
        .onChange(of: followsCar) { _, isFollowing in
            guard isFollowing else { return }
            framing = nil
            follow()
        }
        .task { follow() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            route.coordinates.count > 1
                ? "The route driven so far, with the vehicle at the end of it"
                : "Current location on a map"
        )
    }

    private func rebuildLine() {
        let points = route.coordinates.map(\.mapCoordinate)
        line = points.count > 1 ? MKPolyline(coordinates: points, count: points.count) : nil
        follow()
    }

    private func follow() {
        guard followsCar else { return }
        let next = LiveMapCamera.framing(
            car: CoordinateDTO(latitude: coordinate.latitude, longitude: coordinate.longitude),
            trail: route.coordinates
        )
        // Re-animating a camera already looking at this is what made the map
        // wobble: every animation was cut off by the next reading's.
        guard LiveMapCamera.shouldMove(from: framing, to: next) else { return }
        framing = next
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.6)) {
            camera = .region(
                MKCoordinateRegion(
                    center: CLLocationCoordinate2D(latitude: next.centerLatitude, longitude: next.centerLongitude),
                    span: MKCoordinateSpan(latitudeDelta: next.latitudeDelta, longitudeDelta: next.longitudeDelta)
                )
            )
        }
    }
}
