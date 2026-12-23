import SwiftUI

/// The car itself: what it is, what it was rated at, and what it is running.
struct VehicleArchiveView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.locale) private var locale
    @State private var copiedVIN = false

    private var vehicle: Vehicle? { environment.selectedVehicle }
    private var status: VehicleStatus? { environment.status }
    private var units: UnitsDTO { environment.statusUnits ?? .metricDefaults }

    var body: some View {
        SettingsPage {
            if environment.vehicles.count > 1 { vehiclesSection }
            identitySection
            ratingSection
            softwareSection
            coverageSection
        }
        .navigationTitle(vehicle?.name?.nilIfEmpty ?? locale.appString("Vehicle"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("vehicle-archive-screen")
    }

    private var vehiclesSection: some View {
        Section("Vehicles") {
            ForEach(environment.vehicles) { candidate in
                let isShown = candidate.id == vehicle?.id
                Button {
                    environment.selectVehicle(candidate)
                } label: {
                    HStack {
                        Text(candidate.name?.nilIfEmpty ?? locale.appFormat("Vehicle %@", "\(candidate.id)"))
                            .foregroundStyle(DS.textPrimary)
                        Spacer()
                        if isShown {
                            Image(systemName: "checkmark")
                                .fontWeight(.semibold)
                                .foregroundStyle(Tone.live.text)
                                .accessibilityHidden(true)
                        }
                    }
                    .textRole(.body)
                    .contentShape(.rect)
                }
                .accessibilityAddTraits(isShown ? .isSelected : [])
                .accessibilityIdentifier("archive-vehicle-\(candidate.id)")
            }
        }
    }

    private var identitySection: some View {
        Section {
            DetailRow(title: "Name", value: vehicle?.name?.nilIfEmpty ?? "Not named")
            DetailRow(title: "Model", value: TeslaModelNaming.displayName(vehicle?.model) ?? "Not reported")
            if let trim = vehicle?.trim?.nilIfEmpty { DetailRow(title: "Trim", value: trim) }
            if let vin = environment.selectedVIN {
                DetailRow(title: "Built at", value: vin.factory.displayName)
                DetailRow(title: "Model year", value: String(vin.modelYear))
            }
            if let vin = vehicle?.vin?.nilIfEmpty {
                Button {
                    UIPasteboard.general.string = vin
                    Haptics.impact()
                    copiedVIN = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        copiedVIN = false
                    }
                } label: {
                    HStack(spacing: 8) {
                        DetailRow(title: "VIN", value: copiedVIN ? locale.appString("Copied") : vin)
                        Image(systemName: copiedVIN ? "checkmark" : "doc.on.doc")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(copiedVIN ? Tone.charge.text : DS.textTertiary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Copy")
                .contextMenu {
                    Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = vin }
                }
            }
            DetailRow(title: "Odometer", value: ValueFormatting.distance(status?.odometer, units: units, digits: 0))
        } header: {
            Text("This vehicle")
        } footer: {
            SettingsNote("Name and model come from TeslaMate.")
        }
    }

    private var ratingSection: some View {
        Section {
            NavigationLink {
                VehicleSpecificationView()
            } label: {
                SettingsLabel(title: "Rating when new", symbol: "gauge.with.dots.needle.67percent", detail: ratingSummary)
            }
            .accessibilityIdentifier("vehicle-specification")
        } footer: {
            SettingsNote("Derived figures understate a pack that had already aged when logging began. State the rating to correct them.")
        }
    }

    /// What the rating currently resolves to, so the row says something before it
    /// is opened.
    private var ratingSummary: String {
        let stated = environment.selectedSpecification.capacityNew
        guard let capacity = stated ?? environment.fleet.battery?.derivedCapacityNew else { return "Not known yet" }
        let figure = ValueFormatting.number(capacity, unit: "kWh", digits: 1)
        return stated == nil
            ? locale.appFormat("%@, from your history", figure)
            : locale.appFormat("%@, as you stated", figure)
    }

    private var softwareSection: some View {
        Section {
            NavigationLink {
                SoftwareTimelineView()
            } label: {
                SettingsLabel(
                    title: "Software updates", symbol: "arrow.down.circle",
                    detail: status?.carVersions?.reportedVersion ?? "Not reported"
                )
            }
            .accessibilityIdentifier("software-updates")
            if let update = status?.carVersions?.reportedUpdateVersion {
                DetailRow(title: "Update waiting", value: update)
            }
        }
    }

    private var coverageSection: some View {
        Section {
            DetailRow(title: "Drives recorded", value: (vehicle?.totalDrives ?? 0).formatted())
            DetailRow(title: "Charges recorded", value: (vehicle?.totalCharges ?? 0).formatted())
            DetailRow(title: "Updates recorded", value: (vehicle?.totalUpdates ?? 0).formatted())
        } header: {
            Text("On the server")
        } footer: {
            SettingsNote("What TeslaMate holds, not what this device has synchronized.")
        }
    }
}
