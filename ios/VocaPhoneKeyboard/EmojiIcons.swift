import UIKit

/// The pictures on the emoji key and under the emoji page.
///
/// SF Symbols where it has them. It has no open smile, dog's face or fruit, so
/// those three are drawn here, on a 20 pt square.
enum EmojiIcon {
    /// The emoji key's smile: filled in the dark and an outline in the light,
    /// as Apple's is.
    static func smile(filled: Bool, side: CGFloat) -> UIImage {
        draw(side) { context in
            let face = UIBezierPath(ovalIn: CGRect(x: 0.9, y: 0.9, width: 18.2, height: 18.2))
            let eyes = [7.1, 12.9].map { UIBezierPath(ovalIn: CGRect(x: $0 - 1.15, y: 5.7, width: 2.3, height: 3)) }
            let mouth = UIBezierPath()
            mouth.move(to: CGPoint(x: 4.4, y: 10.7))
            mouth.addQuadCurve(to: CGPoint(x: 15.6, y: 10.7), controlPoint: CGPoint(x: 10, y: 12.4))
            mouth.addCurve(to: CGPoint(x: 4.4, y: 10.7), controlPoint1: CGPoint(x: 15.2, y: 18), controlPoint2: CGPoint(x: 4.8, y: 18))
            mouth.close()
            mouth.lineJoinStyle = .round
            if filled {
                UIBezierPath(ovalIn: CGRect(x: 0.2, y: 0.2, width: 19.6, height: 19.6)).fill()
                context.setBlendMode(.clear)
                eyes.forEach { $0.fill() }
                mouth.fill()
                context.setBlendMode(.normal)
            } else {
                face.lineWidth = 1.7
                face.stroke()
                eyes.forEach { $0.fill() }
                mouth.lineWidth = 1.1
                mouth.stroke()
            }
            // Below the teeth: dark in the outline, still open in the filled.
            context.saveGState()
            mouth.addClip()
            if filled {
                // A line short of the lip, so the teeth stand apart from the face.
                let teeth = UIBezierPath()
                teeth.move(to: CGPoint(x: 5.4, y: 12))
                teeth.addQuadCurve(to: CGPoint(x: 14.6, y: 12), controlPoint: CGPoint(x: 10, y: 13.4))
                teeth.addLine(to: CGPoint(x: 14, y: 13.9))
                teeth.addLine(to: CGPoint(x: 6, y: 13.9))
                teeth.close()
                teeth.fill()
            } else {
                UIBezierPath(rect: CGRect(x: 4, y: 13.4, width: 12, height: 5)).fill()
            }
            context.restoreGState()
        }
    }

    static func category(_ category: EmojiCategory, isDark: Bool) -> UIImage? {
        switch category {
        case .recents: symbol("clock")
        case .people: smile(filled: isDark, side: 17.5)
        case .animals: dog
        case .food: apple
        case .activities: symbol("soccerball")
        case .travel: symbol("car.side")
        case .objects: symbol("lightbulb")
        case .symbols: symbol("heart")
        case .flags: symbol("flag")
        }
    }

    private static func symbol(_ name: String) -> UIImage? {
        let size: CGFloat = name == "car.side" ? 14 : 16
        return UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .medium))
    }

    private static var dog: UIImage {
        draw(20) { _ in
            let head = UIBezierPath()
            head.move(to: CGPoint(x: 6, y: 3.2))
            head.addQuadCurve(to: CGPoint(x: 14, y: 3.2), controlPoint: CGPoint(x: 10, y: 1.6))
            head.addCurve(to: CGPoint(x: 10, y: 18), controlPoint1: CGPoint(x: 18, y: 9), controlPoint2: CGPoint(x: 15.6, y: 18))
            head.addCurve(to: CGPoint(x: 6, y: 3.2), controlPoint1: CGPoint(x: 4.4, y: 18), controlPoint2: CGPoint(x: 2, y: 9))
            head.lineWidth = 1.5
            head.stroke()
            for side in [-1.0, 1.0] {
                func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: 10 + side * x, y: y) }
                let ear = UIBezierPath()
                ear.move(to: at(4, 2.6))
                ear.addCurve(to: at(9.6, 9.4), controlPoint1: at(7.4, 1), controlPoint2: at(9.8, 5.4))
                ear.addCurve(to: at(6, 10), controlPoint1: at(9.4, 12.6), controlPoint2: at(7, 12.4))
                ear.addCurve(to: at(4, 2.6), controlPoint1: at(5.4, 7), controlPoint2: at(5, 5))
                ear.fill()
                UIBezierPath(ovalIn: CGRect(x: 10 + side * 2.7 - 1, y: 7, width: 2, height: 2.4)).fill()
            }
            UIBezierPath(ovalIn: CGRect(x: 8.1, y: 11, width: 3.8, height: 2.7)).fill()
            let mouth = UIBezierPath()
            mouth.move(to: CGPoint(x: 7.4, y: 14.6))
            mouth.addQuadCurve(to: CGPoint(x: 12.6, y: 14.6), controlPoint: CGPoint(x: 10, y: 16.6))
            mouth.lineWidth = 1.1
            mouth.lineCapStyle = .round
            mouth.stroke()
        }
    }

    private static var apple: UIImage {
        draw(20) { _ in
            let fruit = UIBezierPath()
            fruit.move(to: CGPoint(x: 10, y: 6.6))
            fruit.addCurve(to: CGPoint(x: 17.6, y: 11), controlPoint1: CGPoint(x: 13, y: 4.6), controlPoint2: CGPoint(x: 17.6, y: 5.8))
            fruit.addCurve(to: CGPoint(x: 10, y: 18), controlPoint1: CGPoint(x: 17.6, y: 16), controlPoint2: CGPoint(x: 14, y: 20.4))
            fruit.addCurve(to: CGPoint(x: 2.4, y: 11), controlPoint1: CGPoint(x: 6, y: 20.4), controlPoint2: CGPoint(x: 2.4, y: 16))
            fruit.addCurve(to: CGPoint(x: 10, y: 6.6), controlPoint1: CGPoint(x: 2.4, y: 5.8), controlPoint2: CGPoint(x: 7, y: 4.6))
            fruit.close()
            fruit.lineWidth = 1.6
            fruit.lineJoinStyle = .round
            fruit.stroke()
            let leaf = UIBezierPath()
            leaf.move(to: CGPoint(x: 10, y: 4.8))
            leaf.addQuadCurve(to: CGPoint(x: 13.8, y: 0.8), controlPoint: CGPoint(x: 10.2, y: 1.2))
            leaf.addQuadCurve(to: CGPoint(x: 10, y: 4.8), controlPoint: CGPoint(x: 13.8, y: 4.6))
            leaf.fill()
        }
    }

    private static func draw(_ side: CGFloat, _ body: (CGContext) -> Void) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image {
            $0.cgContext.scaleBy(x: side / 20, y: side / 20)
            UIColor.black.set()
            body($0.cgContext)
        }.withRenderingMode(.alwaysTemplate)
    }
}
