import Foundation

/// One instant of a charging session.
struct ChargeCurvePoint: Identifiable, Equatable, Sendable {
    let id: Int
    let date: Date
    let level: Double?
    let power: Double?
}

extension ChargeDetailDTO {
    /// The session's samples as curve points, thinned for drawing.
    func curvePoints(limit: Int = 160) -> [ChargeCurvePoint] {
        let raw = chargeDetails.enumerated().compactMap { index, point -> ChargeCurvePoint? in
            guard let date = point.date?.value else { return nil }
            return ChargeCurvePoint(
                id: index,
                date: date,
                level: point.batteryLevel.map(Double.init),
                power: point.chargerDetails?.chargerPower
            )
        }
        guard raw.count > limit else { return raw }
        let stride = Int((Double(raw.count) / Double(limit)).rounded(.up))
        var thinned = raw.enumerated().filter { $0.offset % stride == 0 }.map(\.element)
        if let last = raw.last, thinned.last?.id != last.id { thinned.append(last) }
        return thinned
    }
}
