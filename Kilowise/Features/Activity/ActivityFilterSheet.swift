import SwiftUI

/// Narrows the lists. Applies as it is changed, so the count behind the sheet is
/// always the count for what the sheet says.
struct ActivityFilterSheet: View {
    @Environment(\.locale) private var locale
    @Binding var filter: ActivityFilter
    let section: ActivityTabView.Section
    let places: [String]
    let units: UnitsDTO

    var body: some View {
        NavigationStack {
            Form {
                Section("Dates") {
                    bound("From", date: $filter.from, opening: Calendar.current.date(byAdding: .month, value: -1, to: .now) ?? .now)
                    bound("Through", date: $filter.through, opening: .now)
                }
                Section("Place") {
                    Picker("Place", selection: $filter.place) {
                        Text("Any place").tag(String?.none)
                        // A place chosen on the other list stays choosable here.
                        ForEach(Set(places).union([filter.place].compactMap { $0 }).sorted(), id: \.self) {
                            Text($0).tag(String?.some($0))
                        }
                    }
                    .accessibilityIdentifier("filter-place")
                }
                if section != .charges {
                    Section("Distance") {
                        distance("At least", value: $filter.minimumDistance, name: "minimum")
                        distance("At most", value: $filter.maximumDistance, name: "maximum")
                    }
                }
                if section != .drives {
                    Section("Charging type") {
                        Picker("Charging type", selection: $filter.chargeKind) {
                            Text("Any").tag(ChargeKind?.none)
                            Text("Fast").tag(ChargeKind?.some(.fast))
                            Text("AC").tag(ChargeKind?.some(.slow))
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("filter-charge-kind")
                    }
                }
                Section {
                    Button("Clear filters") {
                        filter = ActivityFilter(search: filter.search)
                    }
                    .disabled(filter == ActivityFilter(search: filter.search))
                }
            }
            .navigationTitle("Filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { DismissButton() } }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder private func bound(_ title: String, date: Binding<Date?>, opening: Date) -> some View {
        Toggle(locale.appString(title), isOn: Binding(
            get: { date.wrappedValue != nil },
            set: { date.wrappedValue = $0 ? opening : nil }
        ))
        if let chosen = date.wrappedValue {
            DatePicker(
                locale.appString(title),
                selection: Binding(get: { chosen }, set: { date.wrappedValue = $0 }),
                displayedComponents: .date
            )
            .labelsHidden()
        }
    }

    private func distance(_ title: String, value: Binding<Double?>, name: String) -> some View {
        HStack {
            Text(locale.appString(title))
            Spacer(minLength: 12)
            TextField("Any", value: value, format: .number)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 100)
                .accessibilityLabel(locale.appString(title))
                .accessibilityIdentifier("filter-distance-\(name)")
            Text(units.lengthSymbol).foregroundStyle(DS.textSecondary)
        }
    }
}
