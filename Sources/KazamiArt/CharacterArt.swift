import AppKit
import CoreGraphics
import KazamiCore

public struct Palette {
    public var body: CGColor
    public var shade: CGColor
    public var accent: CGColor
    public var ink: CGColor
}

public struct CharacterDesign {
    public let id: String
    /// Its title on the sheet of candidates. The user sees `name`.
    public let title: String
    public let name: LocalizedStringResource
    public let concept: String
    let background: [CGColor]
    let base: Palette
    let decorateBackground: (CGContext) -> Void
    let drawFigure: @Sendable (CGContext, Palette) -> Void
    let silhouette: () -> CGPath
    let eyes: [CGPoint]
    let eyeSize: CGSize
    let trails: [(start: CGPoint, direction: CGVector)]
    let alertCenter: CGPoint
}


public enum CharacterArt {
    public enum Style {
        case appIcon
        case sprite
        case menuGlyph
        case alertOnly
    }

    public static func image(_ design: CharacterDesign, size: CGFloat, mood: AgentMood, style: Style, phase: CGFloat = 0, voice: VoiceCue? = nil) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let tint = voice.map(voiceColor) ?? CGColor(gray: 0, alpha: 1)
            draw(design, in: ctx, rect: rect, mood: mood, style: style, phase: phase, tint: tint)
            if let voice, style == .sprite { drawVoiceBadge(ctx, rect: rect, cue: voice, phase: phase) }
            return true
        }
        image.isTemplate = style == .menuGlyph && mood != .blocked && voice == nil
        return image
    }

    public static func draw(_ design: CharacterDesign, in ctx: CGContext, rect: CGRect, mood: AgentMood, style: Style,
                            phase: CGFloat = 0, tint: CGColor) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.minY)
        ctx.scaleBy(x: rect.width / 100, y: rect.height / 100)
        switch style {
        case .appIcon:
            drawBackground(design, ctx)
            ctx.translateBy(x: 50, y: 48)
            ctx.scaleBy(x: 0.74, y: 0.74)
            ctx.translateBy(x: -50, y: -50)
            drawFigure(design, ctx, mood: .idle, phase: 0)
        case .sprite:
            ctx.translateBy(x: 0, y: mood == .offline ? 0 : sin(phase * .pi * 2) * 2.5)
            ctx.translateBy(x: 50, y: 50)
            ctx.scaleBy(x: 0.86, y: 0.86)
            ctx.translateBy(x: -50, y: -50)
            drawFigure(design, ctx, mood: mood, phase: phase)
            if mood == .blocked { drawAlert(ctx, at: design.alertCenter) }
        case .menuGlyph:
            drawGlyph(design, ctx, mood: mood, tint: mood == .blocked ? alertColor : tint)
        case .alertOnly:
            drawAlert(ctx, at: CGPoint(x: 86, y: 86))
        }
        ctx.restoreGState()
    }

    static let alertColor = CGColor(red: 1.0, green: 0.58, blue: 0.08, alpha: 1)

    public static func voiceColor(_ cue: VoiceCue) -> CGColor {
        cue == .sent ? CGColor(red: 0.16, green: 0.72, blue: 0.38, alpha: 1) : CGColor(red: 0.12, green: 0.5, blue: 1.0, alpha: 1)
    }

    /// Draws the listening / heard / sent badge in the lower-left corner of a 100-unit box mapped onto `rect`.
    public static func drawVoiceBadge(_ ctx: CGContext, rect: CGRect, cue: VoiceCue, phase: CGFloat) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.minY)
        ctx.scaleBy(x: rect.width / 100, y: rect.height / 100)
        let c = CGPoint(x: 19, y: 19)
        let color = voiceColor(cue)
        if cue == .hearing {
            ctx.setStrokeColor(color)
            ctx.setLineCap(.round)
            for i in 0..<2 {
                let grow = (phase + CGFloat(i) * 0.5).truncatingRemainder(dividingBy: 1)
                ctx.setAlpha(1 - grow)
                ctx.setLineWidth(2.2)
                ctx.addEllipse(in: CGRect(x: c.x - 14 - grow * 8, y: c.y - 14 - grow * 8, width: 28 + grow * 16, height: 28 + grow * 16))
                ctx.strokePath()
            }
            ctx.setAlpha(1)
        }
        ctx.setShadow(offset: CGSize(width: 0, height: -0.8), blur: 2, color: CGColor(gray: 0, alpha: 0.35))
        ctx.addEllipse(in: CGRect(x: c.x - 14, y: c.y - 14, width: 28, height: 28))
        ctx.setFillColor(color)
        ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 1))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        if cue == .sent {
            ctx.setLineWidth(3.4)
            ctx.move(to: CGPoint(x: c.x - 6.5, y: c.y + 0.5))
            ctx.addLine(to: CGPoint(x: c.x - 1.5, y: c.y - 5))
            ctx.addLine(to: CGPoint(x: c.x + 7, y: c.y + 5.5))
            ctx.strokePath()
        } else {
            ctx.addPath(CGPath(roundedRect: CGRect(x: c.x - 3.4, y: c.y - 1.5, width: 6.8, height: 11), cornerWidth: 3.4, cornerHeight: 3.4, transform: nil))
            ctx.fillPath()
            ctx.setLineWidth(1.8)
            ctx.addArc(center: CGPoint(x: c.x, y: c.y + 2.5), radius: 6.2, startAngle: .pi * 1.05, endAngle: .pi * 1.95, clockwise: false)
            ctx.strokePath()
            ctx.move(to: CGPoint(x: c.x, y: c.y - 3.7))
            ctx.addLine(to: CGPoint(x: c.x, y: c.y - 7))
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    private static func drawBackground(_ design: CharacterDesign, _ ctx: CGContext) {
        let tile = CGPath(roundedRect: CGRect(x: 10, y: 10, width: 80, height: 80), cornerWidth: 18, cornerHeight: 18, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -1.2), blur: 2.5, color: CGColor(gray: 0, alpha: 0.3))
        ctx.addPath(tile)
        ctx.setFillColor(design.background.last!)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(tile)
        ctx.clip()
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: design.background as CFArray, locations: nil)!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 50, y: 90), end: CGPoint(x: 50, y: 10), options: [])
        design.decorateBackground(ctx)
        ctx.restoreGState()
    }

    private static func drawFigure(_ design: CharacterDesign, _ ctx: CGContext, mood: AgentMood, phase: CGFloat) {
        if mood == .working { drawTrails(design, ctx, phase: phase) }
        ctx.saveGState()
        if mood == .offline {
            ctx.setAlpha(0.55)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        let palette = mood == .offline ? grayscale(design.base) : design.base
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -1.5), blur: 3, color: CGColor(gray: 0, alpha: 0.22))
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        design.drawFigure(ctx, palette)
        ctx.endTransparencyLayer()
        ctx.restoreGState()
        drawEyes(design, ctx, mood: mood, ink: palette.ink)
        if mood == .offline { ctx.endTransparencyLayer() }
        ctx.restoreGState()
    }

    private static func grayscale(_ p: Palette) -> Palette {
        func gray(_ c: CGColor) -> CGColor {
            let comps = c.converted(to: CGColorSpaceCreateDeviceRGB(), intent: .defaultIntent, options: nil)?.components ?? [0.5, 0.5, 0.5, 1]
            let l = 0.3 * comps[0] + 0.59 * comps[1] + 0.11 * comps[2]
            return CGColor(gray: l, alpha: comps.count > 3 ? comps[3] : 1)
        }
        return Palette(body: gray(p.body), shade: gray(p.shade), accent: gray(p.accent), ink: gray(p.ink))
    }

    private static func drawEyes(_ design: CharacterDesign, _ ctx: CGContext, mood: AgentMood, ink: CGColor) {
        let w = design.eyeSize.width
        let fullH = design.eyeSize.height
        ctx.setStrokeColor(ink)
        ctx.setLineCap(.round)
        if mood == .offline {
            ctx.setLineWidth(w * 0.22)
            for c in design.eyes {
                ctx.move(to: CGPoint(x: c.x - w / 2, y: c.y))
                ctx.addQuadCurve(to: CGPoint(x: c.x + w / 2, y: c.y), control: CGPoint(x: c.x, y: c.y - fullH * 0.35))
            }
            ctx.strokePath()
            return
        }
        let h = mood == .working ? fullH * 0.68 : (mood == .blocked ? fullH * 1.15 : fullH)
        let ew = mood == .blocked ? w * 1.1 : w
        for c in design.eyes {
            ctx.addEllipse(in: CGRect(x: c.x - ew / 2, y: c.y - h / 2, width: ew, height: h))
            ctx.setFillColor(ink)
            ctx.fillPath()
            let hl = w * 0.34
            ctx.addEllipse(in: CGRect(x: c.x - hl * 0.2, y: c.y + h / 2 - hl * 1.45, width: hl, height: hl))
            ctx.setFillColor(CGColor(gray: 1, alpha: 0.95))
            ctx.fillPath()
        }
        if mood == .working {
            ctx.setLineWidth(w * 0.17)
            let center = design.eyes.reduce(0) { $0 + $1.x } / CGFloat(max(design.eyes.count, 1))
            for c in design.eyes {
                let inward: CGFloat = c.x < center ? 1 : -1
                ctx.move(to: CGPoint(x: c.x - w * 0.5 * inward, y: c.y + h / 2 + w * 0.55))
                ctx.addLine(to: CGPoint(x: c.x + w * 0.5 * inward, y: c.y + h / 2 + w * 0.3))
            }
            ctx.strokePath()
        }
    }

    private static func drawTrails(_ design: CharacterDesign, _ ctx: CGContext, phase: CGFloat) {
        ctx.setLineCap(.round)
        for (i, trail) in design.trails.enumerated() {
            let shift = (phase + CGFloat(i) * 0.5).truncatingRemainder(dividingBy: 1) * 5
            let d = trail.direction
            func point(_ t: CGFloat) -> CGPoint { CGPoint(x: trail.start.x + d.dx * t, y: trail.start.y + d.dy * t) }
            ctx.setLineWidth(2.4)
            ctx.setStrokeColor(CGColor(gray: 0.55, alpha: 0.55))
            ctx.move(to: point(shift))
            ctx.addLine(to: point(shift + 10))
            ctx.strokePath()
            ctx.setStrokeColor(CGColor(gray: 0.55, alpha: 0.28))
            ctx.move(to: point(shift + 14))
            ctx.addLine(to: point(shift + 19))
            ctx.strokePath()
        }
    }

    private static func drawAlert(_ ctx: CGContext, at c: CGPoint) {
        ctx.addEllipse(in: CGRect(x: c.x - 11, y: c.y - 11, width: 22, height: 22))
        ctx.setFillColor(alertColor)
        ctx.fillPath()
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.addPath(CGPath(roundedRect: CGRect(x: c.x - 1.6, y: c.y - 2.5, width: 3.2, height: 10), cornerWidth: 1.6, cornerHeight: 1.6, transform: nil))
        ctx.addEllipse(in: CGRect(x: c.x - 1.7, y: c.y - 7.8, width: 3.4, height: 3.4))
        ctx.fillPath()
    }

    private static func drawGlyph(_ design: CharacterDesign, _ ctx: CGContext, mood: AgentMood, tint: CGColor) {
        ctx.saveGState()
        ctx.translateBy(x: 50, y: 50)
        ctx.scaleBy(x: 1.08, y: 1.08)
        ctx.translateBy(x: -50, y: -50)
        ctx.setAlpha(mood == .offline ? 0.5 : 1)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.setFillColor(tint)
        ctx.addPath(design.silhouette())
        ctx.fillPath()
        ctx.setBlendMode(.clear)
        let w = design.eyeSize.width * 1.25
        if mood == .offline {
            ctx.setLineWidth(3.6)
            ctx.setLineCap(.round)
            for c in design.eyes {
                ctx.move(to: CGPoint(x: c.x - w / 2, y: c.y))
                ctx.addLine(to: CGPoint(x: c.x + w / 2, y: c.y))
            }
            ctx.strokePath()
        } else {
            let h = mood == .working ? w * 0.75 : w * 1.25
            for c in design.eyes {
                ctx.addEllipse(in: CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h))
            }
            ctx.fillPath()
        }
        ctx.setBlendMode(.normal)
        if mood == .working {
            ctx.setStrokeColor(tint)
            ctx.setLineWidth(5)
            ctx.setLineCap(.round)
            for trail in design.trails {
                ctx.move(to: trail.start)
                ctx.addLine(to: CGPoint(x: trail.start.x + trail.direction.dx * 12, y: trail.start.y + trail.direction.dy * 12))
            }
            ctx.strokePath()
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }
}
