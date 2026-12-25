import SwiftUI

/// Keep native form controls and scrolling sections on the same canvas as the main pages.
struct SettingsPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        List {
            Group { content }
                .listRowBackground(DS.surface)
                .listRowInsets(EdgeInsets(top: 8, leading: DS.pagePadding, bottom: 8, trailing: DS.pagePadding))
                .listRowSeparator(.hidden)
                .listSectionSeparator(.hidden)
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.custom(16))
        .environment(\.defaultMinListRowHeight, 50)
        .textCase(nil)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .readableColumn()
        .pageCanvas()
    }
}

/// A value normally lines up at the trailing edge. Longer values and large
/// type get a second line with the same leading edge as the title.
struct SettingsLabel: View {
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .body) private var iconWidth = 22.0
    let title: String
    let symbol: String
    var tone: Tone = .neutral
    var detail: String?

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(tone == .neutral ? DS.textPrimary : tone.text)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            if let detail, !detail.isEmpty {
                let value = Text(locale.appString(detail))
                    .textRole(.caption)
                    .foregroundStyle(DS.textSecondary)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        label
                        Spacer(minLength: 0)
                        value
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        label
                        value
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                label.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minHeight: 30)
        .padding(.vertical, 2)
        .contentShape(.rect)
    }

    private var label: some View {
        Text(locale.appString(title))
            .font(.body)
            .foregroundStyle(tone == .alert ? tone.text : DS.textPrimary)
    }
}

/// A sentence under a group of rows.
struct SettingsNote: View {
    @Environment(\.locale) private var locale
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(locale.appString(text))
            .textRole(.caption)
            .foregroundStyle(DS.textTertiary)
    }
}

/// A line of explanation inside a group, marked when it is a warning.
struct SettingsMessage: View {
    @Environment(\.locale) private var locale
    let text: String
    var tone: Tone = .neutral
    var symbol: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
            Text(locale.appString(text)).frame(maxWidth: .infinity, alignment: .leading)
        }
        .textRole(.caption)
        .foregroundStyle(tone.text)
        .accessibilityElement(children: .combine)
    }
}
