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

/// The three pages, and beside them the one control the page on screen needs
/// most. Drawn rather than a system tab bar, which has no room for the second.
struct ShellBar<Action: View>: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Namespace private var namespace
    @Binding var page: MainTabView.Page
    let isWide: Bool
    var onReselect: (MainTabView.Page) -> Void = { _ in }
    @ViewBuilder let action: Action

    /// Icon over name on a phone held upright. Side by side where height is
    /// what there is least of, or width what there is most of.
    private var isInline: Bool { isWide || verticalSizeClass == .compact }

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 0) {
                ForEach(MainTabView.Page.allCases, id: \.self) { tab($0) }
            }
            .padding(4)
            .modifier(ShellSurface(shape: .capsule))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("shell-tabs")
            action
                .environment(\.shellBarIsInline, isInline)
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
            let layout = isInline
                ? AnyLayout(HStackLayout(spacing: 7))
                : AnyLayout(VStackLayout(spacing: 2))
            layout {
                Image(systemName: tab.symbol)
                    .font(.system(size: 21, weight: .medium))
                    .frame(height: 24)
                Text(locale.appString(tab.title))
                    .textRole(isInline ? .body : .micro)
                    .fontWeight(.semibold)
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? Tone.live.text : DS.textPrimary)
            .padding(.horizontal, isInline ? 16 : 6)
            .minimumScaleFactor(0.75)
            .frame(minWidth: isInline ? 74 : 44, maxWidth: isWide ? nil : .infinity, minHeight: isInline ? 44 : 52)
            .background {
                if isSelected {
                    Capsule().fill(DS.textPrimary.opacity(0.085)).matchedGeometryEffect(id: "page", in: namespace)
                }
            }
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityShowsLargeContentViewer {
            Label(locale.appString(tab.title), systemImage: tab.symbol)
        }
        .accessibilityIdentifier("tab-\(tab.rawValue)")
    }
}

struct ShellActionLabel: View {
    @Environment(\.shellBarIsInline) private var isInline
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 24, weight: .medium))
            .foregroundStyle(DS.textPrimary)
            .frame(width: isInline ? 52 : 60, height: isInline ? 52 : 60)
            .modifier(ShellSurface(shape: .circle))
            .contentShape(.circle)
    }
}

/// Material over scrolling content with a solid fallback for Reduce Transparency.
struct ShellSurface<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    let shape: S

    func body(content: Content) -> some View {
        content.background {
            shape.fill(.ultraThinMaterial)
                .overlay { shape.fill(DS.surface.opacity(opaque ? 1 : 0.48)) }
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

enum ShellMetrics {
    /// How much of the bottom of a page the bar and its margin take.
    static let barInset: CGFloat = 76
    static let margin: CGFloat = 20
}
