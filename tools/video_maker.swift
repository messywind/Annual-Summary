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

// MARK: - Ave Mujica Masquerade Palette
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
    static let goldBright   = CGColor(red: 0.930, green: 0.820, blue: 0.560, alpha: 1.0) // #edd18f
    static let ink          = CGColor(red: 0.968, green: 0.945, blue: 0.955, alpha: 1.0) // #f7f1f4
    static let muted        = CGColor(red: 0.800, green: 0.725, blue: 0.765, alpha: 1.0) // #ccb9c3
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

// Render rich summary text with Markdown links [label](url) & bare URLs highlighted in luminous blue + " ↗"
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
    var align = alignment
    var ls = lineSpacing
    let settings: [CTParagraphStyleSetting] = [
        CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: &align),
        CTParagraphStyleSetting(spec: .lineSpacingAdjustment, valueSize: MemoryLayout<CGFloat>.size, value: &ls)
    ]
    let pStyle = CTParagraphStyleCreate(settings, settings.count)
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
    scale: CGFloat,
    centered: Bool = false
) -> CGFloat {
    if locations.isEmpty { return topY }
    let padX = 13.0 * scale
    let padY = 6.0 * scale
    let gapX = 9.0 * scale
    let gapY = 9.0 * scale
    let lineH = ceil(CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font))
    let singlePillH = lineH + padY * 2

    // Pre-build rows so centered mode can center each row cleanly
    struct BadgeItem {
        let label: String
        let width: CGFloat
        let height: CGFloat
        let isWrapped: Bool
    }
    var rows: [[BadgeItem]] = []
    var currentRow: [BadgeItem] = []
    var currentRowW: CGFloat = 0

    for loc in locations {
        let label = "✦ \(loc)"
        let singleW = measureSingleLineWidth(text: label, font: font)
        let neededW = singleW + padX * 2
        if neededW <= maxWidth {
            let addW = currentRow.isEmpty ? neededW : (gapX + neededW)
            if !currentRow.isEmpty && currentRowW + addW > maxWidth {
                rows.append(currentRow)
                currentRow = [BadgeItem(label: label, width: neededW, height: singlePillH, isWrapped: false)]
                currentRowW = neededW
            } else {
                currentRow.append(BadgeItem(label: label, width: neededW, height: singlePillH, isWrapped: false))
                currentRowW += addW
            }
        } else {
            if !currentRow.isEmpty {
                rows.append(currentRow)
                currentRow = []
                currentRowW = 0
            }
            let innerW = maxWidth - padX * 2
            let textH = max(lineH, measureWrappedHeight(text: label, width: innerW, font: font, lineSpacing: 4 * scale))
            rows.append([BadgeItem(label: label, width: maxWidth, height: textH + padY * 2, isWrapped: true)])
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
            let rr = CGPath(roundedRect: pillRect, cornerWidth: 7 * scale, cornerHeight: 7 * scale, transform: nil)
            ctx.saveGState()
            ctx.addPath(rr)
            ctx.setFillColor(AMColors.withAlpha(AMColors.velvet, 0.52))
            ctx.fillPath()
            ctx.addPath(rr)
            ctx.setStrokeColor(AMColors.withAlpha(AMColors.goldBright, 0.62))
            ctx.setLineWidth(1.15 * scale)
            ctx.strokePath()
            ctx.restoreGState()

            let innerW = item.width - padX * 2
            drawWrappedText(
                ctx: ctx,
                text: item.label,
                rect: CGRect(x: pillRect.minX + padX, y: pillRect.minY + padY - 1 * scale, width: innerW + 4 * scale, height: item.height - padY * 2 + 4 * scale),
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

// Draw Ave Mujica double-offset antique gold frame & 4 Gothic rose-thorn corner ornaments
func drawMasqueradeFrame(ctx: CGContext, rect: CGRect, scale: CGFloat, alpha: CGFloat = 1.0) {
    ctx.saveGState()
    ctx.setAlpha(alpha)
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.65))
    ctx.setLineWidth(1.6 * scale)
    ctx.stroke(rect)

    let inset = 8.0 * scale
    let inner = rect.insetBy(dx: inset, dy: inset)
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.34))
    ctx.setLineWidth(0.9 * scale)
    ctx.stroke(inner)

    let arm = 36.0 * scale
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

        ctx.setStrokeColor(AMColors.goldBright)
        ctx.setLineWidth(2.0 * scale)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: 0, y: arm))
        ctx.addLine(to: CGPoint(x: 0, y: 0))
        ctx.addLine(to: CGPoint(x: arm, y: 0))
        ctx.strokePath()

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

        ctx.setFillColor(AMColors.goldBright)
        let pr = 2.4 * scale
        ctx.fillEllipse(in: CGRect(x: d - pr, y: d - pr, width: pr * 2, height: pr * 2))

        ctx.restoreGState()
    }
    ctx.restoreGState()
}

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

// Draw image with smart long-photo / portrait protection (fitMode renders ambient backdrop + crisp full-visible foreground)
func drawPhotoCell(
    ctx: CGContext,
    img: CGImage,
    rect: CGRect,
    zoom: CGFloat,
    panX: CGFloat,
    panY: CGFloat,
    scale: CGFloat,
    fitMode: Bool = false,
    cornerRadius: CGFloat = 6
) {
    ctx.saveGState()
    let rr = CGPath(roundedRect: rect, cornerWidth: cornerRadius * scale, cornerHeight: cornerRadius * scale, transform: nil)
    ctx.addPath(rr)
    ctx.clip()

    let iw = CGFloat(img.width)
    let ih = CGFloat(img.height)

    if fitMode {
        // Darkened ambient fill behind + crisp full-visible photo with subtle framing
        ctx.setFillColor(AMColors.bg)
        ctx.fill(rect)
        let bgS = max(rect.width / iw, rect.height / ih) * 1.15
        ctx.saveGState()
        ctx.setAlpha(0.24)
        ctx.draw(img, in: CGRect(x: rect.midX - iw * bgS / 2, y: rect.midY - ih * bgS / 2, width: iw * bgS, height: ih * bgS))
        ctx.restoreGState()

        // Slight inner margin + gentle zoom so long/tall screenshots & portraits never get clipped
        let pad = 6.0 * scale
        let availW = max(20, rect.width - pad * 2)
        let availH = max(20, rect.height - pad * 2)
        let fgZoom = 1.0 + (zoom - 1.0) * 0.45
        let fgS = min(availW / iw, availH / ih) * min(1.03, fgZoom)
        let dw = iw * fgS
        let dh = ih * fgS
        let fgRect = CGRect(x: rect.midX - dw / 2, y: rect.midY - dh / 2, width: dw, height: dh)

        // Subtle shadow plate behind the fitted photo
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -4 * scale), blur: 18 * scale, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.7))
        ctx.setFillColor(AMColors.voidBg)
        ctx.fill(fgRect)
        ctx.restoreGState()

        ctx.interpolationQuality = .high
        ctx.draw(img, in: fgRect)

        // Crisp hairline gold border on the actual photo edge
        ctx.setStrokeColor(AMColors.withAlpha(AMColors.goldBright, 0.42))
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
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.45))
    ctx.setLineWidth(1.2 * scale)
    ctx.addPath(rr)
    ctx.strokePath()
    ctx.restoreGState()
}

// Aspect-aware bento layout for 1..N photos (specifically optimized for tall/long photos when count is small!)
func computeBentoRects(images: [CGImage], stage: CGRect, gap: CGFloat) -> [CGRect] {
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
        return [stage]
    case 2:
        // Wide landscape photos -> stack vertically; Portrait/tall photos -> side-by-side vertical panels
        if isStagePortrait || (avgAsp > 1.38 && portraitCount == 0) {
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
        if !isStagePortrait && portraitCount >= 2 {
            // 3 tall vertical columns so portrait/long photos fit almost 1:1!
            let cw = (w - gap * 2) / 3
            return [
                CGRect(x: x, y: y, width: cw, height: h),
                CGRect(x: x + cw + gap, y: y, width: cw, height: h),
                CGRect(x: x + (cw + gap) * 2, y: y, width: cw, height: h)
            ]
        }
        if isStagePortrait {
            let topH = h * 0.54 - gap * 0.5
            let botH = h - topH - gap
            let bw = (w - gap) / 2
            return [
                CGRect(x: x, y: y + botH + gap, width: w, height: topH),
                CGRect(x: x, y: y, width: bw, height: botH),
                CGRect(x: x + bw + gap, y: y, width: bw, height: botH)
            ]
        }
        // Check if photo[0] is portrait -> give it a tall left column
        let lw = aspects[0] < 0.9 ? (w * 0.44 - gap * 0.5) : (w * 0.56 - gap * 0.5)
        let rw = w - lw - gap
        let rh = (h - gap) / 2
        return [
            CGRect(x: x, y: y, width: lw, height: h),
            CGRect(x: x + lw + gap, y: y + rh + gap, width: rw, height: rh),
            CGRect(x: x + lw + gap, y: y, width: rw, height: rh)
        ]
    case 4:
        if !isStagePortrait && portraitCount >= 3 {
            // 4 vertical cinema-strip portrait columns!
            let cw = (w - gap * 3) / 4
            return (0..<4).map { i in
                CGRect(x: x + CGFloat(i) * (cw + gap), y: y, width: cw, height: h)
            }
        }
        let cw = (w - gap) / 2
        let ch = (h - gap) / 2
        return [
            CGRect(x: x, y: y + ch + gap, width: cw, height: ch),
            CGRect(x: x + cw + gap, y: y + ch + gap, width: cw, height: ch),
            CGRect(x: x, y: y, width: cw, height: ch),
            CGRect(x: x + cw + gap, y: y, width: cw, height: ch)
        ]
    case 5:
        if !isStagePortrait && portraitCount >= 4 {
            let cw = (w - gap * 4) / 5
            return (0..<5).map { i in
                CGRect(x: x + CGFloat(i) * (cw + gap), y: y, width: cw, height: h)
            }
        }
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
        let stageAspect = max(0.35, w / max(1, h))
        let targetCellAspect: CGFloat = avgAsp < 0.85 ? 0.88 : 1.15
        let idealRows = sqrt(CGFloat(count) * targetCellAspect / stageAspect)
        let rows = max(2, min(count, Int(round(idealRows))))
        let baseCols = count / rows
        let rem = count % rows
        let rowH = (h - gap * CGFloat(rows - 1)) / CGFloat(rows)

        var rects: [CGRect] = []
        rects.reserveCapacity(count)
        for r in 0..<rows {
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

// Compute layout zones (reserving sleek bottom Timeline Rail strip so nothing overlaps!)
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

    // Dedicated bottom chronological Timeline Rail
    let railH = (isPortrait ? 64.0 : 54.0) * scale
    let timelineRect = CGRect(x: innerX, y: margin + 16 * scale, width: innerW, height: railH)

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
        let pw = w * 0.31
        panelRect = CGRect(x: innerX + innerW - pw, y: contentBottom, width: pw, height: contentH)
        stageRect = CGRect(x: innerX, y: contentBottom, width: innerW - pw - 18 * scale, height: contentH)
    }

    // Centered full-stage literary card for 0-photo journal-only days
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

// Draw the animated Date Timeline Transition Rail at the bottom of every slide!
func drawTimelineRail(
    ctx: CGContext,
    rect: CGRect,
    slide: SlideInput,
    overallProgress: CGFloat,
    transEase: CGFloat,
    beatFlash: CGFloat,
    scale: CGFloat,
    fadeAlpha: CGFloat
) {
    ctx.saveGState()
    ctx.setAlpha(fadeAlpha)

    let railBg = CGPath(roundedRect: rect, cornerWidth: 9 * scale, cornerHeight: 9 * scale, transform: nil)
    ctx.addPath(railBg)
    ctx.setFillColor(AMColors.withAlpha(AMColors.surface, 0.88))
    ctx.fillPath()
    ctx.addPath(railBg)
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.38 + 0.35 * beatFlash))
    ctx.setLineWidth(1.0 * scale)
    ctx.strokePath()

    // Clip sliding labels strictly inside the rail
    ctx.addPath(railBg)
    ctx.clip()

    let midY = rect.midY
    let centerX = rect.midX
    let stepW = min(290 * scale, rect.width * 0.25)

    // Horizontal timeline track line
    let lineL = rect.minX + 18 * scale
    let lineR = rect.maxX - 18 * scale
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.22))
    ctx.setLineWidth(1.5 * scale)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: lineL, y: midY))
    ctx.addLine(to: CGPoint(x: lineR, y: midY))
    ctx.strokePath()

    // Subtle year progress fill along the bottom edge of the rail
    let progW = (lineR - lineL) * max(0.015, min(1.0, overallProgress))
    ctx.setFillColor(AMColors.withAlpha(AMColors.goldBright, 0.72))
    ctx.fill(CGRect(x: lineL, y: rect.minY + 3 * scale, width: progW, height: 2.5 * scale))

    // Left chapter badge (ACT · Month)
    let actFont = makeFont("STSongti-SC-Bold", size: 17 * scale)
    let actColor = (slide.month_changed == true) ? AMColors.goldBright : AMColors.withAlpha(AMColors.gold, 0.85)
    drawWrappedText(
        ctx: ctx,
        text: slide.act,
        rect: CGRect(x: rect.minX + 18 * scale, y: midY - 11 * scale, width: 145 * scale, height: 24 * scale),
        font: actFont,
        color: actColor,
        alignment: .left,
        lineSpacing: 1
    )

    // Sliding offset during day-to-day timeline transition (glides smoothly from right -> center!)
    let slideOffset = (1.0 - transEase) * stepW
    let neighborFont = makeFont("STSongti-SC-Bold", size: 18 * scale)
    let activeFont = makeFont("STSongti-SC-Black", size: 24 * scale)

    // Previous date gliding out to the left
    if let prevD = slide.prev_date, !prevD.isEmpty {
        let px = centerX - stepW + slideOffset
        let pAlpha = max(0.28, 0.65 - 0.25 * transEase)
        drawCenteredSingleLine(ctx: ctx, text: "‹  \(prevD)", centerX: px, baselineY: midY - 7 * scale, font: neighborFont, color: AMColors.withAlpha(AMColors.muted, pAlpha))
    }

    // Next date waiting on the right
    if let nextD = slide.next_date, !nextD.isEmpty {
        let nx = centerX + stepW + slideOffset
        drawCenteredSingleLine(ctx: ctx, text: "\(nextD)  ›", centerX: nx, baselineY: midY - 7 * scale, font: neighborFont, color: AMColors.withAlpha(AMColors.dim, 0.58))
    }

    // Center active Date Pill gliding cleanly into lock!
    let curX = centerX + slideOffset
    let curLabel = slide.weekday.isEmpty ? "◆  \(slide.date)  ◆" : "◆  \(slide.date)  \(slide.weekday)  ◆"
    let curTextW = measureSingleLineWidth(text: curLabel, font: activeFont)
    let pillW = curTextW + 34 * scale
    let pillH = rect.height - 14 * scale
    let pillRect = CGRect(x: curX - pillW / 2.0, y: midY - pillH / 2.0, width: pillW, height: pillH)
    let pillPath = CGPath(roundedRect: pillRect, cornerWidth: pillH / 2.0, cornerHeight: pillH / 2.0, transform: nil)

    // Crimson-gold glow behind center active date on beat hit
    if beatFlash > 0.05 || transEase < 0.95 {
        let pulse = max(beatFlash, (1.0 - transEase) * 0.85)
        drawRadialGlow(ctx: ctx, center: CGPoint(x: curX, y: midY), radius: pillW * 0.72, color: AMColors.crimsonLit, maxAlpha: 0.45 * pulse)
    }

    ctx.saveGState()
    ctx.addPath(pillPath)
    ctx.setFillColor(AMColors.velvetDeep)
    ctx.fillPath()
    ctx.addPath(pillPath)
    ctx.setStrokeColor(AMColors.goldBright)
    ctx.setLineWidth(1.6 * scale)
    ctx.strokePath()
    ctx.restoreGState()

    drawCenteredSingleLine(ctx: ctx, text: curLabel, centerX: curX, baselineY: midY - 9 * scale, font: activeFont, color: AMColors.ink)

    ctx.restoreGState()
}

// Pre-render the static Masquerade Playbill / Literary Card overlay ONCE per slide!
func buildPlaybillOverlay(w: Int, h: Int, slide: SlideInput) -> CGImage? {
    let wf = CGFloat(w)
    let hf = CGFloat(h)
    let scale = min(wf, hf) / 1080.0
    let isPortrait = h > w
    let M = computeLayoutMetrics(w: wf, h: hf)

    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return nil
    }
    ctx.clear(CGRect(x: 0, y: 0, width: wf, height: hf))
    drawMasqueradeFrame(ctx: ctx, rect: M.outerFrame, scale: scale, alpha: 0.92)

    // CASE A: 0-Photo Journal-Only Day -> Full-Stage Masquerade Literary Spotlight Card (NO empty photo box!)
    if slide.images.isEmpty {
        let card = M.literaryCardRect
        let prr = CGPath(roundedRect: card, cornerWidth: 14 * scale, cornerHeight: 14 * scale, transform: nil)
        ctx.saveGState()
        ctx.addPath(prr)
        ctx.setFillColor(AMColors.withAlpha(AMColors.surface, 0.92))
        ctx.fillPath()
        ctx.addPath(prr)
        ctx.setStrokeColor(AMColors.withAlpha(AMColors.goldBright, 0.58))
        ctx.setLineWidth(1.6 * scale)
        ctx.strokePath()
        // Inner filigree border
        let innerRR = CGPath(roundedRect: card.insetBy(dx: 10 * scale, dy: 10 * scale), cornerWidth: 10 * scale, cornerHeight: 10 * scale, transform: nil)
        ctx.addPath(innerRR)
        ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.28))
        ctx.setLineWidth(0.9 * scale)
        ctx.strokePath()
        ctx.restoreGState()

        // Crimson top crown accent bar
        ctx.setFillColor(AMColors.crimsonLit)
        ctx.fill(CGRect(x: card.midX - 90 * scale, y: card.maxY - 5 * scale, width: 180 * scale, height: 4 * scale))

        let px = card.minX + 64 * scale
        let pw = card.width - 128 * scale
        var curTop = card.maxY - 48 * scale

        // 1. Motif + Act eyebrow
        let eyeFont = makeFont("STSongti-SC-Bold", size: 22 * scale)
        drawWrappedText(ctx: ctx, text: "──  ✦  \(slide.act) · 时光手记  ✦  ──", rect: CGRect(x: px, y: curTop - 32 * scale, width: pw, height: 32 * scale), font: eyeFont, color: AMColors.goldBright, alignment: .center, lineSpacing: 2)
        curTop -= 48 * scale

        // 2. Prominent Hero Date Display
        let dateStr = slide.weekday.isEmpty ? slide.date : "\(slide.date)   \(slide.weekday)"
        let dateFont = makeFont("STSongti-SC-Black", size: (isPortrait ? 52 : 60) * scale)
        drawWrappedText(ctx: ctx, text: dateStr, rect: CGRect(x: px, y: curTop - 76 * scale, width: pw, height: 76 * scale), font: dateFont, color: AMColors.ink, alignment: .center, lineSpacing: 2)
        curTop -= 86 * scale

        // 3. Centered Location Badges
        let locList = parseLocationBadges(slide.location)
        if !locList.isEmpty {
            let locFont = makeFont("PingFangSC-Semibold", size: 25 * scale)
            curTop = drawLocationBadges(ctx: ctx, locations: locList, x: px, topY: curTop, maxWidth: pw, font: locFont, scale: scale, centered: true)
            curTop -= 12 * scale
        }

        // 4. Prominent Day Title
        if !slide.day_title.isEmpty {
            let titleFont = makeFont("STSongti-SC-Black", size: (isPortrait ? 38 : 44) * scale)
            let measuredH = measureWrappedHeight(text: slide.day_title, width: pw, font: titleFont, lineSpacing: 10 * scale)
            let titleH = min(150 * scale, max(54 * scale, measuredH + 10 * scale))
            drawWrappedText(ctx: ctx, text: slide.day_title, rect: CGRect(x: px, y: curTop - titleH, width: pw, height: titleH), font: titleFont, color: AMColors.goldBright, alignment: .center, lineSpacing: 10 * scale)
            curTop -= (titleH + 18 * scale)
        }

        // 5. Diamond Divider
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

        // 6. Spacious Journal Text (with blue + ↗ rich link rendering)
        let sum = slide.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !sum.isEmpty {
            let visCount = visibleSummaryCharCount(sum)
            let availH = max(60 * scale, curTop - (card.minY + 38 * scale))
            let fontSize: CGFloat = visCount > 220 ? 24 * scale : (visCount > 100 ? 28 * scale : 33 * scale)
            drawRichSummaryText(ctx: ctx, text: sum, rect: CGRect(x: px + 24 * scale, y: card.minY + 38 * scale, width: pw - 48 * scale, height: availH), fontSize: fontSize, color: AMColors.ink, alignment: .center, lineSpacing: 12 * scale)
        }

        return ctx.makeImage()
    }

    // CASE B: Standard Photo Collage + Side Playbill Panel + Top-Left Luminous Date Stamp
    let panelRect = M.panelRect
    let prr = CGPath(roundedRect: panelRect, cornerWidth: 10 * scale, cornerHeight: 10 * scale, transform: nil)
    ctx.saveGState()
    ctx.addPath(prr)
    ctx.setFillColor(AMColors.surface)
    ctx.fillPath()
    ctx.addPath(prr)
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.44))
    ctx.setLineWidth(1.2 * scale)
    ctx.strokePath()
    ctx.restoreGState()

    // Crimson left accent ribbon inside panel
    ctx.setFillColor(AMColors.crimsonLit)
    ctx.fill(CGRect(x: panelRect.minX, y: panelRect.minY + 18 * scale, width: 4.0 * scale, height: panelRect.height - 36 * scale))

    let px = panelRect.minX + 26 * scale
    let pw = panelRect.width - 50 * scale
    var curTop = panelRect.maxY - 24 * scale

    // 1. Act eyebrow + Part label
    let eyebrow = slide.part_label.isEmpty ? slide.act : "\(slide.act)   ·   \(slide.part_label)"
    let eyeFont = makeFont("STSongti-SC-Bold", size: 18 * scale)
    drawWrappedText(ctx: ctx, text: eyebrow, rect: CGRect(x: px, y: curTop - 26 * scale, width: pw, height: 26 * scale), font: eyeFont, color: AMColors.goldBright, alignment: .left, lineSpacing: 2)
    curTop -= 34 * scale

    // 2. Prominent Luminous Date Header Plaque (much bigger & unmistakably legible!)
    let datePlaqueH = (isPortrait ? 58.0 : 66.0) * scale
    let datePlaque = CGRect(x: px, y: curTop - datePlaqueH, width: pw, height: datePlaqueH)
    let dpPath = CGPath(roundedRect: datePlaque, cornerWidth: 9 * scale, cornerHeight: 9 * scale, transform: nil)
    ctx.saveGState()
    ctx.addPath(dpPath)
    ctx.setFillColor(AMColors.withAlpha(AMColors.velvetDeep, 0.75))
    ctx.fillPath()
    ctx.addPath(dpPath)
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.goldBright, 0.62))
    ctx.setLineWidth(1.2 * scale)
    ctx.strokePath()
    ctx.restoreGState()

    let dateFont = makeFont("STSongti-SC-Black", size: (isPortrait ? 38 : 44) * scale)
    let wkFont = makeFont("PingFangSC-Semibold", size: (isPortrait ? 19 : 21) * scale)
    let dateNumW = measureSingleLineWidth(text: slide.date, font: dateFont)
    drawWrappedText(
        ctx: ctx,
        text: slide.date,
        rect: CGRect(x: datePlaque.minX + 14 * scale, y: datePlaque.minY + 6 * scale, width: dateNumW + 12 * scale, height: datePlaqueH - 12 * scale),
        font: dateFont,
        color: AMColors.ink,
        alignment: .left,
        lineSpacing: 1
    )
    if !slide.weekday.isEmpty {
        let wkW = measureSingleLineWidth(text: slide.weekday, font: wkFont) + 18 * scale
        let wkH = 30 * scale
        let wkRect = CGRect(x: min(datePlaque.maxX - wkW - 12 * scale, datePlaque.minX + 24 * scale + dateNumW), y: datePlaque.midY - wkH / 2.0, width: wkW, height: wkH)
        let wkPath = CGPath(roundedRect: wkRect, cornerWidth: 6 * scale, cornerHeight: 6 * scale, transform: nil)
        ctx.saveGState()
        ctx.addPath(wkPath)
        ctx.setFillColor(AMColors.withAlpha(AMColors.crimsonLit, 0.78))
        ctx.fillPath()
        ctx.restoreGState()
        drawCenteredSingleLine(ctx: ctx, text: slide.weekday, centerX: wkRect.midX, baselineY: wkRect.midY - 7 * scale, font: wkFont, color: AMColors.ink)
    }
    curTop -= (datePlaqueH + 14 * scale)

    // 3. Apple Specific Locations — Large Gold-Trimmed Pill Badges (no '、')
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
        curTop -= 6 * scale
    }

    // 4. Day Title
    if !slide.day_title.isEmpty {
        let titleFont = makeFont("STSongti-SC-Bold", size: (isPortrait ? 26 : 30) * scale)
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
    curTop -= 22 * scale

    // 6. Daily Summary Text (with blue + ↗ rich link rendering)
    let sum = slide.summary.trimmingCharacters(in: .whitespacesAndNewlines)
    if !sum.isEmpty {
        let visCount = visibleSummaryCharCount(sum)
        let availH = max(40 * scale, curTop - (panelRect.minY + 20 * scale))
        let fontSize: CGFloat
        if visCount > 180 { fontSize = (isPortrait ? 16 : 18) * scale }
        else if visCount > 90 { fontSize = (isPortrait ? 18.5 : 21) * scale }
        else { fontSize = (isPortrait ? 21.5 : 24) * scale }
        drawRichSummaryText(ctx: ctx, text: sum, rect: CGRect(x: px, y: panelRect.minY + 20 * scale, width: pw, height: availH), fontSize: fontSize, color: AMColors.muted, alignment: .left, lineSpacing: 8 * scale)
    }

    // 7. Prominent Floating Date Stamp on the Top-Left corner of the Photo Stage!
    let stampFont = makeFont("STSongti-SC-Black", size: (isPortrait ? 26 : 30) * scale)
    let stampText = slide.weekday.isEmpty ? "✦  \(slide.date)" : "✦  \(slide.date)  ·  \(slide.weekday)"
    let stampW = measureSingleLineWidth(text: stampText, font: stampFont) + 34 * scale
    let stampH = (isPortrait ? 44.0 : 48.0) * scale
    let stampRect = CGRect(
        x: M.stageRect.minX + 14 * scale,
        y: M.stageRect.maxY - stampH - 14 * scale,
        width: stampW,
        height: stampH
    )
    let stampPath = CGPath(roundedRect: stampRect, cornerWidth: 9 * scale, cornerHeight: 9 * scale, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -4 * scale), blur: 14 * scale, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.65))
    ctx.addPath(stampPath)
    ctx.setFillColor(AMColors.withAlpha(AMColors.voidBg, 0.78))
    ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(stampPath)
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.goldBright, 0.72))
    ctx.setLineWidth(1.4 * scale)
    ctx.strokePath()
    ctx.restoreGState()
    drawCenteredSingleLine(ctx: ctx, text: stampText, centerX: stampRect.midX, baselineY: stampRect.midY - 10 * scale, font: stampFont, color: AMColors.goldBright)

    return ctx.makeImage()
}

func drawCurtainCard(ctx: CGContext, w: CGFloat, h: CGFloat, title: String, subtitle: String, stats: String, avatar: CGImage?, timeSec: Double, alpha: CGFloat, isOutro: Bool) {
    let scale = min(w, h) / 1080.0
    drawLinearGradient(ctx: ctx, rect: CGRect(x: 0, y: 0, width: w, height: h), colors: [AMColors.voidBg, AMColors.bg, AMColors.velvetDeep], start: CGPoint(x: 0, y: 0), end: CGPoint(x: w * 0.2, y: h))
    drawRadialGlow(ctx: ctx, center: CGPoint(x: w * 0.25, y: h * 0.78), radius: w * 0.55, color: AMColors.crimson, maxAlpha: 0.28 * alpha)
    drawRadialGlow(ctx: ctx, center: CGPoint(x: w * 0.78, y: h * 0.25), radius: w * 0.50, color: AMColors.violet, maxAlpha: 0.25 * alpha)
    drawStardust(ctx: ctx, w: w, h: h, timeSec: timeSec, alpha: alpha)

    let margin = 36.0 * scale
    drawMasqueradeFrame(ctx: ctx, rect: CGRect(x: margin, y: margin, width: w - margin * 2, height: h - margin * 2), scale: scale, alpha: 0.85 * alpha)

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
    elapsedSec: Double,
    overallProgress: CGFloat,
    timeSec: Double,
    fadeAlpha: CGFloat,
    beatFlash: CGFloat
) {
    let scale = min(w, h) / 1080.0
    let M = computeLayoutMetrics(w: w, h: h)

    // Smooth cubic ease-out for the day-to-day timeline slide transition (0.28s)
    let transDur = min(0.28, max(0.14, (slide.end_time - slide.start_time) * 0.35))
    let rawTrans = CGFloat(min(1.0, max(0.0, elapsedSec / transDur)))
    let transEase = 1.0 - pow(1.0 - rawTrans, 3.0)

    // 1. Abyssal stage backdrop
    drawLinearGradient(ctx: ctx, rect: CGRect(x: 0, y: 0, width: w, height: h), colors: [AMColors.voidBg, AMColors.bg, AMColors.bgSoft], start: CGPoint(x: 0, y: 0), end: CGPoint(x: w, y: h))

    if let first = imgs.first {
        let iw = CGFloat(first.width)
        let ih = CGFloat(first.height)
        let s = max(w / iw, h / ih) * 1.1
        ctx.saveGState()
        ctx.setAlpha(0.14 * fadeAlpha)
        ctx.draw(first, in: CGRect(x: (w - iw * s) / 2, y: (h - ih * s) / 2, width: iw * s, height: ih * s))
        ctx.restoreGState()
    } else {
        // Extra atmospheric spotlights for 0-photo literary spotlight days
        drawRadialGlow(ctx: ctx, center: CGPoint(x: w * 0.5, y: h * 0.56), radius: w * 0.45, color: AMColors.velvet, maxAlpha: 0.32 * fadeAlpha)
    }

    let eBoost = CGFloat(min(1.0, slide.energy * 2.2))
    drawRadialGlow(ctx: ctx, center: CGPoint(x: w * 0.14, y: h * 0.88), radius: w * 0.55, color: AMColors.crimson, maxAlpha: (0.16 + 0.14 * eBoost + 0.24 * beatFlash) * fadeAlpha)
    drawRadialGlow(ctx: ctx, center: CGPoint(x: w * 0.86, y: h * 0.18), radius: w * 0.50, color: AMColors.violet, maxAlpha: (0.14 + 0.12 * eBoost) * fadeAlpha)
    drawStardust(ctx: ctx, w: w, h: h, timeSec: timeSec, alpha: fadeAlpha)

    // 2. Photo Stage with subtle chronological glide-in transition + smart long-photo fitting
    let stageRect = M.stageRect
    let punch = beatFlash * 0.045
    let zoom = 1.0 + 0.052 * slideProg + punch
    let stageSlideDX = (1.0 - transEase) * 26.0 * scale

    if !imgs.isEmpty {
        ctx.saveGState()
        ctx.clip(to: stageRect)
        ctx.setAlpha(fadeAlpha)
        ctx.translateBy(x: stageSlideDX, y: 0)

        let gridGap: CGFloat = imgs.count > 12 ? 6 * scale : (imgs.count > 6 ? 8 * scale : 10 * scale)
        let cellRadius: CGFloat = imgs.count > 12 ? 4 : 6
        let rects = computeBentoRects(images: imgs, stage: stageRect, gap: gridGap)

        for (i, img) in imgs.enumerated() {
            let r = rects[i]
            let imgAsp = CGFloat(img.width) / max(1, CGFloat(img.height))
            let boxAsp = r.width / max(1, r.height)
            let ratioMismatch = imgAsp / max(0.01, boxAsp)
            // Smart long-photo protection: especially generous for 1..6 photos so tall/long screenshots & portraits are NEVER chopped!
            let useFit: Bool
            if imgs.count == 1 {
                useFit = (ratioMismatch < 0.72 || ratioMismatch > 1.50)
            } else if imgs.count <= 4 {
                useFit = (ratioMismatch < 0.62 || ratioMismatch > 1.65)
            } else if imgs.count <= 8 {
                useFit = (ratioMismatch < 0.52 || ratioMismatch > 1.85)
            } else {
                useFit = (ratioMismatch < 0.42 || ratioMismatch > 2.20)
            }
            let panX: CGFloat = (i % 2 == 0) ? (slideProg - 0.5) : (0.5 - slideProg)
            let panY: CGFloat = (i % 3 == 0) ? (slideProg - 0.5) * 0.6 : 0.0
            drawPhotoCell(ctx: ctx, img: img, rect: r, zoom: zoom, panX: panX, panY: panY, scale: scale, fitMode: useFit, cornerRadius: cellRadius)
        }
        ctx.restoreGState()

        // Golden light-sweep transition shimmer across stage on major drops or month transitions
        if (slide.is_drop == true || slide.month_changed == true) && rawTrans < 1.0 {
            let sweepX = stageRect.minX + stageRect.width * transEase
            let beamW = 140 * scale
            let sweepAlpha = (1.0 - rawTrans) * 0.35 * fadeAlpha
            let beamRect = CGRect(x: sweepX - beamW / 2, y: stageRect.minY, width: beamW, height: stageRect.height)
            ctx.saveGState()
            ctx.clip(to: stageRect)
            drawLinearGradient(
                ctx: ctx,
                rect: beamRect,
                colors: [
                    AMColors.withAlpha(AMColors.goldBright, 0.0),
                    AMColors.withAlpha(AMColors.goldBright, sweepAlpha),
                    AMColors.withAlpha(AMColors.goldBright, 0.0)
                ],
                start: CGPoint(x: beamRect.minX, y: beamRect.midY),
                end: CGPoint(x: beamRect.maxX, y: beamRect.midY)
            )
            ctx.restoreGState()
        }
    }

    // 3. Beat-hit golden rim bloom flash on drops & strong downbeats
    if beatFlash > 0.02 {
        let rimRect = imgs.isEmpty ? M.literaryCardRect : stageRect
        ctx.saveGState()
        ctx.setStrokeColor(AMColors.withAlpha(AMColors.goldBright, 0.68 * beatFlash))
        ctx.setLineWidth((slide.is_drop == true ? 7.0 : 4.5) * scale)
        ctx.stroke(rimRect)
        ctx.restoreGState()
    }

    // 4. Composite pre-rendered Playbill / Literary Card & Masquerade Frame overlay
    if let ov = overlay {
        ctx.saveGState()
        ctx.setAlpha(fadeAlpha)
        ctx.draw(ov, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.restoreGState()
    }

    // 5. Animated Chronological Date Timeline Rail (always crisp at bottom)
    drawTimelineRail(
        ctx: ctx,
        rect: M.timelineRect,
        slide: slide,
        overallProgress: overallProgress,
        transEase: transEase,
        beatFlash: beatFlash,
        scale: scale,
        fadeAlpha: fadeAlpha
    )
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
let introFade = max(1, Int(0.55 * Double(FPS)))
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

// 2. Beat-Synced Slides with Date Timeline Transition
let totalSlides = cfg.slides.count
for (idx, slide) in cfg.slides.enumerated() {
    autoreleasepool {
        let targetEndFrame = max(Int(frameIdx) + 6, Int(round(slide.end_time * Double(FPS))))
        let nFrames = targetEndFrame - Int(frameIdx)
        let maxThumbPx = slide.images.count <= 1 ? 1600 : (slide.images.count <= 2 ? 1200 : (slide.images.count <= 6 ? 880 : (slide.images.count <= 12 ? 640 : 480)))
        let imgs = slide.images.compactMap { loadCGImage(path: $0, maxPx: maxThumbPx) }
        let overallProg = CGFloat(idx + 1) / CGFloat(max(1, totalSlides))
        let overlay = buildPlaybillOverlay(w: W, h: H, slide: slide)

        let dur = slide.end_time - slide.start_time
        let isFastCut = dur < 0.9
        let fadeInF = max(1, Int((isFastCut ? 0.06 : 0.14) * Double(FPS)))
        let fadeOutF = max(1, Int((isFastCut ? 0.06 : 0.14) * Double(FPS)))
        let flashFrames = max(1, Int((slide.is_drop == true ? 0.30 : 0.20) * Double(FPS)))

        for f in 0..<nFrames {
            let prog = CGFloat(f) / CGFloat(max(1, nFrames - 1))
            let elapsed = Double(f) / Double(FPS)
            let aIn = min(1.0, CGFloat(f + 1) / CGFloat(fadeInF))
            let aOut = min(1.0, CGFloat(nFrames - f) / CGFloat(fadeOutF))
            let alpha = min(aIn, aOut)
            let flashRaw = f < flashFrames ? (1.0 - CGFloat(f) / CGFloat(flashFrames)) : 0.0
            let beatFlash = flashRaw * flashRaw * CGFloat(slide.impact)
            let tSec = Double(frameIdx) / Double(FPS)
            appendFrame { ctx in
                drawMasqueradeSlideFrame(
                    ctx: ctx,
                    w: CGFloat(W),
                    h: CGFloat(H),
                    imgs: imgs,
                    overlay: overlay,
                    slide: slide,
                    slideProg: prog,
                    elapsedSec: elapsed,
                    overallProgress: overallProg,
                    timeSec: tSec,
                    fadeAlpha: alpha,
                    beatFlash: beatFlash
                )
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
