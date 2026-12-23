import SwiftUI

/// What is open in the shell: which page, what has been pushed on each, and the
/// sheets the button beside the tabs opens.
@MainActor
@Observable
final class ShellModel {
    var page: MainTabView.Page
    var paths: [MainTabView.Page: NavigationPath] = [:]
    var isChoosingVehicle = false
    var isSearching = false
    var hasActiveActivityFilter = false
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
        HStack(spacing: 12) {
            HStack(spacing: 0) {
                ForEach(MainTabView.Page.allCases, id: \.self) { tab($0) }
            }
            .padding(4)
            .modifier(ShellSurface(shape: .capsule))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("shell-tabs")
            if !isWide { Spacer(minLength: 0) }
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
                    .font(.system(size: 19, weight: .medium))
                    .frame(height: 24)
                Text(locale.appString(tab.title))
                    .textRole(isInline ? .body : .micro)
                    .fontWeight(.semibold)
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? Tone.live.text : DS.textSecondary)
            .padding(.horizontal, isInline ? 16 : 6)
            .minimumScaleFactor(0.75)
            .frame(minWidth: isInline ? 74 : 60, minHeight: isInline ? 44 : 52)
            .background {
                if isSelected {
                    Capsule().fill(Tone.live.wash).matchedGeometryEffect(id: "page", in: namespace)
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

/// The face of the button beside the tabs: a symbol, or a word or two.
struct ShellActionLabel: View {
    @Environment(\.shellBarIsInline) private var isInline
    var symbol: String?
    var text: String?
    var showsChevron = false
    var isActive = false

    private var minimumSize: CGFloat { isInline ? 52 : 60 }

    var body: some View {
        Group {
            if let text {
                HStack(spacing: 4) {
                    Text(text).textRole(.caption).fontWeight(.bold).lineLimit(2).minimumScaleFactor(0.8)
                        .multilineTextAlignment(.center)
                    if showsChevron {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(DS.textSecondary)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, showsChevron ? 12 : 10)
                .frame(maxWidth: showsChevron ? 116 : 96)
            } else if let symbol {
                Image(systemName: symbol).font(.system(size: 19, weight: .semibold))
            }
        }
        .foregroundStyle(isActive ? Tone.live.text : DS.textPrimary)
        .frame(minWidth: minimumSize, minHeight: minimumSize)
        .modifier(ShellSurface(shape: .capsule))
        .overlay {
            if isActive {
                Capsule().fill(Tone.live.wash).allowsHitTesting(false)
            }
        }
        .contentShape(.capsule)
    }
}

/// What floats over a page: nearly opaque, so that what passes underneath does
/// not have to be read through it.
struct ShellSurface<S: InsettableShape>: ViewModifier {
    let shape: S

    func body(content: Content) -> some View {
        content
            .background(DS.surface.opacity(0.92), in: shape)
            .background(.ultraThinMaterial, in: shape)
            .overlay { shape.strokeBorder(DS.hairline, lineWidth: 1).allowsHitTesting(false) }
            .shadow(color: .black.opacity(0.14), radius: 14, y: 8)
    }
}

enum ShellMetrics {
    /// How much of the bottom of a page the bar and its margin take.
    static let barInset: CGFloat = 76
    static let margin: CGFloat = 20
}
