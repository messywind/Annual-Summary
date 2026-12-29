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
    let is_drop: Bool?
    let act: String
    let date: String
    let prev_date: String?
    let next_date: String?
    let month_changed: Bool?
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

// MARK: - Ave Mujica / Prima Aurora Official Masquerade Palette
struct AMColors {
    static let voidBg       = CGColor(red: 0.035, green: 0.006, blue: 0.039, alpha: 1.0) // #09010a
    static let obsidian     = CGColor(red: 0.090, green: 0.008, blue: 0.047, alpha: 1.0) // #17020c (prima aurora official)
    static let bg           = CGColor(red: 0.055, green: 0.014, blue: 0.075, alpha: 1.0) // #0e0313
    static let bgSoft       = CGColor(red: 0.129, green: 0.094, blue: 0.114, alpha: 1.0) // #21181d (prima aurora official)
    static let surface      = CGColor(red: 0.092, green: 0.024, blue: 0.078, alpha: 0.92) // #170614
    static let velvetDeep   = CGColor(red: 0.224, green: 0.027, blue: 0.114, alpha: 1.0) // #39071d
    static let velvet       = CGColor(red: 0.365, green: 0.063, blue: 0.192, alpha: 1.0) // #5d1031 (official)
    static let bloodScarlet = CGColor(red: 0.545, green: 0.000, blue: 0.000, alpha: 1.0) // #8b0000 (avemujica official)
    static let crimson      = CGColor(red: 0.533, green: 0.067, blue: 0.267, alpha: 1.0) // #881144 (official #814)
    static let crimsonLit   = CGColor(red: 0.667, green: 0.086, blue: 0.337, alpha: 1.0) // #aa1656 (official)
    static let roseGlow     = CGColor(red: 0.860, green: 0.180, blue: 0.440, alpha: 1.0) // #db2e70
    static let violet       = CGColor(red: 0.255, green: 0.110, blue: 0.440, alpha: 1.0) // #411c70
    static let auroraWarm   = CGColor(red: 1.000, green: 0.918, blue: 0.792, alpha: 1.0) // #ffeaca (prima aurora candlelight)
    static let gold         = CGColor(red: 0.733, green: 0.600, blue: 0.333, alpha: 1.0) // #bb9955 (official #b95)
    static let goldBright   = CGColor(red: 0.945, green: 0.835, blue: 0.580, alpha: 1.0) // #f1d594
    static let ink          = CGColor(red: 0.972, green: 0.950, blue: 0.958, alpha: 1.0) // #f8f2f4
    static let muted        = CGColor(red: 0.815, green: 0.745, blue: 0.780, alpha: 1.0) // #d0bec7
    static let dim          = CGColor(red: 0.580, green: 0.490, blue: 0.545, alpha: 1.0) // #947d8b
    static let linkBlue     = CGColor(red: 0.420, green: 0.725, blue: 1.000, alpha: 1.0) // #6bb9ff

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

func makeParagraphStyle(alignment: CTTextAlignment, lineSpacing: CGFloat) -> CTParagraphStyle {
    return withUnsafePointer(to: alignment) { alignPtr in
        return withUnsafePointer(to: lineSpacing) { lsPtr in
            let settings: [CTParagraphStyleSetting] = [
                CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: alignPtr),
                CTParagraphStyleSetting(spec: .lineSpacingAdjustment, valueSize: MemoryLayout<CGFloat>.size, value: lsPtr)
            ]
            return CTParagraphStyleCreate(settings, settings.count)
        }
    }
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
    let pStyle = makeParagraphStyle(alignment: alignment, lineSpacing: lineSpacing)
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

func visibleSummaryCharCount(_ text: String) -> Int {
    guard let regex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\((https?://[^\s)]+|www\.[^\s)]+)\)|\*\*([^*]+)\*\*|(https?://[^\s<]+)"#, options: []) else {
        return text.count
    }
    let ns = text as NSString
    let matches = regex.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length))
    var out = ""
    var last = 0
    for m in matches {
        if m.range.location > last {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
        }
        if m.range(at: 1).location != NSNotFound {
            out += ns.substring(with: m.range(at: 1)) + " ↗"
        } else if m.range(at: 3).location != NSNotFound {
            out += ns.substring(with: m.range(at: 3))
        } else if m.range(at: 4).location != NSNotFound {
            let raw = ns.substring(with: m.range(at: 4)).replacingOccurrences(of: #"^https?://"#, with: "", options: .regularExpression)
            out += (raw.count > 30 ? String(raw.prefix(28)) + "…" : raw) + " ↗"
        }
        last = m.range.location + m.range.length
    }
    if last < ns.length {
        out += ns.substring(from: last)
    }
    return out.count
}

func drawRichSummaryText(
    ctx: CGContext,
    text: String,
    rect: CGRect,
    fontSize: CGFloat,
    color: CGColor,
    alignment: CTTextAlignment = .left,
    lineSpacing: CGFloat = 8
) {
    if text.isEmpty { return }
    let pStyle = makeParagraphStyle(alignment: alignment, lineSpacing: lineSpacing)
    let regularFont = makeFont("STSongti-SC-Regular", size: fontSize)
    let boldFont = makeFont("STSongti-SC-Bold", size: fontSize)
    let linkFont = makeFont("PingFangSC-Medium", size: fontSize)

    let baseAttrs: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): regularFont,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        NSAttributedString.Key(kCTParagraphStyleAttributeName as String): pStyle
    ]
    let boldAttrs: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): boldFont,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): AMColors.ink,
        NSAttributedString.Key(kCTParagraphStyleAttributeName as String): pStyle
    ]
    let linkAttrs: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): linkFont,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): AMColors.linkBlue,
        NSAttributedString.Key(kCTUnderlineStyleAttributeName as String): CTUnderlineStyle.single.rawValue,
        NSAttributedString.Key(kCTParagraphStyleAttributeName as String): pStyle
    ]

    let result = NSMutableAttributedString()
    let ns = text as NSString
    let pattern = #"\[([^\]]+)\]\((https?://[^\s)]+|www\.[^\s)]+)\)|\*\*([^*]+)\*\*|(https?://[^\s<]+)"#
    if let regex = try? NSRegularExpression(pattern: pattern, options: []) {
        let matches = regex.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length))
        var last = 0
        for m in matches {
            if m.range.location > last {
                let plain = ns.substring(with: NSRange(location: last, length: m.range.location - last))
                result.append(NSAttributedString(string: plain, attributes: baseAttrs))
            }
            if m.range(at: 1).location != NSNotFound {
                let label = ns.substring(with: m.range(at: 1))
                result.append(NSAttributedString(string: "\(label) ↗", attributes: linkAttrs))
            } else if m.range(at: 3).location != NSNotFound {
                let boldStr = ns.substring(with: m.range(at: 3))
                result.append(NSAttributedString(string: boldStr, attributes: boldAttrs))
            } else if m.range(at: 4).location != NSNotFound {
                let rawUrl = ns.substring(with: m.range(at: 4))
                let trimmed = rawUrl.replacingOccurrences(of: #"[.,;!?，。；！？]+$"#, with: "", options: .regularExpression)
                let tail = String(rawUrl.dropFirst(trimmed.count))
                let shortDisp = trimmed.replacingOccurrences(of: #"^https?://"#, with: "", options: .regularExpression)
                let disp = shortDisp.count > 32 ? String(shortDisp.prefix(30)) + "…" : shortDisp
                result.append(NSAttributedString(string: "\(disp) ↗", attributes: linkAttrs))
                if !tail.isEmpty {
                    result.append(NSAttributedString(string: tail, attributes: baseAttrs))
                }
            }
            last = m.range.location + m.range.length
        }
        if last < ns.length {
            result.append(NSAttributedString(string: ns.substring(from: last), attributes: baseAttrs))
        }
    } else {
        result.append(NSAttributedString(string: text, attributes: baseAttrs))
    }

    let framesetter = CTFramesetterCreateWithAttributedString(result as CFAttributedString)
    let path = CGPath(rect: rect, transform: nil)
    let frame = CTFramesetterCreateFrame(framesetter, CFRangeMake(0, result.length), path, nil)
    ctx.saveGState()
    ctx.textMatrix = .identity
    CTFrameDraw(frame, ctx)
    ctx.restoreGState()
}

func drawCenteredSingleLine(
    ctx: CGContext,
    text: String,
    centerX: CGFloat,
    baselineY: CGFloat,
    font: CTFont,
    color: CGColor
) {
    if text.isEmpty { return }
    let attrs: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
    ]
    let attrStr = NSAttributedString(string: text, attributes: attrs)
    let line = CTLineCreateWithAttributedString(attrStr as CFAttributedString)
    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    var leading: CGFloat = 0
    let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
    ctx.saveGState()
    ctx.textMatrix = .identity
    ctx.textPosition = CGPoint(x: centerX - width / 2.0, y: baselineY)
    CTLineDraw(line, ctx)
    ctx.restoreGState()
}

func measureWrappedHeight(text: String, width: CGFloat, font: CTFont, lineSpacing: CGFloat = 6) -> CGFloat {
    if text.isEmpty { return 0 }
    let pStyle = makeParagraphStyle(alignment: .left, lineSpacing: lineSpacing)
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

// MARK: - Vector Map-Pin Location Icon (Razor-sharp CoreGraphics teardrop pin with hollow inner circle)
func drawLocationPinIcon(ctx: CGContext, centerX: CGFloat, centerY: CGFloat, size: CGFloat, color: CGColor) {
    ctx.saveGState()
    let r = size * 0.36
    let headCY = centerY + size * 0.14
    let tipY = centerY - size * 0.46

    let pinPath = CGMutablePath()
    // Teardrop arc from -32 deg around top to 212 deg, converging cleanly to bottom tip
    let startAngle = -28.0 * CGFloat.pi / 180.0
    let endAngle = 208.0 * CGFloat.pi / 180.0
    pinPath.move(to: CGPoint(x: centerX, y: tipY))
    pinPath.addLine(to: CGPoint(x: centerX + r * cos(startAngle), y: headCY + r * sin(startAngle)))
    pinPath.addArc(center: CGPoint(x: centerX, y: headCY), radius: r, startAngle: startAngle, endAngle: endAngle, clockwise: false)
    pinPath.closeSubpath()

    // Inner hollow dot (even-odd fill creates crisp cutout hole!)
    let innerR = r * 0.42
    pinPath.addEllipse(in: CGRect(x: centerX - innerR, y: headCY - innerR, width: innerR * 2, height: innerR * 2))

    ctx.addPath(pinPath)
    ctx.setFillColor(color)
    ctx.fillPath(using: .evenOdd)
    ctx.restoreGState()
}

func drawLocationBadges(
    ctx: CGContext,
    locations: [String],
    x: CGFloat,
    topY: CGFloat,
    maxWidth: CGFloat,
    font: CTFont,
    scale: CGFloat,
    centered: Bool = false
) -> CGFloat {
    if locations.isEmpty { return topY }
    let padX = 13.0 * scale
    let padY = 6.5 * scale
    let gapX = 9.0 * scale
    let gapY = 9.0 * scale
    let lineH = ceil(CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font))
    let iconSize = lineH * 0.86
    let iconAdvance = iconSize + 6.0 * scale
    let singlePillH = lineH + padY * 2

    struct BadgeItem {
        let locText: String
        let width: CGFloat
        let height: CGFloat
    }
    var rows: [[BadgeItem]] = []
    var currentRow: [BadgeItem] = []
    var currentRowW: CGFloat = 0

    for loc in locations {
        let singleW = measureSingleLineWidth(text: loc, font: font)
        let neededW = iconAdvance + singleW + padX * 2
        if neededW <= maxWidth {
            let addW = currentRow.isEmpty ? neededW : (gapX + neededW)
            if !currentRow.isEmpty && currentRowW + addW > maxWidth {
                rows.append(currentRow)
                currentRow = [BadgeItem(locText: loc, width: neededW, height: singlePillH)]
                currentRowW = neededW
            } else {
                currentRow.append(BadgeItem(locText: loc, width: neededW, height: singlePillH))
                currentRowW += addW
            }
        } else {
            if !currentRow.isEmpty {
                rows.append(currentRow)
                currentRow = []
                currentRowW = 0
            }
            let innerTextW = max(40, maxWidth - padX * 2 - iconAdvance)
            let textH = max(lineH, measureWrappedHeight(text: loc, width: innerTextW, font: font, lineSpacing: 4 * scale))
            rows.append([BadgeItem(locText: loc, width: maxWidth, height: textH + padY * 2)])
        }
    }
    if !currentRow.isEmpty { rows.append(currentRow) }

    var curTop = topY
    for row in rows {
        let rowTotalW = row.reduce(0.0) { $0 + $1.width } + gapX * CGFloat(max(0, row.count - 1))
        let rowH = row.map { $0.height }.max() ?? singlePillH
        var curX = centered ? (x + (maxWidth - rowTotalW) / 2.0) : x

        for item in row {
            let pillRect = CGRect(x: curX, y: curTop - item.height, width: item.width, height: item.height)
            let rr = CGPath(roundedRect: pillRect, cornerWidth: 7.5 * scale, cornerHeight: 7.5 * scale, transform: nil)
            ctx.saveGState()
            ctx.addPath(rr)
            ctx.setFillColor(AMColors.withAlpha(AMColors.velvet, 0.56))
            ctx.fillPath()
            ctx.addPath(rr)
            ctx.setStrokeColor(AMColors.withAlpha(AMColors.goldBright, 0.65))
            ctx.setLineWidth(1.15 * scale)
            ctx.strokePath()
            ctx.restoreGState()

            // Draw crisp vector Location Pin Icon at top-left of badge text
            let pinCX = pillRect.minX + padX + iconSize * 0.45
            let pinCY = pillRect.maxY - padY - lineH * 0.48
            drawLocationPinIcon(ctx: ctx, centerX: pinCX, centerY: pinCY, size: iconSize, color: AMColors.crimsonLit)
            drawLocationPinIcon(ctx: ctx, centerX: pinCX, centerY: pinCY + 0.5 * scale, size: iconSize * 0.90, color: AMColors.goldBright)

            let innerTextW = item.width - padX * 2 - iconAdvance
            drawWrappedText(
                ctx: ctx,
                text: item.locText,
                rect: CGRect(x: pillRect.minX + padX + iconAdvance, y: pillRect.minY + padY - 1 * scale, width: innerTextW + 4 * scale, height: item.height - padY * 2 + 4 * scale),
                font: font,
                color: AMColors.goldBright,
                alignment: .left,
                lineSpacing: 4 * scale
            )
            curX += item.width + gapX
        }
        curTop -= (rowH + gapY)
    }

    return curTop
}

// IMPORTANT: Always extend gradient before start & after end so corners NEVER retain stale CVPixelBufferPool pixels!
func drawLinearGradient(ctx: CGContext, rect: CGRect, colors: [CGColor], start: CGPoint, end: CGPoint) {
    if let grad = CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: nil) {
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.drawLinearGradient(grad, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }
}

func drawRadialGlow(ctx: CGContext, center: CGPoint, radius: CGFloat, color: CGColor, maxAlpha: CGFloat) {
    if radius <= 0 || maxAlpha <= 0.001 { return }
    let c1 = AMColors.withAlpha(color, maxAlpha)
    let c2 = AMColors.withAlpha(color, 0.0)
    if let grad = CGGradient(colorsSpace: cs, colors: [c1, c2] as CFArray, locations: [0.0, 1.0]) {
        ctx.saveGState()
        ctx.drawRadialGradient(grad, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
        ctx.restoreGState()
    }
}

// MARK: - Ave Mujica Signature Visual Motifs (Clockwork Gears, Crescent Moon, Rose Window, Downlights, Rose Petals, Mask)

// 1. Intricate Astronomical Clockwork Gear & Astrolabe Ring (Moon & Gear destiny motif)
func drawClockworkGear(
    ctx: CGContext,
    center: CGPoint,
    radius: CGFloat,
    teeth: Int,
    rotation: CGFloat,
    color: CGColor,
    alpha: CGFloat,
    scale: CGFloat
) {
    if alpha <= 0.005 { return }
    ctx.saveGState()
    ctx.setAlpha(alpha)
    ctx.translateBy(x: center.x, y: center.y)
    ctx.rotate(by: rotation)

    let outerR = radius
    let toothBaseR = radius * 0.90
    let rimInnerR = radius * 0.74
    let hubR = radius * 0.24

    // Gear teeth ring
    ctx.setStrokeColor(color)
    ctx.setLineWidth(1.4 * scale)
    let step = (2.0 * CGFloat.pi) / CGFloat(max(6, teeth))
    let gearPath = CGMutablePath()
    for i in 0..<teeth {
        let a0 = CGFloat(i) * step
        let a1 = a0 + step * 0.22
        let a2 = a0 + step * 0.48
        let a3 = a0 + step * 0.70
        let p0 = CGPoint(x: toothBaseR * cos(a0), y: toothBaseR * sin(a0))
        let p1 = CGPoint(x: outerR * cos(a1), y: outerR * sin(a1))
        let p2 = CGPoint(x: outerR * cos(a2), y: outerR * sin(a2))
        let p3 = CGPoint(x: toothBaseR * cos(a3), y: toothBaseR * sin(a3))
        if i == 0 { gearPath.move(to: p0) } else { gearPath.addLine(to: p0) }
        gearPath.addLine(to: p1)
        gearPath.addLine(to: p2)
        gearPath.addLine(to: p3)
    }
    gearPath.closeSubpath()
    ctx.addPath(gearPath)
    ctx.strokePath()

    // Inner concentric astrolabe rings & Roman spokes
    ctx.strokeEllipse(in: CGRect(x: -rimInnerR, y: -rimInnerR, width: rimInnerR * 2, height: rimInnerR * 2))
    ctx.strokeEllipse(in: CGRect(x: -hubR, y: -hubR, width: hubR * 2, height: hubR * 2))

    let spokes = 6
    for s in 0..<spokes {
        let ang = CGFloat(s) * (2.0 * CGFloat.pi / CGFloat(spokes))
        ctx.beginPath()
        ctx.move(to: CGPoint(x: hubR * cos(ang), y: hubR * sin(ang)))
        ctx.addLine(to: CGPoint(x: rimInnerR * cos(ang), y: rimInnerR * sin(ang)))
        ctx.strokePath()
    }

    // Fine astronomical degree ticks inside rim
    let tickOuter = rimInnerR * 0.94
    let tickInner = rimInnerR * 0.85
    ctx.setLineWidth(0.8 * scale)
    for t in 0..<36 {
        let ang = CGFloat(t) * (2.0 * CGFloat.pi / 36.0)
        let inner = (t % 3 == 0) ? (rimInnerR * 0.80) : tickInner
        ctx.beginPath()
        ctx.move(to: CGPoint(x: inner * cos(ang), y: inner * sin(ang)))
        ctx.addLine(to: CGPoint(x: tickOuter * cos(ang), y: tickOuter * sin(ang)))
        ctx.strokePath()
    }
    ctx.restoreGState()
}

// 2. Razor-Sharp Gothic Crescent Moon (avemujica moon-r.svg motif)
func drawCrescentMoon(ctx: CGContext, center: CGPoint, radius: CGFloat, tilt: CGFloat, alpha: CGFloat, scale: CGFloat) {
    if alpha <= 0.005 { return }
    drawRadialGlow(ctx: ctx, center: center, radius: radius * 2.4, color: AMColors.crimsonLit, maxAlpha: 0.20 * alpha)
    drawRadialGlow(ctx: ctx, center: center, radius: radius * 1.5, color: AMColors.auroraWarm, maxAlpha: 0.16 * alpha)

    ctx.saveGState()
    ctx.setAlpha(alpha)
    ctx.translateBy(x: center.x, y: center.y)
    ctx.rotate(by: tilt)

    // Build crisp crescent via outer circle minus shifted inner circle in offscreen or path intersection
    // Exact geometric two-arc crescent path!
    let R = radius
    let d: CGFloat = radius * 0.36
    let R2: CGFloat = radius * 0.88
    // Intersection of x^2 + y^2 = R^2 and (x - d)^2 + y^2 = R2^2
    let ix = (R * R - R2 * R2 + d * d) / (2.0 * d)
    let iy = sqrt(max(0, R * R - ix * ix))
    let a1 = atan2(iy, ix)
    let a2 = atan2(iy, ix - d)

    let moonPath = CGMutablePath()
    moonPath.addArc(center: .zero, radius: R, startAngle: a1, endAngle: -a1, clockwise: false)
    moonPath.addArc(center: CGPoint(x: d, y: 0), radius: R2, startAngle: -a2, endAngle: a2, clockwise: true)
    moonPath.closeSubpath()

    ctx.addPath(moonPath)
    ctx.setFillColor(AMColors.goldBright)
    ctx.fillPath()

    // Hanging tiny 4-point star jewel inside the crescent hollow
    let sx = d * 0.55
    let sr = radius * 0.16
    let star = CGMutablePath()
    star.move(to: CGPoint(x: sx, y: sr))
    star.addQuadCurve(to: CGPoint(x: sx + sr, y: 0), control: CGPoint(x: sx + sr * 0.18, y: sr * 0.18))
    star.addQuadCurve(to: CGPoint(x: sx, y: -sr), control: CGPoint(x: sx + sr * 0.18, y: -sr * 0.18))
    star.addQuadCurve(to: CGPoint(x: sx - sr, y: 0), control: CGPoint(x: sx - sr * 0.18, y: -sr * 0.18))
    star.addQuadCurve(to: CGPoint(x: sx, y: sr), control: CGPoint(x: sx - sr * 0.18, y: sr * 0.18))
    ctx.addPath(star)
    ctx.setFillColor(AMColors.auroraWarm)
    ctx.fillPath()

    ctx.restoreGState()
}

// 3. Stylized Venetian Masquerade Half-Mask Emblem (Secret Masquerade motif)
func drawMasqueradeMaskEmblem(ctx: CGContext, center: CGPoint, width: CGFloat, alpha: CGFloat, scale: CGFloat) {
    if alpha <= 0.005 { return }
    ctx.saveGState()
    ctx.setAlpha(alpha)
    let hw = width * 0.5
    let hh = width * 0.24
    ctx.translateBy(x: center.x, y: center.y)

    let mask = CGMutablePath()
    // Sweeping winged masquerade silhouette
    mask.move(to: CGPoint(x: 0, y: hh * 0.55))
    mask.addCurve(to: CGPoint(x: hw, y: hh * 0.95), control1: CGPoint(x: hw * 0.35, y: hh * 1.15), control2: CGPoint(x: hw * 0.72, y: hh * 1.10))
    mask.addCurve(to: CGPoint(x: hw * 0.72, y: -hh * 0.75), control1: CGPoint(x: hw * 1.05, y: hh * 0.20), control2: CGPoint(x: hw * 0.92, y: -hh * 0.55))
    mask.addCurve(to: CGPoint(x: 0, y: -hh * 0.95), control1: CGPoint(x: hw * 0.45, y: -hh * 0.95), control2: CGPoint(x: hw * 0.16, y: -hh * 0.30))
    mask.addCurve(to: CGPoint(x: -hw * 0.72, y: -hh * 0.75), control1: CGPoint(x: -hw * 0.16, y: -hh * 0.30), control2: CGPoint(x: -hw * 0.45, y: -hh * 0.95))
    mask.addCurve(to: CGPoint(x: -hw, y: hh * 0.95), control1: CGPoint(x: -hw * 0.92, y: -hh * 0.55), control2: CGPoint(x: -hw * 1.05, y: hh * 0.20))
    mask.addCurve(to: CGPoint(x: 0, y: hh * 0.55), control1: CGPoint(x: -hw * 0.72, y: hh * 1.10), control2: CGPoint(x: -hw * 0.35, y: hh * 1.15))
    mask.closeSubpath()

    // Almond eye cutouts
    for side in [-1.0, 1.0] as [CGFloat] {
        let ex = side * hw * 0.44
        let ew = hw * 0.30
        let eh = hh * 0.34
        mask.move(to: CGPoint(x: ex - ew, y: 0))
        mask.addQuadCurve(to: CGPoint(x: ex + ew, y: hh * 0.12 * side * side), control: CGPoint(x: ex, y: eh * 1.25))
        mask.addQuadCurve(to: CGPoint(x: ex - ew, y: 0), control: CGPoint(x: ex, y: -eh * 1.05))
        mask.closeSubpath()
    }

    ctx.addPath(mask)
    ctx.setFillColor(AMColors.withAlpha(AMColors.velvet, 0.65))
    ctx.fillPath(using: .evenOdd)

    ctx.addPath(mask)
    ctx.setStrokeColor(AMColors.goldBright)
    ctx.setLineWidth(1.5 * scale)
    ctx.strokePath()
    ctx.restoreGState()
}

// 4. Overhead Stage Downlight Cones (sw-Deco_Downlight volumetric theater beams swaying with music!)
func drawStageDownlights(ctx: CGContext, w: CGFloat, h: CGFloat, timeSec: Double, energy: CGFloat, beatFlash: CGFloat) {
    let beams: [(CGFloat, CGFloat, CGColor, Double)] = [
        (w * 0.18,  0.14, AMColors.crimsonLit, 0.0),
        (w * 0.52, -0.06, AMColors.auroraWarm, 1.9),
        (w * 0.82, -0.16, AMColors.violet,     3.7)
    ]
    for (originX, baseTilt, col, phase) in beams {
        let sway = CGFloat(sin(timeSec * 0.65 + phase)) * 0.07
        let tilt = baseTilt + sway
        let topW = w * 0.035
        let botW = w * 0.30
        let botX = originX + tilt * h

        let cone = CGMutablePath()
        cone.move(to: CGPoint(x: originX - topW, y: h))
        cone.addLine(to: CGPoint(x: originX + topW, y: h))
        cone.addLine(to: CGPoint(x: botX + botW, y: 0))
        cone.addLine(to: CGPoint(x: botX - botW, y: 0))
        cone.closeSubpath()

        let peakA = min(0.28, 0.055 + 0.08 * energy + 0.14 * beatFlash)
        ctx.saveGState()
        ctx.addPath(cone)
        ctx.clip()
        if let grad = CGGradient(
            colorsSpace: cs,
            colors: [AMColors.withAlpha(col, peakA), AMColors.withAlpha(col, 0.0)] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: originX, y: h), end: CGPoint(x: botX, y: h * 0.08), options: [])
        }
        ctx.restoreGState()
    }
}

// 5. Tumbling Crimson Rose Petals & Rising Golden Stardust
func drawRosePetalsAndStardust(ctx: CGContext, w: CGFloat, h: CGFloat, timeSec: Double, energy: CGFloat, alpha: CGFloat) {
    if alpha <= 0.01 { return }
    ctx.saveGState()
    // Golden stardust motes rising softly
    for i in 0..<34 {
        let seed = Double(i) * 1.6180339887
        let bx = CGFloat((sin(seed * 12.9898) * 43758.5453).truncatingRemainder(dividingBy: 1.0))
        let xFrac = bx < 0 ? bx + 1 : bx
        let speed = 0.018 + Double(i % 5) * 0.007
        let yRaw = (seed * 0.37 + timeSec * speed).truncatingRemainder(dividingBy: 1.0)
        let x = xFrac * w + CGFloat(sin(timeSec * 0.9 + seed) * 16.0)
        let y = CGFloat(yRaw) * h
        let rad = CGFloat(1.1 + Double(i % 3) * 0.9)
        let twinkle = CGFloat(0.25 + 0.42 * (0.5 + 0.5 * sin(timeSec * 2.8 + seed * 5.0)))
        ctx.setFillColor(AMColors.withAlpha(i % 4 == 0 ? AMColors.auroraWarm : AMColors.goldBright, twinkle * alpha))
        ctx.fillEllipse(in: CGRect(x: x - rad, y: y - rad, width: rad * 2, height: rad * 2))
    }

    // 16 Crimson Rose Petals drifting & fluttering diagonally downward
    let speedBoost = 1.0 + Double(energy) * 0.55
    for i in 0..<16 {
        let seed = Double(i) * 2.3999632
        let rx = (sin(seed * 78.233) * 43758.5453).truncatingRemainder(dividingBy: 1.0)
        let startX = CGFloat(rx < 0 ? rx + 1 : rx)
        let fallSpeed = (0.032 + Double(i % 4) * 0.011) * speedBoost
        let prog = (seed * 0.41 + timeSec * fallSpeed).truncatingRemainder(dividingBy: 1.0)
        let y = (1.0 - CGFloat(prog)) * (h + 40) - 20
        let sway = CGFloat(sin(timeSec * 1.4 + seed * 3.0)) * 34.0
        let x = (startX * w + sway - CGFloat(prog) * w * 0.10 + w).truncatingRemainder(dividingBy: w)
        let rot = CGFloat(timeSec * (1.1 + Double(i % 3) * 0.4) + seed)
        let flutter = CGFloat(0.45 + 0.55 * abs(cos(timeSec * 2.2 + seed)))
        let pw = CGFloat(6.5 + Double(i % 3) * 2.4) * (min(w, h) / 1080.0)
        let ph = pw * 0.62 * flutter

        ctx.saveGState()
        ctx.translateBy(x: x, y: y)
        ctx.rotate(by: rot)
        let petal = CGMutablePath()
        petal.move(to: CGPoint(x: -pw, y: 0))
        petal.addQuadCurve(to: CGPoint(x: pw, y: 0), control: CGPoint(x: 0, y: ph * 1.4))
        petal.addQuadCurve(to: CGPoint(x: -pw, y: 0), control: CGPoint(x: 0, y: -ph * 0.9))
        ctx.addPath(petal)
        let col = (i % 3 == 0) ? AMColors.roseGlow : AMColors.crimsonLit
        ctx.setFillColor(AMColors.withAlpha(col, 0.36 * alpha))
        ctx.fillPath()
        ctx.restoreGState()
    }
    ctx.restoreGState()
}

// 6. Gothic Double-Mitered Rose-Vine Frame (inspired by prima aurora corner SVG + Latin theatre inscription)
func drawMasqueradeFrame(ctx: CGContext, rect: CGRect, scale: CGFloat, alpha: CGFloat = 1.0, showInscription: Bool = true) {
    ctx.saveGState()
    ctx.setAlpha(alpha)

    // Outer antique brass border
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.68))
    ctx.setLineWidth(1.6 * scale)
    ctx.stroke(rect)

    // Inner filigree border with chamfered diamonds
    let inset = 8.0 * scale
    let inner = rect.insetBy(dx: inset, dy: inset)
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.36))
    ctx.setLineWidth(0.95 * scale)
    ctx.stroke(inner)

    // Top classical Ave Mujica inscription centered inside the top double-border gap
    if showInscription {
        let insc = "✦   AVE MUJICA  ·  MASQUERADE CHRONICLE  ·  PRIMA AURORA   ✦"
        let inscFont = makeFont("TimesNewRomanPS-BoldMT", size: 11.5 * scale)
        let iw = measureSingleLineWidth(text: insc, font: inscFont) + 28 * scale
        let plateRect = CGRect(x: rect.midX - iw / 2, y: rect.maxY - 10 * scale, width: iw, height: 18 * scale)
        ctx.setFillColor(AMColors.voidBg)
        ctx.fill(plateRect)
        drawCenteredSingleLine(ctx: ctx, text: insc, centerX: rect.midX, baselineY: rect.maxY - 4.5 * scale, font: inscFont, color: AMColors.withAlpha(AMColors.goldBright, 0.82))
    }

    // 4 Gothic Rose-Thorn & Double-Bevel Corners (from prima aurora corner ornament)
    let arm = 44.0 * scale
    let corners: [(CGPoint, CGFloat, CGFloat)] = [
        (CGPoint(x: rect.minX, y: rect.maxY),  1, -1),
        (CGPoint(x: rect.maxX, y: rect.maxY), -1, -1),
        (CGPoint(x: rect.minX, y: rect.minY),  1,  1),
        (CGPoint(x: rect.maxX, y: rect.minY), -1,  1)
    ]
    for (pt, sx, sy) in corners {
        ctx.saveGState()
        ctx.translateBy(x: pt.x, y: pt.y)
        ctx.scaleBy(x: sx, y: sy)

        // Bright gold outer L-bracket with thorn spearhead tips
        ctx.setStrokeColor(AMColors.goldBright)
        ctx.setLineWidth(2.2 * scale)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: 0, y: arm))
        ctx.addLine(to: CGPoint(x: 0, y: 0))
        ctx.addLine(to: CGPoint(x: arm, y: 0))
        ctx.strokePath()

        // Curling rose-vine scroll inside corner
        ctx.setStrokeColor(AMColors.withAlpha(AMColors.crimsonLit, 0.85))
        ctx.setLineWidth(1.4 * scale)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: 6 * scale, y: 28 * scale))
        ctx.addCurve(to: CGPoint(x: 28 * scale, y: 6 * scale), control1: CGPoint(x: 22 * scale, y: 26 * scale), control2: CGPoint(x: 26 * scale, y: 22 * scale))
        ctx.strokePath()

        // Crimson rose-petal diamond + bright gold pin jewel
        let d = 13.5 * scale
        let r = 6.5 * scale
        ctx.setFillColor(AMColors.withAlpha(AMColors.crimsonLit, 0.92))
        ctx.beginPath()
        ctx.move(to: CGPoint(x: d, y: d - r))
        ctx.addLine(to: CGPoint(x: d + r, y: d))
        ctx.addLine(to: CGPoint(x: d, y: d + r))
        ctx.addLine(to: CGPoint(x: d - r, y: d))
        ctx.closePath()
        ctx.fillPath()

        ctx.setFillColor(AMColors.goldBright)
        let pr = 2.6 * scale
        ctx.fillEllipse(in: CGRect(x: d - pr, y: d - pr, width: pr * 2, height: pr * 2))

        ctx.restoreGState()
    }
    ctx.restoreGState()
}

// MARK: - Photo Cell & Xiaohongshu Waterfall Masonry Layout

struct MasonryCell {
    let rect: CGRect
    let col: Int
}

// Editorial Layout Engine:
// - 1..4 photos: aspect-aware portrait/landscape theater panels (protects tall & long photos!)
// - 5+ photos: Xiaohongshu-style Staggered Waterfall Masonry (瀑布流) preserving each photo's natural aspect ratio while filling 100% of every column!
func computeWaterfallOrBentoCells(images: [CGImage], stage: CGRect, gap: CGFloat) -> [MasonryCell] {
    let count = images.count
    if count <= 0 { return [] }
    let x = stage.minX
    let y = stage.minY
    let w = stage.width
    let h = stage.height
    let aspects = images.map { CGFloat($0.width) / max(1, CGFloat($0.height)) }
    let avgAsp = aspects.reduce(0, +) / CGFloat(count)
    let portraitCount = aspects.filter { $0 < 0.88 }.count
    let isStagePortrait = h > w * 1.12

    switch count {
    case 1:
        return [MasonryCell(rect: stage, col: 0)]
    case 2:
        if isStagePortrait || (avgAsp > 1.38 && portraitCount == 0) {
            let ch = (h - gap) / 2
            return [
                MasonryCell(rect: CGRect(x: x, y: y + ch + gap, width: w, height: ch), col: 0),
                MasonryCell(rect: CGRect(x: x, y: y, width: w, height: ch), col: 0)
            ]
        }
        let cw = (w - gap) / 2
        return [
            MasonryCell(rect: CGRect(x: x, y: y, width: cw, height: h), col: 0),
            MasonryCell(rect: CGRect(x: x + cw + gap, y: y, width: cw, height: h), col: 1)
        ]
    case 3:
        if !isStagePortrait && portraitCount >= 2 {
            let cw = (w - gap * 2) / 3
            return (0..<3).map { i in
                MasonryCell(rect: CGRect(x: x + CGFloat(i) * (cw + gap), y: y, width: cw, height: h), col: i)
            }
        }
        if isStagePortrait {
            let topH = h * 0.54 - gap * 0.5
            let botH = h - topH - gap
            let bw = (w - gap) / 2
            return [
                MasonryCell(rect: CGRect(x: x, y: y + botH + gap, width: w, height: topH), col: 0),
                MasonryCell(rect: CGRect(x: x, y: y, width: bw, height: botH), col: 0),
                MasonryCell(rect: CGRect(x: x + bw + gap, y: y, width: bw, height: botH), col: 1)
            ]
        }
        let lw = aspects[0] < 0.9 ? (w * 0.44 - gap * 0.5) : (w * 0.56 - gap * 0.5)
        let rw = w - lw - gap
        let rh = (h - gap) / 2
        return [
            MasonryCell(rect: CGRect(x: x, y: y, width: lw, height: h), col: 0),
            MasonryCell(rect: CGRect(x: x + lw + gap, y: y + rh + gap, width: rw, height: rh), col: 1),
            MasonryCell(rect: CGRect(x: x + lw + gap, y: y, width: rw, height: rh), col: 1)
        ]
    case 4:
        if !isStagePortrait && portraitCount >= 3 {
            let cw = (w - gap * 3) / 4
            return (0..<4).map { i in
                MasonryCell(rect: CGRect(x: x + CGFloat(i) * (cw + gap), y: y, width: cw, height: h), col: i)
            }
        }
        // 2-column staggered waterfall even for 4 mixed photos!
        return buildWaterfallColumns(aspects: aspects, stage: stage, cols: 2, gap: gap)
    default:
        // Xiaohongshu Waterfall Masonry for 5..30+ photos!
        let cols: Int
        if isStagePortrait {
            cols = count <= 8 ? 2 : (count <= 16 ? 3 : 4)
        } else {
            if count <= 8 { cols = 3 }
            else if count <= 15 { cols = 4 }
            else if count <= 24 { cols = 5 }
            else { cols = 6 }
        }
        return buildWaterfallColumns(aspects: aspects, stage: stage, cols: cols, gap: gap)
    }
}

func buildWaterfallColumns(aspects: [CGFloat], stage: CGRect, cols: Int, gap: CGFloat) -> [MasonryCell] {
    let n = aspects.count
    let safeCols = max(2, min(cols, n))
    let colW = (stage.width - gap * CGFloat(safeCols - 1)) / CGFloat(safeCols)

    // Assign each photo to the currently shortest column using natural card height (clamped gently so no extreme strip crushes neighbors)
    var colItems = [[(idx: Int, rawH: CGFloat)]](repeating: [], count: safeCols)
    var colHeights = [CGFloat](repeating: 0, count: safeCols)

    for (i, asp) in aspects.enumerated() {
        let clampedAsp = max(0.58, min(1.58, asp))
        // Add subtle organic rhythm (+-7%) when all photos have identical aspect ratio so columns still stagger like Xiaohongshu!
        let rhythm: CGFloat = 1.0 + CGFloat((i % 3) - 1) * 0.08
        let cardH = (colW / clampedAsp) * rhythm

        // First fill 1 item per column so no column is ever empty, then greedy shortest-column
        let targetCol: Int
        if i < safeCols {
            targetCol = i
        } else {
            targetCol = colHeights.enumerated().min(by: { $0.element < $1.element })?.offset ?? (i % safeCols)
        }
        colItems[targetCol].append((idx: i, rawH: cardH))
        colHeights[targetCol] += cardH + gap
    }

    // Normalize each column vertically so every column spans 100% of stage.height cleanly from top to bottom!
    var results = [MasonryCell](repeating: MasonryCell(rect: stage, col: 0), count: n)
    for c in 0..<safeCols {
        let items = colItems[c]
        if items.isEmpty { continue }
        let totalGap = gap * CGFloat(max(0, items.count - 1))
        let availH = max(40, stage.height - totalGap)
        let rawSum = max(1, items.reduce(0.0) { $0 + $1.rawH })
        let colX = stage.minX + CGFloat(c) * (colW + gap)

        var curTop = stage.maxY
        for (k, entry) in items.enumerated() {
            let hScaled = (k == items.count - 1)
                ? max(20, curTop - stage.minY)
                : round((entry.rawH / rawSum) * availH)
            let cellRect = CGRect(x: colX, y: curTop - hScaled, width: colW, height: hScaled)
            results[entry.idx] = MasonryCell(rect: cellRect, col: c)
            curTop -= (hScaled + gap)
        }
    }
    return results
}

func drawPhotoCell(
    ctx: CGContext,
    img: CGImage,
    rect: CGRect,
    zoom: CGFloat,
    panX: CGFloat,
    panY: CGFloat,
    scale: CGFloat,
    fitMode: Bool = false,
    cornerRadius: CGFloat = 7
) {
    ctx.saveGState()
    let rr = CGPath(roundedRect: rect, cornerWidth: cornerRadius * scale, cornerHeight: cornerRadius * scale, transform: nil)
    ctx.addPath(rr)
    ctx.clip()

    let iw = CGFloat(img.width)
    let ih = CGFloat(img.height)

    if fitMode {
        ctx.setFillColor(AMColors.obsidian)
        ctx.fill(rect)
        let bgS = max(rect.width / iw, rect.height / ih) * 1.15
        ctx.saveGState()
        ctx.setAlpha(0.24)
        ctx.draw(img, in: CGRect(x: rect.midX - iw * bgS / 2, y: rect.midY - ih * bgS / 2, width: iw * bgS, height: ih * bgS))
        ctx.restoreGState()

        let pad = 5.0 * scale
        let availW = max(20, rect.width - pad * 2)
        let availH = max(20, rect.height - pad * 2)
        let fgZoom = 1.0 + (zoom - 1.0) * 0.45
        let fgS = min(availW / iw, availH / ih) * min(1.03, fgZoom)
        let dw = iw * fgS
        let dh = ih * fgS
        let fgRect = CGRect(x: rect.midX - dw / 2, y: rect.midY - dh / 2, width: dw, height: dh)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -4 * scale), blur: 16 * scale, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.72))
        ctx.setFillColor(AMColors.voidBg)
        ctx.fill(fgRect)
        ctx.restoreGState()

        ctx.interpolationQuality = .high
        ctx.draw(img, in: fgRect)

        ctx.setStrokeColor(AMColors.withAlpha(AMColors.goldBright, 0.44))
        ctx.setLineWidth(1.0 * scale)
        ctx.stroke(fgRect)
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

    ctx.saveGState()
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.46))
    ctx.setLineWidth(1.15 * scale)
    ctx.addPath(rr)
    ctx.strokePath()
    ctx.restoreGState()
}

// MARK: - Layout Metrics & Silky Continuous Date Timeline Rail

struct LayoutMetrics {
    let outerFrame: CGRect
    let timelineRect: CGRect
    let stageRect: CGRect
    let panelRect: CGRect
    let literaryCardRect: CGRect
}

func computeLayoutMetrics(w: CGFloat, h: CGFloat) -> LayoutMetrics {
    let scale = min(w, h) / 1080.0
    let isPortrait = h > w
    let margin = 26.0 * scale
    let outerFrame = CGRect(x: margin, y: margin, width: w - margin * 2, height: h - margin * 2)
    let innerPad = 20.0 * scale
    let innerX = margin + innerPad
    let innerW = w - innerX * 2

    let railH = (isPortrait ? 62.0 : 54.0) * scale
    let timelineRect = CGRect(x: innerX, y: margin + 15 * scale, width: innerW, height: railH)

    let contentBottom = timelineRect.maxY + 14 * scale
    let contentTop = h - margin - innerPad
    let contentH = max(100, contentTop - contentBottom)

    let stageRect: CGRect
    let panelRect: CGRect
    if isPortrait {
        let ph = contentH * 0.34
        panelRect = CGRect(x: innerX, y: contentBottom, width: innerW, height: ph)
        let sy = panelRect.maxY + 14 * scale
        stageRect = CGRect(x: innerX, y: sy, width: innerW, height: max(100, contentTop - sy))
    } else {
        let pw = w * 0.312
        panelRect = CGRect(x: innerX + innerW - pw, y: contentBottom, width: pw, height: contentH)
        stageRect = CGRect(x: innerX, y: contentBottom, width: innerW - pw - 18 * scale, height: contentH)
    }

    let litW = innerW * (isPortrait ? 0.92 : 0.78)
    let litH = contentH * (isPortrait ? 0.78 : 0.84)
    let literaryCardRect = CGRect(
        x: (w - litW) / 2.0,
        y: contentBottom + (contentH - litH) / 2.0,
        width: litW,
        height: litH
    )

    return LayoutMetrics(
        outerFrame: outerFrame,
        timelineRect: timelineRect,
        stageRect: stageRect,
        panelRect: panelRect,
        literaryCardRect: literaryCardRect
    )
}

// Continuous Conveyor-Scroll Date Timeline Rail (ZERO flicker, ZERO weekday, silky clockwork ruler!)
func drawContinuousTimelineRail(
    ctx: CGContext,
    rect: CGRect,
    allSlides: [SlideInput],
    currentIndex: Int,
    continuousCursor: CGFloat,
    beatFlash: CGFloat,
    scale: CGFloat
) {
    let slide = allSlides[currentIndex]
    let totalSlides = max(1, allSlides.count)

    ctx.saveGState()
    let railBg = CGPath(roundedRect: rect, cornerWidth: 9 * scale, cornerHeight: 9 * scale, transform: nil)
    ctx.addPath(railBg)
    ctx.setFillColor(AMColors.withAlpha(AMColors.obsidian, 0.92))
    ctx.fillPath()
    ctx.addPath(railBg)
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.42 + 0.36 * beatFlash))
    ctx.setLineWidth(1.1 * scale)
    ctx.strokePath()

    ctx.addPath(railBg)
    ctx.clip()

    let midY = rect.midY
    // Reserve left 165px for ACT chapter label, remaining right zone is the continuous scrolling date tape
    let leftZoneW = 165.0 * scale
    let tapeLeft = rect.minX + leftZoneW
    let tapeRight = rect.maxX - 18 * scale
    let tapeCenterX = (tapeLeft + tapeRight) * 0.5
    let stepW = min(230.0 * scale, (tapeRight - tapeLeft) / 3.4)

    // Continuous mechanical ruler ticks scrolling pixel-by-pixel with continuousCursor!
    let subTicks = 6
    let tickSpacing = stepW / CGFloat(subTicks)
    let fracOffset = (continuousCursor - floor(continuousCursor)) * stepW
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.22))
    ctx.setLineWidth(1.0 * scale)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: tapeLeft, y: midY))
    ctx.addLine(to: CGPoint(x: tapeRight, y: midY))
    ctx.strokePath()

    let numHalfTicks = Int(ceil((tapeRight - tapeLeft) / tickSpacing)) + subTicks
    for t in -numHalfTicks...numHalfTicks {
        let tx = tapeCenterX + CGFloat(t) * tickSpacing - fracOffset + floor(continuousCursor - CGFloat(currentIndex)) * 0
        if tx < tapeLeft || tx > tapeRight { continue }
        let isMajor = (t % subTicks == 0)
        let th: CGFloat = (isMajor ? 7.5 : 3.8) * scale
        ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, isMajor ? 0.42 : 0.18))
        ctx.beginPath()
        ctx.move(to: CGPoint(x: tx, y: rect.maxY - 2 * scale))
        ctx.addLine(to: CGPoint(x: tx, y: rect.maxY - 2 * scale - th))
        ctx.strokePath()
    }

    // Smooth continuous year progress bar along bottom edge
    let smoothOverall = (continuousCursor + 1.0) / CGFloat(totalSlides)
    let progW = (rect.width - 28 * scale) * max(0.01, min(1.0, smoothOverall))
    ctx.setFillColor(AMColors.withAlpha(AMColors.crimsonLit, 0.65))
    ctx.fill(CGRect(x: rect.minX + 14 * scale, y: rect.minY + 2.5 * scale, width: progW, height: 2.5 * scale))
    ctx.setFillColor(AMColors.goldBright)
    ctx.fill(CGRect(x: rect.minX + 14 * scale + max(0, progW - 26 * scale), y: rect.minY + 2.5 * scale, width: min(26 * scale, progW), height: 2.5 * scale))

    // Fixed Center Astrolabe Reticle / Spotlight Capsule (dates glide smoothly through it!)
    let activeFont = makeFont("STSongti-SC-Black", size: 23 * scale)
    let neighborFont = makeFont("STSongti-SC-Bold", size: 17.5 * scale)
    let pillW = 196.0 * scale
    let pillH = rect.height - 14 * scale
    let reticleRect = CGRect(x: tapeCenterX - pillW / 2, y: midY - pillH / 2, width: pillW, height: pillH)
    let reticlePath = CGPath(roundedRect: reticleRect, cornerWidth: pillH / 2, cornerHeight: pillH / 2, transform: nil)

    drawRadialGlow(ctx: ctx, center: CGPoint(x: tapeCenterX, y: midY), radius: pillW * 0.72, color: AMColors.crimsonLit, maxAlpha: 0.24 + 0.32 * beatFlash)
    ctx.saveGState()
    ctx.addPath(reticlePath)
    ctx.setFillColor(AMColors.withAlpha(AMColors.velvetDeep, 0.90))
    ctx.fillPath()
    ctx.addPath(reticlePath)
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.goldBright, 0.85))
    ctx.setLineWidth(1.5 * scale)
    ctx.strokePath()
    ctx.restoreGState()

    // Clip scrolling date labels to tape region [tapeLeft .. tapeRight]
    ctx.saveGState()
    ctx.clip(to: CGRect(x: tapeLeft, y: rect.minY, width: tapeRight - tapeLeft, height: rect.height))

    let minK = max(0, currentIndex - 3)
    let maxK = min(allSlides.count - 1, currentIndex + 3)
    for k in minK...maxK {
        let rel = CGFloat(k) - continuousCursor
        let dx = rel * stepW
        let cx = tapeCenterX + dx
        if cx < tapeLeft - 100 * scale || cx > tapeRight + 100 * scale { continue }

        let dist = abs(rel)
        // Smooth continuous scale/color interpolation as a date glides into the center reticle!
        let focus = max(0.0, 1.0 - dist * 1.15)
        let edgeDist = min(cx - tapeLeft, tapeRight - cx)
        let edgeFade = max(0.0, min(1.0, edgeDist / (65.0 * scale)))

        let dateOnly = allSlides[k].date // No weekday!
        if focus > 0.55 {
            let label = "❖  \(dateOnly)  ❖"
            drawCenteredSingleLine(
                ctx: ctx,
                text: label,
                centerX: cx,
                baselineY: midY - 8.5 * scale,
                font: activeFont,
                color: AMColors.withAlpha(AMColors.ink, edgeFade * (0.65 + 0.35 * focus))
            )
        } else {
            let alpha = (0.30 + 0.42 * max(0, 1.0 - dist * 0.45)) * edgeFade
            drawCenteredSingleLine(
                ctx: ctx,
                text: dateOnly,
                centerX: cx,
                baselineY: midY - 6.5 * scale,
                font: neighborFont,
                color: AMColors.withAlpha(AMColors.muted, alpha)
            )
        }
    }
    ctx.restoreGState()

    // Left Fixed ACT Chapter Plaque with subtle vertical gold separator
    ctx.setFillColor(AMColors.withAlpha(AMColors.obsidian, 0.96))
    ctx.fill(CGRect(x: rect.minX, y: rect.minY, width: leftZoneW - 6 * scale, height: rect.height))
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.35))
    ctx.setLineWidth(1.0 * scale)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: tapeLeft - 6 * scale, y: rect.minY + 10 * scale))
    ctx.addLine(to: CGPoint(x: tapeLeft - 6 * scale, y: rect.maxY - 10 * scale))
    ctx.strokePath()

    let actFont = makeFont("STSongti-SC-Bold", size: 17.5 * scale)
    let actColor = (slide.month_changed == true) ? AMColors.goldBright : AMColors.gold
    drawWrappedText(
        ctx: ctx,
        text: "☾ \(slide.act)",
        rect: CGRect(x: rect.minX + 16 * scale, y: midY - 12 * scale, width: leftZoneW - 24 * scale, height: 24 * scale),
        font: actFont,
        color: actColor,
        alignment: .left,
        lineSpacing: 1
    )

    ctx.restoreGState()
}

// MARK: - Pre-Rendered Slide Playbill / Literary Text Content Overlay (Content ONLY, so frame & backdrop never dip!)

func buildPlaybillContentOverlay(w: Int, h: Int, slide: SlideInput) -> CGImage? {
    let wf = CGFloat(w)
    let hf = CGFloat(h)
    let scale = min(wf, hf) / 1080.0
    let isPortrait = h > w
    let M = computeLayoutMetrics(w: wf, h: hf)

    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return nil
    }
    ctx.clear(CGRect(x: 0, y: 0, width: wf, height: hf))

    let sum = slide.summary.trimmingCharacters(in: .whitespacesAndNewlines)
    let titleOnlyMode = !slide.day_title.isEmpty && sum.isEmpty

    // CASE A: 0-Photo Journal-Only Day -> Full-Stage Masquerade Literary Card
    if slide.images.isEmpty {
        let card = M.literaryCardRect
        let prr = CGPath(roundedRect: card, cornerWidth: 14 * scale, cornerHeight: 14 * scale, transform: nil)
        ctx.saveGState()
        ctx.addPath(prr)
        ctx.setFillColor(AMColors.withAlpha(AMColors.surface, 0.90))
        ctx.fillPath()
        ctx.addPath(prr)
        ctx.setStrokeColor(AMColors.withAlpha(AMColors.goldBright, 0.62))
        ctx.setLineWidth(1.6 * scale)
        ctx.strokePath()
        let innerRR = CGPath(roundedRect: card.insetBy(dx: 10 * scale, dy: 10 * scale), cornerWidth: 10 * scale, cornerHeight: 10 * scale, transform: nil)
        ctx.addPath(innerRR)
        ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.28))
        ctx.setLineWidth(0.9 * scale)
        ctx.strokePath()
        ctx.restoreGState()

        // Faint masquerade mask watermark inside literary card
        drawMasqueradeMaskEmblem(ctx: ctx, center: CGPoint(x: card.midX, y: card.minY + 46 * scale), width: 120 * scale, alpha: 0.22, scale: scale)

        ctx.setFillColor(AMColors.crimsonLit)
        ctx.fill(CGRect(x: card.midX - 95 * scale, y: card.maxY - 5 * scale, width: 190 * scale, height: 4 * scale))

        let px = card.minX + 64 * scale
        let pw = card.width - 128 * scale
        var curTop = card.maxY - 46 * scale

        let eyeFont = makeFont("STSongti-SC-Bold", size: 21 * scale)
        drawWrappedText(ctx: ctx, text: "──  ✦  \(slide.act) · 时光手记  ✦  ──", rect: CGRect(x: px, y: curTop - 30 * scale, width: pw, height: 30 * scale), font: eyeFont, color: AMColors.goldBright, alignment: .center, lineSpacing: 2)
        curTop -= 44 * scale

        // Hero Date (NO weekday!)
        let dateFont = makeFont("STSongti-SC-Black", size: (isPortrait ? 54 : 62) * scale)
        drawWrappedText(ctx: ctx, text: slide.date, rect: CGRect(x: px, y: curTop - 76 * scale, width: pw, height: 76 * scale), font: dateFont, color: AMColors.ink, alignment: .center, lineSpacing: 2)
        curTop -= 86 * scale

        let locList = parseLocationBadges(slide.location)
        if !locList.isEmpty {
            let locFont = makeFont("PingFangSC-Semibold", size: 25 * scale)
            curTop = drawLocationBadges(ctx: ctx, locations: locList, x: px, topY: curTop, maxWidth: pw, font: locFont, scale: scale, centered: true)
            curTop -= 14 * scale
        }

        if titleOnlyMode {
            // TITLE-ONLY HERO MODE: No divider line! Big dramatic centered title filling the remaining card stage!
            let availH = max(90 * scale, curTop - (card.minY + 64 * scale))
            let tLen = slide.day_title.count
            let heroSize: CGFloat = (tLen <= 10 ? 58 : (tLen <= 22 ? 48 : 40)) * scale
            let heroFont = makeFont("STSongti-SC-Black", size: heroSize)
            let measuredH = measureWrappedHeight(text: slide.day_title, width: pw, font: heroFont, lineSpacing: 14 * scale)
            let blockH = min(availH, measuredH + 16 * scale)
            let centerTop = (card.minY + 64 * scale) + (availH + blockH) * 0.5
            drawRadialGlow(ctx: ctx, center: CGPoint(x: card.midX, y: centerTop - blockH * 0.5), radius: pw * 0.42, color: AMColors.crimson, maxAlpha: 0.25)
            drawWrappedText(
                ctx: ctx,
                text: slide.day_title,
                rect: CGRect(x: px, y: centerTop - blockH, width: pw, height: blockH),
                font: heroFont,
                color: AMColors.goldBright,
                alignment: .center,
                lineSpacing: 14 * scale
            )
        } else {
            if !slide.day_title.isEmpty {
                let titleFont = makeFont("STSongti-SC-Black", size: (isPortrait ? 38 : 44) * scale)
                let measuredH = measureWrappedHeight(text: slide.day_title, width: pw, font: titleFont, lineSpacing: 10 * scale)
                let titleH = min(150 * scale, max(54 * scale, measuredH + 10 * scale))
                drawWrappedText(ctx: ctx, text: slide.day_title, rect: CGRect(x: px, y: curTop - titleH, width: pw, height: titleH), font: titleFont, color: AMColors.goldBright, alignment: .center, lineSpacing: 10 * scale)
                curTop -= (titleH + 18 * scale)
            }

            if !sum.isEmpty {
                // Only draw divider when summary body actually exists!
                let divY = curTop - 4 * scale
                let divHalf = min(pw * 0.38, 260 * scale)
                ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.55))
                ctx.setLineWidth(1.2 * scale)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: card.midX - divHalf, y: divY))
                ctx.addLine(to: CGPoint(x: card.midX + divHalf, y: divY))
                ctx.strokePath()
                ctx.setFillColor(AMColors.crimsonLit)
                let dr = 5.5 * scale
                ctx.beginPath()
                ctx.move(to: CGPoint(x: card.midX, y: divY + dr))
                ctx.addLine(to: CGPoint(x: card.midX + dr, y: divY))
                ctx.addLine(to: CGPoint(x: card.midX, y: divY - dr))
                ctx.addLine(to: CGPoint(x: card.midX - dr, y: divY))
                ctx.closePath()
                ctx.fillPath()
                curTop -= 34 * scale

                let visCount = visibleSummaryCharCount(sum)
                let availH = max(60 * scale, curTop - (card.minY + 38 * scale))
                let fontSize: CGFloat = visCount > 220 ? 24 * scale : (visCount > 100 ? 28 * scale : 33 * scale)
                drawRichSummaryText(ctx: ctx, text: sum, rect: CGRect(x: px + 24 * scale, y: card.minY + 38 * scale, width: pw - 48 * scale, height: availH), fontSize: fontSize, color: AMColors.ink, alignment: .center, lineSpacing: 12 * scale)
            }
        }
        return ctx.makeImage()
    }

    // CASE B: Right Playbill Text Content (NO top-left stage date stamp, NO weekday!)
    let panelRect = M.panelRect
    let px = panelRect.minX + 26 * scale
    let pw = panelRect.width - 50 * scale
    var curTop = panelRect.maxY - 24 * scale

    // 1. Act eyebrow + Part label
    let eyebrow = slide.part_label.isEmpty ? "☾  \(slide.act)" : "☾  \(slide.act)   ·   \(slide.part_label)"
    let eyeFont = makeFont("STSongti-SC-Bold", size: 18 * scale)
    drawWrappedText(ctx: ctx, text: eyebrow, rect: CGRect(x: px, y: curTop - 26 * scale, width: pw, height: 26 * scale), font: eyeFont, color: AMColors.goldBright, alignment: .left, lineSpacing: 2)
    curTop -= 34 * scale

    // 2. Regal Ave Mujica Crimson-Gold Date Plaque in Right Panel (NO weekday!)
    let datePlaqueH = (isPortrait ? 62.0 : 72.0) * scale
    let datePlaque = CGRect(x: px, y: curTop - datePlaqueH, width: pw, height: datePlaqueH)
    let dpPath = CGPath(roundedRect: datePlaque, cornerWidth: 9 * scale, cornerHeight: 9 * scale, transform: nil)
    ctx.saveGState()
    ctx.addPath(dpPath)
    ctx.clip()
    drawLinearGradient(
        ctx: ctx,
        rect: datePlaque,
        colors: [AMColors.withAlpha(AMColors.crimson, 0.55), AMColors.withAlpha(AMColors.velvetDeep, 0.88), AMColors.withAlpha(AMColors.obsidian, 0.92)],
        start: CGPoint(x: datePlaque.minX, y: datePlaque.midY),
        end: CGPoint(x: datePlaque.maxX, y: datePlaque.midY)
    )
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(dpPath)
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.goldBright, 0.75))
    ctx.setLineWidth(1.35 * scale)
    ctx.strokePath()
    ctx.restoreGState()

    // Crimson-gold diamond accents + big crisp Date numerals inside right panel plaque
    let dateFont = makeFont("STSongti-SC-Black", size: (isPortrait ? 42 : 48) * scale)
    drawCenteredSingleLine(
        ctx: ctx,
        text: "❖   \(slide.date)   ❖",
        centerX: datePlaque.midX,
        baselineY: datePlaque.midY - (isPortrait ? 15 : 17) * scale,
        font: dateFont,
        color: AMColors.ink
    )
    curTop -= (datePlaqueH + 16 * scale)

    // 3. Location Badges with Vector Map-Pin Icon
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
            scale: scale,
            centered: false
        )
        curTop -= 8 * scale
    }

    // 4. Title-Only Hero Display OR Title + Divider + Summary
    if titleOnlyMode {
        // NO divider line! Dramatically enlarge and highlight the Title in the remaining Playbill showcase area!
        let bottomPad = panelRect.minY + 38 * scale
        let availH = max(70 * scale, curTop - bottomPad)
        let tLen = slide.day_title.count
        let heroSize: CGFloat
        if isPortrait {
            heroSize = (tLen <= 10 ? 36 : (tLen <= 22 ? 31 : 26)) * scale
        } else {
            heroSize = (tLen <= 8 ? 46 : (tLen <= 16 ? 40 : (tLen <= 30 ? 34 : 28.5))) * scale
        }
        let heroFont = makeFont("STSongti-SC-Black", size: heroSize)
        let lineSp: CGFloat = 11 * scale
        let measuredH = measureWrappedHeight(text: slide.day_title, width: pw - 16 * scale, font: heroFont, lineSpacing: lineSp)
        let blockH = min(availH, measuredH + 12 * scale)
        // Center hero title comfortably in upper-middle of remaining panel space
        let boxTop = curTop - max(10 * scale, (availH - blockH) * 0.34)

        // Subtle crimson-gold spotlight & gothic corner quotes framing the hero title
        drawRadialGlow(ctx: ctx, center: CGPoint(x: panelRect.midX, y: boxTop - blockH * 0.5), radius: pw * 0.65, color: AMColors.crimson, maxAlpha: 0.24)

        let quoteFont = makeFont("STSongti-SC-Bold", size: 20 * scale)
        drawWrappedText(ctx: ctx, text: "✦", rect: CGRect(x: px, y: boxTop + 4 * scale, width: 30 * scale, height: 24 * scale), font: quoteFont, color: AMColors.withAlpha(AMColors.goldBright, 0.72), alignment: .left)

        drawWrappedText(
            ctx: ctx,
            text: slide.day_title,
            rect: CGRect(x: px + 4 * scale, y: boxTop - blockH, width: pw - 8 * scale, height: blockH),
            font: heroFont,
            color: AMColors.ink,
            alignment: .left,
            lineSpacing: lineSp
        )

        drawMasqueradeMaskEmblem(ctx: ctx, center: CGPoint(x: panelRect.midX, y: panelRect.minY + 30 * scale), width: 86 * scale, alpha: 0.24, scale: scale)
    } else {
        if !slide.day_title.isEmpty {
            let titleFont = makeFont("STSongti-SC-Bold", size: (isPortrait ? 26 : 30.5) * scale)
            let measuredH = measureWrappedHeight(text: slide.day_title, width: pw, font: titleFont, lineSpacing: 6 * scale)
            let titleH = min(135 * scale, max(40 * scale, measuredH + 6 * scale))
            drawWrappedText(ctx: ctx, text: slide.day_title, rect: CGRect(x: px, y: curTop - titleH, width: pw, height: titleH), font: titleFont, color: AMColors.ink, alignment: .left, lineSpacing: 6 * scale)
            curTop -= (titleH + 10 * scale)
        }

        if !sum.isEmpty {
            // Draw antique gold & crimson diamond divider ONLY when body summary text exists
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
            curTop -= 22 * scale

            let visCount = visibleSummaryCharCount(sum)
            let availH = max(40 * scale, curTop - (panelRect.minY + 20 * scale))
            let fontSize: CGFloat
            if visCount > 180 { fontSize = (isPortrait ? 16 : 18) * scale }
            else if visCount > 90 { fontSize = (isPortrait ? 18.5 : 21) * scale }
            else { fontSize = (isPortrait ? 21.5 : 24) * scale }
            drawRichSummaryText(ctx: ctx, text: sum, rect: CGRect(x: px, y: panelRect.minY + 20 * scale, width: pw, height: availH), fontSize: fontSize, color: AMColors.muted, alignment: .left, lineSpacing: 8 * scale)
        }
    }

    return ctx.makeImage()
}

// MARK: - Opening & Closing Ave Mujica Masquerade Curtain (Flicker-Free + Parting Velvet Drapes + Moon & Gears!)

func drawCurtainCard(
    ctx: CGContext,
    w: CGFloat,
    h: CGFloat,
    title: String,
    subtitle: String,
    stats: String,
    avatar: CGImage?,
    timeSec: Double,
    curtainProgress: CGFloat,
    alpha: CGFloat,
    isOutro: Bool
) {
    let scale = min(w, h) / 1080.0
    let fullRect = CGRect(x: 0, y: 0, width: w, height: h)

    // 1. Solid abyssal obsidian base (extended linear gradient covers 100% of corners — ZERO top-right buffer flicker!)
    drawLinearGradient(
        ctx: ctx,
        rect: fullRect,
        colors: [AMColors.voidBg, AMColors.obsidian, AMColors.velvetDeep, AMColors.bg],
        start: CGPoint(x: 0, y: 0),
        end: CGPoint(x: w, y: h)
    )

    drawStageDownlights(ctx: ctx, w: w, h: h, timeSec: timeSec, energy: 0.45, beatFlash: 0.2 * alpha)
    drawRadialGlow(ctx: ctx, center: CGPoint(x: w * 0.24, y: h * 0.78), radius: w * 0.55, color: AMColors.crimson, maxAlpha: 0.30 * alpha)
    drawRadialGlow(ctx: ctx, center: CGPoint(x: w * 0.78, y: h * 0.24), radius: w * 0.50, color: AMColors.violet, maxAlpha: 0.26 * alpha)
    drawRadialGlow(ctx: ctx, center: CGPoint(x: w * 0.50, y: h * 0.54), radius: w * 0.38, color: AMColors.auroraWarm, maxAlpha: 0.11 * alpha)

    // 2. Rotating Destiny Clockwork Gears & Crescent Moon behind centerpiece
    let gearRot = CGFloat(timeSec * 0.18)
    drawClockworkGear(ctx: ctx, center: CGPoint(x: w * 0.50, y: h * 0.50), radius: min(w, h) * 0.39, teeth: 28, rotation: gearRot, color: AMColors.gold, alpha: 0.16 * alpha, scale: scale)
    drawClockworkGear(ctx: ctx, center: CGPoint(x: w * 0.16, y: h * 0.20), radius: min(w, h) * 0.22, teeth: 18, rotation: -gearRot * 1.4, color: AMColors.crimsonLit, alpha: 0.18 * alpha, scale: scale)
    drawClockworkGear(ctx: ctx, center: CGPoint(x: w * 0.85, y: h * 0.82), radius: min(w, h) * 0.20, teeth: 16, rotation: -gearRot * 1.6, color: AMColors.goldBright, alpha: 0.15 * alpha, scale: scale)
    drawCrescentMoon(ctx: ctx, center: CGPoint(x: w * 0.82, y: h * 0.79), radius: 54 * scale, tilt: -0.35, alpha: 0.78 * alpha, scale: scale)

    drawRosePetalsAndStardust(ctx: ctx, w: w, h: h, timeSec: timeSec, energy: 0.4, alpha: alpha)

    let margin = 34.0 * scale
    drawMasqueradeFrame(ctx: ctx, rect: CGRect(x: margin, y: margin, width: w - margin * 2, height: h - margin * 2), scale: scale, alpha: 0.90 * alpha, showInscription: true)

    // 3. Masquerade Emblem / Avatar Medallion
    var centerY = h * 0.52
    if !isOutro, let av = avatar {
        let avSize = 114.0 * scale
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
    } else {
        drawMasqueradeMaskEmblem(ctx: ctx, center: CGPoint(x: w * 0.5, y: centerY + 158 * scale), width: 138 * scale, alpha: 0.82 * alpha, scale: scale)
    }

    let motifFont = makeFont("TimesNewRomanPS-BoldItalicMT", size: 20 * scale)
    let latinLine = isOutro ? "──  ✦  FINIS  ·  PRIMA AURORA  ✦  ──" : "──  ✦  SECRET MASQUERADE  ✦  ──"
    drawWrappedText(ctx: ctx, text: latinLine, rect: CGRect(x: w * 0.1, y: centerY + 100 * scale, width: w * 0.8, height: 36 * scale), font: motifFont, color: AMColors.withAlpha(AMColors.goldBright, alpha), alignment: .center)

    let titleFont = makeFont("STSongti-SC-Black", size: 70 * scale)
    let subFont = makeFont("STSongti-SC-Bold", size: 28 * scale)
    let statFont = makeFont("STSongti-SC-Regular", size: 22 * scale)

    drawWrappedText(ctx: ctx, text: title, rect: CGRect(x: w * 0.08, y: centerY - 22 * scale, width: w * 0.84, height: 120 * scale), font: titleFont, color: AMColors.withAlpha(AMColors.ink, alpha), alignment: .center, lineSpacing: 10)
    drawWrappedText(ctx: ctx, text: subtitle, rect: CGRect(x: w * 0.10, y: centerY - 106 * scale, width: w * 0.80, height: 70 * scale), font: subFont, color: AMColors.withAlpha(AMColors.goldBright, alpha), alignment: .center, lineSpacing: 6)
    drawWrappedText(ctx: ctx, text: stats, rect: CGRect(x: w * 0.10, y: centerY - 186 * scale, width: w * 0.80, height: 75 * scale), font: statFont, color: AMColors.withAlpha(AMColors.muted, alpha), alignment: .center, lineSpacing: 6)

    // 4. Theatrical Crimson Velvet Drapes parting at intro start / closing at outro end
    let drapeOpen: CGFloat
    if !isOutro {
        let p = min(1.0, max(0.0, curtainProgress / 0.28))
        drapeOpen = 1.0 - pow(1.0 - p, 3.0)
    } else {
        let p = min(1.0, max(0.0, (curtainProgress - 0.72) / 0.28))
        drapeOpen = 1.0 - (p * p * (3.0 - 2.0 * p))
    }
    if drapeOpen < 0.995 {
        let panelW = (w * 0.54) * (1.0 - drapeOpen)
        let leftDrape = CGRect(x: 0, y: 0, width: panelW, height: h)
        let rightDrape = CGRect(x: w - panelW, y: 0, width: panelW, height: h)
        drawLinearGradient(ctx: ctx, rect: leftDrape, colors: [AMColors.voidBg, AMColors.velvetDeep, AMColors.crimson], start: CGPoint(x: 0, y: h * 0.5), end: CGPoint(x: panelW, y: h * 0.5))
        drawLinearGradient(ctx: ctx, rect: rightDrape, colors: [AMColors.crimson, AMColors.velvetDeep, AMColors.voidBg], start: CGPoint(x: w - panelW, y: h * 0.5), end: CGPoint(x: w, y: h * 0.5))
        // Gold tassel trim along curtain edges
        ctx.setStrokeColor(AMColors.goldBright)
        ctx.setLineWidth(2.2 * scale)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: panelW, y: 0))
        ctx.addLine(to: CGPoint(x: panelW, y: h))
        ctx.move(to: CGPoint(x: w - panelW, y: 0))
        ctx.addLine(to: CGPoint(x: w - panelW, y: h))
        ctx.strokePath()
    }

    // Smooth global black fade at very first / very last frames (guaranteed 100% full-screen coverage)
    if alpha < 0.999 {
        ctx.setFillColor(AMColors.withAlpha(AMColors.voidBg, 1.0 - alpha))
        ctx.fill(fullRect)
    }
}

// MARK: - Persistent Theater Slide Frame (Zero Flicker Cross-Transition + Dynamic Ave Mujica Stage FX!)

func drawStagePhotosOnly(
    ctx: CGContext,
    imgs: [CGImage],
    cells: [MasonryCell],
    stageRect: CGRect,
    slideProg: CGFloat,
    transEase: CGFloat,
    zoom: CGFloat,
    scale: CGFloat,
    alpha: CGFloat
) {
    if imgs.isEmpty || alpha <= 0.005 { return }
    ctx.saveGState()
    ctx.clip(to: stageRect)
    ctx.setAlpha(alpha)

    // Expressive staggered glide + column parallax drift
    let slideEnterDX = (1.0 - transEase) * 24.0 * scale
    let cellRadius: CGFloat = imgs.count > 12 ? 5 : 7

    for (i, img) in imgs.enumerated() {
        let cell = cells[i]
        var r = cell.rect

        // Column-staggered entrance & gentle vertical waterfall parallax
        let colDelay = min(0.45, CGFloat(cell.col) * 0.07)
        let localT = min(1.0, max(0.0, (transEase - colDelay) / max(0.2, 1.0 - colDelay)))
        let colEase = 1.0 - pow(1.0 - localT, 2.5)
        let parallaxY = (imgs.count >= 5)
            ? ((cell.col % 2 == 0 ? 1.0 : -1.0) * (slideProg - 0.5) * 8.0 * scale)
            : 0.0
        r = r.offsetBy(dx: slideEnterDX + (1.0 - colEase) * 14.0 * scale, dy: parallaxY + (1.0 - colEase) * (-10.0 * scale))

        let imgAsp = CGFloat(img.width) / max(1, CGFloat(img.height))
        let boxAsp = r.width / max(1, r.height)
        let ratioMismatch = imgAsp / max(0.01, boxAsp)
        let useFit: Bool
        if imgs.count == 1 {
            useFit = (ratioMismatch < 0.72 || ratioMismatch > 1.50)
        } else if imgs.count <= 4 {
            useFit = (ratioMismatch < 0.62 || ratioMismatch > 1.65)
        } else if imgs.count <= 8 {
            useFit = (ratioMismatch < 0.50 || ratioMismatch > 1.90)
        } else {
            useFit = (ratioMismatch < 0.40 || ratioMismatch > 2.30)
        }

        let panX: CGFloat = (i % 2 == 0) ? (slideProg - 0.5) : (0.5 - slideProg)
        let panY: CGFloat = (i % 3 == 0) ? (slideProg - 0.5) * 0.6 : 0.0
        drawPhotoCell(ctx: ctx, img: img, rect: r, zoom: zoom, panX: panX, panY: panY, scale: scale, fitMode: useFit, cornerRadius: cellRadius)
    }
    ctx.restoreGState()
}

func drawMasqueradeSlideFrame(
    ctx: CGContext,
    w: CGFloat,
    h: CGFloat,
    allSlides: [SlideInput],
    currentIndex: Int,
    imgs: [CGImage],
    cells: [MasonryCell],
    contentOverlay: CGImage?,
    prevStageSnap: CGImage?,
    prevContentOverlay: CGImage?,
    slideProg: CGFloat,
    elapsedSec: Double,
    continuousCursor: CGFloat,
    timeSec: Double,
    edgeCurtainFade: CGFloat,
    beatFlash: CGFloat
) {
    let slide = allSlides[currentIndex]
    let scale = min(w, h) / 1080.0
    let M = computeLayoutMetrics(w: w, h: h)
    let fullRect = CGRect(x: 0, y: 0, width: w, height: h)

    // Smooth cross-transition curve (0 -> 1 over first 0.25s; persistent theater stage stays 100% solid!)
    let transDur = min(0.26, max(0.12, (slide.end_time - slide.start_time) * 0.34))
    let rawTrans = CGFloat(min(1.0, max(0.0, elapsedSec / transDur)))
    let transEase = rawTrans * rawTrans * (3.0 - 2.0 * rawTrans) // smoothstep

    // 1. Solid Persistent Abyssal Masquerade Backdrop (NEVER fades to black between slides!)
    drawLinearGradient(
        ctx: ctx,
        rect: fullRect,
        colors: [AMColors.voidBg, AMColors.obsidian, AMColors.bg],
        start: CGPoint(x: 0, y: 0),
        end: CGPoint(x: w, y: h)
    )

    if let first = imgs.first {
        let iw = CGFloat(first.width)
        let ih = CGFloat(first.height)
        let s = max(w / iw, h / ih) * 1.1
        ctx.saveGState()
        ctx.setAlpha(0.13 * transEase)
        ctx.draw(first, in: CGRect(x: (w - iw * s) / 2, y: (h - ih * s) / 2, width: iw * s, height: ih * s))
        ctx.restoreGState()
    } else {
        drawRadialGlow(ctx: ctx, center: CGPoint(x: w * 0.5, y: h * 0.56), radius: w * 0.46, color: AMColors.velvet, maxAlpha: 0.34)
    }

    let eBoost = CGFloat(min(1.0, slide.energy * 2.2))
    drawStageDownlights(ctx: ctx, w: w, h: h, timeSec: timeSec, energy: eBoost, beatFlash: beatFlash)
    drawRadialGlow(ctx: ctx, center: CGPoint(x: w * 0.14, y: h * 0.88), radius: w * 0.55, color: AMColors.crimson, maxAlpha: 0.15 + 0.14 * eBoost + 0.24 * beatFlash)
    drawRadialGlow(ctx: ctx, center: CGPoint(x: w * 0.86, y: h * 0.20), radius: w * 0.50, color: AMColors.violet, maxAlpha: 0.14 + 0.12 * eBoost)

    // Rotating Ave Mujica Clockwork Gears & Crescent Moon in the stage background!
    let gearSpeed = 0.16 + Double(eBoost) * 0.22
    let gearAngle = CGFloat(timeSec * gearSpeed)
    drawClockworkGear(
        ctx: ctx,
        center: CGPoint(x: M.panelRect.maxX - 36 * scale, y: M.panelRect.maxY - 40 * scale),
        radius: 175 * scale,
        teeth: 24,
        rotation: gearAngle,
        color: AMColors.gold,
        alpha: 0.14 + 0.10 * beatFlash,
        scale: scale
    )
    drawClockworkGear(
        ctx: ctx,
        center: CGPoint(x: M.stageRect.minX + 40 * scale, y: M.stageRect.minY + 45 * scale),
        radius: 140 * scale,
        teeth: 20,
        rotation: -gearAngle * 1.3,
        color: AMColors.crimsonLit,
        alpha: 0.15 + 0.10 * beatFlash,
        scale: scale
    )
    if imgs.isEmpty {
        // Large rotating astrolabe behind 0-photo literary spotlight card
        drawClockworkGear(ctx: ctx, center: CGPoint(x: w * 0.5, y: h * 0.54), radius: min(w, h) * 0.36, teeth: 28, rotation: gearAngle * 0.7, color: AMColors.goldBright, alpha: 0.13, scale: scale)
    }
    drawCrescentMoon(ctx: ctx, center: CGPoint(x: w - 68 * scale, y: h - 66 * scale), radius: 22 * scale, tilt: -0.4, alpha: 0.55 + 0.30 * beatFlash, scale: scale)

    // 2. Persistent Right Playbill Panel Backdrop (when current slide has photos)
    if !imgs.isEmpty {
        let panelRect = M.panelRect
        let prr = CGPath(roundedRect: panelRect, cornerWidth: 10 * scale, cornerHeight: 10 * scale, transform: nil)
        ctx.saveGState()
        ctx.addPath(prr)
        ctx.setFillColor(AMColors.surface)
        ctx.fillPath()
        ctx.addPath(prr)
        ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.45 + 0.30 * beatFlash))
        ctx.setLineWidth(1.25 * scale)
        ctx.strokePath()
        ctx.restoreGState()

        // Subtle rotating small gear watermark inside bottom-right of playbill panel
        ctx.saveGState()
        ctx.addPath(prr)
        ctx.clip()
        drawClockworkGear(ctx: ctx, center: CGPoint(x: panelRect.maxX - 24 * scale, y: panelRect.minY + 28 * scale), radius: 84 * scale, teeth: 16, rotation: -gearAngle * 1.5, color: AMColors.gold, alpha: 0.11, scale: scale)
        ctx.restoreGState()

        ctx.setFillColor(AMColors.crimsonLit)
        ctx.fill(CGRect(x: panelRect.minX, y: panelRect.minY + 18 * scale, width: 4.0 * scale, height: panelRect.height - 36 * scale))
    }

    // 3. Flicker-Free Photo Stage Cross-Dissolve + Staggered Waterfall Motion!
    let stageRect = M.stageRect
    let punch = beatFlash * (slide.is_drop == true ? 0.055 : 0.036)
    let zoom = 1.0 + 0.050 * slideProg + punch

    // Draw outgoing slide's stage snapshot underneath during cross-transition so brightness NEVER drops!
    if rawTrans < 0.999, let prevSnap = prevStageSnap, !imgs.isEmpty {
        ctx.saveGState()
        ctx.clip(to: stageRect)
        ctx.setAlpha(1.0 - transEase)
        let exitShift = -transEase * 18.0 * scale
        ctx.draw(prevSnap, in: CGRect(x: exitShift, y: 0, width: w, height: h))
        ctx.restoreGState()
    }

    drawStagePhotosOnly(
        ctx: ctx,
        imgs: imgs,
        cells: cells,
        stageRect: stageRect,
        slideProg: slideProg,
        transEase: transEase,
        zoom: zoom,
        scale: scale,
        alpha: prevStageSnap != nil ? transEase : 1.0
    )

    // 4. Expressive Ave Mujica Drop Shockwave & Diagonal Crimson-Gold Light Slash!
    if (slide.is_drop == true || slide.month_changed == true) && rawTrans < 1.0 {
        let targetBox = imgs.isEmpty ? M.literaryCardRect : stageRect
        let sweepX = targetBox.minX + (targetBox.width + 220 * scale) * transEase - 110 * scale
        let beamW = 160 * scale
        let sweepAlpha = (1.0 - rawTrans) * (slide.is_drop == true ? 0.45 : 0.28)
        let beamRect = CGRect(x: sweepX - beamW / 2, y: targetBox.minY, width: beamW, height: targetBox.height)
        ctx.saveGState()
        ctx.clip(to: targetBox)
        drawLinearGradient(
            ctx: ctx,
            rect: beamRect,
            colors: [
                AMColors.withAlpha(AMColors.crimsonLit, 0.0),
                AMColors.withAlpha(AMColors.auroraWarm, sweepAlpha),
                AMColors.withAlpha(AMColors.crimsonLit, 0.0)
            ],
            start: CGPoint(x: beamRect.minX, y: beamRect.minY),
            end: CGPoint(x: beamRect.maxX, y: beamRect.maxY)
        )
        ctx.restoreGState()

        // Expanding golden astrolabe shockwave ring on major chorus / staccato drops!
        if slide.is_drop == true {
            let ringR = min(targetBox.width, targetBox.height) * (0.15 + 0.55 * transEase)
            ctx.saveGState()
            ctx.clip(to: targetBox)
            ctx.setStrokeColor(AMColors.withAlpha(AMColors.goldBright, (1.0 - rawTrans) * 0.55))
            ctx.setLineWidth(2.4 * scale)
            ctx.strokeEllipse(in: CGRect(x: targetBox.midX - ringR, y: targetBox.midY - ringR, width: ringR * 2, height: ringR * 2))
            ctx.restoreGState()
        }
    }

    if beatFlash > 0.02 {
        let rimRect = imgs.isEmpty ? M.literaryCardRect : stageRect
        ctx.saveGState()
        ctx.setStrokeColor(AMColors.withAlpha(AMColors.goldBright, 0.72 * beatFlash))
        ctx.setLineWidth((slide.is_drop == true ? 6.5 : 4.0) * scale)
        ctx.stroke(rimRect)
        ctx.restoreGState()
    }

    // 5. Cross-fade Playbill text content smoothly without touching the persistent panel or outer frame!
    if rawTrans < 0.999, let prevOv = prevContentOverlay, !imgs.isEmpty {
        ctx.saveGState()
        ctx.clip(to: M.panelRect)
        ctx.setAlpha((1.0 - transEase) * 0.85)
        ctx.draw(prevOv, in: fullRect)
        ctx.restoreGState()
    }
    if let ov = contentOverlay {
        ctx.saveGState()
        ctx.setAlpha(prevContentOverlay != nil ? transEase : 1.0)
        let textLiftY = (1.0 - transEase) * (-8.0 * scale)
        ctx.draw(ov, in: CGRect(x: 0, y: textLiftY, width: w, height: h))
        ctx.restoreGState()
    }

    // 6. Floating Rose Petals & Stardust + Always-Solid Outer Gothic Masquerade Frame
    drawRosePetalsAndStardust(ctx: ctx, w: w, h: h, timeSec: timeSec, energy: eBoost, alpha: 0.92)
    drawMasqueradeFrame(ctx: ctx, rect: M.outerFrame, scale: scale, alpha: 0.94, showInscription: true)

    // 7. Always-Solid Continuous Scrolling Date Timeline Rail
    drawContinuousTimelineRail(
        ctx: ctx,
        rect: M.timelineRect,
        allSlides: allSlides,
        currentIndex: currentIndex,
        continuousCursor: continuousCursor,
        beatFlash: beatFlash,
        scale: scale
    )

    // Smooth fade only on the very first slide's entrance from intro curtain & very last slide's exit to outro curtain!
    if edgeCurtainFade < 0.999 {
        ctx.setFillColor(AMColors.withAlpha(AMColors.voidBg, 1.0 - edgeCurtainFade))
        ctx.fill(fullRect)
    }
}

// Render a clean snapshot of the current slide's settled photo stage for zero-flicker cross-dissolve into the next slide
func renderStageSnapshot(w: Int, h: Int, imgs: [CGImage], cells: [MasonryCell], stageRect: CGRect, scale: CGFloat) -> CGImage? {
    if imgs.isEmpty { return nil }
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return nil
    }
    ctx.clear(CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h)))
    drawStagePhotosOnly(ctx: ctx, imgs: imgs, cells: cells, stageRect: stageRect, slideProg: 1.0, transEase: 1.0, zoom: 1.05, scale: scale, alpha: 1.0)
    return ctx.makeImage()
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
        AVVideoAverageBitRateKey: 9_500_000,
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
            // Explicitly clear recycled CVPixelBuffer with opaque voidBg to eliminate ANY corner buffer-pool ghosting!
            ctx.setFillColor(AMColors.voidBg)
            ctx.fill(CGRect(x: 0, y: 0, width: CGFloat(W), height: CGFloat(H)))
            drawBlock(ctx)
        }
    }
    CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
    let pts = CMTime(value: frameIdx, timescale: FPS)
    adaptor.append(pixelBuffer, withPresentationTime: pts)
    frameIdx += 1
}

// 1. Opening Masquerade Curtain (0 .. intro_end)
let introEndFrame = max(1, Int(round(cfg.intro_end * Double(FPS))))
let introFade = max(1, Int(0.55 * Double(FPS)))
for f in 0..<introEndFrame {
    autoreleasepool {
        let aIn = min(1.0, CGFloat(f) / CGFloat(introFade))
        let aOut = min(1.0, CGFloat(introEndFrame - 1 - f) / CGFloat(introFade))
        let alpha = min(aIn, aOut)
        let cProg = CGFloat(f) / CGFloat(max(1, introEndFrame - 1))
        let tSec = Double(frameIdx) / Double(FPS)
        appendFrame { ctx in
            drawCurtainCard(
                ctx: ctx,
                w: CGFloat(W),
                h: CGFloat(H),
                title: cfg.title,
                subtitle: cfg.subtitle,
                stats: cfg.stats_line,
                avatar: avatarImg,
                timeSec: tSec,
                curtainProgress: cProg,
                alpha: alpha,
                isOutro: false
            )
        }
    }
}
print("PROGRESS 4")
fflush(stdout)

// 2. Flicker-Free Beat-Synced Slides with Continuous Scrolling Date Timeline & Waterfall Masonry
let totalSlides = cfg.slides.count
let layoutM = computeLayoutMetrics(w: CGFloat(W), h: CGFloat(H))
let globalScale = min(CGFloat(W), CGFloat(H)) / 1080.0
var prevStageSnapshot: CGImage? = nil
var prevContentOv: CGImage? = nil

for (idx, slide) in cfg.slides.enumerated() {
    var nextStageSnap: CGImage? = nil
    var nextContentOv: CGImage? = nil

    autoreleasepool {
        let targetEndFrame = max(Int(frameIdx) + 6, Int(round(slide.end_time * Double(FPS))))
        let nFrames = targetEndFrame - Int(frameIdx)
        let maxThumbPx = slide.images.count <= 1 ? 1600 : (slide.images.count <= 2 ? 1200 : (slide.images.count <= 6 ? 880 : (slide.images.count <= 14 ? 640 : 480)))
        let imgs = slide.images.compactMap { loadCGImage(path: $0, maxPx: maxThumbPx) }
        let gridGap: CGFloat = imgs.count > 14 ? 5.5 * globalScale : (imgs.count >= 5 ? 7.5 * globalScale : 10.0 * globalScale)
        let cells = computeWaterfallOrBentoCells(images: imgs, stage: layoutM.stageRect, gap: gridGap)
        let contentOverlay = buildPlaybillContentOverlay(w: W, h: H, slide: slide)

        let dur = max(0.2, slide.end_time - slide.start_time)
        let scrollWindow = min(0.46, max(0.18, dur * 0.42))
        let flashFrames = max(1, Int((slide.is_drop == true ? 0.32 : 0.20) * Double(FPS)))
        let edgeFadeFrames = max(1, Int(0.35 * Double(FPS)))

        for f in 0..<nFrames {
            let prog = CGFloat(f) / CGFloat(max(1, nFrames - 1))
            let elapsed = Double(f) / Double(FPS)

            // Only fade from black on slide 0 entrance, and fade to black on the final slide's exit to outro!
            // Between days (0 -> 1 -> ... -> N-1), edgeFade is ALWAYS 1.0 — ZERO black flashes!
            var edgeFade: CGFloat = 1.0
            if idx == 0 && f < edgeFadeFrames {
                edgeFade = CGFloat(f + 1) / CGFloat(edgeFadeFrames)
            } else if idx == totalSlides - 1 && (nFrames - 1 - f) < edgeFadeFrames {
                edgeFade = CGFloat(nFrames - f) / CGFloat(edgeFadeFrames)
            }

            // Silky continuous timeline scroll coordinate: glides from (idx - 1) to idx with quintic ease-out + subtle steady clock drift
            let scrollRaw = CGFloat(min(1.0, max(0.0, elapsed / scrollWindow)))
            let scrollEase = 1.0 - pow(1.0 - scrollRaw, 3.5)
            let continuousCursor: CGFloat = idx == 0
                ? (scrollEase * 0.0)
                : (CGFloat(idx - 1) + scrollEase)

            let flashRaw = f < flashFrames ? (1.0 - CGFloat(f) / CGFloat(flashFrames)) : 0.0
            let beatFlash = flashRaw * flashRaw * CGFloat(slide.impact)
            let tSec = Double(frameIdx) / Double(FPS)

            appendFrame { ctx in
                drawMasqueradeSlideFrame(
                    ctx: ctx,
                    w: CGFloat(W),
                    h: CGFloat(H),
                    allSlides: cfg.slides,
                    currentIndex: idx,
                    imgs: imgs,
                    cells: cells,
                    contentOverlay: contentOverlay,
                    prevStageSnap: prevStageSnapshot,
                    prevContentOverlay: prevContentOv,
                    slideProg: prog,
                    elapsedSec: elapsed,
                    continuousCursor: continuousCursor,
                    timeSec: tSec,
                    edgeCurtainFade: edgeFade,
                    beatFlash: beatFlash
                )
            }
        }

        nextStageSnap = renderStageSnapshot(w: W, h: H, imgs: imgs, cells: cells, stageRect: layoutM.stageRect, scale: globalScale)
        nextContentOv = imgs.isEmpty ? nil : contentOverlay
    }

    prevStageSnapshot = nextStageSnap
    prevContentOv = nextContentOv

    if (idx + 1) % 5 == 0 || idx == totalSlides - 1 {
        let pct = 4 + Int(Double(idx + 1) / Double(max(1, totalSlides)) * 86.0)
        print("PROGRESS \(pct)")
        fflush(stdout)
    }
}

// 3. Closing Masquerade Curtain (to total_duration — ZERO top-right flicker!)
let finalFrame = max(Int(frameIdx) + Int(2.5 * Double(FPS)), Int(round(cfg.total_duration * Double(FPS))))
let outroFrames = max(1, finalFrame - Int(frameIdx))
let outroFadeIn = max(1, Int(0.7 * Double(FPS)))
let outroFadeOut = max(1, Int(1.5 * Double(FPS)))
let oTitle = (cfg.outro_title?.isEmpty == false) ? cfg.outro_title! : "终幕致谢"
let oSub = (cfg.outro_subtitle?.isEmpty == false) ? cfg.outro_subtitle! : "愿下一幕的星光与旅程，依然炽热"
let oStats = (cfg.outro_stats?.isEmpty == false) ? cfg.outro_stats! : "未完待续"

for f in 0..<outroFrames {
    autoreleasepool {
        let aIn = min(1.0, CGFloat(f) / CGFloat(outroFadeIn))
        let aOut = min(1.0, CGFloat(outroFrames - 1 - f) / CGFloat(outroFadeOut))
        let alpha = min(aIn, aOut)
        let cProg = CGFloat(f) / CGFloat(max(1, outroFrames - 1))
        let tSec = Double(frameIdx) / Double(FPS)
        appendFrame { ctx in
            drawCurtainCard(
                ctx: ctx,
                w: CGFloat(W),
                h: CGFloat(H),
                title: oTitle,
                subtitle: oSub,
                stats: oStats,
                avatar: nil,
                timeSec: tSec,
                curtainProgress: cProg,
                alpha: alpha,
                isOutro: true
            )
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
