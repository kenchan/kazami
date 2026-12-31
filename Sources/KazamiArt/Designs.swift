import CoreGraphics

private func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

private func polygon(_ points: [(CGFloat, CGFloat)]) -> CGMutablePath {
    let p = CGMutablePath()
    p.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
    p.closeSubpath()
    return p
}

private func fill(_ ctx: CGContext, _ path: CGPath, _ color: CGColor) {
    ctx.addPath(path)
    ctx.setFillColor(color)
    ctx.fillPath()
}

private let down = CGVector(dx: 0, dy: -1)

public extension CharacterDesign {
    static let all: [CharacterDesign] = [jet, paperPlane, orb, formation, helmet]

    static func named(_ id: String?) -> CharacterDesign {
        all.first { $0.id == id } ?? orb
    }

    static let jet: CharacterDesign = {
        @Sendable func kazami(_ side: CGFloat) -> CGMutablePath {
            let root = 50 + side * 14, tip = 50 + side * 46
            let p = CGMutablePath()
            p.move(to: CGPoint(x: root, y: 55))
            p.addLine(to: CGPoint(x: tip, y: 45))
            p.addQuadCurve(to: CGPoint(x: tip - side * 2, y: 38), control: CGPoint(x: tip + side * 2, y: 40))
            p.addLine(to: CGPoint(x: root, y: 40))
            p.closeSubpath()
            return p
        }
        @Sendable func fin() -> CGMutablePath {
            let p = CGMutablePath()
            p.move(to: CGPoint(x: 46, y: 62))
            p.addLine(to: CGPoint(x: 48.5, y: 83))
            p.addQuadCurve(to: CGPoint(x: 51.5, y: 83), control: CGPoint(x: 50, y: 85))
            p.addLine(to: CGPoint(x: 54, y: 62))
            p.closeSubpath()
            return p
        }
        let body = CGRect(x: 30, y: 30, width: 40, height: 38)
        return CharacterDesign(
            id: "jet", title: "A. まるいジェット", name: "A. Round jet",
            concept: "正面を向いた小さなジェット機。操縦席の窓が目。翼端のオレンジが僚機の目印",
            background: [rgb(0x5DA8FF), rgb(0x1A3385)],
            base: Palette(body: rgb(0xF7FAFF), shade: rgb(0xC5D3EC), accent: rgb(0xFF8C38), ink: rgb(0x172147)),
            decorateBackground: { ctx in
                ctx.translateBy(x: 27, y: 75)
                ctx.scaleBy(x: 0.15, y: 0.15)
                ctx.translateBy(x: -50, y: -50)
                let s = CGMutablePath()
                s.addPath(kazami(-1)); s.addPath(kazami(1)); s.addPath(fin()); s.addEllipse(in: body)
                fill(ctx, s, CGColor(gray: 1, alpha: 0.35))
            },
            drawFigure: { ctx, p in
                fill(ctx, kazami(-1), p.shade)
                fill(ctx, kazami(1), p.shade)
                fill(ctx, fin(), p.shade)
                for side: CGFloat in [-1, 1] {
                    let tip = 50 + side * 46
                    let stripe = CGMutablePath()
                    stripe.move(to: CGPoint(x: tip - side * 9, y: 46.8))
                    stripe.addLine(to: CGPoint(x: tip, y: 45))
                    stripe.addQuadCurve(to: CGPoint(x: tip - side * 2, y: 38), control: CGPoint(x: tip + side * 2, y: 40))
                    stripe.addLine(to: CGPoint(x: tip - side * 10, y: 38.6))
                    stripe.closeSubpath()
                    fill(ctx, stripe, p.accent)
                }
                fill(ctx, CGPath(roundedRect: CGRect(x: 47.6, y: 74, width: 4.8, height: 8), cornerWidth: 2, cornerHeight: 2, transform: nil), p.accent)
                fill(ctx, CGPath(ellipseIn: body, transform: nil), p.body)
                fill(ctx, CGPath(ellipseIn: CGRect(x: 33, y: 30, width: 34, height: 10), transform: nil), p.shade)
                fill(ctx, CGPath(ellipseIn: CGRect(x: 44, y: 31.5, width: 12, height: 5), transform: nil), p.ink.copy(alpha: 0.25)!)
            },
            silhouette: {
                let s = CGMutablePath()
                s.addPath(kazami(-1)); s.addPath(kazami(1)); s.addPath(fin()); s.addEllipse(in: body)
                return s
            },
            eyes: [CGPoint(x: 42.5, y: 52), CGPoint(x: 57.5, y: 52)], eyeSize: CGSize(width: 8, height: 9.5),
            trails: [(CGPoint(x: 36, y: 30), down), (CGPoint(x: 64, y: 30), down)],
            alertCenter: CGPoint(x: 84, y: 84))
    }()

    static let paperPlane: CharacterDesign = {
        let upper = polygon([(10, 54), (90, 72), (44, 42)])
        let lower = polygon([(44, 42), (90, 72), (34, 18)])
        return CharacterDesign(
            id: "paper", title: "B. 紙ひこうき", name: "B. Paper plane",
            concept: "折り紙の紙ひこうき。軽くて身近な道具感。夜空を一緒に飛ぶ相棒",
            background: [rgb(0x34307A), rgb(0x121239)],
            base: Palette(body: rgb(0xFFFFFF), shade: rgb(0xD9DBF2), accent: rgb(0xFF9447), ink: rgb(0x1B1A47)),
            decorateBackground: { ctx in
                for (x, y, r) in [(22.0, 78.0, 0.9), (70.0, 82.0, 1.2), (80.0, 26.0, 0.8), (18.0, 30.0, 1.0), (56.0, 20.0, 0.7)] {
                    fill(ctx, CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2), transform: nil), CGColor(gray: 1, alpha: 0.7))
                }
            },
            drawFigure: { ctx, p in
                fill(ctx, lower, p.accent)
                fill(ctx, upper, p.body)
                ctx.setStrokeColor(p.shade)
                ctx.setLineWidth(1.2)
                ctx.move(to: CGPoint(x: 44, y: 42))
                ctx.addLine(to: CGPoint(x: 90, y: 72))
                ctx.strokePath()
            },
            silhouette: {
                let s = CGMutablePath()
                s.addPath(upper); s.addPath(lower)
                return s
            },
            eyes: [CGPoint(x: 45, y: 54), CGPoint(x: 56, y: 57)], eyeSize: CGSize(width: 5.5, height: 6.5),
            trails: [(CGPoint(x: 12, y: 48), CGVector(dx: -0.6, dy: -0.8)), (CGPoint(x: 30, y: 20), CGVector(dx: -0.6, dy: -0.8))],
            alertCenter: CGPoint(x: 84, y: 86))
    }()

    static let orb: CharacterDesign = {
        @Sendable func blades(_ side: CGFloat) -> CGMutablePath {
            let p = CGMutablePath()
            for (tipX, tipY, width) in [(44.0, 26.0, 7.0), (40.0, 14.0, 6.0), (33.0, 4.0, 5.0)] {
                let root = CGPoint(x: 50 + side * 15, y: 50 + (tipY - 14) * 0.3)
                let tip = CGPoint(x: 50 + side * tipX, y: 50 + tipY)
                p.move(to: CGPoint(x: root.x, y: root.y + width))
                p.addQuadCurve(to: tip, control: CGPoint(x: (root.x + tip.x) / 2, y: tip.y + 2))
                p.addQuadCurve(to: CGPoint(x: root.x, y: root.y - width), control: CGPoint(x: (root.x + tip.x) / 2 + side * 2, y: (root.y + tip.y) / 2 - width))
                p.closeSubpath()
            }
            return p
        }
        let body = CGRect(x: 32, y: 30, width: 36, height: 36)
        return CharacterDesign(
            id: "orb", title: "C. はねのあるまる", name: "C. Winged orb",
            concept: "翼の生えた丸いからだ。乗り物ではなく、そばに浮かぶ小さな守り役",
            background: [rgb(0x3CC7B4), rgb(0x0C5468)],
            base: Palette(body: rgb(0xFBFFFD), shade: rgb(0xBFE6E0), accent: rgb(0xFFB23E), ink: rgb(0x0E2E3A)),
            decorateBackground: { ctx in
                fill(ctx, CGPath(ellipseIn: CGRect(x: 20, y: 18, width: 60, height: 60), transform: nil), CGColor(gray: 1, alpha: 0.10))
            },
            drawFigure: { ctx, p in
                fill(ctx, blades(-1), p.shade)
                fill(ctx, blades(1), p.shade)
                ctx.setStrokeColor(p.accent)
                ctx.setLineWidth(2)
                ctx.move(to: CGPoint(x: 50, y: 66))
                ctx.addLine(to: CGPoint(x: 50, y: 74))
                ctx.strokePath()
                fill(ctx, CGPath(ellipseIn: CGRect(x: 46.5, y: 72, width: 7, height: 7), transform: nil), p.accent)
                fill(ctx, CGPath(ellipseIn: body, transform: nil), p.body)
                fill(ctx, CGPath(roundedRect: CGRect(x: 37, y: 43, width: 26, height: 15), cornerWidth: 7.5, cornerHeight: 7.5, transform: nil), p.shade)
                fill(ctx, CGPath(ellipseIn: CGRect(x: 44, y: 33, width: 12, height: 3.5), transform: nil), p.accent)
            },
            silhouette: {
                let s = CGMutablePath()
                s.addPath(blades(-1)); s.addPath(blades(1)); s.addEllipse(in: body)
                s.addEllipse(in: CGRect(x: 46.5, y: 72, width: 7, height: 7))
                return s
            },
            eyes: [CGPoint(x: 44, y: 50.5), CGPoint(x: 56, y: 50.5)], eyeSize: CGSize(width: 7, height: 8.5),
            trails: [(CGPoint(x: 44, y: 27), down), (CGPoint(x: 56, y: 27), down)],
            alertCenter: CGPoint(x: 80, y: 80))
    }()

    static let formation: CharacterDesign = {
        @Sendable func chevron(cx: CGFloat, cy: CGFloat, s: CGFloat) -> CGMutablePath {
            polygon([(cx, cy + 21 * s), (cx + 18 * s, cy - 11 * s), (cx, cy - 4 * s), (cx - 18 * s, cy - 11 * s)])
        }
        let lead = chevron(cx: 30, cy: 72, s: 0.6)
        let wingman = chevron(cx: 58, cy: 46, s: 1.35)
        return CharacterDesign(
            id: "formation", title: "D. 編隊（長機と僚機）", name: "D. Formation (lead and wingman)",
            concept: "前を飛ぶ長機（リード）と、その斜め後ろの僚機。記号的でいちばんシンプル",
            background: [rgb(0x26355E), rgb(0x0E1529)],
            base: Palette(body: rgb(0xF4F6FB), shade: rgb(0xC9D0E3), accent: rgb(0xFF7A2E), ink: rgb(0x0E1529)),
            decorateBackground: { _ in },
            drawFigure: { ctx, p in
                fill(ctx, lead, p.accent)
                fill(ctx, wingman, p.body)
                let notch = polygon([(58, 46 - 4 * 1.35), (58 + 18 * 1.35, 46 - 11 * 1.35), (58 + 9 * 1.35, 46 - 3 * 1.35)])
                fill(ctx, notch, p.shade)
            },
            silhouette: {
                let s = CGMutablePath()
                s.addPath(lead); s.addPath(wingman)
                return s
            },
            eyes: [CGPoint(x: 52.5, y: 50), CGPoint(x: 63.5, y: 50)], eyeSize: CGSize(width: 6, height: 7.5),
            trails: [(CGPoint(x: 40, y: 28), down), (CGPoint(x: 76, y: 28), down)],
            alertCenter: CGPoint(x: 84, y: 80))
    }()

    static let helmet: CharacterDesign = {
        let dome = CGRect(x: 26, y: 24, width: 48, height: 48)
        let ears = [CGRect(x: 21, y: 38, width: 7, height: 16), CGRect(x: 72, y: 38, width: 7, height: 16)]
        @Sendable func emblem() -> CGMutablePath {
            let p = CGMutablePath()
            p.addPath(polygon([(50, 64), (36, 68), (40, 65.5), (50, 62)]))
            p.addPath(polygon([(50, 64), (64, 68), (60, 65.5), (50, 62)]))
            p.addEllipse(in: CGRect(x: 47.5, y: 61.5, width: 5, height: 5))
            return p
        }
        return CharacterDesign(
            id: "helmet", title: "E. パイロットのヘルメット", name: "E. Pilot’s helmet",
            concept: "ゴーグル付きの飛行帽。顔はゴーグルだけで、性別も年齢もない相棒",
            background: [rgb(0xFFB868), rgb(0xD9506F)],
            base: Palette(body: rgb(0xFFF8F0), shade: rgb(0x6C7A99), accent: rgb(0xFF8A3D), ink: rgb(0x1D2236)),
            decorateBackground: { ctx in
                fill(ctx, CGPath(ellipseIn: CGRect(x: 58, y: 58, width: 40, height: 40), transform: nil), CGColor(gray: 1, alpha: 0.18))
            },
            drawFigure: { ctx, p in
                for r in ears { fill(ctx, CGPath(roundedRect: r, cornerWidth: 3, cornerHeight: 3, transform: nil), p.shade) }
                fill(ctx, CGPath(ellipseIn: dome, transform: nil), p.body)
                fill(ctx, CGPath(roundedRect: CGRect(x: 26, y: 44, width: 48, height: 13), cornerWidth: 4, cornerHeight: 4, transform: nil), p.shade)
                for x: CGFloat in [40, 60] {
                    fill(ctx, CGPath(ellipseIn: CGRect(x: x - 9.5, y: 41, width: 19, height: 19), transform: nil), p.shade)
                    fill(ctx, CGPath(ellipseIn: CGRect(x: x - 7.5, y: 43, width: 15, height: 15), transform: nil), CGColor(red: 0.86, green: 0.95, blue: 1, alpha: 1))
                }
                fill(ctx, emblem(), p.accent)
            },
            silhouette: {
                let s = CGMutablePath()
                s.addEllipse(in: dome)
                for r in ears { s.addRoundedRect(in: r, cornerWidth: 3, cornerHeight: 3) }
                return s
            },
            eyes: [CGPoint(x: 40, y: 50.5), CGPoint(x: 60, y: 50.5)], eyeSize: CGSize(width: 6.5, height: 8),
            trails: [(CGPoint(x: 38, y: 22), down), (CGPoint(x: 62, y: 22), down)],
            alertCenter: CGPoint(x: 80, y: 80))
    }()
}
