import SwiftUI

/// Everything that is set rather than read, in one sheet.
///
/// Rows push inside the sheet's own stack. The old version opened a sheet on top
/// of the sheet for each of them, which left two Done buttons and no Back.
struct SettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system
    @AppStorage(VehicleSwitcherStyle.storageKey) private var vehicleSwitcherStyle = VehicleSwitcherStyle.sheet
    @AppStorage(IntelligenceNotificationKeys.enabled) private var notificationsEnabled = false

    @State private var path = NavigationPath()
    @State private var isAddingServer = false
    @State private var confirmsDemo = false
    @State private var confirmsErase = false
    @State private var showsUnlockConfirmation = false
    @State private var isWorking = false
    @State private var versionTaps = VersionTapCounter()

    enum Destination: Hashable {
        case vehicle, servers, historySync, pairedBrowsers, liveCharts, notifications, about, privacy, diagnostics
    }

    var body: some View {
        NavigationStack(path: $path) {
            SettingsPage {
                if environment.isDemoMode { demoSection }
                vehicleSection
                if !environment.isDemoMode { serverSection }
                appearanceSection
                alertsSection
                aboutSection
                if !environment.isDemoMode { dataSection }
                versionSection
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { DismissButton() }
            }
            .navigationDestination(for: Destination.self) { destination in
                switch destination {
                case .vehicle: VehicleArchiveView()
                case .servers: ServerListView()
                case .historySync: HistorySyncView()
                case .pairedBrowsers: PairedBrowsersView()
                case .liveCharts: LiveChartSettingsView()
                case .notifications: NotificationSettingsView()
                case .about: AboutView()
                case .privacy: PrivacyView()
                case .diagnostics: DiagnosticsView()
                }
            }
            .accessibilityIdentifier("settings-screen")
        }
        .disabled(isWorking)
        .overlay { if isWorking { WorkingOverlay() } }
        .sheet(isPresented: $isAddingServer) { AddServerView() }
        .confirmationDialog("Explore generated demo data?", isPresented: $confirmsDemo, titleVisibility: .visible) {
            Button("Explore Demo") {
                environment.enterDemoMode()
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your existing server settings and credentials will remain saved.")
        }
        .confirmationDialog("Erase all data?", isPresented: $confirmsErase, titleVisibility: .visible) {
            Button("Erase Everything", role: .destructive) {
                run { await environment.eraseEverything() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Removes every server, all history, and all stored tokens. This cannot be undone.")
        }
        .alert("Debug mode is on", isPresented: $showsUnlockConfirmation) {
            Button("Open") { path.append(Destination.diagnostics) }
            Button("Later", role: .cancel) {}
        } message: {
            Text("A Debug row is now at the bottom of Settings. Turn it off from there when you are finished.")
        }
    }

    // MARK: - Groups

    private var demoSection: some View {
        Section {
            SettingsLabel(
                title: "Generated sample data", symbol: "sparkles", tone: .fast,
                detail: "Nothing here came from a real car."
            )
            Button { isAddingServer = true } label: {
                SettingsLabel(title: "Connect a real server", symbol: "server.rack")
            }
            .accessibilityIdentifier("connect-real-server")
            Button {
                run { await environment.leaveDemoMode() }
            } label: {
                SettingsLabel(title: "Leave demo", symbol: "rectangle.portrait.and.arrow.right")
            }
            .accessibilityIdentifier("leave-demo")
        } header: {
            Text("Demo")
        }
    }

    private var vehicleSection: some View {
        Section("Vehicle file") {
            NavigationLink(value: Destination.vehicle) {
                SettingsLabel(
                    title: environment.selectedVehicle?.name?.nilIfEmpty ?? "Vehicle", symbol: "car.fill",
                    detail: line([
                        TeslaModelNaming.displayName(environment.selectedVehicle?.model),
                        environment.status?.carVersions?.reportedVersion
                    ])
                )
            }
            .disabled(environment.selectedVehicle == nil)
            .accessibilityIdentifier("vehicle-archive")
        }
    }

    private var serverSection: some View {
        Section("Server & sync") {
            NavigationLink(value: Destination.servers) {
                SettingsLabel(
                    title: "Servers", symbol: "server.rack",
                    detail: environment.selectedProfile?.name ?? "No server connected"
                )
            }
            .accessibilityIdentifier("server-settings")
            NavigationLink(value: Destination.historySync) {
                SettingsLabel(
                    title: "History sync", symbol: "arrow.triangle.2.circlepath",
                    detail: HistorySyncView.summary(environment, locale: locale)
                )
            }
            .accessibilityIdentifier("history-sync-settings")
            NavigationLink(value: Destination.pairedBrowsers) {
                SettingsLabel(title: "Paired browsers", symbol: "qrcode.viewfinder", detail: "Read-only web sessions")
            }
            .accessibilityIdentifier("paired-browsers-settings")
        }
    }

    private var appearanceSection: some View {
        @Bindable var environment = environment
        return Section {
            Picker(selection: $appearance) {
                ForEach(AppAppearance.allCases) { Text(locale.appString($0.title)).tag($0) }
            } label: {
                SettingsLabel(title: "Appearance", symbol: "circle.lefthalf.filled")
            }
            .accessibilityIdentifier("appearance-picker")
            Picker(selection: $vehicleSwitcherStyle) {
                ForEach(VehicleSwitcherStyle.allCases) { Text(locale.appString($0.title)).tag($0) }
            } label: {
                SettingsLabel(title: "Vehicle switcher", symbol: "car.2.fill")
            }
            .accessibilityIdentifier("vehicle-switcher-picker")
            Picker(selection: $environment.language) {
                ForEach(AppLanguage.allCases) { Text(locale.appString($0.title)).tag($0) }
            } label: {
                SettingsLabel(title: "Language", symbol: "globe")
            }
            .accessibilityIdentifier("language-picker")
            Picker(selection: $environment.unitPreference) {
                ForEach(UnitPreference.allCases) { Text(locale.appString($0.title)).tag($0) }
            } label: {
                SettingsLabel(title: "Units", symbol: "ruler")
            }
            .accessibilityIdentifier("unit-picker")
        } header: {
            Text("Look & units")
        } footer: {
            SettingsNote(
                environment.unitPreference == .automatic
                    ? "Units follow the vehicle's own setting."
                    : "Converted for display; the car's own setting is unchanged."
            )
        }
    }

    private var alertsSection: some View {
        Section("Driving & alerts") {
            NavigationLink(value: Destination.liveCharts) {
                SettingsLabel(title: "Live charts", symbol: "chart.xyaxis.line")
            }
            .accessibilityIdentifier("live-charts-settings")
            NavigationLink(value: Destination.notifications) {
                SettingsLabel(title: "Notifications", symbol: "bell.badge.fill", detail: notificationsEnabled ? "On" : "Off")
            }
            .accessibilityIdentifier("notification-settings")
        }
    }

    private var aboutSection: some View {
        Section("About") {
            if !environment.isDemoMode {
                Button { confirmsDemo = true } label: {
                    SettingsLabel(title: "Explore demo data", symbol: "play.circle.fill", detail: "Your servers stay saved.")
                }
                .accessibilityIdentifier("enter-demo-settings")
            }
            NavigationLink(value: Destination.privacy) {
                SettingsLabel(title: "Privacy", symbol: "hand.raised.fill")
            }
            .accessibilityIdentifier("privacy-settings")
            NavigationLink(value: Destination.about) {
                SettingsLabel(title: "About Kilowise", symbol: "info.circle.fill")
            }
            .accessibilityIdentifier("about-settings")
        }
    }

    private var dataSection: some View {
        Section {
            Button(role: .destructive) { confirmsErase = true } label: {
                SettingsLabel(title: "Erase all data and start over", symbol: "trash.fill", tone: .alert)
            }
            .accessibilityIdentifier("erase-everything")
        } footer: {
            SettingsNote("Affects this device only. Your TeslaMate server keeps everything.")
        }
    }

    /// The version number, and the way in to the debug screens.
    ///
    /// Five taps rather than a switch in a menu, because this is a hatch for the
    /// one person a year who is chasing something — not a feature. The count is
    /// not shown until it is nearly there, so a stray double tap on a footer does
    /// not read as the app doing something.
    private var versionSection: some View {
        Section {
            Button(action: registerVersionTap) {
                DetailRow(title: "Version", value: Diagnostics.appVersion).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings-version")
            .accessibilityHint("Tap five times to turn on debug mode")
            if environment.diagnostics.isUnlocked {
                NavigationLink(value: Destination.diagnostics) {
                    SettingsLabel(title: "Debug", symbol: "ladybug.fill", tone: .neutral)
                }
                .accessibilityIdentifier("settings-diagnostics")
            }
        } footer: {
            if !environment.diagnostics.isUnlocked, let remaining = versionTaps.remainingWorthSaying {
                Text(remaining == 1
                    ? locale.appString("1 more tap to turn on debug mode.")
                    : locale.appFormat("%@ more taps to turn on debug mode.", "\(remaining)"))
                    .textRole(.caption)
                    .foregroundStyle(DS.textTertiary)
            }
        }
    }

    private func registerVersionTap() {
        guard !environment.diagnostics.isUnlocked else {
            path.append(Destination.diagnostics)
            return
        }
        guard versionTaps.register() else { return }
        environment.diagnostics.unlock()
        showsUnlockConfirmation = true
    }

    private func run(_ work: @escaping () async -> Void) {
        Task {
            isWorking = true
            await work()
            isWorking = false
            dismiss()
        }
    }
}

/// Counts a run of taps.
///
/// A run rather than a total: five taps spread over an afternoon are five people
/// reading the version number. The gap is measured from the previous tap and is
/// generous, because restarting the count on someone mid-run is the one failure
/// this gesture must not have — nothing on screen would explain it.
struct VersionTapCounter: Equatable {
    static let window: TimeInterval = 5

    private(set) var count = 0
    private var last: Date?

    /// How many are left, once that is an answer rather than a distraction.
    var remainingWorthSaying: Int? {
        let remaining = Diagnostics.tapsToUnlock - count
        return (1...2).contains(remaining) ? remaining : nil
    }

    /// Returns whether this tap completed the run.
    mutating func register(at now: Date = .now) -> Bool {
        if let last, now.timeIntervalSince(last) > Self.window { count = 0 }
        last = now
        count += 1
        guard count >= Diagnostics.tapsToUnlock else { return false }
        self = VersionTapCounter()
        return true
    }
}

/// Blocks a page while something that cannot be interrupted finishes.
struct WorkingOverlay: View {
    var body: some View {
        ProgressView()
            .controlSize(.large)
            .padding(24)
            .background(.regularMaterial, in: .rect(cornerRadius: DS.insetRadius, style: .continuous))
    }
}
