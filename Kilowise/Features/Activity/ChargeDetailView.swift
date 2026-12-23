import SwiftData
import SwiftUI

struct ChargeDetailView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.modelContext) private var context
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    let chargeID: Int
    /// Beside the list on a wide window, where there is no navigation bar to hold
    /// the share button.
    var isEmbedded = false
    @State private var detail: ChargeDetailDTO?
    @State private var charts: [TelemetrySeries] = []
    @State private var selectedChartDate: Date?
    @State private var errorMessage: String?
    @State private var shared: SummaryCardContent?
    @State private var summaryAddress: String?
    @State private var summaryCoordinate: CoordinateDTO?

    var body: some View {
        DetailPage {
            if let detail {
                content(detail)
            } else if let errorMessage {
                Trouble(title: "This charge could not be loaded", message: errorMessage) {
                    self.errorMessage = nil
                    Task { await load() }
                }
            } else {
                LoadingPanel(title: "Loading charging session")
            }
        }
        .refreshable { await load() }
        .navigationTitle("Charge")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if detail != nil, !isEmbedded {
                ToolbarItem(placement: .topBarTrailing) { shareButton }
            }
        }
        .sheet(item: $shared) { SummaryCardShareSheet(content: $0) }
        .task(id: chargeID) { await load() }
        .onChange(of: environment.historyRevision) { refreshSummaryLocation() }
        .task(id: PollingKey(isActive: scenePhase == .active, isOngoing: isOngoing)) { await poll() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("charge-detail-screen")
    }

    private var isOngoing: Bool { detail.map { $0.endDate?.value == nil } ?? false }

    private struct PollingKey: Equatable {
        let isActive: Bool
        let isOngoing: Bool
    }

    @ViewBuilder private func content(_ detail: ChargeDetailDTO) -> some View {
        let figures = ChargeFigures(detail)
        VStack(alignment: .leading, spacing: 12) {
            if let start = figures.startLevel, let end = figures.endLevel, end > start, let minutes = detail.durationMin {
                Headline(lead: locale.appFormat("Added %1$@%% in %2$@.", String(end - start), ValueFormatting.duration(minutes: minutes)))
                BatteryBar(level: Double(end) / 100, startLevel: Double(start) / 100, tone: figures.kind.tone)
                if let rangeText = levels(start, end) {
                    Text(rangeText).textRole(.caption).foregroundStyle(DS.textSecondary)
                }
            } else if let added = detail.chargeEnergyAdded, added > 0, let minutes = detail.durationMin {
                Headline(lead: locale.appFormat("Added %1$@ in %2$@.", ValueFormatting.energy(added), ValueFormatting.duration(minutes: minutes)))
                if let end = figures.endLevel {
                    BatteryBar(level: Double(end) / 100, startLevel: figures.startLevel.map { Double($0) / 100 }, tone: figures.kind.tone)
                    if let rangeText = levels(figures.startLevel, end) {
                        Text(rangeText).textRole(.caption).foregroundStyle(DS.textSecondary)
                    }
                }
            } else if let minutes = detail.durationMin {
                Headline(lead: locale.appFormat("Plugged in for %@.", ValueFormatting.duration(minutes: minutes)))
                if let end = figures.endLevel {
                    BatteryBar(level: Double(end) / 100, tone: figures.kind.tone)
                }
            }
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(resolvedAddress(detail) ?? locale.appString("Location not reported"))
                        .textRole(.metric)
                        .foregroundStyle(DS.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(ValueFormatting.date(detail.startDate?.value)).textRole(.caption).foregroundStyle(DS.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                if isEmbedded { shareButton.labelStyle(.iconOnly).buttonStyle(.bordered).buttonBorderShape(.circle) }
            }
            HStack(spacing: 8) {
                StatusPill(text: figures.kind.title, symbol: figures.kind.symbol, tone: figures.kind.tone)
                if detail.endDate?.value == nil { StatusPill(text: "In progress", tone: .live) }
            }
        }
        TileGrid {
            MetricTile(
                title: "Energy added",
                value: ValueFormatting.number(detail.chargeEnergyAdded, unit: "kWh"),
                detail: levels(figures.startLevel, figures.endLevel),
                isInset: false
            )
            MetricTile(
                title: "Energy drawn",
                value: detail.chargeEnergyUsed.map { ValueFormatting.number($0, unit: "kWh") } ?? "Not recorded",
                detail: "From the charger",
                isInset: false
            )
            MetricTile(
                title: "Charging efficiency",
                value: figures.efficiency.map { ValueFormatting.percentage($0, digits: 0) } ?? "Not recorded",
                detail: "Reached the battery",
                isInset: false
            )
            MetricTile(
                title: "Cost",
                value: ValueFormatting.chargeCost(figures.cost),
                detail: figures.pricePerKWh.map { locale.appFormat("%@/kWh", ValueFormatting.currency($0)) },
                isInset: false
            )
        }
        PlainSection("Over the session") {
            if charts.contains(where: \.isDrawable) {
                ForEach(charts.filter(\.isDrawable)) { series in
                    Text(locale.appString(series.title)).textRole(.title)
                    TelemetryLineChart(series: series, selection: $selectedChartDate)
                }
            } else { ChartNeedsMoreHistory(needs: "a few more readings") }
        }
        PlainSection("Charger") {
            DetailRow(title: "Duration", value: ValueFormatting.duration(minutes: detail.durationMin))
            if let peak = figures.peakPower {
                DetailRow(title: "Peak power", value: ValueFormatting.number(peak, unit: "kW", digits: 0))
            }
            if let average = figures.averagePower {
                DetailRow(title: "Average power", value: ValueFormatting.number(average, unit: "kW"))
            }
            DetailRow(title: "Connection", value: figures.charger ?? "Not reported")
            if let outside = detail.outsideTempAvg ?? detail.chargeDetails.last?.outsideTemp {
                DetailRow(title: "Outside temperature", value: ValueFormatting.temperature(outside, units: environment.statusUnits))
            }
        }
    }

    private var shareButton: some View {
        Button { shared = summary } label: { Label("Share", systemImage: "square.and.arrow.up") }
            .accessibilityIdentifier("share-charge")
    }

    private var summary: SummaryCardContent? {
        guard let detail else { return nil }
        let figures = ChargeFigures(detail)
        let figure = { (label: String, value: String) in
            SummaryCardContent.Figure(label: locale.appString(label), value: locale.appString(value))
        }
        return SummaryCardContent(
            id: "charge-\(chargeID)",
            title: resolvedAddress(detail) ?? locale.appString(figures.kind.title),
            subtitle: SummaryCardContent.subtitle(car: environment.selectedVehicle?.name, date: detail.startDate?.value),
            figures: [
                figure("Energy added", ValueFormatting.number(detail.chargeEnergyAdded, unit: "kWh")),
                levels(figures.startLevel, figures.endLevel).map { figure("Battery", $0) },
                figures.peakPower.map { figure("Peak power", ValueFormatting.number($0, unit: "kW", digits: 0)) },
                figures.cost.map { figure("Cost", ValueFormatting.chargeCost($0)) }
                    ?? figure("Duration", ValueFormatting.duration(minutes: detail.durationMin))
            ].compactMap { $0 },
            picture: .curve(detail.curvePoints(limit: 120).compactMap(\.power), figures.kind.tone)
        )
    }

    private func resolvedAddress(_ detail: ChargeDetailDTO) -> String? {
        detail.address?.nilIfEmpty
            ?? summaryAddress?.nilIfEmpty
            ?? environment.cachedPlaceName(for: detail.reportedCoordinate ?? summaryCoordinate)
    }

    private func refreshSummaryLocation() {
        guard let profile = environment.selectedProfile, let vehicle = environment.selectedVehicle,
              let record = ChargeRepository(context: context).record(serverID: profile.id, carID: vehicle.id, chargeID: chargeID) else { return }
        summaryAddress = record.address
        summaryCoordinate = record.reportedCoordinate
    }

    private func load() async {
        guard let profile = environment.selectedProfile, let vehicle = environment.selectedVehicle else { return }
        let repository = ChargeRepository(context: context)
        if let record = repository.record(serverID: profile.id, carID: vehicle.id, chargeID: chargeID) {
            summaryAddress = record.address
            summaryCoordinate = record.reportedCoordinate
            environment.enqueueMissingPlaceName(serverAddress: record.address, coordinate: record.reportedCoordinate)
        }
        do {
            let loaded = try await repository.detail(
                client: environment.client(for: profile), serverID: profile.id, carID: vehicle.id, chargeID: chargeID
            )
            guard !Task.isCancelled else { return }
            charts = loaded.charts()
            detail = loaded
            errorMessage = nil
            environment.enqueueMissingPlaceName(
                serverAddress: loaded.address?.nilIfEmpty ?? summaryAddress?.nilIfEmpty,
                coordinate: loaded.reportedCoordinate ?? summaryCoordinate
            )
        } catch {
            if error is CancellationError || Task.isCancelled { return }
            errorMessage = error.userFacingMessage
        }
    }

    /// A session still going is read again once a minute while it is on screen.
    private func poll() async {
        guard scenePhase == .active, isOngoing else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled else { return }
            await load()
        }
    }
}

extension ChargeDetailDTO {
    func charts() -> [TelemetrySeries] {
        let tone = kind.tone
        return [
            TelemetrySeries(
                id: "power", title: "Power", unit: "kW", tone: tone,
                readings: chargeDetails.compactMap { point in point.date?.value.map { ($0, point.chargerDetails?.chargerPower) } }
            ),
            TelemetrySeries(
                id: "battery", title: "Battery level", unit: "%", tone: .charge, baseline: .focused,
                readings: chargeDetails.compactMap { point in point.date?.value.map { ($0, point.batteryLevel.map(Double.init)) } }
            ),
            TelemetrySeries(
                id: "voltage", title: "Voltage", unit: "V", tone: .live, baseline: .focused,
                readings: whileDelivering(\.chargerVoltage)
            ),
            TelemetrySeries(
                id: "current", title: "Current", unit: "A", tone: .neutral,
                readings: whileDelivering(\.chargerActualCurrent)
            )
        ]
    }
}
