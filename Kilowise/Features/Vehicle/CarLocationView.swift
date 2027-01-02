import MapKit
import SwiftUI

/// Where the car is, on the whole screen, with the way back to it.
struct CarLocationView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let coordinate: CoordinateDTO
    @State private var camera: MapCameraPosition
    @State private var copiedLocation = false

    init(coordinate: CoordinateDTO) {
        self.coordinate = coordinate
        _camera = State(initialValue: Self.position(coordinate))
    }

    private static func position(_ coordinate: CoordinateDTO) -> MapCameraPosition {
        .region(PlaceMapScale.fullScreen.region(center: coordinate.mapCoordinate))
    }

    /// When the position was read, which for a sleeping car is when it stopped
    /// being able to report one.
    private var readAt: Date? {
        environment.status?.carGeodata?.location?.isReported == true
            ? environment.statusFetchedAt
            : environment.lastLiveStatusAt
    }

    var body: some View {
        Map(position: $camera) {
            Annotation(environment.selectedVehicle?.name?.nilIfEmpty ?? "Tesla", coordinate: coordinate.mapCoordinate) {
                VehicleMarker(tone: environment.nowConclusion.isStale ? .neutral : .live)
            }
            UserAnnotation()
        }
        .mapStyle(.standard(emphasis: .muted))
        .mapControls { MapScaleView() }
        .safeAreaInset(edge: .top, spacing: 0) {
            ShellGlassGroup {
                HStack {
                    FloatingControl(title: "Close the map", symbol: "xmark") { dismiss() }
                        .accessibilityIdentifier("car-location-close")
                    Spacer()
                    FloatingControl(title: "Show the vehicle", symbol: "location.fill") {
                        Haptics.impact()
                        withAnimation(reduceMotion ? nil : DS.stateAnimation) { camera = Self.position(coordinate) }
                    }
                    .accessibilityIdentifier("car-location-recenter")
                }
            }
            .padding(.horizontal, DS.pagePadding)
            .padding(.vertical, 8)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { panel }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("car-location-screen")
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(environment.placeName ?? locale.appString("Vehicle location"))
                    .textRole(.title)
                    .foregroundStyle(DS.textPrimary)
                if let readAt {
                    Text(locale.appFormat("updated at %@", ValueFormatting.readingTime(readAt)))
                        .textRole(.caption)
                        .foregroundStyle(DS.textSecondary)
                }
            }
            AdaptiveRow(spacing: 10) {
                Button(action: openDirections) {
                    Label("Directions in Maps", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                }
                .buttonStyle(.prominent)
                .accessibilityIdentifier("car-location-directions")
                Button(action: copyLocation) {
                    Label(
                        locale.appString(copiedLocation ? "Copied" : "Copy"),
                        systemImage: copiedLocation ? "checkmark" : "doc.on.doc"
                    )
                }
                .buttonStyle(.quiet)
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityIdentifier("car-location-copy")
            }
        }
        .padding(DS.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(ShellSurface(shape: .rect(cornerRadius: DS.cardRadius, style: .continuous)))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .readableColumn()
    }

    private func copyLocation() {
        let coords = String(format: "%.5f, %.5f", coordinate.latitude, coordinate.longitude)
        let text = [environment.placeName?.nilIfEmpty, coords].compactMap { $0 }.joined(separator: "\n")
        UIPasteboard.general.string = text
        Haptics.impact()
        copiedLocation = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copiedLocation = false
        }
    }

    private func openDirections() {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate.mapCoordinate))
        item.name = environment.selectedVehicle?.name?.nilIfEmpty ?? "Tesla"
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDefault])
    }
}
