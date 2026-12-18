import Foundation
import SwiftData
import XCTest
@testable import Kilowise

/// The demo is written afresh every time it is opened, over what it wrote last
/// time. In a store on disk, as the app has, and not only in an empty one.
@MainActor
final class DemoReseedTests: XCTestCase {
    private struct KeychainUnavailable: Error {}

    /// Making a client reads the keychain, which may refuse. Nothing that is
    /// stored on the phone may depend on it.
    private func noClient() throws -> any VehicleDataAPI { throw KeychainUnavailable() }

    func testEveryDriveAndChargeOpensEveryTimeWithoutAClient() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "demo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let profile = DemoExperience.profileID

        for _ in 1...3 {
            let container = try TestSupport.container(at: folder.appending(path: "store.sqlite"))
            let context = container.mainContext
            DemoExperience.seed(in: context)

            let drives = DriveRepository(context: context)
            let driven = drives.cached(serverID: profile, carID: 1, limit: nil)
            XCTAssertFalse(driven.isEmpty)
            for record in driven {
                let detail = try await drives.detail(client: self.noClient(), serverID: profile, carID: 1, driveID: record.driveID)
                XCTAssertFalse(detail.drive.driveDetails.isEmpty)
            }

            let charges = ChargeRepository(context: context)
            let charged = charges.cached(serverID: profile, carID: 1, limit: nil)
            XCTAssertFalse(charged.isEmpty)
            for record in charged {
                let detail = try await charges.detail(client: self.noClient(), serverID: profile, carID: 1, chargeID: record.chargeID)
                XCTAssertFalse(detail.chargeDetails.isEmpty)
            }
        }
    }

    func testADriveThatIsNotStoredSaysWhyItCannotBeFetched() async throws {
        // Held on to: a context does not keep its container alive.
        let container = try TestSupport.container()
        let drives = DriveRepository(context: container.mainContext)
        do {
            _ = try await drives.detail(client: self.noClient(), serverID: UUID(), carID: 1, driveID: 1)
            XCTFail("There was nothing to open")
        } catch {
            XCTAssertTrue(error is KeychainUnavailable)
        }
        withExtendedLifetime(container) {}
    }
}
