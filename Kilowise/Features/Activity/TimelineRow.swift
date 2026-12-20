import SwiftUI

/// "78% → 64%", when both ends are known.
func levels(_ start: Int?, _ end: Int?) -> String? {
    guard let start, let end else { return nil }
    return "\(start)% → \(end)%"
}

func line(_ parts: [String?]) -> String {
    parts.compactMap { $0 }.joined(separator: " · ")
}

extension ChargeKind {
    var title: String { self == .fast ? "DC fast charging" : "AC charging" }
    var symbol: String { self == .fast ? "bolt.fill" : "powerplug.fill" }
    var tone: Tone { self == .fast ? .fast : .charge }
}

struct TimelineRow: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var size
    let row: BatteryTimeline.Row
    let scale: BatteryTimeline.Scale
    let selected: Bool
    let open: () -> Void

    private var event: LatestActivity { row.event }
    private var tone: Tone {
        switch event {
        case .drive: .live
        case .charge(let c): c.kind.tone
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Button(action: open) {
                HStack(spacing: 10) {
                    if !size.isAccessibilitySize { stroke(event.levels.end, event.levels.start) }
                    AdaptiveRow(spacing: 6) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(place).textRole(.title).foregroundStyle(DS.textPrimary)
                                .lineLimit(size.isAccessibilitySize ? nil : 2)
                            Text(details).textRole(.caption).foregroundStyle(DS.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: size.isAccessibilitySize ? .leading : .trailing, spacing: 4) {
                            Text(amount).textRole(.title).foregroundStyle(tone.text)
                            if let percent = levels(event.levels.start, event.levels.end) {
                                Text(percent).textRole(.caption).foregroundStyle(DS.textSecondary)
                            }
                        }
                        .layoutPriority(1)
                    }
                    .padding(.vertical, 11)
                }
                .multilineTextAlignment(.leading)
                .frame(minHeight: 60)
                .contentShape(.rect)
                .background(selected ? tone.wash : Color.clear)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            .buttonStyle(TapOnlyButtonStyle())
            .accessibilityIdentifier(event.rowID)
            if let minutes = row.parkedMinutes {
                HStack(spacing: 10) {
                    if !size.isAccessibilitySize { stroke(event.levels.start, row.previousLevel, dashed: true) }
                    if minutes > 0 {
                        Text(locale.appFormat("Parked for %@", ValueFormatting.duration(minutes: minutes)))
                            .textRole(.micro).foregroundStyle(DS.textSecondary).padding(.vertical, 3)
                    }
                    Hairline()
                }
                .frame(minHeight: 6)
            }
        }
    }

    private func stroke(_ top: Int?, _ bottom: Int?, dashed: Bool = false) -> some View {
        Canvas { context, size in
            guard let a = scale.position(top), let b = scale.position(bottom) else { return }
            let from = CGPoint(x: 3 + a * (size.width - 6), y: 0)
            let to = CGPoint(x: 3 + b * (size.width - 6), y: size.height)
            var path = Path()
            path.move(to: from)
            path.addLine(to: to)
            context.stroke(path, with: .color(dashed ? DS.textTertiary : tone.fill),
                           style: StrokeStyle(lineWidth: dashed ? 1.5 : 3, lineCap: .round, dash: dashed ? [2, 4] : []))
            if !dashed {
                context.fill(Path(ellipseIn: CGRect(x: from.x - 3, y: -3, width: 6, height: 6)), with: .color(tone.fill))
            }
        }
        .frame(width: 46)
        .accessibilityHidden(true)
    }

    private var place: String {
        switch event {
        case .drive(let d): d.route(locale: locale)
        case .charge(let c): c.address ?? locale.appString("Location not reported")
        }
    }

    private var details: String {
        let time = event.start?.appFormatted(date: .omitted, time: .shortened)
        let ongoing = event.end == nil ? locale.appString("In progress") : nil
        switch event {
        case .drive(let d):
            return line([time, ongoing, d.minutes.map { ValueFormatting.duration(minutes: $0) },
                         d.efficiency.map { ValueFormatting.efficiency($0, units: environment.statusUnits, digits: 0) }])
        case .charge(let c):
            return line([time, ongoing, locale.appString(c.kind.title), c.minutes.map { ValueFormatting.duration(minutes: $0) },
                         c.cost.map { ValueFormatting.currency($0) }])
        }
    }

    private var amount: String {
        switch event {
        case .drive(let d): ValueFormatting.distance(d.distance, units: environment.statusUnits)
        case .charge(let c): c.energyAdded.map { "+" + ValueFormatting.energy($0) } ?? "—"
        }
    }
}
