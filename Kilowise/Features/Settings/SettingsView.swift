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
    @AppStorage(IntelligenceNotificationKeys.enabled) private var notificationsEnabled = false

    @State private var path = NavigationPath()
    @State private var isAddingServer = false
    @State private var confirmsDemo = false
    @State private var confirmsErase = false
    @State private var showsUnlockConfirmation = false
    @State private var isWorking = false
    @State private var versionTaps = VersionTapCounter()

    enum Destination: Hashable {
        case vehicle, servers, historySync, liveCharts, notifications, about, privacy, diagnostics
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                header
                SettingsPage {
                    if environment.isDemoMode { demoSection }
                    vehicleSection
                    appearanceSection
                    aboutSection
                    versionSection
                    if !environment.isDemoMode { dataSection }
                }
                .listStyle(.insetGrouped)
                .listSectionSpacing(.custom(16))
                .contentMargins(.top, 8, for: .scrollContent)
                .environment(\.defaultMinListRowHeight, 50)
                .accessibilityIdentifier("settings-screen")
            }
            .pageCanvas()
            .navigationTitle("Settings")
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Destination.self) { destination in
                switch destination {
                case .vehicle: VehicleArchiveView()
                case .servers: ServerListView()
                case .historySync: HistorySyncView()
                case .liveCharts: LiveChartSettingsView()
                case .notifications: NotificationSettingsView()
                case .about: AboutView()
                case .privacy: PrivacyView()
                case .diagnostics: DiagnosticsView()
                }
            }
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

    private var header: some View {
        HStack(spacing: 12) {
            Headline(lead: locale.appString("Settings"), role: .pageTitle)
            Button { dismiss() } label: {
                Text("Done")
                    .textRole(.title)
                    .foregroundStyle(DS.textPrimary)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 44)
                    .modifier(ShellSurface(shape: .capsule))
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityIdentifier("dismiss-button")
        }
        // Keep room for the scrolling list below this fixed header.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.horizontal, DS.pagePadding)
        .padding(.top, 20)
        .padding(.bottom, 8)
        .readableColumn()
        .zIndex(1)
    }

    // MARK: - Groups

    private func sectionTitle(_ title: String) -> some View {
        Text(locale.appString(title))
            .textCase(nil)
            .textRole(.caption)
            .foregroundStyle(DS.textSecondary)
    }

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
            sectionTitle("Demo")
        }
    }

    private var vehicleSection: some View {
        Section {
            NavigationLink(value: Destination.vehicle) {
                SettingsLabel(
                    title: "Vehicle profile", symbol: "car",
                    detail: line([
                        environment.selectedVehicle?.name?.nilIfEmpty,
                        TeslaModelNaming.displayName(environment.selectedVehicle?.model)
                    ])
                )
            }
            .disabled(environment.selectedVehicle == nil)
            .accessibilityIdentifier("vehicle-archive")
            if !environment.isDemoMode {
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
            }
            NavigationLink(value: Destination.notifications) {
                SettingsLabel(title: "Notifications", symbol: "bell.badge", detail: notificationsEnabled ? "On" : "Off")
            }
            .accessibilityIdentifier("notification-settings")
        } header: {
            sectionTitle("Vehicle & data")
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
            NavigationLink(value: Destination.liveCharts) {
                SettingsLabel(title: "Live charts", symbol: "chart.xyaxis.line")
            }
            .accessibilityIdentifier("live-charts-settings")
        } header: {
            sectionTitle("Look & units")
        } footer: {
            SettingsNote(
                environment.unitPreference == .automatic
                    ? "Units follow the vehicle's own setting."
                    : "Converted for display; the car's own setting is unchanged."
            )
        }
    }

    private var aboutSection: some View {
        Section {
            if !environment.isDemoMode {
                Button { confirmsDemo = true } label: {
                    SettingsLabel(title: "Explore demo data", symbol: "play.circle", detail: "Your servers stay saved.")
                }
                .accessibilityIdentifier("enter-demo-settings")
            }
            NavigationLink(value: Destination.privacy) {
                SettingsLabel(title: "Privacy", symbol: "hand.raised")
            }
            .accessibilityIdentifier("privacy-settings")
            NavigationLink(value: Destination.about) {
                SettingsLabel(title: "About Kilowise", symbol: "info.circle")
            }
            .accessibilityIdentifier("about-settings")
        } header: {
            sectionTitle("About")
        }
    }

    private var dataSection: some View {
        Section {
            Button(role: .destructive) { confirmsErase = true } label: {
                SettingsLabel(title: "Erase all data and start over", symbol: "trash", tone: .alert)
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
                    SettingsLabel(title: "Debug", symbol: "ladybug", tone: .neutral)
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
