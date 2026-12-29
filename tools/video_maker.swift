import Foundation
import AVFoundation
import CoreGraphics
import CoreText
import CoreVideo
import ImageIO

struct SlideInput: Codable {
    let images: [String]
    let start_time: Double
    let end_time: Double
    let energy: Double
    let impact: Double
    let act: String
    let date: String
    let weekday: String
    let location: String
    let day_title: String
    let summary: String
    let part_label: String
}

struct VideoConfig: Codable {
    let output: String
    let width: Int
    let height: Int
    let fps: Int
    let title: String
    let subtitle: String
    let stats_line: String
    let outro_title: String?
    let outro_subtitle: String?
    let outro_stats: String?
    let avatar_path: String?
    let bgm_path: String?
    let intro_end: Double
    let outro_start: Double
    let total_duration: Double
    let slides: [SlideInput]
}

// MARK: - Ave Mujica Masquerade Palette (from Blog _site-system.scss)
struct AMColors {
    static let voidBg       = CGColor(red: 0.024, green: 0.004, blue: 0.047, alpha: 1.0) // #06010c
    static let bg           = CGColor(red: 0.043, green: 0.012, blue: 0.071, alpha: 1.0) // #0b0312
    static let bgSoft       = CGColor(red: 0.075, green: 0.024, blue: 0.102, alpha: 1.0) // #13061a
    static let surface      = CGColor(red: 0.086, green: 0.027, blue: 0.090, alpha: 0.90) // #160717
    static let velvetDeep   = CGColor(red: 0.224, green: 0.027, blue: 0.114, alpha: 1.0) // #39071d
    static let velvet       = CGColor(red: 0.365, green: 0.063, blue: 0.192, alpha: 1.0) // #5d1031
    static let crimson      = CGColor(red: 0.533, green: 0.067, blue: 0.267, alpha: 1.0) // #881144
    static let crimsonLit   = CGColor(red: 0.667, green: 0.086, blue: 0.337, alpha: 1.0) // #aa1656
    static let violet       = CGColor(red: 0.231, green: 0.110, blue: 0.400, alpha: 1.0) // #3b1c66
    static let gold         = CGColor(red: 0.733, green: 0.600, blue: 0.333, alpha: 1.0) // #bb9955
    static let goldBright   = CGColor(red: 0.886, green: 0.773, blue: 0.514, alpha: 1.0) // #e2c583
    static let ink          = CGColor(red: 0.961, green: 0.933, blue: 0.945, alpha: 1.0) // #f5eef1
    static let muted        = CGColor(red: 0.776, green: 0.698, blue: 0.737, alpha: 1.0) // #c6b2bc
    static let dim          = CGColor(red: 0.561, green: 0.467, blue: 0.522, alpha: 1.0) // #8f7785

    static func withAlpha(_ c: CGColor, _ a: CGFloat) -> CGColor {
        return c.copy(alpha: max(0, min(1, a))) ?? c
    }
}

let cs = CGColorSpaceCreateDeviceRGB()

func loadCGImage(path: String, maxPx: Int) -> CGImage? {
    guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else { return nil }
    let url = URL(fileURLWithPath: path)
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    let opts: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPx,
        kCGImageSourceCreateThumbnailWithTransform: true
    ]
    return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
}

func makeFont(_ name: String, size: CGFloat) -> CTFont {
    return CTFontCreateWithName(name as CFString, size, nil)
}

func drawWrappedText(
    ctx: CGContext,
    text: String,
    rect: CGRect,
    font: CTFont,
    color: CGColor,
    alignment: CTTextAlignment = .left,
    lineSpacing: CGFloat = 8
) {
    if text.isEmpty { return }
    var align = alignment
    var ls = lineSpacing
    let settings: [CTParagraphStyleSetting] = [
        CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: &align),
        CTParagraphStyleSetting(spec: .lineSpacingAdjustment, valueSize: MemoryLayout<CGFloat>.size, value: &ls)
    ]
    let pStyle = CTParagraphStyleCreate(settings, settings.count)
    let attrs: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        NSAttributedString.Key(kCTParagraphStyleAttributeName as String): pStyle
    ]
    let attrStr = NSAttributedString(string: text, attributes: attrs)
    let framesetter = CTFramesetterCreateWithAttributedString(attrStr as CFAttributedString)
    let path = CGPath(rect: rect, transform: nil)
    let frame = CTFramesetterCreateFrame(framesetter, CFRangeMake(0, attrStr.length), path, nil)
    ctx.saveGState()
    ctx.textMatrix = .identity
    CTFrameDraw(frame, ctx)
    ctx.restoreGState()
}

func measureWrappedHeight(text: String, width: CGFloat, font: CTFont, lineSpacing: CGFloat = 6) -> CGFloat {
    if text.isEmpty { return 0 }
    var ls = lineSpacing
    let settings: [CTParagraphStyleSetting] = [
        CTParagraphStyleSetting(spec: .lineSpacingAdjustment, valueSize: MemoryLayout<CGFloat>.size, value: &ls)
    ]
    let pStyle = CTParagraphStyleCreate(settings, settings.count)
    let attrs: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTParagraphStyleAttributeName as String): pStyle
    ]
    let attrStr = NSAttributedString(string: text, attributes: attrs)
    let framesetter = CTFramesetterCreateWithAttributedString(attrStr as CFAttributedString)
    let fit = CTFramesetterSuggestFrameSizeWithConstraints(
        framesetter,
        CFRangeMake(0, attrStr.length),
        nil,
        CGSize(width: width, height: 10000),
        nil
    )
    return ceil(fit.height)
}

func measureSingleLineWidth(text: String, font: CTFont) -> CGFloat {
    let attrs: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font
    ]
    let attrStr = NSAttributedString(string: text, attributes: attrs)
    let line = CTLineCreateWithAttributedString(attrStr as CFAttributedString)
    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    var leading: CGFloat = 0
    return CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
}

func parseLocationBadges(_ raw: String) -> [String] {
    let seps = CharacterSet(charactersIn: "、,，;；")
    var seen = Set<String>()
    var out: [String] = []
    for part in raw.components(separatedBy: seps) {
        let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && !seen.contains(trimmed) {
            seen.insert(trimmed)
            out.append(trimmed)
        }
    }
    return out
}

func drawLocationBadges(
    ctx: CGContext,
    locations: [String],
    x: CGFloat,
    topY: CGFloat,
    maxWidth: CGFloat,
    font: CTFont,
    scale: CGFloat
) -> CGFloat {
    if locations.isEmpty { return topY }
    let padX = 12.0 * scale
    let padY = 6.0 * scale
    let gapX = 8.0 * scale
    let gapY = 9.0 * scale
    let lineH = ceil(CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font))
    let singlePillH = lineH + padY * 2

    var curX = x
    var curTop = topY
    var currentRowH: CGFloat = 0

    for loc in locations {
        let label = "✦ \(loc)"
        let singleW = measureSingleLineWidth(text: label, font: font)
        let neededW = singleW + padX * 2

        if neededW <= maxWidth {
            if curX > x && (curX - x) + neededW > maxWidth {
                curTop -= (currentRowH + gapY)
                curX = x
                currentRowH = 0
            }
            let pillRect = CGRect(x: curX, y: curTop - singlePillH, width: neededW, height: singlePillH)
            let rr = CGPath(roundedRect: pillRect, cornerWidth: 7 * scale, cornerHeight: 7 * scale, transform: nil)
            ctx.saveGState()
            ctx.addPath(rr)
            ctx.setFillColor(AMColors.withAlpha(AMColors.velvet, 0.48))
            ctx.fillPath()
            ctx.addPath(rr)
            ctx.setStrokeColor(AMColors.withAlpha(AMColors.goldBright, 0.58))
            ctx.setLineWidth(1.1 * scale)
            ctx.strokePath()
            ctx.restoreGState()

            drawWrappedText(
                ctx: ctx,
                text: label,
                rect: CGRect(x: pillRect.minX + padX, y: pillRect.minY + padY - 1 * scale, width: singleW + 4 * scale, height: lineH + 4 * scale),
                font: font,
                color: AMColors.goldBright,
                alignment: .left,
                lineSpacing: 2 * scale
            )

            curX += neededW + gapX
            currentRowH = max(currentRowH, singlePillH)
        } else {
            // Long location name gets its own full-width wrapped badge so it never clips
            if curX > x {
                curTop -= (currentRowH + gapY)
                curX = x
                currentRowH = 0
            }
            let innerW = maxWidth - padX * 2
            let textH = max(lineH, measureWrappedHeight(text: label, width: innerW, font: font, lineSpacing: 4 * scale))
            let pillH = textH + padY * 2
            let pillRect = CGRect(x: x, y: curTop - pillH, width: maxWidth, height: pillH)
            let rr = CGPath(roundedRect: pillRect, cornerWidth: 7 * scale, cornerHeight: 7 * scale, transform: nil)
            ctx.saveGState()
            ctx.addPath(rr)
            ctx.setFillColor(AMColors.withAlpha(AMColors.velvet, 0.48))
            ctx.fillPath()
            ctx.addPath(rr)
            ctx.setStrokeColor(AMColors.withAlpha(AMColors.goldBright, 0.58))
            ctx.setLineWidth(1.1 * scale)
            ctx.strokePath()
            ctx.restoreGState()

            drawWrappedText(
                ctx: ctx,
                text: label,
                rect: CGRect(x: pillRect.minX + padX, y: pillRect.minY + padY - 1 * scale, width: innerW, height: textH + 4 * scale),
                font: font,
                color: AMColors.goldBright,
                alignment: .left,
                lineSpacing: 4 * scale
            )

            curTop -= (pillH + gapY)
            curX = x
            currentRowH = 0
        }
    }

    if currentRowH > 0 {
        curTop -= (currentRowH + gapY)
    }
    return curTop
}

func drawLinearGradient(ctx: CGContext, rect: CGRect, colors: [CGColor], start: CGPoint, end: CGPoint) {
    if let grad = CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: nil) {
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.drawLinearGradient(grad, start: start, end: end, options: [])
        ctx.restoreGState()
    }
}

func drawRadialGlow(ctx: CGContext, center: CGPoint, radius: CGFloat, color: CGColor, maxAlpha: CGFloat) {
    let c1 = AMColors.withAlpha(color, maxAlpha)
    let c2 = AMColors.withAlpha(color, 0.0)
    if let grad = CGGradient(colorsSpace: cs, colors: [c1, c2] as CFArray, locations: [0.0, 1.0]) {
        ctx.saveGState()
        ctx.drawRadialGradient(grad, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
        ctx.restoreGState()
    }
}

// Draw Ave Mujica double-offset antique gold frame & 4 Gothic rose-thorn corner ornaments (from Blog --am-corner-svg)
func drawMasqueradeFrame(ctx: CGContext, rect: CGRect, scale: CGFloat, alpha: CGFloat = 1.0) {
    ctx.saveGState()
    ctx.setAlpha(alpha)
    // Outer antique gold border
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.65))
    ctx.setLineWidth(1.6 * scale)
    ctx.stroke(rect)

    // Inner offset filigree border
    let inset = 8.0 * scale
    let inner = rect.insetBy(dx: inset, dy: inset)
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.34))
    ctx.setLineWidth(0.9 * scale)
    ctx.stroke(inner)

    // 4 Corner Gothic Ornaments
    let arm = 36.0 * scale
    let corners: [(CGPoint, CGFloat, CGFloat)] = [
        (CGPoint(x: rect.minX, y: rect.maxY),  1, -1), // top-left (CG y-up)
        (CGPoint(x: rect.maxX, y: rect.maxY), -1, -1), // top-right
        (CGPoint(x: rect.minX, y: rect.minY),  1,  1), // bottom-left
        (CGPoint(x: rect.maxX, y: rect.minY), -1,  1)  // bottom-right
    ]
    for (pt, sx, sy) in corners {
        ctx.saveGState()
        ctx.translateBy(x: pt.x, y: pt.y)
        ctx.scaleBy(x: sx, y: sy)

        // Bright gold L-bracket
        ctx.setStrokeColor(AMColors.goldBright)
        ctx.setLineWidth(2.0 * scale)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: 0, y: arm))
        ctx.addLine(to: CGPoint(x: 0, y: 0))
        ctx.addLine(to: CGPoint(x: arm, y: 0))
        ctx.strokePath()

        // Crimson rose-petal diamond
        let d = 13.0 * scale
        let r = 6.0 * scale
        ctx.setFillColor(AMColors.withAlpha(AMColors.crimsonLit, 0.85))
        ctx.beginPath()
        ctx.move(to: CGPoint(x: d, y: d - r))
        ctx.addLine(to: CGPoint(x: d + r, y: d))
        ctx.addLine(to: CGPoint(x: d, y: d + r))
        ctx.addLine(to: CGPoint(x: d - r, y: d))
        ctx.closePath()
        ctx.fillPath()

        // Center golden pin jewel
        ctx.setFillColor(AMColors.goldBright)
        let pr = 2.4 * scale
        ctx.fillEllipse(in: CGRect(x: d - pr, y: d - pr, width: pr * 2, height: pr * 2))

        ctx.restoreGState()
    }
    ctx.restoreGState()
}

// Draw floating golden stardust motes
func drawStardust(ctx: CGContext, w: CGFloat, h: CGFloat, timeSec: Double, alpha: CGFloat) {
    ctx.saveGState()
    for i in 0..<32 {
        let seed = Double(i) * 1.6180339887
        let bx = CGFloat((sin(seed * 12.9898) * 43758.5453).truncatingRemainder(dividingBy: 1.0))
        let xFrac = bx < 0 ? bx + 1 : bx
        let speed = 0.015 + Double(i % 5) * 0.006
        let yRaw = (seed * 0.37 + timeSec * speed).truncatingRemainder(dividingBy: 1.0)
        let x = xFrac * w + CGFloat(sin(timeSec * 0.8 + seed) * 14.0)
        let y = CGFloat(yRaw) * h
        let rad = CGFloat(1.2 + Double(i % 3) * 0.85)
        let twinkle = CGFloat(0.22 + 0.35 * (0.5 + 0.5 * sin(timeSec * 2.4 + seed * 5.0)))
        ctx.setFillColor(AMColors.withAlpha(AMColors.goldBright, twinkle * alpha))
        ctx.fillEllipse(in: CGRect(x: x - rad, y: y - rad, width: rad * 2, height: rad * 2))
    }
    ctx.restoreGState()
}

// Draw image aspect-filled into rect with Ken Burns zoom
func drawPhotoCell(ctx: CGContext, img: CGImage, rect: CGRect, zoom: CGFloat, panX: CGFloat, panY: CGFloat, scale: CGFloat, fitMode: Bool = false, cornerRadius: CGFloat = 6) {
    ctx.saveGState()
    let rr = CGPath(roundedRect: rect, cornerWidth: cornerRadius * scale, cornerHeight: cornerRadius * scale, transform: nil)
    ctx.addPath(rr)
    ctx.clip()

    let iw = CGFloat(img.width)
    let ih = CGFloat(img.height)
    let boxAspect = rect.width / rect.height
    let imgAspect = iw / ih

    if fitMode {
        // Soft blurred/darkened backdrop inside cell + crisp fit foreground (for extreme aspect ratio mismatch on single hero)
        let bgS = max(rect.width / iw, rect.height / ih) * 1.1
        ctx.saveGState()
        ctx.setAlpha(0.28)
        ctx.draw(img, in: CGRect(x: rect.midX - iw * bgS / 2, y: rect.midY - ih * bgS / 2, width: iw * bgS, height: ih * bgS))
        ctx.restoreGState()
        let fgS = min(rect.width / iw, rect.height / ih) * zoom
        let dw = iw * fgS
        let dh = ih * fgS
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: rect.midX - dw / 2, y: rect.midY - dh / 2, width: dw, height: dh))
    } else {
        let baseS = max(rect.width / iw, rect.height / ih) * zoom
        let dw = iw * baseS
        let dh = ih * baseS
        let maxShiftX = max(0, (dw - rect.width) * 0.4)
        let maxShiftY = max(0, (dh - rect.height) * 0.4)
        let dx = rect.midX - dw / 2 + panX * maxShiftX
        let dy = rect.midY - dh / 2 + panY * maxShiftY
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: dx, y: dy, width: dw, height: dh))
    }
    ctx.restoreGState()

    // Subtle antique gold hairline border around photo cell
    ctx.saveGState()
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.45))
    ctx.setLineWidth(1.2 * scale)
    ctx.addPath(rr)
    ctx.strokePath()
    ctx.restoreGState()
}

// Compute dynamic balanced bento rectangles for ANY number of photos (1..N) with zero empty holes (CG y=0 at bottom)
func computeBentoRects(count: Int, stage: CGRect, gap: CGFloat) -> [CGRect] {
    if count <= 0 { return [] }
    let x = stage.minX
    let y = stage.minY
    let w = stage.width
    let h = stage.height
    switch count {
    case 1:
        return [stage]
    case 2:
        if h > w * 1.15 {
            let ch = (h - gap) / 2
            return [
                CGRect(x: x, y: y + ch + gap, width: w, height: ch),
                CGRect(x: x, y: y, width: w, height: ch)
            ]
        }
        let cw = (w - gap) / 2
        return [
            CGRect(x: x, y: y, width: cw, height: h),
            CGRect(x: x + cw + gap, y: y, width: cw, height: h)
        ]
    case 3:
        if h > w * 1.15 {
            let topH = h * 0.54 - gap * 0.5
            let botH = h - topH - gap
            let bw = (w - gap) / 2
            return [
                CGRect(x: x, y: y + botH + gap, width: w, height: topH),
                CGRect(x: x, y: y, width: bw, height: botH),
                CGRect(x: x + bw + gap, y: y, width: bw, height: botH)
            ]
        }
        let lw = w * 0.56 - gap * 0.5
        let rw = w - lw - gap
        let rh = (h - gap) / 2
        return [
            CGRect(x: x, y: y, width: lw, height: h),
            CGRect(x: x + lw + gap, y: y + rh + gap, width: rw, height: rh),
            CGRect(x: x + lw + gap, y: y, width: rw, height: rh)
        ]
    case 4:
        let cw = (w - gap) / 2
        let ch = (h - gap) / 2
        return [
            CGRect(x: x, y: y + ch + gap, width: cw, height: ch),
            CGRect(x: x + cw + gap, y: y + ch + gap, width: cw, height: ch),
            CGRect(x: x, y: y, width: cw, height: ch),
            CGRect(x: x + cw + gap, y: y, width: cw, height: ch)
        ]
    case 5:
        let topH = h * 0.54 - gap * 0.5
        let botH = h - topH - gap
        let tw = (w - gap) / 2
        let bw = (w - gap * 2) / 3
        return [
            CGRect(x: x, y: y + botH + gap, width: tw, height: topH),
            CGRect(x: x + tw + gap, y: y + botH + gap, width: tw, height: topH),
            CGRect(x: x, y: y, width: bw, height: botH),
            CGRect(x: x + bw + gap, y: y, width: bw, height: botH),
            CGRect(x: x + (bw + gap) * 2, y: y, width: bw, height: botH)
        ]
    default:
        // Dynamic balanced rows filling 100% stage width & height for any count >= 6
        let stageAspect = max(0.35, w / max(1, h))
        let targetCellAspect: CGFloat = 1.15
        let idealRows = sqrt(CGFloat(count) * targetCellAspect / stageAspect)
        let rows = max(2, min(count, Int(round(idealRows))))
        let baseCols = count / rows
        let rem = count % rows
        let rowH = (h - gap * CGFloat(rows - 1)) / CGFloat(rows)

        var rects: [CGRect] = []
        rects.reserveCapacity(count)
        for r in 0..<rows {
            // Top rows get the extra cell when remainder exists; CG y=0 is bottom so r=0 is top
            let colsInRow = baseCols + (r < rem ? 1 : 0)
            let cellW = (w - gap * CGFloat(colsInRow - 1)) / CGFloat(colsInRow)
            let rowY = y + CGFloat(rows - 1 - r) * (rowH + gap)
            for c in 0..<colsInRow {
                let cellX = x + CGFloat(c) * (cellW + gap)
                rects.append(CGRect(x: cellX, y: rowY, width: cellW, height: rowH))
            }
        }
        return rects
    }
}

// Pre-render the static Masquerade Playbill overlay (borders, corners, typography panel) ONCE per slide for super fast rendering!
func buildPlaybillOverlay(w: Int, h: Int, slide: SlideInput, overallProgress: CGFloat) -> CGImage? {
    let wf = CGFloat(w)
    let hf = CGFloat(h)
    let scale = min(wf, hf) / 1080.0
    let isPortrait = h > w

    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return nil
    }
    ctx.clear(CGRect(x: 0, y: 0, width: wf, height: hf))

    let margin = 28.0 * scale
    let outerFrame = CGRect(x: margin, y: margin, width: wf - margin * 2, height: hf - margin * 2)
    drawMasqueradeFrame(ctx: ctx, rect: outerFrame, scale: scale, alpha: 0.92)

    // Playbill Panel Rect
    let panelRect: CGRect
    if isPortrait {
        let ph = hf * 0.34
        panelRect = CGRect(x: margin + 22 * scale, y: margin + 22 * scale, width: wf - (margin + 22 * scale) * 2, height: ph)
    } else {
        let pw = wf * 0.305
        panelRect = CGRect(x: wf - margin - 22 * scale - pw, y: margin + 22 * scale, width: pw, height: hf - (margin + 22 * scale) * 2)
    }

    // Panel backdrop (frosted dark velvet #160717)
    let prr = CGPath(roundedRect: panelRect, cornerWidth: 10 * scale, cornerHeight: 10 * scale, transform: nil)
    ctx.saveGState()
    ctx.addPath(prr)
    ctx.setFillColor(AMColors.surface)
    ctx.fillPath()
    ctx.addPath(prr)
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.42))
    ctx.setLineWidth(1.2 * scale)
    ctx.strokePath()
    ctx.restoreGState()

    // Crimson left accent ribbon inside panel
    ctx.setFillColor(AMColors.crimsonLit)
    ctx.fill(CGRect(x: panelRect.minX, y: panelRect.minY + 18 * scale, width: 3.5 * scale, height: panelRect.height - 36 * scale))

    let px = panelRect.minX + 26 * scale
    let pw = panelRect.width - 52 * scale
    var curTop = panelRect.maxY - 28 * scale

    // 1. Act eyebrow + Part label
    let eyebrow = slide.part_label.isEmpty ? slide.act : "\(slide.act)   ·   \(slide.part_label)"
    let eyeFont = makeFont("STSongti-SC-Bold", size: 17 * scale)
    drawWrappedText(ctx: ctx, text: eyebrow, rect: CGRect(x: px, y: curTop - 28 * scale, width: pw, height: 28 * scale), font: eyeFont, color: AMColors.goldBright, alignment: .left, lineSpacing: 2)
    curTop -= 36 * scale

    // 2. Date + Weekday
    let dateStr = slide.weekday.isEmpty ? slide.date : "\(slide.date)  \(slide.weekday)"
    let dateFont = makeFont("STSongti-SC-Black", size: (isPortrait ? 34 : 38) * scale)
    drawWrappedText(ctx: ctx, text: dateStr, rect: CGRect(x: px, y: curTop - 52 * scale, width: pw, height: 52 * scale), font: dateFont, color: AMColors.ink, alignment: .left, lineSpacing: 2)
    curTop -= (isPortrait ? 52 : 60) * scale

    // 3. Apple Specific Locations — rendered as individual large gold-trimmed badges (no '、' separators)
    let locList = parseLocationBadges(slide.location)
    if !locList.isEmpty {
        let locFontSize: CGFloat = isPortrait
            ? (locList.count >= 3 ? 21 : 23) * scale
            : (locList.count >= 4 ? 22 : 24.5) * scale
        let locFont = makeFont("PingFangSC-Semibold", size: locFontSize)
        curTop = drawLocationBadges(
            ctx: ctx,
            locations: locList,
            x: px,
            topY: curTop,
            maxWidth: pw,
            font: locFont,
            scale: scale
        )
        curTop -= 6 * scale
    }

    // 4. Day Title (dynamically measured height so it never overlaps)
    if !slide.day_title.isEmpty {
        let titleFont = makeFont("STSongti-SC-Bold", size: (isPortrait ? 26 : 29) * scale)
        let measuredH = measureWrappedHeight(text: slide.day_title, width: pw, font: titleFont, lineSpacing: 6 * scale)
        let titleH = min(130 * scale, max(40 * scale, measuredH + 6 * scale))
        drawWrappedText(ctx: ctx, text: slide.day_title, rect: CGRect(x: px, y: curTop - titleH, width: pw, height: titleH), font: titleFont, color: AMColors.ink, alignment: .left, lineSpacing: 6 * scale)
        curTop -= (titleH + 10 * scale)
    }

    // 5. Antique gold & crimson diamond divider
    let divY = curTop - 4 * scale
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.55))
    ctx.setLineWidth(1.0 * scale)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: px, y: divY))
    ctx.addLine(to: CGPoint(x: px + pw, y: divY))
    ctx.strokePath()
    ctx.setFillColor(AMColors.crimsonLit)
    let dr = 4.5 * scale
    ctx.beginPath()
    ctx.move(to: CGPoint(x: px + pw * 0.5, y: divY + dr))
    ctx.addLine(to: CGPoint(x: px + pw * 0.5 + dr, y: divY))
    ctx.addLine(to: CGPoint(x: px + pw * 0.5, y: divY - dr))
    ctx.addLine(to: CGPoint(x: px + pw * 0.5 - dr, y: divY))
    ctx.closePath()
    ctx.fillPath()
    curTop -= 24 * scale

    // 6. Daily Summary Text (adaptive font size for longer summaries)
    let sum = slide.summary.trimmingCharacters(in: .whitespacesAndNewlines)
    if !sum.isEmpty {
        let availH = max(40 * scale, curTop - (panelRect.minY + 34 * scale))
        let fontSize: CGFloat
        if sum.count > 180 { fontSize = (isPortrait ? 16 : 17.5) * scale }
        else if sum.count > 90 { fontSize = (isPortrait ? 18 : 20.5) * scale }
        else { fontSize = (isPortrait ? 21 : 23.5) * scale }
        let bodyFont = makeFont("STSongti-SC-Regular", size: fontSize)
        drawWrappedText(ctx: ctx, text: sum, rect: CGRect(x: px, y: panelRect.minY + 34 * scale, width: pw, height: availH), font: bodyFont, color: AMColors.muted, alignment: .left, lineSpacing: 8 * scale)
    }

    // 7. Bottom subtle gold 2026 progress ribbon
    let barY = panelRect.minY + 14 * scale
    let barW = pw
    ctx.setFillColor(AMColors.withAlpha(AMColors.gold, 0.18))
    ctx.fill(CGRect(x: px, y: barY, width: barW, height: 3 * scale))
    ctx.setFillColor(AMColors.goldBright)
    ctx.fill(CGRect(x: px, y: barY, width: barW * max(0.02, min(1.0, overallProgress)), height: 3 * scale))

    return ctx.makeImage()
}

func drawCurtainCard(ctx: CGContext, w: CGFloat, h: CGFloat, title: String, subtitle: String, stats: String, avatar: CGImage?, timeSec: Double, alpha: CGFloat, isOutro: Bool) {
    let scale = min(w, h) / 1080.0
    // Abyssal velvet curtain background
    drawLinearGradient(ctx: ctx, rect: CGRect(x: 0, y: 0, width: w, height: h), colors: [AMColors.voidBg, AMColors.bg, AMColors.velvetDeep], start: CGPoint(x: 0, y: 0), end: CGPoint(x: w * 0.2, y: h))
    drawRadialGlow(ctx: ctx, center: CGPoint(x: w * 0.25, y: h * 0.78), radius: w * 0.55, color: AMColors.crimson, maxAlpha: 0.28 * alpha)
    drawRadialGlow(ctx: ctx, center: CGPoint(x: w * 0.78, y: h * 0.25), radius: w * 0.50, color: AMColors.violet, maxAlpha: 0.25 * alpha)
    drawStardust(ctx: ctx, w: w, h: h, timeSec: timeSec, alpha: alpha)

    let margin = 36.0 * scale
    drawMasqueradeFrame(ctx: ctx, rect: CGRect(x: margin, y: margin, width: w - margin * 2, height: h - margin * 2), scale: scale, alpha: 0.85 * alpha)

    // Optional Author Avatar Medallion on Intro
    var centerY = h * 0.52
    if !isOutro, let av = avatar {
        let avSize = 112.0 * scale
        let avRect = CGRect(x: (w - avSize) / 2, y: h * 0.68, width: avSize, height: avSize)
        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.beginPath()
        ctx.addEllipse(in: avRect)
        ctx.clip()
        ctx.draw(av, in: avRect)
        ctx.restoreGState()
        ctx.saveGState()
        ctx.setStrokeColor(AMColors.withAlpha(AMColors.goldBright, alpha))
        ctx.setLineWidth(2.5 * scale)
        ctx.strokeEllipse(in: avRect.insetBy(dx: -3 * scale, dy: -3 * scale))
        ctx.restoreGState()
        centerY = h * 0.48
    }

    // Motif line: ── ✦ ☾ ✦ ──
    let motifFont = makeFont("STSongti-SC-Regular", size: 26 * scale)
    drawWrappedText(ctx: ctx, text: "──  ✦  ☾  ✦  ──", rect: CGRect(x: w * 0.1, y: centerY + 105 * scale, width: w * 0.8, height: 44 * scale), font: motifFont, color: AMColors.withAlpha(AMColors.goldBright, alpha), alignment: .center)

    let titleFont = makeFont("STSongti-SC-Black", size: 70 * scale)
    let subFont = makeFont("STSongti-SC-Bold", size: 28 * scale)
    let statFont = makeFont("STSongti-SC-Regular", size: 22 * scale)

    drawWrappedText(ctx: ctx, text: title, rect: CGRect(x: w * 0.08, y: centerY - 20 * scale, width: w * 0.84, height: 120 * scale), font: titleFont, color: AMColors.withAlpha(AMColors.ink, alpha), alignment: .center, lineSpacing: 10)
    drawWrappedText(ctx: ctx, text: subtitle, rect: CGRect(x: w * 0.10, y: centerY - 105 * scale, width: w * 0.80, height: 70 * scale), font: subFont, color: AMColors.withAlpha(AMColors.goldBright, alpha), alignment: .center, lineSpacing: 6)
    drawWrappedText(ctx: ctx, text: stats, rect: CGRect(x: w * 0.10, y: centerY - 185 * scale, width: w * 0.80, height: 75 * scale), font: statFont, color: AMColors.withAlpha(AMColors.muted, alpha), alignment: .center, lineSpacing: 6)
}

func drawMasqueradeSlideFrame(
    ctx: CGContext,
    w: CGFloat,
    h: CGFloat,
    imgs: [CGImage],
    overlay: CGImage?,
    slide: SlideInput,
    slideProg: CGFloat,
    timeSec: Double,
    fadeAlpha: CGFloat,
    beatFlash: CGFloat
) {
    let scale = min(w, h) / 1080.0
    let isPortrait = h > w

    // 1. Abyssal stage backdrop
    drawLinearGradient(ctx: ctx, rect: CGRect(x: 0, y: 0, width: w, height: h), colors: [AMColors.voidBg, AMColors.bg, AMColors.bgSoft], start: CGPoint(x: 0, y: 0), end: CGPoint(x: w, y: h))

    // Ambient wash of primary photo
    if let first = imgs.first {
        let iw = CGFloat(first.width)
        let ih = CGFloat(first.height)
        let s = max(w / iw, h / ih) * 1.1
        ctx.saveGState()
        ctx.setAlpha(0.14 * fadeAlpha)
        ctx.draw(first, in: CGRect(x: (w - iw * s) / 2, y: (h - ih * s) / 2, width: iw * s, height: ih * s))
        ctx.restoreGState()
    }

    // Dual-stage crimson & violet spotlights pulsing softly with music energy + beatFlash
    let eBoost = CGFloat(min(1.0, slide.energy * 2.2))
    drawRadialGlow(ctx: ctx, center: CGPoint(x: w * 0.14, y: h * 0.88), radius: w * 0.55, color: AMColors.crimson, maxAlpha: (0.16 + 0.14 * eBoost + 0.22 * beatFlash) * fadeAlpha)
    drawRadialGlow(ctx: ctx, center: CGPoint(x: w * 0.86, y: h * 0.15), radius: w * 0.50, color: AMColors.violet, maxAlpha: (0.14 + 0.12 * eBoost) * fadeAlpha)
    drawStardust(ctx: ctx, w: w, h: h, timeSec: timeSec, alpha: fadeAlpha)

    // 2. Photo Stage Rect
    let margin = 28.0 * scale
    let stageRect: CGRect
    if isPortrait {
        let ph = h * 0.34
        let sy = margin + 22 * scale + ph + 16 * scale
        stageRect = CGRect(x: margin + 22 * scale, y: sy, width: w - (margin + 22 * scale) * 2, height: h - margin - 22 * scale - sy)
    } else {
        let pw = w * 0.305
        let sw = w - (margin + 22 * scale) * 2 - pw - 18 * scale
        stageRect = CGRect(x: margin + 22 * scale, y: margin + 22 * scale, width: sw, height: h - (margin + 22 * scale) * 2)
    }

    // Smooth ease-out beat punch + gentle Ken Burns zoom
    let punch = beatFlash * 0.045
    let zoom = 1.0 + 0.055 * slideProg + punch

    if !imgs.isEmpty {
        ctx.saveGState()
        ctx.setAlpha(fadeAlpha)
        let gridGap: CGFloat = imgs.count > 12 ? 6 * scale : (imgs.count > 6 ? 8 * scale : 10 * scale)
        let cellRadius: CGFloat = imgs.count > 12 ? 4 : 6
        let rects = computeBentoRects(count: imgs.count, stage: stageRect, gap: gridGap)
        for (i, img) in imgs.enumerated() {
            let r = rects[i]
            let imgAsp = CGFloat(img.width) / CGFloat(img.height)
            let boxAsp = r.width / r.height
            let useFit = (imgs.count == 1) && (imgAsp / boxAsp < 0.62 || imgAsp / boxAsp > 1.65)
            let panX: CGFloat = (i % 2 == 0) ? (slideProg - 0.5) : (0.5 - slideProg)
            let panY: CGFloat = (i % 3 == 0) ? (slideProg - 0.5) * 0.6 : 0.0
            drawPhotoCell(ctx: ctx, img: img, rect: r, zoom: zoom, panX: panX, panY: panY, scale: scale, fitMode: useFit, cornerRadius: cellRadius)
        }
        ctx.restoreGState()
    }

    // 3. Beat-hit golden rim bloom flash on high-impact drops
    if beatFlash > 0.02 {
        ctx.saveGState()
        ctx.setStrokeColor(AMColors.withAlpha(AMColors.goldBright, 0.65 * beatFlash))
        ctx.setLineWidth(6.0 * scale)
        ctx.stroke(stageRect)
        ctx.restoreGState()
    }

    // 4. Composite pre-rendered Playbill & Masquerade Frame overlay
    if let ov = overlay {
        ctx.saveGState()
        ctx.setAlpha(fadeAlpha)
        ctx.draw(ov, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.restoreGState()
    }
}

func mixAudio(videoUrl: URL, audioUrl: URL, finalUrl: URL) -> Bool {
    let comp = AVMutableComposition()
    let vAsset = AVURLAsset(url: videoUrl)
    let aAsset = AVURLAsset(url: audioUrl)

    guard let vTrack = vAsset.tracks(withMediaType: .video).first,
          let aTrack = aAsset.tracks(withMediaType: .audio).first,
          let compV = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
          let compA = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
        return false
    }

    let vDur = vAsset.duration
    let aDur = aAsset.duration
    do {
        try compV.insertTimeRange(CMTimeRange(start: .zero, duration: vDur), of: vTrack, at: .zero)
        var cursor = CMTime.zero
        while cursor < vDur {
            let remaining = CMTimeSubtract(vDur, cursor)
            let segDur = CMTimeMinimum(aDur, remaining)
            if segDur.seconds <= 0.05 { break }
            try compA.insertTimeRange(CMTimeRange(start: .zero, duration: segDur), of: aTrack, at: cursor)
            cursor = CMTimeAdd(cursor, segDur)
        }
    } catch {
        return false
    }

    let audioMix = AVMutableAudioMix()
    let params = AVMutableAudioMixInputParameters(track: compA)
    let fadeStart = CMTimeMakeWithSeconds(max(0, vDur.seconds - 2.5), preferredTimescale: 600)
    params.setVolumeRamp(fromStartVolume: 0.90, toEndVolume: 0.0, timeRange: CMTimeRange(start: fadeStart, end: vDur))
    audioMix.inputParameters = [params]

    try? FileManager.default.removeItem(at: finalUrl)
    guard let exporter = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
        return false
    }
    exporter.outputURL = finalUrl
    exporter.outputFileType = .mp4
    exporter.audioMix = audioMix

    let sema = DispatchSemaphore(value: 0)
    exporter.exportAsynchronously { sema.signal() }
    sema.wait()
    return exporter.status == .completed
}

// MARK: - Main
guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: video_maker <config.json>\n", stderr)
    exit(1)
}
let cfgPath = CommandLine.arguments[1]
guard let cfgData = try? Data(contentsOf: URL(fileURLWithPath: cfgPath)),
      let cfg = try? JSONDecoder().decode(VideoConfig.self, from: cfgData) else {
    fputs("Failed to read/parse config JSON\n", stderr)
    exit(1)
}

let W = cfg.width
let H = cfg.height
let FPS = Int32(cfg.fps)
let outUrl = URL(fileURLWithPath: cfg.output)
let hasBGM = (cfg.bgm_path != nil && !cfg.bgm_path!.isEmpty && FileManager.default.fileExists(atPath: cfg.bgm_path!))
let rawVideoUrl = hasBGM ? outUrl.deletingPathExtension().appendingPathExtension("silent.mp4") : outUrl

try? FileManager.default.removeItem(at: rawVideoUrl)
try? FileManager.default.removeItem(at: outUrl)

guard let writer = try? AVAssetWriter(outputURL: rawVideoUrl, fileType: .mp4) else {
    fputs("Failed to create AVAssetWriter\n", stderr)
    exit(2)
}

let videoSettings: [String: Any] = [
    AVVideoCodecKey: AVVideoCodecType.h264,
    AVVideoWidthKey: W,
    AVVideoHeightKey: H,
    AVVideoCompressionPropertiesKey: [
        AVVideoAverageBitRateKey: 9_000_000,
        AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
    ]
]
let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
writerInput.expectsMediaDataInRealTime = false

let pbAttrs: [String: Any] = [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    kCVPixelBufferWidthKey as String: W,
    kCVPixelBufferHeightKey as String: H
]
let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: writerInput, sourcePixelBufferAttributes: pbAttrs)
writer.add(writerInput)
writer.startWriting()
writer.startSession(atSourceTime: .zero)

var frameIdx: Int64 = 0
let avatarImg = cfg.avatar_path != nil ? loadCGImage(path: cfg.avatar_path!, maxPx: 256) : nil

func appendFrame(_ drawBlock: (CGContext) -> Void) {
    while !writerInput.isReadyForMoreMediaData {
        Thread.sleep(forTimeInterval: 0.003)
    }
    var pb: CVPixelBuffer?
    guard let pool = adaptor.pixelBufferPool,
          CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb) == kCVReturnSuccess,
          let pixelBuffer = pb else { return }
    CVPixelBufferLockBaseAddress(pixelBuffer, [])
    if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
        let bpr = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        if let ctx = CGContext(data: base, width: W, height: H, bitsPerComponent: 8, bytesPerRow: bpr, space: cs, bitmapInfo: bitmapInfo) {
            drawBlock(ctx)
        }
    }
    CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
    let pts = CMTime(value: frameIdx, timescale: FPS)
    adaptor.append(pixelBuffer, withPresentationTime: pts)
    frameIdx += 1
}

// 1. Opening Masquerade Curtain (0 .. intro_end)
let introEndFrame = Int(round(cfg.intro_end * Double(FPS)))
let introFade = max(1, Int(0.6 * Double(FPS)))
for f in 0..<introEndFrame {
    autoreleasepool {
        let aIn = min(1.0, CGFloat(f) / CGFloat(introFade))
        let aOut = min(1.0, CGFloat(introEndFrame - 1 - f) / CGFloat(introFade))
        let alpha = min(aIn, aOut)
        let tSec = Double(frameIdx) / Double(FPS)
        appendFrame { ctx in
            drawCurtainCard(ctx: ctx, w: CGFloat(W), h: CGFloat(H), title: cfg.title, subtitle: cfg.subtitle, stats: cfg.stats_line, avatar: avatarImg, timeSec: tSec, alpha: alpha, isOutro: false)
        }
    }
}
print("PROGRESS 4")
fflush(stdout)

// 2. Beat-Synced Slides
let totalSlides = cfg.slides.count
for (idx, slide) in cfg.slides.enumerated() {
    autoreleasepool {
        let targetEndFrame = max(Int(frameIdx) + 6, Int(round(slide.end_time * Double(FPS))))
        let nFrames = targetEndFrame - Int(frameIdx)
        let maxThumbPx = slide.images.count <= 1 ? 1600 : (slide.images.count <= 2 ? 1200 : (slide.images.count <= 6 ? 880 : (slide.images.count <= 12 ? 640 : 480)))
        let imgs = slide.images.compactMap { loadCGImage(path: $0, maxPx: maxThumbPx) }
        let overallProg = CGFloat(idx + 1) / CGFloat(max(1, totalSlides))
        let overlay = buildPlaybillOverlay(w: W, h: H, slide: slide, overallProgress: overallProg)

        let isFastCut = (slide.end_time - slide.start_time) < 1.0
        let fadeInF = max(1, Int((isFastCut ? 0.10 : 0.22) * Double(FPS)))
        let fadeOutF = max(1, Int((isFastCut ? 0.10 : 0.20) * Double(FPS)))
        let flashFrames = max(1, Int(0.24 * Double(FPS)))

        for f in 0..<nFrames {
            let prog = CGFloat(f) / CGFloat(max(1, nFrames - 1))
            let aIn = min(1.0, CGFloat(f + 1) / CGFloat(fadeInF))
            let aOut = min(1.0, CGFloat(nFrames - f) / CGFloat(fadeOutF))
            let alpha = min(aIn, aOut)
            let flashRaw = f < flashFrames ? (1.0 - CGFloat(f) / CGFloat(flashFrames)) : 0.0
            let beatFlash = flashRaw * flashRaw * CGFloat(slide.impact)
            let tSec = Double(frameIdx) / Double(FPS)
            appendFrame { ctx in
                drawMasqueradeSlideFrame(ctx: ctx, w: CGFloat(W), h: CGFloat(H), imgs: imgs, overlay: overlay, slide: slide, slideProg: prog, timeSec: tSec, fadeAlpha: alpha, beatFlash: beatFlash)
            }
        }
    }
    if (idx + 1) % 5 == 0 || idx == totalSlides - 1 {
        let pct = 4 + Int(Double(idx + 1) / Double(max(1, totalSlides)) * 86.0)
        print("PROGRESS \(pct)")
        fflush(stdout)
    }
}

// 3. Closing Masquerade Curtain (to total_duration)
let finalFrame = max(Int(frameIdx) + Int(2.5 * Double(FPS)), Int(round(cfg.total_duration * Double(FPS))))
let outroFrames = finalFrame - Int(frameIdx)
let outroFadeIn = max(1, Int(0.7 * Double(FPS)))
let outroFadeOut = max(1, Int(1.4 * Double(FPS)))
for f in 0..<outroFrames {
    autoreleasepool {
        let aIn = min(1.0, CGFloat(f) / CGFloat(outroFadeIn))
        let aOut = min(1.0, CGFloat(outroFrames - 1 - f) / CGFloat(outroFadeOut))
        let alpha = min(aIn, aOut)
        let tSec = Double(frameIdx) / Double(FPS)
        let oTitle = (cfg.outro_title?.isEmpty == false) ? cfg.outro_title! : "终幕致谢"
        let oSub = (cfg.outro_subtitle?.isEmpty == false) ? cfg.outro_subtitle! : "愿下一幕的星光与旅程，依然炽热"
        let oStats = (cfg.outro_stats?.isEmpty == false) ? cfg.outro_stats! : "未完待续"
        appendFrame { ctx in
            drawCurtainCard(ctx: ctx, w: CGFloat(W), h: CGFloat(H), title: oTitle, subtitle: oSub, stats: oStats, avatar: nil, timeSec: tSec, alpha: alpha, isOutro: true)
        }
    }
}

writerInput.markAsFinished()
let doneSema = DispatchSemaphore(value: 0)
writer.finishWriting { doneSema.signal() }
doneSema.wait()

if writer.status != .completed {
    fputs("Writer failed: \(writer.error?.localizedDescription ?? "unknown")\n", stderr)
    exit(3)
}

if hasBGM, let bgm = cfg.bgm_path {
    print("PROGRESS 94")
    fflush(stdout)
    let ok = mixAudio(videoUrl: rawVideoUrl, audioUrl: URL(fileURLWithPath: bgm), finalUrl: outUrl)
    try? FileManager.default.removeItem(at: rawVideoUrl)
    if !ok {
        fputs("Audio mix failed\n", stderr)
        exit(4)
    }
}

print("PROGRESS 100")
print("DONE \(cfg.output)")
fflush(stdout)
