import SwiftUI

/// How long ago, in as few characters as it takes.
enum RelativeTime {
    static func short(since date: Date, now: Date = .now, locale: Locale = AppText.locale) -> String {
        text(since: date, now: now, style: .short, locale: locale)
    }

    /// Spelled out, for inside a sentence: "3 hours ago".
    static func full(since date: Date, now: Date = .now, locale: Locale = AppText.locale) -> String {
        text(since: date, now: now, style: .full, locale: locale)
    }

    private static func text(
        since date: Date, now: Date, style: RelativeDateTimeFormatter.UnitsStyle, locale: Locale
    ) -> String {
        // A clock a second ahead of the server's must not read "in 1 second".
        guard now.timeIntervalSince(date) >= 60 else { return locale.appString("just now") }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.unitsStyle = style
        return formatter.localizedString(for: date, relativeTo: now)
    }
}

struct EmptyState: View {
    @Environment(\.locale) private var locale
    let title: String
    let message: String
    let symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: symbol)
                .font(.largeTitle.weight(.light))
                .foregroundStyle(DS.textTertiary)
                .accessibilityHidden(true)
            Headline(lead: locale.appString(title), role: .metric)
            Text(locale.appString(message))
                .textRole(.body)
                .foregroundStyle(DS.textSecondary)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 180, alignment: .leading)
        .padding(.vertical, 24)
        .accessibilityElement(children: .combine)
    }
}

/// Shown in place of a chart that needs more history than has been recorded.
///
/// Says what is missing and how much there is, because a new owner has to be able
/// to tell "still filling up" from "broken".
struct ChartNeedsMoreHistory: View {
    @Environment(\.locale) private var locale
    /// What the chart is waiting for, as a noun phrase.
    let needs: String
    var have: String?

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "hourglass")
                .font(.title3)
                .foregroundStyle(DS.textTertiary)
                .accessibilityHidden(true)
            Text("Still collecting").textRole(.title).foregroundStyle(DS.textPrimary)
            Text([locale.appFormat("Needs %@.", locale.appString(needs)), have].compactMap { $0 }.joined(separator: " "))
                .textRole(.caption)
                .foregroundStyle(DS.textSecondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, minHeight: 120)
        .accessibilityElement(children: .combine)
    }
}

struct LoadingPanel: View {
    @Environment(\.locale) private var locale
    let title: String

    var body: some View {
        VStack(alignment: .leading) {
            HStack(spacing: 12) {
                ProgressView()
                Text(locale.appString(title)).textRole(.body).foregroundStyle(DS.textSecondary)
            }
            .frame(maxWidth: .infinity, minHeight: 60)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Grey shapes where a card is about to be.
struct SkeletonCard: View {
    var height: CGFloat = 92

    var body: some View {
        VStack(alignment: .leading) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: DS.insetRadius, style: .continuous).fill(DS.track).frame(width: 74)
                VStack(alignment: .leading, spacing: 8) {
                    Capsule().fill(DS.track).frame(height: 12)
                    Capsule().fill(DS.track).frame(width: 120, height: 10)
                    Spacer(minLength: 0)
                }
            }
            .frame(height: height - 2 * DS.cardPadding)
        }
        .accessibilityHidden(true)
    }
}

struct OfflineBanner: View {
    var body: some View {
        Label("Offline — showing synchronized data", systemImage: "icloud.slash.fill")
            .textRole(.caption)
            .foregroundStyle(Tone.fast.text)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Tone.fast.wash, in: .rect(cornerRadius: DS.insetRadius, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("offline-banner")
    }
}

/// Something went wrong, in words, with the button that tries again.
struct ErrorCard: View {
    @Environment(\.locale) private var locale
    let title: String
    let message: String
    var retry: (() -> Void)?

    var body: some View {
        GlassCard {
            Label(locale.appString(title), systemImage: "exclamationmark.triangle.fill")
                .textRole(.title)
                .foregroundStyle(Tone.fast.text)
            Text(locale.appString(message)).textRole(.body).foregroundStyle(DS.textSecondary)
            if let retry {
                Button("Try again", action: retry).buttonStyle(.bordered)
            }
        }
    }
}

/// The same on a page without cards: what went wrong, what to do about it.
struct Trouble: View {
    @Environment(\.locale) private var locale
    let title: String
    let message: String
    var retry: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Headline(lead: locale.appString(title))
            Text(locale.appString(message))
                .textRole(.body)
                .foregroundStyle(DS.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let retry { Button("Try again", action: retry).buttonStyle(.prominent) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
