import Foundation
import Observation
import SwiftData
import SwiftUI

@MainActor
@Observable
final class AppEnvironment {
    enum Phase: Equatable {
        case loading
        case onboarding
        /// The first sync after a server is added, with the screen showing what
        /// is being fetched. Not `ready`: a home screen whose every card reads
        /// "drive more to collect data" while the history is downloading is
        /// telling the owner something untrue about their own car.
        case preparing
        case ready
    }

    /// What the first sync is doing, for the screen that shows it.
    struct PreparationProgress: Equatable {
        enum Step: Equatable {
            case vehicles
            case status
            case history
            case battery
            case finishing

            var title: String {
                switch self {
                case .vehicles: "Finding your vehicles"
                case .status: "Reading the current status"
                case .history: "Downloading drives and charges"
                case .battery: "Modelling battery health"
                case .finishing: "Preparing your screens"
                }
            }
        }

        var step: Step = .vehicles
        var drives = 0
        var charges = 0
        /// Nil until the history leg starts. The API reports no total, so this
        /// is a count of what has arrived, never a percentage — a bar that
        /// invents a denominator is worse than an honest counter.
        var isCountingHistory = false
    }

    var phase: Phase = .loading
    var profiles: [ServerProfile] = []
    var selectedProfile: ServerProfile?
    var vehicles: [Vehicle] = []
    var selectedVehicle: Vehicle?
    /// What to key on to notice that another car is being shown.
    var selectedCar: CarIdentity? { selectedVehicle?.identity }
    var status: VehicleStatus?
    /// What the server said the car reports in.
    private(set) var serverUnits: UnitsDTO?

    /// What to show, which is the server's units carried together with the
    /// owner's choice. Everything that formats a value reads this, so the choice
    /// reaches every screen without a second argument threaded through them.
    var statusUnits: UnitsDTO? {
        get { serverUnits?.with(preference: unitPreference) }
        set { serverUnits = newValue }
    }

    /// Which units the owner asked to read.
    var unitPreference: UnitPreference = .automatic {
        didSet {
            guard unitPreference != oldValue else { return }
            userDefaults.set(unitPreference.rawValue, forKey: UnitPreference.storageKey)
            // Health, capacity and every derived total are computed in the
            // display units, so they are stale the moment this changes.
            recomputeFleetStatistics()
        }
    }
    var statusFetchedAt: Date?
    /// The last status seen while the car was awake, and when.
    ///
    /// A sleeping car reports nothing about locks, doors or cabin temperature.
    /// Answering "unknown" was honest but useless: the last known state is the
    /// thing an owner wants precisely when the car cannot be asked.
    var lastLiveStatus: VehicleStatus?
    var lastLiveStatusAt: Date?
    /// The newest reading held for each car that is not the one on screen, with
    /// the moment it was taken. The switcher states both, because only the
    /// selected car is streamed and the rest are minutes old.
    private(set) var otherVehicleStatuses: [Int: CachedVehicleStatus] = [:]
    /// Readings from the event stream, for the charts shown while driving.
    ///
    /// A rolling window, by design. The figures for the *whole* journey live in
    /// `liveDriveTotals`, because this one is pruned.
    var liveTelemetry = LiveTelemetryBuffer()
    /// Readings taken during the charge the car is on now.
    var liveChargeSession = LiveChargeSession()
    /// How the selected car fast-charges, learned from past sessions. Held in
    /// memory during a charge and written back when it ends, so a session does not
    /// touch the store on every reading.
    private(set) var chargeCurveProfile = ChargeCurveProfile()
    private var chargeCurveIsDirty = false
    /// Distance, energy and the peaks for the drive in progress.
    ///
    /// Kept apart from the buffer above, which holds about eight minutes of a
    /// streaming drive. "This drive" used to be derived from that buffer, so on a
    /// long journey it silently reported the last eight minutes under a label
    /// that said otherwise.
    private(set) var liveDriveTotals = LiveDriveTotals()
    /// The path of the drive in progress, as the server already has it.
    ///
    /// The in-memory buffer only knows what has arrived since the app opened, so a
    /// drive joined halfway through drew a single pin and no route. Fetched once
    /// per drive; the streamed positions extend it from there.
    private(set) var liveRoute: [CoordinateDTO] = []
    /// The line the live map actually draws, assembled from the two sources above.
    ///
    /// Stored rather than derived in the view. Rebuilding it on every render meant
    /// a redraw of anything on the home screen redrew the route, and the thinning
    /// it used picked a different set of points each time the buffer grew — so the
    /// line jumped on every reading instead of growing by one point. This changes
    /// only when the route does.
    private(set) var liveMapRoute = LiveRouteTrail()
    /// The position the live map draws the car at.
    ///
    /// Held here rather than read off `status` at render time. A reading that
    /// arrives without a position is a gap in what the car published, not the car
    /// disappearing — and reading it as the latter took the map out of the view
    /// tree for one frame, which tears down `MKMapView` and puts an empty map
    /// surface up in its place when it comes back. That is the flash: the card's
    /// tint, then a blank map, then the map again, several times a minute.
    private(set) var liveCoordinate: CoordinateDTO?
    /// Whether the screen should be in live driving mode.
    ///
    /// Latched off `status.isDriving` for the same reason. The screen changes
    /// shape between driving and not — a map appears, the charts appear, the
    /// backdrop changes — and rebuilding all of that for a single reading that
    /// forgot to mention the gear is a flicker, not an update. A drive ends on a
    /// reading that says so, or on the grace expiring; not on a silence.
    private(set) var isLiveDriving = false
    /// Whether the car is on a charger right now.
    private(set) var isLiveCharging = false

    /// The language the app is shown in.
    ///
    /// Applied by putting a locale in the SwiftUI environment at the root, which
    /// makes every `Text` literal and every component that reads the environment
    /// re-resolve — so the change lands immediately rather than at the next
    /// launch. Overriding `AppleLanguages` would need a restart to take effect,
    /// and a settings toggle that does nothing until you kill the app reads as
    /// broken.
    var language: AppLanguage = .system {
        didSet {
            guard language != oldValue else { return }
            userDefaults.set(language.rawValue, forKey: AppLanguage.storageKey)
            AppText.locale = languageLocale ?? .autoupdatingCurrent
        }
    }

    /// The locale to hand the interface, or `nil` to leave the phone's in place.
    var languageLocale: Locale? {
        language.locale()
    }
    private var lastDrivingReadingAt: Date?
    private var lastChargingReadingAt: Date?

    /// Where the car is, in words.
    ///
    /// Resolved on the device from the coordinate the server reports, because no
    /// server reports an address for a car between drives. Views show `placeName`,
    /// which puts the owner's own name for the place first.
    private(set) var livePlace = LivePlaceName()
    /// Fallback names for history drives and charges whose server record arrived
    /// without an address (e.g. in-progress sessions or servers without geocoding).
    private(set) var placeAddresses = PlaceAddressCache(
        resolver: GeocodedPlaceNames(),
        storageURL: PlaceAddressCache.defaultStorageURL
    )
    /// Whether the event stream is currently connected.
    var isStreamingLive = false
    /// Whether the backend's live MQTT source is connected (`meta.live.connected`).
    /// Defaults to `true` when older servers omit `meta.live`; when `false` (e.g.
    /// database-only deployments), periodic `/state` polling stays active as fallback.
    private(set) var isLiveSourceConnected = true

    /// A connected stream may be sending only heartbeats for an offline car.
    var hasLiveVehicleData: Bool {
        isStreamingLive && isLiveSourceConnected && !isOffline
            && (isLiveDriving || status?.reportsLiveTelemetry == true)
    }
    /// Why the stream is not connected, when it isn't.
    var liveStreamMessage: String?
    var isOffline = false
    var lastError: String?
    private(set) var isDemoMode = false
    /// Debug mode's log. Records nothing until it is unlocked by hand.
    let diagnostics = Diagnostics()
    /// Fleet-wide totals derived from the complete cached history.
    private(set) var fleet = FleetStatistics()
    /// Totals reported by Kilowise Server, when connected to one. Preferred
    /// over the locally summed figures because the server sees the whole history
    /// whether or not this device has paged it.
    private(set) var serverTotals: BackendTotals?
    private(set) var isSyncingHistory = false
    private(set) var preparation = PreparationProgress()
    /// Bumped whenever history is written, so views can recompute off it.
    private(set) var historyRevision = 0
    /// Paths fetched for the insights page. Not observed: the page asks for what
    /// it wants, and storing an answer must not redraw it.
    @ObservationIgnored var footprints = FootprintCache()

    private let container: ModelContainer
    /// The store the app writes through. Exposed so a test can read back what a
    /// streamed reading was supposed to have cached.
    var modelContext: ModelContext { container.mainContext }
    private let keychain: any CredentialStore
    private let transport: any HTTPTransport
    private let notifications: IntelligenceNotificationService
    private let userDefaults: UserDefaults
    @ObservationIgnored private let thumbnailPrewarmer: RouteThumbnailPrewarmer
    private var statusTask: Task<Void, Never>?
    private var pollingTarget: PollingTarget?
    private var liveStreamTask: Task<Void, Never>?
    /// The ticker behind `-ui-demo-driving-live`, and nothing else.
    private var demoDriveTask: Task<Void, Never>?
    private var demoScene: DemoScene?
    private var liveStreamTarget: StreamTarget?
    /// Whether the full-screen live map/instruments screen is currently visible
    /// and asking for the higher driving update rate (`0.5s` vs `1.0s`).
    @ObservationIgnored private var isLiveMapActive = false
    /// Last status snapshot evaluated for local status notifications, so streamed
    /// ticks do not re-schedule identical alerts.
    @ObservationIgnored private var lastNotificationFingerprint: StatusNotificationFingerprint?
    /// Overridable in tests so status-polling skip logic does not wait 30 seconds.
    @ObservationIgnored var statusPollingInterval: Duration = Cadence.statusForeground
    private var liveRouteTask: Task<Void, Never>?
    private var liveRouteKey: LiveRouteKey?
    private var liveRouteFetchedAt: Date?
    /// The last streamed reading written to the cache, and when.
    private var lastStreamedPersistAt: Date?
    private var unpersistedStreamedStatus: PendingStatusWrite?
    private var statusRefreshTask: Task<Void, Never>?
    private var statusRefreshID: UUID?
    private var historyTask: Task<Void, Never>?
    private var historyRefreshTask: Task<Void, Never>?
    private var historyRefreshID: UUID?
    private var detailPrefetchTask: Task<Void, Never>?
    private var detailPrefetchTarget: CarIdentity?
    private var detailPrefetchID: UUID?
    private var thumbnailPrewarmTask: Task<Void, Never>?
    private var thumbnailPrewarmTarget: CarIdentity?
    private var thumbnailPrewarmID: UUID?
    private var otherVehiclesReadAt: Date?
    private var otherVehiclesTask: Task<Void, Never>?

    /// Poll cadences.
    ///
    /// Live status is cheap — one request — so it runs often while the app is on
    /// screen. History is many requests and changes only when a drive or charge
    /// completes, so it runs far less often. Both stop when the app leaves the
    /// foreground; nothing polls in the background.
    enum Cadence {
        static let statusForeground: Duration = .seconds(30)
        static let history: Duration = .seconds(300)
        /// The cars not on screen: one request each, for the switcher.
        static let otherVehicles: Duration = .seconds(300)
        /// How often a streamed reading is written to the on-disk cache.
        ///
        /// Not every reading. The stream delivers two or three a second while
        /// driving, and each write is an encode plus a fetch plus a save on the
        /// main context — enough main-thread work to starve the very updates it is
        /// recording, so the app fell further behind the car the longer it drove.
        /// The cache exists so a cold launch has something to show, and for that a
        /// reading every few seconds is indistinguishable from all of them.
        static let streamedStatusPersist: TimeInterval = 5
        /// How often the drive in progress has its route re-read from the server.
        ///
        /// Fetching once per drive was not enough. The live readings were meant to
        /// extend it, so a quiet stream — or a server without one — left the route
        /// frozen where the app joined the drive while the pin carried on ahead of
        /// it, which reads as a broken or disconnected route. The server always has
        /// the whole path; asking again is one small request.
        static let liveRoute: TimeInterval = 90
    }

    /// Identifies the drive a fetched route belongs to.
    private struct LiveRouteKey: Equatable {
        let profileID: UUID
        let carID: Int
        let since: Date?
    }

    /// A streamed reading that has not been written to the cache yet.
    private struct PendingStatusWrite {
        let status: VehicleStatus
        let units: UnitsDTO?
        let profileID: UUID
        let carID: Int
        let fetchedAt: Date
    }

    /// Identifies which server/vehicle pair the status poller is currently bound to.
    private struct PollingTarget: Equatable {
        let profileID: UUID
        let carID: Int
    }

    /// Identifies the active binary connection target and requested driving cadence.
    private struct StreamTarget: Equatable {
        let profileID: UUID
        let carID: Int
        let minimumInterval: Double
    }

    /// Subset of status fields that can alter local status notifications.
    private struct StatusNotificationFingerprint: Equatable {
        let profileID: UUID
        let carID: Int
        let batteryLevel: Int?
        let pluggedIn: Bool?
        let chargingState: String?
        let chargeLimitSoc: Int?
        let timeToFullFiveMinBucket: Int?
        let updateAvailable: Bool?
        let updateVersion: String?
        let preferences: IntelligenceNotificationPreferences

        init(
            profileID: UUID,
            carID: Int,
            status: VehicleStatus,
            preferences: IntelligenceNotificationPreferences
        ) {
            self.profileID = profileID
            self.carID = carID
            self.preferences = preferences
            if preferences.enabled {
                self.batteryLevel = status.batteryDetails?.batteryLevel
                self.pluggedIn = status.chargingDetails?.pluggedIn
                self.chargingState = status.chargingDetails?.chargingState
                self.chargeLimitSoc = status.chargingDetails?.chargeLimitSoc
                self.timeToFullFiveMinBucket = status.chargingDetails?.timeToFullCharge.map {
                    Int(($0 * 12).rounded())
                }
                self.updateAvailable = status.carVersions?.updateAvailable
                self.updateVersion = status.carVersions?.updateVersion
            } else {
                self.batteryLevel = nil
                self.pluggedIn = nil
                self.chargingState = nil
                self.chargeLimitSoc = nil
                self.timeToFullFiveMinBucket = nil
                self.updateAvailable = nil
                self.updateVersion = nil
            }
        }
    }
    var isStatusPolling: Bool { statusTask != nil }
    var isStatusRefreshing: Bool { statusRefreshTask != nil }

    init(
        container: ModelContainer,
        keychain: any CredentialStore = KeychainCredentialStore(),
        transport: any HTTPTransport = URLSession.shared,
        notifications: IntelligenceNotificationService = .shared,
        userDefaults: UserDefaults = .standard,
        thumbnailPrewarmer: RouteThumbnailPrewarmer = RouteThumbnailPrewarmer()
    ) {
        self.container = container
        self.keychain = keychain
        self.transport = transport
        self.notifications = notifications
        self.userDefaults = userDefaults
        self.thumbnailPrewarmer = thumbnailPrewarmer
        if let stored = userDefaults.string(forKey: AppLanguage.storageKey),
           let restored = AppLanguage(rawValue: stored) {
            language = restored
        }
        if let stored = userDefaults.string(forKey: UnitPreference.storageKey),
           let restored = UnitPreference(rawValue: stored) {
            unitPreference = restored
        }
        // A UI test asserts on English text. Without this, a language chosen by
        // hand on the device persists into the next test run and fails every
        // assertion in the suite — which is a test harness problem masquerading
        // as a hundred broken screens. A test that wants another language passes
        // `-appLanguage` explicitly and keeps it.
        // A UI test asserts on English text and on the figures the car reports, so
        // both the language and the unit choice have to be pinned. Either one left
        // over from a hand-made launch fails the suite everywhere — which is a
        // harness problem wearing the costume of a hundred broken screens. A test
        // that wants something else passes the argument explicitly and keeps it.
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains(where: { $0.hasPrefix("-ui-") }) {
            if !arguments.contains("-appLanguage") { language = .english }
            if !arguments.contains("-unitPreference") { unitPreference = .automatic }
        }
        AppText.locale = languageLocale ?? .autoupdatingCurrent
    }

    func start() async {
        if ProcessInfo.processInfo.arguments.contains("-ui-onboarding") {
            phase = .onboarding
            return
        }
        if ProcessInfo.processInfo.arguments.contains("-ui-demo") {
            let arguments = ProcessInfo.processInfo.arguments
            activateDemo(
                offline: arguments.contains("-ui-demo-offline"),
                driving: arguments.contains("-ui-demo-driving"),
                charging: arguments.contains("-ui-demo-charging"),
                // A drive that actually moves. Off by default: the screenshot
                // sets want one fixed frame, not a car that has driven away by
                // the time the shutter opens.
                animated: arguments.contains("-ui-demo-driving-live"),
                twoCars: arguments.contains("-ui-demo-two-cars")
            )
            return
        }
        #if DEBUG
        // End-to-end test harness. Seeds a real server from the environment so
        // UI tests can drive the app against a live backend without a credential
        // ever being typed into a field or committed to the repository.
        if ProcessInfo.processInfo.arguments.contains("-ui-live-server") {
            await seedLiveServerFromEnvironment()
            return
        }
        #endif
        if isDemoModeStored() {
            activateDemo()
            return
        }
        await startConfiguredSession()
    }

    #if DEBUG
    /// Configures a server from `KILOWISE_LIVE_URL` / `KILOWISE_LIVE_TOKEN`.
    ///
    /// DEBUG only, and only when `-ui-live-server` is passed. The values come from
    /// the launching environment, never from the bundle.
    private func seedLiveServerFromEnvironment() async {
        let environment = ProcessInfo.processInfo.environment
        guard let rawURL = environment["KILOWISE_LIVE_URL"],
              let token = environment["KILOWISE_LIVE_TOKEN"],
              !token.isEmpty,
              URL(string: rawURL) != nil else {
            lastError = "Set KILOWISE_LIVE_URL and KILOWISE_LIVE_TOKEN to use -ui-live-server."
            phase = .onboarding
            return
        }

        // Start from nothing, so a run never inherits a previous one's cache.
        await eraseEverything()

        var draft = ProfileDraft()
        draft.name = "Live"
        draft.serverURL = rawURL
        draft.authenticationMethod = .bearer
        draft.token = token
        draft.allowsLocalHTTP = true

        do {
            _ = try await ServerProbe.test(
                baseURL: try draft.profile().baseURL,
                authentication: .bearer(token)
            )
            try await saveProfile(draft)
            await refreshHistory()
        } catch {
            lastError = error.localizedDescription
            phase = .onboarding
        }
    }
    #endif

    func enterDemoMode() {
        setDemoModeStored(true)
        activateDemo()
    }

    func leaveDemoMode() async {
        setDemoModeStored(false)
        resetSessionState()
        await startConfiguredSession()
    }

    private func startConfiguredSession() async {
        let context = container.mainContext
        let descriptor = FetchDescriptor<ServerProfileRecord>(sortBy: [SortDescriptor(\.name)])
        let records = (try? context.fetch(descriptor)) ?? []
        profiles = records.compactMap(\.profile)
        selectedProfile = profiles.first(where: \.isSelected) ?? profiles.first
        guard let selectedProfile else {
            phase = .onboarding
            return
        }

        vehicles = cachedVehicles(serverID: selectedProfile.id)
        selectedVehicle = preferredVehicle(serverID: selectedProfile.id)
        if let selectedVehicle {
            restoreCachedStatus(profile: selectedProfile, vehicle: selectedVehicle)
        }
        restoreOtherVehicleStatuses()
        phase = .ready
        warmRecentThumbnails()

        startStatusPolling()
        recomputeFleetStatistics()
        await refreshVehicles(profile: selectedProfile)
        if let selectedVehicle, status == nil {
            restoreCachedStatus(profile: selectedProfile, vehicle: selectedVehicle)
        }
        loadChargeCurve()
        startHistoryPolling()
    }

    private func activateDemo(
        offline: Bool = false,
        driving: Bool = false,
        charging: Bool = false,
        animated: Bool = false,
        twoCars: Bool = false
    ) {
        stopStatusPolling()
        stopHistoryPolling()
        stopLiveStream()
        clearVehicleState()
        isDemoMode = true
        isOffline = false
        lastError = nil
        let profile = DemoExperience.profile
        DemoExperience.seed(in: container.mainContext, offline: offline, twoCars: twoCars)
        profiles = [profile]
        selectedProfile = profile
        vehicles = twoCars ? [DemoExperience.vehicle, DemoExperience.secondVehicle] : [DemoExperience.vehicle]
        selectedVehicle = DemoExperience.vehicle
        // Demo mode never reaches the network, so the geocoder must not either.
        livePlace = LivePlaceName(resolver: DemoExperience.placeNames)
        placeAddresses = PlaceAddressCache(resolver: DemoExperience.placeNames)
        demoScene = if charging { .charging } else if driving { .driving(animated: animated) } else { .parked(offline: offline) }
        showDemoVehicle()
        restoreOtherVehicleStatuses()
        phase = .ready
    }

    /// What the first demo car is doing. The second is always parked.
    private enum DemoScene {
        case parked(offline: Bool)
        case driving(animated: Bool)
        case charging
    }

    /// Puts the selected demo car on screen, the way a launch or a switch does.
    private func showDemoVehicle() {
        guard let vehicle = selectedVehicle else { return }
        let now = Date.now
        let scene = vehicle.id == DemoExperience.vehicle.id ? demoScene : nil
        switch scene {
        case .charging:
            let onAWallBox = ProcessInfo.processInfo.arguments.contains("-ui-demo-charging-slow")
            let reading = onAWallBox
                ? DemoExperience.wallBoxChargingStatus()
                : DemoExperience.chargingStatus()
            status = reading
            liveChargeSession = onAWallBox
                ? DemoExperience.wallBoxSession()
                : DemoExperience.chargingSession()
            updateLivePlace(reading)
            updateChargingLatch(reading, now: now)
        case .driving(let animated):
            let reading = DemoExperience.drivingStatus()
            status = reading
            liveTelemetry = DemoExperience.drivingTelemetry()
            liveDriveTotals = DemoExperience.drivingTotals()
            updateLiveMapRoute()
            updateLivePlace(reading)
            updateDrivingLatch(reading, now: now)
            liveCoordinate = reading.carGeodata?.location
            isStreamingLive = true
            if animated { startDemoDrive() }
        case .parked(let offline):
            status = offline ? DemoExperience.offlineStatus() : DemoExperience.status()
            updateLivePlace(status)
        case nil:
            status = DemoExperience.secondStatus()
            updateLivePlace(status)
        }
        if scene != nil, ProcessInfo.processInfo.arguments.contains("-ui-demo-attention") {
            status = status.map(DemoExperience.needingAttention)
        }
        lastLiveStatus = scene == nil ? status : DemoExperience.status()
        if case .parked(offline: true) = scene {
            lastLiveStatusAt = now.addingTimeInterval(-13_080)
        } else {
            lastLiveStatusAt = now
        }
        statusUnits = DemoExperience.units
        statusFetchedAt = now
        // Demo data is seeded before this, so the totals can be derived from it
        // immediately — nothing polls in demo mode.
        recomputeFleetStatistics()
    }

    /// Forgets everything held in memory about one car.
    ///
    /// Every route to a different car comes through here. Each field used to be
    /// cleared wherever somebody had remembered it, and the ones nobody had —
    /// the charge in progress, the server's totals, the sync already running —
    /// were shown under the next car's name.
    private func clearVehicleState() {
        statusRefreshTask?.cancel()
        statusRefreshTask = nil
        statusRefreshID = nil
        cancelHistoryRefresh()
        stopDemoDrive()
        liveRoute = []
        clearLiveMapRoute()
        clearDrivingLatch()
        isLiveCharging = false
        lastChargingReadingAt = nil
        liveChargeSession.reset()
        liveTelemetry.reset()
        livePlace.clear()
        placeAddresses.cancelPending()
        serverTotals = nil
        status = nil
        statusFetchedAt = nil
        lastLiveStatus = nil
        lastLiveStatusAt = nil
        isLiveSourceConnected = true
        lastNotificationFingerprint = nil
    }

    /// Gives up on the sync in flight, so the next car does not wait behind it.
    private func cancelHistoryRefresh() {
        cancelThumbnailPrewarm()
        detailPrefetchTask?.cancel()
        detailPrefetchTask = nil
        detailPrefetchTarget = nil
        detailPrefetchID = nil
        historyRefreshTask?.cancel()
        historyRefreshTask = nil
        historyRefreshID = nil
        isSyncingHistory = false
    }

    private func cancelThumbnailPrewarm() {
        thumbnailPrewarmTask?.cancel()
        thumbnailPrewarmTask = nil
        thumbnailPrewarmTarget = nil
        thumbnailPrewarmID = nil
    }

    private func resetSessionState() {
        stopStatusPolling()
        stopHistoryPolling()
        stopLiveStream()
        clearVehicleState()
        forgetOtherVehicles()
        livePlace = LivePlaceName()
        placeAddresses = PlaceAddressCache(
            resolver: GeocodedPlaceNames(),
            storageURL: PlaceAddressCache.defaultStorageURL
        )
        fleet = FleetStatistics()
        isDemoMode = false
        demoScene = nil
        isLiveMapActive = false
        profiles = []
        selectedProfile = nil
        vehicles = []
        selectedVehicle = nil
        statusUnits = nil
        isOffline = false
        lastError = nil
        phase = .loading
    }

    // MARK: - Removing a server, and starting over

    /// Deletes one server: its credentials, and every row synchronized from it.
    ///
    /// The Keychain entry goes first. If the store write fails the profile stays,
    /// which is the safer failure — an orphaned credential is worse than a
    /// profile that would not delete, because nothing in the UI would ever offer
    /// to remove it again.
    func deleteProfile(_ profile: ServerProfile) async throws {
        let wasSelected = selectedProfile?.id == profile.id
        if wasSelected {
            stopStatusPolling()
            stopHistoryPolling()
            stopLiveStream()
            clearVehicleState()
        }

        try keychain.delete(profileID: profile.id)
        await notifications.cancelPending(for: cachedVehicles(serverID: profile.id).map {
            VehicleNotificationScope(serverID: profile.id, carID: $0.id)
        })
        purgeRecords(serverID: profile.id)

        let context = container.mainContext
        let identifier = profile.id
        let descriptor = FetchDescriptor<ServerProfileRecord>(predicate: #Predicate { $0.id == identifier })
        for record in (try? context.fetch(descriptor)) ?? [] { context.delete(record) }
        try context.save()

        profiles = ((try? context.fetch(FetchDescriptor<ServerProfileRecord>())) ?? []).compactMap(\.profile)

        guard wasSelected else { return }

        // Promote whatever is left, or fall back to onboarding. Selecting the
        // replacement through the normal path means its cache and pollers are
        // set up exactly as they would be on a cold launch.
        vehicles = []
        selectedVehicle = nil
        statusUnits = nil
        fleet = FleetStatistics()

        if let next = profiles.first {
            await selectProfile(next)
        } else {
            selectedProfile = nil
            phase = .onboarding
        }
    }

    /// Removes every server, every synchronized row, and all stored credentials.
    ///
    /// Used by "start over" in Settings. Deliberately thorough: someone reaching
    /// for this wants the app to look like a fresh install, and a leftover token
    /// or a stale odometer would undermine that.
    func eraseEverything() async {
        stopStatusPolling()
        stopHistoryPolling()
        clearVehicleState()

        await notifications.cancelPending()

        let context = container.mainContext
        let records = (try? context.fetch(FetchDescriptor<ServerProfileRecord>())) ?? []
        for record in records {
            try? keychain.delete(profileID: record.id)
            context.delete(record)
        }
        purgeAllRecords()
        try? context.save()

        setDemoModeStored(false)
        resetSessionState()
        phase = .onboarding
    }

    /// Everything synchronized from one server.
    private func purgeRecords(serverID: UUID) {
        footprints.removeAll()
        HistoryPreviews.shared.remove(serverID: serverID)
        RouteSnapshotCache.shared.remove(serverID: serverID)
        let context = container.mainContext
        let identifier = serverID.uuidString
        delete(FetchDescriptor<DriveRecord>(predicate: #Predicate { $0.serverID == identifier }), in: context)
        delete(FetchDescriptor<ChargeRecord>(predicate: #Predicate { $0.serverID == identifier }), in: context)
        delete(FetchDescriptor<DetailCacheRecord>(predicate: #Predicate { $0.serverID == identifier }), in: context)
        delete(FetchDescriptor<BatteryHealthRecord>(predicate: #Predicate { $0.serverID == identifier }), in: context)
        delete(FetchDescriptor<FirmwareUpdateRecord>(predicate: #Predicate { $0.serverID == identifier }), in: context)
        delete(FetchDescriptor<VehicleRecord>(predicate: #Predicate { $0.serverID == identifier }), in: context)
        delete(FetchDescriptor<GlobalSettingsRecord>(predicate: #Predicate { $0.serverID == identifier }), in: context)
        delete(FetchDescriptor<TrackRecord>(predicate: #Predicate { $0.serverID == identifier }), in: context)
        // Sync metadata is keyed by a composite string rather than a serverID
        // column, so it is filtered in memory.
        let metadata = (try? context.fetch(FetchDescriptor<SyncMetadataRecord>())) ?? []
        for record in metadata where record.cacheKey.hasPrefix(identifier) { context.delete(record) }
        try? context.save()
    }

    private func purgeAllRecords() {
        footprints.removeAll()
        HistoryPreviews.shared.removeAll()
        RouteSnapshotCache.shared.removeAll()
        let context = container.mainContext
        delete(FetchDescriptor<DriveRecord>(), in: context)
        delete(FetchDescriptor<ChargeRecord>(), in: context)
        delete(FetchDescriptor<DetailCacheRecord>(), in: context)
        delete(FetchDescriptor<BatteryHealthRecord>(), in: context)
        delete(FetchDescriptor<FirmwareUpdateRecord>(), in: context)
        delete(FetchDescriptor<VehicleRecord>(), in: context)
        delete(FetchDescriptor<GlobalSettingsRecord>(), in: context)
        delete(FetchDescriptor<SyncMetadataRecord>(), in: context)
        delete(FetchDescriptor<TrackRecord>(), in: context)
        try? context.save()
    }

    private func delete<T: PersistentModel>(_ descriptor: FetchDescriptor<T>, in context: ModelContext) {
        for record in (try? context.fetch(descriptor)) ?? [] { context.delete(record) }
    }

    /// When this car's history last finished downloading.
    var lastHistorySync: Date? {
        guard let profile = selectedProfile, let vehicle = selectedVehicle else { return nil }
        return FleetHistorySync(context: container.mainContext).lastFullSync(serverID: profile.id, carID: vehicle.id)
    }

    /// Drops the synchronized history for the selected server, keeping the
    /// server itself. The next refresh re-syncs from scratch.
    func resyncFromScratch() async {
        guard let profile = selectedProfile else { return }
        stopHistoryPolling()
        cancelHistoryRefresh()
        purgeRecords(serverID: profile.id)
        fleet = FleetStatistics()
        historyRevision += 1
        await refreshVehicles(profile: profile)
        startHistoryPolling()
    }

    /// The client for a server.
    ///
    /// Returned behind `VehicleDataAPI` so repositories and views stay testable
    /// against a stub, not because a second implementation is expected.
    func client(for profile: ServerProfile) throws -> any VehicleDataAPI {
        try backendClient(for: profile)
    }

    /// The concrete client, for the endpoints that sit outside the shared
    /// protocol — lifetime totals and the aggregated track.
    func backendClient(for profile: ServerProfile) throws -> KilowiseServerClient {
        let credentials = try keychain.credentials(profileID: profile.id)
        return KilowiseServerClient(
            baseURL: profile.baseURL,
            authentication: credentials?.authentication ?? .none,
            transport: transport
        )
    }

    func saveProfile(_ draft: ProfileDraft) async throws {
        let profile = try draft.profile()
        if let credentials = draft.credentials { try keychain.save(credentials, profileID: profile.id) }
        setDemoModeStored(false)
        isDemoMode = false
        let context = container.mainContext
        let existing = try context.fetch(FetchDescriptor<ServerProfileRecord>())
        existing.forEach { $0.isSelected = false }
        // Saving a server that is already here updates its record rather than
        // inserting a twin.
        if let twin = existing.first(where: { $0.id == profile.id }) {
            twin.name = profile.name
            twin.baseURLString = profile.baseURL.absoluteString
            twin.authenticationMethodRaw = profile.authenticationMethod.rawValue
            twin.allowsLocalHTTP = profile.allowsLocalHTTP
            twin.isSelected = true
        } else {
            context.insert(ServerProfileRecord(profile: profile, isSelected: true))
        }
        try context.save()
        profiles = (try context.fetch(FetchDescriptor<ServerProfileRecord>())).compactMap(\.profile)
        if selectedProfile?.id != profile.id {
            // A different server's cars: vehicle 1 there is not vehicle 1 here.
            stopStatusPolling()
            stopHistoryPolling()
            stopLiveStream()
            clearVehicleState()
            forgetOtherVehicles()
            vehicles = []
            selectedVehicle = nil
            livePlace = LivePlaceName()
            placeAddresses.cancelPending()
            fleet = FleetStatistics()
        }
        selectedProfile = profile
        await prepareFirstSession(profile: profile)
        startHistoryPolling()
    }

    /// Leaves the preparation screen early, at the owner's request.
    ///
    /// The sync is not cancelled — it carries on behind the dashboard, which is
    /// where it used to live. What changes is that this is now a choice rather
    /// than the only behaviour.
    func finishPreparing() {
        guard phase == .preparing else { return }
        phase = .ready
    }

    /// Fetches enough to show a real home screen, in front of the owner.
    ///
    /// This used to be background work behind `phase = .ready`, which meant a
    /// new install landed on a dashboard where every card showed its own
    /// still-collecting state — "drive more to collect data" — while the drives
    /// were in fact downloading. The screen was describing an empty database
    /// rather than a busy one, and for an owner with a year of history it was
    /// simply wrong.
    ///
    /// Ordered by what the home screen needs first: the vehicle list, then the
    /// live status, then history. It gives up its hold on the screen after the
    /// history leg — battery modelling and the route track can finish behind a
    /// dashboard that already has something to show.
    private func prepareFirstSession(profile: ServerProfile) async {
        preparation = PreparationProgress(step: .vehicles)
        phase = .preparing

        await refreshVehicles(profile: profile)
        guard let vehicle = selectedVehicle else {
            // No vehicle to prepare for. The dashboard says so better than a
            // progress screen that would never finish.
            phase = .ready
            return
        }

        preparation.step = .status
        await refreshStatus(profile: profile, vehicle: vehicle)

        // The screen can be left early, and another car or server chosen behind
        // it. That one has a sync of its own, and this has nothing left to prepare.
        if isSelected(vehicle, on: profile) {
            preparation.step = .history
            preparation.isCountingHistory = true
            await runHistorySync(profile: profile, vehicle: vehicle, reportsProgress: true)
            // Start the periodic loop on its cadence before `finishPreparing()`
            // mounts `MainTabView` (whose `.active` handler calls `startHistoryPolling()`),
            // so onboarding does not immediately run a duplicate history sync and
            // cancel the detail prefetch that `runHistorySync` just kicked off.
            if !isOffline, isSelected(vehicle, on: profile) {
                startHistoryPolling(immediately: false)
            }
        }
        finishPreparing()
    }

    /// Pre-fills a draft from an existing server and its Keychain credentials.
    func profileDraft(for profile: ServerProfile) -> ProfileDraft {
        let stored = try? keychain.credentials(profileID: profile.id)
        return ProfileDraft(
            name: profile.name,
            serverURL: profile.baseURL.absoluteString,
            authenticationMethod: profile.authenticationMethod,
            token: stored?.method == .bearer ? (stored?.secret ?? "") : "",
            username: stored?.method == .basic ? (stored?.username ?? "") : "",
            password: stored?.method == .basic ? (stored?.secret ?? "") : "",
            allowsLocalHTTP: profile.allowsLocalHTTP
        )
    }

    /// Updates an existing server's address, HTTP allowance, credentials, and name in place,
    /// preserving its ID and cached history.
    func updateProfile(_ profile: ServerProfile, with draft: ProfileDraft) async throws {
        let updated = try draft.profile(id: profile.id)
        if updated.authenticationMethod == .none {
            try keychain.delete(profileID: profile.id)
        } else if let credentials = draft.credentials {
            try keychain.save(credentials, profileID: profile.id)
        }
        let id = profile.id
        let context = container.mainContext
        var descriptor = FetchDescriptor<ServerProfileRecord>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let record = try context.fetch(descriptor).first else { return }
        record.name = updated.name
        record.baseURLString = updated.baseURL.absoluteString
        record.authenticationMethodRaw = updated.authenticationMethod.rawValue
        record.allowsLocalHTTP = updated.allowsLocalHTTP
        try context.save()
        profiles = (try context.fetch(FetchDescriptor<ServerProfileRecord>())).compactMap(\.profile)
        if selectedProfile?.id == id {
            selectedProfile = updated
            stopLiveStream()
            await refreshVehicles(profile: updated)
            if let vehicle = selectedVehicle {
                await refreshStatus(profile: updated, vehicle: vehicle)
            }
        }
    }

    /// Renames a server without touching its credentials or synchronized data.
    ///
    /// The name is only a label, so this deliberately does not re-verify the
    /// connection or re-sync: a typo in "Home" should not cost 800 drives.
    func renameProfile(_ profile: ServerProfile, to name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ClientError.invalidConfiguration }
        let id = profile.id
        let context = container.mainContext
        var descriptor = FetchDescriptor<ServerProfileRecord>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let record = try context.fetch(descriptor).first else { return }
        record.name = trimmed
        try context.save()
        profiles = (try context.fetch(FetchDescriptor<ServerProfileRecord>())).compactMap(\.profile)
        if selectedProfile?.id == id {
            selectedProfile = profiles.first { $0.id == id }
        }
    }

    func refreshVehicles(profile: ServerProfile? = nil) async {
        guard let profile = profile ?? selectedProfile else { return }
        let previouslySelectedID = selectedVehicle?.id
        if vehicles.isEmpty {
            vehicles = cachedVehicles(serverID: profile.id)
            selectedVehicle = preferredVehicle(serverID: profile.id, current: previouslySelectedID)
            if let selectedVehicle { restoreCachedStatus(profile: profile, vehicle: selectedVehicle) }
        }
        let shownID = selectedVehicle?.id
        do {
            let response = try await client(for: profile).cars()
            // The owner may have moved to another server while this was asked.
            guard selectedProfile?.id == profile.id else { return }
            vehicles = response.cars.map { $0.vehicle(serverID: profile.id) }
            selectedVehicle = preferredVehicle(serverID: profile.id, current: selectedVehicle?.id)
            isOffline = false
            persistVehicles(vehicles)
            if let settings = try? await client(for: profile).globalSettings() {
                persistSettings(settings, serverID: profile.id)
            }
        } catch {
            isOffline = true
            lastError = error.userFacingMessage
            diagnostics.record(.failure, error.userFacingMessage, detail: String(describing: error))
            guard selectedProfile?.id == profile.id else { return }
            vehicles = cachedVehicles(serverID: profile.id)
            selectedVehicle = preferredVehicle(serverID: profile.id, current: selectedVehicle?.id)
        }
        // The car on screen has left the account: whatever was read from it must
        // not stay up under the next one's name.
        if let shownID, let selectedVehicle, selectedVehicle.id != shownID {
            clearVehicleState()
            restoreCachedStatus(profile: profile, vehicle: selectedVehicle)
        }
        restoreOtherVehicleStatuses()
        // A vehicle may have appeared, or a different one may now be selected, so
        // make sure the status poller is running against the current selection.
        startStatusPolling()
        // And the stream, which is what makes the numbers move. It used to start
        // only on a foreground transition, so the first run after a server was
        // saved — and every vehicle switch — fell back to the thirty-second poll
        // with no sign that anything was wrong.
        startLiveStream()
    }

    func selectProfile(_ profile: ServerProfile) async {
        persistChargeCurve()
        stopStatusPolling()
        stopHistoryPolling()
        stopLiveStream()
        clearVehicleState()
        forgetOtherVehicles()
        selectedProfile = profile
        vehicles = []
        selectedVehicle = nil
        statusUnits = cachedSettings(serverID: profile.id)
        let context = container.mainContext
        for record in (try? context.fetch(FetchDescriptor<ServerProfileRecord>())) ?? [] {
            record.isSelected = record.id == profile.id
        }
        try? context.save()
        await refreshVehicles(profile: profile)
        guard selectedProfile?.id == profile.id else { return }
        loadChargeCurve()
        warmRecentThumbnails()
        recomputeFleetStatistics()
        startHistoryPolling()
    }

    func selectVehicle(_ vehicle: Vehicle) {
        guard vehicle.id != selectedVehicle?.id || vehicle.serverID != selectedVehicle?.serverID else { return }
        // Whatever was learned about the car being left behind, before the
        // in-memory copy is replaced by the next car's.
        persistChargeCurve()
        stopStatusPolling()
        stopHistoryPolling()
        // Writes the newest streamed reading of the car being left, which is what
        // the switcher then shows for it.
        stopLiveStream()
        clearVehicleState()
        selectedVehicle = vehicle
        if isDemoMode {
            showDemoVehicle()
            restoreOtherVehicleStatuses()
            historyRevision += 1
            return
        }
        userDefaults.set(vehicle.id, forKey: Self.vehicleKey(serverID: vehicle.serverID))
        userDefaults.removeObject(forKey: Self.legacyVehicleKey(serverID: vehicle.serverID))
        loadChargeCurve()
        if let profile = selectedProfile { restoreCachedStatus(profile: profile, vehicle: vehicle) }
        else { statusUnits = nil }
        restoreOtherVehicleStatuses()
        warmRecentThumbnails()
        recomputeFleetStatistics()
        startStatusPolling()
        startHistoryPolling()
        startLiveStream()
    }

    /// The car to show: the one already on screen, else the one chosen last time,
    /// else the first.
    private func preferredVehicle(serverID: UUID, current: Int? = nil) -> Vehicle? {
        let remembered = rememberedVehicleID(serverID: serverID)
        return vehicles.first { $0.id == current }
            ?? vehicles.first { $0.id == remembered }
            ?? vehicles.first
    }

    private func rememberedVehicleID(serverID: UUID) -> Int? {
        let key = Self.vehicleKey(serverID: serverID)
        if let remembered = userDefaults.object(forKey: key) as? Int { return remembered }
        let legacyKey = Self.legacyVehicleKey(serverID: serverID)
        guard let legacy = userDefaults.object(forKey: legacyKey) as? Int else { return nil }
        userDefaults.set(legacy, forKey: key)
        userDefaults.removeObject(forKey: legacyKey)
        return legacy
    }

    private static func vehicleKey(serverID: UUID) -> String { "kilowise.selected-vehicle.\(serverID.uuidString)" }
    private static func legacyVehicleKey(serverID: UUID) -> String { "tessalytics.selected-vehicle.\(serverID.uuidString)" }

    // MARK: - The cars not on screen

    /// Reads each car that is not selected, once, and writes it down.
    ///
    /// Only the selected car has a stream and a thirty-second poll. The others
    /// need just enough to be recognised in the switcher, so they get one request
    /// every few minutes while somebody is looking. A failure keeps the previous
    /// reading along with its own time.
    ///
    /// - Parameter age: skip the round when the last one is newer than this, so
    ///   coming to the foreground and opening the page do not both ask.
    func refreshOtherVehicles(ifOlderThan age: TimeInterval = 60) async {
        guard !isDemoMode, let profile = selectedProfile, vehicles.count > 1 else { return }
        if let otherVehiclesTask {
            await otherVehiclesTask.value
            return
        }
        if let otherVehiclesReadAt, Date.now.timeIntervalSince(otherVehiclesReadAt) < age { return }
        otherVehiclesReadAt = .now
        let others = vehicles.filter { $0.id != selectedVehicle?.id }
        let task = Task { [weak self] () -> Void in
            for vehicle in others {
                guard let self, !Task.isCancelled else { return }
                await self.readOtherVehicle(vehicle, profile: profile)
            }
        }
        otherVehiclesTask = task
        await task.value
        if otherVehiclesTask == task { otherVehiclesTask = nil }
    }

    private func readOtherVehicle(_ vehicle: Vehicle, profile: ServerProfile) async {
        guard let response = try? await client(for: profile).status(carID: vehicle.id),
              !Task.isCancelled, selectedProfile?.id == profile.id,
              // Chosen while its answer was on the way: the stream has it now.
              selectedVehicle?.id != vehicle.id else { return }
        let reading = CachedVehicleStatus(
            status: response.status, units: response.units, fetchedAt: response.drivingObservedAt ?? .now
        )
        VehicleStatusCache(context: container.mainContext).save(
            status: reading.status, units: reading.units,
            serverID: profile.id, carID: vehicle.id, fetchedAt: reading.fetchedAt
        )
        otherVehicleStatuses[vehicle.id] = reading
        let preferences = IntelligenceNotificationPreferences.stored(in: userDefaults)
        await notifications.updateStatusNotifications(
            status: reading.status,
            scope: VehicleNotificationScope(serverID: profile.id, carID: vehicle.id),
            vehicleName: vehicle.name ?? "Your Tesla",
            preferences: preferences
        )
    }

    /// Puts back what was last written down about each car not on screen.
    private func restoreOtherVehicleStatuses() {
        guard let profile = selectedProfile, vehicles.count > 1 else {
            otherVehicleStatuses = [:]
            return
        }
        let cache = VehicleStatusCache(context: container.mainContext)
        otherVehicleStatuses = vehicles.reduce(into: [:]) { result, vehicle in
            guard vehicle.id != selectedVehicle?.id else { return }
            result[vehicle.id] = cache.load(serverID: profile.id, carID: vehicle.id)
        }
    }

    private func forgetOtherVehicles() {
        otherVehiclesTask?.cancel()
        otherVehiclesTask = nil
        otherVehiclesReadAt = nil
        otherVehicleStatuses = [:]
    }

    /// Called whenever the app becomes active, and on first appearance.
    ///
    /// The app used to rely on the 60-second poll timer and a manual pull to
    /// refresh, so opening it showed whatever was in the cache — including a
    /// "latest drive" that was not the latest. Opening the app now always asks
    /// the server.
    func handleForegroundEntry() {
        guard !isDemoMode else { return }
        warmRecentThumbnails()
        startStatusPolling()
        startHistoryPolling()
        startLiveStream()
        requestStatusRefresh()
        Task { [weak self] in await self?.refreshOtherVehicles() }
    }

    func handleBackgroundEntry() {
        // A charge can outlast the app being on screen, and a curve learned across
        // an hour at a Supercharger should not be lost because the phone was put
        // away before the cable came out.
        persistChargeCurve()
        cancelThumbnailPrewarm()
        let coordinator = thumbnailPrewarmer.coordinator
        Task.detached(priority: .utility) {
            await coordinator.cancelBackgroundJobs()
        }
        stopStatusPolling()
        stopHistoryPolling()
        // The stream is the expensive one: it holds a connection open and wakes on
        // every published reading. Nothing is on screen to show it.
        stopLiveStream()
    }

    /// The driving floor interval requested from `/stream` for the current UI.
    var desiredLiveStreamInterval: Double {
        isLiveMapActive ? LiveStateStream.highFrequencyInterval : LiveStateStream.standardInterval
    }

    /// Switches `/stream` between standard driving cadence (`1.0s`) and high-frequency
    /// cadence (`0.5s`) when entering or leaving the full-screen live map/instruments.
    func setLiveMapActive(_ active: Bool) {
        guard isLiveMapActive != active else { return }
        isLiveMapActive = active
        guard liveStreamTask != nil else { return }
        startLiveStream()
    }

    /// Opens the event stream for the selected vehicle.
    ///
    /// Runs whenever the app is in the foreground rather than only while driving:
    /// the point of the stream is that the transition into driving arrives without
    /// waiting for a poll, and a parked car publishes almost nothing, so an idle
    /// stream costs a held connection and no traffic.
    func startLiveStream() {
        guard !isDemoMode, let profile = selectedProfile, let vehicle = selectedVehicle else { return }
        let minimumInterval = desiredLiveStreamInterval
        let target = StreamTarget(profileID: profile.id, carID: vehicle.id, minimumInterval: minimumInterval)
        if liveStreamTask != nil, liveStreamTarget == target { return }
        stopLiveStream()
        guard let client = try? backendClient(for: profile) else { return }

        liveStreamTarget = target
        let diagnostics = diagnostics
        diagnostics.record(.stream, "Opening the event stream for vehicle \(vehicle.id)")
        liveStreamTask = Task { [weak self] in
            let capabilities = await client.liveStreamCapabilities()
            guard !Task.isCancelled else { return }
            let stillActive = self?.liveStreamTarget == target
            guard stillActive else { return }

            var stream = LiveStateStream(baseURL: profile.baseURL, authentication: client.authentication)
            stream.minimumInterval = minimumInterval
            stream.mode = capabilities.supportsDelta ? .delta : .full
            stream.adaptive = capabilities.supportsAdaptive
            // Straight off the wire, before anything here has had an opinion on it.
            stream.recorder = { body in
                Task { @MainActor in diagnostics.recordLiveEvent(body: body) }
            }

            for await event in stream.events(carID: vehicle.id) {
                guard let self, !Task.isCancelled, self.liveStreamTarget == target else { return }
                switch event {
                case .connected:
                    if !isStreamingLive { isStreamingLive = true }
                    if liveStreamMessage != nil { liveStreamMessage = nil }
                    diagnostics.record(.stream, "Connected")
                    // Whatever happened while the stream was down is on the server
                    // but not in the buffer, so the route is fetched again rather
                    // than left with a gap where the outage was.
                    liveRouteKey = nil
                case .interrupted(let message):
                    if isStreamingLive { isStreamingLive = false }
                    if liveStreamMessage != message { liveStreamMessage = message }
                    diagnostics.record(.stream, "Interrupted", detail: message)
                case .state(let payload):
                    // A reading is itself proof the stream is alive: the buffer
                    // keeps only the newest events, so a `connected` that was
                    // dropped to make room must not leave the badge saying
                    // reconnecting during a working drive.
                    if !isStreamingLive { isStreamingLive = true }
                    if liveStreamMessage != nil { liveStreamMessage = nil }
                    apply(streamed: payload, profile: profile, vehicle: vehicle)
                }
            }
            if let self, self.liveStreamTarget == target, self.isStreamingLive {
                self.isStreamingLive = false
            }
        }
    }

    /// Advances the demo drive at the rate a car publishes.
    ///
    /// Deliberately the same path a streamed reading takes — status, buffer,
    /// route, place name — because a demo that updates through a shortcut proves
    /// nothing about the screen it is meant to be exercising.
    private func startDemoDrive() {
        stopDemoDrive()
        // The seeded telemetry is the first few minutes of a journey. The
        // simulation carries on from the end of it, so the live route extends
        // the drawn one instead of doubling back to where it began.
        var drive = DemoDriveSimulation(
            from: liveTelemetry.routePath.last ?? DemoDriveSimulation.origin,
            odometer: status?.odometer ?? 18_642,
            dropsPositions: ProcessInfo.processInfo.arguments.contains("-ui-demo-gappy-readings")
        )
        demoDriveTask = Task { [weak self] in
            let step = DemoDriveSimulation.publishInterval
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(step))
                guard let self, !Task.isCancelled else { return }
                let reading = drive.advance(by: step)
                status = reading
                statusFetchedAt = .now
                recordLive(reading)
            }
        }
    }

    private func stopDemoDrive() {
        demoDriveTask?.cancel()
        demoDriveTask = nil
    }

    func stopLiveStream() {
        if liveStreamTask != nil { diagnostics.record(.stream, "Closed the event stream") }
        liveStreamTask?.cancel()
        liveStreamTask = nil
        liveStreamTarget = nil
        isStreamingLive = false
        liveRouteTask?.cancel()
        liveRouteTask = nil
        liveRouteKey = nil
        // The throttle above means the newest reading is usually still only in
        // memory. Write it now, or closing the app loses the freshest thing it saw.
        flushStreamedStatus()
    }

    /// Records a reading in the live buffer the charts and the route draw from.
    ///
    /// Called from both the stream and the poll. It used to be the stream only,
    /// so a stream that was quiet — or a server without one — left the live charts
    /// empty and the route frozen at wherever it was when the app opened, with the
    /// pin moving on ahead of it. A reading every thirty seconds is a poor route,
    /// but it is a route.
    private func recordLive(_ status: VehicleStatus, now: Date = .now) {
        updateLivePlace(status)
        updateDrivingLatch(status, now: now)
        updateChargingLatch(status, now: now)
        guard status.isDriving else {
            // Still latched: the reading did not say the journey ended, so the
            // charts and the route stay where they are for another moment rather
            // than being thrown away and rebuilt.
            guard !isLiveDriving else { return }
            if !liveTelemetry.samples.isEmpty {
                // The journey is over; the next one starts from empty rather than
                // continuing a chart across a stop.
                liveTelemetry.reset()
            }
            if !liveDriveTotals.isEmpty { liveDriveTotals.reset() }
            liveRouteTask?.cancel()
            liveRouteTask = nil
            liveRouteKey = nil
            liveRouteFetchedAt = nil
            if !liveRoute.isEmpty { liveRoute = [] }
            clearLiveMapRoute()
            liveCoordinate = nil
            return
        }
        let reportedPosition = status.carGeodata?.location?.reported
        if let position = reportedPosition { liveCoordinate = position }
        liveDriveTotals.record(
            odometer: status.odometer,
            speed: status.liveSpeed,
            power: status.livePower,
            at: now
        )
        liveTelemetry.append(
            speed: status.liveSpeed,
            power: status.livePower,
            level: status.batteryDetails?.batteryLevel.map(Double.init),
            odometer: status.odometer,
            latitude: status.carGeodata?.location?.latitude,
            longitude: status.carGeodata?.location?.longitude,
            elevation: status.drivingDetails?.elevation
        )
        if let position = reportedPosition {
            if liveMapRoute.isEmpty && !liveRoute.isEmpty {
                updateLiveMapRoute()
            } else {
                appendLiveMapCoordinate(position)
            }
        }
    }

    #if DEBUG
    /// The demo a launch argument would start.
    func enterDemoForTesting(twoCars: Bool, charging: Bool = false, driving: Bool = false) {
        activateDemo(driving: driving, charging: charging, twoCars: twoCars)
    }

    /// Swaps the geocoder for one a test can observe. Nothing in the app calls
    /// this; a unit test must not depend on Apple's geocoder answering.
    func usePlaceNamesForTesting(_ resolver: any PlaceNaming) {
        livePlace = LivePlaceName(resolver: resolver)
        placeAddresses = PlaceAddressCache(resolver: resolver, spacing: .zero)
    }

    /// Feeds a reading down the same path the stream and the poll both use.
    ///
    /// Exists so the latch can be tested at the exact instants that matter — the
    /// grace expiring is a clock question, and a test that has to wait five real
    /// seconds for it is a test nobody runs.
    func applyLiveReadingForTesting(_ status: VehicleStatus, now: Date = .now) {
        recordLive(status, now: now)
    }

    /// Puts a reading on screen as if the server had, or had not, its live source.
    func showStatusForTesting(_ status: VehicleStatus, isLiveSourceConnected: Bool = true) {
        self.isLiveSourceConnected = isLiveSourceConnected
        self.status = status
    }
    #endif

    /// How long a charge survives readings that neither confirm nor deny it.
    ///
    /// Longer than a drive's grace. A charging car reports far less often than a
    /// moving one — nothing is changing except a percentage — and dropping the
    /// card between readings would flicker the whole section off the screen.
    static let chargingGrace: TimeInterval = 90

    /// Decides whether the screen is still in a charge, and records the reading.
    private func updateChargingLatch(_ status: VehicleStatus, now: Date) {
        let was = isLiveCharging
        defer {
            if was != isLiveCharging {
                diagnostics.record(
                    .state,
                    isLiveCharging ? "Charge started" : "Charge ended",
                    detail: Self.chargeLatchDetail(status)
                )
            }
        }

        if status.isCharging {
            lastChargingReadingAt = now
            isLiveCharging = true
            let level = status.batteryDetails?.batteryLevel.map(Double.init)
            let power = status.chargingDetails?.reportedPower
            liveChargeSession.record(
                date: now,
                level: level,
                power: power,
                energyAdded: status.chargingDetails?.chargeEnergyAdded,
                range: status.batteryDetails?.displayRange?.value
            )
            // Learn this car's taper from the car itself. Only fast charges: a
            // wall box holds its rate and its readings would flatten a curve that
            // is not flat.
            if let level, let power, power >= ChargeCurveProfile.minimumPowerKW, !isDemoMode {
                chargeCurveProfile.record(level: level, power: power)
                chargeCurveIsDirty = true
            }
            return
        }

        // "Complete", "disconnected", unplugged, or driving away: all statements
        // that this charge is over. Only silence gets the benefit of the doubt.
        if status.isPositivelyNotCharging {
            endCharge()
            return
        }
        guard let last = lastChargingReadingAt else {
            isLiveCharging = false
            return
        }
        guard now.timeIntervalSince(last) >= Self.chargingGrace else { return }
        endCharge()
    }

    private static func chargeLatchDetail(_ status: VehicleStatus) -> String {
        let state = status.chargingDetails?.chargingState ?? "nil"
        let power = status.chargingDetails?.chargerPower
        let powerText = power.map { String(format: "%.1f", $0) } ?? "nil"
        return "state=\(state) power=\(powerText)"
    }

    private func endCharge() {
        isLiveCharging = false
        lastChargingReadingAt = nil
        if !liveChargeSession.isEmpty { liveChargeSession.reset() }
        persistChargeCurve()
    }

    /// Writes the learned curve back, once, at the end of a session.
    func persistChargeCurve() {
        guard chargeCurveIsDirty, !isDemoMode else { return }
        guard let profile = selectedProfile, let vehicle = selectedVehicle,
              let record = vehicleRecord(serverID: profile.id, carID: vehicle.id) else { return }
        record.chargeCurve = chargeCurveProfile.encoded()
        try? container.mainContext.save()
        chargeCurveIsDirty = false
        diagnostics.record(
            .state,
            "Charging curve updated",
            detail: "\(chargeCurveProfile.sampleCount) readings"
        )
    }

    /// Loads what has been learned about the selected car.
    func loadChargeCurve() {
        guard let profile = selectedProfile, let vehicle = selectedVehicle,
              let record = vehicleRecord(serverID: profile.id, carID: vehicle.id) else {
            chargeCurveProfile = ChargeCurveProfile()
            return
        }
        chargeCurveProfile = ChargeCurveProfile.decoded(from: record.chargeCurve) ?? ChargeCurveProfile()
        chargeCurveIsDirty = false
    }

    /// Where the battery is heading, from what the car is reporting now.
    ///
    /// Rebuilt on read rather than stored: it is a function of the latest reading
    /// and the clock, and a stored copy would be a projection made at some earlier
    /// moment quietly presented as the current one.
    var chargeProjection: ChargeProjection? {
        guard isLiveCharging, let status else { return nil }
        guard let level = status.batteryDetails?.batteryLevel.map(Double.init) else { return nil }
        return ChargeProjection.make(
            level: level,
            limit: Double(status.chargingDetails?.reportedChargeLimit ?? 100),
            observedRate: liveChargeSession.observedRate(),
            power: status.chargingDetails?.reportedPower,
            usableCapacity: fleet.battery?.capacityNew,
            hoursToFull: status.chargingDetails?.timeToFullCharge,
            profile: chargeCurveProfile.isEmpty ? nil : chargeCurveProfile
        )
    }

    /// How long a drive survives readings that neither confirm nor deny it.
    ///
    /// Long enough to ride out a gap in the stream, short enough that a car that
    /// really has stopped does not sit on screen still driving.
    static let drivingGrace: TimeInterval = 5

    /// Decides whether the screen is still in a drive.
    private func updateDrivingLatch(_ status: VehicleStatus, now: Date) {
        let was = isLiveDriving
        defer {
            if was != isLiveDriving {
                diagnostics.record(
                    .state,
                    isLiveDriving ? "Drive started" : "Drive ended",
                    detail: "state=\(status.state ?? "nil") shift=\(status.drivingDetails?.shiftState ?? "nil")"
                )
            }
        }
        guard !status.isDriving else {
            lastDrivingReadingAt = now
            isLiveDriving = true
            return
        }
        // A statement that the journey is over ends it immediately; only silence
        // is given the benefit of the doubt.
        if status.isPositivelyNotDriving {
            isLiveDriving = false
            lastDrivingReadingAt = nil
            return
        }
        guard let last = lastDrivingReadingAt else {
            isLiveDriving = false
            return
        }
        guard now.timeIntervalSince(last) >= Self.drivingGrace else { return }
        isLiveDriving = false
        lastDrivingReadingAt = nil
    }

    /// Keeps the resolved place name in step with the reading on screen.
    ///
    /// The precision follows the car: a moving car is on a road, and the road is
    /// the answer. A car that has stopped — at a light or for the night — is at
    /// an address, and the house number is the point of asking.
    private func updateLivePlace(_ status: VehicleStatus?) {
        guard let status, let coordinate = placeCoordinate(for: status) else {
            livePlace.clear()
            return
        }
        livePlace.update(
            for: coordinate,
            precision: status.isDriving && !status.isStoppedInDrive ? .street : .address
        )
    }

    /// What the owner calls the place the car is in: the TeslaMate geofence around
    /// it, or nil outside all of them.
    var placeAlias: String? {
        guard let status else { return nil }
        // Without a live source the server answers with the geofence the last drive
        // ended in. That is still right for a parked car, and wrong for one that
        // has since driven off.
        guard !status.isDriving || isLiveSourceConnected else { return nil }
        if let alias = status.carGeodata?.geofence?.nilIfEmpty { return alias }
        // A sleeping car may report no position at all. It is where it last was.
        guard !status.isDriving, status.carGeodata?.location?.reported == nil else { return nil }
        return lastLiveStatus?.carGeodata?.geofence?.nilIfEmpty
    }

    /// Where the car is, in words: the owner's name for it, or else the address.
    var placeName: String? { placeAlias ?? livePlace.name }

    /// Cached client-side fallback name for a history coordinate. Pure read;
    /// observes `placeAddresses.revision` so SwiftUI updates as lookups finish.
    func cachedPlaceName(for coordinate: CoordinateDTO?) -> String? {
        placeAddresses.cachedName(for: coordinate)
    }

    /// Schedules reverse geocoding only for drives and charges whose
    /// server-reported address is absent.
    func enqueueMissingPlaceNames(for drives: [DriveRecord], charges: [ChargeRecord]) {
        var missing: [CoordinateDTO] = []
        for drive in drives {
            if drive.startAddress?.nilIfEmpty == nil, let start = drive.startCoordinate {
                missing.append(start)
            }
            if drive.endDate != nil, drive.endAddress?.nilIfEmpty == nil, let end = drive.endCoordinate {
                missing.append(end)
            }
        }
        for charge in charges {
            if charge.address?.nilIfEmpty == nil, let coordinate = charge.reportedCoordinate {
                missing.append(coordinate)
            }
        }
        guard !missing.isEmpty else { return }
        placeAddresses.enqueue(missing)
    }

    /// Schedules reverse geocoding for a single coordinate when the server
    /// supplied no address.
    func enqueueMissingPlaceName(serverAddress: String?, coordinate: CoordinateDTO?) {
        guard serverAddress?.nilIfEmpty == nil, let coordinate, coordinate.isReported else { return }
        placeAddresses.enqueue([coordinate])
    }

    /// The position worth naming, which is not always the one on this reading.
    ///
    /// A sleeping car reports nothing at all — no position, no tyre pressures, no
    /// lock state — and a parked car is asleep for most of its life. Falling back
    /// to the last reading taken while it was awake is the same rule the tyre
    /// diagram already follows, and it is right for the same reason: the car has
    /// not moved since, so that reading is still where it is.
    private func placeCoordinate(for status: VehicleStatus) -> CoordinateDTO? {
        let reported = status.carGeodata?.location.flatMap { $0.isReported ? $0 : nil }
        guard !status.isDriving else {
            // Mid-drive, a reading without a position is a gap in what the car
            // published rather than a car that has stopped reporting where it is.
            return reported ?? liveCoordinate
        }
        return reported ?? lastLiveStatus?.carGeodata?.location.flatMap { $0.isReported ? $0 : nil }
    }

    /// Rebuilds the drawn route, and writes it back only when it changed.
    ///
    /// The write is what matters. Observation notifies on assignment, not on
    /// difference, so assigning an identical route on every reading would invite
    /// exactly the redraw this exists to avoid.
    private func updateLiveMapRoute() {
        var next = liveMapRoute
        next.update(seed: liveRoute, live: liveTelemetry.routePath)
        if next != liveMapRoute { liveMapRoute = next }
    }

    /// Extends the drawn route with a single streamed coordinate in O(1),
    /// assigning back only when the route actually changed.
    private func appendLiveMapCoordinate(_ coordinate: CoordinateDTO) {
        var next = liveMapRoute
        next.appendLive(coordinate)
        if next != liveMapRoute { liveMapRoute = next }
    }

    private func clearDrivingLatch() {
        isLiveDriving = false
        lastDrivingReadingAt = nil
        liveCoordinate = nil
        liveDriveTotals.reset()
    }

    private func clearLiveMapRoute() {
        guard !liveMapRoute.isEmpty else { return }
        var next = liveMapRoute
        next.reset()
        liveMapRoute = next
    }

    /// Folds a streamed reading into the same state the poller writes.
    ///
    /// Kept on one path deliberately: a second way for status to arrive is a
    /// second set of rules about what counts as fresh.
    private func apply(streamed payload: StatusDataDTO, profile: ServerProfile, vehicle: Vehicle) {
        guard selectedProfile?.id == profile.id, selectedVehicle?.id == vehicle.id else { return }
        let previousState = status?.state
        let wasDriving = isLiveDriving
        let liveConnected = payload.isLiveSourceConnected ?? true
        if isLiveSourceConnected != liveConnected {
            isLiveSourceConnected = liveConnected
        }
        status = payload.status
        if let units = payload.units, units != serverUnits {
            statusUnits = units
        }
        statusFetchedAt = payload.drivingObservedAt ?? .now
        if isOffline { isOffline = false }

        if payload.status.reportsLiveTelemetry {
            lastLiveStatus = payload.status
            lastLiveStatusAt = statusFetchedAt
        }

        recordLive(payload.status, now: statusFetchedAt ?? .now)
        if wasDriving && !isLiveDriving {
            recomputeFleetStatistics(profile: profile, vehicle: vehicle)
        }
        refreshLiveRoute(profile: profile, vehicle: vehicle, status: payload.status)

        // With 30s status polling paused while live streaming is healthy, trigger
        // status notifications when any notification-relevant field changes.
        let preferences = IntelligenceNotificationPreferences.stored(in: userDefaults)
        let fingerprint = StatusNotificationFingerprint(
            profileID: profile.id,
            carID: vehicle.id,
            status: payload.status,
            preferences: preferences
        )
        if fingerprint != lastNotificationFingerprint {
            lastNotificationFingerprint = fingerprint
            let notifications = self.notifications
            let scope = VehicleNotificationScope(serverID: profile.id, carID: vehicle.id)
            let vehicleName = vehicle.name ?? "Your Tesla"
            let statusSnapshot = payload.status
            Task {
                await notifications.updateStatusNotifications(
                    status: statusSnapshot,
                    scope: scope,
                    vehicleName: vehicleName,
                    preferences: preferences
                )
            }
        }

        // A change of state is the one reading worth writing immediately: it is
        // what a cold launch reads back, and "driving" turning into "parked" is
        // not something to leave sitting in memory for the throttle.
        persistStreamed(
            status: payload.status,
            units: payload.units,
            profile: profile,
            vehicle: vehicle,
            immediately: previousState != payload.status.state
        )
    }

    /// Writes a streamed reading to the cache, at most every few seconds.
    private func persistStreamed(
        status: VehicleStatus,
        units: UnitsDTO?,
        profile: ServerProfile,
        vehicle: Vehicle,
        immediately: Bool
    ) {
        let fetchedAt = statusFetchedAt ?? .now
        let pending = PendingStatusWrite(
            status: status,
            units: units,
            profileID: profile.id,
            carID: vehicle.id,
            fetchedAt: fetchedAt
        )
        if !immediately, let last = lastStreamedPersistAt,
           fetchedAt.timeIntervalSince(last) < Cadence.streamedStatusPersist {
            unpersistedStreamedStatus = pending
            return
        }
        writeStatusCache(pending)
    }

    /// Writes whatever the throttle is still holding, if anything.
    private func flushStreamedStatus() {
        guard let pending = unpersistedStreamedStatus else { return }
        writeStatusCache(pending)
    }

    private func writeStatusCache(_ pending: PendingStatusWrite) {
        unpersistedStreamedStatus = nil
        lastStreamedPersistAt = pending.fetchedAt
        VehicleStatusCache(context: container.mainContext).save(
            status: pending.status,
            units: pending.units,
            serverID: pending.profileID,
            carID: pending.carID,
            fetchedAt: pending.fetchedAt
        )
    }

    /// Fetches the path of the drive in progress, once per drive.
    ///
    /// The map draws this behind the live samples so the route is whole from the
    /// moment the app opens, rather than starting at whatever the phone happened
    /// to be awake for.
    private func refreshLiveRoute(profile: ServerProfile, vehicle: Vehicle, status: VehicleStatus) {
        guard status.isDriving else { return }
        let key = LiveRouteKey(profileID: profile.id, carID: vehicle.id, since: status.stateSince?.value)
        // Called on every reading, so the common case has to be these two
        // comparisons and nothing else.
        let isNewDrive = key != liveRouteKey
        let isStale = liveRouteFetchedAt.map { Date.now.timeIntervalSince($0) >= Cadence.liveRoute } ?? true
        guard isNewDrive || isStale else { return }
        // A running fetch is left alone when it is only the age that has expired:
        // cancelling it would restart the same request every reading.
        if !isNewDrive, liveRouteTask != nil { return }
        liveRouteKey = key
        liveRouteFetchedAt = .now
        liveRouteTask?.cancel()
        liveRouteTask = Task { [weak self] in
            guard let self, let client = try? backendClient(for: profile) else { return }
            // Without a state timestamp, assume no drive has been running longer
            // than a couple of hours; the server segments per drive and only the
            // last segment is used, so an over-wide window costs bytes, not
            // correctness.
            let start = key.since ?? Date.now.addingTimeInterval(-2 * 3_600)
            let segments = try? await client.track(
                carID: vehicle.id,
                every: 5,
                maxPoints: 2_000,
                filter: DateRangeFilter(start: start),
                minimumSegmentPoints: 2
            )
            guard !Task.isCancelled, liveRouteKey == key,
                  selectedProfile?.id == profile.id, selectedVehicle?.id == vehicle.id else { return }
            // Segments are one per drive, oldest first: the drive in progress is
            // the last of them. A failed fetch leaves the previous route in place
            // rather than blanking the map.
            if let latest = segments?.last, !latest.isEmpty {
                liveRoute = latest
                updateLiveMapRoute()
            }
            liveRouteFetchedAt = .now
            liveRouteTask = nil
        }
    }

    /// No new frame means the normal latch never runs. Check it even if the
    /// socket and the broker are both connected, and before awaiting any I/O.
    func expireSilentDrive(now: Date = .now) {
        guard isLiveDriving, let last = lastDrivingReadingAt, let status,
              now.timeIntervalSince(last) >= VehicleStatus.driveTimeout else { return }
        let offline = status.offlineSnapshot(lastSeen: last)
        self.status = offline
        recordLive(offline, now: now)
        recomputeFleetStatistics()
    }

    func startStatusPolling() {
        guard !isDemoMode, let profile = selectedProfile, let vehicle = selectedVehicle else { return }
        let target = PollingTarget(profileID: profile.id, carID: vehicle.id)
        // Already polling this exact vehicle: leave the running task alone.
        if statusTask != nil, pollingTarget == target { return }
        // Otherwise the selection changed (or a vehicle only just became known,
        // as happens right after a server is saved) and the poller must retarget.
        stopStatusPolling()
        pollingTarget = target
        statusTask = Task { [weak self] in
            while !Task.isCancelled {
                if let self {
                    let now = Date.now
                    // Unchanged MQTT readings are coalesced. Ask for their age
                    // before a quiet drive times out, even on a healthy socket.
                    let quietDrive = self.lastDrivingReadingAt.map {
                        now.timeIntervalSince($0) >= VehicleStatus.driveTimeout / 2
                    } ?? false
                    self.expireSilentDrive(now: now)
                    if quietDrive || self.isOffline || !self.isStreamingLive || !self.isLiveSourceConnected {
                        await self.refreshStatus(profile: profile, vehicle: vehicle)
                    }
                }
                let interval = self?.statusPollingInterval ?? Cadence.statusForeground
                do { try await Task.sleep(for: interval) } catch { return }
            }
        }
    }

    func stopStatusPolling() {
        statusTask?.cancel()
        statusTask = nil
        pollingTarget = nil
    }

    func startHistoryPolling(immediately: Bool = true) {
        guard !isDemoMode, historyTask == nil, selectedProfile != nil, selectedVehicle != nil else { return }
        historyTask = Task { [weak self] in
            if !immediately {
                do { try await Task.sleep(for: Cadence.history) } catch { return }
            }
            while !Task.isCancelled {
                await self?.refreshHistory()
                do { try await Task.sleep(for: Cadence.history) } catch { return }
            }
        }
    }

    func stopHistoryPolling() {
        historyTask?.cancel()
        historyTask = nil
    }

    /// Syncs drive and charge history and recomputes the fleet totals.
    ///
    /// The first run for a vehicle pages the entire history so the totals are
    /// exact; later runs pull only the newest page.
    func refreshHistory() async {
        guard !isDemoMode, let profile = selectedProfile, let vehicle = selectedVehicle else { return }
        await runHistorySync(profile: profile, vehicle: vehicle)
    }

    /// The only way a sync is started, the first one included: a pull-to-refresh
    /// landing on top of one joins it rather than starting a second, and changing
    /// cars can always call it off.
    private func runHistorySync(profile: ServerProfile, vehicle: Vehicle, reportsProgress: Bool = false) async {
        if let historyRefreshTask {
            await historyRefreshTask.value
            return
        }
        let task = Task { [weak self] () -> Void in
            await self?.performHistorySync(profile: profile, vehicle: vehicle, reportsProgress: reportsProgress)
        }
        let refreshID = UUID()
        historyRefreshID = refreshID
        historyRefreshTask = task
        isSyncingHistory = true
        await task.value
        // A switch may have replaced this sync with the next car's while it was
        // awaited, and that one is still running.
        guard historyRefreshID == refreshID else { return }
        historyRefreshTask = nil
        historyRefreshID = nil
        isSyncingHistory = false
        startDetailPrefetch(profile: profile, vehicle: vehicle)
    }

    /// How many of the newest drives are fetched ahead of being opened: one
    /// request of sampled drives on a server that batches, a few kilobytes each
    /// once compressed. After the first time, only new drives.
    static let prefetchedDrives = 20

    /// Fetches the newest drives' details after a sync, so that opening one
    /// does not wait on the largest download the app makes.
    ///
    /// Its own task rather than part of the sync, so the sync is reported as
    /// finished without waiting for it; a car switch cancels it with the sync.
    private func startDetailPrefetch(profile: ServerProfile, vehicle: Vehicle) {
        guard !isDemoMode, !isOffline, isSelected(vehicle, on: profile),
              let client = try? client(for: profile) else { return }
        let target = CarIdentity(serverID: profile.id, carID: vehicle.id)
        if detailPrefetchTask != nil, detailPrefetchTarget == target { return }
        detailPrefetchTask?.cancel()
        detailPrefetchTarget = target
        let prefetchID = UUID()
        detailPrefetchID = prefetchID
        // The container, not just its context: a context whose container has
        // gone crashes on use, and this can outlive the environment that started it.
        let container = container
        detailPrefetchTask = Task { [weak self] in
            _ = await DriveRepository(context: container.mainContext).prefetchRecent(
                client: client, serverID: profile.id, carID: vehicle.id, limit: Self.prefetchedDrives
            )
            if let self, self.detailPrefetchID == prefetchID {
                self.detailPrefetchTask = nil
                self.detailPrefetchTarget = nil
                self.detailPrefetchID = nil
                self.startThumbnailPrewarm(profile: profile, vehicle: vehicle)
            }
        }
    }

    /// Loads existing disk-cached thumbnails for recent completed drives into
    /// memory in parallel so cold launches and foreground returns render
    /// immediately without placeholder flashes.
    func warmRecentThumbnails(isDark: Bool? = nil, limit: Int = RouteThumbnailPrewarmer.memoryWarmLimit) {
        guard !isDemoMode, let profile = selectedProfile, let vehicle = selectedVehicle else { return }
        let keys = DriveRepository(context: container.mainContext)
            .cachedCompleted(serverID: profile.id, carID: vehicle.id, limit: limit)
            .map(\.cacheKey)
        guard !keys.isEmpty else { return }
        let resolvedDark = isDark ?? AppAppearance.resolvedIsDark(userDefaults: userDefaults)
        let prewarmer = thumbnailPrewarmer
        Task(priority: .userInitiated) {
            await prewarmer.warmMemory(recordKeys: keys, isDark: resolvedDark)
        }
    }

    /// Pre-renders missing thumbnails for recently completed drives at low
    /// background priority so the activity list hits disk on first visit.
    private func startThumbnailPrewarm(profile: ServerProfile, vehicle: Vehicle) {
        guard !isDemoMode, !isOffline, isSelected(vehicle, on: profile) else { return }
        let target = CarIdentity(serverID: profile.id, carID: vehicle.id)
        if thumbnailPrewarmTask != nil, thumbnailPrewarmTarget == target { return }
        cancelThumbnailPrewarm()
        thumbnailPrewarmTarget = target
        let prewarmID = UUID()
        thumbnailPrewarmID = prewarmID
        let container = container
        let prewarmer = thumbnailPrewarmer
        let serverID = profile.id
        let carID = vehicle.id
        let primaryDark = AppAppearance.resolvedIsDark(userDefaults: userDefaults)
        let warmSecondary = AppAppearance.isSystem(userDefaults: userDefaults)

        thumbnailPrewarmTask = Task(priority: .utility) { [weak self] in
            let records = DriveRepository(context: container.mainContext).cachedCompleted(
                serverID: serverID,
                carID: carID,
                limit: RouteThumbnailPrewarmer.recentPrewarmLimit
            )
            let candidates = records.map {
                RouteThumbnailPrewarmer.Candidate(cacheKey: $0.cacheKey, driveID: $0.driveID)
            }
            let resolveRoute: @MainActor @Sendable (RouteThumbnailPrewarmer.Candidate) async -> [CoordinateDTO] = { candidate in
                if let cached = HistoryPreviews.shared.route(for: candidate.cacheKey) {
                    return cached
                }
                guard let payload = DriveRepository(context: container.mainContext).cachedDetailPayload(
                    serverID: serverID, carID: carID, driveID: candidate.driveID
                ) else { return [] }
                let simplified = await HistoryPreviews.route(from: payload)
                if !simplified.isEmpty {
                    HistoryPreviews.shared.store(route: simplified, for: candidate.cacheKey)
                }
                return simplified
            }

            _ = await prewarmer.prewarm(
                candidates: candidates,
                isDark: primaryDark,
                resolveRoute: resolveRoute
            )
            if warmSecondary, !Task.isCancelled {
                let secondary = Array(candidates.prefix(RouteThumbnailPrewarmer.secondaryAppearancePrewarmLimit))
                _ = await prewarmer.prewarm(
                    candidates: secondary,
                    isDark: !primaryDark,
                    resolveRoute: resolveRoute
                )
            }
            if let self, self.thumbnailPrewarmID == prewarmID {
                self.thumbnailPrewarmTask = nil
                self.thumbnailPrewarmTarget = nil
                self.thumbnailPrewarmID = nil
            }
        }
    }

    /// For tests: waits for the drives being fetched ahead, if any.
    func finishDetailPrefetch() async {
        await detailPrefetchTask?.value
    }

    /// For tests: waits for background thumbnail prewarming, if any.
    func finishThumbnailPrewarm() async {
        await thumbnailPrewarmTask?.value
    }

    private func isSelected(_ vehicle: Vehicle, on profile: ServerProfile) -> Bool {
        selectedProfile?.id == profile.id && selectedVehicle?.id == vehicle.id
    }

    /// - Parameter reportsProgress: true behind the preparation screen, which counts
    ///   what has arrived, and where alerts about it would be out of place. A leg that fails does not fail the preparation: a partial
    ///   history still beats sitting on a spinner.
    private func performHistorySync(profile: ServerProfile, vehicle: Vehicle, reportsProgress: Bool) async {
        let sync = FleetHistorySync(context: container.mainContext)
        let mode = sync.mode(serverID: profile.id, carID: vehicle.id)

        do {
            let client = try client(for: profile)
            _ = try await sync.run(
                client: client, serverID: profile.id, carID: vehicle.id, mode: mode
            ) { [weak self] progress in
                guard reportsProgress, let self else { return }
                self.preparation.drives = progress.drivesSeen
                self.preparation.charges = progress.chargesSeen
            }
            try Task.checkCancellation()
            if reportsProgress { preparation.step = .battery }
            await refreshBatteryHealth(profile: profile, vehicle: vehicle, client: client)
            // Kilowise Server computes lifetime totals in one query. Taking
            // them from the server is both faster and exact: the local sums are
            // only as complete as whatever history has been paged so far.
            let totals = try? await backendClient(for: profile).totals(carID: vehicle.id)
            guard !Task.isCancelled, isSelected(vehicle, on: profile) else { return }
            serverTotals = totals
            await refreshTrack(profile: profile, vehicle: vehicle)
            guard !Task.isCancelled else { return }
            isOffline = false
            if !reportsProgress { await publishInsightNotifications(profile: profile, vehicle: vehicle) }
        } catch {
            if error is CancellationError || Task.isCancelled { return }
            isOffline = true
            lastError = error.userFacingMessage
            diagnostics.record(.failure, error.userFacingMessage, detail: String(describing: error))
        }
        guard !Task.isCancelled, isSelected(vehicle, on: profile) else { return }
        if reportsProgress { preparation.step = .finishing }
        // Recompute from whatever landed, so a partial sync still improves things.
        recomputeFleetStatistics(profile: profile, vehicle: vehicle)
        historyRevision += 1
    }

    /// Announces anything unusual in the history that just arrived.
    ///
    /// This used to happen only while the Forecast page was on screen, so an
    /// owner who switched the alerts on and never opened that page got none.
    private func publishInsightNotifications(profile: ServerProfile, vehicle: Vehicle) async {
        let preferences = IntelligenceNotificationPreferences.stored(in: userDefaults)
        guard !isDemoMode, preferences.enabled, preferences.anomalies else { return }
        let context = container.mainContext
        let drives = DriveRepository(context: context)
            .cached(serverID: profile.id, carID: vehicle.id)
            .compactMap { AnalyticsDriveSample(record: $0) }
        guard !drives.isEmpty else { return }
        // No status: a low battery already has its own alert, with the threshold
        // the owner chose.
        let insights = await VehicleIntelligenceService.shared.insights(drives: drives, status: nil)
        await notifications.publishInsightNotifications(
            insights: insights,
            scope: VehicleNotificationScope(serverID: profile.id, carID: vehicle.id),
            vehicleName: vehicle.name ?? "Your Tesla",
            preferences: preferences
        )
    }

    private func refreshBatteryHealth(profile: ServerProfile, vehicle: Vehicle, client: any VehicleDataAPI) async {
        guard let dto = try? await client.batteryHealth(carID: vehicle.id).batteryHealth else { return }
        let context = container.mainContext
        let record = BatteryHealthRecord(serverID: profile.id, carID: vehicle.id, dto: dto)
        let key = record.cacheKey
        let descriptor = FetchDescriptor<BatteryHealthRecord>(predicate: #Predicate { $0.cacheKey == key })
        // The key is day-based, so overwrite today's observation rather than
        // inserting a duplicate against a unique constraint.
        if let existing = try? context.fetch(descriptor).first {
            existing.maxRange = dto.maxRange
            existing.currentRange = dto.currentRange
            existing.maxCapacity = dto.maxCapacity
            existing.currentCapacity = dto.currentCapacity
            existing.healthPercent = dto.batteryHealthPercentage
            existing.ratedEfficiency = dto.ratedEfficiency
            existing.observedAt = .now
        } else {
            context.insert(record)
        }
        try? context.save()
    }

    func recomputeFleetStatistics(profile: ServerProfile? = nil, vehicle: Vehicle? = nil) {
        guard let profile = profile ?? selectedProfile, let vehicle = vehicle ?? selectedVehicle else {
            fleet = FleetStatistics()
            return
        }
        let context = container.mainContext
        let sync = FleetHistorySync(context: context)
        let lastFullSync = sync.lastFullSync(serverID: profile.id, carID: vehicle.id)
        var computed = FleetStatisticsBuilder.build(
            drives: DriveRepository(context: context).cached(serverID: profile.id, carID: vehicle.id),
            charges: ChargeRepository(context: context).cached(serverID: profile.id, carID: vehicle.id),
            batteryHealth: latestBatteryHealth(serverID: profile.id, carID: vehicle.id),
            odometer: status?.odometer,
            lastFullSync: lastFullSync,
            isComplete: lastFullSync != nil,
            specification: specification(serverID: profile.id, carID: vehicle.id)
        )
        if let serverTotals { computed.applyServerTotals(serverTotals) }
        fleet = computed
    }

    /// Reuse the same daily window and freshness checks as the Insights page.
    private func refreshTrack(profile: ServerProfile, vehicle: Vehicle) async {
        guard isSelected(vehicle, on: profile) else { return }
        let result = await footprint(for: .pastYear, background: true)
        if case .failed(let message) = result, !Task.isCancelled {
            diagnostics.record(.failure, message)
        }
    }

    /// The owner's own figures for the selected car, if they supplied any.
    func specification(serverID: UUID, carID: Int) -> VehicleSpecification {
        guard let record = vehicleRecord(serverID: serverID, carID: carID) else { return .empty }
        return VehicleSpecification.sanitised(
            capacityNew: record.capacityNewOverride,
            maxRangeNew: record.maxRangeNewOverride
        )
    }

    /// What the pack table says the selected car left the factory with.
    ///
    /// Nil when the server reports no VIN, when the VIN does not decode, or when
    /// the table has nothing for that model, variant and factory. Every one of
    /// those is a "cannot tell", and the owner's own figure remains the only one
    /// the app will use until they say otherwise.
    var selectedPackMatch: BatteryPackMatch? {
        guard let profile = selectedProfile, let vehicle = selectedVehicle,
              let decoded = VINDecoder.decode(vehicle.vin),
              let variant = packVariant(serverID: profile.id, carID: vehicle.id) else { return nil }
        let match = BatteryPackCatalogue.shipped.match(vin: decoded, variant: variant)
        return match.candidates.isEmpty ? nil : match
    }

    /// The decoded VIN for the selected car, for the screens that explain where a
    /// suggestion came from.
    var selectedVIN: TeslaVIN? { VINDecoder.decode(selectedVehicle?.vin) }

    /// What is stored when the owner picks "not set".
    ///
    /// A nil column cannot carry that answer: nil already means "they have not
    /// said", which is what licenses the guess from the trim badge. Writing nil
    /// for an explicit clear made the guess come straight back, so the option
    /// could be tapped but never took.
    static let clearedPackVariant = "none"

    /// The variant to look a pack up with: the owner's choice, or a guess from
    /// the trim badge until they make one.
    func packVariant(serverID: UUID, carID: Int) -> VehicleVariant? {
        let record = vehicleRecord(serverID: serverID, carID: carID)
        let model = VINDecoder.decode(record?.vin)?.model
        if let stored = record?.packVariant {
            guard stored != Self.clearedPackVariant, let variant = VehicleVariant(rawValue: stored) else { return nil }
            return isOffered(variant, forModel: model) ? variant : nil
        }
        guard let model else { return nil }
        return VehicleVariant.suggestion(fromTrim: record?.trim, model: model)
    }

    /// Whether a variant is one the picker actually offers for this model.
    ///
    /// A stored value the list does not contain leaves the picker with no row to
    /// mark, which reads on screen as a control that ignores every tap.
    private func isOffered(_ variant: VehicleVariant, forModel model: String?) -> Bool {
        guard let model else { return true }
        return VehicleVariant.choices(forModel: model).contains(variant)
    }

    var selectedPackVariant: VehicleVariant? {
        guard let profile = selectedProfile, let vehicle = selectedVehicle else { return nil }
        return packVariant(serverID: profile.id, carID: vehicle.id)
    }

    /// Records the variant the owner confirmed, and re-derives everything that
    /// depends on the pack.
    func savePackVariant(_ variant: VehicleVariant?) {
        guard let profile = selectedProfile, let vehicle = selectedVehicle else { return }
        // A car cached in memory but never written to the store had no row to
        // save into, so the picker moved and then snapped back.
        let record = vehicleRecord(serverID: profile.id, carID: vehicle.id) ?? {
            let created = VehicleRecord(vehicle: vehicle)
            container.mainContext.insert(created)
            return created
        }()
        record.packVariant = variant?.rawValue ?? Self.clearedPackVariant
        try? container.mainContext.save()
        recomputeFleetStatistics(profile: profile, vehicle: vehicle)
        historyRevision += 1
    }

    var selectedSpecification: VehicleSpecification {
        guard let profile = selectedProfile, let vehicle = selectedVehicle else { return .empty }
        return specification(serverID: profile.id, carID: vehicle.id)
    }

    /// Stores the owner's figures and recomputes everything derived from them.
    ///
    /// Passing nil for a field clears it, which is how the derived value is
    /// restored — there is no separate reset path to keep in step.
    func saveSpecification(_ specification: VehicleSpecification) {
        guard let profile = selectedProfile, let vehicle = selectedVehicle,
              let record = vehicleRecord(serverID: profile.id, carID: vehicle.id) else { return }
        let clean = VehicleSpecification.sanitised(
            capacityNew: specification.capacityNew,
            maxRangeNew: specification.maxRangeNew
        )
        record.capacityNewOverride = clean.capacityNew
        record.maxRangeNewOverride = clean.maxRangeNew
        try? container.mainContext.save()
        recomputeFleetStatistics(profile: profile, vehicle: vehicle)
        historyRevision += 1
    }

    private func vehicleRecord(serverID: UUID, carID: Int) -> VehicleRecord? {
        let key = VehicleRecord.key(serverID: serverID, carID: carID)
        var descriptor = FetchDescriptor<VehicleRecord>(predicate: #Predicate { $0.cacheKey == key })
        descriptor.fetchLimit = 1
        return try? container.mainContext.fetch(descriptor).first
    }

    func latestBatteryHealth(serverID: UUID, carID: Int) -> BatteryHealthRecord? {
        let server = serverID.uuidString
        var descriptor = FetchDescriptor<BatteryHealthRecord>(
            predicate: #Predicate { $0.serverID == server && $0.carID == carID },
            sortBy: [SortDescriptor(\.observedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return try? container.mainContext.fetch(descriptor).first
    }

    func refreshStatus(profile: ServerProfile? = nil, vehicle: Vehicle? = nil) async {
        guard !isDemoMode else { return }
        guard let profile = profile ?? selectedProfile, let vehicle = vehicle ?? selectedVehicle else { return }
        if let statusRefreshTask {
            await statusRefreshTask.value
            return
        }
        let task = Task { [weak self] () -> Void in
            guard let self else { return }
            await self.performStatusRefresh(profile: profile, vehicle: vehicle)
        }
        let refreshID = UUID()
        statusRefreshID = refreshID
        statusRefreshTask = task
        await task.value
        if statusRefreshID == refreshID {
            statusRefreshTask = nil
            statusRefreshID = nil
        }
    }

    func requestStatusRefresh() {
        Task { [weak self] in await self?.refreshStatus() }
    }

    private func performStatusRefresh(profile: ServerProfile, vehicle: Vehicle) async {
        var notificationStatus: VehicleStatus?
        do {
            let previousFetch = statusFetchedAt
            let response = try await client(for: profile).status(carID: vehicle.id)
            // A newer stream frame may have arrived while this poll was in flight.
            guard selectedProfile?.id == profile.id, selectedVehicle?.id == vehicle.id,
                  statusFetchedAt == previousFetch else { return }
            if let liveConnected = response.isLiveSourceConnected, isLiveSourceConnected != liveConnected {
                isLiveSourceConnected = liveConnected
            }
            status = response.status
            if response.units != serverUnits {
                statusUnits = response.units
            }
            statusFetchedAt = response.drivingObservedAt ?? .now
            if isOffline { isOffline = false }
            diagnostics.record(
                .request,
                "Status polled: \(response.status.state ?? "unknown")",
                detail: Diagnostics.describe(response.status)
            )
            notificationStatus = response.status
            // The odometer feeds the logged-versus-actual distance figures.
            recomputeFleetStatistics(profile: profile, vehicle: vehicle)
            // Also from here, not only from the stream: a server without an event
            // stream still has the route of the drive in progress, and the map
            // should show it there too.
            recordLive(response.status, now: statusFetchedAt ?? .now)
            refreshLiveRoute(profile: profile, vehicle: vehicle, status: response.status)
            VehicleStatusCache(context: container.mainContext).save(
                status: response.status,
                units: response.units,
                serverID: profile.id,
                carID: vehicle.id,
                fetchedAt: statusFetchedAt ?? .now
            )
            if response.status.reportsLiveTelemetry {
                lastLiveStatus = response.status
                lastLiveStatusAt = statusFetchedAt ?? .now
            }
        } catch {
            if error is CancellationError || Task.isCancelled { return }
            isOffline = true
            lastError = error.userFacingMessage
            diagnostics.record(.failure, error.userFacingMessage, detail: String(describing: error))
        }

        let preferences = IntelligenceNotificationPreferences.stored(in: userDefaults)
        if let notificationStatus {
            lastNotificationFingerprint = StatusNotificationFingerprint(
                profileID: profile.id,
                carID: vehicle.id,
                status: notificationStatus,
                preferences: preferences
            )
            await notifications.updateStatusNotifications(
                status: notificationStatus,
                scope: VehicleNotificationScope(serverID: profile.id, carID: vehicle.id),
                vehicleName: vehicle.name ?? "Your Tesla",
                preferences: preferences
            )
        }
    }

    private func persistVehicles(_ values: [Vehicle]) {
        let context = container.mainContext
        for vehicle in values {
            let key = VehicleRecord.key(serverID: vehicle.serverID, carID: vehicle.id)
            let descriptor = FetchDescriptor<VehicleRecord>(predicate: #Predicate { $0.cacheKey == key })
            if let record = try? context.fetch(descriptor).first { record.update(vehicle) }
            else { context.insert(VehicleRecord(vehicle: vehicle)) }
        }
        try? context.save()
    }

    private func cachedVehicles(serverID: UUID) -> [Vehicle] {
        let id = serverID.uuidString
        let descriptor = FetchDescriptor<VehicleRecord>(predicate: #Predicate { $0.serverID == id })
        return ((try? container.mainContext.fetch(descriptor)) ?? []).map(\.vehicle)
    }

    private func restoreLastLiveStatus(profile: ServerProfile, vehicle: Vehicle) {
        let cached = VehicleStatusCache(context: container.mainContext)
            .loadLastLive(serverID: profile.id, carID: vehicle.id)
        lastLiveStatus = cached?.status
        lastLiveStatusAt = cached?.fetchedAt
    }

    private func restoreCachedStatus(profile: ServerProfile, vehicle: Vehicle) {
        guard let cached = VehicleStatusCache(context: container.mainContext).load(serverID: profile.id, carID: vehicle.id) else {
            status = nil
            statusUnits = cachedSettings(serverID: profile.id)
            statusFetchedAt = nil
            restoreLastLiveStatus(profile: profile, vehicle: vehicle)
            return
        }
        status = cached.status
        statusUnits = cached.units ?? cachedSettings(serverID: profile.id)
        statusFetchedAt = cached.fetchedAt
        // Before the place is resolved, not after: a cold launch onto a sleeping
        // car has no position on the newest reading, and the fallback is the last
        // one taken while it was awake.
        restoreLastLiveStatus(profile: profile, vehicle: vehicle)
        updateLivePlace(cached.status)
    }

    private func cachedSettings(serverID: UUID) -> UnitsDTO? {
        let id = serverID.uuidString
        let descriptor = FetchDescriptor<GlobalSettingsRecord>(predicate: #Predicate { $0.serverID == id })
        guard let record = try? container.mainContext.fetch(descriptor).first else { return nil }
        return UnitsDTO(
            unitOfLength: record.lengthUnit,
            unitOfPressure: record.pressureUnit,
            unitOfTemperature: record.temperatureUnit
        )
    }

    private func persistSettings(_ value: GlobalSettingsDataDTO, serverID: UUID) {
        let id = serverID.uuidString
        let descriptor = FetchDescriptor<GlobalSettingsRecord>(predicate: #Predicate { $0.serverID == id })
        if let record = try? container.mainContext.fetch(descriptor).first {
            record.lengthUnit = value.settings.teslamateUnits?.unitOfLength
            record.pressureUnit = value.settings.teslamateUnits?.unitOfPressure
            record.temperatureUnit = value.settings.teslamateUnits?.unitOfTemperature
            record.updatedAt = .now
        } else {
            container.mainContext.insert(GlobalSettingsRecord(serverID: serverID, units: value.settings.teslamateUnits))
        }
        try? container.mainContext.save()
    }

    private func isDemoModeStored() -> Bool {
        if userDefaults.object(forKey: Self.demoModeKey) != nil {
            return userDefaults.bool(forKey: Self.demoModeKey)
        }
        guard userDefaults.object(forKey: Self.legacyDemoModeKey) != nil else { return false }
        let enabled = userDefaults.bool(forKey: Self.legacyDemoModeKey)
        userDefaults.set(enabled, forKey: Self.demoModeKey)
        userDefaults.removeObject(forKey: Self.legacyDemoModeKey)
        return enabled
    }

    private func setDemoModeStored(_ enabled: Bool) {
        userDefaults.set(enabled, forKey: Self.demoModeKey)
        userDefaults.removeObject(forKey: Self.legacyDemoModeKey)
    }

    private static let demoModeKey = "kilowise.demo-mode.enabled"
    private static let legacyDemoModeKey = "tessalytics.demo-mode.enabled"
}

