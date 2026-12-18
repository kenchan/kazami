import AppKit
import KazamiArt
import KazamiCore

func bitmap(width: Int, height: Int, draw: (CGContext) -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw(NSGraphicsContext.current!.cgContext)
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func write(_ rep: NSBitmapImageRep, to path: String) throws {
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

func text(_ s: String, at p: CGPoint, size: CGFloat, color: NSColor, bold: Bool = false) {
    let font = bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size)
    NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color]).draw(at: p)
}

func sheet(path: String) throws {
    let designs = CharacterDesign.all
    let rowH = 600, width = 2300, header = 90
    let height = header + rowH * designs.count
    let moods = AgentMood.allCases
    let rep = bitmap(width: width, height: height) { ctx in
        ctx.setFillColor(CGColor(gray: 0.97, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(gray: 0.13, alpha: 1))
        ctx.fill(CGRect(x: width / 2 + 0, y: 0, width: width / 2, height: height - header))
        text("kazami アイコン候補 — 左: ライト背景 / 右: ダーク背景。各段: Dock 512px、メニューバー 22px（等倍）と 44px（Retina）、浮かぶキャラ 120px。状態は idle / working / blocked / offline の順",
             at: CGPoint(x: 30, y: height - 55), size: 22, color: .black)
        for (row, design) in designs.enumerated() {
            let top = height - header - row * rowH
            for half in 0..<2 {
                let dark = half == 1
                let x0 = CGFloat(half * width / 2) + 30
                let fg: NSColor = dark ? .white : .black
                text(design.title, at: CGPoint(x: x0, y: CGFloat(top) - 40), size: 26, color: fg, bold: true)
                if !dark {
                    text(design.concept, at: CGPoint(x: x0 + 300, y: CGFloat(top) - 36), size: 17, color: .darkGray)
                }
                CharacterArt.draw(design, in: ctx, rect: CGRect(x: x0 - 30, y: CGFloat(top) - 560, width: 512, height: 512), mood: .idle, style: .appIcon, tint: .black)

                let menuBar = CGRect(x: x0 + 500, y: CGFloat(top) - 120, width: 600, height: 44)
                ctx.setFillColor(dark ? CGColor(gray: 0.20, alpha: 1) : CGColor(gray: 0.91, alpha: 1))
                ctx.fill(menuBar)
                let tint = dark ? CGColor(gray: 1, alpha: 0.92) : CGColor(gray: 0, alpha: 0.85)
                for (i, mood) in moods.enumerated() {
                    CharacterArt.draw(design, in: ctx, rect: CGRect(x: menuBar.minX + 20 + CGFloat(i) * 40, y: menuBar.minY + 11, width: 22, height: 22), mood: mood, style: .menuGlyph, tint: tint)
                    CharacterArt.draw(design, in: ctx, rect: CGRect(x: menuBar.minX + 200 + CGFloat(i) * 95, y: menuBar.minY, width: 44, height: 44), mood: mood, style: .menuGlyph, tint: tint)
                }
                for (i, mood) in moods.enumerated() {
                    let r = CGRect(x: x0 + 500 + CGFloat(i) * 150, y: CGFloat(top) - 330, width: 120, height: 120)
                    CharacterArt.draw(design, in: ctx, rect: r, mood: mood, style: .sprite, phase: 0.25, tint: .black)
                    text(mood.rawValue, at: CGPoint(x: r.minX + 30, y: r.minY - 30), size: 16, color: fg)
                }
            }
        }
    }
    try write(rep, to: path)
}

func iconset(designID: String, dir: String) throws {
    let design = CharacterDesign.named(designID)
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    for base in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let px = base * scale
            let rep = bitmap(width: px, height: px) { ctx in
                CharacterArt.draw(design, in: ctx, rect: CGRect(x: 0, y: 0, width: px, height: px), mood: .idle, style: .appIcon, tint: .black)
            }
            try write(rep, to: "\(dir)/icon_\(base)x\(base)\(scale == 2 ? "@2x" : "").png")
        }
    }
}

let args = CommandLine.arguments
switch args.dropFirst().first {
case "sheet" where args.count == 3:
    try sheet(path: args[2])
case "iconset" where args.count == 4:
    try iconset(designID: args[2], dir: args[3])
default:
    FileHandle.standardError.write(Data("usage: kazami-art sheet <out.png> | kazami-art iconset <design-id> <dir.iconset>\n".utf8))
    exit(2)
}
