import UIKit

/// Where Apple's emoji keyboard puts things, in points from the top or the
/// bottom of the letter keys. Measured on an iPhone 14 Pro with iOS 27.3 and an
/// iPhone 17 with iOS 26.5.
struct EmojiPageMetrics: Equatable {
    /// How much taller than the letters keyboard Apple's emoji keyboard is, and
    /// its search. Five points of it are for the apps where iOS draws none of
    /// its own panel above a keyboard's view, so that the field never touches
    /// the edge.
    static let extraHeight: CGFloat = 58
    static let searchField = CGRect(x: 9, y: -94, width: 0, height: 40)
    /// The middle of the categories, above the bottom of the keys.
    static let barMiddle: CGFloat = 17
    /// The middle of the row search finds, above the top of the keys.
    static let resultsMiddle: CGFloat = 29

    var emoji: CGFloat
    /// From one emoji to the next, across and down.
    var pitch: CGSize
    /// Where the rows begin and end.
    var rowsTop: CGFloat
    var rowsBottom: CGFloat
    var hasHeadings: Bool
    var leading: CGFloat
    var betweenSections: CGFloat

    static func resolved(for apple: AppleKeyboard = .current) -> EmojiPageMetrics {
        switch apple {
        case .ios27:
            EmojiPageMetrics(
                emoji: 38, pitch: CGSize(width: 52, height: 52), rowsTop: -52, rowsBottom: 49,
                hasHeadings: false, leading: 6.5, betweenSections: 14
            )
        case .ios26:
            EmojiPageMetrics(
                emoji: 32, pitch: CGSize(width: 46, height: 38.5), rowsTop: -25.5, rowsBottom: 38,
                hasHeadings: true, leading: 3, betweenSections: 14
            )
        }
    }
}

/// The emoji page the smiley key opens, laid out as Apple's emoji keyboard: a
/// search field, rows of emoji that scroll sideways through every category, and
/// below them `ABC`, the categories and Delete. A long press offers an emoji's
/// skin tones.
///
/// Searching, the keys come back below one row of what was found. A keyboard
/// has no keyboard of its own to type into a text field with, so the field is
/// drawn here and the controller hands it what the keys type.
///
/// Its pictures come from ``EmojiRenderer`` and at most ``imageLimit`` of them
/// are kept, so scrolling all of it does not add up.
final class EmojiPageView: UIView {
    var onPick: ((String) -> Void)?
    var onDeleteBegan: (() -> Void)?
    var onDeleteEnded: (() -> Void)?
    /// The finger slid back onto a Delete it still holds.
    var onDeleteResumed: (() -> Void)?
    var onClose: (() -> Void)?
    /// The field was tapped: the page needs the keys.
    var onSearch: (() -> Void)?

    var palette: KeyboardPalette { didSet { if palette != oldValue { applyPalette() } } }
    /// The height of the keys, at the bottom of this view.
    var keysHeight: CGFloat = 0 { didSet { if keysHeight != oldValue { setNeedsLayout() } } }
    /// Letters typed while searching.
    private(set) var query = ""
    private(set) var isSearching = false

    /// About three pages of them, 6 MB.
    private static let imageLimit = 100

    private let metrics: EmojiPageMetrics
    private let renderer: EmojiRenderer
    private let images = NSCache<NSString, UIImage>()
    private var catalog = EmojiCatalog.empty
    private var categories: [(category: EmojiCategory, emoji: [String])] = []
    /// What the rows show: every category, or what was found.
    private(set) var sections: [(category: EmojiCategory, emoji: [String])] = []
    private var recents: [String]
    private let tone: EmojiSkinTone

    let grid: UICollectionView
    private let flow = UICollectionViewFlowLayout()
    let field: EmojiSearchField
    private var headings: [UILabel] = []
    private let bar = UIView()
    let lettersButton = EmojiBarButton()
    /// Not the button's own title, which Button Shapes underlines. Apple's
    /// keys are not.
    private let lettersLabel = UILabel()
    let deleteButton = EmojiBarButton()
    private let tabs = UIStackView()
    private let marker = UIView()
    private(set) var tabButtons: [EmojiCategory: UIButton] = [:]
    private(set) var selected: EmojiCategory?
    private var toneRow: EmojiToneRow?

    init(
        palette: KeyboardPalette,
        recents: [String],
        tone: EmojiSkinTone = KeyboardPreferences.emojiSkinTone,
        metrics: EmojiPageMetrics = .resolved(),
        catalogURL: URL? = EmojiPageView.bundledCatalog,
        renderer: EmojiRenderer = EmojiRenderer()
    ) {
        self.palette = palette
        self.recents = recents
        self.tone = tone
        self.metrics = metrics
        self.renderer = renderer
        flow.scrollDirection = .horizontal
        flow.minimumLineSpacing = 0
        flow.minimumInteritemSpacing = 0
        grid = UICollectionView(frame: .zero, collectionViewLayout: flow)
        field = EmojiSearchField(palette: palette)
        super.init(frame: .zero)
        images.countLimit = Self.imageLimit
        accessibilityIdentifier = "emoji-page"
        configureGrid()
        configureBar()
        field.addAction(UIAction { [weak self] _ in
            guard let self, !isSearching else { return }
            onSearch?()
        }, for: .touchUpInside)
        field.onClear = { [weak self] in self?.search(for: "") }
        addSubview(field)
        applyPalette()
        renderer.loadCatalog(from: catalogURL) { [weak self] in self?.show($0) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    static var bundledCatalog: URL? {
        Bundle(for: EmojiPageView.self).url(forResource: "catalog", withExtension: "tsv")
    }

    /// iOS wants memory back: the pictures on screen stay with their cells.
    func discardImages() { images.removeAllObjects() }

    // MARK: Building

    private func configureGrid() {
        // Clear, but not so clear that iOS drops the touches between pictures.
        backgroundColor = KeyboardStack.touchableClear
        grid.backgroundColor = KeyboardStack.touchableClear
        grid.showsHorizontalScrollIndicator = false
        grid.alwaysBounceHorizontal = true
        grid.contentInsetAdjustmentBehavior = .never
        if #available(iOS 26.0, *) {
            // Made for bars over a scrolling page; here it blurs the first row.
            for edge in [grid.topEdgeEffect, grid.leftEdgeEffect, grid.bottomEdgeEffect, grid.rightEdgeEffect] {
                edge.isHidden = true
            }
        }
        grid.dataSource = self
        grid.delegate = self
        grid.prefetchDataSource = self
        grid.register(EmojiCell.self, forCellWithReuseIdentifier: EmojiCell.identifier)
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held))
        hold.minimumPressDuration = 0.35
        hold.delegate = self
        grid.addGestureRecognizer(hold)
        addSubview(grid)
    }

    private func configureBar() {
        addSubview(bar)
        marker.isUserInteractionEnabled = false
        bar.addSubview(marker)
        lettersLabel.text = KeyLayout.planeTitle(.letters)
        lettersLabel.font = .systemFont(ofSize: 15, weight: metrics.hasHeadings ? .regular : .medium)
        lettersLabel.textAlignment = .center
        lettersLabel.isAccessibilityElement = false
        lettersButton.addSubview(lettersLabel)
        lettersButton.accessibilityLabel = "Letters"
        lettersButton.onPress = { [weak self] in self?.onClose?() }
        bar.addSubview(lettersButton)

        let symbol = UIImage.SymbolConfiguration(pointSize: 18, weight: metrics.hasHeadings ? .regular : .medium)
        deleteButton.setImage(UIImage(systemName: "delete.left", withConfiguration: symbol), for: .normal)
        deleteButton.accessibilityLabel = "Delete"
        deleteButton.onPress = { [weak self] in self?.onDeleteBegan?() }
        deleteButton.onRelease = { [weak self] in self?.onDeleteEnded?() }
        deleteButton.onReturn = { [weak self] in self?.onDeleteResumed?() }
        bar.addSubview(deleteButton)

        tabs.distribution = .fillEqually
        bar.addSubview(tabs)
    }

    private func applyPalette() {
        lettersLabel.textColor = palette.keyForeground
        deleteButton.tintColor = palette.keyForeground
        marker.backgroundColor = palette.isDark ? UIColor(white: 1, alpha: 0.12) : UIColor(white: 0, alpha: 0.08)
        field.palette = palette
        headings.forEach { $0.textColor = palette.keyForeground.withAlphaComponent(0.35) }
        for (category, button) in tabButtons {
            button.setImage(EmojiIcon.category(category, isDark: palette.isDark), for: .normal)
            style(button, isSelected: category == selected)
        }
        closeToneRow()
    }

    func show(_ catalog: EmojiCatalog) {
        self.catalog = catalog
        gatherCategories()
        showSections()
    }

    /// What has been picked since the page opened. Shown as a search begins or
    /// ends, not under a finger that is still picking.
    func update(recents: [String]) {
        guard recents != self.recents else { return }
        self.recents = recents
        if !catalog.sections.isEmpty { gatherCategories() }
    }

    private func gatherCategories() {
        let used = recents.isEmpty ? [] : [(category: EmojiCategory.recents, emoji: recents)]
        categories = used + catalog.sections.map { section in
            (section.category, section.emoji.map { catalog.emoji($0, in: tone) })
        }
        tabs.arrangedSubviews.forEach { $0.removeFromSuperview() }
        tabButtons = [:]
        for (index, section) in categories.enumerated() {
            let button = EmojiBarButton()
            button.accessibilityLabel = section.category.label
            button.onPress = { [weak self] in self?.scroll(toSection: index) }
            tabs.addArrangedSubview(button)
            tabButtons[section.category] = button
        }
        selected = categories.first?.category
        applyPalette()
        setNeedsLayout()
    }

    private func showSections() {
        // Its emoji may not be here any more, however long it is held.
        closeToneRow()
        sections = isSearching ? found : categories
        headings.forEach { $0.removeFromSuperview() }
        headings = !metrics.hasHeadings || isSearching ? [] : sections.map { section in
            let label = UILabel()
            label.font = .systemFont(ofSize: 12, weight: .semibold)
            label.text = section.category.label.uppercased()
            label.textColor = palette.keyForeground.withAlphaComponent(0.35)
            label.isAccessibilityElement = false
            grid.addSubview(label)
            return label
        }
        grid.reloadData()
        grid.contentOffset = .zero
        setNeedsLayout()
    }

    // MARK: Searching

    /// Nothing typed yet offers what is used most, as Apple's does.
    private var found: [(category: EmojiCategory, emoji: [String])] {
        guard query.contains(where: { $0 != " " }) else {
            return categories.first.map { [($0.category, Array($0.emoji.prefix(30)))] } ?? []
        }
        let emoji = catalog.search(query).map { catalog.emoji($0, in: tone) }
        return emoji.isEmpty ? [] : [(.recents, emoji)]
    }

    func beginSearch() {
        guard !isSearching else { return }
        isSearching = true
        query = ""
        field.show("", isEditing: true)
        bar.isHidden = true
        showSections()
    }

    func endSearch() {
        guard isSearching else { return }
        isSearching = false
        query = ""
        field.show("", isEditing: false)
        bar.isHidden = false
        select(categories.first?.category)
        showSections()
    }

    /// `query` without its last word and what follows it. The rest keeps its
    /// spaces as they were typed.
    static func droppingLastWord(of query: String) -> String {
        let word = query.lastIndex { $0 != " " }
        guard let word else { return "" }
        let space = query[...word].lastIndex(of: " ")
        return space.map { String(query[...$0]) } ?? ""
    }

    /// A swiped word starts after a space, whatever was typed before it.
    static func adding(swiped word: String, to query: String) -> String {
        query + (query.isEmpty || query.hasSuffix(" ") ? "" : " ") + word + " "
    }

    func search(for text: String) {
        guard isSearching, text != query else { return }
        query = String(text.prefix(40))
        field.show(query, isEditing: true)
        showSections()
    }

    // MARK: Layout

    /// The touches below the row of results are the keys'.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        super.point(inside: point, with: event) && (!isSearching || point.y < grid.frame.maxY)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > keysHeight else { return }
        let keysTop = bounds.height - keysHeight
        // A phone on its side keeps the height it had, and the page fits in it.
        let isTight = keysTop < -EmojiPageMetrics.searchField.minY
        let inset = EmojiPageMetrics.searchField.minX
        field.frame = CGRect(
            x: inset, y: isTight ? 4 : keysTop + EmojiPageMetrics.searchField.minY,
            width: bounds.width - 2 * inset, height: isTight ? 34 : EmojiPageMetrics.searchField.height
        )
        layoutBar()
        layoutRows(keysTop: keysTop)
    }

    private func layoutBar() {
        let height: CGFloat = 2 * EmojiPageMetrics.barMiddle + 6
        bar.frame = CGRect(
            x: 0, y: bounds.height - EmojiPageMetrics.barMiddle - height / 2, width: bounds.width, height: height
        )
        let side: CGFloat = 50.5
        lettersButton.frame = CGRect(x: 0, y: 0, width: side + 2, height: height)
        lettersLabel.frame = lettersButton.bounds
        deleteButton.frame = CGRect(x: bounds.width - side + 2, y: 0, width: side - 2, height: height)
        tabs.frame = CGRect(x: side, y: 0, width: max(bounds.width - 2 * side, 0), height: height)
        tabs.layoutIfNeeded()
        moveMarker()
    }

    private func layoutRows(keysTop: CGFloat) {
        let area: CGRect, item: CGSize
        if isSearching {
            let height: CGFloat = 41
            area = CGRect(x: 0, y: keysTop - EmojiPageMetrics.resultsMiddle - height / 2, width: bounds.width, height: height)
            item = CGSize(width: 56, height: height)
        } else {
            let heading: CGFloat = metrics.hasHeadings ? 22 : 0
            let top = max(keysTop + metrics.rowsTop, field.frame.maxY + 2 + heading)
            let height = max(bounds.height - metrics.rowsBottom - top, 0)
            let rows = max((height / metrics.pitch.height).rounded(), 2)
            // The headings scroll with the emoji, so they are inside.
            area = CGRect(x: 0, y: top - heading, width: bounds.width, height: height + heading)
            item = CGSize(width: metrics.pitch.width, height: (height / rows * 100).rounded(.down) / 100)
        }
        let inset = UIEdgeInsets(
            top: isSearching || !metrics.hasHeadings ? 0 : 22, left: metrics.leading,
            bottom: 0, right: metrics.betweenSections - metrics.leading
        )
        if grid.frame != area || flow.itemSize != item || flow.sectionInset != inset {
            grid.frame = area
            flow.itemSize = item
            flow.sectionInset = inset
            flow.invalidateLayout()
        }
        guard !headings.isEmpty else { return }
        grid.layoutIfNeeded()
        for (index, label) in headings.enumerated() {
            guard let first = grid.layoutAttributesForItem(at: [index, 0]) else { continue }
            label.sizeToFit()
            // Few recents are narrower than their heading.
            if sections.indices.contains(index + 1), let next = grid.layoutAttributesForItem(at: [index + 1, 0]) {
                label.frame.size.width = min(label.frame.width, next.frame.minX - first.frame.minX - 6)
            }
            label.frame.origin = CGPoint(x: first.frame.minX + 9, y: 11 - label.frame.height / 2)
        }
    }

    // MARK: Categories

    private func scroll(toSection section: Int) {
        guard sections.indices.contains(section) else { return }
        KeyboardHaptics.shared.selectionChanged()
        grid.layoutIfNeeded()
        guard let first = grid.layoutAttributesForItem(at: [section, 0]) else { return }
        let furthest = max(grid.contentSize.width - grid.bounds.width, 0)
        grid.setContentOffset(CGPoint(x: min(first.frame.minX - metrics.leading, furthest), y: 0), animated: false)
        select(sections[section].category)
    }

    private func select(_ category: EmojiCategory?) {
        guard category != selected else { return }
        let before = selected
        selected = category
        for changed in [before, category].compactMap({ $0 }) {
            if let button = tabButtons[changed] { style(button, isSelected: changed == category) }
        }
        moveMarker()
    }

    private func moveMarker() {
        guard let button = selected.flatMap({ tabButtons[$0] }) else { return marker.isHidden = true }
        let side: CGFloat = 30
        marker.isHidden = false
        marker.layer.cornerRadius = side / 2
        marker.bounds.size = CGSize(width: side, height: side)
        marker.center = tabs.convert(button.center, to: bar)
    }

    private func style(_ button: UIButton, isSelected: Bool) {
        let isFaint = !palette.isDark || metrics.hasHeadings
        let faint = palette.keyForeground.withAlphaComponent(metrics.hasHeadings ? 0.5 : 0.7)
        button.tintColor = isFaint && !isSelected ? faint : palette.keyForeground
        button.accessibilityTraits = isSelected ? [.button, .selected] : .button
    }

    // MARK: Pictures

    private func draw(_ emoji: String, then: (@MainActor (UIImage) -> Void)? = nil) {
        if let image = images.object(forKey: emoji as NSString) {
            then?(image)
            return
        }
        let scale = traitCollection.displayScale > 0 ? traitCollection.displayScale : 3
        let side = metrics.emoji / EmojiRenderer.fontScale
        renderer.draw(emoji, pixels: Int((side * scale).rounded())) { [weak self] image in
            guard let image else { return }
            self?.images.setObject(image, forKey: emoji as NSString)
            then?(image)
        }
    }

    // MARK: Skin tones

    @objc private func held(_ hold: UILongPressGestureRecognizer) {
        let point = hold.location(in: self)
        switch hold.state {
        case .began:
            guard let path = grid.indexPathForItem(at: hold.location(in: grid)),
                  let cell = grid.cellForItem(at: path), isShown(at: path)
            else { return }
            let emoji = sections[path.section].emoji[path.item]
            let options = catalog.tones(of: emoji)
            guard !options.isEmpty else { return }
            KeyboardHaptics.shared.selectionChanged()
            let row = EmojiToneRow(options: options, selected: options.firstIndex(of: emoji) ?? 0, palette: palette)
            for (index, option) in options.enumerated() {
                draw(option) { [weak row] in row?.show($0, at: index) }
            }
            row.place(over: cell.convert(cell.bounds, to: self), in: bounds)
            row.beginTracking(at: point.x)
            addSubview(row)
            toneRow = row
        case .changed:
            if toneRow?.track(to: point.x) == true { KeyboardHaptics.shared.selectionChanged() }
        case .ended:
            let picked = toneRow?.picked
            closeToneRow()
            if let picked { onPick?(picked) }
        default:
            closeToneRow()
        }
    }

    private func closeToneRow() {
        toneRow?.removeFromSuperview()
        toneRow = nil
    }

    /// Nobody chose an emoji whose picture is still being drawn.
    private func isShown(at path: IndexPath) -> Bool {
        (grid.cellForItem(at: path) as? EmojiCell).map { $0.picture.image != nil } ?? true
    }

    func hasTones(at path: IndexPath) -> Bool {
        !catalog.tones(of: sections[path.section].emoji[path.item]).isEmpty
    }
}

extension EmojiPageView: UIGestureRecognizerDelegate {
    /// A long press that began would take the touch from the emoji, and one
    /// without tones is typed however long it is held.
    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard gesture is UILongPressGestureRecognizer, gesture.view === grid else { return true }
        return grid.indexPathForItem(at: gesture.location(in: grid)).map(hasTones) ?? false
    }
}

/// A button below the emoji. It acts as the finger lands, as a key does.
final class EmojiBarButton: UIButton {
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    var onReturn: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        addAction(UIAction { [weak self] _ in self?.onPress?() }, for: .touchDown)
        // Sliding off ends a held Delete and sliding back starts its wait
        // again, as on the key.
        addAction(UIAction { [weak self] _ in self?.onReturn?() }, for: .touchDragEnter)
        addAction(
            UIAction { [weak self] _ in self?.onRelease?() },
            for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit]
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// VoiceOver's double tap sends no touch down.
    override func accessibilityActivate() -> Bool {
        onPress?()
        onRelease?()
        return true
    }
}

extension EmojiPageView: UICollectionViewDataSource, UICollectionViewDelegateFlowLayout,
    UICollectionViewDataSourcePrefetching {
    func numberOfSections(in _: UICollectionView) -> Int { sections.count }

    func collectionView(_: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        sections[section].emoji.count
    }

    func collectionView(_ view: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
        let cell = view.dequeueReusableCell(withReuseIdentifier: EmojiCell.identifier, for: path)
        guard let cell = cell as? EmojiCell else { return cell }
        let emoji = sections[path.section].emoji[path.item]
        cell.show(emoji, size: metrics.emoji / EmojiRenderer.fontScale, tones: catalog.tones(of: emoji)) { [weak self] in
            self?.onPick?($0)
        }
        draw(emoji) { [weak cell] in
            // The cell may have moved on to another emoji meanwhile.
            if cell?.emoji == emoji { cell?.picture.image = $0 }
        }
        return cell
    }

    func collectionView(_: UICollectionView, prefetchItemsAt paths: [IndexPath]) {
        for path in paths where sections.indices.contains(path.section) {
            let emoji = sections[path.section].emoji
            if emoji.indices.contains(path.item) { draw(emoji[path.item]) }
        }
    }

    func collectionView(_ view: UICollectionView, didSelectItemAt path: IndexPath) {
        view.deselectItem(at: path, animated: false)
        guard isShown(at: path) || UIAccessibility.isVoiceOverRunning else { return }
        onPick?(sections[path.section].emoji[path.item])
    }

    func scrollViewDidScroll(_: UIScrollView) {
        // A category is the one its leftmost emoji belong to.
        guard !isSearching, grid.isDragging || grid.isDecelerating,
              let first = grid.indexPathsForVisibleItems.map(\.section).min()
        else { return }
        select(sections[first].category)
    }
}

/// The search field, drawn: Apple's pill, its magnifying glass and grey words,
/// and a cursor while the keys type into it.
final class EmojiSearchField: UIControl {
    var onClear: (() -> Void)?
    var palette: KeyboardPalette { didSet { applyPalette() } }

    private let glass = UIImageView()
    let label = UILabel()
    private let cursor = UIView()
    private let clear = UIButton(type: .custom)
    private var text = ""

    init(palette: KeyboardPalette) {
        self.palette = palette
        super.init(frame: .zero)
        let configuration = UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
        glass.image = UIImage(systemName: "magnifyingglass", withConfiguration: configuration)
        glass.contentMode = .center
        label.font = .systemFont(ofSize: 17)
        label.lineBreakMode = .byTruncatingHead
        cursor.backgroundColor = .systemBlue
        cursor.layer.cornerRadius = 1
        clear.setImage(UIImage(systemName: "xmark.circle.fill", withConfiguration: configuration), for: .normal)
        clear.accessibilityLabel = "Clear text"
        clear.addAction(UIAction { [weak self] _ in self?.onClear?() }, for: .touchUpInside)
        for view in [glass, label, cursor] {
            view.isUserInteractionEnabled = false
            addSubview(view)
        }
        addSubview(clear)
        layer.cornerCurve = .continuous
        isAccessibilityElement = true
        accessibilityTraits = .searchField
        accessibilityLabel = "Search Emoji"
        show("", isEditing: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ text: String, isEditing: Bool) {
        self.text = text
        label.text = text.isEmpty ? "Search Emoji" : text
        accessibilityValue = text
        clear.isHidden = text.isEmpty
        // The field is one element to VoiceOver, so the button in it is not.
        accessibilityCustomActions = text.isEmpty ? [] : [
            UIAccessibilityCustomAction(name: "Clear text") { [weak self] _ in
                self?.onClear?()
                return true
            },
        ]
        cursor.isHidden = !isEditing
        cursor.layer.removeAllAnimations()
        if isEditing {
            let blink = CAKeyframeAnimation(keyPath: "opacity")
            blink.values = [1, 1, 0, 0, 1]
            blink.keyTimes = [0, 0.5, 0.6, 0.9, 1]
            blink.duration = 1
            blink.repeatCount = .infinity
            blink.isRemovedOnCompletion = false
            cursor.layer.add(blink, forKey: "blink")
        }
        applyPalette()
        setNeedsLayout()
    }

    private func applyPalette() {
        backgroundColor = palette.isDark ? UIColor(white: 1, alpha: 0.11) : UIColor(white: 1, alpha: 0.46)
        let faint = palette.isDark ? UIColor(white: 0.6, alpha: 1) : UIColor(red: 0.55, green: 0.55, blue: 0.57, alpha: 1)
        glass.tintColor = faint
        clear.tintColor = palette.isDark ? UIColor(white: 0.5, alpha: 1) : UIColor(white: 0.74, alpha: 1)
        label.textColor = text.isEmpty ? faint : palette.keyForeground
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        glass.frame = CGRect(x: 6, y: 0, width: 31, height: bounds.height)
        clear.frame = CGRect(x: bounds.width - 40, y: 0, width: 40, height: bounds.height)
        let start: CGFloat = 37, room = clear.frame.minX - start - 4
        label.frame = CGRect(x: start, y: 0, width: room, height: bounds.height)
        let width = text.isEmpty ? 0 : min(label.intrinsicContentSize.width, room)
        cursor.frame = CGRect(x: start + width, y: (bounds.height - 22) / 2, width: 2, height: 22)
    }
}

final class EmojiCell: UICollectionViewCell {
    static let identifier = "emoji"
    let picture = UIImageView()
    private(set) var emoji = ""
    private var size: CGFloat = 0
    private var pick: ((String) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        picture.contentMode = .scaleAspectFit
        contentView.addSubview(picture)
        isAccessibilityElement = true
        accessibilityTraits = .keyboardKey
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ emoji: String, size: CGFloat, tones: [String], pick: @escaping (String) -> Void) {
        self.emoji = emoji
        self.size = size
        self.pick = pick
        picture.image = nil
        accessibilityLabel = emoji
        // VoiceOver takes the long press for itself, so the tones are actions.
        accessibilityCustomActions = tones.filter { $0 != emoji }.map { tone in
            UIAccessibilityCustomAction(name: tone) { [weak self] _ in
                self?.pick?(tone)
                return true
            }
        }
        setNeedsLayout()
    }

    override var isHighlighted: Bool {
        didSet { picture.alpha = isHighlighted ? 0.5 : 1 }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        picture.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        picture.center = CGPoint(x: contentView.bounds.midX, y: contentView.bounds.midY)
    }
}

/// An emoji's skin tones, over the emoji that is held. The finger slides to one
/// and lifts.
final class EmojiToneRow: UIView {
    private static let cell = CGSize(width: 44, height: 46)
    private static let padding: CGFloat = 5

    private let options: [String]
    private var pictures: [UIImageView] = []
    private let highlight = UIView()
    private(set) var index: Int
    private var startX: CGFloat?

    var picked: String { options[index] }

    init(options: [String], selected: Int, palette: KeyboardPalette) {
        self.options = options
        index = selected
        super.init(frame: CGRect(
            x: 0, y: 0,
            width: CGFloat(options.count) * Self.cell.width + 2 * Self.padding,
            height: Self.cell.height + 2 * Self.padding
        ))
        isUserInteractionEnabled = false
        backgroundColor = palette.raisedKey
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.22
        layer.shadowRadius = 5
        layer.shadowOffset = CGSize(width: 0, height: 3)
        highlight.backgroundColor = palette.accentHighlight
        highlight.layer.cornerRadius = 8
        highlight.layer.cornerCurve = .continuous
        highlight.frame = frame(of: index)
        addSubview(highlight)
        for option in options.indices {
            let picture = UIImageView(frame: frame(of: option).insetBy(dx: 3, dy: 4))
            picture.contentMode = .scaleAspectFit
            addSubview(picture)
            pictures.append(picture)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func frame(of option: Int) -> CGRect {
        CGRect(
            x: Self.padding + CGFloat(option) * Self.cell.width, y: Self.padding,
            width: Self.cell.width, height: Self.cell.height
        )
    }

    func show(_ image: UIImage, at option: Int) { pictures[option].image = image }

    /// Above the emoji, over the search field when it is in the first row, with
    /// the option already chosen under the finger where there is room.
    func place(over cell: CGRect, in area: CGRect) {
        let wanted = cell.midX - Self.padding - (CGFloat(index) + 0.5) * Self.cell.width
        frame.origin = CGPoint(
            x: min(max(wanted, area.minX + 4), max(area.maxX - frame.width - 4, area.minX + 4)),
            y: max(cell.minY - frame.height, area.minY)
        )
    }

    func beginTracking(at x: CGFloat) { startX = x }

    /// Whether the choice changed. A held finger is never quite still, so
    /// nothing does until it has moved a little.
    func track(to x: CGFloat) -> Bool {
        if let startX {
            guard abs(x - startX) >= KeyAlternativesView.movementSlop else { return false }
            self.startX = nil
        }
        let raw = Int(((x - frame.minX - Self.padding) / Self.cell.width).rounded(.down))
        let wanted = min(max(raw, 0), options.count - 1)
        guard wanted != index else { return false }
        index = wanted
        highlight.frame = frame(of: wanted)
        return true
    }
}
