import Testing
import UIKit

// One at a time: some wait for a held key with Quick accents turned off, a
// setting they share.
@Suite(.serialized)
@MainActor
struct KeyHitMapTests {
    private let map = KeyHitMap(targets: [
        KeyHitMap.Target(
            index: 0,
            frame: CGRect(x: 0, y: 0, width: 40, height: 40),
            hitRect: CGRect(x: 0, y: 0, width: 45, height: 40),
            isCharacter: true
        ),
        KeyHitMap.Target(
            index: 1,
            frame: CGRect(x: 45, y: 0, width: 40, height: 40),
            hitRect: CGRect(x: 40, y: 0, width: 45, height: 40),
            isCharacter: true
        ),
        KeyHitMap.Target(
            index: 2,
            frame: CGRect(x: 90, y: 0, width: 40, height: 40),
            hitRect: CGRect(x: 85, y: 0, width: 45, height: 40),
            isCharacter: false
        ),
    ])

    @Test func gutterBelongsToTheNearestVisibleCentre() {
        #expect(map.targetIndex(at: CGPoint(x: 41, y: 20), characterOnly: false) == 0)
        #expect(map.targetIndex(at: CGPoint(x: 44, y: 20), characterOnly: false) == 1)
    }

    @Test func exactBoundaryTieUsesStableLayoutOrder() {
        // Both targets claim 42.5 and their centres are equally distant, so the
        // earlier key in layout order wins rather than whichever subview the
        // hierarchy happened to hold last.
        #expect(map.targetIndex(at: CGPoint(x: 42.5, y: 20), characterOnly: false) == 0)
    }

    @Test func characterOnlyQueriesNeverResolveAFunctionKey() {
        #expect(map.targetIndex(at: CGPoint(x: 110, y: 20), characterOnly: false) == 2)
        #expect(map.targetIndex(at: CGPoint(x: 110, y: 20), characterOnly: true) == nil)
    }

    /// A finger that lands near the edge of a key and rolls as it lifts — which
    /// is what typing at speed looks like — used to leave with the neighbour,
    /// because the effective targets meet on a knife edge. It now has to clear
    /// the key it pressed before the grid will hand it over.
    @Test func aRollWithinTheHysteresisKeepsTheKeyItPressed() {
        let hysteretic = KeyHitMap(targets: map.targets, hysteresis: 8)
        // 41 is already inside key 1's effective target, but only 1pt outside
        // key 0's slot.
        #expect(hysteretic.retarget(from: 0, at: 41) == nil)
        #expect(hysteretic.retarget(from: 0, at: 47) == nil)
    }

    /// A deliberate slide still lands: past the hysteresis the neighbour wins,
    /// which is the slide-to-correct gesture the keyboard has always had.
    @Test func aSlideBeyondTheHysteresisTakesTheNeighbour() {
        let hysteretic = KeyHitMap(targets: map.targets, hysteresis: 8)
        #expect(hysteretic.retarget(from: 0, at: 48) == 1)
    }

    /// Hysteresis is measured from the current key alone. Coming back onto the
    /// key the finger started on is never a re-target, however far it went.
    @Test func returningToTheOriginalKeyIsNotARetarget() {
        let hysteretic = KeyHitMap(targets: map.targets, hysteresis: 8)
        #expect(hysteretic.retarget(from: 0, at: 20) == nil)
    }

    /// The distance is to the nearest edge, so it is zero everywhere inside the
    /// key and grows in whichever direction the finger actually left.
    @Test func distanceToASlotIsZeroInsideItAndGrowsOutside() {
        let slot = CGRect(x: 0, y: 0, width: 40, height: 40)
        #expect(KeyHitMap.distance(from: slot, to: CGPoint(x: 20, y: 20)) == 0)
        #expect(KeyHitMap.distance(from: slot, to: CGPoint(x: 46, y: 20)) == 6)
        #expect(KeyHitMap.distance(from: slot, to: CGPoint(x: 20, y: -5)) == 5)
    }

    /// The hysteresis has to scale with the keys: a value that protects a 34pt
    /// portrait column would be a much smaller share of a 56pt iPad one, and
    /// the same roll would still slip through there.
    @Test func layoutDerivesAHysteresisFromItsOwnColumnWidth() {
        let metrics = KeyboardMetrics.resolved(for: UITraitCollection {
            $0.verticalSizeClass = .regular
        })
        let grid = KeyGridView(metrics: metrics, palette: KeyboardPalette(isDark: false))
        grid.frame = CGRect(x: 0, y: 0, width: 393, height: metrics.gridHeight)
        grid.layoutIfNeeded()

        // Wide enough that a keystroke's roll stays on its key, and narrow
        // enough that a deliberate slide to the next letter still arrives.
        #expect(grid.hitMap.hysteresis > metrics.columnGap)
        #expect(grid.hitMap.hysteresis < 12)
    }

    /// Two thumbs overlap at speed. The system keyboard types a held letter
    /// the moment the next finger lands, so letters come out in the order the
    /// fingers arrived, whichever lifts first.
    @Test func aHeldLetterOrSpaceRollsOverWhenAnotherFingerLands() {
        #expect(KeyGridView.rollsOver(cap: .character("t"), isEngaged: true, isBusy: false))
        #expect(KeyGridView.rollsOver(cap: .space, isEngaged: true, isBusy: false))
        // A trace, an accent hold, the cursor trackpad or a slide off Shift
        // keeps its own ending.
        #expect(!KeyGridView.rollsOver(cap: .character("t"), isEngaged: true, isBusy: true))
        // Slid off the key, so it would not have typed on lift either.
        #expect(!KeyGridView.rollsOver(cap: .character("t"), isEngaged: false, isBusy: false))
        #expect(KeyGridView.rollsOver(cap: .character("1"), isEngaged: true, isBusy: false))
        #expect(KeyGridView.rollsOver(cap: .character("$"), isEngaged: true, isBusy: false))
        // An apostrophe sends the keyboard back to letters when typed; it waits
        // for its own lift, as do the keys that act on touch-down.
        #expect(!KeyGridView.rollsOver(cap: .character("'"), isEngaged: true, isBusy: false))
        #expect(!KeyGridView.rollsOver(cap: .delete, isEngaged: true, isBusy: false))
        #expect(!KeyGridView.rollsOver(cap: .shift, isEngaged: true, isBusy: false))
    }

    /// The whole point, in the geometry people actually type on: a finger that
    /// presses `d` a couple of points from its edge and skids six more must
    /// still produce `d`.
    @Test func aRollOffTheEdgeOfALetterStillTypesThatLetter() throws {
        let metrics = KeyboardMetrics.resolved(for: UITraitCollection {
            $0.verticalSizeClass = .regular
        })
        let grid = KeyGridView(metrics: metrics, palette: KeyboardPalette(isDark: false))
        grid.frame = CGRect(x: 0, y: 0, width: 393, height: metrics.gridHeight)
        grid.layoutIfNeeded()

        let d = try #require(grid.keyViews.first { $0.spec.cap == .character("d") })
        let index = try #require(grid.keyViews.firstIndex(of: d))
        let rolled = CGPoint(x: d.frame.maxX + 4, y: d.frame.midY)

        // The effective targets alone have already given the point away.
        #expect(grid.key(at: rolled, characterOnly: true)?.spec.cap == .character("f"))
        // The finger that pressed `d` keeps it.
        #expect(grid.hitMap.retargetIndex(from: index, at: rolled, characterOnly: true) == nil)
    }

    /// Two-thumb typists tap `123` with one thumb while the other is still on a
    /// letter. The switch used to release every tracked touch, so that letter
    /// was a keystroke the user typed and never saw.
    @Test func aPlaneSwitchKeepsTheFingerAlreadyDownOnALetter() throws {
        let delegate = KeyGridDelegateSpy()
        let grid = Self.makeLaidOutGrid(delegate: delegate)

        let q = try #require(grid.keyViews.first { $0.spec.cap == .character("q") })
        let planeKey = try #require(grid.keyViews.first { $0.spec.cap == .plane(.numbers) })

        let letter = StubTouch(at: q.frame.center)
        grid.touchesBegan([letter], with: nil)
        grid.touchesBegan([StubTouch(at: planeKey.frame.center)], with: nil)
        #expect(grid.plane == .numbers)

        grid.touchesEnded([letter], with: nil)
        #expect(delegate.insertedText == ["q"])
    }

    /// Pinned means frozen, not merely un-slidable: the plane it was moving
    /// across is gone, so a drag can no longer pick up whatever digit happens to
    /// have taken that spot.
    @Test func aPinnedFingerCommitsWhatItPressedAndIgnoresTheDrag() throws {
        let delegate = KeyGridDelegateSpy()
        let grid = Self.makeLaidOutGrid(delegate: delegate)

        let q = try #require(grid.keyViews.first { $0.spec.cap == .character("q") })
        let w = try #require(grid.keyViews.first { $0.spec.cap == .character("w") })
        let planeKey = try #require(grid.keyViews.first { $0.spec.cap == .plane(.numbers) })

        let letter = StubTouch(at: q.frame.center)
        grid.touchesBegan([letter], with: nil)
        grid.touchesBegan([StubTouch(at: planeKey.frame.center)], with: nil)

        letter.move(to: w.frame.center)
        grid.touchesMoved([letter], with: nil)
        grid.touchesEnded([letter], with: nil)

        #expect(delegate.insertedText == ["q"])
    }

    /// The finger that pressed `123` is pinned by its own switch like every
    /// other, but a plane key types nothing, so it must be replaced rather than
    /// left behind — otherwise its lift consumes the slide's entry and the
    /// symbol the finger slid onto never arrives.
    @Test func theFingerThatSwitchedPlanesStillSlidesOntoASymbol() throws {
        let delegate = KeyGridDelegateSpy()
        let grid = Self.makeLaidOutGrid(delegate: delegate)

        let planeKey = try #require(grid.keyViews.first { $0.spec.cap == .plane(.numbers) })
        let touch = StubTouch(at: planeKey.frame.center)
        grid.touchesBegan([touch], with: nil)

        let four = try #require(grid.keyViews.first { $0.spec.cap == .character("4") })
        touch.move(to: four.frame.center)
        grid.touchesMoved([touch], with: nil)
        grid.touchesEnded([touch], with: nil)

        #expect(delegate.insertedText == ["4"])
        // Typing a symbol this way returns to the plane the finger came from.
        #expect(grid.plane == .letters)
    }

    /// The reported bug, driven through the real touch path: a finger that
    /// presses `d` near its edge and skids as it lifts — every keystroke at
    /// speed — used to type `f`.
    @Test func aKeystrokeThatRollsOffTheEdgeStillTypesItsOwnLetter() throws {
        let delegate = KeyGridDelegateSpy()
        let grid = Self.makeLaidOutGrid(delegate: delegate)
        let d = try #require(grid.keyViews.first { $0.spec.cap == .character("d") })

        let touch = StubTouch(at: CGPoint(x: d.frame.maxX - 2, y: d.frame.midY))
        grid.touchesBegan([touch], with: nil)
        touch.move(to: CGPoint(x: d.frame.maxX + 4, y: d.frame.midY))
        grid.touchesMoved([touch], with: nil)
        grid.touchesEnded([touch], with: nil)

        #expect(delegate.insertedText == ["d"])
    }

    /// A deliberate slide to the next letter is a gesture people use to fix a
    /// target, and the hysteresis must not have eaten it.
    @Test func aDeliberateSlideToTheNextLetterStillRetargets() throws {
        let delegate = KeyGridDelegateSpy()
        let grid = Self.makeLaidOutGrid(delegate: delegate)
        let d = try #require(grid.keyViews.first { $0.spec.cap == .character("d") })
        let f = try #require(grid.keyViews.first { $0.spec.cap == .character("f") })

        let touch = StubTouch(at: d.frame.center)
        grid.touchesBegan([touch], with: nil)
        touch.move(to: f.frame.center)
        grid.touchesMoved([touch], with: nil)
        grid.touchesEnded([touch], with: nil)

        #expect(delegate.insertedText == ["f"])
    }

    /// With a second finger down the grid stops following a drag at all, because
    /// panels report two close contacts noisily and the finger that is lifting
    /// reads as a slide. Both fingers type what they pressed.
    @Test func aSecondFingerDownPinsBothToTheKeysTheyPressed() throws {
        let delegate = KeyGridDelegateSpy()
        let grid = Self.makeLaidOutGrid(delegate: delegate)
        let d = try #require(grid.keyViews.first { $0.spec.cap == .character("d") })
        let f = try #require(grid.keyViews.first { $0.spec.cap == .character("f") })
        let k = try #require(grid.keyViews.first { $0.spec.cap == .character("k") })

        let first = StubTouch(at: d.frame.center)
        let second = StubTouch(at: k.frame.center)
        grid.touchesBegan([first], with: nil)
        grid.touchesBegan([second], with: nil)

        // Far enough that a single finger would certainly have re-targeted.
        first.move(to: f.frame.center)
        grid.touchesMoved([first], with: nil)
        grid.touchesEnded([first], with: nil)
        grid.touchesEnded([second], with: nil)

        #expect(delegate.insertedText == ["d", "k"])
    }

    private static func press(_ cap: KeyCap, on grid: KeyGridView) throws -> StubTouch {
        let key = try #require(grid.keyViews.first { $0.spec.cap == cap })
        let touch = StubTouch(at: key.frame.center)
        grid.touchesBegan([touch], with: nil)
        return touch
    }

    private static func tap(_ cap: KeyCap, on grid: KeyGridView) throws {
        let touch = try press(cap, on: grid)
        grid.touchesEnded([touch], with: nil)
    }

    /// Every action of the strip and its panels, by the property that holds it.
    private static let stripActions: [(name: String, run: @MainActor (DictationSurfaceState) -> Void)] = [
        ("onEditAction", { $0.onEditAction?(.copy) }),
        ("onStart", { $0.onStart?() }),
        ("onFinish", { $0.onFinish?() }),
        ("onCancel", { $0.onCancel?() }),
        ("onLanguageChanged", { $0.onLanguageChanged?($0.language) }),
        ("onStyleChanged", { $0.onStyleChanged?($0.style) }),
        ("onGlobe", { $0.onGlobe?() }),
        ("onOpenSettings", { $0.onOpenSettings?() }),
        ("onFavouriteLanguage", { $0.onFavouriteLanguage?() }),
        ("onPanelVisibilityChanged", { $0.present(.dashboard) }),
        ("onVocaPhoneRunningChanged", { $0.onVocaPhoneRunningChanged?(true) }),
        ("onPrimary", { $0.onPrimary?() }),
        // Dictate held: push to talk starts while the finger is still down.
        ("onHoldBegan", { _ = $0.onHoldBegan?() }),
        ("onHoldEnded", { $0.onHoldEnded?() }),
        ("onSlideMenu", { $0.onSlideMenu?() }),
        ("onCandidate", { $0.onCandidate?(TypingCandidate(text: "hello", kind: .completion)) }),
        // A suggestion held.
        ("onBlock", { $0.typing.onBlock?(TypingCandidate(text: "hello", kind: .completion)) }),
        ("onPaste", { $0.onPaste?("text") }),
        ("onPasteUnavailable", { $0.onPasteUnavailable?() }),
    ]

    private func surface(over grid: KeyGridView, log: @escaping (String) -> Void) -> DictationSurfaceState {
        let state = DictationSurfaceState()
        state.settleHeldKeys = { grid.rollOverHeldKeys() }
        state.onEditAction = { _ in log("onEditAction") }
        state.onStart = { log("onStart") }
        state.onFinish = { log("onFinish") }
        state.onCancel = { log("onCancel") }
        state.onLanguageChanged = { _ in log("onLanguageChanged") }
        state.onStyleChanged = { _ in log("onStyleChanged") }
        state.onGlobe = { log("onGlobe") }
        state.onOpenSettings = { log("onOpenSettings") }
        state.onFavouriteLanguage = { log("onFavouriteLanguage") }
        state.onPanelVisibilityChanged = { _ in log("onPanelVisibilityChanged") }
        state.onVocaPhoneRunningChanged = { _ in log("onVocaPhoneRunningChanged") }
        state.onPrimary = { log("onPrimary") }
        state.onHoldBegan = {
            log("onHoldBegan")
            return true
        }
        state.onHoldEnded = { log("onHoldEnded") }
        state.onSlideMenu = { log("onSlideMenu") }
        state.onCandidate = { _ in log("onCandidate") }
        state.typing.onBlock = { _ in log("onBlock") }
        state.onPaste = { _ in log("onPaste") }
        state.onPasteUnavailable = { log("onPasteUnavailable") }
        return state
    }

    /// Whatever the strip does, a letter still held is typed first and once.
    @Test func everyStripActionTypesTheLetterStillHeldFirst() throws {
        for action in Self.stripActions {
            let delegate = KeyGridDelegateSpy()
            let grid = Self.makeLaidOutGrid(delegate: delegate)
            var typedBefore: [String: [String]] = [:]
            let state = surface(over: grid) { typedBefore[$0] = delegate.insertedText }
            let held = try Self.press(.character("h"), on: grid)
            #expect(delegate.insertedText.isEmpty)
            action.run(state)
            #expect(typedBefore[action.name] == ["h"], "\(action.name)")
            grid.endActiveInteractions()
            grid.touchesEnded([held], with: nil)
            #expect(delegate.insertedText == ["h"], "\(action.name)")
        }
    }

    /// A held key that is not a letter does not become one.
    @Test func aStripActionLeavesHeldShiftAndDeleteAlone() throws {
        for cap in [KeyCap.shift, .delete] {
            let delegate = KeyGridDelegateSpy()
            let grid = Self.makeLaidOutGrid(delegate: delegate)
            let state = surface(over: grid) { _ in }
            _ = try Self.press(cap, on: grid)
            for action in Self.stripActions { action.run(state) }
            #expect(delegate.insertedText.isEmpty, "\(cap)")
        }
    }

    /// The list above is all of them, and an action added later is gated too:
    /// a gated property is stored under an underscore, a plain one is not.
    @Test func everyStripActionIsGated() {
        let state = DictationSurfaceState()
        let stored = Mirror(reflecting: state).children.compactMap(\.label)
            + Mirror(reflecting: state.typing).children.compactMap(\.label)
        func isAction(_ name: String) -> Bool {
            name.hasPrefix("on") && name.dropFirst(2).first?.isUppercase == true
        }
        #expect(stored.filter(isAction).isEmpty)
        let gated = stored.filter { $0.hasPrefix("_") }.map { String($0.dropFirst()) }.filter(isAction)
        #expect(Set(gated) == Set(Self.stripActions.map(\.name)))
    }

    /// A finger that only lands on the strip types nothing: a letter would
    /// change the strip under it, and take Paste or a suggestion away.
    @Test func aFingerLandingOnTheStripTypesNothingYet() throws {
        let delegate = KeyGridDelegateSpy()
        let grid = Self.makeLaidOutGrid(delegate: delegate)
        let bar = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 38))
        let stack = KeyboardStack(frame: CGRect(x: 0, y: 0, width: 393, height: 44 + grid.bounds.height))
        stack.addSubview(bar)
        stack.addSubview(grid)
        grid.frame.origin.y = 44
        stack.keyGrid = grid
        stack.topBarContainer = bar
        let buttons = StripButtons()
        buttons.place(UUID(), name: "Paste", frame: CGRect(x: 0, y: 0, width: 46, height: 38))
        stack.stripButtons = buttons
        _ = try Self.press(.character("h"), on: grid)
        #expect(stack.hitTest(CGPoint(x: 20, y: 30), with: StubTouchEvent()) !== grid)
        #expect(delegate.insertedText.isEmpty)
    }

    /// Overlapping digits come out in the order the fingers landed.
    @Test func overlappingDigitsKeepTheirOrder() throws {
        let delegate = KeyGridDelegateSpy()
        let grid = Self.makeLaidOutGrid(delegate: delegate)
        grid.plane = .numbers
        let one = try Self.press(.character("1"), on: grid)
        let two = try Self.press(.character("2"), on: grid)
        grid.touchesEnded([two], with: nil)
        grid.touchesEnded([one], with: nil)
        #expect(delegate.insertedText == ["1", "2"])
    }

    @Test func aHeldShiftTypesCapitalsUntilItIsLetGo() throws {
        let delegate = KeyGridDelegateSpy()
        let grid = Self.makeLaidOutGrid(delegate: delegate)
        let shift = try Self.press(.shift, on: grid)
        try Self.tap(.character("a"), on: grid)
        try Self.tap(.character("b"), on: grid)
        #expect(grid.isTypingUnderHeldShift)
        // A thumb that shifts as it holds is not sliding to a letter.
        let q = try #require(grid.keyViews.first { $0.spec.cap == .character("q") })
        shift.move(to: q.frame.center)
        grid.touchesMoved([shift], with: nil)
        try Self.tap(.character("c"), on: grid)
        grid.touchesEnded([shift], with: nil)
        #expect(delegate.insertedText == ["A", "B", "C"])
        #expect(grid.shiftState == .off)
        #expect(delegate.heldShiftReleases == 1)
        try Self.tap(.character("d"), on: grid)
        #expect(delegate.insertedText.last == "d")
    }

    /// A letter pressed under Shift is a capital, whichever finger lifts first.
    @Test func aLetterStillDownWhenShiftLiftsIsStillACapital() throws {
        let delegate = KeyGridDelegateSpy()
        let grid = Self.makeLaidOutGrid(delegate: delegate)
        let shift = try Self.press(.shift, on: grid)
        try Self.tap(.character("a"), on: grid)
        let b = try Self.press(.character("b"), on: grid)
        grid.touchesEnded([shift], with: nil)
        // Not typed yet: it may still become an accent, or be cancelled.
        #expect(delegate.insertedText == ["A"])
        grid.touchesEnded([b], with: nil)
        #expect(grid.shiftState == .off)
        try Self.tap(.character("c"), on: grid)
        #expect(delegate.insertedText == ["A", "B", "c"])
    }

    #if DEBUG   // reads the accent row, which only debug builds expose
    @Test func lettingGoOfShiftTypesNothingByItself() async throws {
        let quick = KeyboardPreferences.quickAccentsEnabled
        defer { KeyboardPreferences.quickAccentsEnabled = quick }
        KeyboardPreferences.quickAccentsEnabled = false
        let delegate = KeyGridDelegateSpy()
        let grid = Self.makeLaidOutGrid(delegate: delegate)
        var shift = try Self.press(.shift, on: grid)
        try Self.tap(.character("a"), on: grid)
        let e = try Self.press(.character("e"), on: grid)
        grid.touchesEnded([shift], with: nil)
        for _ in 0..<200 where grid.accentRowForRendering == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(grid.accentRowForRendering?.options.first == "E")
        grid.touchesCancelled([e], with: nil)
        #expect(delegate.insertedText == ["A"])

        // A space has no case to keep, and may be about to move the cursor.
        grid.shiftState = .off
        shift = try Self.press(.shift, on: grid)
        try Self.tap(.character("b"), on: grid)
        let space = try Self.press(.space, on: grid)
        grid.touchesEnded([shift], with: nil)
        #expect(grid.shiftState == .off)
        grid.touchesCancelled([space], with: nil)
        #expect(delegate.insertedText == ["A", "B"])
        #expect(delegate.outputs.isEmpty)
    }
    #endif

    #if DEBUG   // reads the accent row, which only debug builds expose
    /// An open accent row has its capitals already, and keeps nothing on.
    @Test func anOpenAccentRowDoesNotKeepShiftOn() async throws {
        let quick = KeyboardPreferences.quickAccentsEnabled
        defer { KeyboardPreferences.quickAccentsEnabled = quick }
        KeyboardPreferences.quickAccentsEnabled = false
        let delegate = KeyGridDelegateSpy()
        let grid = Self.makeLaidOutGrid(delegate: delegate)
        let shift = try Self.press(.shift, on: grid)
        try Self.tap(.character("a"), on: grid)
        let e = try Self.press(.character("e"), on: grid)
        for _ in 0..<200 where grid.accentRowForRendering == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(grid.accentRowForRendering != nil)
        grid.touchesEnded([shift], with: nil)
        #expect(grid.shiftState == .off)
        try Self.tap(.character("b"), on: grid)
        grid.touchesEnded([e], with: nil)
        #expect(delegate.insertedText == ["A", "b", "E"])
    }
    #endif

    #if DEBUG   // reads the accent row, which only debug builds expose
    /// The row may run over the empty strip, whose button takes every other
    /// touch there.
    @Test func anAccentRowOverTheOneHandedButtonTakesItsTouches() throws {
        let grid = Self.makeLaidOutGrid(delegate: KeyGridDelegateSpy())
        grid.oneHandedSide = .left
        grid.layoutIfNeeded()
        let a = try #require(grid.keyViews.first { $0.spec.cap == .character("a") })
        let edge = grid.keyViews.map(\.frame.maxX).max() ?? 0
        grid.showAccentRowForRendering(a)
        let row = try #require(grid.accentRowForRendering).frame
        try #require(row.maxX > edge + 20)
        let covered = CGPoint(x: row.maxX - 8, y: row.midY)
        #expect(grid.hitTest(covered, with: nil) === grid)
        #expect(grid.hitTest(CGPoint(x: covered.x, y: row.maxY + 20), with: nil) is UIButton)
    }
    #endif

    @Test func aFirstLetterStillDownWhenShiftLiftsIsStillACapital() throws {
        let delegate = KeyGridDelegateSpy()
        let grid = Self.makeLaidOutGrid(delegate: delegate)
        let shift = try Self.press(.shift, on: grid)
        let a = try Self.press(.character("a"), on: grid)
        grid.touchesEnded([shift], with: nil)
        grid.touchesEnded([a], with: nil)
        #expect(delegate.insertedText == ["A"])
        #expect(grid.shiftState == .off)
    }

    /// The same for 123: the digit pressed is the digit typed.
    @Test func aDigitStillDownWhen123LiftsIsStillADigit() throws {
        let delegate = KeyGridDelegateSpy()
        let grid = Self.makeLaidOutGrid(delegate: delegate)
        let numbers = try Self.press(.plane(.numbers), on: grid)
        try Self.tap(.character("1"), on: grid)
        let two = try Self.press(.character("2"), on: grid)
        grid.touchesEnded([numbers], with: nil)
        #expect(grid.plane == .letters)
        grid.touchesEnded([two], with: nil)
        #expect(delegate.insertedText == ["1", "2"])
        #expect(grid.plane == .letters)
    }

    /// 123 tapped with the first digit already going down is still a tap: the
    /// rest of the number is typed on the same plane.
    @Test func a123LiftedBeforeItsFirstDigitWasATap() throws {
        let delegate = KeyGridDelegateSpy()
        let grid = Self.makeLaidOutGrid(delegate: delegate)
        let numbers = try Self.press(.plane(.numbers), on: grid)
        let one = try Self.press(.character("1"), on: grid)
        grid.touchesEnded([numbers], with: nil)
        grid.touchesEnded([one], with: nil)
        try Self.tap(.character("2"), on: grid)
        #expect(delegate.insertedText == ["1", "2"])
        #expect(grid.plane == .numbers)
    }

    /// At the start of a sentence the press turns the automatic capital off.
    /// The letters typed under the finger are capitals all the same.
    @Test func aHeldShiftOutranksTheAutomaticCapitalItTurnedOff() throws {
        let delegate = KeyGridDelegateSpy()
        let grid = Self.makeLaidOutGrid(delegate: delegate)
        grid.shiftState = .on
        let shift = try Self.press(.shift, on: grid)
        #expect(grid.shiftState == .off)
        try Self.tap(.character("a"), on: grid)
        try Self.tap(.character("b"), on: grid)
        grid.touchesEnded([shift], with: nil)
        #expect(delegate.insertedText == ["A", "B"])
    }

    /// A tap is not a hold: one capital, as before.
    @Test func aTappedShiftStillTypesOneCapital() throws {
        let delegate = KeyGridDelegateSpy()
        let grid = Self.makeLaidOutGrid(delegate: delegate)
        try Self.tap(.shift, on: grid)
        #expect(grid.shiftState == .on)
        try Self.tap(.character("a"), on: grid)
        try Self.tap(.character("b"), on: grid)
        #expect(delegate.insertedText == ["A", "b"])
        #expect(delegate.heldShiftReleases == 0)
    }

    @Test func aHeld123ReturnsToLettersWhenItIsLetGo() throws {
        let delegate = KeyGridDelegateSpy()
        let grid = Self.makeLaidOutGrid(delegate: delegate)
        let numbers = try Self.press(.plane(.numbers), on: grid)
        try Self.tap(.character("1"), on: grid)
        // A space returns to letters after a tapped 123, not under a held one.
        try Self.tap(.space, on: grid)
        #expect(grid.plane == .numbers)
        try Self.tap(.character("2"), on: grid)
        #expect(grid.plane == .numbers)
        grid.touchesEnded([numbers], with: nil)
        #expect(grid.plane == .letters)
        #expect(delegate.insertedText == ["1", "2"])
    }

    @Test func a123LetGoWithNothingTypedStaysOnNumbers() throws {
        let delegate = KeyGridDelegateSpy()
        let grid = Self.makeLaidOutGrid(delegate: delegate)
        try Self.tap(.plane(.numbers), on: grid)
        #expect(grid.plane == .numbers)
        try Self.tap(.character("1"), on: grid)
        #expect(grid.plane == .numbers)
    }

    /// ABC still under one thumb as the other types is only fast typing.
    @Test func aLingeringABCDoesNotGoBackToNumbers() throws {
        let delegate = KeyGridDelegateSpy()
        let grid = Self.makeLaidOutGrid(delegate: delegate)
        grid.plane = .numbers
        let letters = try Self.press(.plane(.letters), on: grid)
        try Self.tap(.character("a"), on: grid)
        grid.touchesEnded([letters], with: nil)
        #expect(grid.plane == .letters)
    }

    @Test func shiftOffersCapsLockToAScreenReader() throws {
        let delegate = KeyGridDelegateSpy()
        let grid = Self.makeLaidOutGrid(delegate: delegate)
        let shift = try #require(grid.keyViews.first { $0.spec.cap == .shift })
        #expect(shift.accessibilityCustomActions?.map(\.name) == ["Turn on caps lock"])
        grid.keyViewDidToggleCapsLock(shift)
        #expect(grid.shiftState == .locked)
        #expect(shift.accessibilityCustomActions?.map(\.name) == ["Turn off caps lock"])
        grid.keyViewDidToggleCapsLock(shift)
        #expect(grid.shiftState == .off)
        // A tap on Shift may change the case of selected text. This never does.
        #expect(delegate.shiftToggles == 0)
        #expect(delegate.capsLockToggles == 2)
    }

    #if DEBUG   // reads the accent row, which only debug builds expose
    /// A landscape phone's keys are too short for the magnified preview. The
    /// accents are not a preview, and é and ё have no other way in.
    @Test func aHeldKeyOffersItsAccentsInLandscape() async throws {
        let quick = KeyboardPreferences.quickAccentsEnabled
        defer { KeyboardPreferences.quickAccentsEnabled = quick }
        KeyboardPreferences.quickAccentsEnabled = false
        let metrics = KeyboardMetrics.resolved(for: UITraitCollection { $0.verticalSizeClass = .compact })
        #expect(!metrics.showsPreview)
        let delegate = KeyGridDelegateSpy()
        let grid = KeyGridView(
            metrics: metrics, palette: KeyboardPalette(isDark: false), feedback: KeyboardFeedbackSpy()
        )
        grid.delegate = delegate
        grid.shiftState = .off
        grid.frame = CGRect(x: 0, y: 0, width: 700, height: metrics.gridHeight)
        grid.layoutIfNeeded()

        let e = try #require(grid.keyViews.first { $0.spec.cap == .character("e") })
        // At the edge of the key, where a centred row had another letter.
        let touch = StubTouch(at: CGPoint(x: e.frame.maxX - 3, y: e.frame.midY))
        grid.touchesBegan([touch], with: nil)
        for _ in 0..<200 where grid.accentRowForRendering == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        let row = try #require(grid.accentRowForRendering)
        #expect(row.highlightedOption == "e")
        // The tremor of a held finger changes nothing.
        touch.move(to: CGPoint(x: e.frame.maxX + 2, y: e.frame.midY))
        grid.touchesMoved([touch], with: nil)
        #expect(row.highlightedOption == "e")
        touch.move(to: CGPoint(x: e.frame.midX + 42, y: e.frame.midY - 20))
        grid.touchesMoved([touch], with: nil)
        grid.touchesEnded([touch], with: nil)
        #expect(delegate.insertedText == [KeyAlternatives.options(for: "e", shift: .off)[1]])
    }
    #endif

    private static func makeLaidOutGrid(delegate: KeyGridDelegateSpy) -> KeyGridView {
        let metrics = KeyboardMetrics.resolved(for: UITraitCollection {
            $0.verticalSizeClass = .regular
        })
        let grid = KeyGridView(
            metrics: metrics,
            palette: KeyboardPalette(isDark: false),
            feedback: KeyboardFeedbackSpy()
        )
        grid.delegate = delegate
        grid.shiftState = .off
        grid.frame = CGRect(x: 0, y: 0, width: 393, height: metrics.gridHeight)
        grid.layoutIfNeeded()
        return grid
    }

    @Test func pointsOutsideEveryEffectiveTargetDoNotResolve() {
        #expect(map.targetIndex(at: CGPoint(x: -1, y: 20), characterOnly: false) == nil)
        #expect(map.targetIndex(at: CGPoint(x: 200, y: 20), characterOnly: false) == nil)
    }

    /// `touchesBegan` walks an unordered set, so a second finger can land in the
    /// same event that switched planes. If the switch left the map empty until
    /// the next layout pass, that keystroke would resolve to nothing and be
    /// silently dropped — which is what two-thumb typing looks like.
    @Test func changingPlanesResolvesTheNewLayoutImmediately() throws {
        let metrics = KeyboardMetrics.resolved(for: UITraitCollection {
            $0.verticalSizeClass = .regular
        })
        let grid = KeyGridView(metrics: metrics, palette: KeyboardPalette(isDark: false))
        grid.frame = CGRect(x: 0, y: 0, width: 393, height: metrics.gridHeight)
        grid.layoutIfNeeded()

        let oldKey = try #require(grid.keyViews.first { $0.spec.cap == .character("q") })
        let oldPoint = oldKey.frame.center
        #expect(grid.key(at: oldPoint, characterOnly: false)?.spec.cap == .character("q"))

        grid.plane = .numbers
        #expect(grid.key(at: oldPoint, characterOnly: false)?.spec.cap == .character("1"))
    }

    /// A held Delete is a stream of deletions. Sounding only the first press
    /// makes a long hold read as a keyboard that has stopped responding.
    @Test func everyDeleteRepeatReportsItsOwnFeedback() {
        let feedback = KeyboardFeedbackSpy()
        let delegate = KeyGridDelegateSpy()
        let grid = Self.makeGrid(feedback: feedback, delegate: delegate)

        grid.scheduleNextDelete()
        grid.scheduleNextDelete()

        #expect(feedback.events == [.deleteRepeated, .deleteRepeated])
        #expect(delegate.outputs == ["deleteBackward", "deleteBackward"])
        grid.endActiveInteractions()
    }

    /// Shift and Delete render inset to leave the native moat around them. The
    /// moat is cosmetic: every point out to the slot boundary still belongs to
    /// the modifier, which is what `visibleFrame` promises and what a thumb
    /// aiming at the edge of Shift depends on.
    @Test func theMoatAroundShiftIsCosmeticAndKeepsItsTouchTarget() throws {
        let metrics = KeyboardMetrics.resolved(for: UITraitCollection {
            $0.verticalSizeClass = .regular
        })
        let grid = KeyGridView(metrics: metrics, palette: KeyboardPalette(isDark: false))
        grid.frame = CGRect(x: 0, y: 0, width: 393, height: metrics.gridHeight)
        grid.layoutIfNeeded()

        let shift = try #require(grid.keyViews.first { $0.spec.cap == .shift })
        // Without an inset there is no moat and nothing to protect.
        #expect(shift.frame.width < shift.hitRect.width - metrics.columnGap)

        let y = shift.frame.midY
        var x = shift.frame.maxX + 0.5
        while x < shift.hitRect.maxX {
            #expect(grid.key(at: CGPoint(x: x, y: y), characterOnly: false)?.spec.cap == .shift)
            x += 0.5
        }
    }

    /// Where two effective targets genuinely overlap, the winner is decided by
    /// the layout slot rather than the shrunken visual frame — otherwise a key
    /// that renders inset would be aimed at as though it were smaller than the
    /// area it actually claims.
    @Test func overlappingTargetsResolveByTheLayoutSlot() {
        let inset = KeyHitMap(targets: [
            // A modifier whose slot spans 0...60 but which renders 0...40.
            KeyHitMap.Target(
                index: 0,
                frame: CGRect(x: 0, y: 0, width: 60, height: 40),
                hitRect: CGRect(x: 0, y: 0, width: 70, height: 40),
                isCharacter: false
            ),
            KeyHitMap.Target(
                index: 1,
                frame: CGRect(x: 66, y: 0, width: 34, height: 40),
                hitRect: CGRect(x: 50, y: 0, width: 50, height: 40),
                isCharacter: true
            ),
        ])
        // 54 lies inside both hit rects. Measured from the slot centres, 30 and
        // 83, the modifier is nearer; measured from a 0...40 visual centre of
        // 20 it would lose the point to its neighbour.
        #expect(inset.targetIndex(at: CGPoint(x: 54, y: 20), characterOnly: false) == 0)
    }

    /// Sliding off Shift onto a letter types one capital and returns to
    /// lowercase — the reflex gesture the system keyboard has always had.
    @Test func slidingOffShiftTypesOneCapitalThenReleasesShift() throws {
        let feedback = KeyboardFeedbackSpy()
        let delegate = KeyGridDelegateSpy()
        let grid = Self.makeGrid(feedback: feedback, delegate: delegate)
        grid.shiftState = .on

        let landed = try #require(grid.keyViews.first { $0.spec.cap == KeyCap.character("q") })
        #expect(grid.completeKeyInteraction(landed, shouldCommit: true))

        #expect(delegate.insertedText == ["Q"])
        #expect(grid.shiftState == .off)
    }

    /// A locked Shift is a deliberate state, so a slide off it does not undo it.
    @Test func slidingOffALockedShiftKeepsCapsLock() throws {
        // Held by name. The grid's `delegate` is weak, so a spy created inside the
        // call is deallocated on the same line and every assertion about what it
        // received is an assertion about nil.
        let delegate = KeyGridDelegateSpy()
        let grid = Self.makeGrid(feedback: KeyboardFeedbackSpy(), delegate: delegate)
        grid.shiftState = .locked

        let landed = try #require(grid.keyViews.first { $0.spec.cap == KeyCap.character("q") })
        #expect(grid.completeKeyInteraction(landed, shouldCommit: true))
        #expect(grid.shiftState == .locked)
    }

    /// Two fingers lifting together — a space, then a digit in the same event —
    /// still leave the numbers plane. The digit must not cancel the space.
    @Test func aSpaceLiftingWithADigitStillReturnsToLetters() throws {
        let delegate = KeyGridDelegateSpy()
        let grid = Self.makeGrid(feedback: KeyboardFeedbackSpy(), delegate: delegate)
        grid.plane = .numbers

        let five = try #require(grid.keyViews.first { $0.spec.cap == KeyCap.character("5") })
        let space = try #require(grid.keyViews.first { $0.spec.cap == KeyCap.space })
        #expect(grid.completeKeyInteraction(five, shouldCommit: true))
        grid.endBatch()
        #expect(grid.plane == .numbers)

        #expect(grid.completeKeyInteraction(space, shouldCommit: true))
        let six = try #require(grid.keyViews.first { $0.spec.cap == KeyCap.character("6") })
        #expect(grid.completeKeyInteraction(six, shouldCommit: true))
        grid.endBatch()
        #expect(grid.plane == .letters)
    }

    /// A space typed by rollover has no lift of its own to settle its return to
    /// letters. A plane key pressed by the finger that rolled it over must win:
    /// the next lift used to send the user back to letters from symbols.
    @Test func aPlaneKeyPressedAfterARolledOverSpaceKeepsItsPlane() throws {
        let grid = Self.makeGrid(feedback: KeyboardFeedbackSpy(), delegate: KeyGridDelegateSpy())
        grid.plane = .numbers
        let five = try #require(grid.keyViews.first { $0.spec.cap == KeyCap.character("5") })
        #expect(grid.completeKeyInteraction(five, shouldCommit: true))
        grid.endBatch()
        let space = try #require(grid.keyViews.first { $0.spec.cap == KeyCap.space })
        #expect(grid.completeKeyInteraction(space, shouldCommit: true))

        let symbols = try #require(grid.keyViews.first { $0.spec.cap == KeyCap.plane(.symbols) })
        grid.performTouchDownAction(for: symbols, event: nil)
        grid.endBatch()
        #expect(grid.plane == .symbols)
    }

    /// A slide off the symbols key that types a digit, lifting with a space:
    /// the space's return to letters wins over the slide's restore.
    @Test func aSpaceOutranksASlidesRestore() throws {
        let grid = Self.makeGrid(feedback: KeyboardFeedbackSpy(), delegate: KeyGridDelegateSpy())
        grid.plane = .numbers
        let five = try #require(grid.keyViews.first { $0.spec.cap == KeyCap.character("5") })
        #expect(grid.completeKeyInteraction(five, shouldCommit: true))
        grid.endBatch()
        let space = try #require(grid.keyViews.first { $0.spec.cap == KeyCap.space })
        #expect(grid.completeKeyInteraction(space, shouldCommit: true))
        grid.endBatch(restoring: .symbols)
        #expect(grid.plane == .letters)
    }

    private static func makeGrid(
        feedback: KeyboardFeedbackSpy,
        delegate: KeyGridDelegateSpy
    ) -> KeyGridView {
        let metrics = KeyboardMetrics.resolved(for: UITraitCollection {
            $0.verticalSizeClass = .regular
        })
        let grid = KeyGridView(
            metrics: metrics,
            palette: KeyboardPalette(isDark: false),
            feedback: feedback
        )
        grid.delegate = delegate
        return grid
    }

    @Test func cancelledAndSlideCorrectedKeysReportOnlyTheFinalCommit() throws {
        let feedback = KeyboardFeedbackSpy()
        let delegate = KeyGridDelegateSpy()
        let metrics = KeyboardMetrics.resolved(for: UITraitCollection {
            $0.verticalSizeClass = .regular
        })
        let grid = KeyGridView(
            metrics: metrics,
            palette: KeyboardPalette(isDark: false),
            feedback: feedback
        )
        grid.delegate = delegate
        grid.shiftState = .off

        let initial = try #require(grid.keyViews.first { $0.spec.cap == .character("q") })
        let corrected = try #require(grid.keyViews.first { $0.spec.cap == .character("w") })
        grid.completeKeyInteraction(initial, shouldCommit: false)
        #expect(feedback.events.isEmpty)
        #expect(delegate.insertedText.isEmpty)

        grid.completeKeyInteraction(corrected, shouldCommit: true)
        #expect(feedback.events == [.textCommitted])
        #expect(delegate.insertedText == ["w"])
    }
}

private final class KeyboardFeedbackSpy: KeyboardFeedbackProviding {
    enum Event: Equatable {
        case keyPressed
        case textCommitted
        case keyActionCommitted
        case deleteRepeated
        case selectionChanged
    }

    private(set) var events: [Event] = []

    func keyPressed() { events.append(.keyPressed) }
    func textCommitted() { events.append(.textCommitted) }
    func keyActionCommitted() { events.append(.keyActionCommitted) }
    func deleteRepeated() { events.append(.deleteRepeated) }
    func selectionChanged() { events.append(.selectionChanged) }
    func action() {}
    func swipeBegan() {}
    func swipeCommitted() {}
}

private final class KeyGridDelegateSpy: KeyGridViewDelegate {
    private(set) var insertedText: [String] = []
    private(set) var outputs: [String] = []
    var onOutput: (() -> Void)?

    func keyGrid(_ grid: KeyGridView, didProduce output: KeyboardOutput) {
        if case let .text(text) = output { insertedText.append(text) }
        onOutput?()
        switch output {
        case .deleteBackward: outputs.append("deleteBackward")
        default: break
        }
    }

    func keyGridDidChangeShift(_ grid: KeyGridView) {}
    private(set) var shiftToggles = 0
    func keyGridDidToggleShift(_ grid: KeyGridView) { shiftToggles += 1 }
    private(set) var capsLockToggles = 0
    func keyGridDidToggleCapsLock(_ grid: KeyGridView) { capsLockToggles += 1 }
    private(set) var heldShiftReleases = 0
    func keyGridDidReleaseHeldShift(_ grid: KeyGridView) { heldShiftReleases += 1 }
    func keyGridShouldContinueDeleting(_ grid: KeyGridView) -> Bool { true }
}

private extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}

/// A `UITouch` that reports a location. UIKit only ever hands out real ones, and
/// the grid reads nothing from a touch but its identity, its timestamp and where
/// it is — so the touch paths can be driven end to end without a device.
private final class StubTouchEvent: UIEvent {
    override var type: UIEvent.EventType { .touches }
}

private final class StubTouch: UITouch {
    private var point: CGPoint

    init(at point: CGPoint) {
        self.point = point
        super.init()
    }

    func move(to point: CGPoint) { self.point = point }

    override func location(in view: UIView?) -> CGPoint { point }
}

private extension KeyHitMap {
    /// The three-target fixture is one row 40pt tall, so every case in it varies
    /// only in x. Naming that keeps the assertions to the number under test.
    func retarget(from currentIndex: Int, at x: CGFloat) -> Int? {
        retargetIndex(from: currentIndex, at: CGPoint(x: x, y: 20), characterOnly: false)
    }
}

/// The language half of the touch model: near the line between two letters,
/// the one the word is asking for is typed.
struct KeyHitMapLikelihoodTests {
    /// Two 40pt keys side by side with a 10pt gutter between them, tiled the
    /// way the grid tiles them: each claims to the middle of the gap, x = 45.
    private static func pair(
        _ left: Character = "a", _ right: Character = "b", likelihood: [Character: Double] = [:]
    ) -> KeyHitMap {
        KeyHitMap(
            targets: [
                KeyHitMap.Target(
                    index: 0,
                    frame: CGRect(x: 0, y: 0, width: 40, height: 40),
                    hitRect: CGRect(x: -5, y: -5, width: 50, height: 50),
                    isCharacter: true,
                    character: left
                ),
                KeyHitMap.Target(
                    index: 1,
                    frame: CGRect(x: 50, y: 0, width: 40, height: 40),
                    hitRect: CGRect(x: 45, y: -5, width: 50, height: 50),
                    isCharacter: true,
                    character: right
                ),
            ],
            hysteresis: 8,
            likelihood: likelihood
        )
    }

    private static func index(_ map: KeyHitMap, _ x: CGFloat) -> Int? {
        map.targetIndex(at: CGPoint(x: x, y: 20), characterOnly: true)
    }

    @Test func withoutAnOpinionTheGeometryDecides() {
        #expect(Self.index(Self.pair(), 44) == 0)
        #expect(Self.index(Self.pair(), 46) == 1)
    }

    /// Sliding is how a wrong key is put right, so the key under the finger wins
    /// however sure the word is. In the gap the word still has a say.
    @Test func aSlideOntoAKeyIsThatKey() {
        let map = Self.pair(likelihood: ["a": 1])
        #expect(map.retargetIndex(from: 0, at: CGPoint(x: 50, y: 20), characterOnly: true) == 1)
        #expect(map.retargetIndex(from: 0, at: CGPoint(x: 49, y: 20), characterOnly: true) == nil)
    }

    @Test func aTapJustOverTheLineIsTheExpectedLetter() {
        let map = Self.pair(likelihood: ["b": 0.9, "a": 0.02])
        #expect(Self.index(map, 44) == 1)
        #expect(Self.index(map, 38) == 1)
    }

    /// Whatever is expected, the middle of a key types what it shows.
    @Test func theMiddleOfAKeyIsNeverGivenAway() {
        let map = Self.pair(likelihood: ["b": 1])
        for x in stride(from: CGFloat(4), through: 35, by: 1) { #expect(Self.index(map, x) == 0) }
    }

    /// Two letters that are both likely are told apart by the finger.
    @Test func equallyLikelyLettersKeepTheLineBetweenThem() {
        let map = Self.pair(likelihood: ["a": 0.5, "b": 0.5])
        #expect(Self.index(map, 44) == 0)
        #expect(Self.index(map, 46) == 1)
    }

    @Test func aSwipeAsksOnlyTheGeometry() {
        let map = Self.pair(likelihood: ["b": 1])
        #expect(map.targetIndex(at: CGPoint(x: 44, y: 20), characterOnly: true, leaning: false) == 0)
    }

    @Test func aDigitOrPunctuationIsNeitherTakenNorTaking() {
        #expect(Self.index(Self.pair(".", "b", likelihood: ["b": 1]), 44) == 0)
        #expect(Self.index(Self.pair("a", ".", likelihood: [".": 1]), 44) == 0)
    }
}

/// The same on the real keyboard, touches and all.
@MainActor
@Suite(.serialized)
struct TouchLeaningGridTests {
    private func makeGrid(_ delegate: KeyGridDelegateSpy) -> KeyGridView {
        let metrics = KeyboardMetrics.resolved(for: UITraitCollection { $0.verticalSizeClass = .regular })
        let grid = KeyGridView(metrics: metrics, palette: KeyboardPalette(isDark: false))
        grid.delegate = delegate
        grid.frame = CGRect(x: 0, y: 0, width: 393, height: metrics.gridHeight)
        grid.layoutIfNeeded()
        grid.shiftState = .off
        return grid
    }

    /// A point `past` points over the line from `from` into the key on its right.
    private func over(_ grid: KeyGridView, from: Character, by past: CGFloat) throws -> CGPoint {
        let key = try #require(grid.keyViews.first { $0.spec.cap == .character(String(from)) })
        return CGPoint(x: key.hitRect.maxX + past, y: key.frame.midY)
    }

    private func tap(_ grid: KeyGridView, _ spy: KeyGridDelegateSpy, from start: CGPoint, to end: CGPoint? = nil) -> String {
        let count = spy.insertedText.count, touch = StubTouch(at: start)
        grid.touchesBegan([touch], with: nil)
        if let end {
            touch.move(to: end)
            grid.touchesMoved([touch], with: StubTouchEvent())
        }
        grid.touchesEnded([touch], with: nil)
        return spy.insertedText.dropFirst(count).joined()
    }

    /// Fingers land low. Apple's line between two rows is 4.5 pt under the
    /// middle of the gutter, and still above the keys below it.
    @Test func aLowTapIsTheKeyAboveUntilTheNextKeyBegins() throws {
        let spy = KeyGridDelegateSpy()
        let grid = makeGrid(spy)
        for (upper, lower) in [("t", "g"), ("g", "v")] {
            let above = try #require(grid.keyViews.first { $0.spec.cap == .character(upper) })
            let below = try #require(grid.keyViews.first { $0.spec.cap == .character(lower) })
            let x = max(above.frame.minX, below.frame.minX) + 6
            #expect(tap(grid, spy, from: CGPoint(x: x, y: above.frame.maxY + 9.5)) == upper)
            #expect(tap(grid, spy, from: CGPoint(x: x, y: below.frame.minY + 0.5)) == lower)
        }
        let v = try #require(grid.keyViews.first { $0.spec.cap == .character("v") })
        #expect(tap(grid, spy, from: CGPoint(x: v.frame.midX, y: v.frame.maxY + 9.5)) == "v")
    }

    /// 16 pt of roll kept the letter on Apple's keyboard, wherever on the key
    /// the finger landed; 18 pt over the line did not.
    @Test func aRollFromNearTheEdgeKeepsItsLetter() throws {
        let spy = KeyGridDelegateSpy()
        let grid = makeGrid(spy)
        let g = try #require(grid.keyViews.first { $0.spec.cap == .character("g") }).frame.center
        let start = CGPoint(x: g.x + 12, y: g.y)
        #expect(tap(grid, spy, from: start, to: CGPoint(x: start.x + 16, y: g.y)) == "g")
        #expect(tap(grid, spy, from: start, to: CGPoint(x: start.x + 18, y: g.y)) == "h")
        let low = CGPoint(x: g.x, y: g.y + 12)
        #expect(tap(grid, spy, from: low, to: CGPoint(x: g.x, y: low.y + 16)) == "g")
    }

    @Test func aTapOverTheLineTypesAndShowsTheExpectedLetter() throws {
        let spy = KeyGridDelegateSpy()
        let grid = makeGrid(spy)
        grid.nextCharacterLikelihood = ["i": 0.95]
        let touch = StubTouch(at: try over(grid, from: "i", by: 4))
        grid.touchesBegan([touch], with: nil)
        #expect(grid.keyViews.first { $0.isHighlighted }?.spec.cap == .character("i"))
        // The finger rolls a little as it lifts, and it is still an "i".
        touch.move(to: try over(grid, from: "i", by: 9))
        grid.touchesMoved([touch], with: StubTouchEvent())
        grid.touchesEnded([touch], with: nil)
        #expect(spy.insertedText == ["i"])
    }

    /// The finger that lands while another is down is read after the letter
    /// that other finger types, not before it.
    @Test func anOverlappingTapIsReadAfterTheHeldLetter() throws {
        let spy = KeyGridDelegateSpy()
        let grid = makeGrid(spy)
        // Before "h" is typed an "o" is expected, and after it an "i".
        grid.nextCharacterLikelihood = ["o": 0.95]
        spy.onOutput = { grid.nextCharacterLikelihood = ["i": 0.95] }
        let h = try #require(grid.keyViews.first { $0.spec.cap == .character("h") })
        let first = StubTouch(at: CGPoint(x: h.frame.midX, y: h.frame.midY))
        let second = StubTouch(at: try over(grid, from: "i", by: 4))
        grid.touchesBegan([first], with: nil)
        grid.touchesBegan([second], with: nil)
        grid.touchesEnded([first], with: nil)
        grid.touchesEnded([second], with: nil)
        #expect(spy.insertedText == ["h", "i"])
    }
}

/// Types the held-out sentences with fingers that miss a little, on the real
/// layout with the real word list, and counts the wrong letters.
@MainActor
struct TouchLeaningTests {
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func gaussian() -> Double {
            sqrt(-2 * log(Double.random(in: 1e-9..<1, using: &self))) * cos(2 * .pi * Double.random(in: 0..<1, using: &self))
        }
    }

    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private static func load() throws -> TypingWordList {
        func data(_ name: String) throws -> Data {
            try Data(contentsOf: root.appendingPathComponent("assets/keyboard/\(name).txt"))
        }
        return TypingWordList.parse(
            words: try data("en"), bigrams: try data("en-bigrams"), trigrams: try data("en-trigrams")
        )
    }

    private func wrongLetters(_ sentences: [[String]], list: TypingWordList) -> (plain: Double, leaning: Double) {
        let metrics = KeyboardMetrics.resolved(for: UITraitCollection { $0.verticalSizeClass = .regular })
        let grid = KeyGridView(metrics: metrics, palette: KeyboardPalette(isDark: false))
        grid.frame = CGRect(x: 0, y: 0, width: 393, height: metrics.gridHeight)
        grid.layoutIfNeeded()
        var map = grid.hitMap
        var centres: [Character: KeyHitMap.Target] = [:]
        for target in map.targets { if let letter = target.character, letter.isLetter { centres[letter] = target } }
        var dice = Dice(state: 7)
        var taps = 0, plain = 0, leaning = 0
        for words in sentences {
            for (position, word) in words.enumerated() {
                let before = words[..<position].joined(separator: " ")
                let followers = list.followers(of: PrecedingWord.context(in: before), limit: 12)
                for (offset, letter) in word.enumerated() {
                    guard let meant = centres[letter] else { continue }
                    map.likelihood = list.nextLetterOdds(after: String(word.prefix(offset)), followers: followers)
                    let point = CGPoint(
                        x: meant.frame.midX + 9.5 * dice.gaussian(), y: meant.frame.midY + 10.5 * dice.gaussian()
                    )
                    taps += 1
                    if map.targetIndex(at: point, characterOnly: true, leaning: false) != meant.index { plain += 1 }
                    if map.targetIndex(at: point, characterOnly: true) != meant.index { leaning += 1 }
                }
            }
        }
        return (Double(plain) / Double(taps), Double(leaning) / Double(taps))
    }

    @Test func everydaySentencesHaveFarFewerWrongLetters() throws {
        let text = try String(
            contentsOf: Self.root.appendingPathComponent("tools/suggestions/sentences_heldout.tsv"), encoding: .utf8
        )
        let sentences = text.split(separator: "\n").filter { !$0.hasPrefix("#") }.map {
            ($0.split(separator: "\t").last ?? "").lowercased().split(separator: " ")
                .map { $0.filter { $0.isLetter || $0 == "'" } }
        }
        let wrong = wrongLetters(sentences, list: try Self.load())
        print("TOUCH LEANING sentences: plain \(wrong.plain) leaning \(wrong.leaning)")
        #expect(wrong.leaning < wrong.plain * 0.45)
    }

    /// Names and slang the list does not have must not pay much for it.
    @Test func wordsTheListDoesNotHaveAreLeftNearlyAlone() throws {
        let words = "vocaphone greptile accha theek kya haal bhai kubectl nginx xcode zomato swiggy blinkit brrr mhm hjkl"
            .split(separator: " ").map(String.init)
        let wrong = wrongLetters(Array(repeating: words, count: 40), list: try Self.load())
        print("TOUCH LEANING unknown words: plain \(wrong.plain) leaning \(wrong.leaning)")
        #expect(wrong.leaning < wrong.plain * 1.35)
    }
}
