import UIKit

@MainActor
protocol KeyboardFeedbackProviding: AnyObject {
    func keyPressed()
    func textCommitted()
    func keyActionCommitted()
    func deleteRepeated()
    func selectionChanged()
    func action()
    func swipeBegan()
    func swipeCommitted()
}

/// The `UIKit` tap each named style plays.
extension TypingHapticStyle {
    /// Kept here rather than beside the enum: `VocaPhoneShared` is compiled
    /// into the Live Activity too, and that target has no UIKit.
    var feedbackStyle: UIImpactFeedbackGenerator.FeedbackStyle {
        switch self {
        case .light: .light
        case .soft: .soft
        case .medium: .medium
        case .heavy: .heavy
        case .rigid: .rigid
        }
    }
}

/// The semantic feedback a keyboard interaction may produce. Keeping this as
/// data lets tests prove that a cancelled touch cannot buzz or click, without
/// pretending the simulator has a Taptic Engine.
enum KeyboardFeedbackEvent: Equatable {
    case inputClick
    case typingHaptic
    case selectionHaptic
    case actionHaptic
    case swipeBeganHaptic
    case swipeCommittedHaptic
}

enum KeyboardFeedbackInteraction {
    case keyPressed
    case committedText
    case committedKeyAction
    /// A tap on something that is not a key: a suggestion, a strip control.
    case controlTapped
    case deleteRepeated
    case selectionChanged
    case dictationAction
    case swipeBegan
    case swipeCommitted
}

enum KeyboardFeedbackPolicy {
    static func events(
        for interaction: KeyboardFeedbackInteraction,
        typingHapticsEnabled: Bool,
        hasFullAccess: Bool
    ) -> [KeyboardFeedbackEvent] {
        let allowsHaptics = typingHapticsEnabled && hasFullAccess
        switch interaction {
        case .keyPressed:
            // The system keyboard clicks and taps the instant a finger lands,
            // not when it lifts. Feedback that waits for the commit arrives
            // after the key has already drawn its press, and at typing speed
            // that reads as the keyboard answering a beat late. (The tap used
            // to wait for the commit, so a slid-away touch never buzzed; the
            // system's does, and matching its timing is worth more.)
            return allowsHaptics ? [.inputClick, .typingHaptic] : [.inputClick]
        case .committedText, .committedKeyAction:
            // The press already sounded and tapped. A second of either on the
            // lift would double every keystroke.
            return []
        case .controlTapped:
            return allowsHaptics ? [.typingHaptic] : []
        case .deleteRepeated:
            // The click stays — the system keyboard sounds every deletion, and
            // silence makes a hold feel like it has stopped working — but the
            // haptic does not. A hold runs at about ten deletions a second, and
            // ten taps a second is not ten taps: it is a buzz, which is what a
            // phone does to say something is wrong.
            return [.inputClick]
        case .selectionChanged:
            return allowsHaptics ? [.selectionHaptic] : []
        case .dictationAction:
            return allowsHaptics ? [.actionHaptic] : []
        case .swipeBegan:
            return allowsHaptics ? [.swipeBeganHaptic] : []
        case .swipeCommitted:
            return allowsHaptics ? [.swipeCommittedHaptic] : []
        }
    }
}

/// Every buzz and click the keyboard makes, in one place.
///
/// A standard keyboard click is audio feedback controlled by iOS Settings. It
/// is not a haptic, must not be disabled by VocaPhone's optional tactile
/// preference, and is played on touch-down because that is when the system
/// keyboard plays it. Custom haptics are deliberately opt-in and land with the
/// press as well, as the system's do. The rarer events vary against typing's
/// tap rather than sitting below it.
@MainActor
final class KeyboardHaptics: KeyboardFeedbackProviding {
    static let shared = KeyboardHaptics()

    /// Whether the extension can reach the Taptic Engine at all. Only the
    /// controller knows, so it sets this on load and on every appearance —
    /// Full Access can be revoked from Settings while the instance lives on.
    var hasFullAccess = false

    /// Split out so the rule can be checked without a Taptic Engine. Both halves
    /// matter: the preference is the user's answer and Full Access is the
    /// platform's, and neither substitutes for the other.
    static func allowsHaptics(preferenceEnabled: Bool, hasFullAccess: Bool) -> Bool {
        preferenceEnabled && hasFullAccess
    }

    /// The keyboard's own view. Generators created against a view resolve the
    /// right display, which an extension cannot be assumed to infer on its own.
    private weak var host: UIView?
    private var keyTapGenerator: UIImpactFeedbackGenerator?
    private var keyTapStyle: UIImpactFeedbackGenerator.FeedbackStyle = .rigid
    private var actionGenerator: UIImpactFeedbackGenerator?
    private var selectionGenerator: UISelectionFeedbackGenerator?

    private init() {}

    private var allowsHaptics: Bool {
        Self.allowsHaptics(
            preferenceEnabled: KeyboardPreferences.typingHapticsEnabled,
            hasFullAccess: hasFullAccess
        )
    }

    // MARK: - Lifecycle

    /// Binds the generators to the keyboard's view and warms them.
    ///
    /// Called on load and on each appearance, because iOS reuses extension
    /// instances across host apps: the view survives, but the engine does not
    /// stay awake between two visits to the keyboard.
    func attach(to view: UIView, hasFullAccess: Bool) {
        self.hasFullAccess = hasFullAccess
        if host !== view {
            host = view
            // Generators hold on to the view they were made for, so a new host
            // means new generators rather than stale ones aimed at a dead view.
            keyTapGenerator = nil
            actionGenerator = nil
            selectionGenerator = nil
        }
        warmUp()
    }

    /// Wakes the engine so the *next* event lands immediately. Cheap, and a
    /// no-op when the keyboard cannot use haptics anyway.
    ///
    /// Every generator is warmed, not just the typing one: a dictation action
    /// and a committed swipe are exactly the rare events that would otherwise
    /// pay the wake-up cost on their first use, which is the late-first-haptic
    /// problem this whole type exists to avoid.
    func warmUp() {
        guard allowsHaptics else { return }
        keyTapImpact().prepare()
        actionImpact().prepare()
        selection().prepare()
    }

    /// Lets the engine go back to sleep. Called when the keyboard leaves the
    /// screen: a prepared generator keeps the Taptic Engine powered for a couple
    /// of seconds, which is not something a dismissed keyboard should pay for.
    func release() {
        keyTapGenerator = nil
        actionGenerator = nil
        selectionGenerator = nil
    }

    // MARK: - Events

    /// A finger has landed on a key. This is the click, and it is deliberately
    /// not deferred: the system keyboard sounds a key as it goes down, and
    /// feedback that waits for the lift arrives after the key has finished
    /// animating.
    func keyPressed() {
        perform(.keyPressed)
    }

    /// A character, space or Return that has actually inserted. Silent now:
    /// its press already clicked and tapped. Kept as the place a commit is
    /// announced, so the grid's own tests can still see one.
    func textCommitted() {
        perform(.committedText)
    }

    /// A tap on a suggestion or a strip control, which has no key press
    /// before it to carry the tap.
    func controlTapped() {
        perform(.controlTapped)
    }

    /// An immediate keyboard control such as Shift, Delete, plane switching, or
    /// the globe. Their press already clicked; this is the tactile half.
    func keyActionCommitted() {
        perform(.committedKeyAction)
    }

    /// One character removed by a held Delete, rather than by its first press.
    func deleteRepeated() {
        perform(.deleteRepeated)
    }

    /// Moving between accent options or entering cursor control: the user is
    /// choosing rather than committing.
    func selectionChanged() {
        perform(.selectionChanged)
    }

    /// A bar button — start, insert, cancel. Weightier than a key because it is
    /// rare and consequential.
    func action() {
        perform(.dictationAction)
    }

    /// The moment a slide becomes a swipe. Lighter than a keystroke, because
    /// the gesture is still in flight — this says "I am tracing now", not
    /// "I typed something".
    func swipeBegan() {
        perform(.swipeBegan)
    }

    /// A traced word has been committed. Firmer than the start: a whole word
    /// just landed, and the user's eyes are on the strip rather than the keys.
    func swipeCommitted() {
        perform(.swipeCommitted)
    }

    private func perform(_ interaction: KeyboardFeedbackInteraction) {
        for event in KeyboardFeedbackPolicy.events(
            for: interaction,
            typingHapticsEnabled: KeyboardPreferences.typingHapticsEnabled,
            hasFullAccess: hasFullAccess
        ) {
            switch event {
            case .inputClick:
                UIDevice.current.playInputClick()
            case .typingHaptic:
                // Match main's rigid, full-strength tap by default while
                // respecting explicit adjustments made in the keyboard lab.
                let generator = keyTapImpact()
                generator.impactOccurred(intensity: KeyboardPreferences.typingHapticIntensity)
                generator.prepare()
            case .selectionHaptic:
                let generator = selection()
                generator.selectionChanged()
                generator.prepare()
            case .actionHaptic:
                let generator = actionImpact()
                generator.impactOccurred()
                generator.prepare()
            case .swipeBeganHaptic:
                // The same instrument as a keystroke, played softer: the
                // gesture is still in flight, so it should register as related
                // to typing but plainly not a committed character.
                let generator = keyTapImpact()
                generator.impactOccurred(intensity: 0.5)
                generator.prepare()
            case .swipeCommittedHaptic:
                let generator = actionImpact()
                generator.impactOccurred(intensity: 0.8)
                generator.prepare()
            }
        }
    }

    // MARK: - Generators

    /// The keystroke generator: crisp and short, like a key.
    ///
    /// A generator's style is fixed when it is built, so each role owns its
    /// style rather than taking it as an argument. Passing one to a cached
    /// generator would have been silently ignored, leaving the keyboard playing
    /// whichever texture happened to be requested first.
    private func keyTapImpact() -> UIImpactFeedbackGenerator {
        // The style is stored, so it has to be able to change under a running
        // keyboard: a generator is built for one style and cannot be retuned.
        let wanted = KeyboardPreferences.typingHapticStyle.feedbackStyle
        if keyTapStyle != wanted {
            keyTapStyle = wanted
            keyTapGenerator = nil
        }
        return cached(&keyTapGenerator, style: wanted)
    }

    /// The generator for rare, weightier events: softer and more diffuse.
    private func actionImpact() -> UIImpactFeedbackGenerator {
        cached(&actionGenerator, style: .soft)
    }

    private func cached(
        _ generator: inout UIImpactFeedbackGenerator?,
        style: UIImpactFeedbackGenerator.FeedbackStyle
    ) -> UIImpactFeedbackGenerator {
        if let generator { return generator }
        let created = Self.makeImpact(style: style, view: host)
        generator = created
        return created
    }

    private func selection() -> UISelectionFeedbackGenerator {
        if let selectionGenerator { return selectionGenerator }
        let created = Self.makeSelection(view: host)
        selectionGenerator = created
        return created
    }

    private static func makeImpact(
        style: UIImpactFeedbackGenerator.FeedbackStyle,
        view: UIView?
    ) -> UIImpactFeedbackGenerator {
        if #available(iOS 17.5, *), let view {
            return UIImpactFeedbackGenerator(style: style, view: view)
        }
        return UIImpactFeedbackGenerator(style: style)
    }

    private static func makeSelection(view: UIView?) -> UISelectionFeedbackGenerator {
        if #available(iOS 17.5, *), let view {
            return UISelectionFeedbackGenerator(view: view)
        }
        return UISelectionFeedbackGenerator()
    }
}
