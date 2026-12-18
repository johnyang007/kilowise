import SwiftUI

/// Three steps: what this is, where the server is, and whether it answered.
struct OnboardingView: View {
    enum Step: Int, CaseIterable {
        case welcome, server, verified

        var title: String {
            switch self {
            case .welcome: "Welcome"
            case .server: "Server"
            case .verified: "Verify"
            }
        }
    }

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step: Step
    @State private var model: ServerConnectionModel

    init(step: Step = .welcome, model: ServerConnectionModel = ServerConnectionModel()) {
        _step = State(initialValue: step)
        _model = State(initialValue: model)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                StepIndicator(step: step)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .readableColumn()
                // Not a paged TabView: that could be swiped to a verification
                // page with nothing on it.
                Group {
                    switch step {
                    case .welcome: welcome
                    case .server: server
                    case .verified: verified
                    }
                }
                .frame(maxHeight: .infinity)
                .transition(.opacity)
            }
            .pageCanvas()
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 10) { actions }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .readableColumn(460)
                    .background(DS.canvas)
            }
            .navigationTitle("Kilowise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if step != .welcome {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { go(to: step == .verified ? .server : .welcome) } label: {
                            Label("Back", systemImage: "chevron.left")
                        }
                        .accessibilityIdentifier("onboarding-back")
                    }
                }
            }
        }
        .accessibilityIdentifier("onboarding-screen")
    }

    // MARK: - Steps

    private var welcome: some View {
        DetailPage(maximumWidth: 460) {
            VStack(spacing: 10) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(.largeTitle, weight: .semibold))
                    .foregroundStyle(Tone.live.text)
                    .frame(width: 92, height: 92)
                    .background(Tone.live.wash, in: .circle)
                    .accessibilityHidden(true)
                Text("Understand every drive.")
                    .textRole(.reading)
                    .foregroundStyle(DS.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text("Connect your backend, or explore the demo.")
                    .textRole(.body)
                    .foregroundStyle(DS.textSecondary)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)

            GlassCard(spacing: 18) {
                FeatureRow(
                    title: "Deploy the backend first",
                    detail: "Run Tessalytics Backend beside TeslaMate, then enter its address.",
                    symbol: "shippingbox.fill", tone: .live
                )
                FeatureRow(
                    title: "Direct and private",
                    detail: "Your device connects straight to your own server.",
                    symbol: "lock.shield.fill", tone: .charge
                )
                FeatureRow(
                    title: "It only reads",
                    detail: "Nothing in this app can unlock, start or wake your car.",
                    symbol: "eye.fill", tone: .fast
                )
            }

            Link(destination: URL(string: "https://github.com/echo-cool/tessalytics-backend")!) {
                Label("Tessalytics Backend setup guide", systemImage: "arrow.up.right.square")
                    .textRole(.body)
                    .foregroundStyle(Tone.live.text)
                    .padding(.vertical, 10)
            }
        }
    }

    private var server: some View {
        SettingsPage { ServerConnectionSections(model: model) }
    }

    @ViewBuilder private var verified: some View {
        DetailPage(maximumWidth: 460) {
            if let result = model.result {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 54))
                        .foregroundStyle(Tone.charge.text)
                        .accessibilityHidden(true)
                    Text("Connection verified")
                        .textRole(.reading)
                        .foregroundStyle(DS.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Text("Kilowise is ready to save this server securely.")
                        .textRole(.body)
                        .foregroundStyle(DS.textSecondary)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
                GlassCard { ConnectionChecks(result: result) }
            }
            if let message = model.errorMessage {
                SettingsMessage(text: message, tone: .alert, symbol: "exclamationmark.triangle.fill")
            }
        }
    }

    @ViewBuilder private var actions: some View {
        switch step {
        case .welcome:
            Button { environment.enterDemoMode() } label: {
                Label("Explore Demo", systemImage: "play.circle.fill")
            }
            .buttonStyle(.prominent)
            .accessibilityHint("Opens Kilowise with generated sample vehicle data")
            .accessibilityIdentifier("explore-demo")
            Button { go(to: .server) } label: {
                Label("Configure server", systemImage: "server.rack")
            }
            .buttonStyle(.quiet)
            .accessibilityIdentifier("configure-server")
        case .server:
            Button {
                Task {
                    await model.test()
                    if model.isVerified { go(to: .verified) }
                }
            } label: {
                Text(model.isTesting ? "Testing securely…" : "Test Connection")
            }
            .buttonStyle(.prominent)
            .disabled(model.isTesting || model.draft.serverURL.isEmpty)
            .accessibilityIdentifier("test-connection")
        case .verified:
            Button { Task { _ = await model.save(to: environment) } } label: {
                Label("Save Securely", systemImage: "key.fill")
            }
            .buttonStyle(.prominent)
            .disabled(model.isSaving)
            .accessibilityIdentifier("save-profile")
        }
    }

    private func go(to next: Step) {
        withAnimation(reduceMotion ? nil : DS.stateAnimation) { step = next }
    }
}

private struct StepIndicator: View {
    @Environment(\.locale) private var locale
    let step: OnboardingView.Step

    var body: some View {
        HStack(spacing: 8) {
            ForEach(OnboardingView.Step.allCases, id: \.self) { item in
                Capsule()
                    .fill(item.rawValue <= step.rawValue ? Tone.live.fill : DS.track)
                    .frame(height: 5)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Setup progress")
        .accessibilityValue(locale.appFormat(
            "Step %1$@ of %2$@, %3$@",
            "\(step.rawValue + 1)", "\(OnboardingView.Step.allCases.count)", locale.appString(step.title)
        ))
    }
}

private struct FeatureRow: View {
    @Environment(\.locale) private var locale
    let title: String
    let detail: String
    let symbol: String
    let tone: Tone

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.headline)
                .foregroundStyle(tone.text)
                .frame(width: 38, height: 38)
                .background(tone.wash, in: .rect(cornerRadius: 11, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(locale.appString(title)).textRole(.title).foregroundStyle(DS.textPrimary)
                Text(locale.appString(detail)).textRole(.caption).foregroundStyle(DS.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}
