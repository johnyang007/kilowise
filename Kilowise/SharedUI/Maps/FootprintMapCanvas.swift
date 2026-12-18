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

    var style: MapStyle {
        self == .satellite
            ? .imagery(elevation: .flat)
            : .standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll)
    }
}

/// Every journey, and the places between them.
struct FootprintMapCanvas: View {
    let segments: [[CoordinateDTO]]
    let places: [VisitedPlace]
    let baseMap: FootprintBaseMap
    @Binding var camera: MapCameraPosition
    @Binding var selection: VisitedPlace.ID?

    /// Past this many journeys the halo under each line costs more frames than
    /// it adds shine: the roads already overlap into a solid line.
    private static let haloLimit = 400
    /// The places drawn as dots. The list has all of them.
    private static let dotLimit = 150

    private var dots: [VisitedPlace] {
        let most = places.prefix(Self.dotLimit)
        guard let chosen = places.first(where: { $0.id == selection }), !most.contains(chosen) else { return Array(most) }
        return most + [chosen]
    }

    var body: some View {
        Map(position: $camera, selection: $selection) {
            if segments.count <= Self.haloLimit { lines(width: 6, opacity: 0.18) }
            lines(width: 2, opacity: 0.6)
            ForEach(dots) { place in
                Annotation(place.name, coordinate: place.coordinate) {
                    FootprintDot(isFrequent: place.isFrequent, isSelected: place.id == selection)
                }
                .annotationTitles(.hidden)
                .tag(place.id)
            }
        }
        .mapStyle(baseMap.style)
        .mapControls { MapScaleView() }
    }

    private func lines(width: CGFloat, opacity: Double) -> some MapContent {
        ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
            MapPolyline(coordinates: segment.map(\.mapCoordinate))
                .stroke(
                    Tone.live.fill.opacity(opacity),
                    style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
                )
        }
    }
}

private struct FootprintDot: View {
    let isFrequent: Bool
    let isSelected: Bool

    var body: some View {
        let size: CGFloat = isSelected ? 18 : isFrequent ? 11 : 7
        Circle()
            .fill(isSelected ? Color.white : Tone.live.fill)
            .overlay { Circle().strokeBorder(isSelected ? Tone.live.fill : .white, lineWidth: isSelected ? 5 : 1.5) }
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.3), radius: 2)
            .frame(width: 30, height: 30)
            .contentShape(.circle)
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
            var offset = 0
            for segment in segments {
                let line = Path { $0.addLines(Array(points[offset..<offset + segment.count])) }
                offset += segment.count
                for (width, opacity) in [(5.0, 0.16), (1.6, 0.6)] {
                    context.stroke(
                        line, with: .color(Tone.live.fill.opacity(opacity)),
                        style: .init(lineWidth: width, lineCap: .round, lineJoin: .round)
                    )
                }
            }
        }
        .accessibilityHidden(true)
    }
}
