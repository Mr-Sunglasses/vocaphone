import CoreText
import UIKit

/// Draws emoji without leaving them in memory.
///
/// Core Text keeps a decoded copy of every emoji it has drawn in the system's
/// font, for as long as the process lives: about 48 KB each at this size, so
/// scrolling the page once cost 88 MB, more than a keyboard is allowed. iOS
/// ended it, and the first emoji panel was removed for that.
///
/// The copy belongs to the font. So this draws with a font of its own, made
/// from the system emoji font's file and replaced every ``emojiPerFont``
/// emoji, and the copies go with it: about nothing for the same scroll, and
/// the same pictures to the pixel (iOS 26.5, all 3,781 in the catalog).
///
/// All of it runs on one background queue, which is what makes the font safe
/// to keep in a `Sendable` class.
final class EmojiRenderer: @unchecked Sendable {
    private static let emojiPerFont = 60
    /// Drawing in the system's font costs a third of the memory at this size.
    private static let largestSystemPixels = 80
    /// The emoji's own size within its picture. Its glyph is wider than its
    /// size says, so the rest is room for that.
    static let fontScale: CGFloat = 0.84

    private let queue = DispatchQueue(label: "com.vocahq.vocaphone.emoji", qos: .userInitiated)
    private let fontURL: URL?
    private var font: CTFont?
    private var fontPixels = 0
    private var drawn = 0

    init(fontURL: URL? = EmojiRenderer.systemFontURL) {
        self.fontURL = fontURL
    }

    static let systemFontURL: URL? = {
        let font = CTFontCreateWithName("AppleColorEmoji" as CFString, 16, nil)
        return CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL
    }()

    /// Whether the font's file could be opened. When it cannot, the system's
    /// font draws instead, smaller.
    private(set) lazy var usesOwnFont = makeOwnFont(pixels: 16) != nil

    func draw(_ emoji: String, pixels: Int, completion: @escaping @MainActor (UIImage?) -> Void) {
        queue.async { [weak self] in
            let image = self?.image(of: emoji, pixels: pixels)
            DispatchQueue.main.async { completion(image) }
        }
    }

    /// The catalog, less what this iOS has no picture for: the list is newer
    /// than some of the phones that read it.
    func loadCatalog(from url: URL?, completion: @escaping @MainActor (EmojiCatalog) -> Void) {
        queue.async { [weak self] in
            guard let self, let url, let tsv = try? String(contentsOf: url, encoding: .utf8) else { return }
            let catalog = EmojiCatalog(tsv: tsv, isShown: canDraw)
            DispatchQueue.main.async { completion(catalog) }
        }
    }

    // MARK: On the queue. Not private, so a test can draw without one.

    func image(of emoji: String, pixels: Int) -> UIImage? {
        let pixels = usesOwnFont ? pixels : min(pixels, Self.largestSystemPixels)
        let font = currentFont(pixels: pixels)
        drawn += 1
        guard let context = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        let line = Self.line(emoji, font)
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        let side = CGFloat(pixels)
        context.textPosition = CGPoint(x: (side - width) / 2, y: (side - ascent - descent) / 2 + descent)
        CTLineDraw(line, context)
        return context.makeImage().map { UIImage(cgImage: $0) }
    }

    /// One picture, from the emoji font. A sequence this iOS does not know
    /// comes out as the several emoji it is made of, and an emoji it does not
    /// know from another font altogether.
    func canDraw(_ emoji: String) -> Bool {
        let font = currentFont(pixels: 16)
        let runs = CTLineGetGlyphRuns(Self.line(emoji, font)) as? [CTRun] ?? []
        guard runs.count == 1, CTRunGetGlyphCount(runs[0]) == 1 else { return false }
        var glyph = CGGlyph(0)
        CTRunGetGlyphs(runs[0], CFRange(location: 0, length: 1), &glyph)
        let attributes = CTRunGetAttributes(runs[0]) as NSDictionary
        guard glyph != 0, let used = attributes[kCTFontAttributeName] else { return false }
        return CTFontCopyPostScriptName(used as! CTFont) == CTFontCopyPostScriptName(font)
    }

    private static func line(_ emoji: String, _ font: CTFont) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(
            string: emoji, attributes: [kCTFontAttributeName as NSAttributedString.Key: font]
        ))
    }

    private func currentFont(pixels: Int) -> CTFont {
        if let font, fontPixels == pixels, drawn < Self.emojiPerFont { return font }
        let made = usesOwnFont ? makeOwnFont(pixels: pixels) : nil
        let new = made
            ?? CTFontCreateWithName("AppleColorEmoji" as CFString, CGFloat(pixels) * Self.fontScale, nil)
        font = new
        fontPixels = pixels
        drawn = 0
        return new
    }

    private func makeOwnFont(pixels: Int) -> CTFont? {
        guard let fontURL,
              let provider = CGDataProvider(url: fontURL as CFURL),
              let file = CGFont(provider)
        else { return nil }
        return CTFontCreateWithGraphicsFont(file, CGFloat(pixels) * Self.fontScale, nil, nil)
    }
}
