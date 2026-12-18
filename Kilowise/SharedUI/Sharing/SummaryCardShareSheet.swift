import SwiftUI
import UIKit

/// What goes on a shared card, as plain values.
///
/// `ImageRenderer` builds a view graph that inherits nothing from the screen, so
/// a card that read the environment would trap. Everything it says is decided
/// before it is drawn.
struct SummaryCardContent: Identifiable, Equatable {
    struct Figure: Identifiable, Equatable {
        let label: String
        let value: String
        var id: String { label }
    }

    enum Picture: Equatable {
        case route([CoordinateDTO])
        case curve([Double], Tone)
    }

    let id: String
    let title: String
    /// Whose car, and when. A figure without a date outlives its own truth.
    let subtitle: String
    let figures: [Figure]
    let picture: Picture

    /// The sentence that travels beside the image, for a mail body or a search.
    var text: String {
        ([title, subtitle] + figures.map { "\($0.label): \($0.value)" }).joined(separator: "\n")
    }

    static func subtitle(car: String?, date: Date?) -> String {
        [car?.nilIfEmpty ?? "Tesla", date?.appFormatted(date: .abbreviated, time: .shortened)]
            .compactMap { $0 }
            .joined(separator: " · ")
    }
}

/// The card itself, laid out at one width wherever it ends up.
struct SummaryCard: View {
    static let width: CGFloat = 360
    static let pictureHeight: CGFloat = 200

    let content: SummaryCardContent
    /// The map under a route, when it arrived.
    var map: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            picture.frame(width: Self.width, height: Self.pictureHeight)
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(content.title).textRole(.metric).foregroundStyle(DS.textPrimary).lineLimit(3)
                    Text(content.subtitle).textRole(.caption).foregroundStyle(DS.textSecondary)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .topLeading), count: 2), spacing: 14) {
                    ForEach(content.figures) { figure in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(figure.label).textRole(.micro).foregroundStyle(DS.textSecondary)
                            Text(figure.value).textRole(.metric).foregroundStyle(DS.textPrimary)
                                .lineLimit(1).minimumScaleFactor(0.6)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Text(verbatim: "Kilowise")
                    .textRole(.micro)
                    .foregroundStyle(DS.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(18)
        }
        .frame(width: Self.width)
        .background(DS.surface)
        // One size for everybody: the card is a picture, read on someone else's
        // screen, not a page of this reader's text.
        .dynamicTypeSize(.large)
    }

    @ViewBuilder private var picture: some View {
        switch content.picture {
        case .route(let route):
            if let map {
                Image(uiImage: map).resizable().aspectRatio(contentMode: .fill)
            } else {
                RouteTrace(route: route)
                    .stroke(Tone.live.fill, style: .init(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    .padding(28)
                    .background(DS.elevated)
            }
        case .curve(let values, let tone):
            MiniSparkline(values: values, tone: tone, includesZero: true)
                .padding(.top, 28)
                .background(DS.elevated)
        }
    }
}

/// Shows the card, then hands it to the system share sheet.
struct SummaryCardShareSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.locale) private var locale
    let content: SummaryCardContent
    @State private var map: UIImage?
    @State private var isReady = false
    @State private var artifact: ShareArtifact?
    @State private var hasFailed = false

    var body: some View {
        NavigationStack {
            ScrollView {
                SummaryCard(content: content, map: map)
                    .clipShape(.rect(cornerRadius: DS.cardRadius, style: .continuous))
                    .overlay {
                        if !isReady { ProgressView().controlSize(.large) }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("summary-card")
                    .padding(20)
                    .frame(maxWidth: .infinity)
            }
            .pageCanvas()
            .safeAreaInset(edge: .bottom) {
                Button(action: share) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.prominent)
                .disabled(!isReady)
                .accessibilityIdentifier("share-summary-card")
                .frame(maxWidth: SummaryCard.width)
                .padding(16)
            }
            .navigationTitle("Share")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { DismissButton() } }
        }
        .sheet(item: $artifact) { ShareSheet(artifact: $0) }
        .alert("Could not build the image", isPresented: $hasFailed) {}
        .task {
            if case .route(let route) = content.picture {
                map = await RoutePicture.image(
                    route: route,
                    size: CGSize(width: SummaryCard.width, height: SummaryCard.pictureHeight),
                    isDark: colorScheme == .dark
                )
            }
            isReady = true
        }
    }

    @MainActor
    static func render(_ content: SummaryCardContent, map: UIImage?, colorScheme: ColorScheme, locale: Locale) -> UIImage? {
        let renderer = ImageRenderer(
            content: SummaryCard(content: content, map: map)
                .environment(\.colorScheme, colorScheme)
                .environment(\.locale, locale)
        )
        // Sharp on a retina screen, and still readable if someone zooms.
        renderer.scale = 3
        renderer.isOpaque = true
        return renderer.uiImage
    }

    private func share() {
        guard let image = Self.render(content, map: map, colorScheme: colorScheme, locale: locale) else {
            hasFailed = true
            return
        }
        artifact = ShareArtifact(image: image, text: content.text, title: content.title)
    }
}
