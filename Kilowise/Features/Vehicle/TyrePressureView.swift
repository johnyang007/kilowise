import SwiftUI

/// The four corners at a size worth reading, and how old the readings are: a
/// pressure from three days ago is a different fact from one a minute ago.
struct TyrePressureView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.locale) private var locale

    private var units: UnitsDTO { environment.statusUnits ?? .metricDefaults }

    var body: some View {
        DetailPage {
            if let snapshot = environment.tyreSnapshot {
                GlassCard(spacing: 16) {
                    CardHeader("Pressures", subtitle: subtitle(snapshot)) {
                        TyreVerdictPill(verdict: snapshot.verdict)
                    }
                    TyreDiagram(snapshot: snapshot, height: 200)
                }
                SectionCard("Each corner") {
                    TileGrid { ForEach(snapshot.corners) { tile($0, unit: snapshot.unit) } }
                }
                SectionCard("Reading") {
                    DetailRow(title: "Source", value: snapshot.isCurrent ? "The car, awake" : "Last reading while awake")
                    if let readAt = snapshot.readAt { DetailRow(title: "Taken", value: ValueFormatting.date(readAt)) }
                    Text(
                        snapshot.isCurrent
                            ? "Read from the car. Pressures fall as the tyres cool."
                            : "The car is asleep, so this is the last reading taken while it was awake."
                    )
                    .textRole(.caption)
                    .foregroundStyle(DS.textSecondary)
                }
            } else {
                EmptyState(
                    title: "No tyre readings",
                    message: "No tyre pressure reported yet. TeslaMate reads these while the car is awake.",
                    symbol: "gauge.with.dots.needle.bottom.50percent"
                )
            }
        }
        .navigationTitle("Tyres")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tyre-pressure-screen")
    }

    private func subtitle(_ snapshot: TyreSnapshot) -> String {
        if case .warning = snapshot.verdict { return "The car has flagged a soft tyre" }
        return "As the car last reported them"
    }

    private func tile(_ reading: TyreSnapshot.Corner, unit: String) -> some View {
        MetricTile(
            title: reading.corner.title,
            value: CompactTyreWidget.text(reading.pressure, unit: unit),
            detail: reading.warns ? "Flagged by the car" : nil,
            tone: .fast,
            isInset: true
        )
        .accessibilityIdentifier("tyre-corner-\(reading.corner.rawValue)")
    }
}

extension AppEnvironment {
    var tyreSnapshot: TyreSnapshot? {
        TyreSnapshot(
            current: status?.tpmsDetails,
            currentAt: statusFetchedAt,
            lastAwake: lastLiveStatus?.tpmsDetails,
            lastAwakeAt: lastLiveStatusAt,
            units: statusUnits
        )
    }
}
