import SwiftUI

/// The four corners at a size worth reading, and how old the readings are: a
/// pressure from three days ago is a different fact from one a minute ago.
struct TyrePressureView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        DetailPage {
            if let snapshot = environment.tyreSnapshot {
                VStack(alignment: .leading, spacing: 4) {
                    headline(snapshot.verdict)
                    TimelineView(.periodic(from: .now, by: 30)) { timeline in
                        Text(CompactTyreWidget.caption(snapshot, locale: locale, now: timeline.date))
                            .textRole(.body)
                            .foregroundStyle(DS.textSecondary)
                    }
                }
                .overviewCard(.neutral, symbol: "tirepressure")
                if typeSize.isAccessibilitySize {
                    ForEach(snapshot.corners) { reading in
                        MetricTile(
                            title: reading.corner.title,
                            value: CompactTyreWidget.text(reading.pressure, unit: snapshot.unit),
                            detail: reading.warns ? "Flagged by the car" : nil,
                            tone: .fast
                        )
                        .accessibilityIdentifier("tyre-corner-\(reading.id)")
                    }
                } else {
                    TyreDiagram(snapshot: snapshot, height: 200, showsLabels: true)
                        .padding(.vertical, 20)
                        .background(DS.surface, in: .rect(cornerRadius: DS.cardRadius))
                }
                PlainSection("Reading") {
                    DetailRow(title: "Source", value: snapshot.isCurrent ? "The car, awake" : "Last reading while awake")
                    if let readAt = snapshot.readAt { DetailRow(title: "Taken", value: ValueFormatting.date(readAt)) }
                    Text(locale.appString(
                        snapshot.isCurrent
                            ? "Pressures fall as the tyres cool."
                            : "The car is asleep, so this is the last reading taken while it was awake."
                    ))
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

    @ViewBuilder private func headline(_ verdict: TyreSnapshot.Verdict) -> some View {
        switch verdict {
        case .fine:
            Headline(lead: locale.appString("Tyres normal"), role: .pageTitle)
        case .warning:
            Headline(
                lead: TyreVerdictPill.text(verdict, locale: locale) ?? locale.appString("The car has flagged a soft tyre"),
                role: .pageTitle, tone: .fast
            )
        case .unstated:
            Headline(lead: locale.appString("Pressures"), role: .pageTitle)
        }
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
