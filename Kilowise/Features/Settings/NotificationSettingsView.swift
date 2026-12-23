import SwiftUI

struct NotificationSettingsView: View {
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @AppStorage(IntelligenceNotificationKeys.enabled) private var isEnabled = false
    @AppStorage(IntelligenceNotificationKeys.lowBattery) private var lowBattery = true
    @AppStorage(IntelligenceNotificationKeys.chargeComplete) private var chargeComplete = true
    @AppStorage(IntelligenceNotificationKeys.anomalies) private var anomalies = true
    @AppStorage(IntelligenceNotificationKeys.softwareUpdates) private var softwareUpdates = true
    @AppStorage(IntelligenceNotificationKeys.lowBatteryThreshold) private var lowBatteryThreshold = 20
    @State private var authorization: IntelligenceNotificationAuthorization = .notDetermined
    @State private var message: Message?

    private struct Message { let text: String; let isFailure: Bool }

    var body: some View {
        SettingsPage {
            Section {
                toggle("Notifications", symbol: "bell.badge.fill", isOn: $isEnabled)
                    .onChange(of: isEnabled) { _, isOn in
                        if isOn { Task { await requestPermission() } } else { cancelPending() }
                    }
                    .accessibilityIdentifier("notifications-enabled")
                DetailRow(title: "Permission", value: authorizationLabel)
                if authorization == .denied, let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                    Button { openURL(settingsURL) } label: {
                        HStack(spacing: 8) {
                            SettingsLabel(title: "Open System Settings", symbol: "gear", tone: .live)
                            DisclosureChevron()
                        }
                    }
                    .accessibilityIdentifier("notifications-open-settings")
                }
                if let message {
                    SettingsMessage(
                        text: message.text, tone: message.isFailure ? .alert : .neutral,
                        symbol: message.isFailure ? "exclamationmark.triangle.fill" : nil
                    )
                }
            } footer: {
                SettingsNote("Alerts are created on this device.")
            }

            Section {
                toggle("Low battery", symbol: "battery.25percent", isOn: $lowBattery)
                Stepper(value: $lowBatteryThreshold, in: 10...40, step: 5) {
                    Text(locale.appFormat("Warn below %@%%", "\(lowBatteryThreshold)")).textRole(.body)
                }
                .disabled(!lowBattery)
                toggle("Charging finished", symbol: "bolt.badge.checkmark.fill", isOn: $chargeComplete)
                    .onChange(of: chargeComplete) { _, isOn in if !isOn { cancelPending() } }
                toggle("Software updates", symbol: "arrow.down.circle", isOn: $softwareUpdates)
                toggle("Unusual readings", symbol: "exclamationmark.triangle.fill", isOn: $anomalies)
            } header: {
                Text("Tell me about")
            } footer: {
                SettingsNote("Checked on each refresh. A charging-completion alert is then scheduled to fire after the app closes.")
            }
            .disabled(!isEnabled)

            Section {
                Button { Task { await sendTest() } } label: {
                    SettingsLabel(title: "Send test notification", symbol: "bell.and.waves.left.and.right.fill")
                }
                .disabled(!isEnabled || authorization != .authorized)
            }
        }
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .task { authorization = await IntelligenceNotificationService.shared.authorization() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task {
                authorization = await IntelligenceNotificationService.shared.authorization()
                if authorization == .authorized, message?.isFailure == true { message = nil }
            }
        }
        .accessibilityIdentifier("notification-settings-screen")
    }

    private func toggle(_ title: String, symbol: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { SettingsLabel(title: title, symbol: symbol) }.tint(Tone.live.fill)
    }

    private var authorizationLabel: String {
        switch authorization {
        case .authorized: "Allowed"
        case .denied: "Blocked in system settings"
        case .notDetermined: "Not requested"
        }
    }

    /// An alert already handed to the system fires however the switch is set.
    private func cancelPending() {
        Task { await IntelligenceNotificationService.shared.cancelPending() }
    }

    private func requestPermission() async {
        do {
            let isGranted = try await IntelligenceNotificationService.shared.requestAuthorization()
            authorization = isGranted ? .authorized : .denied
            guard !isGranted else {
                message = nil
                return
            }
            isEnabled = false
            message = Message(
                text: "Notifications were not allowed. You can enable them later in system Settings.", isFailure: true
            )
        } catch {
            isEnabled = false
            authorization = await IntelligenceNotificationService.shared.authorization()
            message = Message(
                text: locale.appFormat("Unable to enable notifications: %@", error.localizedDescription), isFailure: true
            )
        }
    }

    private func sendTest() async {
        do {
            try await IntelligenceNotificationService.shared.sendTestNotification()
            message = Message(text: "Test notification scheduled.", isFailure: false)
        } catch {
            message = Message(
                text: locale.appFormat("Unable to schedule a test notification: %@", error.localizedDescription),
                isFailure: true
            )
        }
    }
}
