import MapKit
import SwiftUI

extension VisitedPlace {
    var coordinate: CLLocationCoordinate2D { CoordinateDTO(latitude: latitude, longitude: longitude).mapCoordinate }
}

/// What lies under the footprint. MapKit has no custom palettes, so these are its
/// own maps with the points of interest off.
enum FootprintBaseMap: String, CaseIterable, Identifiable {
    case automatic, night, pale, satellite
    var id: Self { self }

    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .night: "Dark"
        case .pale: "Light"
        case .satellite: "Satellite"
        }
    }

    var symbol: String {
        switch self {
        case .automatic: "circle.lefthalf.filled"
        case .night: "moon.fill"
        case .pale: "sun.max.fill"
        case .satellite: "globe.americas.fill"
        }
    }

    /// Worn by the controls over the map, which have to be read against it.
    /// Automatic takes the appearance of the screen beneath; the others fix it.
    func scheme(following appearance: ColorScheme) -> ColorScheme {
        switch self {
        case .automatic: appearance
        case .pale: .light
        case .night, .satellite: .dark
        }
    }
}

/// A new request also resets a manually panned map to the same region.
struct FootprintCamera {
    let id = UUID()
    let region: MKCoordinateRegion
}

struct FootprintMapCanvas: UIViewRepresentable {
    let segments: [[CoordinateDTO]]
    let places: [VisitedPlace]
    let baseMap: FootprintBaseMap
    let camera: FootprintCamera?
    let padding: UIEdgeInsets
    @Binding var selection: VisitedPlace.ID?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsScale = true
        map.isPitchEnabled = false
        map.register(Dot.self, forAnnotationViewWithReuseIdentifier: "place")
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.selection = $selection
        if coordinator.style != baseMap {
            coordinator.style = baseMap
            if baseMap == .satellite {
                map.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .flat)
            } else {
                let style = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
                style.pointOfInterestFilter = .excludingAll
                map.preferredConfiguration = style
            }
        }
        map.overrideUserInterfaceStyle = context.environment.colorScheme == .dark ? .dark : .light
        if map.layoutMargins != padding { map.layoutMargins = padding }
        coordinator.updateLines(segments, on: map)
        coordinator.updatePlaces(places, chosen: selection, on: map)
        if let camera, camera.id != coordinator.cameraID {
            let animated = coordinator.cameraID != nil && context.transaction.animation != nil
            coordinator.cameraID = camera.id
            map.setRegion(camera.region, animated: animated)
        }
    }

    final class Pin: NSObject, MKAnnotation {
        let place: VisitedPlace
        let coordinate: CLLocationCoordinate2D
        var title: String? { place.name }

        init(_ place: VisitedPlace) {
            self.place = place
            coordinate = place.coordinate
        }
    }

    final class Dot: MKAnnotationView {
        private let circle = UIView()
        func display(_ place: VisitedPlace, selected: Bool) {
            if circle.superview == nil {
                bounds.size = CGSize(width: 30, height: 30)
                circle.isUserInteractionEnabled = false
                addSubview(circle)
            }
            let size: CGFloat = selected ? 18 : place.isFrequent ? 11 : 7
            circle.frame = bounds.insetBy(dx: (30 - size) / 2, dy: (30 - size) / 2)
            circle.layer.cornerRadius = size / 2
            circle.layer.borderWidth = selected ? 5 : 1.5
            let tint = UIColor(Tone.live.fill)
            circle.layer.borderColor = (selected ? tint : .white).cgColor
            circle.backgroundColor = selected ? .white : tint
            circle.layer.shadowOpacity = 0.3
            circle.layer.shadowRadius = 2
            displayPriority = selected ? .required : .defaultHigh
            accessibilityLabel = place.name
            accessibilityTraits = selected ? [.button, .selected] : .button
        }
    }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate {
        var style: FootprintBaseMap?
        var cameraID: UUID?
        var selection: Binding<VisitedPlace.ID?>?
        private var lines: [[CoordinateDTO]] = []
        private var halo: MKMultiPolyline?
        private var pins: [VisitedPlace.ID: Pin] = [:]
        private var selected: VisitedPlace.ID?

        func updateLines(_ next: [[CoordinateDTO]], on map: MKMapView) {
            // Array equality short-circuits for shared storage. Keep the
            // original value so drawer updates do no coordinate conversion.
            guard lines != next else { return }
            lines = next
            map.removeOverlays(map.overlays)
            halo = nil
            let paths = next.compactMap { segment -> MKPolyline? in
                guard segment.count > 1 else { return nil }
                let coordinates = segment.map(\.mapCoordinate)
                return MKPolyline(coordinates: coordinates, count: coordinates.count)
            }
            guard !paths.isEmpty else { return }
            if paths.count <= 400 {
                let glow = MKMultiPolyline(paths)
                halo = glow
                map.addOverlay(glow)
            }
            map.addOverlay(MKMultiPolyline(paths))
        }

        func updatePlaces(_ places: [VisitedPlace], chosen: VisitedPlace.ID?, on map: MKMapView) {
            var visible = Array(places.prefix(150))
            if let chosen, !visible.contains(where: { $0.id == chosen }),
               let extra = places.first(where: { $0.id == chosen }) { visible.append(extra) }
            let ids = Set(visible.map(\.id))
            for (id, pin) in pins where !ids.contains(id) {
                map.removeAnnotation(pin)
                pins[id] = nil
            }
            let old = selected
            selected = chosen
            for place in visible {
                if let pin = pins[place.id] {
                    if pin.place == place {
                        if old != chosen && (place.id == old || place.id == chosen) {
                            (map.view(for: pin) as? Dot)?.display(place, selected: place.id == chosen)
                        }
                        continue
                    }
                    map.removeAnnotation(pin)
                }
                let pin = Pin(place)
                pins[place.id] = pin
                map.addAnnotation(pin)
            }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
            guard let polyline = overlay as? MKMultiPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let glow = polyline === halo
            let renderer = MKMultiPolylineRenderer(multiPolyline: polyline)
            renderer.strokeColor = UIColor(Tone.live.fill).withAlphaComponent(glow ? 0.18 : 0.6)
            renderer.lineWidth = glow ? 6 : 2
            renderer.lineCap = .round
            renderer.lineJoin = .round
            return renderer
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
            guard let pin = annotation as? Pin else { return nil }
            let dot = mapView.dequeueReusableAnnotationView(withIdentifier: "place", for: pin) as? Dot
            dot?.display(pin.place, selected: selected == pin.place.id)
            return dot
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let pin = view.annotation as? Pin else { return }
            selection?.wrappedValue = pin.place.id
            mapView.deselectAnnotation(pin, animated: false)
        }
    }
}

/// The footprint with no map under it, for when the map cannot be fetched.
struct FootprintTrace: View {
    let segments: [[CoordinateDTO]]

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: 24, dy: 24)
            let points = RouteTrace.points(segments.flatMap { $0 }, in: rect)
            guard !points.isEmpty else { return }
            var line = Path()
            var offset = 0
            for segment in segments {
                defer { offset += segment.count }
                guard segment.count > 1 else { continue }
                line.move(to: points[offset])
                for i in 1..<segment.count { line.addLine(to: points[offset + i]) }
            }
            for (width, opacity) in [(5.0, 0.16), (1.6, 0.6)] where width < 5 || segments.count <= 400 {
                context.stroke(line, with: .color(Tone.live.fill.opacity(opacity)),
                               style: .init(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
        }
        .accessibilityHidden(true)
    }
}
