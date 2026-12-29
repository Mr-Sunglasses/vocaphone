import UIKit

/// A single key. Deliberately not a `UIButton`: the grid owns touch tracking so
/// a finger can slide between keys and so the hit area can spill into the
/// gutters, neither of which per-control targets can express.
@MainActor
protocol KeyViewAccessibilityDelegate: AnyObject {
    /// A VoiceOver user choosing an accented alternative from the key's custom
    /// actions, which is the path that replaces the long-press gesture.
    func keyView(_ key: KeyView, didChooseAlternative text: String)
    /// A VoiceOver user locking or unlocking Shift from its custom action.
    func keyViewDidToggleCapsLock(_ key: KeyView)
}

final class KeyView: UIView {
    let spec: KeySpec
    weak var accessibilityDelegate: (any KeyViewAccessibilityDelegate)?
    /// Mirrors the field's keyboard type, so the VoiceOver actions for `.`
    /// offer domains in the same fields the long press does.
    var alternativesKeyboardType: UIKeyboardType = .default {
        didSet {
            guard alternativesKeyboardType != oldValue else { return }
            updateAlternativeActions()
        }
    }

    /// Touch area including the surrounding gutter. Computed by the grid during
    /// layout because only the grid knows which keys sit against an edge.
    var hitRect: CGRect = .zero

    /// How long a press stays visible even when the finger has already gone.
    ///
    /// A tap can be shorter than a frame. On a 60 Hz panel that is 16.6 ms, and
    /// a keystroke that goes down and up inside one frame is composited exactly
    /// once — with the key already back at rest. The letter is typed and the
    /// key never looked pressed, which is what "some keys don't respond" turns
    /// out to be: the input is fine and the feedback is missing.
    ///
    /// One composited frame, and not a millisecond more than it takes to
    /// guarantee one. This was four frames, on the reasoning that four is
    /// easier to see than one — but the hold runs *after the finger has left*,
    /// and a fast typist is on the next key 125 ms later. At 70 ms the key they
    /// just left was still lit under the key they were pressing, and the
    /// keyboard read as trailing a letter or two behind the hand. What the
    /// press needs is to be drawn at all; 20 ms clears a 60 Hz frame and is
    /// gone before the hand arrives anywhere else.

    /// How long the release has to wait so the press was visible. Pure, so the
    /// rule can be tested without a screen.
    static let minimumHighlightSeconds: TimeInterval = 0.02

    static func releaseDelay(shownFor seconds: TimeInterval) -> TimeInterval {
        max(0, minimumHighlightSeconds - seconds)
    }

    private var highlightedAt: CFTimeInterval = 0
    private var pendingRelease: DispatchWorkItem?

    var isHighlighted = false {
        didSet {
            guard isHighlighted != oldValue else { return }
            // A press that arrives during the hold cancels it: the key is being
            // used again, and it must look pressed now rather than finish
            // showing the last one.
            pendingRelease?.cancel()
            pendingRelease = nil
            if isHighlighted {
                highlightedAt = CACurrentMediaTime()
                applyColors()
                return
            }
            let delay = Self.releaseDelay(shownFor: CACurrentMediaTime() - highlightedAt)
            if delay > 0 {
                let work = DispatchWorkItem { [weak self] in
                    guard let self, !isHighlighted else { return }
                    applyColors(animated: KeyboardPreferences.keyReleaseFade)
                }
                pendingRelease = work
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
                return
            }
            // Only a character key settles back. Delete, Shift and the plane
            // keys drop their highlight the instant the finger leaves, which is
            // what the system does: a held Delete lifts to a key that is
            // already grey again, where a fade of even a tenth of a second
            // reads as the key sticking to the thumb.
            applyColors(
                animated: !isHighlighted
                    && spec.cap.isCharacter
                    && KeyboardPreferences.keyReleaseFade
            )
        }
    }

    /// Whether this key does anything when pressed. Only Return uses it, for
    /// the fields that set `enablesReturnKeyAutomatically` and expect the key to
    /// sit dimmed until there is something to send.
    var isEnabled = true {
        didSet {
            guard isEnabled != oldValue else { return }
            applyColors()
            accessibilityTraits = isEnabled
                ? .keyboardKey
                : [.keyboardKey, .notEnabled]
        }
    }

    private let titleLabel = UILabel()
    private let symbolView = UIImageView()
    private var metrics: KeyboardMetrics
    private var palette: KeyboardPalette
    private var shift: ShiftState = .off
    private var returnTitle = "return"

    /// What the spacebar says, or `nil` for the blank system spacebar.
    ///
    /// A keyboard with one layout keeps the bar blank, because there is nothing
    /// to tell. With two, the name of the language is the only thing that makes
    /// the swipe findable — an unlabelled gesture is one nobody performs, and
    /// the HIG asks a custom gesture to be discoverable rather than folklore.
    var spaceTitle: String? {
        didSet {
            guard spaceTitle != oldValue else { return }
            // Crossfaded rather than swapped: the name arrives because the
            // language just changed, and a caption that snaps in and out under
            // a finger reads as a glitch rather than as an answer.
            UIView.transition(with: titleLabel, duration: 0.2, options: .transitionCrossDissolve) {
                self.refresh()
            }
        }
    }

    /// What the language key says — the current layout's two letters.
    var layoutTitle: String? {
        didSet { if layoutTitle != oldValue { refresh() } }
    }

    init(spec: KeySpec, metrics: KeyboardMetrics, palette: KeyboardPalette) {
        self.spec = spec
        self.metrics = metrics
        self.palette = palette
        super.init(frame: .zero)

        layer.cornerCurve = .continuous
        applyShadow()
        // A key is the view a touch is hit-tested to — 516 of 520 touches in a
        // measured session landed on one of these rather than on the grid behind
        // them. UIKit gives a view with this flag off *only the first touch of a
        // multi-touch sequence* and withholds the rest, delivering them nowhere
        // at all. The grid has always had it on; the keys the touches actually
        // arrive at did not.
        isMultipleTouchEnabled = true

        titleLabel.textAlignment = .center
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.6
        titleLabel.isUserInteractionEnabled = false
        // Natural size only. Aspect-fitting would scale a 17pt glyph up to the
        // full height of the key.
        symbolView.contentMode = .center
        symbolView.isUserInteractionEnabled = false
        addSubview(titleLabel)
        addSubview(symbolView)

        // A blank is a hole in the grid, not a control: it takes no touch, so it
        // must not be somewhere VoiceOver can land either.
        isAccessibilityElement = spec.cap.isInteractive
        accessibilityTraits = .keyboardKey
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutTitleLabel()
        symbolView.frame = bounds.offsetBy(dx: 0, dy: spec.cap == .newline ? -metrics.lifts.returnArrow : 0)
        layer.cornerRadius = metrics.cornerRadius
        // Without an explicit path every key forces an offscreen pass to derive
        // its shadow, which is expensive when thirty of them redraw at once.
        // Nothing to derive when nothing is drawn.
        guard layer.shadowOpacity > 0 else { return }
        layer.shadowPath = UIBezierPath(
            roundedRect: bounds,
            cornerRadius: metrics.cornerRadius
        ).cgPath
    }

    func update(
        metrics: KeyboardMetrics,
        palette: KeyboardPalette,
        shift: ShiftState,
        returnTitle: String
    ) {
        // Shift changes on nearly every word, and re-deriving fonts and symbol
        // images for all thirty-odd keys each time is wasted work. Only the keys
        // whose rendering actually depends on the change redraw.
        let shiftChanged = self.shift != shift
        let structuralChange = self.metrics != metrics
            || self.palette != palette
            || self.returnTitle != returnTitle
        self.metrics = metrics
        self.palette = palette
        self.shift = shift
        self.returnTitle = returnTitle
        guard structuralChange || (shiftChanged && dependsOnShift) else { return }
        refresh()
    }

    private var dependsOnShift: Bool {
        spec.cap.isCharacter || spec.cap == .shift
    }

    /// The glyph this key would insert right now, used to fill the preview.
    var previewText: String? {
        spec.cap.resolvedText(shift: shift)
    }

    /// Blanks the cap without forgetting what it says.
    ///
    /// The cursor trackpad empties the keyboard the way iOS does. Fading the
    /// two layers rather than clearing their contents means coming back costs
    /// nothing and cannot disagree with ``refresh()`` about what this key is.
    var capsAreHidden = false {
        didSet {
            guard capsAreHidden != oldValue else { return }
            let target: CGFloat = capsAreHidden ? 0 : 1
            UIView.animate(withDuration: 0.14) {
                self.titleLabel.alpha = target
                self.symbolView.alpha = target
            }
        }
    }

    /// Sized to the text, not to the key.
    ///
    /// A label paints a bitmap the size of its bounds at screen scale, so one
    /// that filled its key painted a key-sized bitmap around a glyph a fraction
    /// of that — on every key of every cached plane, in an extension jetsam
    /// watches at about sixty megabytes. Centred on the same point, the text
    /// lands where the full-size label drew it; the origin is snapped to the
    /// pixel grid so the smaller layer is not composited between pixels.
    private func layoutTitleLabel() {
        let available = bounds.insetBy(dx: 2, dy: 0)
        let fitted = titleLabel.text?.isEmpty == false
            ? titleLabel.sizeThatFits(available.size)
            : .zero
        let size = CGSize(
            width: min(fitted.width.rounded(.up), available.width),
            height: min(fitted.height.rounded(.up), available.height)
        )
        let scale = max(traitCollection.displayScale, 1)
        func snapped(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
        // Immediate even inside the spacebar's crossfade, which runs `refresh`
        // in an animation block: a frame animating up from nothing would read
        // as the caption zooming in rather than fading.
        let lift = titleLabel.font.map { KeyGlyph.lift(for: spec.cap, text: titleLabel.text, font: $0, lifts: metrics.lifts) } ?? 0
        UIView.performWithoutAnimation {
            titleLabel.frame = CGRect(
                x: snapped(available.midX - size.width / 2),
                y: snapped(available.midY - size.height / 2 - lift),
                width: size.width,
                height: size.height
            )
        }
    }

    private func refresh() {
        defer { layoutTitleLabel() }
        // Apple's shift, delete and return glyphs measured about a tenth
        // smaller than ours were (51 px tall against 58 at 3x) and lighter.
        let symbolFont = UIFont.systemFont(ofSize: metrics.symbolSize, weight: .regular)
        let symbolConfiguration = UIImage.SymbolConfiguration(font: symbolFont)

        switch spec.cap {
        case .character:
            let text = spec.cap.resolvedText(shift: shift)
            titleLabel.text = text
            if let text, text.count > 1 {
                let size = metrics.letterFontSize * KeyGlyph.wordScale
                titleLabel.font = KeyFont.letter(size, maximum: size + 4)
            } else if !KeyGlyph.isLetter(text), let size = metrics.digitFontSize {
                titleLabel.font = KeyFont.scaled(size, maximum: size + 6, weight: .medium)
            } else {
                // Capitals a size down, as Apple sets them: its capital E
                // stands 46 px tall at 3x where ours stood 51.
                let size = KeyGlyph.isCapitalLetter(text)
                    ? metrics.letterFontSize * KeyGlyph.capitalScale
                    : metrics.letterFontSize
                titleLabel.font = KeyFont.letter(size, maximum: size + 6)
            }
            symbolView.image = nil
        case .shift:
            titleLabel.text = nil
            symbolView.image = UIImage(
                systemName: shiftSymbolName,
                withConfiguration: symbolConfiguration
            )
        case .delete:
            titleLabel.text = nil
            symbolView.image = UIImage(
                systemName: "delete.left",
                withConfiguration: symbolConfiguration
            )
        case .globe:
            titleLabel.text = nil
            symbolView.image = UIImage(
                systemName: "globe",
                withConfiguration: symbolConfiguration
            )
        case .emoji:
            // Filled in the dark, outlined in the light, as Apple's is.
            titleLabel.text = nil
            symbolView.image = EmojiIcon.smile(filled: palette.isDark, side: 19.5)
        case .layoutSwitch:
            // Two letters rather than a glyph. Every symbol that means
            // "language" is either the globe — which belongs to the key that
            // leaves for another keyboard — or an abstract letterform that
            // says "text" and not which text. The code says where you are, and
            // it is the same two characters in the picker and on the key.
            titleLabel.text = layoutTitle
            titleLabel.font = planeFont
            symbolView.image = nil
        case .space:
            // Blank on a one-layout keyboard, as the system spacebar is; its
            // name remains available through the key's accessibility label.
            // Otherwise the language, between the two chevrons that say which
            // way the finger goes.
            titleLabel.text = spaceTitle
            titleLabel.font = functionFont
            symbolView.image = nil
        case .newline:
            if returnTitle == "return" || returnTitle == KeyLayout.checkmarkTitle {
                titleLabel.text = nil
                symbolView.image = UIImage(
                    systemName: returnTitle == "return" ? "return" : "checkmark",
                    withConfiguration: symbolConfiguration
                )
            } else {
                titleLabel.text = returnTitle
                titleLabel.font = functionFont
                symbolView.image = nil
            }
        case let .plane(plane):
            titleLabel.text = KeyLayout.planeTitle(plane)
            titleLabel.font = planeFont(for: plane)
            symbolView.image = nil
        case .blank:
            titleLabel.text = nil
            symbolView.image = nil
        }

        accessibilityLabel = spec.cap.accessibilityLabel(shift: shift)
        updateAlternativeActions()
        if case .shift = spec.cap {
            accessibilityValue = switch shift {
            case .off: "Off"
            case .on: "On"
            case .locked: "Caps lock"
            }
        }
        applyColors()
    }

    /// The accented forms, offered to VoiceOver as custom actions.
    ///
    /// The long press they mirror is unavailable under VoiceOver — the gesture
    /// is intercepted before the grid ever sees it — so without this the accents
    /// would simply not exist for a screen-reader user. The base character is
    /// dropped from the list: activating the key already types it.
    private func updateAlternativeActions() {
        if spec.cap == .shift {
            let name = shift == .locked ? "Turn off caps lock" : "Turn on caps lock"
            accessibilityCustomActions = [
                UIAccessibilityCustomAction(name: name) { [weak self] _ in
                    guard let self, let accessibilityDelegate else { return false }
                    accessibilityDelegate.keyViewDidToggleCapsLock(self)
                    return true
                },
            ]
            return
        }
        guard case let .character(base) = spec.cap,
              KeyAlternatives.hasOptions(for: base, keyboardType: alternativesKeyboardType)
        else {
            accessibilityCustomActions = nil
            return
        }
        accessibilityCustomActions = KeyAlternatives
            .options(for: base, shift: shift, keyboardType: alternativesKeyboardType)
            .dropFirst()
            .map { option in
                UIAccessibilityCustomAction(name: option) { [weak self] _ in
                    guard let self else { return false }
                    accessibilityDelegate?.keyView(self, didChooseAlternative: option)
                    return true
                }
            }
    }

    private var functionFont: UIFont {
        KeyFont.scaled(
            metrics.functionFontSize,
            maximum: metrics.functionFontSize + 4,
            weight: .medium
        )
    }

    /// `ABC` and the language key, and `123` upright: 18.5 pt on the standard
    /// keyboard, where Apple's `123` is 40 px tall at 3x.
    private var planeFont: UIFont {
        let size = metrics.digitFontSize == nil ? metrics.functionFontSize + 1 : 18.5
        return KeyFont.scaled(size, maximum: size + 3)
    }

    private func planeFont(for plane: KeyPlane) -> UIFont {
        // An iPad keeps the one size it had; Apple's was not measured there.
        guard metrics.digitFontSize != nil else { return planeFont }
        return switch plane {
        case .symbols:
            // 24 pt wide on Apple's key, in either orientation; ours was 33.
            KeyFont.scaled(11.25, maximum: 14, weight: .semibold)
        case .numbers where spec.hasSmallLabel:
            // 23 pt wide on Apple's key, in either orientation.
            KeyFont.scaled(14.5, maximum: 17)
        case .numbers:
            metrics.numbersLabel.map { KeyFont.scaled($0.size, maximum: $0.size + 3, weight: $0.weight) } ?? planeFont
        default:
            planeFont
        }
    }

    private var shiftSymbolName: String {
        switch shift {
        case .off: "shift"
        case .on: "shift.fill"
        case .locked: "capslock.fill"
        }
    }

    /// The style this key is actually drawn in right now.
    ///
    /// An active Shift is drawn on the *standard* key surface rather than the
    /// function one. That is the system keyboard's own behaviour and the reason
    /// it is legible at a glance: the filled glyph alone is a small difference
    /// to spot mid-sentence, and the lifted surface is what says "the next
    /// letter is a capital" without being read.
    ///
    /// The brand accent stays out of it. A mint Shift made the resting keyboard
    /// look like something was running.
    private var renderedStyle: KeyStyle {
        guard spec.cap == .shift, shift.isUppercase else { return spec.style }
        return .standard
    }

    /// The drop shadow under a key.
    ///
    /// 16% black at a 0.75pt radius, one point down, is a hard dark line under
    /// every key — the contact shadow of a keyboard nobody has drawn this way
    /// in years, thirty of them at once. Where the keys carry the system's own
    /// fill against the system's own backdrop, that separation is already
    /// there, and this draws nothing.
    private func applyShadow() {
        guard !palette.usesSystemKeyboardBackdrop, spec.cap.isInteractive else {
            layer.shadowOpacity = 0
            return
        }
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.16
        layer.shadowRadius = 0.75
        layer.shadowOffset = CGSize(width: 0, height: 1.25)
    }

    private func applyColors(animated: Bool = false) {
        let style = renderedStyle
        // Search's ✓ is the system's blue, as on Apple's, not this app's own.
        let isCheckmark = spec.cap == .newline && returnTitle == KeyLayout.checkmarkTitle
        let background = isCheckmark
            ? UIColor(red: 0, green: 122 / 255, blue: 1, alpha: isHighlighted ? 0.7 : 1)
            : isHighlighted ? palette.pressedBackground(for: style) : palette.background(for: style)
        let foreground = isCheckmark ? .white : palette.foreground(for: style)
        let apply = {
            self.backgroundColor = self.spec.cap.isInteractive ? background : .clear
            self.titleLabel.textColor = foreground
            self.symbolView.tintColor = foreground
            // Dimmed rather than hidden: a Return that vanishes when the field
            // is empty is a keyboard that has lost a key.
            self.alpha = self.isEnabled ? 1 : 0.4
        }
        // Pressing is instant — the finger is already there and any delay reads
        // as lag. Releasing fades, because the system keyboard's key settles
        // back rather than snapping, and an instant restore under a fast typist
        // is a strobe.
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            apply()
            return
        }
        // Half of what it was. The key settles back rather than snapping — the
        // system's does the same — but 110 ms of settling ran on past the next
        // keystroke, and a row of keys still fading behind the hand is exactly
        // what a keyboard lagging looks like.
        UIView.animate(
            withDuration: 0.06,
            delay: 0,
            options: [.beginFromCurrentState, .allowUserInteraction],
            animations: apply
        )
    }
}

/// The magnified glyph shown above a pressed character key. The system keyboard
/// relies on this to confirm what was typed while the fingertip covers the key.
///
/// Drawn as one path rather than a floating rounded rectangle. iOS joins the
/// balloon to the key with a tapered neck, and a bubble hovering over a gap is
/// the detail that gives a third-party keyboard away at a glance. The view
/// therefore spans from the top of the balloon down to the bottom of the key,
/// and ``show(_:balloonHeight:neck:)`` is told where the key sits inside it.
final class KeyPreviewView: UIView {
    private let label = UILabel()
    private let shape = CAShapeLayer()
    private let keyCornerRadius: CGFloat
    private let balloonCornerRadius: CGFloat
    private var balloonHeight: CGFloat = 0
    private var neck: CGRect = .zero
    private var appearedAt: CFTimeInterval = 0

    /// A balloon says where the finger is. It has no business outliving it.
    ///
    /// This was held for 70 ms past the lift, so that a tap shorter than a frame
    /// still showed one. What it actually produced was a balloon still standing
    /// over the row while the next key was being pressed — two and three of them
    /// at typing speed — which is what "the keyboard lags when I move between
    /// keys" turned out to be. The key's own highlight is what guarantees a
    /// press is seen, and it is bounded for that. This one follows the finger.
    static let minimumPreviewSeconds: TimeInterval = 0

    init(palette: KeyboardPalette, metrics: KeyboardMetrics) {
        keyCornerRadius = metrics.cornerRadius
        balloonCornerRadius = metrics.cornerRadius + 4
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        // The shape carries the fill and the shadow; the view itself must not
        // paint a rectangle behind it.
        backgroundColor = .clear
        shape.fillColor = palette.raisedKey.cgColor
        shape.shadowColor = UIColor.black.cgColor
        // The system's balloon casts none on iOS 26; it is told from the row
        // by being a step lighter (see `KeyboardPalette.raisedKey`).
        shape.shadowOpacity = palette.usesSystemKeyboardBackdrop ? 0 : 0.22
        shape.shadowRadius = 5
        shape.shadowOffset = CGSize(width: 0, height: 3)
        layer.addSublayer(shape)

        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.5
        label.textColor = palette.keyForeground
        label.font = KeyFont.letter(
            metrics.letterFontSize * 1.6,
            maximum: metrics.letterFontSize * 1.9
        )
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Geometry changes here are driven by the finger, so the implicit
        // animation on a shape layer's path would smear the glyph across the
        // keyboard as the touch slides between keys.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.frame = bounds
        let path = outline().cgPath
        shape.path = path
        shape.shadowPath = path
        CATransaction.commit()
        // The glyph belongs in the balloon, not centred over the whole view —
        // the neck is the key the finger is already covering.
        label.frame = CGRect(x: 0, y: 0, width: bounds.width, height: balloonHeight)
    }

    func show(_ text: String, balloonHeight: CGFloat, neck: CGRect) {
        label.text = text
        self.balloonHeight = balloonHeight
        self.neck = neck
        setNeedsLayout()
    }

    /// Grows the balloon out of the key it belongs to.
    ///
    /// The system keyboard's preview does not simply exist: it swells from the
    /// key under the finger in about a frame and a half. Appearing fully formed
    /// is the single clearest tell that a keyboard is not the system one — it
    /// reads as a tooltip rather than as the key itself lifting — and it costs
    /// one short animation to fix.
    ///
    /// The anchor is the bottom of the view, which is the bottom of the *key*,
    /// so the growth runs upward out of what the finger is covering.
    func appear(animated: Bool) {
        appearedAt = CACurrentMediaTime()
        layer.removeAllAnimations()
        isHidden = false
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            alpha = 1
            transform = .identity
            return
        }
        // Opaque from the first frame. The balloon confirms a key that is
        // already under the finger, so anything it fades in over is time the
        // press spends looking unanswered — at 90 ms that was most of a fast
        // keystroke, and it is what "not as quick as other keyboards" measured
        // out to. The growth stays: the system's balloon grows out of its key
        // too, and a scale is free where an opacity ramp is a delay.
        alpha = 1
        transform = Self.growth(from: 0.82, 0.62, in: bounds)
        UIView.animate(
            withDuration: 0.05,
            delay: 0,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            self.transform = .identity
        }
    }

    /// Settles the balloon back into the key and hands the view back.
    ///
    /// `completion` runs whether or not the fade finished, so a pooled preview
    /// is never left half-transparent for the next keystroke to dequeue.
    func disappear(animated: Bool, completion: @escaping () -> Void) {
        let elapsed = CACurrentMediaTime() - appearedAt
        let remaining = max(0, Self.minimumPreviewSeconds - elapsed)
        if remaining > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + remaining) { [weak self] in
                self?.disappear(animated: animated, completion: completion)
            }
            return
        }
        layer.removeAllAnimations()
        let finish = {
            self.isHidden = true
            self.alpha = 1
            self.transform = .identity
            completion()
        }
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            finish()
            return
        }
        UIView.animate(
            withDuration: 0.08,
            delay: 0,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            self.alpha = 0
            self.transform = Self.growth(from: 0.9, 0.75, in: self.bounds)
        } completion: { _ in
            finish()
        }
    }

    /// A scale about the view's *bottom* edge, expressed as an ordinary
    /// transform.
    ///
    /// The bottom of this view is the bottom of the key, so scaling there is
    /// what makes the balloon look like it grew out of what the finger is
    /// covering. Done with a translation rather than by moving `layer.anchorPoint`
    /// — an anchor point that is not the centre silently changes what setting
    /// `frame` means, and this view's frame is rewritten on every slide between
    /// keys.
    private static func growth(from scaleX: CGFloat, _ scaleY: CGFloat, in bounds: CGRect) -> CGAffineTransform {
        CGAffineTransform(translationX: 0, y: bounds.height * (1 - scaleY) / 2)
            .scaledBy(x: scaleX, y: scaleY)
    }

    /// The balloon, the tapered shoulders, and the neck over the key, as one
    /// closed path drawn clockwise from the balloon's top-left corner.
    private func outline() -> UIBezierPath {
        let width = bounds.width
        let height = bounds.height
        let balloonBottom = balloonHeight
        // A neck wider than the balloon, or one that has not been set yet,
        // would fold the path inside out. Fall back to the plain balloon.
        let minX = max(neck.minX, 0)
        let maxX = min(neck.maxX, width)
        guard balloonBottom > 0, height > balloonBottom, maxX - minX > 0, minX > 0 || maxX < width
        else {
            return UIBezierPath(
                roundedRect: CGRect(x: 0, y: 0, width: width, height: max(height, 1)),
                cornerRadius: balloonCornerRadius
            )
        }

        let corner = min(balloonCornerRadius, width / 2, balloonBottom / 2)
        let keyCorner = min(keyCornerRadius, (maxX - minX) / 2)
        // How far the taper runs up into the balloon, and how far it runs down
        // past the balloon before the neck settles vertical. The curve between
        // them is cubic with both control points on the verticals it joins, so
        // the shoulder leaves the balloon and meets the neck without a corner —
        // the long concave sweep is most of what makes the system's preview
        // read as one moulded shape rather than a box on a stick.
        let shoulder = min(balloonBottom * 0.45, 20)
        let drop = min((height - balloonBottom) * 0.35, 14)

        let path = UIBezierPath()
        path.move(to: CGPoint(x: corner, y: 0))
        path.addLine(to: CGPoint(x: width - corner, y: 0))
        path.addQuadCurve(
            to: CGPoint(x: width, y: corner),
            controlPoint: CGPoint(x: width, y: 0)
        )
        path.addLine(to: CGPoint(x: width, y: balloonBottom - shoulder))
        path.addCurve(
            to: CGPoint(x: maxX, y: balloonBottom + drop),
            controlPoint1: CGPoint(x: width, y: balloonBottom + drop * 0.55),
            controlPoint2: CGPoint(x: maxX, y: balloonBottom - shoulder * 0.55)
        )
        path.addLine(to: CGPoint(x: maxX, y: height - keyCorner))
        path.addQuadCurve(
            to: CGPoint(x: maxX - keyCorner, y: height),
            controlPoint: CGPoint(x: maxX, y: height)
        )
        path.addLine(to: CGPoint(x: minX + keyCorner, y: height))
        path.addQuadCurve(
            to: CGPoint(x: minX, y: height - keyCorner),
            controlPoint: CGPoint(x: minX, y: height)
        )
        path.addLine(to: CGPoint(x: minX, y: balloonBottom + drop))
        path.addCurve(
            to: CGPoint(x: 0, y: balloonBottom - shoulder),
            controlPoint1: CGPoint(x: minX, y: balloonBottom - shoulder * 0.55),
            controlPoint2: CGPoint(x: 0, y: balloonBottom + drop * 0.55)
        )
        path.addLine(to: CGPoint(x: 0, y: corner))
        path.addQuadCurve(
            to: CGPoint(x: corner, y: 0),
            controlPoint: CGPoint(x: 0, y: 0)
        )
        path.close()
        return path
    }
}

/// Where a letter sits on its key.
///
/// A label centres its line box, and a lowercase letter is not the middle of
/// its line box: it sits on the baseline, under the room kept for capitals and
/// ascenders. Ours stood 8 px (at 3x) below the middle of the key; Apple's
/// lowercase letters centre their x-height on the key, and its capitals stand a
/// point above the middle. Measured in the iPhone 17 simulator, the two
/// keyboards over the same field.
enum KeyGlyph {
    /// Apple's capitals against its lowercase, by cap height: 46 px against
    /// the 51 px a capital at the lowercase size stands.
    static let capitalScale: CGFloat = 0.9
    /// How far above the key's middle a capital's centre sits, which puts it on
    /// the lowercase letters' baseline.
    static let capitalOpticalLift: CGFloat = 1

    /// `.com` against a letter, and how far above the key's middle it sits.
    static let wordScale: CGFloat = 0.78
    static let wordLift: CGFloat = 1.1

    static func isLetter(_ text: String?) -> Bool {
        isCapitalLetter(text) || isLowercaseLetter(text) || text?.first?.isLetter == true
    }

    static func isCapitalLetter(_ text: String?) -> Bool {
        guard let text, text.count == 1 else { return false }
        return text != text.lowercased()
    }

    /// Letters and digits with nothing below the baseline and nothing
    /// lowercase: a digit key, `123`, `ABC`.
    static func isCapHeightLabel(_ text: String?) -> Bool {
        guard let text, !text.isEmpty else { return false }
        return text.allSatisfy { $0.isNumber || ($0.isLetter && $0.isUppercase) }
    }

    static func isLowercaseLetter(_ text: String?) -> Bool {
        guard let text, text.count == 1 else { return false }
        return text != text.uppercased()
    }

    /// How far to raise the label so the glyph, rather than its line box, is
    /// where Apple has it. A word (`search`, a language) stays centred.
    static func lift(for cap: KeyCap, text: String?, font: UIFont, lifts: KeyLifts) -> CGFloat {
        // The line box's middle, measured down from its top, against the
        // glyph's middle: the baseline is `ascender` down, and the glyph rises
        // half its own height above that.
        let lineMiddle = font.lineHeight / 2
        let capitals = (font.ascender - font.capHeight / 2) - lineMiddle
        switch cap {
        case .plane(.symbols):
            return capitals + lifts.symbolsPlane
        case .plane:
            // `123`, `ABC`. Apple's `123` sat 3 px (at 3x) higher than ours
            // did when it was left to the line box.
            return capitals + lifts.planes
        case .character where (text?.count ?? 0) > 1:
            return (font.ascender - font.xHeight / 2) - lineMiddle + wordLift
        case .character where !isLetter(text):
            // Punctuation stands on the digits' baseline.
            return capitals + lifts.digits
        case .character where isCapitalLetter(text):
            return capitals + capitalOpticalLift + lifts.letters
        case .character where isLowercaseLetter(text):
            return (font.ascender - font.xHeight / 2) - lineMiddle + lifts.letters
        default:
            return isCapHeightLabel(text) ? capitals + lifts.planes : 0
        }
    }
}
