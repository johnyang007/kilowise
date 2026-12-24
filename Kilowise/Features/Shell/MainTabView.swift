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
                ShellBar(page: page, isWide: isWide, onReselect: { shell.requestScrollToTop($0) }) { action }
                    .padding(.horizontal, ShellMetrics.margin)
                    .frame(maxWidth: isWide ? .infinity : 520, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: isWide ? .leading : .center)
                    .padding(.bottom, 4)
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

    /// The map and the charge fill continue behind the floating tabs.
    private var hidesFade: Bool { shell.page == .vehicle && (isWide || environment.isLiveCharging) }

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
            } label: { ShellActionLabel(symbol: "magnifyingglass", isActive: shell.hasActiveActivityFilter) }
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
            } label: { ShellActionLabel(text: locale.appString(period.title), showsChevron: true) }
                .buttonStyle(.plain)
                .accessibilityLabel("Period")
                .accessibilityValue(locale.appString(period.title))
                .accessibilityIdentifier("insights-period")
        }
    }
}

extension View {
    /// Reserve the header's measured height in this column only. The scroll
    /// view, including its refresh control, starts below it.
    func pinnedPageHeader<Header: View>(
        readableWidth: CGFloat = DS.readableWidth,
        @ViewBuilder header: () -> Header
    ) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 0, content: header)
                .padding(.horizontal, DS.pagePadding)
                .readableColumn(readableWidth)
                .fixedSize(horizontal: false, vertical: true)
                .background(DS.canvas)
                .zIndex(1)
            self
        }
    }
}

/// The root of a tab: the page itself, clear of the bar that floats over it, and
/// a navigation bar only for what is pushed on top.
struct RootPage<Content: View>: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(ShellModel.self) private var shell
    @Environment(\.presentSettings) private var presentSettings
    let page: MainTabView.Page
    /// False for a page that draws up to the top edge itself.
    var shadesStatusBar = true
    /// False for split views that apply the bar inset only to the column beneath the bar.
    var appliesBarInset = true
    @ViewBuilder let content: Content

    init(
        _ page: MainTabView.Page,
        shadesStatusBar: Bool = true,
        appliesBarInset: Bool = true,
        @ViewBuilder content: () -> Content
    ) {
        self.page = page
        self.shadesStatusBar = shadesStatusBar
        self.appliesBarInset = appliesBarInset
        self.content = content()
    }

    var body: some View {
        NavigationStack(path: shell.path(page)) {
            Group {
                if environment.vehicles.isEmpty {
                    VStack(spacing: 0) {
                        HStack {
                            Spacer(minLength: 0)
                            SettingsButton()
                        }
                        .frame(minHeight: 52)
                        .padding(.horizontal, DS.pagePadding)
                        Spacer(minLength: 0)
                        EmptyState(
                            title: "No vehicles",
                            message: "No synchronized vehicles are available for this server.",
                            symbol: "car.side"
                        )
                        HStack(spacing: 12) {
                            Button("Settings") { presentSettings() }
                                .buttonStyle(.bordered)
                                .accessibilityIdentifier("no-vehicles-settings")
                            Button("Try again") { environment.requestStatusRefresh() }
                                .buttonStyle(.bordered)
                                .accessibilityIdentifier("no-vehicles-retry")
                        }
                        .padding(.top, 12)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    content
                }
            }
            .safeAreaPadding(
                .bottom,
                (environment.vehicles.isEmpty || (appliesBarInset && !(page == .activity && shell.isSearching)))
                    ? ShellMetrics.barInset
                    : 0
            )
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
