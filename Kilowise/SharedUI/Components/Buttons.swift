import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Tracks a single touch and decides on release whether it stayed within
/// `maximumDistance` of its touchdown point throughout the gesture.
struct BoundedTapTracker: Sendable, Equatable {
    let maximumDistance: CGFloat
    private var start: CGPoint?
    private var failed = false

    init(maximumDistance: CGFloat = 10) {
        self.maximumDistance = maximumDistance
    }

    /// Starts tracking a single touch. Returns `false` if a touch is already
    /// active or more than one touch is down.
    mutating func begin(at point: CGPoint, activeTouchCount: Int = 1) -> Bool {
        guard !failed, start == nil, activeTouchCount == 1 else {
            failed = true
            return false
        }
        start = point
        return true
    }

    /// Updates the gesture with a moved touch. Returns `false` once movement
    /// exceeds `maximumDistance`, permanently failing the tap.
    mutating func move(to point: CGPoint) -> Bool {
        guard !failed, let start else {
            failed = true
            return false
        }
        if hypot(point.x - start.x, point.y - start.y) > maximumDistance {
            failed = true
            return false
        }
        return true
    }

    /// Finishes the gesture on release and reports whether it qualifies as a tap.
    mutating func end(at point: CGPoint) -> Bool {
        let recognized = move(to: point)
        reset()
        return recognized
    }

    mutating func cancel() {
        failed = true
    }

    mutating func reset() {
        start = nil
        failed = false
    }
}

/// A discrete tap recognizer with an explicit movement ceiling.
///
/// Both `.buttonStyle(.plain)` and `.onTapGesture` accept drags that stay
/// inside a wide card (UIKit's built-in tap recognizer tolerates ~45pt of
/// movement), so a short horizontal drag inside a vertical `ScrollView` opens
/// the card. Staying `.possible` until release lets vertical scrolling and
/// parent swipe gestures run unhindered, while failing past `maximumDistance`
/// keeps drags and swipes from triggering the button.
private final class BoundedTapGestureRecognizer: UIGestureRecognizer {
    var maximumDistance: CGFloat = TapOnlyButtonStyle.maximumDistance {
        didSet {
            if oldValue != maximumDistance, activeTouch == nil {
                tracker = BoundedTapTracker(maximumDistance: maximumDistance)
            }
        }
    }

    private var tracker = BoundedTapTracker(maximumDistance: TapOnlyButtonStyle.maximumDistance)
    private var activeTouch: UITouch?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard state == .possible else { return }
        let activeCount = event.allTouches?.reduce(into: 0) { count, touch in
            if touch.phase != .ended && touch.phase != .cancelled { count += 1 }
        } ?? touches.count
        guard activeTouch == nil, touches.count == 1, let touch = touches.first,
              tracker.begin(at: touch.location(in: nil), activeTouchCount: activeCount) else {
            state = .failed
            return
        }
        activeTouch = touch
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard state == .possible, let touch = activeTouch, touches.contains(touch) else { return }
        if !tracker.move(to: touch.location(in: nil)) {
            state = .failed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        guard state == .possible, let touch = activeTouch, touches.contains(touch) else {
            return
        }
        state = tracker.end(at: touch.location(in: nil)) ? .recognized : .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        tracker.cancel()
        state = .failed
    }

    override func reset() {
        super.reset()
        activeTouch = nil
        tracker = BoundedTapTracker(maximumDistance: maximumDistance)
    }
}

private struct BoundedTapGesture: UIGestureRecognizerRepresentable {
    let maximumDistance: CGFloat
    let action: () -> Void

    func makeUIGestureRecognizer(context: Context) -> BoundedTapGestureRecognizer {
        let recognizer = BoundedTapGestureRecognizer()
        recognizer.maximumDistance = maximumDistance
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesBegan = false
        recognizer.delaysTouchesEnded = false
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: BoundedTapGestureRecognizer, context: Context) {
        recognizer.maximumDistance = maximumDistance
    }

    func handleUIGestureRecognizerAction(_ recognizer: BoundedTapGestureRecognizer, context: Context) {
        if recognizer.state == .recognized {
            action()
        }
    }
}

/// For wide cards inside a vertical `ScrollView`: only a genuine tap opens the
/// destination, while short drags and horizontal swipes inside the card do not.
struct TapOnlyButtonStyle: PrimitiveButtonStyle {
    static let maximumDistance: CGFloat = 10

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(.rect)
            .gesture(BoundedTapGesture(maximumDistance: Self.maximumDistance) { configuration.trigger() })
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { configuration.trigger() }
    }
}

/// The one thing a screen is asking to be done.
///
/// The text takes the canvas colour rather than white: in the dark appearance the
/// blue is bright, and white on it cannot be read.
struct ProminentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .textRole(.title)
            .multilineTextAlignment(.center)
            .foregroundStyle(isEnabled ? DS.canvas : DS.textTertiary)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(
                isEnabled ? Tone.live.text : DS.track,
                in: .rect(cornerRadius: DS.insetRadius, style: .continuous)
            )
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(.rect)
    }
}

/// The other thing it could do instead.
struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .textRole(.title)
            .multilineTextAlignment(.center)
            .foregroundStyle(DS.textPrimary)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(DS.elevated, in: .rect(cornerRadius: DS.insetRadius, style: .continuous))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(.rect)
    }
}

extension ButtonStyle where Self == ProminentButtonStyle {
    static var prominent: ProminentButtonStyle { ProminentButtonStyle() }
}

extension ButtonStyle where Self == QuietButtonStyle {
    static var quiet: QuietButtonStyle { QuietButtonStyle() }
}
