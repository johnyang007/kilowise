import SwiftUI

/// The browsers signed in to the web dashboard, and how to sign them out.
///
/// Granting access is worth nothing without a way to see and withdraw it, and a
/// dashboard left signed in on a car that has changed hands is exactly the case
/// this screen exists for. Revoking is immediate: the server drops the session, so
/// the next request that browser makes — including the live stream it is holding
/// open — is refused.
struct PairedBrowsersView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.locale) private var locale

    @State private var sessions: [WebSessionSummary] = []
    @State private var isLoading = false
    @State private var message: String?
    @State private var isPairing = false

    var body: some View {
        SettingsPage {
            if environment.selectedProfile == nil || environment.isDemoMode {
                Section {
                    SettingsMessage(
                        text: environment.isDemoMode
                            ? "Demo mode has no server to sign in to."
                            : "Connect your Tessalytics Backend to sign a browser in.",
                        symbol: "info.circle"
                    )
                }
            } else {
                Section {
                    Button { isPairing = true } label: {
                        SettingsLabel(title: "Sign in a browser", symbol: "qrcode.viewfinder")
                    }
                    .accessibilityIdentifier("paired-browsers-add")
                } footer: {
                    SettingsNote("Open the dashboard on the car's screen, then scan the code it shows. A paired browser can only read.")
                }

                Section {
                    if isLoading && sessions.isEmpty {
                        ProgressView()
                    } else if sessions.isEmpty {
                        SettingsMessage(text: "No browsers are signed in.")
                    } else {
                        ForEach(sessions, content: row)
                    }
                    if let message {
                        SettingsMessage(text: message, tone: .fast, symbol: "exclamationmark.triangle.fill")
                    }
                } header: {
                    Text("Signed in")
                } footer: {
                    // Worth saying plainly: it explains both a disappearing list
                    // and why nothing here is a long-term grant.
                    SettingsNote("Restarting the server signs every browser out.")
                }
            }
        }
        .navigationTitle("Paired browsers")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
        .sheet(isPresented: $isPairing, onDismiss: { Task { await load() } }) { WebPairingSheet() }
        .accessibilityIdentifier("paired-browsers-screen")
    }

    private func row(_ session: WebSessionSummary) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(session.label).textRole(.title).foregroundStyle(DS.textPrimary)
                if let address = session.address {
                    Text(address).textRole(.caption).foregroundStyle(DS.textSecondary)
                }
                Text(line([
                    session.lastSeenAt.map {
                        locale.appFormat("Last seen %@", $0.formatted(.relative(presentation: .named).locale(locale)))
                    },
                    session.expiresAt.map {
                        locale.appFormat("Expires %@", $0.formatted(.dateTime.month(.abbreviated).day().locale(locale)))
                    }
                ]))
                .textRole(.micro)
                .foregroundStyle(DS.textTertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            StatusPill(text: session.scope == "read" ? "Read-only" : session.scope)
        }
        .padding(.vertical, 4)
        .swipeActions { revokeButton(session) }
        .contextMenu { revokeButton(session) }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: Text("Sign out")) { Task { await revoke(session) } }
    }

    private func revokeButton(_ session: WebSessionSummary) -> some View {
        Button(role: .destructive) {
            Task { await revoke(session) }
        } label: {
            Label("Sign out", systemImage: "xmark.circle")
        }
    }

    private func load() async {
        guard let profile = environment.selectedProfile, !environment.isDemoMode else {
            sessions = []
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            sessions = try await environment.backendClient(for: profile).webSessions()
            message = nil
        } catch {
            message = error.userFacingMessage
        }
    }

    private func revoke(_ session: WebSessionSummary) async {
        guard let profile = environment.selectedProfile else { return }
        do {
            try await environment.backendClient(for: profile).revokeWebSession(id: session.id)
            // Removed locally as well as remotely: re-reading the list is a round
            // trip the person watching does not need before seeing the effect.
            sessions.removeAll { $0.id == session.id }
            message = nil
        } catch {
            message = error.userFacingMessage
        }
    }
}
