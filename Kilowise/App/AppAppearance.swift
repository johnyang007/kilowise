import SwiftUI
import UIKit

/// Light, dark, or whatever the phone is doing.
enum AppAppearance: String, CaseIterable, Identifiable, Sendable {
    case system, light, dark

    static let storageKey = "app-appearance"

    var id: Self { self }

    var title: String {
        switch self {
        case .system: "Automatic"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }

    @MainActor
    static func resolvedIsDark(userDefaults: UserDefaults = .standard) -> Bool {
        let stored = userDefaults.string(forKey: storageKey)
            .flatMap(AppAppearance.init(rawValue:)) ?? .system
        switch stored {
        case .light: return false
        case .dark: return true
        case .system:
            let style = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first?.traitCollection.userInterfaceStyle ?? UITraitCollection.current.userInterfaceStyle
            return style == .dark
        }
    }

    static func isSystem(userDefaults: UserDefaults = .standard) -> Bool {
        let stored = userDefaults.string(forKey: storageKey)
            .flatMap(AppAppearance.init(rawValue:)) ?? .system
        return stored == .system
    }
}

extension View {
    /// Applies the chosen appearance to the whole window.
    ///
    /// Set on the window rather than with `preferredColorScheme`, which a sheet
    /// does not inherit and which does not reliably go back to the phone's own
    /// setting once it has been given a value.
    func followsChosenAppearance() -> some View {
        background { WindowAppearanceReader().frame(width: 0, height: 0).accessibilityHidden(true) }
    }
}

private struct WindowAppearanceReader: View {
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system

    var body: some View { WindowAppearance(style: appearance.interfaceStyle) }
}

private struct WindowAppearance: UIViewRepresentable {
    let style: UIUserInterfaceStyle

    final class Probe: UIView {
        var style = UIUserInterfaceStyle.unspecified { didSet { apply() } }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }
        private func apply() {
            guard let window, window.overrideUserInterfaceStyle != style else { return }
            window.overrideUserInterfaceStyle = style
        }
    }

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) { probe.style = style }
}
