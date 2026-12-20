import SwiftUI

/// The sentence a page opens with: what is true, then the number behind it.
struct Headline: View {
    let lead: String
    var detail: String?
    var role = TextRole.headline
    /// Colours the first sentence, for the few that are a warning.
    var tone: Tone?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(lead).foregroundStyle(tone?.text ?? DS.textPrimary)
            if let detail { Text(detail).foregroundStyle(DS.textSecondary) }
        }
        .textRole(role)
        .multilineTextAlignment(.leading)
        // German and French need a third line. Anything longer is cut by nobody:
        // the page scrolls.
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// What a page without cards is ruled with.
struct Hairline: View {
    var body: some View {
        Rectangle().fill(DS.hairline).frame(height: 1).accessibilityHidden(true)
    }
}

/// A part of a page: a rule, what it is about, and what there is to say of it.
struct PlainSection<Content: View>: View {
    @Environment(\.locale) private var locale
    let title: String
    var subtitle: String?
    /// Draws the chevron, for a section that opens a page of its own.
    var opens = false
    @ViewBuilder let content: Content

    init(_ title: String, subtitle: String? = nil, opens: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.opens = opens
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Hairline()
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(locale.appString(title))
                            .textRole(.caption)
                            .foregroundStyle(DS.textSecondary)
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        if opens { DisclosureChevron() }
                    }
                    if let subtitle {
                        Text(locale.appString(subtitle))
                            .textRole(.micro)
                            .foregroundStyle(DS.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                content
            }
            .padding(.top, 16)
            .padding(.bottom, 18)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }
}

/// A figure with its name above it, for a row of them on the page itself.
struct Figure: View {
    @Environment(\.locale) private var locale
    let title: String
    let value: String
    var role = TextRole.metric
    var tone: Tone?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(locale.appString(title))
                .textRole(.caption)
                .foregroundStyle(DS.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Text(value)
                .textRole(role)
                .foregroundStyle(tone?.text ?? DS.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .rollingNumber(value)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(locale.appString(title))
        .accessibilityValue(value)
    }
}

/// A name on a pill floating over a map.
struct MapPill: View {
    let text: String
    var symbol: String? = "arrow.up.left.and.arrow.down.right"

    var body: some View {
        HStack(spacing: 6) {
            Text(text).lineLimit(1)
            if let symbol { Image(systemName: symbol).font(.caption2.weight(.bold)) }
        }
        .textRole(.micro)
        .foregroundStyle(DS.textPrimary)
        .padding(.horizontal, 12)
        .frame(minHeight: 32)
        .background(.regularMaterial, in: .capsule)
    }
}
