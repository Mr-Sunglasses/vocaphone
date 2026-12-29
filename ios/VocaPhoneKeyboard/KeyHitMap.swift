import CoreGraphics

/// The effective targets for one laid-out keyboard plane.
///
/// Keys can visually leave a gutter between them while still claiming that
/// space for touch input. Keeping the selection rule separate from `UIView`
/// traversal makes that rule deterministic, testable, and shared by every
/// touch path. The visible geometry remains the source of truth; what the
/// language model contributes is a choice between letters near the line
/// between them — see ``likelihood``.
struct KeyHitMap {
    struct Target: Equatable {
        /// Stable layout order, used only when a point is exactly equidistant
        /// from two visual centres.
        let index: Int
        let frame: CGRect
        let hitRect: CGRect
        let isCharacter: Bool
        /// The lowercase letter this key types, for keys that type one. This is
        /// what ``likelihood`` is keyed by, so a plane change or a re-layout
        /// does not invalidate a prediction that is about letters rather than
        /// about positions.
        var character: Character?
        /// Where fingers land when they mean this key: its middle, or a little
        /// under it (``KeyHitMap/lowTouch(rowGap:)``).
        let aim: CGPoint

        init(
            index: Int,
            frame: CGRect,
            hitRect: CGRect,
            isCharacter: Bool,
            character: Character? = nil,
            aimedLow: CGFloat = 0
        ) {
            self.index = index
            self.frame = frame
            self.hitRect = hitRect
            self.isCharacter = isCharacter
            self.character = character
            aim = CGPoint(x: frame.midX, y: frame.midY + aimedLow)
        }
    }

    /// How far under the middle of the gutter the line between two rows runs.
    ///
    /// Fingers land lower than their owners aim. Apple's line is 4.5 pt under
    /// the middle of an 11 pt gutter, a point above the keys below it (iPhone 14
    /// Pro, iOS 27.3). It stays inside the gutter, so every key still answers
    /// for all of what it shows.
    static func lowTouch(rowGap: CGFloat) -> CGFloat { rowGap * 0.41 }

    /// How far a finger must travel from where it landed before the letter it
    /// pressed can change, as a share of the key's width.
    ///
    /// A thumb rolls as it presses. On Apple's keyboard 16 pt of that, on 33 pt
    /// keys, kept the letter even across the line, and 18 pt did not.
    static let rollShare: CGFloat = 0.52
    static func roll(on key: CGRect) -> CGFloat { min(key.width, largestKey.width) * rollShare }

    let targets: [Target]

    /// How far past the edge of the key it is already on a finger must travel
    /// before the grid hands the touch to a neighbour.
    ///
    /// Without this a boundary is a knife edge: a finger that lands two points
    /// inside `d` and rolls six points right as it lifts — which is what every
    /// fast keystroke does — leaves with `f`. The system keyboards do not
    /// re-target on the boundary either. Android's is the published one:
    /// `config_key_hysteresis_distance` is 8dp measured from the *edge of the
    /// current key*, and `PointerTracker.isMajorEnoughMoveToBeOnNewKey` refuses
    /// the new key until the finger clears it.
    ///
    /// Zero restores the knife edge, and is only the default so that callers
    /// building a map for a query that has no current key need not supply one.
    let hysteresis: CGFloat

    /// How likely each letter is to be the next one typed. Adds up to 1, or is
    /// empty for no opinion.
    ///
    /// This is the half of the touch model that geometry cannot supply. The
    /// system keyboard lets a finger that lands just over the line between two
    /// keys type the letter the word is asking for: after "th", the edge of
    /// "w" is an "e".
    ///
    /// Deliberately a separate stored property rather than something baked into
    /// the targets: the targets change on layout, this changes on every
    /// keystroke.
    var likelihood: [Character: Double] = [:]

    /// How far over the line a letter may be taken from, in key widths across
    /// and key heights down. The middle of a key, about three fifths of it
    /// each way, always types what it shows: a keyboard that types a letter
    /// the user can see they did not press is worse than an unforgiving one.
    static let reach: CGFloat = 0.24

    /// How far from a key's centre fingers land when they mean it, likewise.
    static let spread: CGFloat = 0.3

    /// The share of what people type that no word list expects: names, slang,
    /// other languages. It keeps an unexpected letter possible everywhere.
    static let surprise = 0.3

    /// Fingers miss by points and not by shares of a key, so a key larger than
    /// a phone's in portrait gives no more away than that one does.
    static let largestKey = CGSize(width: 40, height: 46)

    init(targets: [Target], hysteresis: CGFloat = 0, likelihood: [Character: Double] = [:]) {
        self.targets = targets
        self.hysteresis = hysteresis
        self.likelihood = likelihood
    }

    /// The key under `point`, or the letter beside it that was more likely
    /// meant.
    ///
    /// Only a letter is ever weighed against another letter. Space, Shift,
    /// Delete and the digits stay exactly where they are drawn. With `leaning`
    /// off the geometry alone decides, which is what a swipe needs: it runs
    /// over letters that are not the next one.
    func targetIndex(at point: CGPoint, characterOnly: Bool, leaning: Bool = true) -> Int? {
        guard let pressed = pressedTarget(at: point, characterOnly: characterOnly) else { return nil }
        guard leaning, !likelihood.isEmpty, pressed.character?.isLetter == true else { return pressed.index }

        var winner = pressed
        var best = score(of: pressed, at: point)
        for target in targets
        where target.index != pressed.index && target.isCharacter
            && target.character?.isLetter == true && isWithinReach(target, of: point)
        {
            let score = score(of: target, at: point)
            if score > best {
                winner = target
                best = score
            }
        }
        return winner.index
    }

    /// The nearest visible centre among the targets claiming `point`.
    ///
    /// A gutter can land exactly on the midpoint between two keys. `targets` is
    /// in layout order and the comparison is strictly closer, so such a tie
    /// goes to the earlier key — the leftmost on a row — rather than to
    /// whatever order the view hierarchy happens to be in after previews and
    /// accessibility have moved subviews around.
    private func pressedTarget(at point: CGPoint, characterOnly: Bool) -> Target? {
        var winner: Target?
        var shortestDistance = CGFloat.greatestFiniteMagnitude
        for target in targets {
            guard !characterOnly || target.isCharacter, target.hitRect.contains(point) else { continue }
            let distance = hypot(point.x - target.aim.x, point.y - target.aim.y)
            if distance < shortestDistance {
                winner = target
                shortestDistance = distance
            }
        }
        return winner
    }

    private static func measure(of target: Target) -> CGSize {
        CGSize(
            width: min(target.frame.width, largestKey.width),
            height: min(target.frame.height, largestKey.height)
        )
    }

    private func isWithinReach(_ target: Target, of point: CGPoint) -> Bool {
        let measure = Self.measure(of: target)
        return target.hitRect
            .insetBy(dx: -Self.reach * measure.width, dy: -Self.reach * measure.height)
            .contains(point)
    }

    /// How well a tap at `point` reads as `target`, in nats: how near its
    /// centre the finger landed and how likely its letter is here.
    private func score(of target: Target, at point: CGPoint) -> Double {
        let measure = Self.measure(of: target)
        let dx = Double((point.x - target.aim.x) / (Self.spread * measure.width))
        let dy = Double((point.y - target.aim.y) / (Self.spread * measure.height))
        let expected = target.character.flatMap { likelihood[$0] } ?? 0
        return log((1 - Self.surprise) * expected + Self.surprise / 26) - (dx * dx + dy * dy) / 2
    }

    /// The target a finger already on `currentIndex` should move to, or `nil`
    /// to stay where it is.
    ///
    /// Distance is measured from the current key's layout slot rather than from
    /// its effective target, because the effective targets tile the plane: they
    /// meet at the middle of the gutter, so measuring from them would give a
    /// key at the edge of the keyboard — whose target runs out to the bounds —
    /// far more protection than one in the middle of a row.
    ///
    /// A finger that has slid onto a key means that key, whatever the word asks
    /// for: likelihood settles only the gaps between them.
    func retargetIndex(from currentIndex: Int, at point: CGPoint, characterOnly: Bool) -> Int? {
        let under = targets.first { $0.frame.contains(point) && ($0.isCharacter || !characterOnly) }?.index
        guard let candidate = under ?? targetIndex(at: point, characterOnly: characterOnly),
              candidate != currentIndex
        else { return nil }
        guard let current = targets.first(where: { $0.index == currentIndex }) else {
            return candidate
        }
        guard Self.distance(from: current.frame, to: point) >= hysteresis else { return nil }
        return candidate
    }

    /// How far `point` lies outside `rect`; zero anywhere inside it.
    static func distance(from rect: CGRect, to point: CGPoint) -> CGFloat {
        hypot(
            max(rect.minX - point.x, 0, point.x - rect.maxX),
            max(rect.minY - point.y, 0, point.y - rect.maxY)
        )
    }
}
