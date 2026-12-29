import SwiftUI
import Testing
import UIKit

/// Every button on the keyboard's strip and panels, laid out for real at the
/// widths and in the states it ships in, and measured: none is squeezed, all
/// answer to a thumb, and none moves when the state changes.
@MainActor
struct SurfaceButtonLayoutTests {
    nonisolated private static let widths: [CGFloat] = [320, 375, 393, 430]
    private static let longWords = ["internationalisation", "correspondingly", "misunderstandings"]
        .map { TypingCandidate(text: $0, kind: .completion) }

    /// The surface in a window, as the keyboard hosts it, and where each
    /// control's touch area landed.
    private func frames(
        width: CGFloat,
        landscape: Bool = false,
        height: CGFloat? = nil,
        _ configure: (DictationSurfaceState) -> Void
    ) throws -> [String: CGRect] {
        let state = DictationSurfaceState()
        state.usesCompactControls = true
        configure(state)
        let traits = UITraitCollection { $0.verticalSizeClass = landscape ? .compact : .regular }
        let bar = DictationBarMetrics.resolved(for: traits)
        let surface = DictationSurfaceView(state: state)
            .environment(\.verticalSizeClass, landscape ? .compact : .regular)
        let host = UIHostingController(rootView: surface)
        host.safeAreaRegions = []
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: height ?? bar.stripHeight))
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        // The surface reads the stored settings as it appears, over the top of
        // what was set before it.
        configure(state)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))   // past the springs
        host.view.layoutIfNeeded()
        let found = state.stripButtons.frames
        try #require(!found.isEmpty)
        return found
    }

    private func control(_ name: String, in all: [String: CGRect]) throws -> CGRect {
        try #require(all[name], "no \(name) in \(all.keys.sorted())")
    }

    private func isSame(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 0.5 && abs(a.minY - b.minY) < 0.5 && abs(a.width - b.width) < 0.5 && abs(a.height - b.height) < 0.5
    }

    private func isThumbSized(_ frame: CGRect, height: CGFloat) -> Bool {
        frame.width >= 43.9 && frame.height >= height - 0.1
    }

    @Test(arguments: widths) func stripButtonsAreNeverSqueezed(width: CGFloat) throws {
        for landscape in [false, true] {
            let strip = SurfaceStripMetrics(isCompactHeight: landscape, isNarrow: SurfaceStripMetrics.isNarrow(width))
            for candidates in [[], Self.longWords] {
                let all = try frames(width: width, landscape: landscape) {
                    $0.hasTypedThisSession = true
                    $0.showsWritingButton = true
                    $0.favouriteLanguageLabel = "EN"
                    $0.primaryLabel = "Dictate"
                    $0.candidates = candidates
                }
                for label in ["More", "Writing check", "Favourite language", "Action"] {
                    let frame = try control(label, in: all)
                    #expect(isThumbSized(frame, height: strip.height), "\(label) \(frame) at \(width)")
                    #expect(frame.minX >= 0 && frame.maxX <= width, "\(label) \(frame) at \(width)")
                }
                // Nothing overlaps its neighbour.
                let row = all.values.sorted { $0.minX < $1.minX }
                for (left, right) in zip(row, row.dropFirst()) {
                    #expect(left.maxX <= right.minX + 0.5, "\(all) at \(width)")
                }
            }
        }
    }

    /// The surface's own width in a keyboard as wide as `screen`.
    private func surfaceWidth(_ screen: CGFloat) -> CGFloat { screen - 2 * KeyboardChrome.edgeInset }

    /// Every button the strip can hold at once: none is pushed past an edge,
    /// under another, or below a size a thumb can hit. With a favourite
    /// language, short and long, and without.
    @Test(arguments: widths, [true, false]) func nothingIsPushedOutOfReach(screen: CGFloat, compact: Bool) throws {
        let width = surfaceWidth(screen)
        let languages: [String?] = [nil, "EN", "YUE", "AUTO"]
        // No iPhone on its side is as narrow as 320 pt.
        for landscape in screen > 320 ? [false, true] : [false] {
            for language in languages {
                for writing in [false, true] {
                    let all = try frames(width: width, landscape: landscape) {
                        $0.usesCompactControls = compact
                        $0.hasTypedThisSession = true
                        $0.showsWritingButton = writing
                        $0.favouriteLanguageLabel = language
                        $0.primaryLabel = "Dictate"
                        $0.candidates = Self.longWords
                    }
                    let label = "\(screen) \(landscape) \(language ?? "none") \(writing)"
                    try checkFullRow(all, width: width, compact: compact, language: language, writing: writing, label)
                }
            }
        }
    }

    private func checkFullRow(
        _ all: [String: CGRect], width: CGFloat, compact: Bool, language: String?, writing: Bool, _ label: String
    ) throws {
        var expected: Set = ["Action"]
        expected.formUnion(["More"] + (compact ? [] : ["Transcription language"]))
        if language != nil { expected.insert("Favourite language") }
        if writing { expected.insert("Writing check") }
        #expect(Set(all.keys) == expected, "\(label)")
        let row = all.values.sorted { $0.minX < $1.minX }
        #expect(row[0].minX >= 0 && row[row.count - 1].maxX <= width, "\(all) \(label)")
        for (left, right) in zip(row, row.dropFirst()) {
            #expect(left.maxX <= right.minX + 0.5, "\(all) \(label)")
        }
        // What the buttons need, from the sizes they came out at.
        let needed = row.reduce(0) { $0 + $1.width }
        #expect(needed <= width, "\(needed) of \(width) \(label)")
        for (name, frame) in all {
            #expect(frame.width >= 43.9, "\(name) \(frame) \(label)")
        }
    }

    /// iOS 17 and 18 have a taller strip. A narrow one draws the same circles
    /// as later versions, so the row measured above fits there too.
    @Test func aNarrowStripIsTheSameWidthOnEveryVersion() {
        let old = SurfaceStripMetrics(isCompactHeight: false, isNarrow: true, systemDrawsPanel: false)
        let new = SurfaceStripMetrics(isCompactHeight: false, isNarrow: true, systemDrawsPanel: true)
        #expect(old.controlHeight == new.controlHeight)
        #expect(old.cellWidth == new.cellWidth)
        #expect(old.cellWidth == SurfaceStripMetrics.minimumTouch)
        #expect(old.height == 44 && new.height == 38)
    }

    /// A tap on a button straight after a letter is that button's. Beside the
    /// buttons the strip's lower half still belongs to the top row of keys.
    @Test(arguments: widths, [true, false]) func aButtonIsNeverALetterWhileTyping(width: CGFloat, compact: Bool) throws {
        let state = DictationSurfaceState()
        state.hasTypedThisSession = true
        state.showsWritingButton = true
        state.primaryLabel = "Dictate"
        state.candidates = Self.longWords
        let strip = SurfaceStripMetrics(isCompactHeight: false).height
        let metrics = KeyboardMetrics.resolved(for: UITraitCollection { $0.verticalSizeClass = .regular }, preference: .standard)
        let grid = KeyGridView(metrics: metrics, palette: KeyboardPalette(isDark: false))
        let bar = UIView()
        let host = UIHostingController(rootView: DictationSurfaceView(state: state))
        host.safeAreaRegions = []
        bar.addSubview(host.view)
        let stack = KeyboardStack(arrangedSubviews: [bar, grid])
        stack.axis = .vertical
        stack.spacing = KeyboardChrome.gapAboveKeys
        stack.keyGrid = grid
        stack.topBarContainer = bar
        stack.stripButtons = state.stripButtons
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 400))
        window.addSubview(stack)
        window.isHidden = false
        stack.frame = CGRect(x: 0, y: 0, width: width, height: strip + stack.spacing + metrics.gridHeight)
        bar.heightAnchor.constraint(equalToConstant: strip).isActive = true
        stack.layoutIfNeeded()
        host.view.frame = bar.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        state.usesCompactControls = compact   // the surface has read the stored setting by now
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))

        func isLetter(_ point: CGPoint) -> Bool {
            stack.hitTest(point, with: nil).map { $0 === grid || $0.isDescendant(of: grid) } ?? false
        }
        let buttons = state.stripButtons.frames
        try #require(Set(buttons.keys) == Set(["Writing check", "Action", "More"] + (compact ? [] : ["Transcription language"])))
        let low = strip - 4
        #expect(!isLetter(CGPoint(x: width / 2, y: low)), "nothing typed yet")

        grid.noteKeyActivity()
        for (name, frame) in buttons {
            for x in [frame.minX + 1, frame.midX, frame.maxX - 1] {
                for y in [strip / 2 + 1, low, strip - 0.5] {
                    #expect(!isLetter(CGPoint(x: x, y: y)), "\(name) at \(x), \(y)")
                }
            }
        }
        // Rolling through the top row: high on every letter between the
        // buttons, then a little lower, over the buttons as well.
        let left = try control("Writing check", in: buttons).maxX, right = try control("Action", in: buttons).minX
        for x in stride(from: left + 1, to: right, by: 8) {
            grid.noteKeyActivity()
            #expect(isLetter(CGPoint(x: x, y: low)), "suggestion at \(x)")
            #expect(!isLetter(CGPoint(x: x, y: strip / 2 - 2)), "upper half at \(x)")
        }
        for x in stride(from: CGFloat(6), to: width - 6, by: 8) {
            #expect(isLetter(CGPoint(x: x, y: strip + 1)), "gap above the keys at \(x)")
        }
    }

    /// The microphone does not move or shrink as suggestions, a notice or an
    /// error come and go, and Finish stands where it stood.
    @Test(arguments: widths) func theVoiceButtonStandsStill(width: CGFloat) throws {
        let typing = try control("Action", in: frames(width: width) {
            $0.hasTypedThisSession = true
            $0.primaryLabel = "Dictate"
        })
        let suggesting = try control("Action", in: frames(width: width) {
            $0.hasTypedThisSession = true
            $0.primaryLabel = "Dictate"
            $0.candidates = Self.longWords
        })
        let notice = try control("Action", in: frames(width: width) {
            $0.hasTypedThisSession = true
            $0.primaryLabel = "Dictate"
            $0.showNotice("Starting with Quick Dictation, which takes a moment the first time", action: .init(title: "Undo") {})
        })
        #expect(isSame(suggesting, typing), "\(suggesting) \(typing)")
        #expect(isSame(notice, typing), "\(notice) \(typing)")
        for state in [SessionState.recording, .transcribing, .serverUnavailable] {
            let session = try frames(width: width, height: 249) {
                $0.state = state
                $0.primaryLabel = "Finish"
                $0.primarySymbol = "arrow.clockwise"
                if state == .serverUnavailable { $0.centerMessage = String(repeating: "The gateway did not answer. ", count: 6) }
            }
            let finish = try control("Action", in: session)
            let cancel = try control("Cancel", in: session)
            #expect(isThumbSized(finish, height: 44) && isThumbSized(cancel, height: 44))
            #expect(abs(finish.midX - typing.midX) < 0.5)
        }
    }

    @Test(arguments: widths) func theMenusButtonsAreThumbSized(width: CGFloat) throws {
        let strip = SurfaceStripMetrics(isCompactHeight: false)
        let all = try frames(width: width, height: 249) { $0.present(.dashboard) }
        for label in ["More", "Language", "Style", "Settings"] {
            let frame = try control(label, in: all)
            #expect(isThumbSized(frame, height: strip.height), "\(label) \(frame) at \(width)")
            #expect(frame.minX >= 0 && frame.maxX <= width, "\(label) \(frame) at \(width)")
        }
    }
}

/// Paste is the system's control and still one shape with our own.
@MainActor
struct SystemPasteControlTests {
    /// Too large a label for the height is a blank box on the phone.
    @Test func theLabelFitsTheHeightItIsGiven() {
        #expect(PasteControlHost.labelSize(forHeight: 44) == .large)
        #expect(PasteControlHost.labelSize(forHeight: 39) == .medium)
        #expect(PasteControlHost.labelSize(forHeight: 37) == .small)
        #expect(PasteControlHost.labelSize(forHeight: 36) == .extraSmall)
        for compact in [false, true] {
            #expect(SurfaceStripMetrics(isCompactHeight: compact).controlHeight - 1 >= 36)
        }
    }

    /// A keyboard iOS has just started has no clipboard: Paste answers the tap
    /// instead of looking like there is nothing to paste.
    @Test func pasteAnswersWhileIOSKeepsTheClipboard() {
        let host = PasteControlHost()
        var pasted: [String] = [], unavailable = 0
        host.onPaste = { pasted.append($0) }
        host.onUnavailable = { unavailable += 1 }
        host.clipboardIsKept = { true }
        #expect(host.canPaste([]))
        host.paste(itemProviders: [])
        #expect(unavailable == 1 && pasted.isEmpty)
        // An empty clipboard that iOS does share is greyed, and says nothing.
        host.clipboardIsKept = { false }
        #expect(!host.canPaste([]))
        host.paste(itemProviders: [])
        #expect(unavailable == 1)
        #expect(host.canPaste([NSItemProvider(object: "text" as NSString)]))
    }

    @Test func itFillsItsFrameAndTakesItsColours() throws {
        for isDark in [false, true] {
            let palette = KeyboardPalette(isDark: isDark)
            let host = PasteControlHost()
            host.frame = CGRect(x: 0, y: 0, width: 44, height: 44)
            host.show(.iconOnly, foreground: palette.keyForeground, background: palette.opaqueKey, height: 44)
            host.layoutIfNeeded()
            let control = try #require(host.control)
            #expect(control.frame == host.bounds)
            #expect(control.target === host)
            #expect(control.configuration.cornerStyle == .capsule)
            #expect(control.configuration.baseBackgroundColor == palette.opaqueKey)
            #expect(palette.opaqueKey.cgColor.alpha == 1)
            // Same colours, same control: a redraw must not swap it mid-tap.
            host.show(.iconOnly, foreground: palette.keyForeground, background: palette.opaqueKey, height: 44)
            #expect(host.control === control)
        }
    }
}
