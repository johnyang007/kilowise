import SwiftUI

/// A choice between a few views of the same page.
///
/// Drawn rather than a system segmented picker, which truncates instead of
/// growing: "Aufzeichnungen" beside "Ladevorgänge" has to wrap at larger text
/// sizes, not lose its end.
struct SegmentedCapsule<Value: Hashable>: View {
    struct Option: Identifiable {
        let value: Value
        let title: String
        /// Names the segment for a test: `segment-<name>`.
        let name: String
        var id: Value { value }
    }

    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var namespace
    @Binding var selection: Value
    let options: [Option]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let isSelected = option.value == selection
                Button {
                    $selection.selectSegment(option.value, reduceMotion: reduceMotion)
                } label: {
                    Text(locale.appString(option.title))
                        .textRole(.caption)
                        .fontWeight(isSelected ? .semibold : .medium)
                        .foregroundStyle(isSelected ? DS.canvas : DS.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 19, style: .continuous)
                                    .fill(DS.textPrimary)
                                    .matchedGeometryEffect(id: "selection", in: namespace)
                            }
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("segment-\(option.name)")
            }
        }
        .padding(3)
        .background(DS.track, in: .rect(cornerRadius: 22, style: .continuous))
    }
}

private extension Binding where Value: Equatable {
    @MainActor func selectSegment(_ value: Value, reduceMotion: Bool) {
        guard value != wrappedValue else { return }
        Haptics.selection()
        withAnimation(reduceMotion ? nil : DS.stateAnimation) { wrappedValue = value }
    }
}

extension View {
    /// Attach to the page content. The capsule displays the cases in declaration order.
    func swipeToChangeSegment<Value: CaseIterable & Equatable>(_ selection: Binding<Value>) -> some View {
        modifier(SegmentSwipe(selection: selection))
    }
}

private struct SegmentSwipe<Value: CaseIterable & Equatable>: ViewModifier {
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selection: Value

    func body(content: Content) -> some View {
        content
            .contentShape(.rect)
            .simultaneousGesture(
                DragGesture(minimumDistance: 20, coordinateSpace: .global)
                    .onEnded { drag in
                        guard let next = segmentAfterSwipe(
                            from: selection, translation: drag.translation, layoutDirection: layoutDirection
                        ) else { return }
                        $selection.selectSegment(next, reduceMotion: reduceMotion)
                    }
            )
    }
}

func segmentAfterSwipe<Value: CaseIterable & Equatable>(
    from current: Value, translation: CGSize, layoutDirection: LayoutDirection
) -> Value? {
    let distance = abs(translation.width)
    guard distance >= 40, distance > abs(translation.height) * 1.5 else { return nil }
    let cases = Array(Value.allCases)
    guard let index = cases.firstIndex(of: current) else { return nil }
    let forward = (translation.width < 0) == (layoutDirection == .leftToRight)
    let next = index + (forward ? 1 : -1)
    return cases.indices.contains(next) ? cases[next] : nil
}
