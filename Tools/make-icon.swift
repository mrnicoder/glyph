// Рисует значок «Glyph»: белый лист с латинской A, угол отогнут, под ним мятный слой с русской Ф.
// Для 16 и 32 точек — отдельный упрощённый рисунок: мелкие детали там превращаются в грязь.
//   make-icon <папка .iconset>
import AppKit
let dir = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

func color(_ h: Int, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }
func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
let navy = 0x15233D, mint = 0x68DCB5

// Внутри плитки свои координаты: 1024×1024, начало слева вверху, y вниз.
struct Canvas {
    let g: CGContext, unit: CGFloat                                              // unit — сколько точек картинки в единице плитки
    let tile = CGPath(roundedRect: CGRect(x: 0, y: 0, width: 1024, height: 1024), cornerWidth: 231, cornerHeight: 231, transform: nil)

    func saved(_ body: () -> Void) { g.saveGState(); body(); g.restoreGState() }
    func fill(_ path: CGPath, _ c: CGColor) { g.addPath(path); g.setFillColor(c); g.fillPath() }
    func clip(_ path: CGPath) { g.addPath(path); g.clip() }
    func stroke(_ path: CGPath, _ c: CGColor, _ w: CGFloat) { g.addPath(path); g.setStrokeColor(c); g.setLineWidth(w); g.strokePath() }
    // Тень не подчиняется преобразованию координат, поэтому переводим сами.
    func shadow(_ dx: CGFloat, _ dy: CGFloat, _ blur: CGFloat, _ c: CGColor) { g.setShadow(offset: CGSize(width: dx * unit, height: -dy * unit), blur: blur * unit, color: c) }
    func gradient(_ stops: [(CGFloat, CGColor)], _ a: CGPoint, _ b: CGPoint) {
        let gr = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
        g.drawLinearGradient(gr, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    func glow(_ c: CGPoint, _ r: CGFloat, _ from: CGColor, _ to: CGColor) {
        g.drawRadialGradient(CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [from, to] as CFArray, locations: nil)!, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [])
    }
    // Центрируем по контуру буквы, а не по строке: у строки снизу запас под «р» и «у».
    func letter(_ s: Character, _ cx: CGFloat, _ cy: CGFloat, height: CGFloat, _ weight: NSFont.Weight, _ c: CGColor) {
        let font = NSFont.systemFont(ofSize: 1000, weight: weight) as CTFont
        var ch = Array(String(s).utf16), glyph = [CGGlyph](repeating: 0, count: 1)
        precondition(CTFontGetGlyphsForCharacters(font, &ch, &glyph, 1), "нет буквы \(s)")
        let path = CTFontCreatePathForGlyph(font, glyph[0], nil)!, b = path.boundingBoxOfPath, k = height / b.height
        var t = CGAffineTransform(translationX: cx, y: cy).scaledBy(x: k, y: -k).translatedBy(x: -b.midX, y: -b.midY)
        fill(path.copy(using: &t)!, c)
    }
}

func drawFull(_ v: Canvas) {
    let foldA = p(950, 505), foldB = p(540, 947)                                 // линия загиба
    // Лист без отогнутого угла.
    let edge = CGMutablePath()
    edge.move(to: p(1024, 340)); edge.addCurve(to: foldA, control1: p(1022, 415), control2: p(990, 466))
    edge.addLine(to: foldB); edge.addCurve(to: p(380, 1024), control1: p(498, 992), control2: p(455, 1022))
    let sheet = CGMutablePath()
    sheet.addPath(edge); sheet.addLine(to: p(-60, 1024)); sheet.addLine(to: p(-60, -60)); sheet.addLine(to: p(1024, -60)); sheet.closeSubpath()
    // Оборот листа.
    let lip = CGMutablePath()
    lip.move(to: foldA)
    lip.addCurve(to: p(780, 540), control1: p(905, 524), control2: p(850, 533))
    lip.addCurve(to: p(592, 670), control1: p(690, 549), control2: p(612, 580))
    lip.addCurve(to: p(580, 805), control1: p(580, 722), control2: p(583, 760))
    lip.addCurve(to: foldB, control1: p(577, 855), control2: p(572, 908))
    let flap = CGMutablePath(); flap.addPath(lip); flap.closeSubpath()

    v.saved {
        v.clip(v.tile)
        v.fill(v.tile, color(mint))
        v.letter("Ф", 789, 781, height: 300, .bold, color(0x264E59))
        v.saved { v.shadow(20, 24, 95, color(0x0B3B33, 0.62)); v.fill(sheet, color(0xF2F2F2)) }
        v.saved {
            v.clip(sheet)
            v.gradient([(0, color(0xF9F9F9)), (0.6, color(0xF1F1F1)), (1, color(0xEEEEEE))], p(300, 0), p(420, 1024))
            v.letter("A", 512, 503, height: 600, .bold, color(navy))
            v.glow(p(945, 425), 190, color(0xFFFFFF, 0.9), color(0xFFFFFF, 0)); v.glow(p(455, 950), 190, color(0xFFFFFF, 0.9), color(0xFFFFFF, 0))
            v.saved { v.shadow(-14, 6, 75, color(0x000000, 0.36)); v.fill(flap, color(0xF4F4F4)) }
            v.stroke(edge, color(0xD3D5D4), 13)                                  // толщина бумаги
        }
        v.saved {
            v.clip(flap)
            // Расстояние от линии загиба вглубь листа: у загиба тень с мятным отсветом, дальше бумага светлеет.
            let l = hypot(foldA.x - foldB.x, foldA.y - foldB.y), n = p((foldA.y - foldB.y) / l, (foldB.x - foldA.x) / l)
            v.gradient([(0, color(0xB4C6C3)), (0.12, color(0xBCC0BF)), (0.24, color(0xC8C9C8)), (0.36, color(0xD8D8D7)), (0.5, color(0xE8E8E7)), (0.68, color(0xF6F6F6)), (0.82, color(0xF8F8F8)), (1, color(0xF3F3F3))],
                       foldB, p(foldB.x + n.x * 170, foldB.y + n.y * 170))
            v.stroke(lip, color(0xFFFFFF, 0.9), 7)
        }
        v.stroke(v.tile, color(0x000000, 0.07), 4)
    }
}

func drawSmall(_ v: Canvas) {
    let a = p(1024, 590), b = p(590, 1024), top = p(630, 630)
    let sheet = CGMutablePath(); sheet.addLines(between: [p(0, 0), p(1024, 0), a, b, p(0, 1024)]); sheet.closeSubpath()
    let flap = CGMutablePath(); flap.move(to: a); flap.addQuadCurve(to: top, control: p(700, 630)); flap.addQuadCurve(to: b, control: p(630, 700)); flap.closeSubpath()
    v.saved {
        v.clip(v.tile)
        v.fill(v.tile, color(mint))
        v.fill(sheet, color(0xFAFAFA))
        v.saved { v.clip(sheet); v.letter("A", 470, 490, height: 690, .bold, color(navy)) }
        v.saved { v.clip(flap); v.gradient([(0, color(0xB9C4C2)), (1, color(0xF4F4F4))], p(807, 807), p(660, 660)) }
        v.stroke(v.tile, color(0x9AA3A8, 0.6), 2 / v.unit)                      // половина кромки срезана плиткой: остаётся одна точка
    }
}

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let g = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    // Поля мелких размеров кратны точке, иначе край плитки размывается.
    let k = CGFloat(px) / 1024, small = px <= 32, margin: CGFloat = px <= 16 ? 0 : small ? 32 : 100
    let v = Canvas(g: g, unit: (1024 - 2 * margin) / 1024 * k)
    g.translateBy(x: margin * k, y: (1024 - margin) * k); g.scaleBy(x: v.unit, y: -v.unit)
    if small { drawSmall(v) } else {
        v.saved { v.shadow(0, 12, 27, color(0x000000, 0.28)); v.fill(v.tile, color(0xF2F2F2)) }
        drawFull(v)
    }
    return rep.representation(using: .png, properties: [:])!
}
for s in [16, 32, 128, 256, 512] {
    try! draw(s).write(to: dir.appendingPathComponent("icon_\(s)x\(s).png"))
    try! draw(s * 2).write(to: dir.appendingPathComponent("icon_\(s)x\(s)@2x.png"))
}
