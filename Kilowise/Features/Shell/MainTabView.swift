import SwiftUI

/// Opens the settings sheet from wherever the gear is drawn.
struct PresentSettingsAction: Sendable {
    var action: @MainActor @Sendable () -> Void = {}
    @MainActor func callAsFunction() { action() }
}

private struct PresentSettingsKey: EnvironmentKey {
    static let defaultValue = PresentSettingsAction()
}

extension EnvironmentValues {
    var presentSettings: PresentSettingsAction {
        get { self[PresentSettingsKey.self] }
        set { self[PresentSettingsKey.self] = newValue }
    }
}

/// The car now, what it did, and what that adds up to.
struct MainTabView: View {
    enum Page: String, Hashable { case vehicle, activity, insights }

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @State private var page: Page
    @State private var isShowingSettings = false

    init(page: Page = .vehicle) { _page = State(initialValue: page) }

    var body: some View {
        TabView(selection: $page) {
            Tab("Vehicle", systemImage: "car.fill", value: .vehicle) { VehicleNowView() }
            Tab("Activity", systemImage: "list.bullet.rectangle.fill", value: .activity) { ActivityTabView() }
            Tab("Insights", systemImage: "chart.xyaxis.line", value: .insights) { InsightsHomeView() }
        }
        // Wide windows get a sidebar that can collapse back to a tab bar.
        .tabViewStyle(.sidebarAdaptable)
        .tint(Tone.live.text)
        .environment(\.presentSettings, PresentSettingsAction { isShowingSettings = true })
        .sheet(isPresented: $isShowingSettings) { SettingsView() }
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .active: environment.handleForegroundEntry()
            case .background: environment.handleBackgroundEntry()
            // Not backgrounded. A notification banner, the app switcher and the
            // screen dimming all pass through `.inactive` with the app still on
            // screen, and tearing the stream down for each of them left a drive
            // reconnecting fifteen times in half an hour.
            case .inactive: break
            @unknown default: break
            }
        }
    }
}

/// The root of a tab: the switcher where the navigation bar would be, and a
/// navigation bar of its own for everything pushed on top.
struct RootPage<Content: View>: View {
    @Environment(AppEnvironment.self) private var environment
    @Binding var path: NavigationPath
    @ViewBuilder let content: Content

    init(path: Binding<NavigationPath>, @ViewBuilder content: () -> Content) {
        _path = path
        self.content = content()
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if environment.vehicles.isEmpty {
                    EmptyState(
                        title: "No vehicles",
                        message: "No synchronized vehicles are available for this server.",
                        symbol: "car.side"
                    )
                    .frame(maxHeight: .infinity)
                } else {
                    content
                }
            }
            .pageCanvas()
            .safeAreaInset(edge: .top, spacing: 0) { VehicleSwitcherBar() }
            .toolbar(.hidden, for: .navigationBar)
        }
        // What is open belongs to the car it was opened from.
        .onChange(of: environment.selectedCar) { path = NavigationPath() }
    }
}
