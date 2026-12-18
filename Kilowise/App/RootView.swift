import SwiftUI

struct RootView: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        Group {
            #if DEBUG
            // The first-run screen exists only between adding a server and its
            // history arriving — a window neither a test nor a screenshot run
            // can otherwise stand in. Checked before the phase, because that
            // window is milliseconds wide when there is no server to talk to.
            if ProcessInfo.processInfo.arguments.contains("-ui-preparing") {
                PreparingView(
                    progress: .init(step: .history, drives: 412, charges: 96, isCountingHistory: true),
                    serverName: "Garage"
                )
            } else {
                phaseContent
            }
            #else
            phaseContent
            #endif
        }
        .tint(Tone.live.text)
        .followsChosenAppearance()
    }

    @ViewBuilder private var phaseContent: some View {
        Group {
            switch environment.phase {
            case .loading:
                ProgressView("Opening Kilowise…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .pageCanvas()
            case .onboarding:
                OnboardingView()
            case .preparing:
                PreparingView(
                    progress: environment.preparation,
                    serverName: environment.selectedProfile?.name,
                    onSkip: { environment.finishPreparing() }
                )
            case .ready:
                MainTabView(page: initialPage)
            }
        }
    }

    /// Where a test or a screenshot run asks to start.
    private var initialPage: MainTabView.Page {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-ui-activity") { return .activity }
        if arguments.contains("-ui-insights") { return .insights }
        #endif
        return .vehicle
    }
}
