import SwiftUI

/// The configured servers, with somewhere to rename, switch to or remove one.
struct ServerListView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var isAdding = false

    var body: some View {
        SettingsPage {
            Section {
                ForEach(environment.profiles) { profile in
                    NavigationLink {
                        EditServerView(profile: profile)
                    } label: {
                        let isActive = environment.selectedProfile?.id == profile.id
                        SettingsLabel(
                            title: profile.name,
                            symbol: isActive ? "checkmark" : "server.rack",
                            tone: isActive ? .charge : .neutral,
                            detail: profile.baseURL.host() ?? profile.baseURL.absoluteString
                        )
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(profile.name)
                        .accessibilityValue(isActive ? "Active server" : "Not active")
                    }
                    .accessibilityIdentifier("server-row-\(profile.id.uuidString)")
                }
                Button { isAdding = true } label: {
                    SettingsLabel(title: "Add server", symbol: "plus")
                }
                .accessibilityIdentifier("add-server")
            } footer: {
                SettingsNote("Tap a server to edit, switch to, or remove it.")
            }
        }
        .navigationTitle("Servers")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isAdding) { AddServerView() }
    }
}

/// Edit, activate or remove one server.
struct EditServerView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    let profile: ServerProfile

    @State private var model = ServerConnectionModel()
    @State private var initialDraft: ProfileDraft?
    @State private var confirmsRemoval = false
    @State private var isWorking = false
    @State private var message: String?

    private var isActive: Bool { environment.selectedProfile?.id == profile.id }
    private var trimmedName: String { model.draft.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var hasNameChange: Bool { !trimmedName.isEmpty && trimmedName != profile.name }

    private var hasConnectionChanges: Bool {
        guard let initialDraft else { return false }
        var current = model.draft
        var original = initialDraft
        current.name = ""
        original.name = ""
        return current != original
    }

    private var canSave: Bool {
        guard !trimmedName.isEmpty, !model.isTesting, !model.isSaving else { return false }
        if hasConnectionChanges { return model.isVerified }
        return hasNameChange
    }

    var body: some View {
        ScrollViewReader { proxy in
            SettingsPage {
                Section {
                    TextField("Name", text: $model.draft.name)
                        .textInputAutocapitalization(.words)
                        .accessibilityIdentifier("server-name-field")
                } header: {
                    Text("Name")
                } footer: {
                    SettingsNote("A label for your own devices. The server is not contacted.")
                }

                ServerConnectionSections(model: model, includesName: false)

                if let result = model.result {
                    if result.compatible {
                        Section("Connection verified") { ConnectionChecks(result: result).padding(.vertical, 6) }
                            .id("checks")
                    } else {
                        Section { ConnectionChecks(result: result).padding(.vertical, 6) }
                            .id("checks")
                    }
                }

                if hasConnectionChanges {
                    Section {
                        Button { Task { await model.test() } } label: {
                            Text(model.isTesting ? "Testing securely…" : "Test Connection")
                        }
                        .buttonStyle(.quiet)
                        .disabled(model.isTesting || model.draft.serverURL.isEmpty)
                        .accessibilityIdentifier("test-connection")
                    }
                }

                if !isActive {
                    Section {
                        Button {
                            perform { await environment.selectProfile(profile) }
                        } label: {
                            SettingsLabel(title: "Make active", symbol: "checkmark")
                        }
                        .accessibilityIdentifier("activate-server")
                    }
                }

                Section {
                    Button(role: .destructive) { confirmsRemoval = true } label: {
                        SettingsLabel(title: "Remove this server", symbol: "trash.fill", tone: .alert)
                    }
                    .accessibilityIdentifier("remove-server")
                } footer: {
                    SettingsNote("Removes the local copy only. Your server keeps everything.")
                }

                if let message {
                    Section { SettingsMessage(text: message, tone: .alert, symbol: "exclamationmark.triangle.fill") }
                }
            }
            .onChange(of: model.isTesting) {
                if !model.isTesting {
                    proxy.scrollTo(model.errorMessage == nil ? "checks" : "connection-error", anchor: .center)
                }
            }
        }
        .onAppear {
            guard initialDraft == nil else { return }
            let loaded = environment.profileDraft(for: profile)
            initialDraft = loaded
            model.draft = loaded
        }
        .navigationTitle(profile.name)
        .navigationBarTitleDisplayMode(.inline)
        .disabled(isWorking || model.isSaving)
        .overlay { if isWorking || model.isSaving { WorkingOverlay() } }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    if hasConnectionChanges {
                        Task {
                            if await model.saveUpdate(for: profile, to: environment) { dismiss() }
                        }
                    } else {
                        perform { try environment.renameProfile(profile, to: trimmedName) }
                    }
                }
                .disabled(!canSave)
                .accessibilityIdentifier("save-profile")
            }
        }
        // Names what is being removed: "Remove" with no subject is how the wrong
        // server gets deleted.
        .confirmationDialog(
            Text(locale.appFormat("Remove %@?", profile.name)), isPresented: $confirmsRemoval, titleVisibility: .visible
        ) {
            Button("Remove Server", role: .destructive) {
                perform { try await environment.deleteProfile(profile) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Deletes this server's history and credentials from this device.")
        }
    }

    /// A silent failure here is the worst outcome: the owner believes the data is
    /// gone when it is not. So the page only closes when the work succeeded.
    private func perform(_ work: @escaping () async throws -> Void) {
        Task {
            isWorking = true
            defer { isWorking = false }
            do {
                try await work()
                dismiss()
            } catch {
                message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}

/// The questions that identify a server, as groups in a settings page.
struct ServerConnectionSections: View {
    @Environment(\.locale) private var locale
    @Bindable var model: ServerConnectionModel
    var includesName = true

    var body: some View {
        Section {
            if includesName {
                TextField("Profile name", text: $model.draft.name)
                    .textContentType(.nickname)
                    .accessibilityIdentifier("connection-name")
            }
            TextField("https://example.com", text: $model.draft.serverURL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .accessibilityIdentifier("connection-url")
            Toggle("Allow insecure HTTP", isOn: $model.draft.allowsLocalHTTP)
                .tint(Tone.live.fill)
        } header: {
            Text("Kilowise Server")
        } footer: {
            SettingsNote("The backend's address, not TeslaMate's or Grafana's. HTTPS is strongly recommended; HTTP sends tokens and vehicle data unencrypted.")
        }

        Section {
            Picker("Method", selection: $model.draft.authenticationMethod) {
                ForEach(AuthenticationMethod.allCases) { Text(locale.appString($0.title)).tag($0) }
            }
            switch model.draft.authenticationMethod {
            case .bearer:
                SecretField(title: "Bearer token", text: $model.draft.token)
            case .basic:
                TextField("Username", text: $model.draft.username)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecretField(title: "Password", text: $model.draft.password)
            case .none:
                SettingsMessage(
                    text: "Use only on a trusted network or VPN.", tone: .fast, symbol: "exclamationmark.triangle.fill"
                )
            }
        } header: {
            Text("Authentication")
        } footer: {
            SettingsNote("Credentials are kept only in the Keychain.")
        }
        .disabled(model.isTesting)

        if let message = model.errorMessage {
            Section {
                SettingsMessage(text: message, tone: .alert, symbol: "exclamationmark.triangle.fill")
                SettingsMessage(text: "Check the backend is running and reachable, and that the token is correct.")
            }
            .accessibilityIdentifier("connection-error")
            .id("connection-error")
        }
    }
}

private struct SecretField: View {
    @Environment(\.locale) private var locale
    let title: String
    @Binding var text: String
    @State private var isVisible = false

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if isVisible {
                    TextField(locale.appString(title), text: $text)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } else {
                    SecureField(locale.appString(title), text: $text)
                }
            }
            .textContentType(.password)
            Button { isVisible.toggle() } label: {
                Image(systemName: isVisible ? "eye.slash" : "eye")
                    .foregroundStyle(DS.textSecondary)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(.trailing, -10)
            .accessibilityLabel(locale.appString(isVisible ? "Hide" : "Show"))
        }
    }
}

/// What the connection test found.
struct ConnectionChecks: View {
    @Environment(\.locale) private var locale
    let result: ConnectionTestResult

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            check("Server reachable", result.reachable)
            check("Authentication accepted", result.authenticated)
            check("Kilowise Server detected", result.compatible)
            check(
                result.vehicleCount == 1
                    ? locale.appString("1 vehicle found")
                    : locale.appFormat("%@ vehicles found", "\(result.vehicleCount)"),
                result.vehicleCount > 0
            )
        }
    }

    private func check(_ title: String, _ passed: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(passed ? Tone.charge.text : Tone.alert.text)
            Text(locale.appString(title)).foregroundStyle(DS.textPrimary)
        }
        .textRole(.body)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(locale.appString(title))
        .accessibilityValue(passed ? "Passed" : "Failed")
    }
}

struct AddServerView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var model = ServerConnectionModel()

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                SettingsPage {
                    ServerConnectionSections(model: model)
                    if let result = model.result {
                        if result.compatible {
                            Section("Connection verified") { ConnectionChecks(result: result).padding(.vertical, 6) }
                                .id("checks")
                        } else {
                            Section { ConnectionChecks(result: result).padding(.vertical, 6) }
                                .id("checks")
                        }
                    }
                    Section {
                        Button { Task { await model.test() } } label: {
                            Text(model.isTesting ? "Testing securely…" : "Test Connection")
                        }
                        .buttonStyle(.quiet)
                        .disabled(model.isTesting || model.draft.serverURL.isEmpty)
                        .accessibilityIdentifier("test-connection")
                    }
                }
                .onChange(of: model.isTesting) {
                    if !model.isTesting {
                        proxy.scrollTo(model.errorMessage == nil ? "checks" : "connection-error", anchor: .center)
                    }
                }
            }
            .navigationTitle("Add server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task { if await model.save(to: environment) { dismiss() } }
                    }
                    .disabled(!model.isVerified || model.isSaving)
                    .accessibilityIdentifier("save-profile")
                }
            }
        }
        .interactiveDismissDisabled(model.isSaving)
    }
}

/// How current the downloaded history is, and the way to start it over.
struct HistorySyncView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.locale) private var locale
    @State private var confirmsResync = false
    @State private var isWorking = false

    static func summary(_ environment: AppEnvironment, locale: Locale) -> String {
        if environment.isSyncingHistory { return locale.appString("Downloading now") }
        guard let last = environment.lastHistorySync else { return locale.appString("Not downloaded yet") }
        return locale.appFormat("Updated %@", last.formatted(.relative(presentation: .named).locale(locale)))
    }

    var body: some View {
        SettingsPage {
            Section {
                DetailRow(title: "Status", value: Self.summary(environment, locale: locale))
                if let message = environment.lastError, environment.isOffline {
                    SettingsMessage(text: message, tone: .fast, symbol: "wifi.slash")
                }
            } footer: {
                SettingsNote("New drives and charges are fetched while the app is open.")
            }
            Section {
                Button { confirmsResync = true } label: {
                    SettingsLabel(title: "Re-sync history", symbol: "arrow.clockwise")
                }
                .disabled(isWorking || environment.selectedVehicle == nil)
                .accessibilityIdentifier("resync-history")
            } footer: {
                SettingsNote("Clears the cached history and downloads it again.")
            }
        }
        .navigationTitle("History sync")
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if isWorking { WorkingOverlay() } }
        .confirmationDialog("Re-sync history?", isPresented: $confirmsResync, titleVisibility: .visible) {
            Button("Re-sync") {
                Task {
                    isWorking = true
                    await environment.resyncFromScratch()
                    isWorking = false
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Clears the cached history and downloads it again.")
        }
        .accessibilityIdentifier("history-sync-screen")
    }
}
