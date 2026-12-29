import Combine
import SwiftUI
import UIKit

/// Up to three words of the suggestion row in equal cells, as the system's
/// prediction bar has them.
///
/// UIKit, and told about new words directly rather than through SwiftUI. The
/// words change with every letter. As a SwiftUI row each change threw the
/// buttons away and laid new ones out, about 9 ms of the main thread per key
/// on an iPhone 14 Pro, where a frame is 8.3 ms and typing the letter itself
/// takes 3. Here the same labels get new text.
struct CandidateCells: UIViewRepresentable {
    let state: TypingRowState
    let strip: SurfaceStripMetrics
    let isDark: Bool

    func makeUIView(context: Context) -> CandidateCellsView { CandidateCellsView(state: state) }

    func updateUIView(_ view: CandidateCellsView, context: Context) {
        view.apply(strip: strip, isDark: isDark)
        view.show(state.candidates)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: CandidateCellsView, context: Context) -> CGSize? {
        CGSize(width: proposal.replacingUnspecifiedDimensions(by: .zero).width, height: strip.height)
    }
}

final class CandidateCellsView: UIView {
    private let state: TypingRowState
    private var strip = SurfaceStripMetrics(isCompactHeight: false)
    private var isDark = false
    private var changes: AnyCancellable?
    private var candidates: [TypingCandidate] = []
    /// Kept when a row has fewer words, for the next one that needs them.
    private(set) var cells: [CandidateCell] = []
    private var rules: [UIView] = []

    init(state: TypingRowState) {
        self.state = state
        super.init(frame: .zero)
        changes = state.cellChanges.sink { [weak self] in self?.show($0) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(strip: SurfaceStripMetrics, isDark: Bool) {
        guard strip != self.strip || isDark != self.isDark || cells.isEmpty else { return }
        self.strip = strip
        self.isDark = isDark
        for cell in cells { cell.apply(strip: strip, isDark: isDark) }
        for rule in rules { rule.backgroundColor = KeyboardPalette(isDark: isDark).suggestionRule }
        setNeedsLayout()
    }

    func show(_ candidates: [TypingCandidate]) {
        // Anything else is the scrolling row's, which is about to replace this.
        guard candidates != self.candidates, CandidateRowLayout.usesEqualCells(candidates) else { return }
        let before = self.candidates
        self.candidates = candidates
        while cells.count < candidates.count { addCell() }
        for (index, cell) in cells.enumerated() {
            cell.isHidden = index >= candidates.count
            if index < candidates.count { cell.show(candidates[index]) } else { cell.cancelTracking(with: nil) }
        }
        for (index, rule) in rules.enumerated() {
            // The system hides the rule beside its highlighted word: the
            // capsule is the edge there.
            rule.isHidden = index + 1 >= candidates.count
                || candidates[index].isEmphasised || candidates[index + 1].isEmphasised
        }
        // Words alone move nothing: only how many there are, and which are emoji.
        if before.map({ $0.kind == .emoji }) != candidates.map({ $0.kind == .emoji }) { setNeedsLayout() }
    }

    private func addCell() {
        let cell = CandidateCell()
        cell.apply(strip: strip, isDark: isDark)
        cell.onTap = { [weak self] candidate in
            self?.state.tap()
            self?.state.onCandidate?(candidate)
        }
        cell.onBlock = { [weak self] candidate in self?.state.onBlock?(candidate) }
        if !cells.isEmpty {
            let rule = UIView()
            rule.isUserInteractionEnabled = false
            rule.backgroundColor = KeyboardPalette(isDark: isDark).suggestionRule
            rules.append(rule)
            addSubview(rule)
        }
        cells.append(cell)
        addSubview(cell)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let widths = Self.widths(of: candidates, in: bounds.width)
        // The first word where reading starts, as in the scrolling row.
        let isMirrored = effectiveUserInterfaceLayoutDirection == .rightToLeft
        func placed(_ frame: CGRect) -> CGRect {
            isMirrored ? frame.offsetBy(dx: bounds.width - frame.maxX - frame.minX, dy: 0) : frame
        }
        var x: CGFloat = 0
        for (index, width) in widths.enumerated() {
            if index > 0 {
                rules[index - 1].frame = placed(CGRect(x: x, y: (strip.height - 24) / 2, width: 1, height: 24))
                x += 1
            }
            cells[index].frame = placed(CGRect(x: x, y: 0, width: width, height: strip.height))
            x += width
        }
    }

    /// Equal shares of the row less the rules between them, but for emoji that
    /// share one slot.
    static func widths(of candidates: [TypingCandidate], in width: CGFloat) -> [CGFloat] {
        guard !candidates.isEmpty else { return [] }
        let room = max(0, width - CGFloat(candidates.count - 1))
        let limits = candidates.map { CandidateRowLayout.maximumCellWidth(of: $0, in: candidates) }
        let equal = room / CGFloat(candidates.count)
        let taken = limits.filter { $0 < equal }.reduce(0, +)
        let others = limits.count { $0 >= equal }
        let share = others == 0 ? 0 : (room - taken) / CGFloat(others)
        return limits.map { $0 < equal ? $0 : share }
    }
}

/// One word of the row: flat until it is touched, but for the one the next
/// space applies.
final class CandidateCell: UIControl {
    var onTap: ((TypingCandidate) -> Void)?
    var onBlock: ((TypingCandidate) -> Void)?
    private(set) var candidate: TypingCandidate?
    let label = UILabel()
    private let emphasis = UIView()
    private let press = UIView()
    private let hold = UILongPressGestureRecognizer()
    private var strip = SurfaceStripMetrics(isCompactHeight: false)

    init() {
        super.init(frame: .zero)
        for shape in [emphasis, press] {
            shape.isUserInteractionEnabled = false
            shape.layer.cornerCurve = .circular
            addSubview(shape)
        }
        emphasis.isHidden = true
        press.alpha = 0
        label.textAlignment = .center
        // A long word shrinks before it is ever cut, as the system's does.
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        label.baselineAdjustment = .alignCenters
        addSubview(label)
        isAccessibilityElement = true
        accessibilityTraits = .button
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
        // Holding a word stops it being suggested. It cancels the touch, so
        // the lift that ends the hold is not also a tap.
        hold.minimumPressDuration = TypingCandidate.blockHoldDuration
        hold.addTarget(self, action: #selector(held))
        addGestureRecognizer(hold)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(strip: SurfaceStripMetrics, isDark: Bool) {
        self.strip = strip
        label.textColor = isDark ? .white : .black
        emphasis.backgroundColor = isDark ? UIColor.white.withAlphaComponent(0.14) : .white
        press.backgroundColor = isDark ? UIColor.white.withAlphaComponent(0.16) : .white
        setNeedsLayout()
    }

    func show(_ candidate: TypingCandidate) {
        guard candidate != self.candidate else { return }
        let isAnother = self.candidate != nil && candidate.identity != self.candidate?.identity
        // The word under the finger is another one now, which it did not press.
        if isTracking, isAnother { cancelTracking(with: nil) }
        if candidate.isEmphasised != self.candidate?.isEmphasised || self.candidate == nil {
            label.font = candidate.isEmphasised ? Self.emphasisedFont : Self.font
            emphasis.isHidden = !candidate.isEmphasised
        }
        self.candidate = candidate
        label.text = CandidateText.title(for: candidate)
        hold.isEnabled = candidate.isBlockable
        // VoiceOver has read out the word that was here, and a double tap
        // would pick this one. Only while it rests on this cell.
        if isAnother, accessibilityElementIsFocused() {
            UIAccessibility.post(notification: .layoutChanged, argument: self)
        }
    }

    private static let font = UIFont.systemFont(ofSize: 17)
    private static let emphasisedFont = UIFont.systemFont(ofSize: 17, weight: .semibold)

    override func cancelTracking(with event: UIEvent?) {
        super.cancelTracking(with: event)
        isHighlighted = false
        pressIsStale = true
    }

    /// Set when the word changed under a finger, until the next one lands.
    private var pressIsStale = false

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        pressIsStale = false
        return super.beginTracking(touch, with: event)
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            UIView.animate(withDuration: 0.12, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                self.press.alpha = self.isHighlighted ? 1 : 0
            }
        }
    }

    @objc func tapped() {
        guard !pressIsStale, let candidate else { return }
        onTap?(candidate)
    }

    @objc private func held() {
        guard hold.state == .began, !pressIsStale, let candidate else { return }
        onBlock?(candidate)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let shape = CGRect(x: 0, y: strip.topInset, width: bounds.width, height: strip.controlHeight)
        press.frame = shape
        emphasis.frame = shape.insetBy(dx: min(strip.sideAir, bounds.width / 2), dy: 0)
        label.frame = shape.insetBy(dx: min(strip.sideAir + 6, bounds.width / 2), dy: 0)
        for capsule in [press, emphasis] {
            capsule.layer.cornerRadius = min(capsule.bounds.width, capsule.bounds.height) / 2
        }
    }

    // Worked out when VoiceOver asks, not with every letter.
    override var accessibilityLabel: String? {
        get { candidate.map(CandidateText.accessibilityLabel) }
        set {}
    }
    override var accessibilityHint: String? {
        get { candidate?.isEmphasised == true ? "Space applies this word." : nil }
        set {}
    }
    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get {
            guard let candidate, candidate.isBlockable else { return nil }
            return [UIAccessibilityCustomAction(name: TypingCandidate.blockActionName) { [weak self] _ in
                self?.onBlock?(candidate)
                return true
            }]
        }
        set {}
    }
    override func accessibilityActivate() -> Bool {
        guard let candidate else { return false }
        onTap?(candidate)
        return true
    }
}
