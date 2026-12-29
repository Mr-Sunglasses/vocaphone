import UIKit

enum KeyboardOutput {
    case text(String)
    case space
    case newline
    case deleteBackward
    case deleteWord
    /// A delete slide took over the press: whatever an earlier slide left to
    /// type back is forgotten.
    case deleteSlideBegan
    /// Delete held and slid left: `+1` deletes one more word, `-1` types the
    /// last one deleted back (`DeleteWordSlide`).
    case deleteSlideStep(Int)
    /// The slide's finger lifted: what is deleted stays deleted.
    case deleteSlideEnded
    case moveCursor(Int)
    /// The trackpad moved up (negative) or down a number of lines.
    case moveCursorLines(Int)
    /// The space bar has become a trackpad, and has stopped being one.
    ///
    /// Split out because the expensive part of a cursor step was never the
    /// step. It was the two hops into the host process for the document, and
    /// the pass over the dictionary, that used to follow every one of them —
    /// at up to a hundred and twenty steps a second. Nothing but this keyboard
    /// is moving the cursor while the finger is down, so the controller reads
    /// the document once here, counts against its own tally, and reconciles
    /// when the finger lifts.
    case beginCursorDrag
    case endCursorDrag
    /// A traced word and the alternates that lost to it, for the strip.
    case swipeWord(String, alternates: [String])
    /// The emoji key: open the page.
    case emojiPage
    /// An emoji picked on the page.
    case emoji(String)
    /// Carries the globe key itself so the keyboard picker can anchor to it.
    case nextInputMode(UIView, UIEvent?)
    /// Step to the next enabled layout, forwards or back. The grid knows which
    /// layout it is drawing but not which ones exist, so the controller
    /// resolves it and hands the answer back.
    case nextLayout(forward: Bool)
}

/// The space bar's cursor trackpad, as a rate rather than a ruler.
///
/// This used to quantise the *absolute* translation: one character per 10pt
/// from wherever the finger landed. That reads well and behaves badly, in
/// three separate ways. A fixed rate puts the far end of a seventy-character
/// line off the glass, so reaching it costs a lift and another third of a
/// second of holding. A boundary at exactly 10.0pt flips back and forth under
/// a finger that is merely resting, because a resting finger still moves, and
/// the cursor jitters while nobody is asking it to. And an origin fixed at
/// touch-down cannot be corrected once the gesture is already under way.
///
/// So: take each frame's *increment*, convert it to a fraction of a character
/// at a rate set by how fast the finger is going, and emit whole characters as
/// they accumulate. Tremor below one character's worth never emits anything,
/// which is the hysteresis; a flick crosses a line while a crawl still places
/// the cursor between two specific letters.
enum CursorTrackpad {
    /// Travel per character when the finger is barely moving. With the rate
    /// below, a drag goes as far as on Apple's keyboard at every speed: 6, 11,
    /// 14, 31 and 37 characters at 40, 100, 250, 600 and 1,200 pt/s (iPhone 14
    /// Pro, iOS 27.3). At 16 it went half as far below a flick.
    static let slowPointsPerCharacter: CGFloat = 8.5
    /// ...and when it is thrown across the line. Much below this the cursor
    /// outruns the eye and lands by luck rather than by aim.
    static let fastPointsPerCharacter: CGFloat = 3
    /// The finger speeds those two rates belong to, in points per second.
    /// Between them the rate is interpolated; outside, it is clamped.
    ///
    /// These were 90 and 1400, and the range was the whole problem rather than
    /// the rates at either end of it. A finger placing a cursor on a spacebar
    /// does not go much faster than five hundred points a second — past that
    /// it is a flick and not a drag — so the old span spent almost all of its
    /// acceleration above the speeds a hand actually makes. Across the entire
    /// useful range it moved from 14 points a character to 11.6: acceleration
    /// that exists in the arithmetic and not in the fingers.
    static let slowSpeed: CGFloat = 40
    static let fastSpeed: CGFloat = 600

    /// A line of text is a line of finger at a crawl, as on Apple's keyboard,
    /// and less finger the faster it goes (`lineGain`).
    static let pointsPerLine: CGFloat = 20

    /// How much further a fast finger carries the cursor between lines: 1× at
    /// a crawl, 1.4× at 400 pt/s, 2× at 1,000 and 2.6× at 2,000.
    static func lineGain(atSpeed speed: CGFloat) -> CGFloat {
        let points: [(CGFloat, CGFloat)] = [(0, 1), (400, 1.4), (1000, 2), (2000, 2.6)]
        guard speed > 0 else { return 1 }
        for index in 1..<points.count where speed <= points[index].0 {
            let (s0, g0) = points[index - 1]
            let (s1, g1) = points[index]
            return g0 + (g1 - g0) * (speed - s0) / (s1 - s0)
        }
        return points.last!.1
    }

    /// What one character of travel is worth at this finger speed.
    static func pointsPerCharacter(atSpeed speed: CGFloat) -> CGFloat {
        guard speed > slowSpeed else { return slowPointsPerCharacter }
        guard speed < fastSpeed else { return fastPointsPerCharacter }
        let progress = (speed - slowSpeed) / (fastSpeed - slowSpeed)
        return slowPointsPerCharacter
            + progress * (fastPointsPerCharacter - slowPointsPerCharacter)
    }
}

@MainActor
protocol KeyGridViewDelegate: AnyObject {
    func keyGrid(_ grid: KeyGridView, didProduce output: KeyboardOutput)
    func keyGridDidChangeShift(_ grid: KeyGridView)
    /// The user tapped Shift. Unlike ``keyGridDidChangeShift(_:)`` this is
    /// never the keyboard changing its own mind, which is what lets the
    /// controller tell a choice from a guess and stop overruling the choice.
    func keyGridDidToggleShift(_ grid: KeyGridView)
    /// Shift was let go after typing capitals under it. The grid has put it
    /// back to lowercase, unless a letter pressed under it is still down; the
    /// field may still want a capital here.
    func keyGridDidReleaseHeldShift(_ grid: KeyGridView)
    /// Caps lock turned on or off by its accessibility action. Unlike a tap
    /// on Shift, never about the selected text.
    func keyGridDidToggleCapsLock(_ grid: KeyGridView)
    /// Whether a held Delete may keep going. Only the controller can see the
    /// document, and the system keyboard stops at the start of a line rather
    /// than eating the paragraph behind it.
    func keyGridShouldContinueDeleting(_ grid: KeyGridView) -> Bool
}

/// The typing area. Owns hit testing, so keys can be slid between and their
/// touch targets can spill into the gutters — both impossible with one control
/// per key reacting to `touchUpInside`.
final class KeyGridView: UIView {
    weak var delegate: (any KeyGridViewDelegate)?
    private let feedback: any KeyboardFeedbackProviding

    var metrics: KeyboardMetrics {
        didSet { if metrics != oldValue { rebuild() } }
    }

    var palette: KeyboardPalette {
        didSet { if palette != oldValue { rebuild() } }
    }

    var plane: KeyPlane = .letters {
        didSet {
            guard plane != oldValue else { return }
            typedOnCurrentPlane = false
            activatePlane()
        }
    }

    /// The plane this field opens on. Only a field that opens on letters falls
    /// back to them after a space: a `.numbersAndPunctuation` field asked for
    /// the numbers, and sending it to letters would undo what it asked for.
    var homePlane: KeyPlane = .letters

    /// Whether anything has been typed since the plane last changed. A space
    /// tapped straight after `123` is a space on purpose, and stays there.
    private var typedOnCurrentPlane = false
    /// Where a finished batch of touches should leave the grid. Applied after
    /// the batch, for the same reason as a slide's restored plane. Only ever
    /// set, never cleared, within a batch: a digit lifting in the same event as
    /// the space before it must not cancel that space's return to letters.
    private var pendingPlaneReturn: KeyPlane?

    /// Which letters are under the fingers. Changing it swaps the three letter
    /// rows and leaves every other plane alone — the numbers and the symbols
    /// are the same in both.
    var layout: TypingLayout = .fallback {
        didSet { if layout != oldValue { activatePlane() } }
    }

    /// Whether there is a second layout to reach at all. Everything the switch
    /// costs the keyboard — a key on the bottom row, a label on the spacebar,
    /// a gesture taken off it — is spent only when it buys something.
    var showsLayoutSwitchKey = false {
        didSet { if showsLayoutSwitchKey != oldValue { rebuild() } }
    }

    /// The name shown on the spacebar, chevrons included. `nil` blanks it.
    ///
    /// Blank is the resting state, as it is on the system keyboard. The name
    /// is shown by ``flashSpaceTitle(_:)`` when it is worth reading and taken
    /// away again — a caption that never leaves is a caption nobody sees.
    var spaceTitle: String? {
        didSet { if spaceTitle != oldValue { applySpaceTitle() } }
    }

    /// The two letters on the language key.
    var layoutTitle: String? {
        didSet { if layoutTitle != oldValue { applyLayoutTitle() } }
    }

    private var spaceTitleTimer: Timer?

    /// Beside `123`, as on Apple's. The controller turns it on wherever the
    /// field takes emoji.
    var showsEmojiKey = false {
        didSet { if showsEmojiKey != oldValue { rebuild() } }
    }

    var showsGlobeKey = true {
        didSet { if showsGlobeKey != oldValue { rebuild() } }
    }

    /// Apple's one-handed keyboard: the keys squeezed toward one thumb, and a
    /// chevron in the strip left over that puts them back. The controller
    /// sets this only on an iPhone held upright, as Apple's applies.
    var oneHandedSide: OneHandedKeyboard = .off {
        didSet {
            guard oneHandedSide != oldValue else { return }
            configureOneHandedButton()
            setNeedsLayout()
            layoutIfNeeded()
        }
    }

    /// The chevron's tap: back to full width.
    var onRestoreFullWidth: (() -> Void)?

    /// How wide the strip beside one-handed keys is.
    ///
    /// Apple's iPhone one-handed keyboard keeps about 84% of the width for the
    /// keys (measured off a 402-point iPhone 17: a 64-point strip), which
    /// keeps every letter wider than a fingertip while bringing the far
    /// column within reach of the thumb.
    static func oneHandedGutter(forWidth width: CGFloat) -> CGFloat {
        (width * 0.16).rounded()
    }

    private lazy var oneHandedButton: UIButton = {
        let button = UIButton(type: .system)
        button.isHidden = true
        button.addAction(UIAction { [weak self] _ in self?.onRestoreFullWidth?() }, for: .touchUpInside)
        button.accessibilityLabel = "Full-width keyboard"
        addSubview(button)
        return button
    }()

    private func configureOneHandedButton() {
        let side = oneHandedSide
        oneHandedButton.isHidden = side == .off
        guard side != .off else { return }
        // Pointing out into the strip, the way the keys will go.
        let symbol = side == .left ? "chevron.right" : "chevron.left"
        let configuration = UIImage.SymbolConfiguration(pointSize: 22, weight: .medium)
        oneHandedButton.setImage(UIImage(systemName: symbol, withConfiguration: configuration), for: .normal)
        oneHandedButton.tintColor = palette.label
    }

    /// The part of the grid the keys are laid out in: all of it, or all but
    /// the one-handed strip.
    var keyArea: CGRect {
        guard oneHandedSide != .off else { return bounds }
        let gutter = Self.oneHandedGutter(forWidth: bounds.width)
        return CGRect(
            x: oneHandedSide == .right ? gutter : 0,
            y: 0,
            width: max(bounds.width - gutter, 0),
            height: bounds.height
        )
    }

    /// Digits above the letters. The grid's height comes from ``metrics``
    /// (its ``KeyboardMetrics/rowCount``), which the controller sets to match.
    var showsNumberRow = false {
        didSet { if showsNumberRow != oldValue { rebuild() } }
    }

    var returnKeyIsProminent = false {
        didSet { if returnKeyIsProminent != oldValue { rebuild() } }
    }

    var returnKeyTitle = "return" {
        didSet { if returnKeyTitle != oldValue { updateKeys() } }
    }

    /// The field's own keys on the letters plane, or `nil` for none — which is
    /// the plain QWERTY case, matching the system keyboard.
    var punctuation: KeyLayout.BottomRowPunctuation? {
        didSet { if punctuation != oldValue { rebuild() } }
    }

    /// Whether Return does anything. Fields that set
    /// `enablesReturnKeyAutomatically` expect it dimmed and inert until there is
    /// something to send, and a Send button that fires on an empty message is a
    /// message the user did not write.
    var returnKeyIsEnabled = true {
        didSet { if returnKeyIsEnabled != oldValue { updateKeys() } }
    }

    /// How likely each letter is to be typed next, from the language model.
    ///
    /// Handed straight to the hit map, which weighs it against where the finger
    /// landed when that is near the line between two letters. This is the
    /// piece the geometry alone could not supply, and it is why the system
    /// keyboard forgives a finger that lands a little over that line.
    ///
    /// Assigned rather than rebuilt: the targets belong to the layout and change
    /// when the keyboard is re-laid out, while this changes on every keystroke.
    var nextCharacterLikelihood: [Character: Double] = [:] {
        didSet {
            guard nextCharacterLikelihood != oldValue else { return }
            hitMap.likelihood = nextCharacterLikelihood
        }
    }

    /// The word list the swipe recogniser ranks against. Set by the controller
    /// once the list has loaded; with no list there is no swipe, which is the
    /// correct failure — a recogniser with nothing to recognise against would
    /// commit nonsense.
    var swipeWordList: TypingWordList?

    /// Whether the field allows swipe typing at all
    /// (``TypingFieldPolicy/allowsSwipeTyping``): not in a password, a
    /// one-time code or a card number.
    var allowsSwipeTyping = true

    /// What the decimal pad's corner key types: the user's own decimal
    /// separator, "," for most of Europe and South America.
    var decimalSeparator = KeyLayout.localeDecimalSeparator {
        didSet { if decimalSeparator != oldValue { rebuild() } }
    }

    /// The field's own keyboard type, which decides whether a long press on `.`
    /// offers domains.
    var keyboardType: UIKeyboardType = .default {
        didSet { if keyboardType != oldValue { rebuild() } }
    }

    var shiftState: ShiftState = .on {
        didSet {
            guard shiftState != oldValue else { return }
            updateKeys()
            delegate?.keyGridDidChangeShift(self)
        }
    }

    private(set) var rows: [KeyRow] = [] {
        didSet { if rows.count != oldValue.count { onRowCountChanged?() } }
    }

    /// How tall the first row of keys on screen is. A plane with fewer rows
    /// than the keyboard has room for (the numbers under a number row)
    /// stretches its keys, so this is not always ``KeyboardMetrics/keyHeight``.
    var firstRowHeight: CGFloat { metrics.keyHeight(forRows: rows.count) }

    /// Called when the plane on screen has a different number of rows, and so
    /// a different ``firstRowHeight``.
    var onRowCountChanged: (() -> Void)?
    private(set) var keyViews: [KeyView] = []
    /// Switching to digits and back is frequent, and rebuilding thirty-odd key
    /// views each time means re-resolving fonts and symbol images. Built planes
    /// are kept and simply hidden; only a metrics or palette change discards them.
    ///
    /// Only the letters depend on the layout, so only the letters are kept per
    /// layout, and only for the current one and the one before it — the pair
    /// somebody flips between. Each cached plane holds thirty-odd key bitmaps,
    /// about 1.3 MB, and keyed by plane *and* layout the numbers and symbols
    /// were built again for every language: cycling all seven left some seven
    /// hundred hidden key views and 26 MB behind, in a process jetsam watches
    /// at about sixty.
    private struct PlaneKey: Hashable {
        let plane: KeyPlane
        /// Only for `.letters`; `nil` for every plane the layout does not change.
        let layoutID: String?

        init(plane: KeyPlane, layout: TypingLayout) {
            self.plane = plane
            layoutID = plane == .letters ? layout.id : nil
        }
    }

    /// How many layouts' letters stay built. Two: the one in use and the one a
    /// swipe goes back to.
    static let cachedLetterLayouts = 2

    private var planeCache: [PlaneKey: (rows: [KeyRow], views: [KeyView])] = [:]
    /// Letter planes, most recently shown first, for eviction.
    private var letterPlaneRecency: [PlaneKey] = []
    /// The plane on screen, which eviction never touches.
    private var activePlaneKey: PlaneKey?
    private var previewPool: [KeyPreviewView] = []
    /// The fading stroke drawn under the finger while a swipe is in flight.
    /// Created once and kept above the keys; it never takes a touch.
    private lazy var swipeTrail = SwipeTrailView(color: palette.swipeTrail)
    /// One popover, reused. Only one finger can be holding a letter at a time in
    /// any interaction that makes sense, and allocating a view per long press
    /// would churn labels the pool exists to avoid.
    private var alternativesView: KeyAlternativesView?
    /// Rebuilt by layout from the same frames that are rendered. Touches never
    /// scan UIKit subviews directly, so a gutter boundary has one stable owner.
    /// Whether the touch trace may write down which key was pressed.
    ///
    /// It may not, in a field that has switched typing intelligence off — a
    /// password, a passcode, a one-time code. The composition is already kept
    /// out of those by ``TypingFieldPolicy``, but the trace records individual
    /// keys, and a character key's name in the trace is the character. A debug
    /// build would have written somebody's password into the App Group one
    /// glyph at a time, and `just ios trace` copies that file to a Mac.
    var traceNamesKeys = true

    private func traceName(for key: KeyView) -> String {
        traceNamesKeys ? key.spec.cap.traceName : "redacted"
    }

    private(set) var hitMap = KeyHitMap(targets: [])
    private var tracked: [TrackedTouch] = []
    private var deleteTimer: Timer?
    private var spaceTrackpadTimer: Timer?
    /// Whether the keys are currently showing nothing, because a finger is
    /// driving the cursor. See ``refreshCapsVisibility()``.
    private var capsAreHidden = false
    private var deleteRepeatCount = 0
    private var lastShiftTapAt: Date?
    /// When the run of fast typing this keyboard is in last produced a letter,
    /// or `nil` if it is not in one. See ``isInFastTyping``.
    private var lastLetterCommitAt: Date?
    /// When a key last went down or came up, for the strip's dead zone
    /// (``isTypingNow``).
    private var lastKeyActivityAt: CFTimeInterval = 0
    /// Where the finger that typed the last letter landed in its key, until
    /// the controller takes it for the word being composed.
    private var lastLetterTap: TapOffset?
    private var pendingLetterTap: TapOffset?

    /// How long after a key goes down or up the strip's lower half still
    /// belongs to the keys: nobody reads a new suggestion and taps it that
    /// fast, while an "e" aimed high lands there all the time.
    static let stripDeadZoneWindow: CFTimeInterval = 0.25

    /// A key is down, or one went down or came up within
    /// ``stripDeadZoneWindow``.
    func noteKeyActivity() { lastKeyActivityAt = CACurrentMediaTime() }

    var isTouched: Bool { !tracked.isEmpty }

    var isTypingNow: Bool {
        !tracked.isEmpty || CACurrentMediaTime() - lastKeyActivityAt < Self.stripDeadZoneWindow
    }

    /// Whether a touch at `y` belongs to the keys rather than the strip: the
    /// lower half of a compact bar, while a key is down or within
    /// ``stripDeadZoneWindow`` of one. An expanded bar (a panel is open) is
    /// never taken over.
    static func stripTouchGoesToKeys(y: CGFloat, bar: CGRect, isTyping: Bool) -> Bool {
        guard isTyping, bar.height > 0, bar.height <= 64 else { return false }
        return y >= bar.midY && y < bar.maxY
    }

    /// Whether a strip touch at `x` (in the grid's coordinates) sits over the
    /// keys. Over the one-handed strip there is no key for an "e" aimed high
    /// to have meant, and the chevron there must not take a touch on the
    /// suggestion strip above it.
    func stripTouchHasKeysBelow(atX x: CGFloat) -> Bool {
        let area = keyArea
        return x >= area.minX && x <= area.maxX
    }

    /// The tap behind the letter just produced, once.
    func takeLastLetterTap() -> TapOffset? {
        defer { lastLetterTap = nil }
        return lastLetterTap
    }

    /// `point`'s offset from the centre of `frame`, in key widths and heights.
    static func tapOffset(of point: CGPoint, in frame: CGRect) -> TapOffset? {
        guard frame.width > 0, frame.height > 0 else { return nil }
        return TapOffset(
            dx: Double((point.x - frame.midX) / frame.width),
            dy: Double((point.y - frame.midY) / frame.height)
        )
    }

    private final class TrackedTouch: @unchecked Sendable {
        let touch: UITouch
        private(set) var key: KeyView
        /// The key's position in `keyViews`, which is also its index in the hit
        /// map. Kept beside the view so a move event can ask the map to
        /// re-target without first searching the subviews for the current key.
        private(set) var keyIndex: Int
        /// Whether the finger is still on the key it landed on.
        private(set) var isOnLandingKey = true
        /// Whether this finger would still commit if it lifted now.
        ///
        /// Distinct from `key.isHighlighted`, which belongs to the *view*: two
        /// fingers can be on one key when a fast typist re-presses a letter
        /// before the first press has lifted, and the second one lifting used to
        /// clear the highlight the first was still relying on — a dropped
        /// keystroke that only ever showed up at speed.
        var isEngaged = true
        /// Set when a plane switch under another finger took this touch's
        /// keyboard away. It keeps the key it pressed and still commits it on
        /// lift, but `keyIndex` now points into a `keyViews` that has been
        /// replaced, so nothing may re-target it — which is why `touchesMoved`
        /// leaves a pinned touch alone entirely.
        var isPinned = false
        /// Set when another finger landing typed this key already (rollover).
        /// The touch stays tracked until it lifts, so its lift is recognised
        /// and ignored rather than reported as a touch nobody knew about.
        var rolledOver = false
        /// Whether the finger may leave this key and type the one it lands on.
        /// Characters always may. So do Shift and the plane key, because iOS
        /// lets a press on either slide onto a letter or symbol, type it, and
        /// drop the modifier — one of the gestures people type by reflex.
        let allowsSlide: Bool
        /// Only a touch that began on a character may become a traced word. A
        /// slide off Shift travels just as far and must not be read as one.
        let allowsSwipe: Bool
        /// Set when this touch began on the plane key: the plane to return to
        /// once the slide has typed something. A plain tap leaves it nil, so
        /// tapping `123` stays on the numbers plane the way it should.
        let planeToRestore: KeyPlane?
        /// A slide that started on a modifier only commits while the finger is
        /// still over the key it landed on — sliding back to the modifier and
        /// lifting types nothing, as on iOS.
        var isModifierSlide: Bool { planeToRestore != nil || startedOnShift }
        /// Shift is down under this finger, which has not slid off it.
        var isHoldingShift: Bool { startedOnShift && key.spec.cap == .shift }
        /// The 123 key is down under this finger, likewise. Only the way out
        /// of letters: ABC still under a thumb as the next letter is typed is
        /// ordinary fast typing, not a wish to go back to the numbers.
        var isHoldingPlane: Bool { planeToRestore == .letters && !key.spec.cap.isCharacter }
        /// Another finger typed while this one held Shift or the plane key.
        /// The modifier was a chord, then, and lifting it ends the chord: it
        /// no longer follows the finger and types nothing of its own.
        var typedWhileHeld = false
        private let startedOnShift: Bool
        var preview: KeyPreviewView?
        let initialPoint: CGPoint
        /// Where the finger was at the last cursor sample, and when — `nil`
        /// until the trackpad takes over.
        ///
        /// Deliberately not `initialPoint`. The trackpad arms a third of a
        /// second after the finger lands and tolerates 14pt of drift in the
        /// meantime, so measuring from where the finger *landed* handed the
        /// gesture a head start nobody asked for: the cursor jumped a
        /// character at the instant the mode engaged.
        var cursorPoint: CGPoint?
        var cursorTime: TimeInterval = 0
        /// Words deleted by sliding left from Delete (`DeleteWordSlide`).
        var deleteSlideSteps = 0
        var isDeleteSliding = false
        /// Characters and lines owed to the finger but not yet whole. Kept as
        /// a fraction so that tremor never adds up to a move.
        var cursorCarry: CGFloat = 0
        /// Lines owed to vertical travel, likewise kept as a fraction.
        var cursorLineCarry: CGFloat = 0
        var cursorLineSpeed: CGFloat = 0
        /// Finger speed, smoothed. One frame's speed is a distance divided by
        /// whatever interval UIKit happened to deliver — about eight
        /// milliseconds at 120Hz, and not the same eight each time — so the raw
        /// figure jitters and the rate would jitter with it. Starting at zero
        /// also means a drag begins at its most precise, which is where a drag
        /// wants to begin.
        var cursorSpeed: CGFloat = 0
        var isCursorTracking: Bool { cursorPoint != nil }
        /// Set once this finger has changed the layout, so the lift that ends
        /// the swipe does not also type the space it started on.
        var didSwitchLayout = false
        /// Fires the accent popover if the finger is still on the key. Cancelled
        /// by movement, by lifting, and by anything that tears the grid down.
        var longPressTimer: Timer?
        var isChoosingAlternative = false
        /// Sampled points, once the finger has travelled far enough for this to
        /// be a swipe rather than a slide to correct a target.
        var swipePath: [CGPoint] = []
        var isSwiping = false

        init(
            touch: UITouch,
            key: KeyView,
            keyIndex: Int,
            initialPoint: CGPoint,
            planeToRestore: KeyPlane? = nil
        ) {
            self.touch = touch
            self.key = key
            self.keyIndex = keyIndex
            self.initialPoint = initialPoint
            self.planeToRestore = planeToRestore
            startedOnShift = key.spec.cap == .shift
            allowsSwipe = key.spec.cap.isCharacter
            allowsSlide = key.spec.cap.isCharacter || startedOnShift || planeToRestore != nil
        }

        func retarget(to index: Int, view: KeyView) {
            keyIndex = index
            key = view
            isOnLandingKey = false
        }
    }

    init(
        metrics: KeyboardMetrics,
        palette: KeyboardPalette,
        feedback: any KeyboardFeedbackProviding = KeyboardHaptics.shared
    ) {
        self.metrics = metrics
        self.palette = palette
        self.feedback = feedback
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        // Previews for the top row rise above the grid's own bounds.
        clipsToBounds = false
        rebuild()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: metrics.gridHeight)
    }

    // MARK: - Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        // The trail is drawn in the grid's own coordinates, so it spans it.
        swipeTrail.frame = bounds
        let area = keyArea
        if oneHandedSide != .off {
            oneHandedButton.frame = CGRect(
                x: oneHandedSide == .left ? area.maxX : 0,
                y: 0,
                width: bounds.width - area.width,
                height: bounds.height
            )
            bringSubviewToFront(oneHandedButton)
            // An open accent row runs over the empty strip, button included.
            if let alternativesView, !alternativesView.isHidden {
                bringSubviewToFront(alternativesView)
            }
        }
        let available = area.width - 2 * metrics.sideInset
        // Every row resolves against the width of one letter column from the
        // widest reference row, which is what keeps columns aligned vertically.
        let letterColumns = Self.referenceColumns(for: rows)
        func unitWidth(columns: CGFloat) -> CGFloat {
            (available - (columns - 1) * metrics.columnGap) / columns
        }
        let unit = unitWidth(columns: letterColumns)
        guard unit > 0 else {
            hitMap = KeyHitMap(targets: [])
            TouchTrace.note("layout ABANDONED, no width")
            return
        }
        // Android's 8dp is measured against its ~40dp key; expressing it as a
        // share of this keyboard's own column keeps the same feel at every
        // height preference and on iPad, where a fixed 8pt would be a much
        // smaller part of a 56pt key.
        // 0.21 rather than 0.2 since the columns took Apple's 32.8 pt width:
        // it keeps the hysteresis at the 6.8 pt it was on 34 pt columns, just
        // clear of the 6.67 pt gap, so a roll still stays on its key.
        let hysteresis = max(unit * 0.21, metrics.columnGap)

        var keyIndex = 0
        var targets: [KeyHitMap.Target] = []
        targets.reserveCapacity(keyViews.count)
        // A plane with fewer rows than the keyboard is tall — the numbers
        // under a number row — stretches its keys rather than leaving a band.
        let rowHeight = metrics.keyHeight(forRows: rows.count)
        var y: CGFloat = 0
        for (rowIndex, row) in rows.enumerated() {
            // A row that pins its own reference is measured against that and
            // not against the alphabet: the bottom row must not shrink when a
            // wider alphabet arrives, or the whole bottom of the keyboard
            // moves under the thumb every time the language changes.
            let rowUnit = row.columnReference.map(unitWidth(columns:)) ?? unit
            let widths = resolvedWidths(for: row, unit: rowUnit, available: available)
            let span = widths.reduce(0, +)
                + CGFloat(max(widths.count - 1, 0)) * metrics.columnGap
            var x = area.minX + (row.alignment == .centered
                ? metrics.sideInset + (available - span) / 2
                : metrics.sideInset)

            for (column, width) in widths.enumerated() {
                let key = keyViews[keyIndex]
                let slotFrame = CGRect(
                    x: x,
                    y: y,
                    width: width,
                    height: rowHeight
                )
                key.frame = visibleFrame(
                    for: slotFrame,
                    key: key,
                    row: row,
                    unit: unit
                )
                key.hitRect = hitRect(
                    for: slotFrame,
                    isLeading: column == 0,
                    isTrailing: column == widths.count - 1,
                    isTopRow: rowIndex == 0,
                    isBottomRow: rowIndex == rows.count - 1,
                    area: area
                )
                // The slot, not `key.frame`: Shift and Delete render inset to
                // leave the native moat around them, and measuring from the
                // shrunken visual centre would hand their share of the gutter
                // to the neighbouring letter — losing the touch target the
                // inset was written to preserve.
                // A blank claims no space at all. It is a hole in the keypad,
                // and letting it own a hit rect would put a dead zone beside the
                // zero where the neighbouring keys should reach.
                if key.spec.cap.isInteractive {
                    targets.append(
                        KeyHitMap.Target(
                            index: keyIndex,
                            frame: slotFrame,
                            hitRect: key.hitRect,
                            isCharacter: key.spec.cap.isCharacter,
                            character: key.spec.cap.resolvedText(shift: .off)
                                .flatMap { $0.count == 1 ? $0.lowercased().first : nil },
                            aimedLow: KeyHitMap.lowTouch(rowGap: metrics.rowGap)
                        )
                    )
                }
                x += width + metrics.columnGap
                keyIndex += 1
            }
            y += rowHeight + metrics.rowGap
        }

        hitMap = KeyHitMap(
            targets: targets,
            hysteresis: hysteresis,
            likelihood: nextCharacterLikelihood
        )
        TouchTrace.note("layout targets=\(targets.count)")
    }

    /// The native letters plane leaves a larger visual moat around Shift and
    /// Delete without sacrificing their touch targets. Keep the original slot
    /// for hit testing, and only inset the rendered key toward the outside.
    private func visibleFrame(
        for slotFrame: CGRect,
        key: KeyView,
        row: KeyRow,
        unit: CGFloat
    ) -> CGRect {
        // `#+=` stands where Shift does, at its width.
        switch row.keys.first?.cap {
        case .shift: break
        case .plane where row.keys.last?.cap == .delete: break
        default: return slotFrame
        }
        let nativeModifierWidth = unit + metrics.modifierPadding
        let inset = max(slotFrame.width - nativeModifierWidth, 0)
        switch key.spec.cap {
        case .shift, .plane:
            return CGRect(
                x: slotFrame.minX,
                y: slotFrame.minY,
                width: slotFrame.width - inset,
                height: slotFrame.height
            )
        case .delete:
            return CGRect(
                x: slotFrame.minX + inset,
                y: slotFrame.minY,
                width: slotFrame.width - inset,
                height: slotFrame.height
            )
        default:
            return slotFrame
        }
    }

    private func resolvedWidths(
        for row: KeyRow,
        unit: CGFloat,
        available: CGFloat
    ) -> [CGFloat] {
        var widths = [CGFloat](repeating: 0, count: row.keys.count)
        var fillIndices: [Int] = []
        var fixedTotal: CGFloat = 0

        for (index, key) in row.keys.enumerated() {
            switch key.width {
            case .unit:
                widths[index] = unit
                fixedTotal += unit
            case let .multiple(columns):
                let width = columns * unit + (columns - 1) * metrics.columnGap
                widths[index] = width
                fixedTotal += width
            case .fill:
                fillIndices.append(index)
            }
        }

        guard !fillIndices.isEmpty else { return widths }
        let gaps = CGFloat(max(row.keys.count - 1, 0)) * metrics.columnGap
        let share = max(unit, (available - fixedTotal - gaps) / CGFloat(fillIndices.count))
        for index in fillIndices { widths[index] = share }
        return widths
    }

    /// How many letter columns the current rows are measured against.
    ///
    /// This was the constant ten, which is QWERTY's top row and happened to be
    /// true of every plane the keyboard had. ЙЦУКЕН puts eleven keys in a row,
    /// and eleven keys a tenth of the width apiece run off the end of the
    /// keyboard. So the reference is read off the rows themselves: the longest
    /// run of single-column keys in any of them.
    ///
    /// Never fewer than ten, because a plane can be narrower than the letters —
    /// the numeric keypads are three columns of `.multiple` keys and no
    /// single-column keys at all — and letting those set the unit would blow
    /// every key up to a third of the keyboard.
    static func referenceColumns(for rows: [KeyRow]) -> CGFloat {
        let widest = rows
            .filter { $0.columnReference == nil }
            .map { row in row.keys.filter { $0.width == .unit }.count }
            .max() ?? 0
        return CGFloat(max(widest, 10))
    }

    /// How far above its own bounds the top row claims, so a finger reaching
    /// high for `q` through `p` still types. The touch arrives with its real
    /// location, which is outside the grid, and the hit map is what has to
    /// forgive it.
    static let claimedTopMargin: CGFloat = 28

    /// Does nothing, and must exist.
    ///
    /// UIKit declines to recognise a touch that lands on a fully transparent
    /// pixel — not merely declines to route it, but never reports it at all: no
    /// hit test, no event, no gesture. This grid is transparent by design, since
    /// it draws over the system's own keyboard backdrop, and the keys are
    /// painted while the gutters between them are not. A finger landing in a
    /// gutter therefore vanished, which is what "typing fast, the key doesn't
    /// press and there's no balloon" was: not a touch this keyboard lost, but a
    /// touch iOS never admitted to having.
    ///
    /// Implementing `draw(_:)` — even emptily — opts the view out of that
    /// optimisation. The trick is not mine: it is in `ForwardingView.swift` of
    /// Archagon's open reimplementation of the system keyboard, with the same
    /// explanation attached, and it has been there for a decade.
    override func draw(_ rect: CGRect) {}

    /// Every touch inside the grid belongs to the grid.
    ///
    /// The keys are drawing, not targets. Hit-testing to them handed each touch
    /// to a `KeyView` — 516 of 520 in one measured session — and UIKit gives a
    /// view without `isMultipleTouchEnabled` only the first touch of a
    /// multi-touch sequence, withholding the rest entirely. The same open
    /// keyboard above answers this the same way: one view claims every touch,
    /// and the keys underneath it never see one.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, alpha > 0, isUserInteractionEnabled else { return nil }
        // The one-handed strip is the chevron's, all of it: a thumb reaching
        // for the far edge of the keys must not land on nothing. Except where
        // an open accent row covers it.
        let isOnAccentRow = alternativesView.map { !$0.isHidden && $0.frame.contains(point) } ?? false
        if !oneHandedButton.isHidden, !isOnAccentRow {
            let strip = oneHandedButton.frame.inset(by: UIEdgeInsets(
                top: -KeyboardChrome.gapAboveKeys,
                left: oneHandedSide == .right ? -KeyboardChrome.sideMargin : 0,
                bottom: 0,
                right: oneHandedSide == .left ? -KeyboardChrome.sideMargin : 0
            ))
            if strip.contains(point) { return oneHandedButton }
        }
        return self.point(inside: point, with: event) ? self : nil
    }

    /// How far above itself the grid will answer for a touch: the gap the stack
    /// leaves between the dictation bar and the keys, and not one point more.
    ///
    /// The gap belongs to nobody, so the keys may have it. What is above the gap
    /// is the bar, and the bar has buttons in it. This used to claim the full
    /// `claimedTopMargin`, which reaches 28 points up — past the gap and into
    /// the bar's own row — and because the grid is the later of the two in the
    /// stack, it was hit-tested first and won. Pressing the globe typed `q`.
    ///
    /// `hitRect` still forgives 28 points, and that is a different question: it
    /// decides which key a touch the grid has *already been given* belongs to,
    /// not whether the grid should have been given it.

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let expanded = bounds.inset(by: UIEdgeInsets(
            top: -KeyboardChrome.gapAboveKeys,
            left: -KeyboardChrome.sideMargin,
            bottom: 0,
            right: -KeyboardChrome.sideMargin
        ))
        return expanded.contains(point)
    }

    /// Keys claim the surrounding gutter, and edge keys claim everything out to
    /// the boundary. A near miss should still type the intended character.
    private func hitRect(
        for frame: CGRect,
        isLeading: Bool,
        isTrailing: Bool,
        isTopRow: Bool,
        isBottomRow: Bool,
        area: CGRect
    ) -> CGRect {
        let slot = frame.insetBy(dx: -metrics.columnGap / 2, dy: -metrics.rowGap / 2)
            .offsetBy(dx: 0, dy: KeyHitMap.lowTouch(rowGap: metrics.rowGap))
        // Built from edges rather than by adding to a width: an edge key's own
        // boundary has to stay bit-for-bit where the neighbour's begins, or the
        // gutter between them acquires a hairline nothing owns.
        var minX = slot.minX
        var maxX = slot.maxX
        var minY = slot.minY
        var maxY = slot.maxY
        // Only out to the grid's own edge. The stack claims the chrome beyond
        // it and forwards those touches with the x clamped inside, so widening
        // these rects buys nothing and costs the exact adjacency that keeps the
        // gutter between an edge key and its neighbour owned by one of them.
        // In one-handed mode the strip belongs to the chevron, so the edge is
        // the key area's, not the grid's.
        if isLeading { minX = area.minX }
        if isTrailing { maxX = area.maxX }
        if isTopRow { minY = -Self.claimedTopMargin }
        if isBottomRow { maxY = bounds.height }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    // MARK: - Building

    /// Discards every cached plane. Only geometry or colour changes need this;
    /// a plane switch goes through `activatePlane`.
    private func rebuild() {
        measured("rebuild") { rebuildBody() }
    }

    private func rebuildBody() {
        hitMap = KeyHitMap(targets: [])
        endDeleteRepeat()
        releaseTouches()
        for (_, plane) in planeCache {
            plane.views.forEach { $0.removeFromSuperview() }
        }
        planeCache.removeAll()
        letterPlaneRecency.removeAll()
        activePlaneKey = nil
        // Every balloon, not just the pooled ones. `releaseTouches` above starts
        // a *fade* rather than hiding outright, so a preview that is still
        // fading is in neither the pool nor any tracked touch — it used to
        // survive the rebuild and then hand itself back to the fresh pool,
        // carrying the palette and metrics it was built with. The next
        // keystroke after a theme or height change dequeued it and drew the
        // previous appearance's colours.
        subviews.compactMap { $0 as? KeyPreviewView }.forEach { $0.removeFromSuperview() }
        previewPool.removeAll()
        alternativesView?.removeFromSuperview()
        alternativesView = nil
        keyViews.removeAll()
        rows.removeAll()
        if oneHandedSide != .off { configureOneHandedButton() }
        activatePlane()
    }

    /// Puts the language name on whichever key is currently the spacebar.
    ///
    /// Per plane rather than once: every plane builds its own bottom row, and
    /// the numbers plane's spacebar is a different view than the letters one.
    private func applySpaceTitle() {
        for key in keyViews where key.spec.cap == .space {
            key.spaceTitle = spaceTitle
        }
    }

    private func applyLayoutTitle() {
        for key in keyViews where key.spec.cap == .layoutSwitch {
            key.layoutTitle = layoutTitle
        }
    }

    /// Shows the language on the spacebar, then takes it away.
    ///
    /// The moment somebody changes language is the one moment the caption is
    /// worth the room — it confirms what just happened, and the chevrons round
    /// it say that the bar itself is the other way to do it. A second later
    /// that is all been read, and a permanent label is just something printed
    /// on a key nobody is looking at.
    func flashSpaceTitle(_ text: String) {
        spaceTitleTimer?.invalidate()
        spaceTitle = text
        spaceTitleTimer = Self.scheduleTimer(after: 1.4) { [weak self] in
            self?.spaceTitle = nil
        }
    }

    /// Takes a name off the spacebar before its time is up.
    func endSpaceTitleFlash() {
        spaceTitleTimer?.invalidate()
        spaceTitleTimer = nil
        spaceTitle = nil
    }

    private func activatePlane() {
        measured("activatePlane") { activatePlaneBody() }
    }

    /// Drops every plane that is not on screen.
    ///
    /// For when the keyboard leaves the screen or iOS asks for memory back. A
    /// suspended extension is judged on its footprint like any other process,
    /// and one killed in the background comes back cold — which is the
    /// keyboard that takes a beat to appear. The next plane switch rebuilds
    /// what it needs in a few milliseconds.
    func discardHiddenPlanes() {
        // Over a snapshot: the loop is removing entries from the dictionary it
        // would otherwise be walking.
        for key in Array(planeCache.keys) where key != activePlaneKey {
            evictPlane(key)
        }
        letterPlaneRecency.removeAll { $0 != activePlaneKey }
    }

    private func evictPlane(_ key: PlaneKey) {
        guard let entry = planeCache.removeValue(forKey: key) else { return }
        entry.views.forEach { $0.removeFromSuperview() }
    }

    private func activatePlaneBody() {
        // Cleared here and rebuilt before this method returns: never let a
        // touch resolve old target indices against the new plane's views.
        hitMap = KeyHitMap(targets: [])
        endDeleteRepeat()
        pinTouchesToTheirKeys()
        keyViews.forEach { $0.isHidden = true }

        let entry: (rows: [KeyRow], views: [KeyView])
        let cacheKey = PlaneKey(plane: plane, layout: layout)
        if let cached = planeCache[cacheKey] {
            entry = cached
        } else {
            let built = KeyLayout.rows(
                for: plane,
                layout: layout,
                includesGlobe: showsGlobeKey,
                includesLayoutSwitch: showsLayoutSwitchKey,
                includesEmoji: showsEmojiKey,
                returnIsProminent: returnKeyIsProminent,
                punctuation: punctuation,
                numberRow: showsNumberRow,
                decimalSeparator: decimalSeparator
            )
            var views: [KeyView] = []
            views.reserveCapacity(built.reduce(0) { $0 + $1.keys.count })
            for row in built {
                for spec in row.keys {
                    let key = KeyView(spec: spec, metrics: metrics, palette: palette)
                    key.alternativesKeyboardType = keyboardType
                    key.accessibilityDelegate = self
                    addSubview(key)
                    views.append(key)
                }
            }
            entry = (built, views)
            planeCache[cacheKey] = entry
        }
        activePlaneKey = cacheKey
        if cacheKey.layoutID != nil {
            letterPlaneRecency.removeAll { $0 == cacheKey }
            letterPlaneRecency.insert(cacheKey, at: 0)
            while letterPlaneRecency.count > Self.cachedLetterLayouts {
                evictPlane(letterPlaneRecency.removeLast())
            }
        }

        rows = entry.rows
        keyViews = entry.views
        keyViews.forEach { $0.isHidden = false }
        applySpaceTitle()
        applyLayoutTitle()
        // Caps visibility lives on the views, not on the plane. A trackpad
        // that was still armed when this plane came up would otherwise leave
        // the letters it just cached at alpha 0 forever — `update()` does not
        // touch alpha, only ``capsAreHidden`` writes it.
        for key in keyViews { key.capsAreHidden = capsAreHidden }
        // Re-added rather than merely kept: `addSubview` moves it back above the
        // keys this plane has just installed. Previews and the accent popover
        // still come out on top, because both bring themselves to the front.
        swipeTrail.color = palette.swipeTrail
        addSubview(swipeTrail)
        fillPreviewPool()
        updateKeys()
        invalidateIntrinsicContentSize()
        setNeedsLayout()
        // `setNeedsLayout()` alone defers the new geometry to the next layout
        // pass, and `touchesBegan` walks an unordered set: a second finger
        // landing in the same event as a plane switch would resolve against an
        // empty map and be silently dropped. Two-thumb typists hit that.
        layoutIfNeeded()
    }

    /// Abandons everything in flight — held keys, delete repeat, an open accent
    /// popover. The keyboard calls this when it leaves the screen, because iOS
    /// does not always deliver `touchesCancelled` for a keyboard that is being
    /// dismissed, and a popover left behind reappears over the next field.
    func endActiveInteractions() {
        endDeleteRepeat()
        // A slide whose touch is dropped here ends like a lift: nothing it
        // could type back may outlive it.
        if tracked.contains(where: { $0.isDeleteSliding }) {
            delegate?.keyGrid(self, didProduce: .deleteSlideEnded)
        }
        releaseTouches()
    }

    /// Freezes every touch in flight on the key it is already holding.
    ///
    /// A plane switch replaces `keyViews` and the hit map, so a finger that was
    /// down when another thumb tapped `123` has nothing left to slide across.
    /// It used to be dropped outright, which is a keystroke the user typed and
    /// never saw: two-thumb typists hit `123` with one thumb while the other is
    /// still on a letter all the time. `KeyView` carries its own spec, so the
    /// pinned touch can still commit that letter when it lifts even though the
    /// view behind it now belongs to a plane that is no longer on screen.
    private func pinTouchesToTheirKeys() {
        if !tracked.isEmpty { TouchTrace.note("pin \(tracked.count) in flight") }
        spaceTrackpadTimer?.invalidate()
        spaceTrackpadTimer = nil
        swipeTrail.cancel()
        for item in tracked {
            // The popover and the balloon are both anchored to a plane that is
            // going away.
            item.longPressTimer?.invalidate()
            item.longPressTimer = nil
            // A trace in flight commits nothing at all: its path crossed a
            // plane that has gone, and the one letter the finger happens to
            // have stopped over is not the word it was drawing.
            if item.isSwiping { item.isEngaged = false }
            item.isSwiping = false
            item.swipePath = []
            item.isPinned = true
            endCursorDrag(for: item)
            item.key.isHighlighted = false
            recycle(item.preview)
            item.preview = nil
        }
        refreshCapsVisibility()
        dismissAlternatives()
    }

    private func releaseTouches() {
        if !tracked.isEmpty { TouchTrace.note("RELEASE \(tracked.count) in flight, uncommitted") }
        spaceTrackpadTimer?.invalidate()
        spaceTrackpadTimer = nil
        swipeTrail.cancel()
        for item in tracked {
            item.longPressTimer?.invalidate()
            item.longPressTimer = nil
            endCursorDrag(for: item)
            item.key.isHighlighted = false
            recycle(item.preview)
            item.preview = nil
        }
        tracked.removeAll()
        refreshCapsVisibility()
        dismissAlternatives()
    }

    private func updateKeys() {
        for key in keyViews {
            key.update(
                metrics: metrics,
                palette: palette,
                shift: shiftState,
                returnTitle: returnKeyTitle
            )
            if key.spec.cap == .newline { key.isEnabled = returnKeyIsEnabled }
        }
    }

    // MARK: - Touch tracking

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        measured("touchesBegan") { beginTouches(touches, with: event) }
    }

    private func beginTouches(_ touches: Set<UITouch>, with event: UIEvent?) {
        // Sorted, because `Set` has no order and two thumbs landing inside one
        // event would otherwise type in whichever order the set happened to
        // hash — the letters of a fast word arriving transposed.
        for touch in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
            let point = touch.location(in: self)
            guard var index = keyIndex(at: point, characterOnly: false)
            else {
                TouchTrace.note(
                    "began \(TouchTrace.name(touch)) "
                        + "(\(Int(point.x)),\(Int(point.y))) NO KEY "
                        + "targets=\(hitMap.targets.count) tracked=\(tracked.count)"
                )
                continue
            }
            var key = keyViews[index]
            TouchTrace.note(
                "began \(TouchTrace.name(touch)) "
                    + "(\(Int(point.x)),\(Int(point.y))) "
                    + "\(traceName(for: key)) tracked=\(tracked.count)"
            )
            // A dimmed Return takes no touch at all — not the highlight and not
            // the click, both of which would promise something it will not do.
            if key.spec.cap == .newline, !returnKeyIsEnabled { continue }
            rollOverHeldKeys()
            // The letter still held has only just been typed, and which one
            // this finger meant depends on it. Not when typing it changed the
            // plane: the finger was aimed at the keys it saw.
            if key.spec.cap.isCharacter, keyViews.indices.contains(index), keyViews[index] === key,
               let settled = keyIndex(at: point, characterOnly: false)
            {
                index = settled
                key = keyViews[settled]
            }
            let item = TrackedTouch(touch: touch, key: key, keyIndex: index, initialPoint: point)
            tracked.append(item)
            noteKeyActivity()
            key.isHighlighted = true
            // The click belongs to the press, not to the commit: the system
            // keyboard sounds a key as the finger lands, and every key here
            // does the same so the rhythm never depends on which key it was.
            measured("feedback") { feedback.keyPressed() }
            measured("showPreview") { showPreview(for: item) }
            if key.spec.cap == .space { scheduleSpaceTrackpad(for: item) }
            measured("scheduleAlternatives") { scheduleAlternatives(for: item) }
            if key.spec.cap.actsOnTouchDown {
                let planeBefore = plane
                performTouchDownAction(for: key, event: event)
                // The emoji page came up over the keys: another finger that
                // landed with this one has nothing left to press.
                if alpha == 0 { return }
                // Switching planes rebuilds the grid and pins every touch,
                // this one included. Unlike the other fingers it has nothing
                // worth committing — a plane key types nothing — so drop its
                // entry and re-register it against the plane the finger is now
                // looking at, letting it slide onto a symbol and type that on
                // lift the way the system keyboard does.
                if case .plane = key.spec.cap, plane != planeBefore {
                    tracked.removeAll { $0 === item }
                    if let landedIndex = self.keyIndex(at: point, characterOnly: false) {
                        let landed = keyViews[landedIndex]
                        let slide = TrackedTouch(
                            touch: touch,
                            key: landed,
                            keyIndex: landedIndex,
                            initialPoint: point,
                            planeToRestore: planeBefore
                        )
                        tracked.append(slide)
                        landed.isHighlighted = true
                    }
                }
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard let item = tracked.first(where: { $0.touch === touch }) else { continue }
            // Pinned by a plane switch: the keys it was moving over are gone, so
            // it waits for the lift that commits what it pressed.
            guard !item.isPinned, !item.rolledOver, !item.typedWhileHeld else { continue }
            let point = touch.location(in: self)

            if item.isChoosingAlternative {
                handleAlternativeMovement(item, point: point)
                continue
            }

            if item.key.spec.cap == .space {
                handleSpaceMovement(item, point: point)
                continue
            }

            // Sliding to a neighbour is a correction, not a hold, so it retires
            // the pending popover rather than firing it under a different key.
            if item.longPressTimer != nil,
               hypot(point.x - item.initialPoint.x, point.y - item.initialPoint.y) > 12
            {
                item.longPressTimer?.invalidate()
                item.longPressTimer = nil
            }

            // Delete held and slid left deletes by word: one per key width of
            // travel, and sliding back types them back.
            if item.key.spec.cap == .delete,
               handleDeleteSlide(item, point: point)
            {
                continue
            }

            guard item.allowsSlide else {
                // Function keys stay bound to their own touch but disengage when
                // the finger wanders off, so a drag away cancels instead of
                // firing something the user no longer intends.
                let isInside = stillHolds(item.key, at: point)
                guard item.isEngaged != isInside else { continue }
                item.isEngaged = isInside
                setHighlight(isInside, on: item.key)
                if item.key.spec.cap == .delete {
                    isInside ? startDeleteTimer() : endDeleteRepeat()
                }
                continue
            }

            if swipeTypingIsAvailable, item.allowsSwipe {
                let travelled = hypot(
                    point.x - item.initialPoint.x,
                    point.y - item.initialPoint.y
                )
                if !item.isSwiping, activeTouchCount == 1,
                   travelled > swipeActivationDistance
                {
                    // Only now is this a swipe. Below the threshold it is the
                    // slide-to-correct-a-target gesture the keyboard already
                    // had, and stealing that would break ordinary typing.
                    item.isSwiping = true
                    item.swipePath = [item.initialPoint]
                    recycle(item.preview)
                    item.preview = nil
                    // The trail starts at the key the finger came from, not at
                    // the point where the threshold was crossed: the first
                    // letter is part of the word, and a stroke that began in
                    // mid-air would look like a dropped frame.
                    swipeTrail.begin(at: item.initialPoint)
                    bringSubviewToFront(swipeTrail)
                    feedback.swipeBegan()
                }
                if item.isSwiping {
                    // Every sample the panel actually took, not just the one
                    // that survived to this frame. At 120Hz UIKit delivers
                    // several touches per display refresh and collapses them
                    // into one `touchesMoved`; taking only the last threw away
                    // most of the curve, which cost the recogniser the shape it
                    // scores against and left the trail visibly polygonal.
                    for sample in coalescedPoints(for: touch, in: event) {
                        item.swipePath.append(sample)
                        swipeTrail.extend(to: sample)
                    }
                    // A trace is meant to run across keys, so it re-targets on
                    // the boundary with no hysteresis at all.
                    if let index = keyIndex(at: point, characterOnly: true, leaning: false),
                       index != item.keyIndex
                    {
                        let previous = item.key
                        item.retarget(to: index, view: keyViews[index])
                        setHighlight(false, on: previous)
                        setHighlight(true, on: item.key)
                    }
                    continue
                }
            }

            // Past here the finger is correcting its target rather than tracing,
            // and both reasons a *fast* keystroke lands on the wrong letter are
            // decided in this step.
            //
            // The first is that another finger is already down. Typing at speed
            // overlaps the strokes, and panels report two close contacts noisily
            // — the finger that is lifting reads as a slide. Android pins the key
            // in exactly this case ("if there are currently multiple touches,
            // register the key even if the finger slides off the key"), with the
            // same carve-out for a modifier being chorded into a letter.
            guard activeTouchCount == 1 || item.isModifierSlide else { continue }

            // A thumb rolls as it presses, and one that landed near the line
            // is over it at once. The letter it pressed stays until it has
            // gone further than a roll does.
            if item.isOnLandingKey, item.key.spec.cap.isCharacter,
               hypot(point.x - item.initialPoint.x, point.y - item.initialPoint.y) < KeyHitMap.roll(on: item.key.frame)
            { continue }

            // The second is the boundary, which the hit map now holds the finger
            // back from until it has genuinely left the key it pressed.
            guard let index = hitMap.retargetIndex(
                from: item.keyIndex,
                at: point,
                characterOnly: true
            ), keyViews.indices.contains(index) else { continue }
            let previous = item.key
            item.retarget(to: index, view: keyViews[index])
            setHighlight(false, on: previous)
            setHighlight(true, on: item.key)
            showPreview(for: item)
        }
    }

    /// Every position the panel reported for this touch since the last event,
    /// oldest first — or just the current one if coalescing is unavailable.
    private func coalescedPoints(for touch: UITouch, in event: UIEvent?) -> [CGPoint] {
        guard let coalesced = event?.coalescedTouches(for: touch), !coalesced.isEmpty else {
            return [touch.location(in: self)]
        }
        return coalesced.map { $0.location(in: self) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        finish(touches, commit: true)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        finish(touches, commit: false)
    }

    private func finish(_ touches: Set<UITouch>, commit: Bool) {
        // Applied after the loop: restoring the plane rebuilds the grid and
        // pins every tracked touch, which would freeze the other fingers of a
        // multi-touch batch — clearing their previews and stopping them
        // tracking — before they have been read.
        var planeToRestore: KeyPlane?
        for touch in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
            guard let index = tracked.firstIndex(where: { $0.touch === touch }) else {
                TouchTrace.note(
                    "\(commit ? "end" : "cancel") \(TouchTrace.name(touch)) UNTRACKED"
                )
                continue
            }
            let item = tracked.remove(at: index)
            // How far the finger went between landing and lifting. A letter
            // that never appeared and left no touch at all has one remaining
            // explanation this keyboard could act on: the finger never left the
            // glass, so the second key was a continuation of the first press
            // rather than a press of its own. A long travel here is what that
            // looks like from inside.
            let lift = touch.location(in: self)
            let travel = hypot(lift.x - item.initialPoint.x, lift.y - item.initialPoint.y)
            TouchTrace.note(
                "\(commit ? "end" : "cancel") \(TouchTrace.name(touch)) "
                    + "\(traceName(for: item.key)) engaged=\(item.isEngaged) "
                    + "pinned=\(item.isPinned) swipe=\(item.isSwiping) "
                    + "cursor=\(item.isCursorTracking) "
                    + "travel=\(Int(travel)) at (\(Int(lift.x)),\(Int(lift.y)))"
            )
            // Typed already, when the next finger landed.
            if item.rolledOver { continue }
            if item.typedWhileHeld {
                item.isEngaged = false
                setHighlight(false, on: item.key)
                if item.isHoldingShift {
                    // A letter still down was pressed under Shift and is a
                    // capital when it lifts, so Shift stays on for that one,
                    // as after a tap. Its accents and its cancel still work.
                    // An accent row already open has its capitals.
                    let isLetterDown = tracked.contains {
                        $0.isEngaged && !$0.isChoosingAlternative && $0.key.previewText?.first?.isLetter == true
                    }
                    if shiftState == .on, !(commit && isLetterDown) { shiftState = .off }
                    delegate?.keyGridDidReleaseHeldShift(self)
                } else {
                    planeToRestore = .letters
                }
                continue
            }
            if item.key.spec.cap == .space {
                spaceTrackpadTimer?.invalidate()
                spaceTrackpadTimer = nil
            }
            item.longPressTimer?.invalidate()
            item.longPressTimer = nil
            var shouldCommit = Self.shouldCommitSpace(
                isEngaged: item.isEngaged,
                isCursorTracking: item.isCursorTracking,
                didSwitchLayout: item.didSwitchLayout,
                commit: commit
            )
            endCursorDrag(for: item)
            refreshCapsVisibility()
            // A slide that began on Shift or the plane key tracks characters
            // only, so sliding back onto the modifier leaves `item.key` on the
            // letter it passed over. Lifting there must type nothing.
            if item.isModifierSlide,
               !stillHolds(item.key, at: touch.location(in: self))
            {
                shouldCommit = false
            }
            item.isEngaged = false
            setHighlight(false, on: item.key)
            recycle(item.preview)
            item.preview = nil
            if item.key.spec.cap == .delete { endDeleteRepeat() }
            if item.isDeleteSliding {
                item.isDeleteSliding = false
                item.deleteSlideSteps = 0
                delegate?.keyGrid(self, didProduce: .deleteSlideEnded)
                continue
            }
            if item.isSwiping {
                let path = item.swipePath
                item.swipePath = []
                item.isSwiping = false
                // A committed swipe lets its trail fade out under the word that
                // just appeared; a cancelled one takes the trail with it.
                if commit {
                    // A traced word is not typing, so it closes the window
                    // rather than extending it — the same reason Android's
                    // recorder treats a batch input as ending the run.
                    lastLetterCommitAt = nil
                    if commitSwipe(path) {
                        swipeTrail.end()
                    } else {
                        // No word fits the trace. Typing nothing would drop a
                        // keystroke for what was, to the person, a press that
                        // drifted: type the key it began on instead.
                        swipeTrail.cancel()
                        if let first = keyIndex(at: item.initialPoint, characterOnly: true) {
                            completeKeyInteraction(keyViews[first], shouldCommit: true)
                        }
                    }
                } else {
                    swipeTrail.cancel()
                }
                continue
            }
            if item.isChoosingAlternative {
                let choice = alternativesView?.highlightedOption
                dismissAlternatives()
                guard commit, let choice else { continue }
                feedback.textCommitted()
                noteTypedUnderModifiers()
                delegate?.keyGrid(self, didProduce: .text(choice))
                releaseShiftAfterTyping()
                continue
            }
            noteKeyActivity()
            pendingLetterTap = Self.tapOffset(of: item.initialPoint, in: item.key.frame)
            let didCommit = completeKeyInteraction(
                item.key,
                shouldCommit: shouldCommit && !item.key.spec.cap.actsOnTouchDown
            )
            pendingLetterTap = nil
            // Typing a symbol this way returns to the plane the finger came
            // from; lifting on the plane key itself commits nothing and stays.
            if didCommit, let origin = item.planeToRestore { planeToRestore = origin }
        }
        endBatch(restoring: planeToRestore)
    }

    /// Settles the plane once every touch in a batch has been read. Not private,
    /// so a test can lift two fingers together without a real `UITouch`.
    func endBatch(restoring planeToRestore: KeyPlane? = nil) {
        // The space's return outranks a slide's restore: a slide off the
        // symbols key that types a digit while another finger types a space
        // would otherwise put the next word on the symbols plane.
        if let target = pendingPlaneReturn ?? planeToRestore { plane = target }
        pendingPlaneReturn = nil
    }

    /// The plane the system keyboard falls back to after `text` is typed on
    /// `plane`, or `nil` to stay.
    ///
    /// iOS treats the numbers and symbols planes as a detour from letters: a
    /// space after "5" or "$20" returns to letters, and so does an apostrophe,
    /// because "don't" is the only reason to fetch one. Staying put left the
    /// next word typed as `-/:;()` by anyone whose hands expect the system's
    /// behaviour.
    static func planeAfterCommit(
        text: String,
        plane: KeyPlane,
        homePlane: KeyPlane,
        typedOnPlane: Bool
    ) -> KeyPlane? {
        guard homePlane == .letters, plane == .numbers || plane == .symbols else { return nil }
        if text == " " { return typedOnPlane ? .letters : nil }
        if text == "'" || text == "\u{2019}" { return .letters }
        return nil
    }

    /// Whether lifting a spacebar finger types a space.
    ///
    /// A hold that became the cursor, or a swipe that changed the layout, has
    /// already done its job; the lift must not add a space on top. Kept pure
    /// so the three cases can be asserted without constructing a `UITouch`.
    /// Whether a key still under one finger is typed the moment another
    /// finger lands on the keyboard.
    ///
    /// The system keyboard does this (and so does Android's): two thumbs
    /// overlap at speed, and typing each key on its own lift types them in the
    /// order the fingers *leave*, which is not always the order they arrived —
    /// `th` comes out `ht` whenever the first thumb lingers, and `12` as `21`.
    /// Only a plain letter, digit or symbol or the space bar rolls over. An
    /// apostrophe does not: typing one sends the keyboard back to letters, so
    /// it waits for its own lift. A key mid-trace, mid-accent, moving the
    /// cursor, slid off a modifier or waiting out a plane switch keeps its own
    /// ending.
    static func rollsOver(
        cap: KeyCap,
        isEngaged: Bool,
        isBusy: Bool
    ) -> Bool {
        guard isEngaged, !isBusy else { return false }
        switch cap {
        case let .character(base): return base != "'" && base != "\u{2019}"
        case .space: return true
        default: return false
        }
    }

    /// Types every held key that rolls over, oldest first. See ``rollsOver``.
    /// For the next finger down on a key, and before any action of the strip or
    /// a panel (``StripAction``). A held Shift, Delete, space-bar cursor, accent
    /// row or swipe is not a letter and stays as it is.
    func rollOverHeldKeys() {
        for item in tracked where !item.rolledOver {
            let isBusy = item.isPinned || item.isSwiping || item.isChoosingAlternative
                || item.isCursorTracking || item.didSwitchLayout || item.isDeleteSliding
                || item.isModifierSlide
            guard Self.rollsOver(cap: item.key.spec.cap, isEngaged: item.isEngaged, isBusy: isBusy)
            else { continue }
            item.longPressTimer?.invalidate()
            item.longPressTimer = nil
            if item.key.spec.cap == .space {
                spaceTrackpadTimer?.invalidate()
                spaceTrackpadTimer = nil
            }
            item.rolledOver = true
            item.isEngaged = false
            setHighlight(false, on: item.key)
            recycle(item.preview)
            item.preview = nil
            pendingLetterTap = Self.tapOffset(of: item.initialPoint, in: item.key.frame)
            completeKeyInteraction(item.key, shouldCommit: true)
            pendingLetterTap = nil
        }
    }

    static func shouldCommitSpace(
        isEngaged: Bool,
        isCursorTracking: Bool,
        didSwitchLayout: Bool,
        commit: Bool
    ) -> Bool {
        commit && isEngaged && !isCursorTracking && !didSwitchLayout
    }

    /// The single completion boundary for ordinary taps and slide correction.
    /// Keeping the commit decision here makes cancellation testable without
    /// constructing UIKit-owned `UITouch` instances.
    @discardableResult
    func completeKeyInteraction(_ key: KeyView, shouldCommit: Bool) -> Bool {
        guard shouldCommit else { return false }
        switch key.spec.cap {
        case let .character(base):
            // Shift held down means capitals, whatever the press toggled:
            // holding it at the start of a sentence turned the automatic
            // capital off, and the letter typed under it is still a capital.
            if isShiftHeld, shiftState == .off { shiftState = .on }
            guard let text = key.previewText else { return false }
            recordTyping(isLetter: base.first?.isLetter == true)
            lastLetterTap = base.first?.isLetter == true ? pendingLetterTap : nil
            feedback.textCommitted()
            // First, so that the controller leaves a held Shift alone.
            noteTypedUnderModifiers()
            delegate?.keyGrid(self, didProduce: .text(text))
            // Also what ends a slide off Shift: one capital, then back to
            // lowercase. A locked Shift is a deliberate state and outranks it.
            releaseShiftAfterTyping()
            if !isPlaneHeld, let next = Self.planeAfterCommit(
                text: text, plane: plane, homePlane: homePlane, typedOnPlane: typedOnCurrentPlane
            ) { pendingPlaneReturn = next }
            typedOnCurrentPlane = true
            return true
        case .space:
            recordTyping(isLetter: false)
            feedback.textCommitted()
            noteTypedUnderModifiers()
            delegate?.keyGrid(self, didProduce: .space)
            if !isPlaneHeld, let next = Self.planeAfterCommit(
                text: " ", plane: plane, homePlane: homePlane, typedOnPlane: typedOnCurrentPlane
            ) { pendingPlaneReturn = next }
            return true
        case .newline:
            // A field that asked for `enablesReturnKeyAutomatically` has said
            // there is nothing to send yet. The key is drawn dimmed; it has to
            // act dimmed too, or the dimming is decoration.
            guard returnKeyIsEnabled else { return false }
            feedback.textCommitted()
            delegate?.keyGrid(self, didProduce: .newline)
            return true
        default:
            return false
        }
    }

    /// A finger is resting on Shift.
    private var isShiftHeld: Bool { tracked.contains { $0.isHoldingShift } }

    /// A finger is resting on the plane key it switched with. The plane stays
    /// up for as long as it does.
    private var isPlaneHeld: Bool { tracked.contains { $0.isHoldingPlane } }

    /// Capitals have been typed under a Shift that is still down. Nothing
    /// automatic may turn it off until it is let go.
    var isTypingUnderHeldShift: Bool {
        tracked.contains { $0.isHoldingShift && $0.typedWhileHeld }
    }

    private func noteTypedUnderModifiers() {
        for item in tracked where item.isHoldingShift || item.isHoldingPlane {
            item.typedWhileHeld = true
        }
    }

    /// One capital per tap of Shift, and as many as are typed while it is held.
    private func releaseShiftAfterTyping() {
        if shiftState == .on, !isShiftHeld { shiftState = .off }
    }

    /// Not private, so a test can press a plane key without a real `UITouch`.
    func performTouchDownAction(for key: KeyView, event: UIEvent?) {
        feedback.keyActionCommitted()
        switch key.spec.cap {
        case .delete:
            delegate?.keyGrid(self, didProduce: .deleteBackward)
            startDeleteTimer()
        case .shift:
            toggleShift()
        case let .plane(next):
            plane = next
            // The plane the user just asked for outranks a return that is
            // still queued. A space typed by rollover (the next finger landed
            // before it lifted) queues its return to letters without a lift to
            // settle it; left in place, the next lift would undo this switch.
            pendingPlaneReturn = nil
        case .globe:
            delegate?.keyGrid(self, didProduce: .nextInputMode(key, event))
        case .layoutSwitch:
            delegate?.keyGrid(self, didProduce: .nextLayout(forward: true))
        case .emoji:
            delegate?.keyGrid(self, didProduce: .emojiPage)
        default:
            break
        }
    }

    private func scheduleSpaceTrackpad(for item: TrackedTouch) {
        guard !UIAccessibility.isVoiceOverRunning else { return }
        guard cursorTrackpadIsAvailable else { return }
        // One drag at a time. A second finger on the spacebar would re-arm
        // the timer, fire a second `.beginCursorDrag`, and then the first
        // lift would `.endCursorDrag` while the other finger was still
        // driving — after which every step re-reads the document.
        guard !tracked.contains(where: { $0 !== item && $0.isCursorTracking }) else { return }
        spaceTrackpadTimer?.invalidate()
        spaceTrackpadTimer = Self.scheduleTimer(after: Self.trackpadHoldDelay) { [weak self, weak item] in
            guard let self,
                  let item,
                  self.tracked.contains(where: { $0 === item }),
                  item.isEngaged
            else { return }
            item.cursorPoint = item.touch.location(in: self)
            item.cursorTime = item.touch.timestamp
            item.cursorCarry = 0
            item.cursorSpeed = 0
            item.cursorLineCarry = 0
            item.cursorLineSpeed = 0
            self.refreshCapsVisibility()
            self.delegate?.keyGrid(self, didProduce: .beginCursorDrag)
            self.feedback.selectionChanged()
            UIAccessibility.post(notification: .announcement, argument: "Cursor control")
        }
    }

    /// Whether the spacebar becomes a trackpad at all. A setting now, and the
    /// same answer in every language.
    /// A still hold this long turns the space bar into a trackpad, as on
    /// Apple's keyboard. A tap that slides before then is still a space.
    static let trackpadHoldDelay: TimeInterval = 0.35

    var offersCursorTrackpad = true {
        didSet { if offersCursorTrackpad != oldValue { releaseTouches() } }
    }

    private var cursorTrackpadIsAvailable: Bool { offersCursorTrackpad }

    /// How far a finger crosses the spacebar before it means the layout rather
    /// than the cursor.
    ///
    /// A quarter of the bar, so it scales with the keyboard instead of being a
    /// number that is right on one device. Well past the 14pt that disarms the
    /// trackpad, because disarming is cheap and switching is not: a layout
    /// changed by accident costs the sentence being typed.
    private func layoutSwipeDistance(for item: TrackedTouch) -> CGFloat {
        min(max(item.key.frame.width / 4, 28), 44)
    }


    private func handleSpaceMovement(_ item: TrackedTouch, point: CGPoint) {
        guard let previous = item.cursorPoint else {
            let travel = point.x - item.initialPoint.x
            let rise = abs(point.y - item.initialPoint.y)
            let distance = hypot(travel, rise)
            if distance > 14 {
                spaceTrackpadTimer?.invalidate()
                spaceTrackpadTimer = nil
            }

            // The hold is what separates the two gestures on this key, and it
            // does the whole job on its own.
            //
            // A version of this told them apart by speed, so that a slow slide
            // could reach the cursor without waiting out the hold. It works,
            // and it costs more than it saves: a gentle swipe then moves the
            // cursor instead of changing the language, and the rule stops
            // being "hold, then drag" — which is the one people already carry
            // over from the system keyboard — and becomes a number that has to
            // be tuned by feel. Once the trackpad has armed this branch is not
            // reached at all, so nothing here can steal a cursor drag.
            //
            // Sideways is `abs(travel) > rise` rather than twice it: a thumb
            // does not cross a spacebar along a ruler, it swings from a
            // knuckle, and demanding twice the rise threw away exactly the
            // swipes a thumb makes. Equal is enough to separate a sweep from
            // the roll up towards `b`, which is what this guards against.
            if showsLayoutSwitchKey,
               !item.didSwitchLayout,
               abs(travel) > layoutSwipeDistance(for: item),
               abs(travel) > rise
            {
                item.didSwitchLayout = true
                setHighlight(false, on: item.key)
                feedback.keyActionCommitted()
                delegate?.keyGrid(self, didProduce: .nextLayout(forward: travel > 0))
                return
            }

            // Still a space, however far the finger slid before the hold
            // armed: Apple's keyboard types one too, and a slide that typed
            // nothing read as a missed space key.
            item.isEngaged = true
            setHighlight(true, on: item.key)
            return
        }

        item.isEngaged = true
        setHighlight(true, on: item.key)

        let now = item.touch.timestamp
        let elapsed = now - item.cursorTime
        item.cursorPoint = point
        item.cursorTime = now

        // Sideways only, and that is the whole gesture.
        //
        // There used to be a vertical half that moved the cursor a line at a
        // time. It was the only part of the drag that asked the host for the
        // document — twice per line crossed, on the main thread, against a
        // frame budget a single such read has been measured eating. It was also
        // the only part that could be wrong: `documentContextBeforeInput` is a
        // window of a few hundred characters rather than the document, and in
        // the hosts that return only the current paragraph there is no line
        // above to move to. A keyboard cannot see where the host wrapped text.
        //
        // Nothing is lost with it. The cursor moves by character offset and a
        // newline is a character, so dragging on past the end of a line crosses
        // into the next one and into the paragraph after that — at four points
        // a character once the finger is moving, a line is a flick. What goes
        // with it is a bug nobody had named: a sloped drag used to jump a line
        // *and* discard the horizontal travel it arrived with.
        let travel = point.x - previous.x
        let sample = elapsed > 0 ? abs(travel) / CGFloat(elapsed) : 0
        item.cursorSpeed = item.cursorSpeed * 0.6 + sample * 0.4
        let rate = CursorTrackpad.pointsPerCharacter(atSpeed: item.cursorSpeed)
        // What the finger is actually doing, so the two speeds the rate is
        // interpolated between can be chosen from a hand rather than from a
        // guess about one. Only while a drag is live, and only in a debug
        // build: an instrument that runs during ordinary typing is the one
        // that ends up producing the fault it was armed to find.
        TouchTrace.note(String(
            format: "cursor v=%4.0f pt/s  rate=%4.1f pt/ch  dx=%5.1f",
            item.cursorSpeed, rate, travel
        ))
        item.cursorCarry += travel / rate
        let steps = Int(item.cursorCarry.rounded(.towardZero))
        if steps != 0 {
            item.cursorCarry -= CGFloat(steps)
            delegate?.keyGrid(self, didProduce: .moveCursor(steps))
        }

        // Up and down move between lines, the second dimension of Apple's
        // trackpad: a line per line-height of finger, further when faster.
        let rise = point.y - previous.y
        let riseSample = elapsed > 0 ? abs(rise) / CGFloat(elapsed) : 0
        item.cursorLineSpeed = item.cursorLineSpeed * 0.6 + riseSample * 0.4
        let perLine = CursorTrackpad.pointsPerLine / CursorTrackpad.lineGain(atSpeed: item.cursorLineSpeed)
        item.cursorLineCarry += rise / perLine
        let lines = Int(item.cursorLineCarry.rounded(.towardZero))
        guard lines != 0 else { return }
        item.cursorLineCarry -= CGFloat(lines)
        delegate?.keyGrid(self, didProduce: .moveCursorLines(lines))
    }

    /// Hands the controller back the document it stopped reading while the
    /// finger was travelling.
    private func endCursorDrag(for item: TrackedTouch) {
        guard item.isCursorTracking else { return }
        item.cursorPoint = nil
        delegate?.keyGrid(self, didProduce: .endCursorDrag)
    }

    /// The trackpad blanks the keys, as the system keyboard does.
    ///
    /// Without it the mode is invisible: a finger dragging across something
    /// that still looks like a keyboard reads as a gesture that is not
    /// working, and the usual response is to press harder and lift — which is
    /// the one thing that ends it.
    private func refreshCapsVisibility() {
        let hidden = tracked.contains { $0.isCursorTracking }
        guard hidden != capsAreHidden else { return }
        capsAreHidden = hidden
        for key in keyViews { key.capsAreHidden = hidden }
    }

    // MARK: - Fast typing

    /// How long after a letter the keyboard still counts as being typed at
    /// speed. Android's `config_gesture_static_time_threshold_after_fast_typing`
    /// to the millisecond.
    private static let fastTypingWindow: TimeInterval = 0.5

    /// Whether the last letter is recent enough that this touch is part of a
    /// run rather than a considered single press.
    private var isInFastTyping: Bool {
        guard let lastLetterCommitAt else { return false }
        return Date().timeIntervalSince(lastLetterCommitAt) < Self.fastTypingWindow
    }

    /// Mirrors Android's `TypingTimeRecorder`: a letter always opens or extends
    /// the window, and a non-letter only extends one that is already open — so a
    /// full stop at the end of a sentence does not reopen it a second later.
    private func recordTyping(isLetter: Bool) {
        if isLetter || isInFastTyping { lastLetterCommitAt = Date() }
    }

    // MARK: - Swipe

    /// How far a finger must leave its key before this becomes a trace.
    ///
    /// Doubled inside the fast typing window, because a keystroke at speed
    /// skids far enough to look like the start of one and a swipe fired by
    /// accident replaces a whole word. Android answers the same problem by
    /// raising its gesture threshold for half a second after the last letter;
    /// raising the distance rather than refusing outright keeps a deliberate
    /// swipe mid-sentence available.
    private var swipeActivationDistance: CGFloat {
        isInFastTyping
            ? SwipeRecognizer.activationDistance * 2
            : SwipeRecognizer.activationDistance
    }

    private var swipeTypingIsAvailable: Bool {
        KeyboardPreferences.swipeTypingEnabled
            && allowsSwipeTyping
            // Only where there are letters to trace across. On the numbers and
            // symbols planes, and on the numeric keypads, a long drag is a
            // finger changing its mind about a key.
            && plane == .letters
            // And only against a word list in the layout's own language. The
            // shipped list is English, and a swipe on a French or Russian
            // layout ranked against it can only answer with an English word —
            // or, across Cyrillic keys, with nothing that makes sense at all.
            && swipeWordList?.serves(layout) == true
            && !UIAccessibility.isVoiceOverRunning
    }

    /// The letter centres of the current plane, which is what the recogniser
    /// scores against. Rebuilt per swipe rather than cached: it is thirty
    /// lookups, and a cache would go stale on every layout change.
    private func swipeKeys() -> [SwipeRecognizer.Key] {
        keyViews.compactMap { key in
            guard case let .character(text) = key.spec.cap,
                  let character = text.lowercased().first,
                  character.isLetter
            else { return nil }
            return SwipeRecognizer.Key(character: character, centre: CGPoint(
                x: key.frame.midX,
                y: key.frame.midY
            ))
        }
    }

    /// Types the word the trace spells. False when no word fits it.
    private func commitSwipe(_ path: [CGPoint]) -> Bool {
        guard let wordList = swipeWordList else { return false }
        let recognizer = SwipeRecognizer(keys: swipeKeys())
        guard recognizer.isUsable else { return false }
        let trace = recognizer.trace(path)
        let candidates = recognizer.candidates(for: trace, in: wordList)
        guard let best = candidates.first else { return false }
        feedback.swipeCommitted()
        delegate?.keyGrid(
            self,
            didProduce: .swipeWord(best, alternates: Array(candidates.dropFirst()))
        )
        if shiftState == .on { shiftState = .off }
        return true
    }

    // MARK: - Accent alternatives

    /// Arms the long press, when the key has something to offer.
    ///
    /// VoiceOver is excluded outright rather than adapted: a screen reader's
    /// focus model has no finger to hold, and the alternatives are reachable
    /// through the key's accessibility custom actions instead — see
    /// ``KeyView/refresh()``.
    private func scheduleAlternatives(for item: TrackedTouch) {
        // Not tied to the magnified preview. A landscape phone's keys are too
        // short for one, and tied together that took every accent with it: é
        // and ё could not be typed at all with the phone on its side.
        guard !UIAccessibility.isVoiceOverRunning,
              case let .character(base) = item.key.spec.cap,
              KeyAlternatives.hasOptions(for: base, keyboardType: keyboardType)
        else { return }
        item.longPressTimer?.invalidate()
        item.longPressTimer = Self.scheduleTimer(after: 0.45) { [weak self, weak item] in
            guard let self,
                  let item,
                  self.tracked.contains(where: { $0 === item }),
                  item.isEngaged
            else { return }
            self.presentAlternatives(for: item)
        }
    }

    private func presentAlternatives(for item: TrackedTouch) {
        guard case let .character(base) = item.key.spec.cap else { return }
        let options = KeyAlternatives.options(
            for: base,
            shift: shiftState,
            keyboardType: keyboardType
        )
        guard options.count > 1 else { return }

        // The magnified preview and the popover say the same thing; keeping both
        // would stack two surfaces over one key.
        recycle(item.preview)
        item.preview = nil

        let popover = alternativesView ?? {
            let created = KeyAlternativesView(palette: palette, metrics: metrics)
            addSubview(created)
            alternativesView = created
            return created
        }()
        let layout = AccentRowLayout.resolve(
            options: options,
            key: item.key.frame,
            // The whole grid, one-handed strip included: the row is drawn over
            // it, and the squeezed keys leave too little width of their own.
            width: bounds.width,
            keyHeight: metrics.keyHeight,
            roomAbove: item.key.frame.minY + roomAboveGrid
        )
        popover.show(
            options,
            palette: palette,
            metrics: metrics,
            quickAccents: KeyboardPreferences.quickAccentsEnabled,
            layout: layout
        )
        popover.frame = layout.frame
        popover.beginTracking(atX: convert(item.touch.location(in: self), to: popover).x)
        bringSubviewToFront(popover)
        popover.appear(animated: true)

        item.isChoosingAlternative = true
        item.longPressTimer = nil
        feedback.selectionChanged()
    }

    private func handleAlternativeMovement(_ item: TrackedTouch, point: CGPoint) {
        guard let popover = alternativesView else { return }
        let local = convert(point, to: popover)
        if popover.highlightOption(atX: local.x) {
            feedback.selectionChanged()
        }
    }

    /// A letter key's width, the distance one word of a delete slide takes.
    private var letterKeyWidth: CGFloat {
        let letter = keyViews.first {
            if case let .character(base) = $0.spec.cap { return base.first?.isLetter == true }
            return false
        }
        return max(letter?.frame.width ?? 32, 12)
    }

    /// Returns whether the slide owns this movement. It starts once the finger
    /// is a key width left of where it went down, which also stops the hold's
    /// repeat; from then on the number of words deleted follows the finger.
    private func handleDeleteSlide(_ item: TrackedTouch, point: CGPoint) -> Bool {
        let wanted = DeleteWordSlide.wordsWanted(
            startX: item.initialPoint.x, x: point.x, step: letterKeyWidth
        )
        if !item.isDeleteSliding {
            guard wanted > 0 else { return false }
            item.isDeleteSliding = true
            delegate?.keyGrid(self, didProduce: .deleteSlideBegan)
            endDeleteRepeat()
            item.isEngaged = true
            setHighlight(true, on: item.key)
        }
        while item.deleteSlideSteps < wanted {
            item.deleteSlideSteps += 1
            feedback.keyPressed()
            delegate?.keyGrid(self, didProduce: .deleteSlideStep(1))
        }
        while item.deleteSlideSteps > wanted {
            item.deleteSlideSteps -= 1
            feedback.selectionChanged()
            delegate?.keyGrid(self, didProduce: .deleteSlideStep(-1))
        }
        return true
    }

    private func dismissAlternatives() {
        alternativesView?.disappear(animated: true)
        for item in tracked { item.isChoosingAlternative = false }
    }

    private func toggleShift() {
        let now = Date()
        let isDoubleTap = lastShiftTapAt.map { now.timeIntervalSince($0) < 0.35 } ?? false
        lastShiftTapAt = now
        shiftState = isDoubleTap ? .locked : (shiftState == .off ? .on : .off)
        delegate?.keyGridDidToggleShift(self)
    }

    func key(at point: CGPoint, characterOnly: Bool) -> KeyView? {
        guard let index = keyIndex(at: point, characterOnly: characterOnly) else { return nil }
        return keyViews[index]
    }

    /// Times one phase of a touch into the trace.
    ///
    /// Everything measured so far happened on the *lift* — the letter, the
    /// suggestions, the strip. What a person means by a keyboard feeling heavy
    /// is the other end: the gap between the finger landing and the key looking
    /// pressed. That is this method's half.
    private func measured<T>(_ name: String, _ body: () -> T) -> T {
        guard TouchTrace.isEnabled else { return body() }
        let startedAt = CACurrentMediaTime()
        defer {
            TouchTrace.note(
                String(format: "    %@ %.1fms", name, (CACurrentMediaTime() - startedAt) * 1000)
            )
        }
        return body()
    }

    /// Whether a finger that pressed `key` is still holding it.
    ///
    /// The same slack the hit map already allows before it hands a *sliding*
    /// finger to a neighbour, applied to the question of whether a *held* key
    /// is still held. Without it that boundary is a knife edge, and every press
    /// moves: a thumb landing just inside the space bar's top edge and rolling
    /// upward as it presses leaves the rect it is standing on, disengages, and
    /// lifts having typed nothing.
    ///
    /// Measured on device: two spaces in 442 keystrokes were pressed, tracked
    /// and silently dropped, both within 2 pt of the bottom row's top edge —
    /// which is what "this is" arriving as "thisis" was. Worse than the missing
    /// space, the composition then ran two words together and autocorrect
    /// started offering to fix the result.
    private func stillHolds(_ key: KeyView, at point: CGPoint) -> Bool {
        let slack = hitMap.hysteresis
        return key.hitRect.insetBy(dx: -slack, dy: -slack).contains(point)
    }

    private func keyIndex(at point: CGPoint, characterOnly: Bool, leaning: Bool = true) -> Int? {
        let clamped = CGPoint(
            x: min(max(point.x, 0.5), max(bounds.width - 0.5, 0.5)),
            y: min(max(point.y, 0.5), max(bounds.height - 0.5, 0.5))
        )
        // The clamped point is the second question, not a different answer: a
        // touch that landed in the chrome beside the grid is asked about at the
        // nearest point inside it. What is deliberately absent is a fall back to
        // the *nearest* key — the hit map tiles the whole grid including its
        // gutters, so a point it does not claim is a point outside the keys, and
        // typing the closest letter to it would be inventing a keystroke.
        guard let index = hitMap.targetIndex(at: point, characterOnly: characterOnly, leaning: leaning)
            ?? hitMap.targetIndex(at: clamped, characterOnly: characterOnly, leaning: leaning),
            keyViews.indices.contains(index)
        else { return nil }
        return index
    }

    /// Distinct fingers on the grid.
    ///
    /// A slide off the plane key re-registers the same `UITouch` under a second
    /// `TrackedTouch`, and it is only the explicit removal of the first in
    /// `touchesBegan` that stops the two coexisting. Counting distinct touches
    /// rather than entries means this stays right if that ever slips.
    private var activeTouchCount: Int {
        var count = 0
        for (position, item) in tracked.enumerated()
        where !tracked[..<position].contains(where: { $0.touch === item.touch }) {
            count += 1
        }
        return count
    }

    /// Highlighting belongs to the key view, which two tracked touches can
    /// share. Only the last of them to let go may turn it off.
    private func setHighlight(_ isHighlighted: Bool, on key: KeyView) {
        if isHighlighted {
            key.isHighlighted = true
            return
        }
        guard !tracked.contains(where: { $0.isEngaged && $0.key === key }) else { return }
        key.isHighlighted = false
    }

#if DEBUG
    /// Shows a key's preview with no touch behind it, so the balloon can be
    /// rendered and looked at without installing the keyboard on a device.
    ///
    /// The throwaway `TrackedTouch` is deliberately not added to `tracked`: it
    /// carries no real `UITouch`, and live touch tracking must never see one.
    /// `showPreview` only reads the item, and the balloon it dequeues is a
    /// subview of the grid, so it survives for the render either way. Its
    /// `keyIndex` is deliberately out of range for the same reason: nothing
    /// will ever ask the hit map to re-target it.
    func previewKeyForRendering(_ key: KeyView) {
        showPreview(
            for: TrackedTouch(touch: UITouch(), key: key, keyIndex: -1, initialPoint: .zero)
        )
    }

    /// The accent row on screen, for the same renders and their tests.
    var accentRowForRendering: KeyAlternativesView? {
        alternativesView.flatMap { $0.isHidden ? nil : $0 }
    }

    /// Opens `key`'s accent row without waiting out the hold.
    func showAccentRowForRendering(_ key: KeyView) {
        presentAlternatives(
            for: TrackedTouch(touch: UITouch(), key: key, keyIndex: -1, initialPoint: .zero)
        )
    }
#endif

    // MARK: - Timers

    /// One-shot timer on the *common* run loop modes.
    ///
    /// `Timer.scheduledTimer` installs into `.default` only, which stops firing
    /// the moment UIKit enters tracking mode — which it does whenever a scroll
    /// view anywhere in this process is being dragged, the typing strip
    /// included. Every interaction timer in this view is armed by a
    /// finger, so a held Delete that quietly stopped repeating, or an accent
    /// popover that never opened, is a keyboard that has frozen as far as the
    /// person holding it is concerned. The session poller was already given
    /// `.common` for this exact reason; these are the timers that needed it more.
    static func scheduleTimer(
        after interval: TimeInterval,
        _ body: @escaping @MainActor () -> Void
    ) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: false) { _ in
            MainActor.assumeIsolated { body() }
        }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    // MARK: - Delete repeat

    /// The first repeat waits; the ones after it accelerate.
    ///
    /// The old behaviour was a flat 0.08 s from the first repeat, which is
    /// faster than the system keyboard at the start — so a hold meant to remove
    /// two letters removed five — and slower than it once a long deletion is
    /// genuinely under way.
    ///
    /// The floor is the part that has to stay honest. iOS settles at roughly
    /// ten characters a second and holds there; ramping to 0.045 s was more
    /// than twice that, which is how a hold meant to clear a word clears the
    /// sentence before the finger lifts.
    private static let deleteInitialDelay: TimeInterval = 0.5
    private static let deleteSlowestInterval: TimeInterval = 0.16
    private static let deleteFastestInterval: TimeInterval = 0.09
    /// After this many repeats a hold is clearly a bulk deletion, and whole
    /// words go rather than letters.
    private static let deleteWordThreshold = 16

    /// Delete pressed on the emoji page, which stands over these keys: the
    /// same press, and the same ramp while it is held.
    func beginDelete() {
        feedback.keyPressed()
        feedback.keyActionCommitted()
        delegate?.keyGrid(self, didProduce: .deleteBackward)
        startDeleteTimer()
    }

    func resumeDelete() { startDeleteTimer() }

    func endDelete() { endDeleteRepeat() }

    private func startDeleteTimer() {
        deleteTimer?.invalidate()
        deleteRepeatCount = 0
        deleteTimer = Self.scheduleTimer(after: Self.deleteInitialDelay) { [weak self] in
            self?.scheduleNextDelete()
        }
    }

    /// One repeat at a time, rescheduled at the ramped interval — a repeating
    /// timer cannot change its own period. Not private, so a test can step the
    /// ramp without waiting out real seconds of held Delete.
    func scheduleNextDelete() {
        deleteTimer?.invalidate()
        guard delegate?.keyGridShouldContinueDeleting(self) ?? true else {
            // The start of a line. Stopping here is what keeps a held Delete
            // from swallowing the paragraph above; continuing past it takes a
            // fresh press, which is the system's behaviour.
            endDeleteRepeat()
            return
        }
        deleteRepeatCount += 1
        let output: KeyboardOutput = deleteRepeatCount > Self.deleteWordThreshold
            ? .deleteWord
            : .deleteBackward
        feedback.deleteRepeated()
        delegate?.keyGrid(self, didProduce: output)

        // Eased from slow to fast over the first dozen repeats.
        let progress = min(CGFloat(deleteRepeatCount) / 12, 1)
        let interval = Self.deleteSlowestInterval
            - (Self.deleteSlowestInterval - Self.deleteFastestInterval) * Double(progress)
        deleteTimer = Self.scheduleTimer(after: interval) { [weak self] in
            self?.scheduleNextDelete()
        }
    }

    private func endDeleteRepeat() {
        deleteTimer?.invalidate()
        deleteTimer = nil
        deleteRepeatCount = 0
    }

    // MARK: - Preview

    /// How far the balloon's head reaches past each side of its key. Apple's
    /// is 12.3 pt (a 57.3 pt head over a 32.8 pt key, iPhone 17, iOS 26.5).
    static let previewOverhang: CGFloat = 12.3

    /// How far the balloon rises above its key: Apple's 66 pt over a 43 pt
    /// key, as far as there is room for.
    ///
    /// The system keyboard draws its top row's balloons past its own top
    /// edge. An extension cannot draw outside its view, so the top row gets
    /// what is left above it, less a point so the head's edge stays whole.
    static func previewRise(keyHeight: CGFloat, roomAbove: CGFloat) -> CGFloat {
        let wanted = keyHeight * (66.0 / 43.0)
        return max(keyHeight * 0.6, min(wanted, roomAbove - 1))
    }

    /// The keyboard's own room above this grid: the strip and the gap.
    private var roomAboveGrid: CGFloat {
        guard let window else { return .greatestFiniteMagnitude }
        return convert(CGPoint.zero, to: window).y
    }

    private func showPreview(for item: TrackedTouch) {
        guard metrics.showsPreview,
              item.key.spec.cap.isCharacter,
              let text = item.key.previewText
        else {
            recycle(item.preview)
            item.preview = nil
            return
        }

        let preview: KeyPreviewView
        let isNew: Bool
        if let existing = item.preview {
            preview = existing
            isNew = false
        } else {
            preview = dequeuePreview()
            item.preview = preview
            isNew = true
        }
        let frame = item.key.frame
        let width = frame.width + 2 * Self.previewOverhang
        let balloonHeight = Self.previewRise(
            keyHeight: frame.height,
            roomAbove: frame.minY + roomAboveGrid
        )
        let x = min(max(frame.midX - width / 2, 2), bounds.width - width - 2)
        // The preview reaches down over the key rather than floating above a
        // gap: the neck is what joins the two on the system keyboard, and the
        // gap is the tell that gives a third-party keyboard away.
        preview.frame = CGRect(
            x: x,
            y: frame.minY - balloonHeight,
            width: width,
            height: balloonHeight + frame.height
        )
        preview.show(
            text,
            balloonHeight: balloonHeight,
            neck: CGRect(
                x: frame.minX - x,
                y: balloonHeight,
                width: frame.width,
                height: frame.height
            )
        )
        bringSubviewToFront(preview)
        // Only the first appearance grows. Sliding from one key to the next
        // moves the same balloon, and re-animating it there would be the glyph
        // pulsing under a finger that is simply correcting its aim.
        if isNew { preview.appear(animated: KeyboardPreferences.keyPreviewAnimates) }
    }

    /// Reused rather than allocated per touch; a fast typist would otherwise
    /// create and discard a view for every keystroke.
    /// How many balloons the grid keeps standing by.
    ///
    /// Six, and all of them exist before the first keystroke. A pool that runs
    /// out is a pool that builds a `KeyPreviewView` and calls `addSubview` from
    /// inside `touchesBegan` — mutating the view hierarchy in the middle of
    /// UIKit delivering touches through it, and tearing it down again a moment
    /// later. At typing speed that happened on every letter, which is exactly
    /// when the fingers are arriving fastest and a lost press is least
    /// forgivable. Six covers two thumbs with four balloons still fading.
    private static let previewPoolSize = 6

    private func fillPreviewPool() {
        guard metrics.showsPreview else { return }
        while previewPool.count < Self.previewPoolSize {
            let preview = KeyPreviewView(palette: palette, metrics: metrics)
            preview.isHidden = true
            addSubview(preview)
            previewPool.append(preview)
        }
    }

    private func dequeuePreview() -> KeyPreviewView {
        if let reused = previewPool.popLast() {
            reused.isHidden = false
            return reused
        }
        // Only reachable if six balloons are in flight at once, which two hands
        // cannot manage. It still must not fail, so it builds one — and the
        // pool below keeps it rather than tearing it down again.
        let preview = KeyPreviewView(palette: palette, metrics: metrics)
        addSubview(preview)
        return preview
    }

    /// Fades the balloon back into its key and returns it to the pool.
    ///
    /// The view is pooled only once the fade has finished. A preview handed back
    /// mid-animation would be dequeued by the next keystroke while still
    /// shrinking, and the letter after it would appear half transparent —
    /// `appear(animated:)` resets both, but the pool is the honest place to draw
    /// the line.
    private func recycle(_ preview: KeyPreviewView?) {
        guard let preview else { return }
        preview.disappear(
            animated: metrics.showsPreview && KeyboardPreferences.keyPreviewAnimates
        ) { [weak self, weak preview] in
            guard let self, let preview else { return }
            // Kept, not torn down. Removing a view from the hierarchy while
            // touches are being delivered through it is the same disruption as
            // adding one, and a balloon costs nothing to leave hidden.
            guard previewPool.count < Self.previewPoolSize, preview.superview === self else {
                preview.removeFromSuperview()
                return
            }
            previewPool.append(preview)
        }
    }
}

extension KeyGridView: KeyViewAccessibilityDelegate {
    func keyView(_ key: KeyView, didChooseAlternative text: String) {
        delegate?.keyGrid(self, didProduce: .text(text))
        if shiftState == .on { shiftState = .off }
    }

    /// The double tap that locks Shift is two activations a screen reader
    /// spaces too far apart, so the lock is an action of its own.
    func keyViewDidToggleCapsLock(_ key: KeyView) {
        let locks = shiftState != .locked
        shiftState = locks ? .locked : .off
        lastShiftTapAt = nil
        feedback.keyActionCommitted()
        delegate?.keyGridDidToggleCapsLock(self)
        UIAccessibility.post(
            notification: .announcement,
            argument: locks ? "Caps lock on" : "Caps lock off"
        )
    }
}

private extension KeyCap {
    /// Modifiers and deletion respond as the finger lands; characters wait for
    /// lift so a slide can still correct the target.
    var actsOnTouchDown: Bool {
        switch self {
        case .delete, .shift, .plane, .globe, .layoutSwitch, .emoji: true
        // A blank never reaches here — it owns no hit target — but saying so
        // explicitly is what stops the next cap added to the enum from
        // defaulting into firing on touch-down.
        case .character, .space, .newline, .blank: false
        }
    }
}

/// Press and hold Delete, then slide left: each key width the finger travels
/// left of where it went down deletes one more word, sliding back right types
/// those words back, and lifting keeps what is deleted.
enum DeleteWordSlide {
    static func wordsWanted(startX: CGFloat, x: CGFloat, step: CGFloat) -> Int {
        guard step > 0 else { return 0 }
        return max(0, Int(((startX - x) / step).rounded(.down)))
    }
}
