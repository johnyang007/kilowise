import SwiftUI

/// A panel over a map that rests at three heights.
///
/// Not a system sheet: those become a window in the middle of an iPad, and the
/// one over a full-screen cover has to be dismissed before the cover is.
struct MapDrawer<Header: View, Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @Binding var detent: DrawerDetent
    /// The height there is to open into.
    let available: CGFloat
    let label: String
    @ViewBuilder let header: Header
    @ViewBuilder let content: Content
    @State private var headerHeight: CGFloat = 76
    @GestureState private var pull: CGFloat = 0

    private var height: CGFloat {
        let resting = detent.height(in: available, header: headerHeight)
        return min(max(resting - pull, headerHeight), DrawerDetent.full.height(in: available, header: headerHeight))
    }

    var body: some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: DS.cardRadius, topTrailingRadius: DS.cardRadius, style: .continuous
        )
        VStack(spacing: 0) {
            handle
            ScrollView { content.padding(.horizontal, DS.pagePadding).padding(.bottom, 16) }
                .scrollDismissesKeyboard(.immediately)
                .accessibilityHidden(detent == .collapsed)
        }
        .frame(height: height, alignment: .top)
        .clipped()
        .frame(maxWidth: .infinity)
        .background {
            if #available(iOS 26.0, *) {
                Color.clear
                    .glassEffect(.regular, in: shape)
                    .ignoresSafeArea(edges: .bottom)
            } else {
                shape.fill(.regularMaterial).ignoresSafeArea(edges: .bottom)
            }
        }
        .overlay(alignment: .top) {
            if #available(iOS 26.0, *) {
                EmptyView()
            } else {
                shape.strokeBorder(DS.hairline, lineWidth: 1).allowsHitTesting(false)
            }
        }
    }

    private var handle: some View {
        VStack(spacing: 10) {
            Capsule().fill(DS.textTertiary).frame(width: 36, height: 5).accessibilityHidden(true)
            header
        }
        .padding(.top, 8)
        .padding(.bottom, 12)
        .padding(.horizontal, DS.pagePadding)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { headerHeight = $0 }
        .contentShape(.rect)
        .onTapGesture { move(to: detent == .collapsed ? .half : .collapsed) }
        .gesture(
            DragGesture(coordinateSpace: .global)
                .updating($pull) { value, state, _ in state = value.translation.height }
                .onEnded { value in
                    let resting = detent.height(in: available, header: headerHeight)
                    move(to: .nearest(
                        to: resting - value.predictedEndTranslation.height, in: available, header: headerHeight
                    ))
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(locale.appString(label))
        .accessibilityValue(locale.appString(detent.title))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { move(to: detent == .collapsed ? .half : .collapsed) }
        .accessibilityAdjustableAction { direction in
            move(to: direction == .increment ? detent.next : detent.previous)
        }
        .accessibilityIdentifier("map-drawer")
    }

    private func move(to next: DrawerDetent) {
        if next != detent { Haptics.selection() }
        withAnimation(reduceMotion ? nil : DS.stateAnimation) { detent = next }
    }
}

enum DrawerDetent: Int, CaseIterable, Sendable {
    case collapsed, half, full

    var title: String {
        switch self {
        case .collapsed: "Collapsed"
        case .half: "Half open"
        case .full: "Open"
        }
    }

    var next: DrawerDetent { DrawerDetent(rawValue: rawValue + 1) ?? self }
    var previous: DrawerDetent { DrawerDetent(rawValue: rawValue - 1) ?? self }

    /// `header` is measured, because it is what shows when collapsed and it grows
    /// with the text size.
    func height(in available: CGFloat, header: CGFloat) -> CGFloat {
        switch self {
        case .collapsed: header
        case .half: max(min(available * 0.46, 420), header)
        // Leaves the map's own controls in reach.
        case .full: max(available - 68, header)
        }
    }

    static func nearest(to height: CGFloat, in available: CGFloat, header: CGFloat) -> DrawerDetent {
        allCases.min {
            abs($0.height(in: available, header: header) - height) < abs($1.height(in: available, header: header) - height)
        } ?? .half
    }
}
