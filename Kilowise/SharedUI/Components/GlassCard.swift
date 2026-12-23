import SwiftUI

/// The card every screen is built from.
struct GlassCard<Content: View>: View {
    var padding: CGFloat = DS.cardPadding
    var spacing: CGFloat = 12
    @ViewBuilder let content: Content

    init(padding: CGFloat = DS.cardPadding, spacing: CGFloat = 12, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DS.cardRadius, style: .continuous)
        VStack(alignment: .leading, spacing: spacing) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.surface, in: shape)
            .overlay { shape.strokeBorder(DS.hairline, lineWidth: 1).allowsHitTesting(false) }
            .contentShape(shape)
    }
}

/// The line at the top of a card: what it is, and what it is measured in or when.
struct CardHeader<Trailing: View>: View {
    @Environment(\.locale) private var locale
    let title: String
    var subtitle: String?
    @ViewBuilder let trailing: Trailing

    init(_ title: String, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(locale.appString(title))
                    .textRole(.title)
                    .foregroundStyle(DS.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(locale.appString(subtitle))
                        .textRole(.micro)
                        .foregroundStyle(DS.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
    }
}

extension CardHeader where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil) {
        self.init(title, subtitle: subtitle) { EmptyView() }
    }
}

/// The chevron that says a card goes somewhere.
struct DisclosureChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.caption.weight(.bold))
            .foregroundStyle(DS.textTertiary)
            .accessibilityHidden(true)
    }
}

/// A titled card, for the detail pages.
struct SectionCard<Content: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder let content: Content

    init(_ title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        GlassCard {
            CardHeader(title, subtitle: subtitle)
            content
        }
    }
}

/// One figure and what it is. The value is first because it is what is read.
struct MetricTile: View {
    @Environment(\.locale) private var locale
    let title: String
    let value: String
    var detail: String?
    var tone: Tone = .neutral
    /// Draws the tile on its own inset surface, for a grid of them in a card.
    var isInset = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(locale.appString(title))
                .textRole(.micro)
                .foregroundStyle(DS.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Text(locale.appString(value))
                .textRole(.metric)
                .foregroundStyle(DS.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .rollingNumber(value)
            if let detail {
                Text(locale.appString(detail))
                    .textRole(.micro)
                    .foregroundStyle(tone.text)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(isInset ? 12 : 0)
        .frame(maxHeight: isInset ? .infinity : nil, alignment: .topLeading)
        .background(isInset ? DS.elevated : .clear, in: .rect(cornerRadius: DS.insetRadius, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(locale.appString(title))
        .accessibilityValue([value, detail].compactMap { $0 }.map(locale.appString).joined(separator: ", "))
    }
}

/// Side by side normally; stacked at accessibility text sizes, where three
/// columns would leave each figure room for one character.
struct AdaptiveRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var spacing: CGFloat = 12
    @ViewBuilder let content: Content

    init(spacing: CGFloat = 12, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
            : AnyLayout(HStackLayout(alignment: .top, spacing: spacing))
        layout { content }
    }
}

/// What sits at the far end of an `AdaptiveRow`: against the right edge while the
/// row is a row, and against the left once large text has stacked it.
struct RowEnd<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) { content }
            .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
    }
}

/// A grid of inset tiles: two across on a phone, more where there is room, and
/// never a row of one left over where a different count would fill the rows.
struct TileGrid<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var minimumWidth: CGFloat = 140
    @ViewBuilder let content: Content

    init(minimumWidth: CGFloat = 140, @ViewBuilder content: () -> Content) {
        self.minimumWidth = minimumWidth
        self.content = content()
    }

    var body: some View {
        TileLayout(minimumWidth: dynamicTypeSize.isAccessibilitySize ? 260 : minimumWidth, spacing: 8) { content }
    }
}

struct TileLayout: Layout {
    let minimumWidth: CGFloat
    let spacing: CGFloat

    /// As many columns as fit, stepped down while that leaves a single tile on
    /// its own in the last row.
    static func columns(count: Int, width: CGFloat, minimumWidth: CGFloat, spacing: CGFloat) -> Int {
        guard count > 1, width.isFinite else { return 1 }
        let most = min(max(Int((width + spacing) / (minimumWidth + spacing)), 1), count)
        return (2...max(most, 2)).reversed().first { $0 <= most && count % $0 != 1 } ?? most
    }

    private func rows(_ subviews: Subviews, width: CGFloat) -> (columns: Int, tile: CGFloat, heights: [CGFloat]) {
        let columns = Self.columns(count: subviews.count, width: width, minimumWidth: minimumWidth, spacing: spacing)
        let tile = max((width - spacing * CGFloat(columns - 1)) / CGFloat(columns), 0)
        let heights = stride(from: 0, to: subviews.count, by: columns).map { start in
            subviews[start..<min(start + columns, subviews.count)]
                .map { $0.sizeThatFits(.init(width: tile, height: nil)).height }
                .max() ?? 0
        }
        return (columns, tile, heights)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? minimumWidth * 2 + spacing
        let heights = rows(subviews, width: width).heights
        return CGSize(width: width, height: heights.reduce(0, +) + spacing * CGFloat(max(heights.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (columns, tile, heights) = rows(subviews, width: bounds.width)
        var y = bounds.minY
        for (row, height) in heights.enumerated() {
            for column in 0..<columns where row * columns + column < subviews.count {
                subviews[row * columns + column].place(
                    at: CGPoint(x: bounds.minX + CGFloat(column) * (tile + spacing), y: y),
                    proposal: ProposedViewSize(width: tile, height: height)
                )
            }
            y += height + spacing
        }
    }
}

struct DetailRow: View {
    @Environment(\.locale) private var locale
    let title: String
    let value: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                label
                Spacer(minLength: 12)
                reading.multilineTextAlignment(.trailing)
            }
            VStack(alignment: .leading, spacing: 2) {
                label
                reading
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .textRole(.body)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(locale.appString(title))
        .accessibilityValue(locale.appString(value))
    }

    private var label: some View { Text(locale.appString(title)).foregroundStyle(DS.textSecondary) }
    private var reading: some View { Text(locale.appString(value)).foregroundStyle(DS.textPrimary) }
}

/// Leading-edge dismiss control for sheets and full-screen covers.
struct DismissButton: View {
    @Environment(\.dismiss) private var dismiss
    var title = "Done"

    var body: some View {
        Button(LocalizedStringKey(title)) { dismiss() }
            .accessibilityIdentifier("dismiss-button")
    }
}

/// A round glass control floating over a map.
struct FloatingControl: View {
    @Environment(\.locale) private var locale
    let title: String
    let symbol: String
    var isOn = false
    let action: () -> Void

    var body: some View {
        Button(action: action) { FloatingControlLabel(symbol: symbol, isOn: isOn) }
            .buttonStyle(.plain)
            .accessibilityLabel(locale.appString(title))
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct FloatingControlLabel: View {
    let symbol: String
    var isOn = false

    var body: some View {
        Image(systemName: symbol)
            .font(.body.weight(.semibold))
            .foregroundStyle(isOn ? Tone.live.text : DS.textPrimary)
            .frame(width: 44, height: 44)
            .background(.regularMaterial, in: .circle)
            .overlay { Circle().strokeBorder(DS.hairline, lineWidth: 1) }
            .contentShape(.circle)
    }
}

/// Limits a column to a width that can be read, and centres it.
extension View {
    func readableColumn(_ maximum: CGFloat = DS.readableWidth) -> some View {
        frame(maxWidth: maximum).frame(maxWidth: .infinity)
    }

    /// The standard page: canvas behind, page margins either side.
    func pageCanvas() -> some View {
        background { DS.canvas.ignoresSafeArea() }
    }
}

/// A scrolling detail page, which is most of the app.
struct DetailPage<Content: View>: View {
    var maximumWidth: CGFloat = DS.readableWidth
    @ViewBuilder let content: Content

    init(maximumWidth: CGFloat = DS.readableWidth, @ViewBuilder content: () -> Content) {
        self.maximumWidth = maximumWidth
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(spacing: DS.cardSpacing) { content }
                .padding(.horizontal, DS.pagePadding)
                .padding(.vertical, 8)
                .readableColumn(maximumWidth)
        }
        .pageEdges(readableWidth: maximumWidth)
        .pageCanvas()
    }
}

private struct PageReachesEdgesKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether the page's column spans the window, so that only the page
    /// margins stand between its content and the window's edges.
    var pageReachesEdges: Bool {
        get { self[PageReachesEdgesKey.self] }
        set { self[PageReachesEdgesKey.self] = newValue }
    }
}

private struct PageEdgesReader: ViewModifier {
    let readableWidth: CGFloat
    @State private var reachesEdges = false

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: Bool.self, of: { $0.size.width <= readableWidth }) { reachesEdges = $0 }
            .environment(\.pageReachesEdges, reachesEdges)
    }
}

extension View {
    /// Measures the page, for content that runs edge to edge when the column does.
    /// `readableWidth` is the one the page's column is limited to.
    func pageEdges(readableWidth: CGFloat) -> some View {
        modifier(PageEdgesReader(readableWidth: readableWidth))
    }

    /// A map in a page, out past the page margins to the window's edges with
    /// square corners. Where the column stops short of the edges, as in a wide
    /// window, it stays a rounded card inside the margins instead.
    func pageMap(cornerRadius: CGFloat = DS.insetRadius, bordered: Bool = false) -> some View {
        modifier(PageMapShape(cornerRadius: cornerRadius, bordered: bordered))
    }
}

private struct PageMapShape: ViewModifier {
    @Environment(\.pageReachesEdges) private var reachesEdges
    let cornerRadius: CGFloat
    /// Outlines the card. An edge-to-edge map has no edges to outline.
    let bordered: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: reachesEdges ? 0 : cornerRadius, style: .continuous)
        content
            .clipShape(shape)
            .overlay { if bordered && !reachesEdges { shape.strokeBorder(DS.hairline, lineWidth: 1) } }
            .contentShape(shape)
            .padding(.horizontal, reachesEdges ? -DS.pagePadding : 0)
    }
}

/// Tells a page how wide it actually is, so it can choose one column or two.
struct WidthReader<Content: View>: View {
    @ViewBuilder let content: (Bool) -> Content

    var body: some View {
        GeometryReader { proxy in
            content(proxy.size.width >= DS.wideLayoutWidth)
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
}
