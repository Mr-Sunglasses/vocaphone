import Testing
import UIKit

/// Geometry that has to hold at every width the app ships on, and at every
/// height the user can choose. Visual review cannot be asked to spot a spacebar
/// five points off centre on one of twelve combinations.
@MainActor
struct KeyboardGeometryTests {
    /// Small iPhone, iPhone SE class, 14/15 Pro class, and Max class.
    private static let widths: [CGFloat] = [320, 375, 393, 430]

    private static let portrait = UITraitCollection { $0.verticalSizeClass = .regular }
    private static let landscape = UITraitCollection { $0.verticalSizeClass = .compact }
    private static let regular = UITraitCollection {
        $0.verticalSizeClass = .regular
        $0.horizontalSizeClass = .regular
    }

    private static func makeGrid(
        width: CGFloat,
        traits: UITraitCollection = portrait,
        preference: KeyboardHeightPreference = .standard,
        plane: KeyPlane = .letters,
        includesGlobe: Bool = true
    ) -> KeyGridView {
        let metrics = KeyboardMetrics.resolved(for: traits, preference: preference)
        let grid = KeyGridView(metrics: metrics, palette: KeyboardPalette(isDark: false))
        grid.showsGlobeKey = includesGlobe
        grid.plane = plane
        grid.frame = CGRect(x: 0, y: 0, width: width, height: metrics.gridHeight)
        grid.layoutIfNeeded()
        return grid
    }

    private static func rows(in grid: KeyGridView) -> [[KeyView]] {
        Dictionary(grouping: grid.keyViews) { ($0.frame.minY * 10).rounded() }
            .sorted { $0.key < $1.key }
            .map { $0.value.sorted { $0.frame.minX < $1.frame.minX } }
    }

    // MARK: - Height preference

    @Test func theThreeHeightsAreOrderedAndDistinct() {
        let heights = KeyboardHeightPreference.allCases.map {
            KeyboardMetrics.resolved(for: Self.portrait, preference: $0)
        }
        #expect(heights[0].keyHeight < heights[1].keyHeight)
        #expect(heights[1].keyHeight < heights[2].keyHeight)
        // Compact must not go so small that the preview is dropped: a preview is
        // how the user sees what they typed under their own fingertip.
        let allShowPreviews = heights.allSatisfy(\.showsPreview)
        #expect(allShowPreviews)
    }

    /// The default uses the same vertical rhythm measured from Apple's iOS 26
    /// keyboard, including the full-height bottom row.
    @Test func standardUsesTheNativeVerticalRhythm() {
        let standard = KeyboardMetrics.resolved(for: Self.portrait, preference: .standard)
        #expect(standard.keyHeight == 43)
        #expect(standard.rowGap == 11)
        #expect(standard.gridHeight == 205)
    }

    /// Reference measurements come from the Apple keyboard on the same 402pt
    /// iPhone 17 simulator. The extension's grid gets 396pt after its 3pt
    /// chrome inset on each side, so screen coordinates below add that inset
    /// back. This assumed a 6pt inset after the inset had become 3, and so
    /// passed while every key sat 3pt further out than Apple's.
    @Test func defaultPortraitMatchesTheIPhone17SystemKeyboard() {
        let chromeInset: CGFloat = 3
        let grid = Self.makeGrid(width: 396, includesGlobe: false)
        let rows = Self.rows(in: grid)
        let q = rows[0][0]
        let a = rows[1][0]
        let shift = rows[2][0]
        let delete = rows[2].last!
        let plane = rows[3][0]
        let space = rows[3][1]
        let newline = rows[3][2]

        // Apple: Q x 6.67, width 33.33 to 33.67, 6 between keys; A x 26.33;
        // Shift/Delete width 45.33.
        #expect(abs(q.frame.minX + chromeInset - 6.67) < 0.2)
        #expect(abs(q.frame.width - 33.47) < 0.2)
        #expect(abs(rows[0][1].frame.minX - q.frame.maxX - 6) < 0.2)
        #expect(abs(a.frame.minX + chromeInset - 26.33) < 0.75)
        #expect(abs(shift.frame.width - 45.33) < 0.75)
        #expect(abs(delete.frame.width - 45.33) < 0.75)

        // Apple: four 43pt rows separated by 11pt gaps.
        #expect(rows.map { $0[0].frame.minY } == [0, 54, 108, 162])
        #expect(rows.map { $0[0].frame.height } == [43, 43, 43, 43])

        // With the globe in iOS's lower system row, Apple uses 2.5 / 5 / 2.5
        // columns here instead of shrinking both modifiers around a huge Space.
        #expect(abs(plane.frame.width - 92.67) < 0.75)
        #expect(abs(space.frame.width - 191.33) < 0.75)
        #expect(abs(newline.frame.width - 92.67) < 0.75)
    }

    /// Whatever the preference, the whole keyboard has to fit a phone. The
    /// tallest combination is the one worth pinning.
    @Test func theTallestKeyboardStillFitsAPhoneScreen() {
        let grid = KeyboardMetrics.resolved(for: Self.portrait, preference: .tall)
        let bar = DictationBarMetrics.resolved(for: Self.portrait, preference: .tall)
        // 667pt is the shortest screen the deployment target reaches.
        #expect(grid.gridHeight + bar.expandedHeight < 667 * 0.62)
    }

    /// Landscape and regular-width canvases keep their own metrics: one has no
    /// height to give away, the other was never sized from the phone preference.
    @Test func landscapeAndRegularWidthIgnoreThePreference() {
        for preference in KeyboardHeightPreference.allCases {
            #expect(
                KeyboardMetrics.resolved(for: Self.landscape, preference: preference)
                    == KeyboardMetrics.resolved(for: Self.landscape, preference: .standard)
            )
            #expect(
                KeyboardMetrics.resolved(for: Self.regular, preference: preference)
                    == KeyboardMetrics.resolved(for: Self.regular, preference: .standard)
            )
        }
        #expect(
            DictationBarMetrics.resolved(for: Self.landscape, preference: .tall)
                == DictationBarMetrics.resolved(for: Self.landscape, preference: .compact)
        )
    }

    /// The bar moves with the keys, but by less: its content is text and
    /// controls whose legibility does not follow thumb ergonomics.
    @Test func theBarScalesModestlyWithTheChosenHeight() {
        let compact = DictationBarMetrics.resolved(for: Self.portrait, preference: .compact)
        let standard = DictationBarMetrics.resolved(for: Self.portrait, preference: .standard)
        let tall = DictationBarMetrics.resolved(for: Self.portrait, preference: .tall)

        #expect(compact.collapsedHeight < standard.collapsedHeight)
        #expect(standard.collapsedHeight < tall.collapsedHeight)
        #expect(tall.collapsedHeight - compact.collapsedHeight < 12)
        // The continuous radius stays in the 20–24pt band the design standard
        // reserves for the recording surface, whatever the scale factor did.
        for metrics in [compact, standard, tall] {
            #expect(metrics.cornerRadius >= 20)
            #expect(metrics.cornerRadius <= 24)
        }
    }

    /// The whole point of putting the strip *inside* the bar rather than above
    /// it: the keyboard gains a suggestion row and gets **shorter**.
    ///
    /// A third region would have taken the keyboard to roughly 337 pt, against
    /// about 291 pt for a system keyboard that already has a strip — more of the
    /// host app covered, to add a feature meant to make it feel more native.
    @Test func addingTheStripMadeTheKeyboardShorter() {
        // The heights this keyboard shipped with, before the strip existed.
        let previousIdleBar: CGFloat = 72
        let previousChrome = 2 * 6 + 7.0

        for preference in KeyboardHeightPreference.allCases {
            let grid = KeyboardMetrics.resolved(for: Self.portrait, preference: preference)
            let bar = DictationBarMetrics.resolved(for: Self.portrait, preference: preference)
            let idleTotal = KeyboardChrome.phoneHeight(
                gridHeight: grid.gridHeight,
                stripHeight: bar.stripHeight,
                bottomInset: 3
            )
            let previousTotal = previousChrome + previousIdleBar + grid.gridHeight
            #expect(
                idleTotal < previousTotal,
                "\(preference) idle keyboard is \(idleTotal)pt, was \(previousTotal)pt"
            )
        }
    }

    /// The room above the keys is budgeted against Apple's keyboard, which is
    /// 51 pt from the top of its panel to the first row (iPhone 17, iOS 26.5:
    /// a 335 pt frame with 75 pt of globe band under the keys).
    ///
    /// On iOS 26 the system adds about 17 pt above a third-party keyboard in
    /// portrait, but not always: an app whose composer is attached to the
    /// keyboard (an input accessory view, as chat apps use) gets none, and
    /// the keyboard cannot tell which it has. So the strip and its gap are
    /// 44 pt, between the two: 9 pt over Apple's keyboard with the band and
    /// 8 pt under it without. At 35 pt the keyboard matched Apple's with the
    /// band and was cut short, its controls against the composer, without.
    /// Before iOS 26 there is no band and the numbers are Apple's own, 44 pt
    /// of bar over an 8 pt gap.
    @Test func theRoomAboveTheKeysIsBudgetedAgainstTheSystemKeyboard() {
        let grid = KeyboardMetrics.resolved(for: Self.portrait, preference: .standard)
        let bar = DictationBarMetrics.resolved(for: Self.portrait, preference: .standard)
        let aboveKeys = KeyboardChrome.topInset + bar.stripHeight + KeyboardChrome.gapAboveKeys
        let total = KeyboardChrome.phoneHeight(
            gridHeight: grid.gridHeight,
            stripHeight: bar.stripHeight,
            bottomInset: KeyboardChrome.bottomInset(for: Self.portrait, apple: .ios26)
        )
        #expect(grid.gridHeight == 205)
        if KeyboardChrome.systemDrawsPanel {
            #expect(aboveKeys == 44)
            #expect(total == 252)
            // Over the 75 pt globe band, against Apple's 335: 9 pt more
            // with the system's band above, 8 pt less without it.
            #expect(total + 17 + 75 == 344)
            #expect(total + 75 == 327)
            // The controls keep air above them with nothing over the strip,
            // and take the rest of it.
            let strip = SurfaceStripMetrics(isCompactHeight: false)
            #expect(strip.height == bar.stripHeight)
            #expect(strip.topInset >= 2)
            #expect(strip.controlHeight == 38)
        } else {
            #expect(aboveKeys == 52)
            #expect(total == 260)
        }
        // Every height keeps the same strip: it is sized against the system's
        // bar, not against the keys.
        for preference in KeyboardHeightPreference.allCases {
            let scaled = DictationBarMetrics.resolved(for: Self.portrait, preference: preference)
            #expect(scaled.stripHeight == KeyboardChrome.phoneStripHeight)
        }
    }

    /// Apple's balloon rises 66 pt over a 43 pt key. The top row cannot have
    /// that: an extension draws nothing above its own view, so it takes the
    /// room the strip and the gap leave, and never collapses to nothing.
    @Test func theKeyPreviewRisesAsFarAsTheSystemsWhereThereIsRoom() {
        #expect(abs(KeyGridView.previewRise(keyHeight: 43, roomAbove: 200) - 66) < 0.01)
        // Top row under a 38 pt strip and a 6 pt gap.
        #expect(KeyGridView.previewRise(keyHeight: 43, roomAbove: 44) == 43)
        // No room at all still leaves a head tall enough to read.
        #expect(KeyGridView.previewRise(keyHeight: 43, roomAbove: 0) == 43 * 0.6)
    }

    /// Up to three words share the strip equally; anything else scrolls.
    @Test func upToThreeWordsStandInEqualCells() {
        let words = ["works", "work", "worth"].map { TypingCandidate(text: $0, kind: .completion) }
        #expect(CandidateRowLayout.usesEqualCells(words))
        #expect(CandidateRowLayout.usesEqualCells(Array(words.prefix(1))))
        #expect(!CandidateRowLayout.usesEqualCells([]))
        #expect(!CandidateRowLayout.usesEqualCells(words + [TypingCandidate(text: "word", kind: .completion)]))
    }

    /// The strip is the shortest of the three bar shapes, in every orientation
    /// and at every height — otherwise the idle keyboard would be paying for a
    /// row it is not showing.
    @Test func theStripIsAlwaysTheShortestBar() {
        for traits in [Self.portrait, Self.landscape, Self.regular] {
            for preference in KeyboardHeightPreference.allCases {
                let bar = DictationBarMetrics.resolved(for: traits, preference: preference)
                #expect(bar.height(for: .strip, expanded: false) <= bar.collapsedHeight)
                #expect(bar.height(for: .status, expanded: true) == bar.expandedHeight)
                // And a chip fills the strip, or 36 pt where the strip is
                // taller than that.
                #expect(bar.chipHeight >= min(36, bar.stripHeight))
                #expect(bar.chipHeight <= bar.stripHeight)
            }
        }
    }

    /// Apple's landscape keyboard (iPhone 17, iOS 26.5): 27.33 pt keys 8 pt
    /// apart, 6 pt between columns, and its first row 50 pt below the top of
    /// a panel iOS adds no band above. Ours were 30 pt keys 6 pt apart.
    @Test func landscapeKeysAreApplesSize() {
        let grid = KeyboardMetrics.resolved(for: Self.landscape, preference: .standard, apple: .ios26)
        #expect(abs(grid.keyHeight - 27.333) < 0.01)
        #expect(grid.rowGap == 8)
        #expect(grid.columnGap == 6)
        let bar = DictationBarMetrics.resolved(for: Self.landscape, preference: .standard)
        if KeyboardChrome.systemDrawsPanel {
            #expect(bar.stripHeight + KeyboardChrome.gapAboveKeys(for: Self.landscape) == 50)
        }
    }

    /// iOS 27's landscape keyboard is taller (iPhone 14 Pro, 27.3): 31.67 pt
    /// keys, 40 pt from row to row, the last one 3 pt or less above the end of
    /// this view. Ours never asks for more than that, and every plane and the
    /// recording surface live inside it.
    @Test func landscapeOnIOS27IsApplesHeightAndNoMore() {
        let grid = KeyboardMetrics.resolved(for: Self.landscape, preference: .standard, apple: .ios27)
        #expect(abs(grid.keyHeight - 31.667) < 0.01)
        #expect(abs(grid.keyHeight + grid.rowGap - 40) < 0.01)
        let bar = DictationBarMetrics.resolved(for: Self.landscape, preference: .standard)
        let total = KeyboardChrome.phoneHeight(
            gridHeight: grid.gridHeight,
            stripHeight: bar.stripHeight,
            gap: 6,
            bottomInset: KeyboardChrome.bottomInset(for: Self.landscape, apple: .ios27)
        )
        // 50 pt above the keys, then Apple's 151.67 of keys.
        #expect(total <= 50 + 151.67 + 2.01)
        let old = KeyboardMetrics.resolved(for: Self.landscape, preference: .standard, apple: .ios26)
        #expect(grid.gridHeight > old.gridHeight)
    }

    /// Where Apple's glyphs stand, in points from the bottom of the key to the
    /// baseline: iPhone 17 with iOS 26.5, iPhone 14 Pro with iOS 27.3.
    @MainActor @Test func glyphsStandWhereApplesDo() {
        struct Case { let apple: AppleKeyboard; let landscape: Bool; let letter, digit, numbers: CGFloat }
        let cases = [
            Case(apple: .ios26, landscape: false, letter: 15, digit: 15, numbers: 15.7),
            Case(apple: .ios27, landscape: false, letter: 13.3, digit: 13.3, numbers: 16),
            Case(apple: .ios26, landscape: true, letter: 8, digit: 7, numbers: 8.3),
            Case(apple: .ios27, landscape: true, letter: 9, digit: 9, numbers: 10.7),
        ]
        for item in cases {
            let traits = item.landscape ? Self.landscape : Self.portrait
            let metrics = KeyboardMetrics.resolved(for: traits, preference: .standard, apple: item.apple)
            func baseline(_ cap: KeyCap, _ text: String, _ font: UIFont) -> CGFloat {
                let lift = KeyGlyph.lift(for: cap, text: text, font: font, lifts: metrics.lifts)
                return metrics.keyHeight / 2 + lift + font.lineHeight / 2 - font.ascender
            }
            let letter = KeyFont.letter(metrics.letterFontSize, maximum: 40, isBoldText: false)
            let digit = UIFont.systemFont(ofSize: metrics.digitFontSize ?? 0, weight: .medium)
            let label = metrics.numbersLabel ?? KeyLabelFont(size: 18.5, weight: .regular)
            let numbers = UIFont.systemFont(ofSize: label.size, weight: label.weight)
            #expect(abs(baseline(.character("h"), "h", letter) - item.letter) < 0.8, "\(item)")
            #expect(abs(baseline(.character("0"), "0", digit) - item.digit) < 0.8, "\(item)")
            #expect(abs(baseline(.plane(.numbers), "123", numbers) - item.numbers) < 0.8, "\(item)")
        }
    }

    /// One step heavier with Bold Text, not UIKit's two.
    @MainActor @Test func lettersFollowBoldTextAsApplesDo() {
        func weight(_ font: UIFont) -> CGFloat {
            let traits = font.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]
            return traits?[.weight] as? CGFloat ?? .nan
        }
        #expect(weight(KeyFont.letter(24.5, maximum: 30, isBoldText: false)) == UIFont.Weight.regular.rawValue)
        #expect(abs(weight(KeyFont.letter(24.5, maximum: 30, isBoldText: true)) - UIFont.Weight.medium.rawValue) < 0.03)
    }

    /// `UIFontMetrics.scaledFont` rounds a size to a whole point, and on iOS
    /// 27.3 bolds a font again under Bold Text; only the size goes through it.
    @MainActor @Test func keyFontsKeepTheirExactSizeAndWeight() {
        let large = UITraitCollection { traits in
            traits.preferredContentSizeCategory = .large
            traits.legibilityWeight = .bold
        }
        let letter = KeyFont.letter(24.5, maximum: 30, isBoldText: true, compatibleWith: large)
        let found = letter.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]
        let weight = found?[.weight] as? CGFloat ?? .nan
        #expect(abs(weight - UIFont.Weight.medium.rawValue) < 0.03)
        #expect(abs(letter.pointSize - 24.5) < 0.01)
        let label = KeyFont.scaled(18.5, maximum: 22, compatibleWith: large)
        #expect(abs(label.pointSize - 18.5) < 0.01)
        let symbols = KeyFont.scaled(11.25, maximum: 14, weight: .semibold, compatibleWith: large)
        #expect(abs(symbols.pointSize - 11.25) < 0.01)
    }

    /// Digits, `123`, Return's word and accents get heavier with Bold Text,
    /// by UIKit's own rule. Checks whichever way the setting is.
    @MainActor @Test func labelsFollowBoldText() {
        let plain = UIFontDescriptor.preferredFontDescriptor(
            withTextStyle: .body,
            compatibleWith: UITraitCollection(legibilityWeight: .regular)
        )
        func width(_ font: UIFont) -> CGFloat {
            ("0123456789" as NSString).size(withAttributes: [.font: font]).width
        }
        for weight in [UIFont.Weight.regular, .medium, .semibold] {
            let label = KeyFont.scaled(21, maximum: 60, weight: weight)
            let unbolded = plain.addingAttributes([
                .traits: [UIFontDescriptor.TraitKey.weight: weight.rawValue],
            ])
            let reference = UIFont(descriptor: unbolded.withSize(label.pointSize), size: label.pointSize)
            let extra = width(label) - width(reference)
            if UIAccessibility.isBoldTextEnabled {
                #expect(extra > 1, "\(weight.rawValue) is not bolder")
            } else {
                #expect(abs(extra) < 0.5, "\(weight.rawValue) is not itself")
            }
        }
    }

    /// Key glyphs still grow and shrink with the user's text size as UIKit
    /// has it, to within the pixel it rounds to.
    @MainActor @Test(arguments: [
        UIContentSizeCategory.extraSmall, .medium, .large, .extraExtraExtraLarge, .accessibilityExtraExtraExtraLarge,
    ])
    func keyGlyphsScaleAsUIKitDoes(category: UIContentSizeCategory) {
        let traits = UITraitCollection { traits in
            traits.preferredContentSizeCategory = category
            traits.displayScale = 3
        }
        let expected = UIFontMetrics(forTextStyle: .body).scaledValue(for: 24.5, compatibleWith: traits)
        let found = KeyFont.scaled(24.5, maximum: 200, compatibleWith: traits).pointSize
        #expect(abs(found - expected) < 0.5, "\(category.rawValue) \(found) \(expected)")
        #expect((found > 24.6) == (category > .large))
        #expect((found < 24.4) == (category < .large))
    }

    /// `123` is small beside the symbols and full size on the bottom row.
    @Test func onlyTheSideNumbersKeyHasASmallLabel() {
        for plane in [KeyPlane.letters, .numbers, .symbols] {
            let keys = KeyLayout.rows(for: plane, includesGlobe: true, returnIsProminent: false).flatMap(\.keys)
            let small = keys.filter(\.hasSmallLabel).map(\.cap)
            #expect(small == (plane == .symbols ? [.plane(.numbers)] : []))
        }
    }

    /// Every line of a dashboard page fits, in landscape too (about 75 pt on
    /// iOS 26 and 92 on iOS 27, or 26 with the globe row of an iPhone with a
    /// Home button), and portrait keeps its large number.
    @Test(arguments: [20, 26, 27, 45, 71, 72, 75, 92, 120, 139, 150, 200] as [CGFloat])
    func aDashboardPageFits(height: CGFloat) {
        let fit = DashboardFit(height: height)
        #expect(fit.height <= height + 0.5)
        #expect(fit.isOneLine == (height < 72))
        #expect(fit.number >= (fit.isOneLine ? 16 : 24))
        if height >= 140 { #expect(fit.number == 62) }
    }

    /// Settings shows the keyboard at the height it has: iOS 27's lies 3 pt
    /// lower, with nothing under the keys.
    @MainActor @Test func theSettingsPreviewHasTheKeyboardsHeight() {
        for preference in KeyboardHeightPreference.allCases {
            let grid = KeyboardMetrics.resolved(for: Self.portrait, preference: preference)
            let bar = DictationBarMetrics.resolved(for: Self.portrait, preference: preference)
            for apple in AppleKeyboard.allCases {
                let shown = KeyboardChrome.uprightPhoneHeight(for: preference, apple: apple)
                let above = bar.stripHeight + KeyboardChrome.gapAboveKeys
                #expect(abs(shown - above - grid.gridHeight - (apple == .ios27 ? 0 : 3)) < 0.01)
            }
        }
    }

    /// A held key is Apple's grey on iOS 27, and iOS 26 keeps its own.
    @Test func aHeldKeyIsApplesGrey() {
        struct Case { let isDark: Bool; let panel: CGFloat; let expected: CGFloat }
        let cases = [Case(isDark: false, panel: 226, expected: 229), Case(isDark: true, panel: 32, expected: 105)]
        for item in cases {
            let panel = UIColor(red: item.panel / 255, green: item.panel / 255, blue: item.panel / 255, alpha: 1)
            func held(_ apple: AppleKeyboard) -> UIColor {
                KeyboardPalette(isDark: item.isDark, apple: apple, usesUnifiedSystemKeyFill: true)
                    .pressedBackground(for: .standard)
            }
            let new = held(.ios27)
            let old = held(.ios26)
            let red = ContrastMath.rgba(new.compositedOver(panel))?.0 ?? 0
            #expect(abs(CGFloat(red) * 255 - item.expected) < 2, "\(item) \(red)")
            #expect(new != old)
        }
    }

    /// The accent the finger is on is grey, as on Apple's keyboard, and its
    /// letter stays readable on it.
    @Test func theAccentHighlightIsGreyAndLegible() {
        for isDark in [false, true] {
            for isUnified in [false, true] {
                let palette = KeyboardPalette(isDark: isDark, usesUnifiedSystemKeyFill: isUnified)
                let fill = palette.accentHighlight.compositedOver(palette.raisedKey)
                guard let (red, green, blue, _) = ContrastMath.rgba(fill) else { Issue.record("no colour"); return }
                #expect(abs(red - green) < 0.002 && abs(green - blue) < 0.002)
                #expect(ContrastMath.ratio(palette.keyForeground, fill) > 4.5)
                let expected: CGFloat = isDark ? 97 : 228
                if isUnified { #expect(abs(red * 255 - expected) < 2) }
            }
        }
    }

    /// A status card no longer makes the keyboard taller: it hangs over the
    /// first row, and covers all of it, so no sliver of a key shows that a
    /// touch could not reach.
    @Test func aStatusCardCoversTheFirstRowInsteadOfGrowingTheKeyboard() {
        let grid = KeyboardMetrics.resolved(for: Self.portrait, preference: .standard)
        let bar = DictationBarMetrics.resolved(for: Self.portrait, preference: .standard)
        let gap = KeyboardChrome.gapAboveKeys(for: Self.portrait)
        for expanded in [false, true] {
            let card = bar.overlayHeight(expanded: expanded, gap: gap, firstRow: grid.keyHeight, rowGap: grid.rowGap)
            #expect(card >= bar.height(expanded: expanded))
            #expect(card >= bar.stripHeight + gap + grid.keyHeight)
            // And never reaches the second row.
            #expect(card <= bar.stripHeight + gap + grid.keyHeight + grid.rowGap + 1)
        }
    }

    /// With the number row on, 123 stretches four rows into the five-row
    /// grid, so its first row is taller than `keyHeight` (56.5 pt against
    /// 43 at the standard size). The card is sized to the row on screen and
    /// covers it all, and the grid says when that row changes.
    @Test func aStatusCardCoversAStretchedFirstRow() {
        let metrics = KeyboardMetrics.resolved(for: Self.portrait, preference: .standard)
            .withNumberRow(true)
        let grid = KeyGridView(metrics: metrics, palette: KeyboardPalette(isDark: false))
        grid.showsNumberRow = true
        grid.frame = CGRect(x: 0, y: 0, width: 402, height: metrics.gridHeight)
        var changes = 0
        grid.onRowCountChanged = { changes += 1 }
        #expect(grid.firstRowHeight == metrics.keyHeight)

        grid.plane = .numbers
        #expect(changes == 1)
        let stretched = grid.firstRowHeight
        #expect(stretched == metrics.keyHeight(forRows: 4))
        #expect(stretched > metrics.keyHeight + 10)

        let bar = DictationBarMetrics.resolved(for: Self.portrait, preference: .standard)
        let gap = KeyboardChrome.gapAboveKeys(for: Self.portrait)
        for expanded in [false, true] {
            let card = bar.overlayHeight(expanded: expanded, gap: gap, firstRow: stretched, rowGap: metrics.rowGap)
            #expect(card >= bar.stripHeight + gap + stretched)
        }

        grid.plane = .letters
        #expect(changes == 2)
        #expect(grid.firstRowHeight == metrics.keyHeight)
    }

    // MARK: - Bottom row

    /// The identity the bottom row is built on: the spacebar is centred exactly
    /// when the column totals either side of it are equal. Checked as columns
    /// rather than points because that is the claim the layout actually makes.
    @Test func theBottomRowColumnsBalanceAroundTheSpacebar() {
        for includesGlobe in [true, false] {
            let columns = KeyLayout.BottomRowColumns.resolved(includesGlobe: includesGlobe)
            #expect(
                abs(columns.centreOffset) < 0.001,
                "globe \(includesGlobe) leans \(columns.centreOffset) columns"
            )
            #expect(columns.newline >= KeyLayout.minimumReturnColumns)
            #expect(columns.planeSwitch >= 1.25)
        }
    }

    /// And the same claim, measured on laid-out frames, at every width and in
    /// every plane. The old row leaned about five points right on a 393pt phone.
    @Test func theSpacebarSitsOnTheKeyboardCentre() {
        for width in Self.widths {
            for plane in [KeyPlane.letters, .numbers, .symbols] {
                for includesGlobe in [true, false] {
                    let grid = Self.makeGrid(
                        width: width,
                        plane: plane,
                        includesGlobe: includesGlobe
                    )
                    let space = grid.keyViews.first { $0.spec.cap == .space }
                    #expect(space != nil)
                    guard let space else { continue }
                    #expect(
                        abs(space.frame.midX - width / 2) < 1,
                        """
                        \(plane) at \(width)pt: spacebar centre is \
                        \(space.frame.midX), keyboard centre is \(width / 2)
                        """
                    )
                }
            }
        }
    }

    /// The globe is required on a third-party keyboard, and removing it is not
    /// an available answer to a geometry problem.
    @Test func theGlobeKeyIsPresentWheneverITOSAsksForIt() {
        let grid = Self.makeGrid(width: 393, includesGlobe: true)
        let hasGlobe = grid.keyViews.contains { $0.spec.cap == .globe }
        #expect(hasGlobe)
    }

    // MARK: - Coverage

    /// Every gutter and every outer edge belongs to a key, at every width, in
    /// every plane, at every height, and in landscape — where keys are shorter
    /// than 44 points and the hit rectangles are the only thing keeping the row
    /// typable.
    @Test func hitRectanglesTileTheWholeTypingSurface() {
        for width in Self.widths {
            for preference in KeyboardHeightPreference.allCases {
                for traits in [Self.portrait, Self.landscape] {
                    for plane in [KeyPlane.letters, .numbers, .symbols] {
                        let grid = Self.makeGrid(
                            width: width,
                            traits: traits,
                            preference: preference,
                            plane: plane
                        )
                        for row in Self.rows(in: grid) {
                            for (left, right) in zip(row, row.dropFirst()) {
                                #expect(left.hitRect.maxX >= right.hitRect.minX - 0.01)
                            }
                            #expect(row.first!.hitRect.minX <= 0)
                            #expect(row.last!.hitRect.maxX >= width)
                        }
                        // Top and bottom edges too, not just the sides.
                        let rows = Self.rows(in: grid)
                        let coversTop = rows.first!.allSatisfy { $0.hitRect.minY <= 0 }
                        let coversBottom = rows.last!.allSatisfy {
                            $0.hitRect.maxY >= grid.bounds.height
                        }
                        #expect(coversTop)
                        #expect(coversBottom)
                    }
                }
            }
        }
    }

    /// Nothing may be drawn outside the grid except the preview, which is
    /// deliberately allowed to rise above the top row.
    @Test func noKeyEscapesItsGrid() {
        for width in Self.widths {
            for preference in KeyboardHeightPreference.allCases {
                let grid = Self.makeGrid(width: width, preference: preference)
                for key in grid.keyViews {
                    #expect(key.frame.minX >= -0.5)
                    #expect(key.frame.maxX <= width + 0.5)
                    #expect(key.frame.minY >= -0.5)
                    #expect(key.frame.maxY <= grid.bounds.height + 0.5)
                }
            }
        }
    }

    /// Single-column keys share one width in every row and every plane, which is
    /// what keeps the columns visually aligned.
    @Test func singleColumnKeysShareOneWidthInEveryPlane() {
        for width in Self.widths {
            for plane in [KeyPlane.letters, .numbers, .symbols] {
                let grid = Self.makeGrid(width: width, plane: plane)
                let widths = Set(
                    grid.keyViews
                        .filter { $0.spec.width == .unit }
                        .map { ($0.frame.width * 100).rounded() }
                )
                #expect(widths.count == 1, "\(plane) at \(width)pt split into \(widths)")
            }
        }
    }
}
