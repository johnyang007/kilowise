import Foundation

// The same typed projections are used for HTTP, live frames and persisted details.
// Always test field presence before reading an optional scalar. In particular
// an absent lock sensor must not become an unlocked vehicle.
extension FlexibleDate {
    init(microseconds: Int64) {
        self.init(Date(timeIntervalSince1970: Double(microseconds) / 1_000_000))
    }
}

extension KWUnitsBody {
    var model: BackendUnits {
        .init(
            length: length,
            temperature: temperature,
            pressure: pressure,
            range: range
        )
    }
}

extension KWPageMeta {
    var model: BackendPage {
        .init(
            limit: Int(limit),
            returned: Int(returned),
            hasMore: hasMore_p,
            next: hasNext ? next : nil
        )
    }
}

extension KWFreshnessMeta {
    var model: BackendFreshness {
        .init(
            observedAt: hasObservedAtUs ? FlexibleDate(microseconds: observedAtUs) : nil,
            ageSeconds: hasAgeSeconds ? ageSeconds : nil,
            stale: stale
        )
    }
}

extension KWLiveMeta {
    var model: BackendLiveMeta {
        .init(
            available: available,
            connected: connected,
            reason: hasReason ? reason : nil
        )
    }
}

extension KWDetailMeta {
    var model: BackendDetailMeta {
        .init(
            mode: mode
        )
    }
}

extension KWMeta {
    var model: BackendMeta {
        .init(
            generatedAt: FlexibleDate(microseconds: generatedAtUs),
            source: source,
            units: hasUnits ? units.model : nil,
            page: hasPage ? page.model : nil,
            freshness: hasFreshness ? freshness.model : nil,
            live: hasLive ? live.model : nil,
            detail: hasDetail ? detail.model : nil,
            missing: missing.map(Int.init)
        )
    }
}

extension KWLiveStateCapability {
    var model: BackendCapabilities.Details.LiveState {
        .init(
            enabled: enabled,
            connected: connected
        )
    }
}

extension KWLiveStreamCap {
    var model: BackendCapabilities.Details.LiveStream {
        .init(
            modes: modes,
            adaptive: adaptive
        )
    }
}

extension KWDriveDetailCap {
    var model: BackendCapabilities.Details.DriveDetail {
        .init(
            modes: modes,
            batchLimit: Int(batchLimit)
        )
    }
}

extension KWDiscoverCapabilities {
    var model: BackendCapabilities.Details {
        .init(
            resources: resources,
            liveState: hasLiveState ? liveState.model : nil,
            liveStream: hasLiveStream ? liveStream.model : nil,
            units: units,
            driveDetail: hasDriveDetail ? driveDetail.model : nil
        )
    }
}

extension KWDiscoverData {
    var model: BackendCapabilities {
        .init(
            service: service,
            version: version,
            capabilities: hasCapabilities ? capabilities.model : nil
        )
    }
}

extension KWVehicleCoverage {
    var model: BackendVehicle.Coverage {
        .init(
            drives: Int(drives),
            charges: Int(charges),
            updates: Int(updates),
            positions: Int(positions),
            odometer: hasOdometer ? odometer : nil
        )
    }
}

extension KWVehiclePayload {
    var backendVehicle: BackendVehicle {
        .init(
            id: Int(id),
            name: hasName ? name : nil,
            model: hasModel ? model : nil,
            modelName: hasModelName ? modelName : nil,
            trim: hasTrim ? trim : nil,
            vin: hasVin ? vin : nil,
            ratedConsumption: hasRatedConsumption ? ratedConsumption : nil,
            coverage: hasCoverage ? coverage.model : nil
        )
    }
}

extension KWStateLocation {
    var model: BackendState.Location {
        .init(
            latitude: hasLatitude ? latitude : nil,
            longitude: hasLongitude ? longitude : nil,
            geofence: hasGeofence ? geofence : nil,
            heading: hasHeading ? heading : nil,
            elevation: hasElevation ? Double(elevation) : nil
        )
    }
}

extension KWStateBattery {
    var model: BackendState.Battery {
        .init(
            level: hasLevel ? Int(level) : nil,
            usableLevel: hasUsableLevel ? Int(usableLevel) : nil,
            buffer: hasBuffer ? Int(buffer) : nil,
            range: hasRange ? range : nil,
            rangeRated: hasRangeRated ? rangeRated : nil,
            rangeIdeal: hasRangeIdeal ? rangeIdeal : nil,
            rangeEstimated: hasRangeEstimated ? rangeEstimated : nil
        )
    }
}

extension KWStateClimate {
    var model: BackendState.Climate {
        .init(
            insideTemperature: hasInsideTemperature ? insideTemperature : nil,
            outsideTemperature: hasOutsideTemperature ? outsideTemperature : nil,
            isOn: hasIsOn ? isOn : nil,
            isPreconditioning: hasIsPreconditioning ? isPreconditioning : nil,
            keeperMode: hasKeeperMode ? keeperMode : nil
        )
    }
}

extension KWAutopilotPayload {
    var model: BackendState.Driving.Autopilot {
        .init(
            state: hasState ? state : nil,
            engaged: hasEngaged ? engaged : nil
        )
    }
}

extension KWStateDriving {
    var model: BackendState.Driving {
        .init(
            shiftState: hasShiftState ? shiftState : nil,
            speed: hasSpeed ? speed : nil,
            power: hasPower ? power : nil,
            odometer: hasOdometer ? odometer : nil,
            isUserPresent: hasIsUserPresent ? isUserPresent : nil,
            autopilot: hasAutopilot ? autopilot.model : nil
        )
    }
}

extension KWStateCharging {
    var model: BackendState.Charging {
        .init(
            pluggedIn: hasPluggedIn ? pluggedIn : nil,
            state: hasState ? state : nil,
            energyAdded: hasEnergyAdded ? energyAdded : nil,
            chargeLimit: hasChargeLimit ? chargeLimit : nil,
            power: hasPower ? power : nil,
            voltage: hasVoltage ? voltage : nil,
            current: hasCurrent ? current : nil,
            portOpen: hasPortOpen ? portOpen : nil,
            hoursToFull: hasHoursToFull ? hoursToFull : nil
        )
    }
}

extension KWStateSecurity {
    var model: BackendState.Security {
        .init(
            locked: hasLocked ? locked : nil,
            sentryMode: hasSentryMode ? sentryMode : nil,
            windowsOpen: hasWindowsOpen ? windowsOpen : nil,
            doorsOpen: hasDoorsOpen ? doorsOpen : nil,
            trunkOpen: hasTrunkOpen ? trunkOpen : nil,
            frunkOpen: hasFrunkOpen ? frunkOpen : nil
        )
    }
}

extension KWStateTyre {
    var model: BackendState.Tyres.Tyre {
        .init(
            pressure: hasPressure ? pressure : nil,
            warning: hasWarning ? warning : nil
        )
    }
}

extension KWStateTyres {
    var model: BackendState.Tyres {
        .init(
            frontLeft: hasFrontLeft ? frontLeft.model : nil,
            frontRight: hasFrontRight ? frontRight.model : nil,
            rearLeft: hasRearLeft ? rearLeft.model : nil,
            rearRight: hasRearRight ? rearRight.model : nil
        )
    }
}

extension KWStateSoftware {
    var model: BackendState.Software {
        .init(
            version: hasVersion ? version : nil,
            installedAt: hasInstalledAtUs ? FlexibleDate(microseconds: installedAtUs) : nil
        )
    }
}

extension KWStatePayload {
    private var stateSinceRawDate: FlexibleDate? {
        guard hasStateSinceRaw else { return nil }
        return FlexibleDate(FlexibleDateParser.date(from: stateSinceRaw))
    }

    var model: BackendState {
        .init(
            vehicleId: Int(vehicleID),
            state: hasState ? state : nil,
            stateSince: hasStateSinceUs ? FlexibleDate(microseconds: stateSinceUs) : stateSinceRawDate,
            name: hasName ? name : nil,
            healthy: hasHealthy ? healthy : nil,
            location: hasLocation ? location.model : nil,
            battery: hasBattery ? battery.model : nil,
            climate: hasClimate ? climate.model : nil,
            driving: hasDriving ? driving.model : nil,
            charging: hasCharging ? charging.model : nil,
            security: hasSecurity ? security.model : nil,
            tyres: hasTyres ? tyres.model : nil,
            software: hasSoftware ? software.model : nil
        )
    }
}

extension KWDriveOdometer {
    var model: BackendDrive.Window {
        .init(
            start: hasStart ? start : nil,
            end: hasEnd ? end : nil
        )
    }
}

extension KWDriveSpeed {
    var model: BackendDrive.SpeedBlock {
        .init(
            max: hasMax ? max : nil,
            average: hasAverage ? average : nil
        )
    }
}

extension KWDrivePower {
    var model: BackendDrive.PowerBlock {
        .init(
            max: hasMax ? Double(max) : nil,
            min: hasMin ? Double(min) : nil
        )
    }
}

extension KWDriveElevation {
    var model: BackendDrive.ElevationBlock {
        .init(
            ascent: hasAscent ? Double(ascent) : nil,
            descent: hasDescent ? Double(descent) : nil
        )
    }
}

extension KWDriveTemperature {
    var model: BackendDrive.TemperatureBlock {
        .init(
            outsideAverage: hasOutsideAverage ? outsideAverage : nil,
            insideAverage: hasInsideAverage ? insideAverage : nil
        )
    }
}

extension KWDriveBattery {
    var model: BackendDrive.BatteryBlock {
        .init(
            startLevel: hasStartLevel ? Int(startLevel) : nil,
            endLevel: hasEndLevel ? Int(endLevel) : nil,
            startUsableLevel: hasStartUsableLevel ? Int(startUsableLevel) : nil,
            endUsableLevel: hasEndUsableLevel ? Int(endUsableLevel) : nil
        )
    }
}

extension KWDriveRange {
    var model: BackendDrive.RangeBlock {
        .init(
            start: hasStart ? start : nil,
            end: hasEnd ? end : nil,
            consumed: hasConsumed ? consumed : nil
        )
    }
}

extension KWDriveEnergy {
    var model: BackendDrive.EnergyBlock {
        .init(
            used: hasUsed ? used : nil,
            consumption: hasConsumption ? consumption : nil
        )
    }
}

extension KWDrivePlace {
    var model: BackendDrive.Endpoint {
        .init(
            address: hasAddress ? address : nil,
            geofence: hasGeofence ? geofence : nil,
            latitude: hasLatitude ? latitude : nil,
            longitude: hasLongitude ? longitude : nil
        )
    }
}

extension KWPositionSample {
    var model: BackendPosition {
        .init(
            date: hasDateUs ? FlexibleDate(microseconds: dateUs) : nil,
            latitude: hasLatitude ? latitude : nil,
            longitude: hasLongitude ? longitude : nil,
            speed: hasSpeed ? speed : nil,
            power: hasPower ? Double(power) : nil,
            odometer: hasOdometer ? odometer : nil,
            elevation: hasElevation ? Double(elevation) : nil,
            batteryLevel: hasBatteryLevel ? Int(batteryLevel) : nil,
            usableBatteryLevel: hasUsableBatteryLevel ? Int(usableBatteryLevel) : nil,
            range: hasRange ? range : nil,
            outsideTemperature: hasOutsideTemperature ? outsideTemperature : nil,
            insideTemperature: hasInsideTemperature ? insideTemperature : nil
        )
    }
}

extension KWDrivePayload {
    var model: BackendDrive {
        .init(
            id: Int(id),
            startDate: FlexibleDate(microseconds: startDateUs),
            endDate: hasEndDateUs ? FlexibleDate(microseconds: endDateUs) : nil,
            durationMinutes: hasDurationMinutes ? Int(durationMinutes) : nil,
            distance: hasDistance ? distance : nil,
            odometer: hasOdometer ? odometer.model : nil,
            speed: hasSpeed ? speed.model : nil,
            power: hasPower ? power.model : nil,
            elevation: hasElevation ? elevation.model : nil,
            temperature: hasTemperature ? temperature.model : nil,
            battery: hasBattery ? battery.model : nil,
            range: hasRange ? range.model : nil,
            energy: hasEnergy ? energy.model : nil,
            start: hasStart ? start.model : nil,
            end: hasEnd ? end.model : nil,
            samples: samples.map(\.model)
        )
    }
}

extension KWChargeEnergy {
    var model: BackendCharge.EnergyBlock {
        .init(
            added: hasAdded ? added : nil,
            used: hasUsed ? used : nil,
            efficiency: hasEfficiency ? efficiency : nil
        )
    }
}

extension KWChargeCost {
    var model: BackendCharge.CostBlock {
        .init(
            total: hasTotal ? total : nil,
            perKwh: hasPerKwh ? perKwh : nil
        )
    }
}

extension KWChargePower {
    var model: BackendCharge.PowerBlock {
        .init(
            average: hasAverage ? average : nil
        )
    }
}

extension KWChargeBattery {
    var model: BackendCharge.BatteryBlock {
        .init(
            startLevel: hasStartLevel ? Int(startLevel) : nil,
            endLevel: hasEndLevel ? Int(endLevel) : nil
        )
    }
}

extension KWChargeRange {
    var model: BackendCharge.RangeBlock {
        .init(
            start: hasStart ? start : nil,
            end: hasEnd ? end : nil,
            added: hasAdded ? added : nil
        )
    }
}

extension KWChargeTemperature {
    var model: BackendCharge.TemperatureBlock {
        .init(
            outsideAverage: hasOutsideAverage ? outsideAverage : nil
        )
    }
}

extension KWChargeLocation {
    var model: BackendCharge.LocationBlock {
        .init(
            address: hasAddress ? address : nil,
            geofence: hasGeofence ? geofence : nil,
            latitude: hasLatitude ? latitude : nil,
            longitude: hasLongitude ? longitude : nil,
            odometer: hasOdometer ? odometer : nil
        )
    }
}

extension KWChargeSampleCharger {
    var model: BackendChargeSample.Charger {
        .init(
            fast: hasFast ? fast : nil,
            brand: hasBrand ? brand : nil,
            type: hasType ? type : nil,
            cable: hasCable ? cable : nil
        )
    }
}

extension KWChargeSamplePayload {
    var model: BackendChargeSample {
        .init(
            date: hasDateUs ? FlexibleDate(microseconds: dateUs) : nil,
            batteryLevel: hasBatteryLevel ? Int(batteryLevel) : nil,
            usableBatteryLevel: hasUsableBatteryLevel ? Int(usableBatteryLevel) : nil,
            energyAdded: hasEnergyAdded ? energyAdded : nil,
            power: hasPower ? Double(power) : nil,
            voltage: hasVoltage ? Double(voltage) : nil,
            current: hasCurrent ? Double(current) : nil,
            phases: hasPhases ? Int(phases) : nil,
            range: hasRange ? range : nil,
            outsideTemperature: hasOutsideTemperature ? outsideTemperature : nil,
            charger: hasCharger ? charger.model : nil
        )
    }
}

extension KWChargePayload {
    var model: BackendCharge {
        .init(
            id: Int(id),
            startDate: FlexibleDate(microseconds: startDateUs),
            endDate: hasEndDateUs ? FlexibleDate(microseconds: endDateUs) : nil,
            durationMinutes: hasDurationMinutes ? Int(durationMinutes) : nil,
            energy: hasEnergy ? energy.model : nil,
            cost: hasCost ? cost.model : nil,
            power: hasPower ? power.model : nil,
            battery: hasBattery ? battery.model : nil,
            range: hasRange ? range.model : nil,
            temperature: hasTemperature ? temperature.model : nil,
            location: hasLocation ? location.model : nil,
            samples: samples.map(\.model)
        )
    }
}

extension KWBatteryMetric {
    var model: BackendBattery.Block {
        .init(
            whenNew: hasWhenNew ? whenNew : nil,
            now: hasNow ? now : nil,
            lost: hasLost ? lost : nil,
            retained: hasRetained ? retained : nil
        )
    }
}

extension KWBatteryHealthPayload {
    var model: BackendBattery {
        .init(
            capacity: hasCapacity ? capacity.model : nil,
            range: hasRange ? range.model : nil,
            ratedConsumption: hasRatedConsumption ? ratedConsumption : nil,
            observations: Int(observations)
        )
    }
}

extension KWUpdatePayload {
    var model: BackendUpdate {
        .init(
            id: Int(id),
            version: hasVersion ? version : nil,
            versionFull: hasVersionFull ? versionFull : nil,
            startDate: FlexibleDate(microseconds: startDateUs),
            endDate: hasEndDateUs ? FlexibleDate(microseconds: endDateUs) : nil
        )
    }
}

extension KWSettingsUnits {
    var model: BackendUnits {
        .init(
            length: hasLength ? length : nil,
            temperature: hasTemperature ? temperature : nil,
            pressure: hasPressure ? pressure : nil,
            range: hasRange ? range : nil
        )
    }
}

extension KWSettingsPayload {
    var model: BackendSettings {
        .init(
            units: hasUnits ? units.model : nil,
            language: hasLanguage ? language : nil,
            baseUrl: hasBaseURL ? baseURL : nil,
            grafanaUrl: hasGrafanaURL ? grafanaURL : nil
        )
    }
}

extension KWTotalsDriving {
    var model: BackendTotals.Driving {
        .init(
            drives: Int(drives),
            distanceLogged: hasDistanceLogged ? distanceLogged : nil,
            odometer: hasOdometer ? odometer : nil,
            distanceUnlogged: hasDistanceUnlogged ? distanceUnlogged : nil,
            coverage: hasCoverage ? coverage : nil,
            durationMinutes: Int(durationMinutes),
            firstDriveAt: hasFirstDriveAtUs ? FlexibleDate(microseconds: firstDriveAtUs) : nil,
            lastDriveAt: hasLastDriveAtUs ? FlexibleDate(microseconds: lastDriveAtUs) : nil
        )
    }
}

extension KWTotalsCharging {
    var model: BackendTotals.Charging {
        .init(
            charges: Int(charges),
            energyAdded: hasEnergyAdded ? energyAdded : nil,
            energyUsed: hasEnergyUsed ? energyUsed : nil,
            efficiency: hasEfficiency ? efficiency : nil,
            cycles: hasCycles ? cycles : nil,
            durationMinutes: Int(durationMinutes),
            costTotal: hasCostTotal ? costTotal : nil,
            costPerKwh: hasCostPerKwh ? costPerKwh : nil,
            pricedCharges: Int(pricedCharges)
        )
    }
}

extension KWTotalsPayload {
    var model: BackendTotals {
        .init(
            driving: hasDriving ? driving.model : nil,
            charging: hasCharging ? charging.model : nil,
            updates: Int(updates)
        )
    }
}
