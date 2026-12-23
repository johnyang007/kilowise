import Foundation
import Observation

/// A server being typed in, and whether it answers.
///
/// Shared by onboarding and by "Add server", which asked the same questions in
/// two places and disagreed about what counted as an answer.
@MainActor
@Observable
final class ServerConnectionModel {
    typealias Probe = @Sendable (URL, Authentication) async throws -> ConnectionTestResult

    /// A result only speaks for the details it was obtained with, so changing any
    /// of them takes it back.
    var draft = ProfileDraft() {
        didSet {
            guard draft != oldValue else { return }
            result = nil
            errorMessage = nil
        }
    }
    private(set) var isTesting = false
    private(set) var isSaving = false
    private(set) var result: ConnectionTestResult?
    private(set) var errorMessage: String?

    var isVerified: Bool { result?.compatible == true }

    @ObservationIgnored private let probe: Probe

    init(probe: @escaping Probe = { try await ServerProbe.test(baseURL: $0, authentication: $1) }) {
        self.probe = probe
    }

    func test() async {
        guard !isTesting else { return }
        isTesting = true
        defer { isTesting = false }
        result = nil
        errorMessage = nil
        let tested = draft
        do {
            let profile = try tested.profile()
            let outcome = try await probe(profile.baseURL, tested.credentials?.authentication ?? .none)
            // Edited while the answer was on its way: it is about something else.
            guard draft == tested else { return }
            result = outcome
            if !outcome.compatible {
                errorMessage = "The server answered, but it is not a Kilowise Server."
            }
        } catch {
            guard draft == tested else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Returns whether it was saved, so a sheet closes only when there is nothing
    /// left to say.
    func save(to environment: AppEnvironment) async -> Bool {
        guard isVerified, !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        do {
            try await environment.saveProfile(draft)
            return true
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    /// Updates an existing server in place once its new details have been verified.
    func saveUpdate(for profile: ServerProfile, to environment: AppEnvironment) async -> Bool {
        guard isVerified, !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        do {
            try await environment.updateProfile(profile, with: draft)
            return true
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }
}
