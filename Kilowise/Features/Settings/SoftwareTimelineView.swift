import Charts
import SwiftData
import SwiftUI

/// Which version was running when, and for how long.
struct SoftwareTimelineView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.modelContext) private var context
    @Environment(\.locale) private var locale
    @State private var periods: [SoftwareVersionPeriod] = []
    @State private var isLoading = true
    @State private var message: String?

    var body: some View {
        DetailPage {
            if isLoading {
                LoadingPanel(title: "Loading update history")
            } else if periods.isEmpty {
                EmptyState(
                    title: "No update history",
                    message: message ?? "No software updates have been reported.",
                    symbol: "arrow.down.circle"
                )
            } else {
                if message != nil { OfflineBanner() }
                SectionCard("Version timeline", subtitle: summary) {
                    SoftwareVersionTimelineChart(periods: periods)
                }
                GlassCard(spacing: 0) {
                    ForEach(periods) { period in
                        if period.id != periods.first?.id { Divider().overlay(DS.hairline) }
                        SoftwareVersionRow(period: period).padding(.vertical, 10)
                    }
                }
            }
        }
        .navigationTitle("Software updates")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: environment.selectedCar) { await load() }
        .refreshable { await load() }
        .accessibilityIdentifier("software-timeline-screen")
    }

    private var summary: String {
        let days = periods.map { $0.days() }.reduce(0, +)
        return locale.appFormat("Versions: %1$@ · days covered: %2$@", periods.count.formatted(), days.formatted())
    }

    private func load() async {
        defer { isLoading = false }
        guard let profile = environment.selectedProfile, let vehicle = environment.selectedVehicle else { return }
        guard !environment.isDemoMode else {
            periods = SoftwareTimeline.periods(from: cached(profile: profile, vehicle: vehicle))
            return
        }
        do {
            let updates = try await environment.client(for: profile).updates(carID: vehicle.id).updates
            // The car may have been switched while the answer was on its way.
            guard environment.selectedCar == vehicle.identity else { return }
            for update in updates {
                let key = "\(profile.id.uuidString):\(vehicle.id):update:\(update.updateId)"
                let descriptor = FetchDescriptor<FirmwareUpdateRecord>(predicate: #Predicate { $0.cacheKey == key })
                if try context.fetch(descriptor).isEmpty {
                    context.insert(FirmwareUpdateRecord(serverID: profile.id, carID: vehicle.id, dto: update))
                }
            }
            try context.save()
            periods = SoftwareTimeline.periods(from: updates)
            message = nil
        } catch {
            guard !(error is CancellationError) else { return }
            periods = SoftwareTimeline.periods(from: cached(profile: profile, vehicle: vehicle))
            message = error.userFacingMessage
        }
    }

    private func cached(profile: ServerProfile, vehicle: Vehicle) -> [FirmwareUpdateDTO] {
        let server = profile.id.uuidString
        let car = vehicle.id
        let descriptor = FetchDescriptor<FirmwareUpdateRecord>(
            predicate: #Predicate { $0.serverID == server && $0.carID == car }
        )
        return ((try? context.fetch(descriptor)) ?? []).map {
            FirmwareUpdateDTO(
                updateId: $0.updateID, startDate: FlexibleDate($0.startDate),
                endDate: FlexibleDate($0.endDate), version: $0.version
            )
        }
    }
}

/// A bar per version rather than one stacked band: a stacked band needs a legend
/// to say which colour is which, and a legend of a dozen firmware numbers is
/// harder to read than the chart it explains.
struct SoftwareVersionTimelineChart: View {
    @Environment(\.locale) private var locale
    let periods: [SoftwareVersionPeriod]

    /// A car with four years of updates has thirty of them, and thirty rows is a
    /// scroll rather than a chart. The list underneath still has all of them.
    static let maximumRows = 12

    /// Newest first, so the rows here are in the order of the list underneath.
    private var drawn: [SoftwareVersionPeriod] { Array(periods.prefix(Self.maximumRows)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Rows are placed by number. As a category axis the labels sat on the
            // edge between two bars rather than beside the one they name.
            Chart(Array(drawn.enumerated()), id: \.element.id) { row, period in
                RectangleMark(
                    xStart: .value("Installed", period.installedAt),
                    xEnd: .value("Replaced", period.end()),
                    yStart: .value("Row", Double(row) - 0.28),
                    yEnd: .value("Row", Double(row) + 0.28)
                )
                .foregroundStyle((period.isCurrent ? Tone.live : .neutral).fill)
                .cornerRadius(3)
            }
            .chartYScale(domain: [Double(drawn.count) - 0.5, -0.5])
            .chartYAxis {
                AxisMarks(preset: .aligned, position: .leading, values: drawn.indices.map(Double.init)) { value in
                    AxisValueLabel {
                        if let row = value.as(Double.self), drawn.indices.contains(Int(row)) {
                            Text(drawn[Int(row)].version).textRole(.micro).foregroundStyle(DS.textSecondary)
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) {
                    AxisGridLine().foregroundStyle(DS.hairline)
                    AxisValueLabel(format: .dateTime.month(.abbreviated).year(.twoDigits).locale(locale))
                        .font(.caption2)
                        .foregroundStyle(DS.textTertiary)
                }
            }
            .frame(height: max(120, CGFloat(drawn.count) * 26 + 34))
            .accessibilityLabel("Which software version the car ran, over time")
            .accessibilityValue(drawn.map { "\($0.version), \($0.durationDescription())" }.joined(separator: "; "))
            .accessibilityIdentifier("software-version-timeline")

            ChartKey(items: [("Running now", .live), ("Superseded", .neutral)])

            if periods.count > Self.maximumRows {
                Text(locale.appFormat(
                    "Showing the %@ most recent versions. The full history is listed below.", "\(Self.maximumRows)"
                ))
                .textRole(.caption)
                .foregroundStyle(DS.textTertiary)
            }
        }
    }
}

private struct SoftwareVersionRow: View {
    @Environment(\.locale) private var locale
    let period: SoftwareVersionPeriod

    private var installed: String {
        period.installedAt.formatted(.dateTime.year().month(.abbreviated).day().locale(locale))
    }

    var body: some View {
        AdaptiveRow {
            VStack(alignment: .leading, spacing: 4) {
                Text(period.version).textRole(.title).foregroundStyle(DS.textPrimary)
                Text(installed).textRole(.caption).foregroundStyle(DS.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 4) {
                Text(period.durationDescription()).textRole(.body).foregroundStyle(DS.textPrimary)
                if period.isCurrent { StatusPill(text: "Running now", symbol: "checkmark", tone: .live) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(period.version)
        .accessibilityValue(locale.appFormat("Installed %1$@, %2$@", installed, period.durationDescription()))
        .accessibilityIdentifier("software-version-row")
    }
}
