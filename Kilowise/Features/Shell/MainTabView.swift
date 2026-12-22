import SwiftUI

/// Opens the settings sheet from wherever the button is drawn.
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
    enum Page: String, Hashable, CaseIterable {
        case vehicle, activity, insights

        var title: String {
            switch self {
            case .vehicle: "Now"
            case .activity: "Timeline"
            case .insights: "Insights"
            }
        }

        var symbol: String {
            switch self {
            case .vehicle: "car"
            case .activity: "calendar.day.timeline.left"
            case .insights: "chart.xyaxis.line"
            }
        }
    }

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @SceneStorage("insights-period") private var period = InsightsPeriod.month
    @State private var shell: ShellModel
    @State private var isShowingSettings = false
    @State private var isWide = false

    init(page: Page = .vehicle) { _shell = State(initialValue: ShellModel(page: page)) }

    var body: some View {
        @Bindable var shell = shell
        // The system's own tabs, with their bar put away: it still keeps each
        // page's place, and still tells a page when it has left the screen.
        TabView(selection: $shell.page) {
            Tab(value: Page.vehicle) { VehicleNowView().toolbar(.hidden, for: .tabBar) }
            Tab(value: Page.activity) { ActivityTabView().toolbar(.hidden, for: .tabBar) }
            Tab(value: Page.insights) { InsightsHomeView(period: $period).toolbar(.hidden, for: .tabBar) }
        }
        .overlay(alignment: .bottom) { bar(page: $shell.page) }
        .onGeometryChange(for: Bool.self) { $0.size.width >= DS.wideLayoutWidth } action: { isWide = $0 }
        .tint(Tone.live.text)
        .environment(shell)
        .environment(\.presentSettings, PresentSettingsAction { isShowingSettings = true })
        .sheet(isPresented: $isShowingSettings) { SettingsView() }
        .sheet(isPresented: $shell.isChoosingVehicle) { VehiclePickerSheet() }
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

    // MARK: - The bar

    @ViewBuilder private func bar(page: Binding<Page>) -> some View {
        ZStack(alignment: .bottom) {
            if shell.showsBar {
                ShellBar(page: page, isWide: isWide) { action }
                    .padding(.horizontal, ShellMetrics.margin)
                    .frame(maxWidth: isWide ? .infinity : 520, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: isWide ? .leading : .center)
                    .padding(.bottom, 4)
                    .background { if hidesChargeCurve { chargeFade } }
                    .background(alignment: .bottom) {
                        // Fades the page out under the bar rather than letting it
                        // run into the edge of the screen behind it.
                        LinearGradient(colors: [DS.canvas.opacity(0), DS.canvas], startPoint: .top, endPoint: .bottom)
                            .frame(height: 96)
                            .opacity(hidesFade ? 0 : 1)
                            .ignoresSafeArea(edges: .bottom)
                            .allowsHitTesting(false)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : DS.stateAnimation, value: shell.showsBar)
        .ignoresSafeArea(.keyboard)
    }

    /// A charging page is filled to its bottom edge in a colour of its own, and a
    /// wide one has a map there.
    private var hidesFade: Bool { shell.page == .vehicle && (isWide || environment.isLiveCharging) }

    private var hidesChargeCurve: Bool { shell.page == .vehicle && !isWide && environment.isLiveCharging }

    /// The page's own fill, solid behind the bar: the curve comes out from under
    /// it when the page is scrolled, rather than standing half covered.
    private var chargeFade: some View {
        ZStack {
            DS.canvas
            (environment.status?.isFastCharging == true ? Tone.fast : .charge).wash
        }
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 14)
                Color.black
            }
        }
        .padding(.top, -14)
        .ignoresSafeArea(edges: .bottom)
        .allowsHitTesting(false)
    }

    /// Another car, a place or a date, another period: whichever the page on
    /// screen is most often asked for.
    @ViewBuilder private var action: some View {
        switch shell.page {
        case .vehicle:
            if environment.vehicles.count > 1 {
                Button { shell.isChoosingVehicle = true } label: { ShellActionLabel(symbol: "arrow.left.arrow.right") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Switch vehicle")
                    .accessibilityValue(environment.selectedVehicle?.name?.nilIfEmpty ?? "Tesla")
                    .accessibilityIdentifier("vehicle-switcher-button")
            }
        case .activity:
            Button {
                withAnimation(reduceMotion ? nil : DS.stateAnimation) { shell.isSearching = true }
            } label: { ShellActionLabel(symbol: "magnifyingglass") }
                .buttonStyle(.plain)
                .accessibilityLabel("Search and filter")
                .accessibilityIdentifier("activity-search")
        case .insights:
            Menu {
                ForEach(InsightsPeriod.allCases, id: \.self) { item in
                    Button { period = item } label: {
                        if item == period {
                            Label(locale.appString(item.title), systemImage: "checkmark")
                        } else {
                            Text(locale.appString(item.title))
                        }
                    }
                    .accessibilityIdentifier("period-\(item.rawValue)")
                }
            } label: { ShellActionLabel(text: locale.appString(period.title)) }
                .buttonStyle(.plain)
                .accessibilityLabel("Period")
                .accessibilityValue(locale.appString(period.title))
                .accessibilityIdentifier("insights-period")
        }
    }
}

/// The root of a tab: the page itself, clear of the bar that floats over it, and
/// a navigation bar only for what is pushed on top.
struct RootPage<Content: View>: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(ShellModel.self) private var shell
    let page: MainTabView.Page
    /// False for a page that draws up to the top edge itself.
    var shadesStatusBar = true
    @ViewBuilder let content: Content

    init(_ page: MainTabView.Page, shadesStatusBar: Bool = true, @ViewBuilder content: () -> Content) {
        self.page = page
        self.shadesStatusBar = shadesStatusBar
        self.content = content()
    }

    var body: some View {
        NavigationStack(path: shell.path(page)) {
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
            .safeAreaPadding(.bottom, page == .activity && shell.isSearching ? 0 : ShellMetrics.barInset)
            .overlay(alignment: .top) {
                // What scrolls up must not be read through the clock.
                if shadesStatusBar {
                    DS.canvas.opacity(0.94).frame(height: 0).ignoresSafeArea(edges: .top)
                }
            }
            .pageCanvas()
            .toolbar(.hidden, for: .navigationBar)
        }
        // What is open belongs to the car it was opened from.
        .onChange(of: environment.selectedCar) { shell.paths[page] = NavigationPath() }
    }
}
