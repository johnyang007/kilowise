import SwiftUI

/// Which charts the live screen draws while the car is driving.
///
/// Someone watching the battery on a long trip and someone watching power out of
/// a junction want different screens, and neither wants to scroll past the
/// other's. So this is a choice rather than a default, including the choice of
/// none.
struct LiveChartSettingsView: View {
    @Environment(\.locale) private var locale
    @AppStorage(LiveChartPreferences.metricsKey)
    private var storedMetrics = LiveChartPreferences.defaultEncodedMetrics
    @AppStorage(LiveChartPreferences.windowKey)
    private var storedWindowMinutes = LiveChartPreferences.defaultWindowMinutes

    private var preferences: LiveChartPreferences {
        LiveChartPreferences.decode(metrics: storedMetrics, windowMinutes: storedWindowMinutes)
    }

    var body: some View {
        SettingsPage {
            Section {
                ForEach(LiveChartMetric.allCases) { metric in
                    Toggle(isOn: binding(for: metric)) {
                        SettingsLabel(title: metric.title, symbol: metric.symbol)
                    }
                    .tint(Tone.live.fill)
                    .accessibilityIdentifier("live-chart-toggle-\(metric.rawValue)")
                }
            } header: {
                Text("Charts while driving")
            } footer: {
                SettingsNote("Drawn on the full-screen live view while the car is moving.")
            }

            Section {
                Picker("How far back", selection: windowBinding) {
                    ForEach(LiveChartPreferences.windowChoices, id: \.self) { minutes in
                        Text(locale.appFormat("%@ min", "\(minutes)")).tag(minutes)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("live-chart-window")
            } header: {
                Text("How far back")
            } footer: {
                SettingsNote("Kept in memory for fifteen minutes, then discarded.")
            }
        }
        .navigationTitle("Live charts")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("live-chart-settings")
    }

    private func binding(for metric: LiveChartMetric) -> Binding<Bool> {
        Binding(
            get: { preferences.contains(metric) },
            set: { storedMetrics = preferences.setting(metric, enabled: $0).encodedMetrics }
        )
    }

    private var windowBinding: Binding<Int> {
        Binding(get: { preferences.windowMinutes }, set: { storedWindowMinutes = $0 })
    }
}
