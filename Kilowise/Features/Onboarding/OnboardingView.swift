import SwiftUI

/// A verified result belongs to the exact draft that was tested. Editing the
/// address or credentials invalidates it in ServerConnectionModel.
struct OnboardingView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.locale) private var locale
    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var model = ServerConnectionModel()

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                SettingsPage {
                    Section {
                        Image(systemName: "car.fill").font(.largeTitle).foregroundStyle(Tone.live.text)
                            .accessibilityHidden(true)
                        Headline(lead: locale.appString("Connect your server."), detail: locale.appString("Understand every drive."))
                            .padding(.vertical, 6)
                    }
                    ServerConnectionSections(model: model)
                    if let result = model.result {
                        Section { ConnectionChecks(result: result).padding(.vertical, 6) }.id("checks")
                    }
                    Section {
                        Link(destination: URL(string: "https://github.com/johnyang007/kilowise-server")!) {
                            Label("Kilowise Server setup guide", systemImage: "arrow.up.right.square")
                                .frame(minHeight: 44)
                        }
                    } footer: {
                        SettingsNote("Nothing in this app can unlock, start or wake your car.")
                    }
                    if inlineActions { Section { actions } }
                }
                .onChange(of: model.isTesting) {
                    if !model.isTesting {
                        proxy.scrollTo(model.errorMessage == nil ? "checks" : "connection-error", anchor: .center)
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !inlineActions {
                    actions.padding(.horizontal, 20).padding(.vertical, 8)
                        .readableColumn(480).background(DS.canvas)
                }
            }
            .navigationTitle("Kilowise")
            .navigationBarTitleDisplayMode(.inline)
            .disabled(model.isSaving)
        }
        .accessibilityIdentifier("onboarding-screen")
    }

    private var inlineActions: Bool { verticalSize == .compact || typeSize.isAccessibilitySize }

    private var actions: some View {
        VStack(spacing: 6) {
            AdaptiveRow(spacing: 10) {
                Button {
                    Task { await model.test() }
                } label: {
                    Text(model.isTesting ? "Testing securely…" : "Test Connection")
                }
                .buttonStyle(.quiet)
                .disabled(model.isTesting || model.draft.serverURL.isEmpty)
                .accessibilityIdentifier("test-connection")
                Button { Task { _ = await model.save(to: environment) } } label: {
                    Text("Save and start")
                }
                .buttonStyle(.prominent)
                .disabled(!model.isVerified || model.isTesting)
                .accessibilityIdentifier("save-profile")
            }
            Button { environment.enterDemoMode() } label: {
                Label("Explore Demo", systemImage: "play.circle.fill").frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Tone.live.text)
            .disabled(model.isTesting)
            .accessibilityHint("Opens Kilowise with generated sample vehicle data")
            .accessibilityIdentifier("explore-demo")
        }
    }
}
