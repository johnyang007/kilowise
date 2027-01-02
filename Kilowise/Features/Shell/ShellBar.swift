import SwiftUI

/// What is open in the shell: which page, what has been pushed on each, and the
/// sheets the button beside the tabs opens.
@MainActor
@Observable
final class ShellModel {
    var page: MainTabView.Page
    var paths: [MainTabView.Page: NavigationPath] = [:]
    var activity: LatestActivity?
    var isChoosingVehicle = false
    var isSearching = false
    var scrollToTopCount: [MainTabView.Page: Int] = [:]

    init(page: MainTabView.Page = .vehicle) { self.page = page }

    /// A detail page has the whole screen, and so has the search panel.
    var showsBar: Bool { (paths[page]?.isEmpty ?? true) && !(page == .activity && isSearching) }

    /// Pushes onto the page on screen.
    func open(_ route: some Hashable) { paths[page, default: NavigationPath()].append(route) }

    func requestScrollToTop(_ page: MainTabView.Page) { scrollToTopCount[page, default: 0] += 1 }

    func path(_ page: MainTabView.Page) -> Binding<NavigationPath> {
        Binding { self.paths[page] ?? NavigationPath() } set: { self.paths[page] = $0 }
    }
}

private struct ShellBarIsInlineKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var shellBarIsInline: Bool {
        get { self[ShellBarIsInlineKey.self] }
        set { self[ShellBarIsInlineKey.self] = newValue }
    }
}

/// The three pages between the settings button on the left and the trailing
/// action on the right, drawn in three floating glass islands.
struct ShellBar<Leading: View, Trailing: View>: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Namespace private var namespace
    @Binding var page: MainTabView.Page
    let isWide: Bool
    var onReselect: (MainTabView.Page) -> Void = { _ in }
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing

    /// Slightly tighter in landscape and wide split columns so the bar fits
    /// inside a single sidebar column without losing 44 pt touch targets.
    private var isInline: Bool { isWide || verticalSizeClass == .compact }

    var body: some View {
        ShellGlassGroup {
            HStack(spacing: isWide ? 12 : 0) {
                leading
                    .environment(\.shellBarIsInline, isInline)
                if !isWide { Spacer(minLength: 10) }
                HStack(spacing: 2) {
                    ForEach(MainTabView.Page.allCases, id: \.self) { tab($0) }
                }
                .padding(isInline ? 2 : 4)
                .modifier(ShellSurface(shape: .capsule, isInteractive: true))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("shell-tabs")
                if !isWide { Spacer(minLength: 10) }
                trailing
                    .environment(\.shellBarIsInline, isInline)
            }
        }
        // Past this a tab bar cannot grow without covering the page. Holding a
        // tab shows it large instead, which is what the system's own does.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func tab(_ tab: MainTabView.Page) -> some View {
        let isSelected = tab == page
        return Button {
            Haptics.selection()
            guard tab != page else {
                onReselect(tab)
                return
            }
            withAnimation(reduceMotion ? nil : DS.stateAnimation) { page = tab }
        } label: {
            Image(systemName: isSelected ? tab.selectedSymbol : tab.symbol)
                .font(.system(size: isInline ? 19 : 21, weight: .medium))
                .foregroundStyle(isSelected ? Tone.live.text : DS.textPrimary)
                .frame(width: isInline ? 52 : 58, height: 44)
                .background {
                    if isSelected {
                        Capsule().fill(Tone.live.wash).matchedGeometryEffect(id: "page", in: namespace)
                    }
                }
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(locale.appString(tab.title))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityShowsLargeContentViewer {
            Label(locale.appString(tab.title), systemImage: tab.selectedSymbol)
        }
        .accessibilityIdentifier("tab-\(tab.rawValue)")
    }
}

struct ShellActionLabel: View {
    @Environment(\.shellBarIsInline) private var isInline
    let symbol: String

    private var diameter: CGFloat { isInline ? 48 : 52 }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: isInline ? 19 : 21, weight: .medium))
            .foregroundStyle(DS.textPrimary)
            .frame(width: diameter, height: diameter)
            .modifier(ShellSurface(shape: .circle, isInteractive: true))
            .contentShape(.circle)
    }
}

/// Groups sibling glass controls so iOS 26 composites them in a single Liquid Glass pass.
struct ShellGlassGroup<Content: View>: View {
    var spacing: CGFloat? = nil
    @ViewBuilder let content: Content

    init(spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

/// Native Liquid Glass on iOS 26+, with a translucent material fallback on earlier systems.
struct ShellSurface<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    let shape: S
    var isInteractive = false
    var tint: Color? = nil

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(glass, in: shape)
        } else {
            content.background {
                shape.fill(.ultraThinMaterial)
                    .overlay { shape.fill(DS.surface.opacity(opaque ? 1 : 0.48)) }
                    .overlay {
                        if let tint {
                            shape.fill(tint.opacity(Tone.washOpacity))
                        }
                    }
                    .overlay {
                        shape.strokeBorder(
                            LinearGradient(colors: [.white.opacity(0.58), DS.textSecondary.opacity(0.26), DS.hairline],
                                           startPoint: .top, endPoint: .bottom),
                            lineWidth: 0.8
                        )
                    }
                    .shadow(color: .black.opacity(0.055), radius: 9, y: 4)
                    .allowsHitTesting(false)
            }
        }
    }

    @available(iOS 26.0, *)
    private var glass: Glass {
        var style = Glass.regular
        if let tint { style = style.tint(tint) }
        if isInteractive { style = style.interactive() }
        return style
    }
}

enum ShellMetrics {
    /// How much of the bottom of a page the bar and its margin take.
    static let barInset: CGFloat = 72
    static let margin: CGFloat = 20
}
