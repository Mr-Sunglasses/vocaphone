import Combine
import Testing
import UIKit

/// The suggestion row in equal cells, which every letter changes.
@MainActor
struct CandidateCellsTests {
    private static func words(_ texts: String..., emphasised: Int? = nil) -> [TypingCandidate] {
        texts.enumerated().map {
            TypingCandidate(text: $1, kind: $0 == emphasised ? .correction : .completion, isEmphasised: $0 == emphasised)
        }
    }

    private static func view(_ state: TypingRowState, width: CGFloat = 302) -> CandidateCellsView {
        let view = CandidateCellsView(state: state)
        view.frame = CGRect(x: 0, y: 0, width: width, height: 38)
        view.apply(strip: SurfaceStripMetrics(isCompactHeight: false), isDark: false)
        view.show(state.candidates)
        view.layoutIfNeeded()
        return view
    }

    /// What this is for: the next letter's words cost no SwiftUI update and no
    /// new views.
    @Test func newWordsReuseTheCellsAndTellNobodyElse() {
        let state = TypingRowState()
        state.candidates = Self.words("the", "they", "them")
        let view = Self.view(state)
        let cells = view.cells
        var announced = 0
        let watch = state.objectWillChange.sink { announced += 1 }
        state.candidates = Self.words("there", "these", "then")
        #expect(announced == 0)
        #expect(view.cells.elementsEqual(cells, by: ===))
        #expect(view.cells.map(\.label.text) == ["there", "these", "then"])
        // A row of another kind is laid out by SwiftUI, which has to be told.
        state.candidates = []
        #expect(announced == 1)
        state.candidates = Self.words("a", "b")
        #expect(announced == 2)
        _ = watch
    }

    /// The scrolling row starts on the right there, and so does this one.
    @Test func theFirstWordIsWhereReadingStarts() {
        let state = TypingRowState()
        state.candidates = Self.words("the", "they", "them")
        let view = Self.view(state)
        #expect(view.cells.map(\.frame.minX) == [0, 101, 202])
        view.semanticContentAttribute = .forceRightToLeft
        view.setNeedsLayout()
        view.layoutIfNeeded()
        #expect(view.cells.map(\.frame.minX) == [202, 101, 0])
    }

    @Test func fewerWordsLeaveNoOldOnesBehind() {
        let state = TypingRowState()
        state.candidates = Self.words("the", "they", "them")
        let view = Self.view(state)
        state.candidates = Self.words("then")
        view.layoutIfNeeded()
        #expect(view.cells.map(\.isHidden) == [false, true, true])
        #expect(view.cells[0].frame.width == 302)
    }

    @Test func cellsShareTheRowAndTwoEmojiShareOneSlot() {
        #expect(CandidateCellsView.widths(of: Self.words("a", "b", "c"), in: 302) == [100, 100, 100])
        let emoji = ["😀", "😁"].map { TypingCandidate(text: $0, kind: .emoji) }
        #expect(CandidateCellsView.widths(of: Self.words("a", "b") + emoji, in: 303) == [106, 106, 44, 44])
        #expect(CandidateCellsView.widths(of: [], in: 300).isEmpty)
    }

    @Test func aTapPicksTheWordOnTheCell() {
        let state = TypingRowState()
        state.hapticsEnabled = false
        state.candidates = Self.words("the", "they", "them")
        var picked: [String] = []
        state.onCandidate = { picked.append($0.text) }
        let view = Self.view(state)
        view.cells[1].tapped()
        #expect(picked == ["they"])
    }

    /// The word a finger is on may change before it lifts. It did not press
    /// the new one.
    @Test func aWordThatChangedUnderTheFingerIsNotPicked() {
        let state = TypingRowState()
        state.candidates = Self.words("the", "they", "them")
        var picked: [String] = []
        state.onCandidate = { picked.append($0.text) }
        let cell = Self.view(state).cells[0]
        cell.cancelTracking(with: nil)
        cell.tapped()
        #expect(picked.isEmpty)
    }

    @Test func voiceOverHearsWhatTheRowSaid() {
        let state = TypingRowState()
        state.candidates = [TypingCandidate(text: "teh", kind: .literal)] + Self.words("the", "ten", emphasised: 0)
        let cells = Self.view(state).cells
        #expect(cells.map(\.accessibilityLabel) == ["Keep teh", "the", "ten"])
        #expect(cells.map(\.accessibilityHint) == [nil, "Space applies this word.", nil])
        #expect(cells[2].accessibilityCustomActions?.map(\.name) == [TypingCandidate.blockActionName])
        #expect(cells[0].accessibilityCustomActions == nil)
        #expect(cells[0].label.text == "\u{201C}teh\u{201D}")
    }
}
