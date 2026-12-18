import UserNotifications
import XCTest
@testable import Kilowise

final class UtilitiesTests: XCTestCase {
    override func setUp() {
        super.setUp()
        // These assert on English strings, and the host app carries whatever
        // language was last chosen on the device.
        AppText.locale = Locale(identifier: "en")
    }

    func testMetricFormattingAlwaysIncludesConfiguredUnits() {
        let imperial = UnitsDTO(unitOfLength: "mi", unitOfPressure: "psi", unitOfTemperature: "F")
        let metric = UnitsDTO(unitOfLength: "km", unitOfPressure: "bar", unitOfTemperature: "°C")

        XCTAssertEqual(ValueFormatting.distance(12.5, units: imperial), "12.5 mi")
        XCTAssertEqual(ValueFormatting.speed(42, units: imperial), "42 mph")
        XCTAssertEqual(ValueFormatting.temperature(68, units: imperial), "68 °F")
        XCTAssertEqual(ValueFormatting.pressure(42.1, units: imperial), "42.1 psi")
        XCTAssertEqual(ValueFormatting.efficiency(241, units: imperial), "241 Wh/mi")

        XCTAssertEqual(ValueFormatting.distance(20, units: metric), "20 km")
        XCTAssertEqual(ValueFormatting.speed(80, units: metric), "80 km/h")
        XCTAssertEqual(ValueFormatting.temperature(21.5, units: metric), "21.5 °C")
        XCTAssertEqual(ValueFormatting.pressure(2.9, units: metric), "2.9 bar")
        XCTAssertEqual(ValueFormatting.efficiency(158, units: metric), "158 Wh/km")
    }

    func testMetricFormattingUsesExplicitMetricDefaultsWhenServerUnitsAreMissing() {
        XCTAssertEqual(ValueFormatting.distance(10, units: nil), "10 km")
        XCTAssertEqual(ValueFormatting.temperature(20, units: nil), "20 °C")
        XCTAssertEqual(ValueFormatting.pressure(2.8, units: nil), "2.8 bar")
    }

    func testRouteSimplificationPreservesEndpointsAndTurn() {
        let points = [CoordinateDTO(latitude: 0, longitude: 0), CoordinateDTO(latitude: 0, longitude: 0.5), CoordinateDTO(latitude: 0, longitude: 1), CoordinateDTO(latitude: 1, longitude: 1)]
        let simplified = RouteSimplifier.simplify(points, tolerance: 0.01)
        XCTAssertEqual(simplified.first, points.first); XCTAssertEqual(simplified.last, points.last)
        XCTAssertTrue(simplified.contains(points[2])); XCTAssertLessThan(simplified.count, points.count)
    }

    func testSecretRedaction() {
        let output = SecretRedactor.redact("Authorization: Bearer abc token=xyz password=hunter2 ABCDEFGHJKLMNPRST 37.77490, -122.41940")
        XCTAssertFalse(output.contains("abc")); XCTAssertFalse(output.contains("xyz")); XCTAssertFalse(output.contains("hunter2")); XCTAssertFalse(output.contains("ABCDEFGH")); XCTAssertFalse(output.contains("37.77490"))
    }

    func testProfileValidation() throws {
        var draft = ProfileDraft(); draft.serverURL = "https://example.com///"
        XCTAssertEqual(try draft.profile().baseURL.absoluteString, "https://example.com")
        draft.serverURL = "http://example.com"; XCTAssertThrowsError(try draft.profile())
        draft.allowsLocalHTTP = true; XCTAssertNoThrow(try draft.profile())
        draft.serverURL = "http://192.168.1.2"; draft.allowsLocalHTTP = true; XCTAssertNoThrow(try draft.profile())
    }

    func testAParkedCarIsSummedUpByItsStateAndItsCharge() {
        let summary = VehicleHeroSummary(status: makeHeroStatus())
        XCTAssertEqual(summary.activity, .parked)
        XCTAssertEqual(summary.stateNoun, "Parked")
        XCTAssertEqual(summary.batteryText, "78")
        XCTAssertEqual(summary.batteryFraction, 0.78)
    }

    func testAChargingCarCarriesItsLimit() {
        let summary = VehicleHeroSummary(status: makeHeroStatus(
            batteryLevel: 45,
            pluggedIn: true,
            chargingState: "Charging",
            chargerPower: 7,
            timeToFullCharge: 1.5
        ))
        XCTAssertEqual(summary.activity, .charging)
        XCTAssertEqual(summary.stateNoun, "Charging")
        XCTAssertEqual(summary.chargeLimitFraction, 0.8)
    }

    func testAPluggedInCarSaysWhetherItHasFinished() {
        func noun(_ state: String) -> String {
            VehicleHeroSummary(status: makeHeroStatus(pluggedIn: true, chargingState: state)).stateNoun
        }
        XCTAssertEqual(noun("Complete"), "Charge complete")
        XCTAssertEqual(noun("Stopped"), "Plugged in")
    }

    func testIntelligenceNoticesWhenEnergyUseRises() {
        func drives(recentEfficiency: Double) -> [AnalyticsDriveSample] {
            (0..<32).map { index in
                AnalyticsDriveSample(
                    id: index,
                    date: Date(timeIntervalSince1970: 1_725_000_000 + Double(index) * 86_400),
                    distance: 20,
                    durationMinutes: 35,
                    energy: 4,
                    efficiency: index >= 24 ? recentEfficiency : 150,
                    destination: "Office"
                )
            }
        }
        let engine = VehicleIntelligenceEngine()
        XCTAssertEqual(engine.insights(drives: drives(recentEfficiency: 210), status: nil).map(\.id), ["efficiency-change"])
        XCTAssertTrue(engine.insights(drives: drives(recentEfficiency: 155), status: nil).isEmpty)
    }

    func testNotificationPlannerCreatesStatusAndAnomalyAlerts() {
        let preferences = IntelligenceNotificationPreferences(
            enabled: true,
            lowBattery: true,
            chargeComplete: true,
            anomalies: true,
            softwareUpdates: true,
            lowBatteryThreshold: 20
        )
        let lowBatteryStatus = makeStatus(
            batteryLevel: 15,
            pluggedIn: false,
            chargingState: "Disconnected",
            timeToFullCharge: nil,
            updateAvailable: true
        )
        let planner = IntelligenceNotificationPlanner()
        let scope = VehicleNotificationScope(serverID: UUID(), carID: 7)
        let lowBattery = planner.statusNotifications(status: lowBatteryStatus, scope: scope, vehicleName: "Nova", preferences: preferences)
        XCTAssertEqual(Set(lowBattery.map(\.id)), [scope.identifier("low-battery"), scope.identifier("software-update")])

        let chargingStatus = makeStatus(
            batteryLevel: 45,
            pluggedIn: true,
            chargingState: "Charging",
            timeToFullCharge: 1.5,
            updateAvailable: false
        )
        let charging = planner.statusNotifications(status: chargingStatus, scope: scope, vehicleName: "Nova", preferences: preferences)
        XCTAssertEqual(charging.map(\.id), [scope.identifier("charge-complete")])
        XCTAssertEqual(charging.first?.delay, 5_400)

        let insight = VehicleInsight(
            id: "efficiency-change",
            title: "Energy use is trending higher",
            message: "Recent consumption is elevated.",
            severity: .warning
        )
        XCTAssertEqual(planner.insightNotifications(insights: [insight], scope: scope, vehicleName: "Nova", preferences: preferences).count, 1)
    }

    /// The planner tests above all passed while the feature delivered nothing:
    /// they prove the right alerts are *planned*, and nothing checked that any
    /// of them is ever *shown*. Every alert here fires with the app in front,
    /// where iOS presents nothing at all unless a delegate says otherwise.
    func testForegroundNotificationsArePresentedRatherThanSwallowed() {
        let options = NotificationPresenter.foregroundPresentationOptions
        XCTAssertTrue(options.contains(.banner), "An alert that fires with the app open must still be seen.")
        XCTAssertTrue(options.contains(.sound), "Silent delivery is what the reader reported as nothing arriving.")
        XCTAssertTrue(options.contains(.list), "It should also be findable in Notification Centre afterwards.")
    }

    /// `UNUserNotificationCenter.delegate` is a weak reference, so a delegate
    /// that is merely created and assigned is deallocated on the spot and the
    /// centre is left with none — indistinguishable from never having set one.
    func testTheInstalledDelegateIsRetained() {
        let center = UNUserNotificationCenter.current()
        NotificationPresenter.install(on: center)
        XCTAssertIdentical(
            center.delegate as? NotificationPresenter,
            NotificationPresenter.shared,
            "The delegate must outlive the call that installed it."
        )
    }

    private func makeStatus(
        batteryLevel: Int,
        pluggedIn: Bool,
        chargingState: String,
        timeToFullCharge: Double?,
        updateAvailable: Bool
    ) -> VehicleStatus {
        VehicleStatus(
            displayName: "Nova",
            state: "online",
            stateSince: nil,
            odometer: nil,
            carStatus: nil,
            carDetails: nil,
            carGeodata: nil,
            carVersions: CarVersionsDTO(version: "2026.20", updateAvailable: updateAvailable, updateVersion: "2026.24"),
            drivingDetails: nil,
            climateDetails: nil,
            batteryDetails: StatusBatteryDTO(
                estBatteryRange: nil,
                ratedBatteryRange: nil,
                idealBatteryRange: nil,
                batteryLevel: batteryLevel,
                usableBatteryLevel: batteryLevel
            ),
            chargingDetails: StatusChargingDTO(
                pluggedIn: pluggedIn,
                chargingState: chargingState,
                chargeEnergyAdded: nil,
                chargeLimitSoc: 80,
                chargePortDoorOpen: pluggedIn,
                chargerActualCurrent: nil,
                chargerPhases: nil,
                chargerPower: nil,
                chargerVoltage: nil,
                scheduledChargingStartTime: nil,
                timeToFullCharge: timeToFullCharge
            ),
            tpmsDetails: nil
        )
    }

    private func makeHeroStatus(
        state: String = "online",
        shiftState: String? = nil,
        speed: Double? = 0,
        batteryLevel: Int = 78,
        pluggedIn: Bool = false,
        chargingState: String = "Disconnected",
        chargerPower: Double? = 0,
        timeToFullCharge: Double? = nil,
        locked: Bool = true,
        doorsOpen: Bool = false
    ) -> VehicleStatus {
        VehicleStatus(
            displayName: "Nova",
            state: state,
            stateSince: nil,
            odometer: 18_642,
            carStatus: CarStatusDTO(
                healthy: true,
                locked: locked,
                sentryMode: false,
                windowsOpen: false,
                doorsOpen: doorsOpen,
                trunkOpen: false,
                frunkOpen: false
            ),
            carDetails: nil,
            carGeodata: CarGeodataDTO(geofence: "Home", location: nil),
            carVersions: nil,
            drivingDetails: DrivingDetailsDTO(shiftState: shiftState, power: 0, speed: speed, heading: nil, elevation: nil),
            climateDetails: ClimateDetailsDTO(
                isClimateOn: false,
                insideTemp: 21.5,
                outsideTemp: 18,
                isPreconditioning: false,
                climateKeeperMode: "off"
            ),
            batteryDetails: StatusBatteryDTO(
                estBatteryRange: 238,
                ratedBatteryRange: 229,
                idealBatteryRange: 245,
                batteryLevel: batteryLevel,
                usableBatteryLevel: batteryLevel
            ),
            chargingDetails: StatusChargingDTO(
                pluggedIn: pluggedIn,
                chargingState: chargingState,
                chargeEnergyAdded: 0,
                chargeLimitSoc: 80,
                chargePortDoorOpen: pluggedIn,
                chargerActualCurrent: nil,
                chargerPhases: nil,
                chargerPower: chargerPower,
                chargerVoltage: nil,
                scheduledChargingStartTime: nil,
                timeToFullCharge: timeToFullCharge
            ),
            tpmsDetails: nil
        )
    }
}
