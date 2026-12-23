import SwiftUI

/// What is typed into the rating form, and what it means.
///
/// The range is stored in the unit the server reports, and typed in the unit the
/// owner reads. Those differ as soon as a unit is chosen by hand, and the form
/// used to label one with the other's name.
struct SpecificationDraft: Equatable {
    let units: UnitsDTO
    private let stored: VehicleSpecification
    var capacity: String
    var range: String

    init(stored: VehicleSpecification, units: UnitsDTO) {
        self.units = units
        self.stored = stored
        capacity = Self.capacityText(stored)
        range = Self.rangeText(stored, units)
    }

    /// A field nobody touched keeps the stored figure exactly. Reading it back
    /// from the rounded text would move a range of 500 km to 500.5 every time the
    /// form was saved in miles.
    var specification: VehicleSpecification {
        VehicleSpecification.sanitised(
            capacityNew: capacity == Self.capacityText(stored) ? stored.capacityNew : Self.number(capacity),
            maxRangeNew: range == Self.rangeText(stored, units)
                ? stored.maxRangeNew
                : units.sourceDistance(fromDisplayed: Self.number(range))
        )
    }

    var hasChanges: Bool { specification != stored }

    private static func capacityText(_ stored: VehicleSpecification) -> String {
        stored.capacityNew.map { text($0, digits: 1) } ?? ""
    }

    private static func rangeText(_ stored: VehicleSpecification, _ units: UnitsDTO) -> String {
        units.displayDistance(stored.maxRangeNew).map { text($0, digits: 0) } ?? ""
    }

    var rejectsCapacity: Bool { !capacity.isEmpty && specification.capacityNew == nil }
    var rejectsRange: Bool { !range.isEmpty && specification.maxRangeNew == nil }

    /// The limits as the owner reads them. They are set in the server's unit.
    var rangeLimits: (lower: String, upper: String) {
        let allowed = VehicleSpecification.allowedRange
        return (
            Self.text(units.displayDistance(allowed.lowerBound) ?? allowed.lowerBound, digits: 0),
            Self.text(units.displayDistance(allowed.upperBound) ?? allowed.upperBound, digits: 0)
        )
    }

    static func number(_ text: String) -> Double? { Double(text.replacingOccurrences(of: ",", with: ".")) }

    static func text(_ value: Double, digits: Int) -> String {
        value.formatted(
            .number.precision(.fractionLength(0...digits)).grouping(.never).locale(Locale(identifier: "en_US_POSIX"))
        )
    }
}

/// Lets the owner state what the car was rated at when new.
///
/// Every as-new figure the app derives is the best its recorded history can
/// support, and that is simply wrong when logging began after the pack had aged:
/// a car rated 84 kWh new reads as 74 if recording started at 15,000 miles.
/// Health, capacity lost, range lost and equivalent cycles all inherit the error,
/// so this is a correction rather than a preference.
struct VehicleSpecificationView: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        // A form about one car, so a different car starts a new one.
        SpecificationForm(
            draft: SpecificationDraft(
                stored: environment.selectedSpecification,
                units: environment.statusUnits ?? .metricDefaults
            )
        )
        .id(environment.selectedCar)
    }
}

private struct SpecificationForm: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State var draft: SpecificationDraft
    @FocusState private var isFieldFocused: Bool

    private var battery: FleetStatistics.BatteryHealth? { environment.fleet.battery }
    private var units: UnitsDTO { draft.units }

    var body: some View {
        SettingsPage {
            Section {
                field(
                    "Capacity when new", text: $draft.capacity, unit: "kWh",
                    placeholder: battery?.derivedCapacityNew, digits: 1, identifier: "specification-capacity-field"
                )
                if draft.rejectsCapacity {
                    SettingsMessage(text: "Between 1 and 400 kWh.", tone: .alert)
                }
                field(
                    "Range when new", text: $draft.range, unit: units.lengthSymbol,
                    placeholder: units.displayDistance(battery?.derivedMaxRangeNew), digits: 0,
                    identifier: "specification-range-field"
                )
                if draft.rejectsRange {
                    let limits = draft.rangeLimits
                    SettingsMessage(
                        text: locale.appFormat("Between %1$@ and %2$@ %3$@.", limits.lower, limits.upper, units.lengthSymbol),
                        tone: .alert
                    )
                }
            } header: {
                Text("Manufacturer rating")
            } footer: {
                SettingsNote("Leave blank to use the derived figures.")
            }

            packSection

            Section("Derived from your history") {
                DetailRow(title: "Capacity when new", value: energy(battery?.derivedCapacityNew))
                DetailRow(
                    title: "Range when new",
                    value: ValueFormatting.distance(battery?.derivedMaxRangeNew, units: units, digits: 0)
                )
                DetailRow(title: "Capacity now", value: energy(battery?.capacityNow))
                if let health = previewHealth {
                    DetailRow(title: "Health with these figures", value: ValueFormatting.percentage(health, digits: 1))
                        .fontWeight(.semibold)
                }
            }

            if !environment.selectedSpecification.isEmpty {
                Section {
                    Button(role: .destructive) {
                        environment.saveSpecification(.empty)
                        draft = SpecificationDraft(stored: .empty, units: units)
                    } label: {
                        SettingsLabel(title: "Use derived values", symbol: "arrow.uturn.backward", tone: .alert)
                    }
                }
            }
        }
        .navigationTitle("Rating when new")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    isFieldFocused = false
                    environment.saveSpecification(draft.specification)
                    dismiss()
                }
                .disabled(!draft.hasChanges || draft.rejectsCapacity || draft.rejectsRange)
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { isFieldFocused = false }
            }
        }
        .accessibilityIdentifier("specification-screen")
    }

    private func field(
        _ title: String, text: Binding<String>, unit: String, placeholder: Double?, digits: Int, identifier: String
    ) -> some View {
        HStack(spacing: 6) {
            Text(locale.appString(title))
                .foregroundStyle(DS.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
            TextField(placeholder.map { SpecificationDraft.text($0, digits: digits) } ?? "—", text: text)
                .keyboardType(.decimalPad)
                .focused($isFieldFocused)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 110)
                .accessibilityLabel(locale.appString(title))
                .accessibilityIdentifier(identifier)
            Text(unit).foregroundStyle(DS.textSecondary)
        }
        .textRole(.body)
    }

    /// What the car was built with, according to the VIN and the shipped table.
    ///
    /// Offered rather than applied. The table is good but it is not the car: a
    /// model year spans quarters in which Tesla changed suppliers, a trim badge is
    /// often absent, and this number is the denominator of every health figure on
    /// every screen. So it fills the field on a tap and the owner can see what it
    /// filled it with.
    @ViewBuilder private var packSection: some View {
        if let vin = environment.selectedVIN {
            Section {
                DetailRow(title: "Model", value: "Model \(vin.model)")
                DetailRow(title: "Built at", value: vin.factory.displayName)
                DetailRow(title: "Model year", value: String(vin.modelYear))
                Picker("Variant", selection: variant) {
                    Text("Not set").tag(VehicleVariant?.none)
                    ForEach(VehicleVariant.choices(forModel: vin.model)) { variant in
                        Text(locale.appString(variant.displayName)).tag(VehicleVariant?.some(variant))
                    }
                }
                .textRole(.body)
                .accessibilityIdentifier("specification-variant-picker")
                packRows
            } header: {
                Text("From your VIN")
            } footer: {
                SettingsNote(packFooter)
            }
        }
    }

    private var variant: Binding<VehicleVariant?> {
        Binding(get: { environment.selectedPackVariant }, set: { environment.savePackVariant($0) })
    }

    @ViewBuilder private var packRows: some View {
        if let match = environment.selectedPackMatch {
            ForEach(match.candidates, id: \.code) { pack in
                Button {
                    draft.capacity = SpecificationDraft.text(pack.capacityKWh, digits: 1)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(energy(pack.capacityKWh)).textRole(.body).foregroundStyle(DS.textPrimary)
                            Text("\(pack.cell) · \(pack.chemistry)").textRole(.caption).foregroundStyle(DS.textSecondary)
                        }
                        Spacer()
                        StatusPill(text: "Use", tone: .live)
                    }
                    .contentShape(.rect)
                }
                .accessibilityIdentifier("specification-pack-\(pack.code)")
            }
        } else {
            SettingsMessage(
                text: environment.selectedPackVariant == nil
                    ? "Choose a variant to look up the pack."
                    : "No pack recorded for this variant, factory and year."
            )
        }
    }

    private var packFooter: String {
        guard let match = environment.selectedPackMatch else {
            return "A VIN does not name the variant, so it has to be confirmed."
        }
        guard match.isAmbiguous else { return "Tapping fills the field above. Nothing applies until you save." }
        return locale.appFormat(
            "More than one pack was fitted at %1$@ during %2$@. A delivery invoice or the original range figure says which.",
            match.factory.displayName, "\(match.modelYear)"
        )
    }

    /// Health as it would read once saved, so the effect is visible before the
    /// figure reaches every other screen.
    private var previewHealth: Double? {
        guard let now = battery?.capacityNow,
              let asNew = draft.specification.capacityNew ?? battery?.derivedCapacityNew, asNew > 0
        else { return nil }
        return min(now / asNew, 1)
    }

    private func energy(_ value: Double?) -> String {
        value.map { ValueFormatting.number($0, unit: "kWh", digits: 1) } ?? "Not available"
    }
}
