import UIKit

/// The app's whole tactile vocabulary. Three sensations, so each keeps a meaning.
@MainActor
enum Haptics {
    private static let selectionGenerator = UISelectionFeedbackGenerator()
    private static let impactGenerator = UIImpactFeedbackGenerator(style: .light)
    private static let notificationGenerator = UINotificationFeedbackGenerator()

    /// A finger crossed from one data point to the next.
    static func selection() { selectionGenerator.selectionChanged() }
    /// Something moved into place: a different car, a drawer settling.
    static func impact() { impactGenerator.impactOccurred() }
    static func success() { notificationGenerator.notificationOccurred(.success) }
}
