import SwiftUI

/// Which tyre readings to show, how old they are, and what the car said of them.
///
/// Separate from the view because the rules are the whole point: a sleeping car
/// reports zero at every corner, and "the car did not say" is not "fine".
struct TyreSnapshot: Equatable {
    struct Corner: Equatable, Identifiable {
        let corner: TyreCorner
        /// In the unit the owner reads. Nil when there was no reading.
        let pressure: Double?
        let warns: Bool
        var id: String { corner.id }
    }

    enum Verdict: Equatable {
        /// Every corner was reported, and none of them flagged.
        case fine
        case warning([TyreCorner])
        /// At least one corner is unaccounted for, so nothing is claimed.
        case unstated
    }

    let corners: [Corner]
    let verdict: Verdict
    let unit: String
    /// False when these are the readings from before the car fell asleep.
    let isCurrent: Bool
    let readAt: Date?

    /// Nil when neither the current status nor the last one taken awake has a
    /// reading, which the page says in words.
    init?(
        current: TPMSDTO?,
        currentAt: Date?,
        lastAwake: TPMSDTO?,
        lastAwakeAt: Date?,
        units: UnitsDTO?
    ) {
        let isCurrent = current?.hasAnyReading == true
        guard let tyres = isCurrent ? current : lastAwake, tyres.hasAnyReading else { return nil }
        let units = units ?? .metricDefaults
        self.isCurrent = isCurrent
        readAt = isCurrent ? currentAt : lastAwakeAt
        unit = units.pressureSymbol
        corners = TyreCorner.allCases.map {
            Corner(corner: $0, pressure: units.displayPressure($0.pressure(tyres)), warns: $0.warns(tyres))
        }
        let flagged = TyreCorner.allCases.filter { $0.warns(tyres) }
        if !flagged.isEmpty {
            verdict = .warning(flagged)
        } else if TyreCorner.allCases.allSatisfy({ $0.warning(tyres) == false }) {
            verdict = .fine
        } else {
            verdict = .unstated
        }
    }

    func corner(_ corner: TyreCorner) -> Corner? { corners.first { $0.corner == corner } }

    /// "2.5–2.9 bar", or the one figure all four share. Both ends rather than an
    /// average, which would hide the wheel that is unlike the others.
    var pressureText: String? {
        let readings = corners.compactMap(\.pressure)
        guard let lowest = readings.min(), let highest = readings.max() else { return nil }
        let ends = [lowest, highest].map { CompactTyreWidget.formatted($0, unit: unit) }
        return "\(ends[0] == ends[1] ? ends[0] : ends.joined(separator: "–")) \(unit)"
    }
}

extension TyreCorner {
    var isLeft: Bool { self == .frontLeft || self == .rearLeft }
    var isFront: Bool { self == .frontLeft || self == .frontRight }
}

/// All four pressures at a glance, placed where the wheels are.
struct CompactTyreWidget: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let snapshot: TyreSnapshot?
    var showsDisclosure = true

    var body: some View {
        GlassCard(padding: 14, spacing: 8) {
            header
            if let snapshot {
                if dynamicTypeSize.isAccessibilitySize {
                    ForEach(snapshot.corners) { corner in
                        DetailRow(title: corner.corner.title, value: Self.text(corner.pressure, unit: snapshot.unit))
                    }
                } else {
                    TyreDiagram(snapshot: snapshot, height: 74)
                }
            } else {
                Text("No tyre readings yet")
                    .textRole(.body)
                    .foregroundStyle(DS.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilityText(snapshot, locale: locale))
        .accessibilityIdentifier("tyre-card")
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text("Tyres").textRole(.title).foregroundStyle(DS.textPrimary)
            if let snapshot { TyreVerdictPill(verdict: snapshot.verdict) }
            Spacer(minLength: 4)
            if let snapshot {
                Text(Self.caption(snapshot, locale: locale))
                    .textRole(.micro)
                    .foregroundStyle(DS.textTertiary)
                    .multilineTextAlignment(.trailing)
            }
            if showsDisclosure { DisclosureChevron() }
        }
    }

    static func text(_ pressure: Double?, unit: String) -> String {
        pressure.map { "\(formatted($0, unit: unit)) \(unit)" } ?? "No reading"
    }

    /// Bar wants a decimal and psi does not need more than one.
    nonisolated static func formatted(_ value: Double, unit: String) -> String {
        value.formatted(.number.precision(.fractionLength(unit == "psi" ? 0...1 : 1...2)))
    }

    static func caption(_ snapshot: TyreSnapshot, locale: Locale, now: Date = .now) -> String {
        guard let readAt = snapshot.readAt else { return snapshot.unit }
        let age = RelativeTime.short(since: readAt, now: now, locale: locale)
        return snapshot.isCurrent
            ? "\(snapshot.unit) · \(age)"
            : "\(snapshot.unit) · \(locale.appFormat("last awake %@", age))"
    }

    static func accessibilityText(_ snapshot: TyreSnapshot?, locale: Locale) -> String {
        snapshot.map { summary($0, locale: locale) } ?? locale.appString("No tyre readings yet")
    }

    static func summary(_ snapshot: TyreSnapshot, locale: Locale) -> String {
        let readings = snapshot.corners.map {
            "\(locale.appString($0.corner.title)) \(locale.appString(Self.text($0.pressure, unit: snapshot.unit)))"
        }
        return ([locale.appString("Tyres")] + readings + [TyreVerdictPill.text(snapshot.verdict, locale: locale), Self.caption(snapshot, locale: locale)])
            .compactMap { $0 }
            .joined(separator: ", ")
    }
}

/// Says what the car said: which corner is soft, that all are fine, or nothing.
struct TyreVerdictPill: View {
    @Environment(\.locale) private var locale
    let verdict: TyreSnapshot.Verdict

    nonisolated static func text(_ verdict: TyreSnapshot.Verdict, locale: Locale) -> String? {
        switch verdict {
        case .fine: locale.appString("Normal")
        case .warning(let corners):
            locale.appFormat("Low: %@", corners.map { locale.appString($0.title) }.joined(separator: ", "))
        case .unstated: nil
        }
    }

    var body: some View {
        if let text = Self.text(verdict, locale: locale) {
            let isFine = verdict == .fine
            StatusPill(
                text: text,
                symbol: isFine ? "checkmark" : "exclamationmark.triangle.fill",
                tone: isFine ? .charge : .fast
            )
        }
    }
}

/// The car from above in line art, with a reading beside each wheel.
struct TyreDiagram: View {
    @Environment(\.locale) private var locale
    let snapshot: TyreSnapshot
    var height: CGFloat = 74
    var showsLabels = false

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .trailing) {
                reading(.frontLeft)
                Spacer(minLength: 4)
                reading(.rearLeft)
            }
            .padding(.vertical, showsLabels ? 16 : 0)
            .frame(maxWidth: .infinity, alignment: .trailing)
            silhouette
            VStack(alignment: .leading) {
                reading(.frontRight)
                Spacer(minLength: 4)
                reading(.rearRight)
            }
            .padding(.vertical, showsLabels ? 16 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: height)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func reading(_ corner: TyreCorner) -> some View {
        if let reading = snapshot.corner(corner) {
            VStack(alignment: corner.isLeft ? .trailing : .leading, spacing: 2) {
                if showsLabels {
                    Text(locale.appString(corner.title))
                        .textRole(.caption)
                        .foregroundStyle(DS.textSecondary)
                        .multilineTextAlignment(corner.isLeft ? .trailing : .leading)
                }
                HStack(spacing: 4) {
                    if reading.warns {
                        Image(systemName: "exclamationmark.triangle.fill").font(.caption2)
                    }
                    Text(reading.pressure.map { CompactTyreWidget.formatted($0, unit: snapshot.unit) } ?? "—")
                        .textRole(height > 120 ? .reading : .metric)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .rollingNumber(reading.pressure)
                }
                .foregroundStyle(reading.warns ? Tone.fast.text : reading.pressure == nil ? DS.textTertiary : DS.textPrimary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(locale.appString(corner.title))
            .accessibilityValue([
                locale.appString(CompactTyreWidget.text(reading.pressure, unit: snapshot.unit)),
                reading.warns ? locale.appString("Flagged by the car") : nil
            ].compactMap { $0 }.joined(separator: ", "))
            .accessibilityIdentifier("tyre-corner-\(reading.id)")
        }
    }

    private var silhouette: some View {
        let width = height * 0.5
        return ZStack {
            ForEach(TyreCorner.allCases) { corner in
                Capsule()
                    .fill(wheelColor(corner))
                    .frame(width: max(height * 0.07, 5), height: height * 0.22)
                    .offset(
                        x: (corner.isLeft ? -1 : 1) * width * 0.5,
                        y: (corner.isFront ? -1 : 1) * height * 0.28
                    )
            }
            RoundedRectangle(cornerRadius: width * 0.4, style: .continuous)
                .fill(DS.elevated)
                .overlay {
                    RoundedRectangle(cornerRadius: width * 0.4, style: .continuous)
                        .strokeBorder(DS.textTertiary.opacity(0.6), lineWidth: 1.5)
                }
                .frame(width: width * 0.86, height: height)
            RoundedRectangle(cornerRadius: width * 0.2, style: .continuous)
                .strokeBorder(DS.textTertiary.opacity(0.45), lineWidth: 1)
                .frame(width: width * 0.56, height: height * 0.44)
                .offset(y: height * 0.04)
        }
        .frame(width: width + 10, height: height)
        .accessibilityHidden(true)
    }

    private func wheelColor(_ corner: TyreCorner) -> Color {
        guard let reading = snapshot.corner(corner) else { return DS.track }
        if reading.warns { return Tone.fast.fill }
        return reading.pressure == nil ? DS.track : DS.textSecondary
    }
}
