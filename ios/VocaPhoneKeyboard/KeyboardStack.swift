import UIKit

/// The stack that holds the dictation surface above the keys.
///
/// Its only job beyond stacking is to make sure the three thin dead strips
/// around the grid are not holes. Two sources create them:
///
/// 1. The vertical gap (`KeyboardChrome.gapAboveKeys`) between the bar and
///    the key grid. A stack view's spacing belongs to no subview, so touches
///    landing there hit the stack, which handles nothing.
///
/// 2. The lateral margins (chromeInset = 6 pt on each side) between the stack
///    and the UIInputView edge. Touches outside the stack frame are routed by
///    UIKit to the input view itself, which also handles nothing. The leading
///    and trailing keys already extend their hit rects to the grid's own bounds,
///    but those rects live in grid-local space — they can only be consulted
///    after UIKit delivers the touch to the grid, which it never does for the
///    side strips.
///
/// All three strips are claimed here by forwarding to the grid with coordinates
/// clamped to the grid's bounding box, so the grid's own hit-map decides which
/// key wins rather than the touch being silently discarded.
final class KeyboardStack: UIStackView {
    /// A colour that is not `clear`, and cannot be seen.
    ///
    /// The same UIKit behaviour `KeyGridView.draw(_:)` documents: a touch on a
    /// fully transparent pixel is not recognised at all. The stack's own spacing
    /// is transparent, and a `UIStackView` does not draw, so it cannot opt out
    /// the way the grid does — a background a thousandth of a percent from clear
    /// does the same job and is invisible.
    static let touchableClear = UIColor(white: 0, alpha: 0.001)

    /// What the keyboard's own view is painted with where the system draws the
    /// panel. The 3 pt either side of the stack belong to that view, and iOS
    /// gives a touch on a clear pixel to nobody: a thumb on the screen's edge
    /// beside Q or P typed nothing (iPhone 14 Pro, iOS 27.3).
    static func backdrop(_ palette: KeyboardPalette) -> UIColor {
        palette.usesSystemKeyboardBackdrop ? touchableClear : palette.background
    }

    weak var keyGrid: UIView?
    weak var topBarContainer: UIView?
    /// The status card, which hangs over the first row of keys while it is up.
    weak var statusCard: UIView?
    var cardCoversKeys = false
    /// Where the strip's buttons are. A touch on one is never a letter.
    var stripButtons: StripButtons?

    /// Keeps the system's own tap out of a touch on the strip.
    ///
    /// iOS 27 puts a tap recognizer on the keyboard's window that claims
    /// touches in its top 14 points or so. The surface's buttons are SwiftUI
    /// gestures and lose to it, so the top third of More and the microphone
    /// did nothing (iPhone 14 Pro, iOS 27.3). Clearing `cancelsTouchesInView`
    /// or asking it to wait for one of ours changes nothing.
    ///
    /// UIKit chooses a touch's recognizers straight after this hit test, so
    /// the tap is off for that and on again a moment later: it misses this one
    /// touch and nothing else. Nothing of ours is a tap on the window, and an
    /// iOS without the recognizer has nothing to switch.
    func keepSystemTapsOut() {
        let taps = (window?.gestureRecognizers ?? []).filter { $0 is UITapGestureRecognizer && $0.isEnabled }
        guard !taps.isEmpty else { return }
        taps.forEach { $0.isEnabled = false }
        DispatchQueue.main.async { taps.forEach { $0.isEnabled = true } }
    }

    /// The emoji search's field and results, under the keys so that a key's
    /// balloon covers them, and still theirs to touch.
    weak var emojiSearch: UIView?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if let emojiSearch, let hit = emojiSearch.hitTest(emojiSearch.convert(point, from: self), with: event) {
            return hit
        }
        if let topBarContainer, point.y < topBarContainer.frame.maxY { keepSystemTapsOut() }
        // 0. A status card over the keys takes every touch on it: the keys
        //    it covers must not type through it.
        if cardCoversKeys, let card = statusCard, !card.isHidden {
            let local = card.convert(point, from: self)
            if card.bounds.contains(local) {
                return card.hitTest(local, with: event) ?? card
            }
        }
        guard let keyGrid, !keyGrid.isHidden, keyGrid.alpha > 0 else {
            return super.hitTest(point, with: event)
        }

        let gridFrame = keyGrid.frame
        let lateralSpan =
            (gridFrame.minX - KeyboardChrome.sideMargin)...(gridFrame.maxX + KeyboardChrome.sideMargin)

        /// Hands the touch to the grid at the nearest point inside it, so a
        /// near miss resolves against the hit map instead of being discarded.
        func forwardToGrid(_ zone: String) -> UIView {
            var local = keyGrid.convert(point, from: self)
            local.x = min(max(local.x, 0.5), keyGrid.bounds.width - 0.5)
            local.y = min(max(local.y, 0.5), keyGrid.bounds.height - 0.5)
            let hit = keyGrid.hitTest(local, with: event) ?? keyGrid
            TouchTrace.note(
                "hit \(zone) (\(Int(point.x)),\(Int(point.y))) -> \(type(of: hit))"
            )
            return hit
        }

        // 1. The keys themselves, and the lateral margins beside them.
        if point.y >= gridFrame.minY, lateralSpan.contains(point.x) {
            return forwardToGrid("keys")
        }

        // 2. The vertical gap the stack's spacing leaves between bar and keys.
        let topBarMaxY = topBarContainer?.frame.maxY ?? (gridFrame.minY - KeyboardChrome.gapAboveKeys)
        if point.y >= topBarMaxY, point.y < gridFrame.minY, lateralSpan.contains(point.x) {
            return forwardToGrid("gap")
        }

        // 3. The strip's lower half while the user is typing: a touch there
        //    within a quarter second of a key is an "e" aimed high, not a
        //    suggestion read and chosen, so it types the top-row key below.
        //    Not above the one-handed strip: nothing below is a key, and the
        //    chevron must not take a touch meant for a suggestion. Nor on a
        //    button, whatever was typed before it: the empty strip and the
        //    suggestions are all that gives way.
        if let bar = topBarContainer?.frame,
           stripButtons?.contains(convert(point, to: topBarContainer)) != true,
           lateralSpan.contains(point.x),
           let grid = keyGrid as? KeyGridView,
           grid.stripTouchHasKeysBelow(atX: grid.convert(point, from: self).x),
           KeyGridView.stripTouchGoesToKeys(
               y: point.y,
               bar: bar,
               isTyping: grid.isTypingNow
           )
        {
            return forwardToGrid("strip-dead-zone")
        }

        let hit = super.hitTest(point, with: event)
        TouchTrace.note(
            "hit none (\(Int(point.x)),\(Int(point.y))) -> "
                + "\(hit.map { String(describing: type(of: $0)) } ?? "nil")"
        )
        return hit
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        if super.point(inside: point, with: event) { return true }
        if let emojiSearch, emojiSearch.point(inside: emojiSearch.convert(point, from: self), with: event) { return true }
        guard let keyGrid, !keyGrid.isHidden, keyGrid.alpha > 0 else { return false }
        let claimRect = keyGrid.frame.inset(by: UIEdgeInsets(
            top: -KeyboardChrome.gapAboveKeys,
            left: -KeyboardChrome.sideMargin,
            bottom: 0,
            right: -KeyboardChrome.sideMargin
        ))
        return claimRect.contains(point)
    }

}
