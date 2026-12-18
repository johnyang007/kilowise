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
                    guard !isSelected else { return }
                    Haptics.selection()
                    withAnimation(reduceMotion ? nil : DS.stateAnimation) { selection = option.value }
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
