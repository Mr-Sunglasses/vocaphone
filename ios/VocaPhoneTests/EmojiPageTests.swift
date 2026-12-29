import Testing
import UIKit

/// The emoji key's page: what it draws, what it costs, and what it types.
@MainActor
@Suite(.serialized)
struct EmojiPageTests {
    /// As the keyboard shows it: 205 pt of keys, and what Apple has above them.
    private static func makePage(
        width: CGFloat = 393, keys: CGFloat = 205, above: CGFloat = 97, dark: Bool = false, recents: [String] = [],
        tone: EmojiSkinTone = .none, apple: AppleKeyboard = .ios27
    ) async throws -> (UIWindow, EmojiPageView) {
        let page = EmojiPageView(
            palette: KeyboardPalette(isDark: dark), recents: recents, tone: tone, metrics: .resolved(for: apple),
            catalogURL: EmojiCatalogTests.file
        )
        page.keysHeight = keys
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: keys + above + 8))
        window.backgroundColor = dark ? UIColor(white: 0.125, alpha: 1) : UIColor(red: 0.886, green: 0.89, blue: 0.91, alpha: 1)
        page.frame = CGRect(x: 0, y: 8, width: width, height: keys + above)
        window.addSubview(page)
        window.isHidden = false
        try await wait { !page.sections.isEmpty }
        page.layoutIfNeeded()
        return (window, page)
    }

    private static func wait(_ done: () -> Bool) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(done())
    }

    private static func cells(_ page: EmojiPageView) -> [EmojiCell] {
        page.grid.layoutIfNeeded()
        return page.grid.visibleCells.compactMap { $0 as? EmojiCell }
    }

    @Test func aPickIsTheEmojiUnderTheFinger() async throws {
        let (window, page) = try await Self.makePage(recents: ["🐻"], tone: .dark)
        defer { window.isHidden = true }
        var picked: [String] = []
        page.onPick = { picked.append($0) }
        #expect(page.sections.first?.emoji == ["🐻"] && page.selected == .recents)
        try await Self.wait { Self.cells(page).allSatisfy { $0.picture.image != nil } }
        // One still being drawn is not a pick.
        let first = try #require(page.grid.cellForItem(at: [0, 0]) as? EmojiCell), image = first.picture.image
        first.picture.image = nil
        page.collectionView(page.grid, didSelectItemAt: [0, 0])
        #expect(picked.isEmpty)
        first.picture.image = image
        page.collectionView(page.grid, didSelectItemAt: [0, 0])
        page.collectionView(page.grid, didSelectItemAt: [1, 0])
        // Shown in the tone from Settings, so that is what it types.
        let people = try #require(page.sections.firstIndex { $0.category == .people })
        let wave = try #require(page.sections[people].emoji.firstIndex(of: "👋🏿"))
        page.collectionView(page.grid, didSelectItemAt: [people, wave])
        #expect(picked == ["🐻", page.sections[1].emoji[0], "👋🏿"])
    }

    @Test(arguments: [(320, 205, 97), (393, 205, 97), (440, 210, 97), (393, 260, 97), (852, 150, 50)] as [(CGFloat, CGFloat, CGFloat)],
          AppleKeyboard.allCases)
    func everyCategoryIsReachableAndNothingOverlaps(size: (CGFloat, CGFloat, CGFloat), apple: AppleKeyboard) async throws {
        let (window, page) = try await Self.makePage(width: size.0, keys: size.1, above: size.2, apple: apple)
        defer { window.isHidden = true }
        #expect(page.tabButtons.count == 8, "no tab for recents nobody has")
        for section in page.sections {
            let button = try #require(page.tabButtons[section.category])
            #expect(button.image(for: .normal) != nil, "\(section.category)")
            button.sendActions(for: .touchDown)
            #expect(page.selected == section.category)
            #expect(Self.cells(page).contains { $0.emoji == section.emoji[0] }, "\(section.category)")
        }
        let frames = Self.cells(page).map(\.frame)
        #expect(frames.allSatisfy { $0.height >= 33 && $0.width >= 44 && $0.maxY <= page.grid.bounds.height + 0.5 }, "\(frames[0])")
        #expect(page.field.frame.minY >= 2 && page.field.frame.maxY <= page.grid.frame.minY)
        #expect(page.grid.frame.maxY <= page.bounds.height - 34)
    }

    /// Apple's on an iPhone 14 Pro, iOS 27.3: four rows, 52 pt apart, their
    /// middles 26 pt above the top of the keys and then below it.
    @Test func theRowsAreWhereApplesAre() async throws {
        let (window, page) = try await Self.makePage()
        defer { window.isHidden = true }
        let cells = Self.cells(page).map { $0.convert($0.bounds, to: page) }
        let first = cells.filter { $0.minX < 20 }.map(\.midY).sorted()
        #expect(first.count == 4)
        for (middle, apple) in zip(first, [71.0, 123, 175, 227]) { #expect(abs(middle - apple) < 1, "\(first)") }
        #expect(abs((cells.map(\.midX).min() ?? 0) - 32.5) < 1)
        #expect(page.field.frame == CGRect(x: 9, y: 3, width: 375, height: 40))
    }

    @Test func searchingShowsOneRowAndLeavesTheKeysTheirTouches() async throws {
        let (window, page) = try await Self.makePage(recents: ["🐻"])
        defer { window.isHidden = true }
        var asked = 0
        page.onSearch = { asked += 1 }
        page.field.sendActions(for: .touchUpInside)
        #expect(asked == 1)
        page.beginSearch()
        page.layoutIfNeeded()
        #expect(page.sections.map(\.emoji) == [["🐻"]], "what is used most, until something is typed")
        page.search(for: "pizza")
        page.layoutIfNeeded()
        #expect(page.sections.first?.emoji.first == "🍕" && page.field.label.text == "pizza")
        #expect(Self.cells(page).contains { $0.emoji == "🍕" })
        let keysTop = page.bounds.height - page.keysHeight
        #expect(page.grid.frame.maxY < keysTop && page.grid.frame.minY > page.field.frame.maxY)
        #expect(page.point(inside: CGPoint(x: 100, y: keysTop - 20), with: nil))
        #expect(!page.point(inside: CGPoint(x: 100, y: keysTop + 5), with: nil))
        // VoiceOver's way to the clear button, which is inside the field.
        var cleared = 0
        page.field.onClear = { cleared += 1 }
        let action = try #require(page.field.accessibilityCustomActions?.first)
        #expect(action.actionHandler?(action) == true && cleared == 1)
        page.search(for: "qqqq")
        #expect(page.sections.isEmpty)
        page.endSearch()
        page.layoutIfNeeded()
        #expect(page.query.isEmpty && page.sections.count == 9 && page.field.label.text == "Search Emoji")
        #expect(page.point(inside: CGPoint(x: 100, y: keysTop + 5), with: nil))
    }

    /// Apple's own keys act as the finger lands; VoiceOver never lands one.
    @Test func theBarAnswersFingersAndVoiceOver() async throws {
        let (window, page) = try await Self.makePage()
        defer { window.isHidden = true }
        var heard: [String] = []
        page.onClose = { heard.append("close") }
        page.onDeleteBegan = { heard.append("began") }
        page.onDeleteEnded = { heard.append("ended") }
        page.deleteButton.sendActions(for: .touchDown)
        page.deleteButton.sendActions(for: .touchDragExit)
        #expect(heard == ["began", "ended"], "sliding off a held Delete stops it")
        page.onDeleteResumed = { heard.append("resumed") }
        page.deleteButton.sendActions(for: .touchDragEnter)
        #expect(heard == ["began", "ended", "resumed"], "and sliding back goes on")
        heard = []
        #expect(page.deleteButton.accessibilityActivate() && page.lettersButton.accessibilityActivate())
        #expect(heard == ["began", "ended", "close"])
        #expect(page.tabButtons[.flags]?.accessibilityActivate() == true && page.selected == .flags)
    }

    /// Only an emoji with tones gives its touch to the long press.
    @Test func anEmojiWithoutTonesIsTypedHoweverLongItIsHeld() async throws {
        let (window, page) = try await Self.makePage()
        defer { window.isHidden = true }
        let people = try #require(page.sections.firstIndex { $0.category == .people })
        let emoji = page.sections[people].emoji
        let grin = try #require(emoji.firstIndex(of: "😀")), wave = try #require(emoji.firstIndex(of: "👋"))
        #expect(!page.hasTones(at: [people, grin]) && page.hasTones(at: [people, wave]))
        let hold = try #require(page.grid.gestureRecognizers?.first { $0.delegate === page })
        #expect(hold is UILongPressGestureRecognizer)
    }

    @Test func aPickIsAmongTheRecentsOnceSearchingStarts() async throws {
        let (window, page) = try await Self.makePage()
        defer { window.isHidden = true }
        #expect(page.tabButtons[.recents] == nil)
        page.update(recents: ["🍕"])
        #expect(page.sections.count == 8, "nothing moves while the page is in use")
        page.beginSearch()
        #expect(page.sections.map(\.emoji) == [["🍕"]])
        page.endSearch()
        #expect(page.sections.count == 9 && page.selected == .recents && page.tabButtons[.recents] != nil)
    }

    @Test func aSearchIsEditedAWordAtATime() {
        #expect(EmojiPageView.droppingLastWord(of: "red  broken heart") == "red  broken ")
        #expect(EmojiPageView.droppingLastWord(of: "red  broken ") == "red  ")
        #expect(EmojiPageView.droppingLastWord(of: "red") == "" && EmojiPageView.droppingLastWord(of: "  ") == "")
        #expect(EmojiPageView.adding(swiped: "heart", to: "red") == "red heart ")
        #expect(EmojiPageView.adding(swiped: "heart", to: "red ") == "red heart ")
        #expect(EmojiPageView.adding(swiped: "heart", to: "") == "heart ")
    }

    @Test func aToneRowFollowsTheFinger() {
        let row = EmojiToneRow(
            options: ["👍", "👍🏻", "👍🏼", "👍🏽", "👍🏾", "👍🏿"], selected: 0, palette: KeyboardPalette(isDark: false)
        )
        let area = CGRect(x: 0, y: 0, width: 402, height: 170)
        row.place(over: CGRect(x: 356, y: 0, width: 44, height: 42), in: area)
        #expect(row.frame.maxX <= 402 && row.frame.minY >= -44)
        row.beginTracking(at: 378)
        #expect(!row.track(to: 381) && row.picked == "👍", "a breath is not a choice")
        #expect(row.track(to: 340) && row.picked != "👍")
        _ = row.track(to: 0)
        #expect(row.picked == "👍")
        _ = row.track(to: 402)
        #expect(row.picked == "👍🏿")
    }

    // MARK: Drawing

    private static func alpha(_ image: UIImage) -> (isBlank: Bool, touchesEdge: Bool) {
        guard let image = image.cgImage, let data = image.dataProvider?.data as Data? else { return (true, false) }
        var blank = true, edge = false
        for y in 0..<image.height {
            for x in 0..<image.width where data[y * image.bytesPerRow + x * 4 + 3] > 40 {
                blank = false
                if x == 0 || y == 0 || x == image.width - 1 || y == image.height - 1 { edge = true }
            }
        }
        return (blank, edge)
    }

    /// The first emoji panel grew the keyboard by 88 MB when all of it was
    /// scrolled, and iOS ended it. The whole list, drawn, must not add up.
    @Test func drawingEveryEmojiLeavesNoMemoryBehind() throws {
        let renderer = EmojiRenderer()
        #expect(renderer.usesOwnFont)
        let all = EmojiCatalog(
            tsv: try String(contentsOf: EmojiCatalogTests.file, encoding: .utf8), isShown: renderer.canDraw
        ).sections.flatMap(\.emoji)
        #expect(all.count > 1_700)
        _ = renderer.image(of: "😀", pixels: 120)
        // Other suites run in this process and use memory of their own, so one
        // quiet pass is enough. Copies that stayed would show in every pass:
        // each one draws with new fonts.
        var grown: [Double] = []
        while grown.count < 5, grown.allSatisfy({ $0 >= 12 }) {
            let before = footprint()
            for emoji in all { autoreleasepool { _ = renderer.image(of: emoji, pixels: 120) } }
            grown.append(footprint() - before)
        }
        #expect(grown.contains { $0 < 12 }, "\(grown) MB for \(all.count) emoji")
    }

    @Test func picturesAreWholeInEitherFont() throws {
        for renderer in [EmojiRenderer(), EmojiRenderer(fontURL: nil)] {
            for emoji in ["😀", "👋🏽", "👨‍👩‍👧‍👦", "🏳️‍🌈", "🇮🇳", "#️⃣", "❤️", "🫠"] {
                #expect(renderer.canDraw(emoji), "\(emoji)")
                let drawn = Self.alpha(try #require(renderer.image(of: emoji, pixels: 120)))
                #expect(!drawn.isBlank && !drawn.touchesEdge, "\(emoji)")
            }
        }
        #expect(!EmojiRenderer(fontURL: nil).usesOwnFont)
    }

    /// The list is newer than some of the phones that read it.
    @Test func whatThisIOSCannotDrawIsLeftOut() {
        let renderer = EmojiRenderer()
        for text in ["\u{1FAFF}", "😀\u{200D}🚗", "a"] { #expect(!renderer.canDraw(text), "\(text)") }
    }

    private func footprint() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return Double(info.phys_footprint) / 1_048_576
    }

    /// At the sizes the page draws, iOS 26's and iOS 27's at 3x. (Half of 🫡's
    /// face is missing inside its picture: Apple draws it so.)
    @Test(arguments: [114, 136])
    func noPictureIsCutOffAtItsEdge(pixels: Int) throws {
        let renderer = EmojiRenderer()
        let catalog = EmojiCatalog(tsv: try String(contentsOf: EmojiCatalogTests.file, encoding: .utf8), isShown: renderer.canDraw)
        var cut: [String] = []
        for emoji in catalog.sections.flatMap(\.emoji) {
            let image = try #require(renderer.image(of: emoji, pixels: pixels)?.cgImage)
            let data = try #require(image.dataProvider?.data as Data?)
            func alpha(_ x: Int, _ y: Int) -> UInt8 { data[y * image.bytesPerRow + x * 4 + 3] }
            let side = 0..<pixels, last = pixels - 1
            let edges = [
                side.count { alpha(0, $0) > 128 }, side.count { alpha(last, $0) > 128 },
                side.count { alpha($0, 0) > 128 }, side.count { alpha($0, last) > 128 },
            ]
            if edges.contains(where: { $0 > pixels / 16 }) { cut.append("\(emoji) \(edges)") }
        }
        #expect(cut.isEmpty, "\(cut.count): \(cut.joined(separator: ", "))")
    }

    /// `TEST_RUNNER_VOCAPHONE_SHOTS=<folder>` writes the page as pictures.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["VOCAPHONE_SHOTS"] != nil))
    func screenshots() async throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["VOCAPHONE_SHOTS"] ?? "")
        let recents = ["💸", "😄", "🤝", "🥹", "♥️", "🦅", "🐃", "😞", "😭", "😂"]
        for (name, width, keys, above, dark, apple, query) in [
            ("light", 393, 205, 97, false, .ios27, nil), ("dark", 393, 205, 97, true, .ios27, nil),
            ("26", 402, 205, 97, false, .ios26, nil), ("landscape", 852, 150, 50, true, .ios27, nil),
            ("search", 393, 205, 97, false, .ios27, "hea"), ("search-dark", 393, 205, 97, true, .ios27, ""),
        ] as [(String, CGFloat, CGFloat, CGFloat, Bool, AppleKeyboard, String?)] {
            let (window, page) = try await Self.makePage(
                width: width, keys: keys, above: above, dark: dark, recents: recents, apple: apple
            )
            if let query {
                page.beginSearch()
                page.search(for: query)
                page.layoutIfNeeded()
            }
            try await Self.wait { Self.cells(page).allSatisfy { $0.picture.image != nil } }
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { window.layer.render(in: $0.cgContext) }
            try image.pngData()?.write(to: folder.appendingPathComponent("emoji-\(name).png"))
            window.isHidden = true
        }
    }
}
