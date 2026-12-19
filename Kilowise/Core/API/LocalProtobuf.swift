import Foundation
import SwiftProtobuf

/// Only locally generated data (demo and injected test APIs) needs an encoder.
/// The HTTP client always supplies the original single-record bytes.
enum LocalProtobuf {
    private static func micros(_ value: FlexibleDate?) -> Int64? {
        value?.value.map { Int64(($0.timeIntervalSince1970 * 1_000_000).rounded()) }
    }

    static func encode(_ drive: DriveDetailDTO, sampled: Bool = false) throws -> Data {
        var reply = KWReply()
        reply.meta.detail.mode = sampled ? "sampled" : "full"
        var d = KWDrivePayload()
        d.id = Int64(drive.driveId)
        if let v = micros(drive.startDate) { d.startDateUs = v }
        if let v = micros(drive.endDate) { d.endDateUs = v }
        if let v = drive.durationMin { d.durationMinutes = Int64(v) }
        if let v = drive.startAddress { d.start.address = v }
        if let v = drive.endAddress { d.end.address = v }
        if let v = drive.odometerDetails?.odometerStart { d.odometer.start = v }
        if let v = drive.odometerDetails?.odometerEnd { d.odometer.end = v }
        if let v = drive.odometerDetails?.odometerDistance { d.distance = v }
        if let v = drive.speedMax { d.speed.max = v }
        if let v = drive.speedAvg { d.speed.average = v }
        if let v = drive.energyConsumedNet { d.energy.used = v }
        if let v = drive.consumptionNet { d.energy.consumption = v }
        if let v = drive.ascent { d.elevation.ascent = Int64(v.rounded()) }
        if let v = drive.descent { d.elevation.descent = Int64(v.rounded()) }
        d.samplesIncluded = true
        d.samples = drive.driveDetails.map { point in
            var s = KWPositionSample()
            if let v = micros(point.date) { s.dateUs = v }
            s.latitude = point.latitude
            s.longitude = point.longitude
            if let v = point.speed { s.speed = v }
            if let v = point.power { s.power = Int64(v.rounded()) }
            if let v = point.odometer { s.odometer = v }
            if let v = point.batteryLevel { s.batteryLevel = Int64(v) }
            if let v = point.elevation { s.elevation = Int64(v.rounded()) }
            if let v = point.climateInfo?.outsideTemp { s.outsideTemperature = v }
            if let v = point.climateInfo?.insideTemp { s.insideTemperature = v }
            return s
        }
        reply.drive.drive = d
        return try reply.serializedData()
    }

    static func encode(_ charge: ChargeDetailDTO) throws -> Data {
        var reply = KWReply()
        var c = KWChargePayload()
        c.id = Int64(charge.chargeId)
        if let v = micros(charge.startDate) { c.startDateUs = v }
        if let v = micros(charge.endDate) { c.endDateUs = v }
        if let v = charge.durationMin { c.durationMinutes = Int64(v) }
        if let v = charge.address { c.location.address = v }
        if let v = charge.latitude { c.location.latitude = v }
        if let v = charge.longitude { c.location.longitude = v }
        if let v = charge.odometer { c.location.odometer = v }
        if let v = charge.chargeEnergyAdded { c.energy.added = v }
        if let v = charge.chargeEnergyUsed { c.energy.used = v }
        if let v = charge.cost { c.cost.total = v }
        if let v = charge.outsideTempAvg { c.temperature.outsideAverage = v }
        if let v = charge.batteryDetails?.startBatteryLevel { c.battery.startLevel = Int64(v) }
        if let v = charge.batteryDetails?.endBatteryLevel { c.battery.endLevel = Int64(v) }
        if let v = charge.rangeRated?.startRange { c.range.start = v }
        if let v = charge.rangeRated?.endRange { c.range.end = v }
        if let v = charge.rangeRated?.rangeDiff { c.range.added = v }
        c.samplesIncluded = true
        c.samples = charge.chargeDetails.map { point in
            var s = KWChargeSamplePayload()
            if let v = micros(point.date) { s.dateUs = v }
            if let v = point.batteryLevel { s.batteryLevel = Int64(v) }
            if let v = point.usableBatteryLevel { s.usableBatteryLevel = Int64(v) }
            if let v = point.chargeEnergyAdded { s.energyAdded = v }
            if let v = point.chargerDetails?.chargerPower { s.power = v }
            if let v = point.chargerDetails?.chargerVoltage { s.voltage = v }
            if let v = point.chargerDetails?.chargerActualCurrent { s.current = v }
            if let v = point.chargerDetails?.chargerPhases { s.phases = Int64(v) }
            if let v = point.batteryInfo?.ratedBatteryRange { s.range = v }
            if let v = point.outsideTemp { s.outsideTemperature = v }
            if let v = point.connChargeCable { s.charger.cable = v }
            if let v = point.fastChargerInfo?.fastChargerPresent { s.charger.fast = v }
            if let v = point.fastChargerInfo?.fastChargerBrand { s.charger.brand = v }
            if let v = point.fastChargerInfo?.fastChargerType { s.charger.type = v }
            return s
        }
        reply.charge.charge = c
        return try reply.serializedData()
    }

    static func track(_ segments: [[CoordinateDTO]]) throws -> Data {
        var reply = KWReply()
        reply.track.segments = segments.map { coordinates in
            var segment = KWTrackSegment()
            segment.points = coordinates.flatMap { [$0.latitude, $0.longitude] }
            return segment
        }
        return try reply.serializedData()
    }
}
