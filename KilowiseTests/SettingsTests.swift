import XCTest
@testable import Kilowise

@MainActor
final class ServerConnectionModelTests: XCTestCase {
    private func result(compatible: Bool = true) -> ConnectionTestResult {
        ConnectionTestResult(reachable: true, authenticated: true, compatible: compatible, vehicleCount: 2)
    }

    private func draft(_ url: String = "https://car.example") -> ProfileDraft {
        var draft = ProfileDraft()
        draft.serverURL = url
        draft.token = "token"
        return draft
    }

    func testDefaultProfileDraftUsesKilowiseServerName() {
        XCTAssertEqual(ProfileDraft().name, "My Kilowise Server")
    }

    func testAServerThatAnswersIsVerified() async {
        let answer = result()
        let model = ServerConnectionModel { _, _ in answer }
        model.draft = draft()
        await model.test()
        XCTAssertTrue(model.isVerified)
        XCTAssertNil(model.errorMessage)
        XCTAssertFalse(model.isTesting)
    }

    /// The old form kept "Connection verified" on screen, and Save enabled, after
    /// the address it was about had been edited.
    func testEditingTheDetailsTakesTheAnswerBack() async {
        let answer = result()
        let model = ServerConnectionModel { _, _ in answer }
        model.draft = draft()
        await model.test()
        model.draft.serverURL = "https://other.example"
        XCTAssertFalse(model.isVerified)
    }

    func testAnAnswerAboutOlderDetailsIsDropped() async {
        let answer = result()
        let model = ServerConnectionModel { _, _ in
            try await Task.sleep(for: .milliseconds(80))
            return answer
        }
        model.draft = draft()
        let test = Task { await model.test() }
        try? await Task.sleep(for: .milliseconds(20))
        model.draft.serverURL = "https://other.example"
        await test.value
        XCTAssertNil(model.result)
        XCTAssertFalse(model.isTesting)
    }

    func testSomethingElseAtThatAddressIsNotAccepted() async {
        let answer = result(compatible: false)
        let model = ServerConnectionModel { _, _ in answer }
        model.draft = draft()
        await model.test()
        XCTAssertFalse(model.isVerified)
        XCTAssertNotNil(model.errorMessage)
    }

    func testAnAddressThatIsNotOneIsReportedWithoutAskingAnybody() async {
        let model = ServerConnectionModel { _, _ in
            XCTFail("Nothing to contact")
            throw ClientError.invalidConfiguration
        }
        model.draft = draft("not a url")
        await model.test()
        XCTAssertNotNil(model.errorMessage)
    }
}

final class SpecificationDraftTests: XCTestCase {
    private let kilometres = UnitsDTO.metricDefaults
    private var miles: UnitsDTO { kilometres.with(preference: .imperial) }

    /// The field was labelled in miles while holding kilometres.
    func testTheRangeIsShownInTheUnitItIsLabelledWith() {
        let draft = SpecificationDraft(stored: .init(capacityNew: nil, maxRangeNew: 500), units: miles)
        XCTAssertEqual(draft.range, "311")
    }

    func testATypedRangeIsStoredInTheServersUnit() throws {
        var draft = SpecificationDraft(stored: .empty, units: miles)
        draft.range = "311"
        XCTAssertEqual(try XCTUnwrap(draft.specification.maxRangeNew), 500.5, accuracy: 0.1)
    }

    /// 500 km reads as 311 mi, and 311 mi is 500.5 km. Changing the capacity must
    /// not move the range by half a kilometre.
    func testAnUntouchedFieldKeepsItsExactFigure() {
        let stored = VehicleSpecification(capacityNew: 78.84, maxRangeNew: 500)
        var draft = SpecificationDraft(stored: stored, units: miles)
        XCTAssertFalse(draft.hasChanges)
        draft.capacity = "80"
        XCTAssertTrue(draft.hasChanges)
        XCTAssertEqual(draft.specification, VehicleSpecification(capacityNew: 80, maxRangeNew: 500))
        draft.range = "320"
        XCTAssertNotEqual(draft.specification.maxRangeNew, 500)
    }

    func testClearingAFieldClearsIt() {
        var draft = SpecificationDraft(stored: .init(capacityNew: 78, maxRangeNew: 500), units: kilometres)
        draft.capacity = ""
        XCTAssertNil(draft.specification.capacityNew)
        XCTAssertFalse(draft.rejectsCapacity)
        XCTAssertTrue(draft.hasChanges)
    }

    func testNonsenseIsRejectedRatherThanStored() {
        var draft = SpecificationDraft(stored: .empty, units: kilometres)
        draft.capacity = "4000"
        draft.range = "abc"
        XCTAssertTrue(draft.rejectsCapacity)
        XCTAssertTrue(draft.rejectsRange)
    }

    func testACommaIsADecimalPoint() {
        var draft = SpecificationDraft(stored: .empty, units: kilometres)
        draft.capacity = "78,8"
        XCTAssertEqual(draft.specification.capacityNew, 78.8)
    }

    func testADistanceConvertsThereAndBack() throws {
        for units in [kilometres, miles, UnitsDTO(unitOfLength: "mi", unitOfPressure: "psi", unitOfTemperature: "F").with(preference: .metric)] {
            let there = try XCTUnwrap(units.displayDistance(432.1))
            XCTAssertEqual(try XCTUnwrap(units.sourceDistance(fromDisplayed: there)), 432.1, accuracy: 0.0001)
        }
    }
}

final class VersionTapCounterTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    func testFiveTapsInARunUnlock() {
        var counter = VersionTapCounter()
        let answers = (0..<5).map { counter.register(at: start.addingTimeInterval(Double($0) * 4)) }
        XCTAssertEqual(answers, [false, false, false, false, true])
        XCTAssertEqual(counter, VersionTapCounter())
    }

    func testAPauseStartsTheCountAgain() {
        var counter = VersionTapCounter()
        for tap in 0..<4 { _ = counter.register(at: start.addingTimeInterval(Double(tap))) }
        XCTAssertEqual(counter.remainingWorthSaying, 1)
        XCTAssertFalse(counter.register(at: start.addingTimeInterval(60)))
        XCTAssertEqual(counter.count, 1)
        XCTAssertNil(counter.remainingWorthSaying)
    }
}

final class AppAppearanceTests: XCTestCase {
    /// Stored by raw value, so renaming a case would silently reset the choice.
    func testTheStoredValuesAreFixed() {
        XCTAssertEqual(AppAppearance.allCases.map(\.rawValue), ["system", "light", "dark"])
        XCTAssertEqual(AppAppearance.system.interfaceStyle, .unspecified)
    }
}

final class VehicleSwitcherStyleTests: XCTestCase {
    /// Stored by raw value, so renaming a case would silently reset the choice.
    func testTheStoredValuesAreFixed() {
        XCTAssertEqual(VehicleSwitcherStyle.allCases.map(\.rawValue), ["sheet", "tabs"])
    }
}
