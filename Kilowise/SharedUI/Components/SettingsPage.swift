import SwiftUI

/// A page of grouped rows: settings, and everything reached from them.
struct SettingsPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        List {
            Group { content }
                .listRowBackground(DS.surface)
                .listRowSeparatorTint(DS.hairline)
        }
        .scrollContentBackground(.hidden)
        .readableColumn()
        .pageCanvas()
    }
}

/// A row that names something, with its symbol in a tinted square.
struct SettingsLabel: View {
    @Environment(\.locale) private var locale
    let title: String
    let symbol: String
    var tone: Tone = .live
    /// What it is currently set to, or a word about what is inside.
    var detail: String?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(tone.text)
                .frame(width: 30, height: 30)
                .background(tone.wash, in: .rect(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(locale.appString(title))
                    .textRole(.body)
                    .foregroundStyle(tone == .alert ? tone.text : DS.textPrimary)
                if let detail {
                    Text(locale.appString(detail))
                        .textRole(.caption)
                        .foregroundStyle(DS.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 2)
        .contentShape(.rect)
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
