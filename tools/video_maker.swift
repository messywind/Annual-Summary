import Foundation
import AVFoundation
import CoreGraphics
import CoreText
import CoreVideo
import ImageIO
import VideoToolbox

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

struct LyricCue: Codable {
    let burst: Bool?
    let start: Double
    let end: Double
    let text: String
}

struct VideoConfig: Codable {
    let lyrics: [LyricCue]?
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
    let intro_gif_path: String?
    let emblem_path: String?
    let cover_bg_path: String?
    let outro_bg_path: String?
    let footprint_map_path: String?
    let intro_band: [String]?
    let intro_stamps: [String]?
    let outro_stamps: [String]?
    let bgm_path: String?
    let bgm_offset: Double?
    let bgm_end: Double?
    let intro_end: Double
    let outro_start: Double
    let total_duration: Double
    let slides: [SlideInput]
}

struct FrameAnimation {
    let frames: [CGImage]
    let cumulativeEnds: [Double]
    let totalDuration: Double

    static func load(path: String?) -> FrameAnimation? {
        guard let p = path, !p.isEmpty, FileManager.default.fileExists(atPath: p) else { return nil }
        let url = URL(fileURLWithPath: p)
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let cnt = CGImageSourceGetCount(src)
        if cnt <= 0 { return nil }
        var imgs: [CGImage] = []
        var ends: [Double] = []
        var acc = 0.0
        for i in 0..<cnt {
            guard let img = CGImageSourceCreateImageAtIndex(src, i, nil) else { continue }
            var delay = 0.08
            if let props = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any],
               let gif = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
                if let unclamped = gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double, unclamped > 0.01 {
                    delay = unclamped
                } else if let clamped = gif[kCGImagePropertyGIFDelayTime] as? Double, clamped > 0.01 {
                    delay = clamped
                }
            }
            acc += delay
            imgs.append(img)
            ends.append(acc)
        }
        guard !imgs.isEmpty, acc > 0.01 else { return nil }
        return FrameAnimation(frames: imgs, cumulativeEnds: ends, totalDuration: acc)
    }

    static func loadPerformance(path: String, duration: Double) -> FrameAnimation? {
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        guard let track = asset.tracks(withMediaType: .video).first,
              track.hasMediaCharacteristic(.containsAlphaChannel),
              let reader = try? AVAssetReader(asset: asset) else { return nil }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: min(duration, 6), preferredTimescale: 600))
        guard reader.startReading() else { return nil }
        var images: [CGImage] = []
        var ends: [Double] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return nil }
            var image: CGImage?
            guard VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image) == noErr,
                  let image else { return nil }
            // HEVC alpha samples can have invalid durations. The next PTS ends the previous frame.
            let start = sample.presentationTimeStamp.seconds
            if !images.isEmpty {
                guard start.isFinite, start > (ends.last ?? 0) else { return nil }
                ends.append(start)
            }
            // Copy out of the decoder's finite surface pool before reading the next frame.
            let ratio = min(0.8, 336 / CGFloat(max(image.width, image.height)))
            images.append(prescaleCGImage(image, targetW: Int(CGFloat(image.width) * ratio), targetH: Int(CGFloat(image.height) * ratio)))
        }
        guard reader.status == .completed, !images.isEmpty else { return nil }
        let total = min(reader.timeRange.duration.seconds, track.timeRange.end.seconds)
        guard total > (ends.last ?? 0) else { return nil }
        ends.append(total)
        return FrameAnimation(frames: images, cumulativeEnds: ends, totalDuration: total)
    }

    func frame(at timeSec: Double) -> CGImage? {
        guard !frames.isEmpty else { return nil }
        let t = timeSec.truncatingRemainder(dividingBy: totalDuration)
        let pos = t >= 0 ? t : (t + totalDuration)
        for (i, endT) in cumulativeEnds.enumerated() {
            if pos <= endT { return frames[i] }
        }
        return frames.last
    }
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
// Concurrent Quartz shape rasterization can corrupt antialiased edge pixels even on separate bitmap contexts.
private let shapeRasterLock = NSLock()
// Native CVPixelBuffer BGRA byte layout (eliminates RGBA->BGRA channel swizzling on every full-screen blit!)
let bgraBitmapInfo: UInt32 = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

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

struct StageProjection {
    let gold: CGImage?
    let aura: CGImage?
    let red: CGImage?
    let blue: CGImage?

    init(cue: LyricCue, width: CGFloat, scale: CGFloat) {
        let font = makeFont("HiraMinProN-W6", size: min(94 * scale, width * 0.064))
        let textWidth = ceil(min(width * 0.88, measureSingleLineWidth(text: cue.text, font: font) + 2 * scale))
        let spacing = 2 * scale
        let pad = ceil(26 * scale)
        let textHeight = ceil(measureWrappedHeight(text: cue.text, width: textWidth, font: font, lineSpacing: spacing) + 4 * scale)
        let ink = CGRect(x: pad, y: pad, width: textWidth, height: textHeight)
        func plate(_ color: CGColor, shadowColor: CGColor? = nil, blur: CGFloat = 0) -> CGImage? {
            guard let ctx = CGContext(data: nil, width: Int(textWidth + 2 * pad), height: Int(textHeight + 2 * pad), bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: bgraBitmapInfo) else { return nil }
            if let sc = shadowColor, blur > 0 { ctx.setShadow(offset: .zero, blur: blur, color: sc) }
            drawWrappedText(ctx: ctx, text: cue.text, rect: ink, font: font, color: color, alignment: .center, lineSpacing: spacing)
            return ctx.makeImage()
        }
        gold = plate(AMColors.goldBright, shadowColor: AMColors.roseGlow, blur: pad * 0.85)
        aura = plate(AMColors.auroraWarm, shadowColor: AMColors.crimsonLit, blur: pad * 1.15)
        red = plate(AMColors.roseGlow)
        blue = cue.burst == true ? plate(AMColors.linkBlue) : nil
    }

    func draw(in ctx: CGContext, rect: CGRect, elapsed: Double, remaining: Double) {
        guard let gold, rect.height > 0, elapsed >= 0, remaining > 0 else { return }
        let burst = blue != nil
        let scale = max(0.5, rect.height / 96.0)
        let enterDur = burst ? 0.72 : 0.66
        let t = CGFloat(min(1.0, elapsed / enterDur))
        // Smooth quintic ease-out for heroic, effortless, free-spirited arrival (ZERO mechanical vibration!)
        let invT = 1.0 - t
        let easeOut = 1.0 - invT * invT * invT * invT
        let impact = invT * invT * invT
        let fade = max(0, min(1, CGFloat(elapsed / (burst ? 0.16 : 0.24)), CGFloat(remaining / 0.28)))
        if fade <= 0.005 { return }

        let size = CGSize(width: gold.width, height: gold.height)
        let fit = min(1, (rect.height * 0.96) / max(1, size.height * 0.86 + size.width * 0.056))
        let dest = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
        let gentleBreath = 1.0 + 0.032 * CGFloat(min(1.0, elapsed / 6.0))

        ctx.saveGState()
        defer { ctx.restoreGState() }
        shapeRasterLock.withLock { ctx.clip(to: rect.insetBy(dx: -8 * scale, dy: -4 * scale)) }

        // 1. Expansive Rose-Crimson & Champagne-Gold Stage Aura Bloom (grand & atmospheric!)
        let bloomBoost: CGFloat = 1.0 + (burst ? 0.95 : 0.55) * impact
        drawRadialGlow(
            ctx: ctx,
            center: CGPoint(x: rect.midX, y: rect.midY),
            radius: min(rect.width * 0.48, size.width * fit * 0.76) * (0.94 + 0.16 * easeOut),
            color: burst ? AMColors.roseGlow : AMColors.crimsonLit,
            maxAlpha: fade * (burst ? 0.36 : 0.22) * bloomBoost
        )
        drawRadialGlow(
            ctx: ctx,
            center: CGPoint(x: rect.midX, y: rect.midY),
            radius: min(rect.width * 0.30, size.width * fit * 0.48),
            color: AMColors.auroraWarm,
            maxAlpha: fade * (burst ? 0.24 : 0.13) * bloomBoost
        )

        // 2. Heroic Expanding Horizon Light-Ribbon on Lyric Entry (震撼洒脱的光轨展开!)
        if elapsed < 0.72 {
            let rp = CGFloat(elapsed / 0.72)
            let rEase = 1.0 - pow(1.0 - rp, 3.0)
            let ribbonW = min(rect.width * 0.92, size.width * fit * (0.45 + 0.85 * rEase))
            let ribbonH = max(1.0, (burst ? 3.2 : 2.0) * scale * (1.0 - rp * 0.6))
            let ribbonA = fade * (1.0 - rp) * (burst ? 0.85 : 0.55)
            let rRect = CGRect(x: rect.midX - ribbonW / 2, y: rect.midY - ribbonH / 2, width: ribbonW, height: ribbonH)
            drawLinearGradient(
                ctx: ctx,
                rect: rRect,
                colors: [
                    AMColors.withAlpha(AMColors.roseGlow, 0.0),
                    AMColors.withAlpha(AMColors.roseGlow, ribbonA * 0.85),
                    AMColors.withAlpha(AMColors.auroraWarm, ribbonA),
                    AMColors.withAlpha(AMColors.goldBright, ribbonA * 0.85),
                    AMColors.withAlpha(AMColors.goldBright, 0.0)
                ],
                start: CGPoint(x: rRect.minX, y: rect.midY),
                end: CGPoint(x: rRect.maxX, y: rect.midY)
            )
        }

        // 3. Poised Flanking 4-Point Diamond Starlight Glints gliding outward with the lyric
        let halfSpan = min(rect.width * 0.46, size.width * fit * (0.42 + 0.10 * easeOut) + 24 * scale)
        for side in [-1.0, 1.0] as [CGFloat] {
            let sx = rect.midX + side * halfSpan
            let sy = rect.midY - side * 5 * scale
            let sr = (burst ? 12.0 : 8.5) * scale * (0.82 + 0.24 * CGFloat(sin(elapsed * 3.6 + Double(side))))
            let star = CGMutablePath()
            star.move(to: CGPoint(x: sx, y: sy + sr))
            star.addQuadCurve(to: CGPoint(x: sx + sr, y: sy), control: CGPoint(x: sx + sr * 0.16, y: sy + sr * 0.16))
            star.addQuadCurve(to: CGPoint(x: sx, y: sy - sr), control: CGPoint(x: sx + sr * 0.16, y: sy - sr * 0.16))
            star.addQuadCurve(to: CGPoint(x: sx - sr, y: sy), control: CGPoint(x: sx - sr * 0.16, y: sy - sr * 0.16))
            star.addQuadCurve(to: CGPoint(x: sx, y: sy + sr), control: CGPoint(x: sx - sr * 0.16, y: sy + sr * 0.16))
            ctx.addPath(star)
            ctx.setFillColor(AMColors.withAlpha(burst ? AMColors.auroraWarm : AMColors.goldBright, fade * 0.78))
            shapeRasterLock.withLock { ctx.fillPath() }
        }

        // 4. Sweeping Heroic Typography Entry (smooth bold scale-down + effortless glide + clockwise -3.2deg tilt)
        let glideX = (burst ? -34.0 : -18.0) * scale * impact
        let liftY = (burst ? -6.0 : -10.0) * scale * impact
        let tiltDeg: CGFloat = -3.2 - (burst ? 2.4 : 1.0) * impact
        let enterScaleX = fit * gentleBreath * (1.0 + (burst ? 0.24 : 0.13) * impact)
        let enterScaleY = fit * gentleBreath * (1.0 + (burst ? 0.12 : 0.06) * impact)

        ctx.translateBy(x: rect.midX + glideX, y: rect.midY + liftY)
        ctx.rotate(by: tiltDeg * .pi / 180)
        ctx.scaleBy(x: enterScaleX, y: enterScaleY)
        if burst && impact > 0.005 {
            ctx.concatenate(CGAffineTransform(a: 1, b: 0, c: -0.14 * impact, d: 1, tx: 0, ty: 0))
        }

        // 5. Silky Motion-Streak Echo sweeping cleanly behind the text on arrival
        if let aura, elapsed < 0.62 {
            let sp = CGFloat(elapsed / 0.62)
            let sInv = 1.0 - sp
            ctx.saveGState()
            ctx.setAlpha(fade * (burst ? 0.50 : 0.32) * sInv * sInv)
            ctx.translateBy(x: -42 * scale * sInv * sInv, y: 0)
            ctx.scaleBy(x: 1.0 + 0.32 * sInv * sInv, y: 1.0)
            ctx.draw(aura, in: dest)
            ctx.restoreGState()
        }

        // 6. Smooth Coalescing Chromatic Afterimage (glides smoothly from wide split -> 0, ZERO wobble!)
        if let red, elapsed < (burst ? 0.62 : 0.40) {
            let dur = burst ? 0.62 : 0.40
            let p = CGFloat(elapsed / dur)
            let smoothSpread = pow(1.0 - p, 2.6)
            let dx = (burst ? 18.0 : 8.5) * scale * smoothSpread
            let dy = (burst ? 4.0 : 2.0) * scale * smoothSpread
            ctx.setAlpha(fade * (burst ? 0.52 : 0.30) * smoothSpread)
            ctx.draw(red, in: dest.offsetBy(dx: -dx, dy: dy))
            if let blue {
                ctx.setAlpha(fade * 0.46 * smoothSpread)
                ctx.draw(blue, in: dest.offsetBy(dx: dx, dy: -dy))
            }
        }

        // 7. Luminous Rose-Gold Bloom Aura + Razor-Sharp Champagne-Gold Core Text
        if let aura {
            ctx.setAlpha(fade * (burst ? 0.42 : 0.26))
            ctx.draw(aura, in: dest)
        }
        ctx.setAlpha(fade * (burst ? 0.76 : 0.54))
        ctx.draw(gold, in: dest)
    }
}

struct StageLyric {
    let projection: StageProjection
    let cue: LyricCue
    let width: CGFloat
    let pad: CGFloat
    let mutedPlate: CGImage?
    let goldPlate: CGImage?

    init(_ cue: LyricCue, width canvasWidth: CGFloat, scale: CGFloat) {
        self.cue = cue
        projection = StageProjection(cue: cue, width: canvasWidth, scale: scale)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): makeFont("HiraMinProN-W6", size: 33 * scale),
            NSAttributedString.Key(kCTKernAttributeName as String): 1.4 * scale,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: cue.text, attributes: attrs))
        let w = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        self.width = w
        let p = ceil(16 * scale)
        self.pad = p
        let imgW = max(2, Int(ceil(w + p * 2)))
        let imgH = max(2, Int(ceil(58 * scale + p * 2)))
        func bake(_ fill: CGColor, shadow: CGColor, blur: CGFloat) -> CGImage? {
            guard let ctx = CGContext(data: nil, width: imgW, height: imgH, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: bgraBitmapInfo) else { return nil }
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: p, y: p + 12 * scale)
            ctx.setFillColor(fill)
            ctx.setShadow(offset: .zero, blur: blur, color: shadow)
            CTLineDraw(line, ctx)
            return ctx.makeImage()
        }
        mutedPlate = bake(AMColors.muted, shadow: AMColors.crimson, blur: 7 * scale)
        goldPlate = bake(AMColors.goldBright, shadow: cue.burst == true ? AMColors.roseGlow : AMColors.gold, blur: 6 * scale)
    }

    func drawBackdrop(in ctx: CGContext, rect: CGRect, time: Double) {
        projection.draw(in: ctx, rect: rect, elapsed: time - cue.start, remaining: cue.end - time)
    }

    func draw(in ctx: CGContext, rect: CGRect, time: Double, opacity: CGFloat = 1.0) {
        guard rect.height > 1, opacity > 0.005, let mutedPlate, let goldPlate else { return }
        let scale = rect.height / 58.0
        let elapsed = time - cue.start
        let remaining = cue.end - time
        if elapsed < 0 || remaining <= 0 { return }
        let enter = CGFloat(min(1, elapsed / 0.36))
        let progress = max(0, min(1, CGFloat(elapsed / max(0.001, cue.end - cue.start))))
        let fit = min(1, rect.width * 0.90 / max(1, width))
        let baseAlpha = max(0, min(enter, CGFloat(min(1, remaining / 0.22)))) * opacity
        if baseAlpha <= 0.005 { return }

        ctx.saveGState()
        defer { ctx.restoreGState() }
        shapeRasterLock.withLock { ctx.clip(to: rect) }

        drawRadialGlow(
            ctx: ctx,
            center: CGPoint(x: rect.midX, y: rect.midY),
            radius: min(rect.width * 0.44, max(160 * scale, width * fit * 0.62)),
            color: cue.burst == true ? AMColors.roseGlow : AMColors.crimsonLit,
            maxAlpha: baseAlpha * (cue.burst == true ? 0.30 : 0.18)
        )

        ctx.setAlpha(baseAlpha)
        ctx.translateBy(x: rect.midX, y: rect.midY - (9 + 8 * pow(1 - enter, 2)) * scale)
        ctx.scaleBy(x: fit, y: fit)

        let pw = CGFloat(mutedPlate.width)
        let ph = CGFloat(mutedPlate.height)
        let plateRect = CGRect(x: -width / 2 - pad, y: -(pad + 12 * scale), width: pw, height: ph)
        ctx.interpolationQuality = .medium
        ctx.draw(mutedPlate, in: plateRect)

        ctx.saveGState()
        shapeRasterLock.withLock { ctx.clip(to: CGRect(x: -width / 2 - pad, y: -(pad + 12 * scale), width: width * progress + pad, height: ph)) }
        ctx.draw(goldPlate, in: plateRect)
        ctx.restoreGState()

        let slash = min(width * 0.72, 320 * scale) * (1 - pow(1 - enter, 3))
        let rule = CGRect(x: -slash / 2, y: -9 * scale, width: slash, height: 2.0 * scale)
        if slash > 0 {
            drawLinearGradient(ctx: ctx, rect: rule, colors: [AMColors.withAlpha(AMColors.roseGlow, 0), AMColors.roseGlow, AMColors.auroraWarm, AMColors.withAlpha(AMColors.goldBright, 0)], start: CGPoint(x: rule.minX, y: 0), end: CGPoint(x: rule.maxX, y: 0))
        }
    }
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
    shapeRasterLock.withLock { ctx.fillPath(using: .evenOdd) }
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
            shapeRasterLock.withLock { ctx.fillPath() }
            ctx.addPath(rr)
            ctx.setStrokeColor(AMColors.withAlpha(AMColors.goldBright, 0.65))
            ctx.setLineWidth(1.15 * scale)
            shapeRasterLock.withLock { ctx.strokePath() }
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
        shapeRasterLock.withLock { ctx.clip(to: rect) }
        ctx.drawLinearGradient(grad, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }
}

// Pre-baked 128x128 radial glow sprite bank (replaces ~50 CPU software radial gradients per frame with O(1) blits!)
func colorKeyRGB(_ c: CGColor) -> Int {
    guard let comps = c.components, comps.count >= 3 else { return 0 }
    return (Int(round(comps[0] * 255)) << 16) | (Int(round(comps[1] * 255)) << 8) | Int(round(comps[2] * 255))
}

let prebakedGlowSprites: [Int: CGImage] = {
    let palette = [
        AMColors.crimson, AMColors.crimsonLit, AMColors.roseGlow,
        AMColors.velvet, AMColors.violet, AMColors.auroraWarm,
        AMColors.goldBright, AMColors.gold
    ]
    var map: [Int: CGImage] = [:]
    let sz = 128
    let center = CGPoint(x: Double(sz) * 0.5, y: Double(sz) * 0.5)
    let rad = CGFloat(sz) * 0.5
    for col in palette {
        let key = colorKeyRGB(col)
        if map[key] != nil { continue }
        guard let ctx = CGContext(data: nil, width: sz, height: sz, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: bgraBitmapInfo) else { continue }
        let c1 = AMColors.withAlpha(col, 1.0)
        let c2 = AMColors.withAlpha(col, 0.0)
        if let grad = CGGradient(colorsSpace: cs, colors: [c1, c2] as CFArray, locations: [0.0, 1.0]) {
            ctx.drawRadialGradient(grad, startCenter: center, startRadius: 0, endCenter: center, endRadius: rad, options: [])
            if let img = ctx.makeImage() { map[key] = img }
        }
    }
    return map
}()

func drawRadialGlow(ctx: CGContext, center: CGPoint, radius: CGFloat, color: CGColor, maxAlpha: CGFloat) {
    if radius <= 0 || maxAlpha <= 0.001 { return }
    if let sprite = prebakedGlowSprites[colorKeyRGB(color)] {
        ctx.saveGState()
        ctx.setAlpha(maxAlpha)
        ctx.interpolationQuality = .low
        ctx.draw(sprite, in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        ctx.restoreGState()
        return
    }
    let c1 = AMColors.withAlpha(color, maxAlpha)
    let c2 = AMColors.withAlpha(color, 0.0)
    if let grad = CGGradient(colorsSpace: cs, colors: [c1, c2] as CFArray, locations: [0.0, 1.0]) {
        ctx.saveGState()
        ctx.drawRadialGradient(grad, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
        ctx.restoreGState()
    }
}

// Fast Lanczos one-time image downscaler (used once per slide on background prefetch thread!)
func prescaleCGImage(_ img: CGImage, targetW: Int, targetH: Int) -> CGImage {
    let tw = max(8, targetW)
    let th = max(8, targetH)
    if img.width <= Int(Double(tw) * 1.15) && img.height <= Int(Double(th) * 1.15) {
        return img
    }
    guard let ctx = CGContext(data: nil, width: tw, height: th, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: bgraBitmapInfo) else {
        return img
    }
    ctx.interpolationQuality = .high
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: CGFloat(tw), height: CGFloat(th)))
    return ctx.makeImage() ?? img
}

// MARK: - Ave Mujica Luxury Visual Motifs (Celestial Rose-Window Filigree, Crescent Moon, Downlights, Rose Petals, HD Emblems)

// Pre-baked 512x512 Celestial Rose-Window Filigree sprites (replaces 25+ dashed/bezier strokes per frame with 1 rotated blit!)
let prebakedRoseWindowSprites: [Int: CGImage] = {
    let palette = [AMColors.gold, AMColors.crimsonLit, AMColors.goldBright]
    var map: [Int: CGImage] = [:]
    let sz = 512
    let radius: CGFloat = 236.0
    let scale: CGFloat = 1.15
    for col in palette {
        let key = colorKeyRGB(col)
        if map[key] != nil { continue }
        guard let ctx = CGContext(data: nil, width: sz, height: sz, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: bgraBitmapInfo) else { continue }
        ctx.translateBy(x: CGFloat(sz) * 0.5, y: CGFloat(sz) * 0.5)
        let outerR = radius
        let midR = radius * 0.86
        let roseR = radius * 0.72
        let innerR = radius * 0.42

        ctx.setStrokeColor(col)
        ctx.setLineWidth(1.05 * scale)
        ctx.setLineDash(phase: 0, lengths: [16 * scale, 10 * scale, 4 * scale, 10 * scale])
        shapeRasterLock.withLock { ctx.strokeEllipse(in: CGRect(x: -outerR, y: -outerR, width: outerR * 2, height: outerR * 2)) }

        ctx.setLineDash(phase: 0, lengths: [])
        ctx.setLineWidth(1.25 * scale)
        shapeRasterLock.withLock { ctx.strokeEllipse(in: CGRect(x: -midR, y: -midR, width: midR * 2, height: midR * 2)) }
        ctx.setLineWidth(0.85 * scale)
        shapeRasterLock.withLock { ctx.strokeEllipse(in: CGRect(x: -roseR, y: -roseR, width: roseR * 2, height: roseR * 2)) }
        shapeRasterLock.withLock { ctx.strokeEllipse(in: CGRect(x: -innerR, y: -innerR, width: innerR * 2, height: innerR * 2)) }

        let petals = 8
        let step = (2.0 * CGFloat.pi) / CGFloat(petals)
        ctx.setLineWidth(1.05 * scale)
        for i in 0..<petals {
            let a0 = CGFloat(i) * step
            let aMid = a0 + step * 0.5
            let tip = CGPoint(x: midR * cos(a0), y: midR * sin(a0))
            let base = CGPoint(x: innerR * cos(a0), y: innerR * sin(a0))
            let leftCtrl = CGPoint(x: roseR * 1.04 * cos(a0 - step * 0.24), y: roseR * 1.04 * sin(a0 - step * 0.24))
            let rightCtrl = CGPoint(x: roseR * 1.04 * cos(a0 + step * 0.24), y: roseR * 1.04 * sin(a0 + step * 0.24))
            let petal = CGMutablePath()
            petal.move(to: base)
            petal.addQuadCurve(to: tip, control: leftCtrl)
            petal.addQuadCurve(to: base, control: rightCtrl)
            ctx.addPath(petal)
            shapeRasterLock.withLock { ctx.strokePath() }
            ctx.beginPath()
            ctx.move(to: CGPoint(x: roseR * cos(aMid), y: roseR * sin(aMid)))
            ctx.addLine(to: CGPoint(x: outerR * 0.96 * cos(aMid), y: outerR * 0.96 * sin(aMid)))
            shapeRasterLock.withLock { ctx.strokePath() }
        }

        ctx.setFillColor(col)
        for s in 0..<4 {
            let ang = CGFloat(s) * (CGFloat.pi * 0.5)
            let sx = outerR * cos(ang)
            let sy = outerR * sin(ang)
            let sr: CGFloat = 9.0
            let star = CGMutablePath()
            star.move(to: CGPoint(x: sx, y: sy + sr))
            star.addQuadCurve(to: CGPoint(x: sx + sr, y: sy), control: CGPoint(x: sx + sr * 0.16, y: sy + sr * 0.16))
            star.addQuadCurve(to: CGPoint(x: sx, y: sy - sr), control: CGPoint(x: sx + sr * 0.16, y: sy - sr * 0.16))
            star.addQuadCurve(to: CGPoint(x: sx - sr, y: sy), control: CGPoint(x: sx - sr * 0.16, y: sy - sr * 0.16))
            star.addQuadCurve(to: CGPoint(x: sx, y: sy + sr), control: CGPoint(x: sx - sr * 0.16, y: sy + sr * 0.16))
            ctx.addPath(star)
            shapeRasterLock.withLock { ctx.fillPath() }
        }

        ctx.setLineWidth(0.85 * scale)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: 0, y: innerR))
        ctx.addLine(to: CGPoint(x: innerR, y: 0))
        ctx.addLine(to: CGPoint(x: 0, y: -innerR))
        ctx.addLine(to: CGPoint(x: -innerR, y: 0))
        ctx.closePath()
        shapeRasterLock.withLock { ctx.strokePath() }

        if let img = ctx.makeImage() { map[key] = img }
    }
    return map
}()

// Pre-bake stamp with crimson drop shadow ONCE at startup (eliminates 5 CPU Gaussian blurs per frame!)
func bakeShadowedStamp(_ img: CGImage) -> CGImage {
    let pad = 28
    let w = img.width + pad * 2
    let h = img.height + pad * 2
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: bgraBitmapInfo) else {
        return img
    }
    ctx.setShadow(offset: CGSize(width: 0, height: -5), blur: 15, color: AMColors.withAlpha(AMColors.crimsonLit, 0.48))
    ctx.interpolationQuality = .high
    ctx.draw(img, in: CGRect(x: pad, y: pad, width: img.width, height: img.height))
    return ctx.makeImage() ?? img
}

// 1. Haute-Horlogerie Celestial Rose-Window & Astrolabe Filigree Halo (fast pre-baked sprite rotation!)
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
    if let sprite = prebakedRoseWindowSprites[colorKeyRGB(color)] {
        let drawR = radius * (256.0 / 236.0)
        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: rotation)
        ctx.interpolationQuality = .medium
        ctx.draw(sprite, in: CGRect(x: -drawR, y: -drawR, width: drawR * 2, height: drawR * 2))
        ctx.restoreGState()
        return
    }
    ctx.saveGState()
    ctx.setAlpha(alpha)
    ctx.translateBy(x: center.x, y: center.y)
    ctx.rotate(by: rotation)

    let outerR = radius
    let midR = radius * 0.86
    let roseR = radius * 0.72
    let innerR = radius * 0.42

    // Delicate hairline concentric celestial rings (outer broken orbital arc + fine inner circles)
    ctx.setStrokeColor(color)
    ctx.setLineWidth(0.95 * scale)
    ctx.setLineDash(phase: 0, lengths: [16 * scale, 10 * scale, 4 * scale, 10 * scale])
    shapeRasterLock.withLock { ctx.strokeEllipse(in: CGRect(x: -outerR, y: -outerR, width: outerR * 2, height: outerR * 2)) }

    ctx.setLineDash(phase: 0, lengths: [])
    ctx.setLineWidth(1.15 * scale)
    shapeRasterLock.withLock { ctx.strokeEllipse(in: CGRect(x: -midR, y: -midR, width: midR * 2, height: midR * 2)) }
    ctx.setLineWidth(0.75 * scale)
    shapeRasterLock.withLock { ctx.strokeEllipse(in: CGRect(x: -roseR, y: -roseR, width: roseR * 2, height: roseR * 2)) }
    shapeRasterLock.withLock { ctx.strokeEllipse(in: CGRect(x: -innerR, y: -innerR, width: innerR * 2, height: innerR * 2)) }

    // Cathedral stained-glass 8-petal gothic lancet rose-window filigree
    let petals = 8
    let step = (2.0 * CGFloat.pi) / CGFloat(petals)
    ctx.setLineWidth(0.95 * scale)
    for i in 0..<petals {
        let a0 = CGFloat(i) * step
        let aMid = a0 + step * 0.5
        let tip = CGPoint(x: midR * cos(a0), y: midR * sin(a0))
        let base = CGPoint(x: innerR * cos(a0), y: innerR * sin(a0))
        let leftCtrl = CGPoint(x: roseR * 1.04 * cos(a0 - step * 0.24), y: roseR * 1.04 * sin(a0 - step * 0.24))
        let rightCtrl = CGPoint(x: roseR * 1.04 * cos(a0 + step * 0.24), y: roseR * 1.04 * sin(a0 + step * 0.24))

        let petal = CGMutablePath()
        petal.move(to: base)
        petal.addQuadCurve(to: tip, control: leftCtrl)
        petal.addQuadCurve(to: base, control: rightCtrl)
        ctx.addPath(petal)
        shapeRasterLock.withLock { ctx.strokePath() }

        // Fine secondary radial ray to outer ring
        ctx.beginPath()
        ctx.move(to: CGPoint(x: roseR * cos(aMid), y: roseR * sin(aMid)))
        ctx.addLine(to: CGPoint(x: outerR * 0.96 * cos(aMid), y: outerR * 0.96 * sin(aMid)))
        shapeRasterLock.withLock { ctx.strokePath() }
    }

    // 4 orbiting delicate 4-point diamond stars along outer celestial ring
    ctx.setFillColor(color)
    for s in 0..<4 {
        let ang = CGFloat(s) * (CGFloat.pi * 0.5)
        let sx = outerR * cos(ang)
        let sy = outerR * sin(ang)
        let sr = max(3.5, min(9.5, radius * 0.045))
        let star = CGMutablePath()
        star.move(to: CGPoint(x: sx, y: sy + sr))
        star.addQuadCurve(to: CGPoint(x: sx + sr, y: sy), control: CGPoint(x: sx + sr * 0.16, y: sy + sr * 0.16))
        star.addQuadCurve(to: CGPoint(x: sx, y: sy - sr), control: CGPoint(x: sx + sr * 0.16, y: sy - sr * 0.16))
        star.addQuadCurve(to: CGPoint(x: sx - sr, y: sy), control: CGPoint(x: sx - sr * 0.16, y: sy - sr * 0.16))
        star.addQuadCurve(to: CGPoint(x: sx, y: sy + sr), control: CGPoint(x: sx - sr * 0.16, y: sy + sr * 0.16))
        ctx.addPath(star)
        shapeRasterLock.withLock { ctx.fillPath() }
    }

    // Subtle inscribed gothic 4-point diamond inside inner ring
    ctx.setLineWidth(0.75 * scale)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: 0, y: innerR))
    ctx.addLine(to: CGPoint(x: innerR, y: 0))
    ctx.addLine(to: CGPoint(x: 0, y: -innerR))
    ctx.addLine(to: CGPoint(x: -innerR, y: 0))
    ctx.closePath()
    shapeRasterLock.withLock { ctx.strokePath() }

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
    shapeRasterLock.withLock { ctx.fillPath() }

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
    shapeRasterLock.withLock { ctx.fillPath() }

    ctx.restoreGState()
}

// 3. Official HD Ave Mujica / Prima Aurora Emblem Texture Renderer (replaces ugly hand-drawn mask!)
func drawEmblemImage(
    ctx: CGContext,
    image: CGImage?,
    center: CGPoint,
    maxWidth: CGFloat,
    maxHeight: CGFloat,
    alpha: CGFloat,
    scale: CGFloat,
    glow: Bool = true
) {
    guard let img = image, alpha > 0.005 else { return }
    let iw = CGFloat(img.width)
    let ih = CGFloat(img.height)
    let s = min(maxWidth / max(1, iw), maxHeight / max(1, ih))
    let dw = iw * s
    let dh = ih * s
    let dest = CGRect(x: center.x - dw / 2, y: center.y - dh / 2, width: dw, height: dh)

    if glow {
        drawRadialGlow(ctx: ctx, center: center, radius: max(dw, dh) * 0.78, color: AMColors.roseGlow, maxAlpha: 0.34 * alpha)
        drawRadialGlow(ctx: ctx, center: center, radius: max(dw, dh) * 0.50, color: AMColors.auroraWarm, maxAlpha: 0.38 * alpha)
    }

    ctx.saveGState()
    ctx.setAlpha(alpha)
    ctx.interpolationQuality = .high
    if glow {
        ctx.setShadow(offset: CGSize(width: 0, height: -2 * scale), blur: 14 * scale, color: AMColors.withAlpha(AMColors.crimsonLit, 0.55))
    }
    ctx.draw(img, in: dest)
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
        shapeRasterLock.withLock { ctx.clip() }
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

// 5. Rich Ave Mujica Celestial Nebula Clouds, Twinkling Diamond Starfield & Layered Crimson-Gold Rose Petals
func drawRosePetalsAndStardust(ctx: CGContext, w: CGFloat, h: CGFloat, timeSec: Double, energy: CGFloat, alpha: CGFloat) {
    if alpha <= 0.01 { return }
    let sc = min(w, h) / 1080.0
    ctx.saveGState()

    // Layer 1: Soft Drifting Celestial Nebula Wisps & Bokeh Orbs along stage atmosphere (never muddies photos!)
    let nebulaSpecs: [(CGFloat, CGFloat, CGFloat, CGColor, Double)] = [
        (0.10, 0.86, 210, AMColors.roseGlow,   0.25),
        (0.88, 0.16, 230, AMColors.violet,     1.10),
        (0.08, 0.22, 185, AMColors.crimsonLit, 2.35),
        (0.92, 0.82, 195, AMColors.auroraWarm, 3.40),
        (0.50, 0.92, 220, AMColors.crimson,    4.15),
        (0.46, 0.08, 175, AMColors.violet,     5.05),
        (0.76, 0.56, 160, AMColors.roseGlow,   6.20),
    ]
    for (bx, by, baseR, col, phase) in nebulaSpecs {
        let nx = (bx + CGFloat(sin(timeSec * 0.22 + phase)) * 0.045) * w
        let ny = (by + CGFloat(cos(timeSec * 0.18 + phase * 1.3)) * 0.035) * h
        let pulse = 0.85 + 0.22 * CGFloat(sin(timeSec * 0.75 + phase))
        let nebulaAlpha = (0.075 + 0.045 * energy) * pulse * alpha
        drawRadialGlow(ctx: ctx, center: CGPoint(x: nx, y: ny), radius: baseR * sc * pulse, color: col, maxAlpha: nebulaAlpha)
    }

    // Layer 2: Luminous Rising Stardust & Bokeh Sparks (58 motes with soft glowing halos on key sparks)
    for i in 0..<58 {
        let seed = Double(i) * 1.6180339887
        let bx = CGFloat((sin(seed * 12.9898) * 43758.5453).truncatingRemainder(dividingBy: 1.0))
        let xFrac = bx < 0 ? bx + 1 : bx
        let speed = 0.016 + Double(i % 6) * 0.0065
        let yRaw = (seed * 0.37 + timeSec * speed).truncatingRemainder(dividingBy: 1.0)
        let x = xFrac * w + CGFloat(sin(timeSec * 0.85 + seed) * 20.0) * sc
        let y = CGFloat(yRaw) * h
        let rad = CGFloat(1.35 + Double(i % 4) * 0.78) * sc
        let twinkle = CGFloat(0.32 + 0.52 * (0.5 + 0.5 * sin(timeSec * 3.1 + seed * 5.0)))
        let col: CGColor
        if i % 5 == 0 { col = AMColors.roseGlow }
        else if i % 3 == 0 { col = AMColors.auroraWarm }
        else { col = AMColors.goldBright }

        // Soft glowing bokeh halo on every 3rd stardust spark
        if i % 3 == 0 {
            drawRadialGlow(ctx: ctx, center: CGPoint(x: x, y: y), radius: rad * 5.2, color: col, maxAlpha: twinkle * 0.34 * alpha)
        }
        ctx.setFillColor(AMColors.withAlpha(col, twinkle * alpha))
        shapeRasterLock.withLock { ctx.fillEllipse(in: CGRect(x: x - rad, y: y - rad, width: rad * 2, height: rad * 2)) }
    }

    // Layer 3: 18 Crisp Twinkling 4-Point Celestial Diamond Starlight Glints (inset away from borders so stars never blink on gold frames!)
    let starPadX = 76.0 * sc
    let starPadY = 108.0 * sc
    let starSpanW = max(10, w - starPadX * 2)
    let starSpanH = max(10, h - starPadY * 2)
    for i in 0..<18 {
        let seed = Double(i) * 3.14159265
        let rx = CGFloat((sin(seed * 41.31) * 19283.17).truncatingRemainder(dividingBy: 1.0))
        let ry = CGFloat((cos(seed * 27.97) * 31947.23).truncatingRemainder(dividingBy: 1.0))
        let sx = starPadX + (rx < 0 ? rx + 1 : rx) * starSpanW
        let sy = starPadY + (ry < 0 ? ry + 1 : ry) * starSpanH
        let blink = CGFloat(0.5 + 0.5 * sin(timeSec * (2.4 + Double(i % 4) * 0.7) + seed * 4.0))
        let sparkle = pow(blink, 2.2)
        if sparkle < 0.14 { continue }
        let sr = (4.8 + CGFloat(i % 3) * 2.4) * sc * (0.65 + 0.45 * sparkle)
        let starCol = (i % 3 == 0) ? AMColors.auroraWarm : ((i % 3 == 1) ? AMColors.goldBright : AMColors.roseGlow)

        drawRadialGlow(ctx: ctx, center: CGPoint(x: sx, y: sy), radius: sr * 2.6, color: starCol, maxAlpha: sparkle * 0.28 * alpha)
        let star = CGMutablePath()
        star.move(to: CGPoint(x: sx, y: sy + sr))
        star.addQuadCurve(to: CGPoint(x: sx + sr, y: sy), control: CGPoint(x: sx + sr * 0.16, y: sy + sr * 0.16))
        star.addQuadCurve(to: CGPoint(x: sx, y: sy - sr), control: CGPoint(x: sx + sr * 0.16, y: sy - sr * 0.16))
        star.addQuadCurve(to: CGPoint(x: sx - sr, y: sy), control: CGPoint(x: sx - sr * 0.16, y: sy - sr * 0.16))
        star.addQuadCurve(to: CGPoint(x: sx, y: sy + sr), control: CGPoint(x: sx - sr * 0.16, y: sy + sr * 0.16))
        ctx.addPath(star)
        ctx.setFillColor(AMColors.withAlpha(starCol, (0.45 + 0.50 * sparkle) * alpha))
        shapeRasterLock.withLock { ctx.fillPath() }
    }

    // Layer 4: 28 Layered Sculpted Crimson & Gold-Rimmed Rose Petals fluttering smoothly (constant continuous speed so petals NEVER jump on slide cuts!)
    let speedBoost = 1.18
    for i in 0..<28 {
        let seed = Double(i) * 2.3999632
        let rx = (sin(seed * 78.233) * 43758.5453).truncatingRemainder(dividingBy: 1.0)
        var startX = CGFloat(rx < 0 ? rx + 1 : rx)
        let isForeground = (i >= 22)
        // Bias foreground larger petals gently toward outer perimeter so they frame photos without obscuring faces!
        if isForeground {
            startX = (i % 2 == 0) ? (startX * 0.22) : (0.78 + startX * 0.22)
        }
        let fallSpeed = (isForeground ? 0.044 : (0.026 + Double(i % 4) * 0.010)) * speedBoost
        let prog = (seed * 0.41 + timeSec * fallSpeed).truncatingRemainder(dividingBy: 1.0)
        let y = (1.0 - CGFloat(prog)) * (h + 60 * sc) - 30 * sc
        let sway = CGFloat(sin(timeSec * (1.2 + Double(i % 3) * 0.35) + seed * 3.0)) * (isForeground ? 48.0 : 36.0) * sc
        let x = (startX * w + sway - CGFloat(prog) * w * 0.11 + w).truncatingRemainder(dividingBy: w)
        let rot = CGFloat(timeSec * (0.95 + Double(i % 4) * 0.38) + seed)
        let flutter = CGFloat(0.42 + 0.58 * abs(cos(timeSec * 2.1 + seed)))
        let pw = (isForeground ? CGFloat(11.5 + Double(i % 3) * 2.6) : CGFloat(6.8 + Double(i % 4) * 2.1)) * sc
        let ph = pw * 0.66 * flutter

        ctx.saveGState()
        ctx.translateBy(x: x, y: y)
        ctx.rotate(by: rot)

        // Organic curved rose-petal silhouette with gentle heart-notch contour
        let petal = CGMutablePath()
        petal.move(to: CGPoint(x: -pw, y: 0))
        petal.addCurve(to: CGPoint(x: pw, y: ph * 0.15), control1: CGPoint(x: -pw * 0.35, y: ph * 1.45), control2: CGPoint(x: pw * 0.55, y: ph * 1.25))
        petal.addCurve(to: CGPoint(x: -pw, y: 0), control1: CGPoint(x: pw * 0.40, y: -ph * 1.05), control2: CGPoint(x: -pw * 0.45, y: -ph * 0.85))
        petal.closeSubpath()

        let col: CGColor
        if i % 4 == 0 { col = AMColors.roseGlow }
        else if i % 4 == 1 { col = AMColors.crimsonLit }
        else if i % 4 == 2 { col = AMColors.crimson }
        else { col = AMColors.goldBright }

        let pAlpha: CGFloat = (isForeground ? 0.56 : (i < 10 ? 0.40 : 0.62)) * alpha
        ctx.addPath(petal)
        ctx.setFillColor(AMColors.withAlpha(col, pAlpha))
        shapeRasterLock.withLock { ctx.fillPath() }

        // Delicate champagne-gold sheen rim on crimson/rose petals for premium visibility
        if i % 4 != 3 {
            ctx.addPath(petal)
            ctx.setStrokeColor(AMColors.withAlpha(AMColors.auroraWarm, pAlpha * 0.55))
            ctx.setLineWidth(0.75 * sc)
            shapeRasterLock.withLock { ctx.strokePath() }
        }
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
    shapeRasterLock.withLock { ctx.stroke(rect) }

    // Inner filigree border with chamfered diamonds
    let inset = 8.0 * scale
    let inner = rect.insetBy(dx: inset, dy: inset)
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.36))
    ctx.setLineWidth(0.95 * scale)
    shapeRasterLock.withLock { ctx.stroke(inner) }

    // Top classical Ave Mujica inscription centered inside the top double-border gap
    if showInscription {
        let insc = "✦   AVE MUJICA  ·  MASQUERADE CHRONICLE  ·  PRIMA AURORA   ✦"
        let inscFont = makeFont("TimesNewRomanPS-BoldMT", size: 11.5 * scale)
        let iw = measureSingleLineWidth(text: insc, font: inscFont) + 28 * scale
        let plateRect = CGRect(x: rect.midX - iw / 2, y: rect.maxY - 10 * scale, width: iw, height: 18 * scale)
        ctx.setFillColor(AMColors.voidBg)
        shapeRasterLock.withLock { ctx.fill(plateRect) }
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
        shapeRasterLock.withLock { ctx.strokePath() }

        // Curling rose-vine scroll inside corner
        ctx.setStrokeColor(AMColors.withAlpha(AMColors.crimsonLit, 0.85))
        ctx.setLineWidth(1.4 * scale)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: 6 * scale, y: 28 * scale))
        ctx.addCurve(to: CGPoint(x: 28 * scale, y: 6 * scale), control1: CGPoint(x: 22 * scale, y: 26 * scale), control2: CGPoint(x: 26 * scale, y: 22 * scale))
        shapeRasterLock.withLock { ctx.strokePath() }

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
        shapeRasterLock.withLock { ctx.fillPath() }

        ctx.setFillColor(AMColors.goldBright)
        let pr = 2.6 * scale
        shapeRasterLock.withLock { ctx.fillEllipse(in: CGRect(x: d - pr, y: d - pr, width: pr * 2, height: pr * 2)) }

        ctx.restoreGState()
    }
    ctx.restoreGState()
}

// MARK: - Exact-Aspect Justified Row / Column / Masonry Layout Engine (Zero-Crop Arbitrary N & Mixed Ratios)

struct MasonryCell {
    let rect: CGRect
    let col: Int
}

// Optimal Linear Partition DP: splits `values` into `groups` contiguous non-empty slices with balanced sums.
func partitionLinearDP(values: [CGFloat], groups: Int) -> [[Int]] {
    let n = values.count
    if n == 0 { return [] }
    let k = max(1, min(groups, n))
    if k == 1 { return [Array(0..<n)] }
    if k == n { return (0..<n).map { [$0] } }

    var pref = [CGFloat](repeating: 0, count: n + 1)
    for i in 0..<n { pref[i + 1] = pref[i] + values[i] }
    let target = pref[n] / CGFloat(k)

    let inf = CGFloat.greatestFiniteMagnitude / 4.0
    var dp = [[CGFloat]](repeating: [CGFloat](repeating: inf, count: n + 1), count: k + 1)
    var split = [[Int]](repeating: [Int](repeating: 0, count: n + 1), count: k + 1)

    for i in 1...n {
        let s = pref[i]
        let diff = s - target
        dp[1][i] = diff * diff + 0.08 * s * s
    }

    if k >= 2 {
        for g in 2...k {
            for i in g...n {
                var best = inf
                var bestP = g - 1
                for p in (g - 1)..<i {
                    let s = pref[i] - pref[p]
                    let diff = s - target
                    let cost = dp[g - 1][p] + diff * diff + 0.08 * s * s
                    if cost < best {
                        best = cost
                        bestP = p
                    }
                }
                dp[g][i] = best
                split[g][i] = bestP
            }
        }
    }

    var result = [[Int]](repeating: [], count: k)
    var cur = n
    for g in stride(from: k, through: 1, by: -1) {
        let prev = (g == 1) ? 0 : split[g][cur]
        result[g - 1] = Array(prev..<cur)
        cur = prev
    }
    return result
}

func scoreLayoutCandidate(cells: [MasonryCell], stage: CGRect, appliedFlex: CGFloat) -> CGFloat {
    let n = cells.count
    if n == 0 { return -999 }
    let stageArea = max(1, stage.width * stage.height)
    var totalArea: CGFloat = 0
    var minArea = CGFloat.greatestFiniteMagnitude
    var maxArea: CGFloat = 0
    var minDim = CGFloat.greatestFiniteMagnitude

    for c in cells {
        let a = max(0, c.rect.width) * max(0, c.rect.height)
        totalArea += a
        if a < minArea { minArea = a }
        if a > maxArea { maxArea = a }
        let d = min(c.rect.width, c.rect.height)
        if d < minDim { minDim = d }
    }

    let coverage = min(1.0, totalArea / stageArea)
    let avgArea = totalArea / CGFloat(n)
    let minRatio = minArea / max(1, avgArea)
    let maxRatio = maxArea / max(1, avgArea)

    var penalty: CGFloat = appliedFlex * 0.72
    if minRatio < 0.34 { penalty += (0.34 - minRatio) * 0.65 }
    if maxRatio > 3.10 { penalty += (maxRatio - 3.10) * 0.12 }
    if minDim < 56.0 { penalty += (56.0 - minDim) * 0.008 }
    return coverage - penalty
}

// Family A: Justified Horizontal Rows (every cell preserves exact native aspect within <= 5.5% flex)
func buildJustifiedRowsCandidate(aspects: [CGFloat], stage: CGRect, rows: Int, gap: CGFloat) -> (cells: [MasonryCell], score: CGFloat)? {
    let n = aspects.count
    let R = max(1, min(rows, n))
    let rowGroups = partitionLinearDP(values: aspects, groups: R)

    let maxRowItems = rowGroups.map { $0.count }.max() ?? 1
    let maxHGap = gap * CGFloat(max(0, maxRowItems - 1))
    if maxHGap >= stage.width * 0.72 { return nil }

    let totalVGap = gap * CGFloat(max(0, R - 1))
    if totalVGap >= stage.height * 0.65 { return nil }

    let rowSums: [CGFloat] = rowGroups.map { grp in
        max(0.08, grp.reduce(0.0) { $0 + aspects[$1] })
    }
    let hNatAtFullW: [CGFloat] = (0..<R).map { r in
        let hGap = gap * CGFloat(max(0, rowGroups[r].count - 1))
        return max(12, (stage.width - hGap) / rowSums[r])
    }
    let sumHNat = hNatAtFullW.reduce(0, +)
    let HNat = sumHNat + totalVGap
    let maxFlex: CGFloat = (n == 1) ? 0.045 : 0.055

    let usedW: CGFloat
    let rowHeights: [CGFloat]
    let appliedFlex: CGFloat

    if HNat <= stage.height {
        let availH = max(20, stage.height - totalVGap)
        let neededStretch = availH / max(1, sumHNat)
        let stretch = min(1.0 + maxFlex, max(1.0, neededStretch))
        usedW = stage.width
        rowHeights = hNatAtFullW.map { $0 * stretch }
        appliedFlex = stretch - 1.0
    } else {
        let availH = max(20, stage.height - totalVGap)
        let neededShrink = availH / max(1, sumHNat)
        if neededShrink >= (1.0 - maxFlex) {
            usedW = stage.width
            rowHeights = hNatAtFullW.map { $0 * neededShrink }
            appliedFlex = 1.0 - neededShrink
        } else {
            let flexFactor: CGFloat = 1.0 - maxFlex * 0.85
            let targetRawSum = availH / flexFactor
            var k1: CGFloat = 0
            var k0: CGFloat = 0
            for r in 0..<R {
                let hGap = gap * CGFloat(max(0, rowGroups[r].count - 1))
                k1 += 1.0 / rowSums[r]
                k0 += hGap / rowSums[r]
            }
            let solvedW = (targetRawSum + k0) / max(0.0001, k1)
            if solvedW <= maxHGap + 36 { return nil }
            usedW = min(stage.width, solvedW)
            let rawAtW: [CGFloat] = (0..<R).map { r in
                let hGap = gap * CGFloat(max(0, rowGroups[r].count - 1))
                return max(12, (usedW - hGap) / rowSums[r])
            }
            let rawSum = max(1, rawAtW.reduce(0, +))
            rowHeights = rawAtW.map { ($0 / rawSum) * availH }
            appliedFlex = abs(1.0 - (availH / rawSum))
        }
    }

    let usedH = min(stage.height, rowHeights.reduce(0, +) + totalVGap)
    let baseLeft = stage.minX + (stage.width - usedW) * 0.5
    var curTop = stage.minY + (stage.height + usedH) * 0.5

    let twoRowStagger: CGFloat = (n == 2 && R == 2 && usedW < stage.width * 0.82)
        ? min(48.0, (stage.width - usedW) * 0.30)
        : 0.0

    var results = [MasonryCell](repeating: MasonryCell(rect: stage, col: 0), count: n)
    for r in 0..<R {
        let grp = rowGroups[r]
        let rh = rowHeights[r]
        let hGap = gap * CGFloat(max(0, grp.count - 1))
        let availRowW = max(20, usedW - hGap)
        let rSum = rowSums[r]
        let rowShiftX = (twoRowStagger > 0) ? (r == 0 ? -twoRowStagger : twoRowStagger) : 0.0
        var curX = baseLeft + rowShiftX
        for (j, idx) in grp.enumerated() {
            let cw = (j == grp.count - 1)
                ? max(12, baseLeft + rowShiftX + usedW - curX)
                : round((aspects[idx] / rSum) * availRowW)
            results[idx] = MasonryCell(rect: CGRect(x: curX, y: curTop - rh, width: cw, height: rh), col: j)
            curX += cw + gap
        }
        curTop -= (rh + gap)
    }

    let sc = scoreLayoutCandidate(cells: results, stage: stage, appliedFlex: appliedFlex)
    return (results, sc)
}

// Family B: Exact-Aspect Variable-Width Staggered Waterfall Columns (authentic masonry with ZERO aspect distortion!)
func buildJustifiedColumnsCandidate(aspects: [CGFloat], stage: CGRect, cols: Int, gap: CGFloat, balancedDeal: Bool) -> (cells: [MasonryCell], score: CGFloat)? {
    let n = aspects.count
    let C = max(1, min(cols, n))
    let invAspects = aspects.map { 1.0 / max(0.08, $0) }

    let colGroups: [[Int]]
    if !balancedDeal || C == 1 || C == n {
        colGroups = partitionLinearDP(values: invAspects, groups: C)
    } else {
        var buckets = [[Int]](repeating: [], count: C)
        var loads = [CGFloat](repeating: 0, count: C)
        for i in 0..<n {
            let targetCol: Int
            if i < C {
                targetCol = i
            } else {
                targetCol = loads.enumerated().min(by: { $0.element < $1.element })?.offset ?? (i % C)
            }
            buckets[targetCol].append(i)
            loads[targetCol] += invAspects[i]
        }
        if buckets.contains(where: { $0.isEmpty }) { return nil }
        colGroups = buckets
    }

    let maxColItems = colGroups.map { $0.count }.max() ?? 1
    let maxVGap = gap * CGFloat(max(0, maxColItems - 1))
    if maxVGap >= stage.height * 0.72 { return nil }

    let totalHGap = gap * CGFloat(max(0, C - 1))
    if totalHGap >= stage.width * 0.65 { return nil }

    let colInvSums: [CGFloat] = colGroups.map { grp in
        max(0.08, grp.reduce(0.0) { $0 + invAspects[$1] })
    }
    let wNatAtFullH: [CGFloat] = (0..<C).map { c in
        let vGap = gap * CGFloat(max(0, colGroups[c].count - 1))
        return max(12, (stage.height - vGap) / colInvSums[c])
    }
    let sumWNat = wNatAtFullH.reduce(0, +)
    let WNat = sumWNat + totalHGap
    let maxFlex: CGFloat = (n == 1) ? 0.045 : 0.055

    let usedH: CGFloat
    let colWidths: [CGFloat]
    let appliedFlex: CGFloat

    if WNat <= stage.width {
        let availW = max(20, stage.width - totalHGap)
        let neededStretch = availW / max(1, sumWNat)
        let stretch = min(1.0 + maxFlex, max(1.0, neededStretch))
        usedH = stage.height
        colWidths = wNatAtFullH.map { $0 * stretch }
        appliedFlex = stretch - 1.0
    } else {
        let availW = max(20, stage.width - totalHGap)
        let neededShrink = availW / max(1, sumWNat)
        if neededShrink >= (1.0 - maxFlex) {
            usedH = stage.height
            colWidths = wNatAtFullH.map { $0 * neededShrink }
            appliedFlex = 1.0 - neededShrink
        } else {
            let flexFactor: CGFloat = 1.0 - maxFlex * 0.85
            let targetRawSum = availW / flexFactor
            var k1: CGFloat = 0
            var k0: CGFloat = 0
            for c in 0..<C {
                let vGap = gap * CGFloat(max(0, colGroups[c].count - 1))
                k1 += 1.0 / colInvSums[c]
                k0 += vGap / colInvSums[c]
            }
            let solvedH = (targetRawSum + k0) / max(0.0001, k1)
            if solvedH <= maxVGap + 36 { return nil }
            usedH = min(stage.height, solvedH)
            let rawAtH: [CGFloat] = (0..<C).map { c in
                let vGap = gap * CGFloat(max(0, colGroups[c].count - 1))
                return max(12, (usedH - vGap) / colInvSums[c])
            }
            let rawSum = max(1, rawAtH.reduce(0, +))
            colWidths = rawAtH.map { ($0 / rawSum) * availW }
            appliedFlex = abs(1.0 - (availW / rawSum))
        }
    }

    let usedW = min(stage.width, colWidths.reduce(0, +) + totalHGap)
    var curX = stage.minX + (stage.width - usedW) * 0.5
    let topY = stage.minY + (stage.height + usedH) * 0.5

    var results = [MasonryCell](repeating: MasonryCell(rect: stage, col: 0), count: n)
    for c in 0..<C {
        let grp = colGroups[c]
        let cw = colWidths[c]
        let vGap = gap * CGFloat(max(0, grp.count - 1))
        let availColH = max(20, usedH - vGap)
        let cSum = colInvSums[c]
        var curTop = topY
        for (k, idx) in grp.enumerated() {
            let ch = (k == grp.count - 1)
                ? max(12, curTop - (topY - usedH))
                : round((invAspects[idx] / cSum) * availColH)
            results[idx] = MasonryCell(rect: CGRect(x: curX, y: curTop - ch, width: cw, height: ch), col: c)
            curTop -= (ch + gap)
        }
        curX += cw + gap
    }

    let sc = scoreLayoutCandidate(cells: results, stage: stage, appliedFlex: appliedFlex)
    return (results, sc)
}

func computeWaterfallOrBentoCells(images: [CGImage], stage: CGRect, gap: CGFloat) -> [MasonryCell] {
    let count = images.count
    if count <= 0 { return [] }
    let aspects = images.map { img -> CGFloat in
        let raw = CGFloat(img.width) / max(1, CGFloat(img.height))
        return min(2.65, max(0.38, raw))
    }

    let maxGroups = min(count, 8)
    var bestCells: [MasonryCell] = [MasonryCell(rect: stage, col: 0)]
    var bestScore: CGFloat = -9999

    for r in 1...maxGroups {
        if let cand = buildJustifiedRowsCandidate(aspects: aspects, stage: stage, rows: r, gap: gap),
           cand.score > bestScore {
            bestScore = cand.score
            bestCells = cand.cells
        }
    }
    for c in 1...maxGroups {
        if let cand = buildJustifiedColumnsCandidate(aspects: aspects, stage: stage, cols: c, gap: gap, balancedDeal: false),
           cand.score > bestScore {
            bestScore = cand.score
            bestCells = cand.cells
        }
        if count >= 4 && c >= 2 {
            if let cand = buildJustifiedColumnsCandidate(aspects: aspects, stage: stage, cols: c, gap: gap, balancedDeal: true),
               cand.score > bestScore {
                bestScore = cand.score
                bestCells = cand.cells
            }
        }
    }

    return bestCells
}

func drawPhotoCell(
    ctx: CGContext,
    img: CGImage,
    rect rawRect: CGRect,
    zoom: CGFloat,
    panX: CGFloat,
    panY: CGFloat,
    scale: CGFloat,
    fitMode: Bool = false,
    cornerRadius: CGFloat = 7
) {
    // Pixel-align cell frame so 1px gold borders NEVER crawl or shimmer across subpixels!
    let rect = rawRect.integral
    ctx.saveGState()
    let rr = CGPath(roundedRect: rect, cornerWidth: cornerRadius * scale, cornerHeight: cornerRadius * scale, transform: nil)
    ctx.addPath(rr)
    shapeRasterLock.withLock { ctx.clip() }

    let iw = CGFloat(img.width)
    let ih = CGFloat(img.height)

    if fitMode {
        ctx.setFillColor(AMColors.obsidian)
        shapeRasterLock.withLock { ctx.fill(rect) }
        let bgS = max(rect.width / iw, rect.height / ih) * 1.15
        ctx.saveGState()
        ctx.setAlpha(0.24)
        ctx.draw(img, in: CGRect(x: rect.midX - iw * bgS / 2, y: rect.midY - ih * bgS / 2, width: iw * bgS, height: ih * bgS))
        ctx.restoreGState()

        let pad = 5.0 * scale
        let availW = max(20, rect.width - pad * 2)
        let availH = max(20, rect.height - pad * 2)
        // Stationary pixel-locked foreground frame (zoom happens INSIDE fgRect so the 1px gold border never shimmers!)
        let fgS = min(availW / iw, availH / ih) * 0.992
        let dw = iw * fgS
        let dh = ih * fgS
        let fgRect = CGRect(x: rect.midX - dw / 2, y: rect.midY - dh / 2, width: dw, height: dh).integral

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -4 * scale), blur: 16 * scale, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.72))
        ctx.setFillColor(AMColors.voidBg)
        shapeRasterLock.withLock { ctx.fill(fgRect) }
        ctx.restoreGState()

        ctx.saveGState()
        shapeRasterLock.withLock { ctx.clip(to: fgRect) }
        let innerZoom = 1.0 + max(0.0, zoom - 1.0) * 0.45
        let izW = fgRect.width * innerZoom
        let izH = fgRect.height * innerZoom
        ctx.interpolationQuality = .medium
        ctx.draw(img, in: CGRect(x: fgRect.midX - izW / 2, y: fgRect.midY - izH / 2, width: izW, height: izH))
        ctx.restoreGState()

        ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.44))
        ctx.setLineWidth(1.0 * scale)
        shapeRasterLock.withLock { ctx.stroke(fgRect.insetBy(dx: 0.5, dy: 0.5)) }
    } else {
        let baseS = max(rect.width / iw, rect.height / ih) * zoom
        let dw = iw * baseS
        let dh = ih * baseS
        let maxShiftX = max(0, (dw - rect.width) * 0.4)
        let maxShiftY = max(0, (dh - rect.height) * 0.4)
        let dx = rect.midX - dw / 2 + panX * maxShiftX
        let dy = rect.midY - dh / 2 + panY * maxShiftY
        ctx.interpolationQuality = .medium
        ctx.draw(img, in: CGRect(x: dx, y: dy, width: dw, height: dh))
    }
    ctx.restoreGState()

    ctx.saveGState()
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.46))
    ctx.setLineWidth(1.15 * scale)
    ctx.addPath(rr)
    shapeRasterLock.withLock { ctx.strokePath() }
    ctx.restoreGState()
}

// MARK: - Layout Metrics & Silky Continuous Date Timeline Rail

struct LayoutMetrics {
    let outerFrame: CGRect
    let projectionRect: CGRect
    let lyricRect: CGRect
    let timelineRect: CGRect
    let stageRect: CGRect
    let panelRect: CGRect
    let literaryCardRect: CGRect
}

func computeLayoutMetrics(w: CGFloat, h: CGFloat, hasLyrics: Bool) -> LayoutMetrics {
    let scale = min(w, h) / 1080.0
    let isPortrait = h > w
    let margin = 26.0 * scale
    let outerFrame = CGRect(x: margin, y: margin, width: w - margin * 2, height: h - margin * 2)
    let innerPad = 20.0 * scale
    let innerX = margin + innerPad
    let innerW = w - innerX * 2

    let railH = (isPortrait ? 80.0 : 70.0) * scale
    let timelineRect = CGRect(x: innerX, y: margin + 14 * scale, width: innerW, height: railH)

    let lyricRect = CGRect(x: innerX, y: timelineRect.maxY, width: innerW, height: hasLyrics ? 58 * scale : 0)
    let contentBottom = lyricRect.maxY + 12 * scale
    let projectionHeight = hasLyrics ? (isPortrait ? 132.0 : 96.0) * scale : 0
    let contentTop = h - margin - innerPad - projectionHeight
    let projectionRect = CGRect(x: innerX, y: contentTop, width: innerW, height: projectionHeight)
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
        projectionRect: projectionRect,
        lyricRect: lyricRect,
        timelineRect: timelineRect,
        stageRect: stageRect,
        panelRect: panelRect,
        literaryCardRect: literaryCardRect
    )
}

// Pre-baked thread-safe static layers & timeline bitmap plates (ZERO per-frame CoreText inside parallel workers!)
struct RenderStaticCache {
    let slideBackdrop: CGImage?
    let curtainBackdrop: CGImage?
    let endingBackdrop: CGImage?
    let slideOuterFrame: CGImage?
    let curtainOuterFrame: CGImage?
    let croppedFootprintMap: CGImage?
    let mapTagPlate: CGImage?
    let coverStaticPlate: CGImage?
    let storyTextPlate: CGImage?
    let endingStaticPlate: CGImage?
    let activeDatePlates: [CGImage?]
    let neighborDatePlates: [CGImage?]
    let actPlates: [CGImage?]

    static func bakeSingleLinePlate(text: String, font: CTFont, color: CGColor, shadowColor: CGColor? = nil, shadowBlur: CGFloat = 0, pad: CGFloat = 10, maxW: CGFloat? = nil) -> CGImage? {
        let attr: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attr))
        let rawW = max(1, CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)))
        let fit = (maxW != nil) ? min(1.0, maxW! / rawW) : 1.0
        let drawW = rawW * fit
        let asc = CTFontGetAscent(font) * fit
        let desc = CTFontGetDescent(font) * fit
        let imgW = max(2, Int(ceil(drawW + pad * 2)))
        let imgH = max(2, Int(ceil(asc + desc + pad * 2)))
        guard let ctx = CGContext(data: nil, width: imgW, height: imgH, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: bgraBitmapInfo) else { return nil }
        ctx.translateBy(x: pad, y: pad + desc)
        ctx.scaleBy(x: fit, y: fit)
        ctx.textMatrix = .identity
        ctx.textPosition = .zero
        if let sc = shadowColor, shadowBlur > 0 {
            ctx.setShadow(offset: .zero, blur: shadowBlur, color: sc)
        }
        CTLineDraw(line, ctx)
        return ctx.makeImage()
    }

    static func build(
        w: Int,
        h: Int,
        layout: LayoutMetrics,
        allSlides: [SlideInput],
        cfg: VideoConfig,
        emblem: CGImage?,
        outroBg: CGImage?,
        footprintMap: CGImage?
    ) -> RenderStaticCache {
        let wf = CGFloat(w)
        let hf = CGFloat(h)
        let scale = min(wf, hf) / 1080.0
        let isPortrait = h > w
        let fullRect = CGRect(x: 0, y: 0, width: wf, height: hf)

        func bakeFull(_ draw: (CGContext) -> Void) -> CGImage? {
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: bgraBitmapInfo) else { return nil }
            draw(ctx)
            return ctx.makeImage()
        }

        let slideBg = bakeFull { ctx in
            drawLinearGradient(ctx: ctx, rect: fullRect, colors: [AMColors.voidBg, AMColors.obsidian, AMColors.bg], start: .zero, end: CGPoint(x: wf, y: hf))
        }
        let curtainBg = bakeFull { ctx in
            drawLinearGradient(ctx: ctx, rect: fullRect, colors: [AMColors.voidBg, AMColors.obsidian, AMColors.velvetDeep, AMColors.bg], start: .zero, end: CGPoint(x: wf, y: hf))
        }
        let margin = 34.0 * scale
        let curtainFrameRect = CGRect(x: margin, y: margin, width: wf - margin * 2, height: hf - margin * 2)
        let curtainInnerClip = curtainFrameRect.insetBy(dx: 8.5 * scale, dy: 8.5 * scale)
        let endingBg = bakeFull { ctx in
            if let cb = curtainBg { ctx.draw(cb, in: fullRect) }
            if let ob = outroBg {
                let iw = CGFloat(ob.width)
                let ih = CGFloat(ob.height)
                let s = max(wf / max(1, iw), hf / max(1, ih)) * 1.04
                ctx.saveGState()
                shapeRasterLock.withLock { ctx.clip(to: curtainInnerClip) }
                ctx.setAlpha(0.18)
                ctx.interpolationQuality = .high
                ctx.draw(ob, in: CGRect(x: (wf - iw * s) / 2, y: (hf - ih * s) / 2, width: iw * s, height: ih * s))
                ctx.restoreGState()
            }
        }
        let slideFrame = bakeFull { ctx in
            drawMasqueradeFrame(ctx: ctx, rect: layout.outerFrame, scale: scale, alpha: 0.94, showInscription: true)
        }
        let curtainFrame = bakeFull { ctx in
            drawMasqueradeFrame(ctx: ctx, rect: curtainFrameRect, scale: scale, alpha: 0.92, showInscription: true)
        }

        var croppedMap: CGImage? = nil
        if let m = footprintMap {
            let cropX = CGFloat(m.width) * 0.115
            let cropRect = CGRect(x: cropX, y: 0, width: CGFloat(m.width) - cropX, height: CGFloat(m.height))
            croppedMap = m.cropping(to: cropRect) ?? m
        }

        let tagFont = makeFont("STSongti-SC-Bold", size: 13.5 * scale)
        let mapTag = bakeSingleLinePlate(text: "✦  2026 足迹星图 · FOOTPRINT  ✦", font: tagFont, color: AMColors.goldBright, pad: 4 * scale)

        // Pre-bake Cover static typography + crest plate (ZERO per-frame CoreText during intro!)
        let coverPlate = bakeFull { ctx in
            let cy = hf * 0.49
            drawEmblemImage(ctx: ctx, image: emblem, center: CGPoint(x: wf * 0.5, y: cy + (isPortrait ? 310 : 255) * scale), maxWidth: (isPortrait ? 460 : 440) * scale, maxHeight: 185 * scale, alpha: 0.98, scale: scale)
            let yearFont = makeFont("TimesNewRomanPS-BoldMT", size: (isPortrait ? 108 : 116) * scale)
            drawRadialGlow(ctx: ctx, center: CGPoint(x: wf * 0.5, y: cy + 95 * scale), radius: 260 * scale, color: AMColors.crimsonLit, maxAlpha: 0.34)
            drawCenteredSingleLine(ctx: ctx, text: "2 0 2 6", centerX: wf * 0.5, baselineY: cy + 62 * scale, font: yearFont, color: AMColors.goldBright)
            let ruleY = cy + 32 * scale
            let ruleHalf = min(wf * 0.30, 260 * scale)
            ctx.setStrokeColor(AMColors.withAlpha(AMColors.goldBright, 0.72))
            ctx.setLineWidth(1.3 * scale)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: wf * 0.5 - ruleHalf, y: ruleY))
            ctx.addLine(to: CGPoint(x: wf * 0.5 + ruleHalf, y: ruleY))
            shapeRasterLock.withLock { ctx.strokePath() }
            ctx.setFillColor(AMColors.crimsonLit)
            let dr = 6.0 * scale
            ctx.beginPath()
            ctx.move(to: CGPoint(x: wf * 0.5, y: ruleY + dr))
            ctx.addLine(to: CGPoint(x: wf * 0.5 + dr, y: ruleY))
            ctx.addLine(to: CGPoint(x: wf * 0.5, y: ruleY - dr))
            ctx.addLine(to: CGPoint(x: wf * 0.5 - dr, y: ruleY))
            ctx.closePath()
            shapeRasterLock.withLock { ctx.fillPath() }
            let titleFont = makeFont("STSongti-SC-Black", size: (isPortrait ? 66 : 74) * scale)
            let subFont = makeFont("STSongti-SC-Bold", size: (isPortrait ? 27 : 29) * scale)
            let fTagFont = makeFont("TimesNewRomanPS-BoldItalicMT", size: 20 * scale)
            drawWrappedText(ctx: ctx, text: cfg.title, rect: CGRect(x: wf * 0.08, y: cy - 110 * scale, width: wf * 0.84, height: 120 * scale), font: titleFont, color: AMColors.ink, alignment: .center, lineSpacing: 10)
            drawWrappedText(ctx: ctx, text: cfg.subtitle, rect: CGRect(x: wf * 0.10, y: cy - 190 * scale, width: wf * 0.80, height: 70 * scale), font: subFont, color: AMColors.goldBright, alignment: .center, lineSpacing: 6)
            drawWrappedText(ctx: ctx, text: "──  ✦  PRIMA AURORA  ·  ANNUAL CHRONICLE  ✦  ──", rect: CGRect(x: wf * 0.10, y: cy - 258 * scale, width: wf * 0.80, height: 34 * scale), font: fTagFont, color: AMColors.withAlpha(AMColors.muted, 0.90), alignment: .center)
        }

        // Pre-bake Opening Story title/subtitle text plate
        let storyText = bakeFull { ctx in
            if !isPortrait {
                let gifW: CGFloat = 236.0 * scale
                let headerMidY = hf - 208.0 * scale
                let textX = (wf * 0.5 - 525 * scale) + gifW + 34 * scale
                let textW = (wf * 0.5 + 525 * scale) - textX
                let motifFont = makeFont("TimesNewRomanPS-BoldItalicMT", size: 18 * scale)
                let titleFont = makeFont("STSongti-SC-Black", size: 56 * scale)
                let subFont = makeFont("STSongti-SC-Bold", size: 23.5 * scale)
                drawWrappedText(ctx: ctx, text: "──  ✦  SECRET MASQUERADE  ·  2026  ✦  ──", rect: CGRect(x: textX, y: headerMidY + 52 * scale, width: textW, height: 28 * scale), font: motifFont, color: AMColors.goldBright, alignment: .left)
                drawWrappedText(ctx: ctx, text: cfg.title, rect: CGRect(x: textX, y: headerMidY - 40 * scale, width: textW, height: 88 * scale), font: titleFont, color: AMColors.ink, alignment: .left, lineSpacing: 0)
                drawWrappedText(ctx: ctx, text: cfg.subtitle, rect: CGRect(x: textX, y: headerMidY - 82 * scale, width: textW, height: 50 * scale), font: subFont, color: AMColors.withAlpha(AMColors.goldBright, 0.92), alignment: .left)
            } else {
                let gifMinY = hf - 410 * scale
                let motifFont = makeFont("TimesNewRomanPS-BoldItalicMT", size: 20 * scale)
                let titleFont = makeFont("STSongti-SC-Black", size: 62 * scale)
                let subFont = makeFont("STSongti-SC-Bold", size: 26 * scale)
                drawWrappedText(ctx: ctx, text: "──  ✦  SECRET MASQUERADE  ✦  ──", rect: CGRect(x: wf * 0.08, y: gifMinY - 56 * scale, width: wf * 0.84, height: 34 * scale), font: motifFont, color: AMColors.goldBright, alignment: .center)
                drawWrappedText(ctx: ctx, text: cfg.title, rect: CGRect(x: wf * 0.06, y: gifMinY - 178 * scale, width: wf * 0.88, height: 112 * scale), font: titleFont, color: AMColors.ink, alignment: .center)
                drawWrappedText(ctx: ctx, text: cfg.subtitle, rect: CGRect(x: wf * 0.08, y: gifMinY - 256 * scale, width: wf * 0.84, height: 70 * scale), font: subFont, color: AMColors.goldBright, alignment: .center)
            }
        }

        // Pre-bake Ending static crest + typography plate
        let oTitle = (cfg.outro_title?.isEmpty == false) ? cfg.outro_title! : "终幕致谢"
        let oSub = (cfg.outro_subtitle?.isEmpty == false) ? cfg.outro_subtitle! : "愿下一幕的星光与旅程，依然炽热"
        let oStats = (cfg.outro_stats?.isEmpty == false) ? cfg.outro_stats! : "未完待续"
        let endingPlate = bakeFull { ctx in
            let centerY = hf * (isPortrait ? 0.50 : 0.49)
            drawEmblemImage(ctx: ctx, image: emblem, center: CGPoint(x: wf * 0.5, y: centerY + (isPortrait ? 295 : 265) * scale), maxWidth: (isPortrait ? 450 : 440) * scale, maxHeight: 184 * scale, alpha: 1.0, scale: scale)
            let motifFont = makeFont("TimesNewRomanPS-BoldItalicMT", size: 20 * scale)
            let titleFont = makeFont("STSongti-SC-Black", size: (isPortrait ? 66 : 72) * scale)
            let subFont = makeFont("STSongti-SC-Bold", size: (isPortrait ? 27 : 29) * scale)
            let statFont = makeFont("STSongti-SC-Bold", size: 24 * scale)
            drawWrappedText(ctx: ctx, text: "──  ✦  FINIS  ·  PRIMA AURORA  ✦  ──", rect: CGRect(x: wf * 0.1, y: centerY + 122 * scale, width: wf * 0.8, height: 36 * scale), font: motifFont, color: AMColors.goldBright, alignment: .center)
            drawWrappedText(ctx: ctx, text: oTitle, rect: CGRect(x: wf * 0.08, y: centerY - 2 * scale, width: wf * 0.84, height: 118 * scale), font: titleFont, color: AMColors.ink, alignment: .center, lineSpacing: 10)
            drawWrappedText(ctx: ctx, text: oSub, rect: CGRect(x: wf * 0.10, y: centerY - 88 * scale, width: wf * 0.80, height: 70 * scale), font: subFont, color: AMColors.goldBright, alignment: .center, lineSpacing: 6)
            drawWrappedText(ctx: ctx, text: oStats, rect: CGRect(x: wf * 0.10, y: centerY - 166 * scale, width: wf * 0.80, height: 64 * scale), font: statFont, color: AMColors.withAlpha(AMColors.ink, 0.86), alignment: .center, lineSpacing: 6)
        }

        // Pre-bake Timeline date & ACT label plates for all slides (ZERO per-frame CoreText!)
        let activeFont = makeFont("STSongti-SC-Black", size: 31.0 * scale)
        let neighborFont = makeFont("STSongti-SC-Regular", size: 14.5 * scale)
        let isCompactRail = layout.timelineRect.width < 1100 * scale
        let leftZoneW = (isCompactRail ? 176.0 : 196.0) * scale
        let actFont = makeFont("STSongti-SC-Bold", size: (isCompactRail ? 17.5 : 19.5) * scale)
        let actAvailW = leftZoneW - 22 * scale

        var activePlates: [CGImage?] = []
        var neighborPlates: [CGImage?] = []
        var actPlates: [CGImage?] = []
        activePlates.reserveCapacity(allSlides.count)
        neighborPlates.reserveCapacity(allSlides.count)
        actPlates.reserveCapacity(allSlides.count)
        var actCache: [String: CGImage?] = [:]
        for sl in allSlides {
            activePlates.append(bakeSingleLinePlate(text: "❖ \(sl.date) ❖", font: activeFont, color: AMColors.ink, shadowColor: AMColors.withAlpha(AMColors.goldBright, 0.55), shadowBlur: 8 * scale, pad: 12 * scale))
            neighborPlates.append(bakeSingleLinePlate(text: sl.date, font: neighborFont, color: AMColors.muted, pad: 4 * scale))
            let key = "\(sl.act)|\(sl.month_changed == true)"
            if let cached = actCache[key] {
                actPlates.append(cached)
            } else {
                let col = (sl.month_changed == true) ? AMColors.goldBright : AMColors.gold
                let p = bakeSingleLinePlate(text: "☾ \(sl.act)", font: actFont, color: col, pad: 4 * scale, maxW: actAvailW)
                actCache[key] = p
                actPlates.append(p)
            }
        }

        return RenderStaticCache(
            slideBackdrop: slideBg,
            curtainBackdrop: curtainBg,
            endingBackdrop: endingBg,
            slideOuterFrame: slideFrame,
            curtainOuterFrame: curtainFrame,
            croppedFootprintMap: croppedMap,
            mapTagPlate: mapTag,
            coverStaticPlate: coverPlate,
            storyTextPlate: storyText,
            endingStaticPlate: endingPlate,
            activeDatePlates: activePlates,
            neighborDatePlates: neighborPlates,
            actPlates: actPlates
        )
    }
}

// Continuous Conveyor-Scroll Date Timeline Rail (ZERO per-frame CoreText, pure bitmap blits!)
func drawContinuousTimelineRail(
    ctx: CGContext,
    rect: CGRect,
    allSlides: [SlideInput],
    currentIndex: Int,
    continuousCursor: CGFloat,
    beatFlash: CGFloat,
    scale: CGFloat,
    cache: RenderStaticCache
) {
    let totalSlides = max(1, allSlides.count)

    ctx.saveGState()
    let railBg = CGPath(roundedRect: rect, cornerWidth: 9 * scale, cornerHeight: 9 * scale, transform: nil)
    ctx.addPath(railBg)
    ctx.setFillColor(AMColors.withAlpha(AMColors.obsidian, 0.92))
    shapeRasterLock.withLock { ctx.fillPath() }
    ctx.addPath(railBg)
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.46))
    ctx.setLineWidth(1.1 * scale)
    shapeRasterLock.withLock { ctx.strokePath() }

    ctx.addPath(railBg)
    shapeRasterLock.withLock { ctx.clip() }

    let midY = rect.midY
    let isCompactRail = rect.width < 1100 * scale
    let leftZoneW = (isCompactRail ? 176.0 : 196.0) * scale
    let tapeLeft = rect.minX + leftZoneW
    let tapeRight = rect.maxX - 18 * scale
    let tapeCenterX = (tapeLeft + tapeRight) * 0.5
    let stepW = min(255.0 * scale, (tapeRight - tapeLeft) / 3.1)

    let subTicks = 6
    let tickSpacing = stepW / CGFloat(subTicks)
    let fracOffset = (continuousCursor - floor(continuousCursor)) * stepW
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.22))
    ctx.setLineWidth(1.0 * scale)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: tapeLeft, y: midY))
    ctx.addLine(to: CGPoint(x: tapeRight, y: midY))
    shapeRasterLock.withLock { ctx.strokePath() }

    let numHalfTicks = Int(ceil((tapeRight - tapeLeft) / tickSpacing)) + subTicks
    for t in -numHalfTicks...numHalfTicks {
        let tx = tapeCenterX + CGFloat(t) * tickSpacing - fracOffset
        if tx < tapeLeft || tx > tapeRight { continue }
        let isMajor = (t % subTicks == 0)
        let th: CGFloat = (isMajor ? 9.0 : 4.5) * scale
        ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, isMajor ? 0.45 : 0.18))
        ctx.beginPath()
        ctx.move(to: CGPoint(x: tx, y: rect.maxY - 2 * scale))
        ctx.addLine(to: CGPoint(x: tx, y: rect.maxY - 2 * scale - th))
        shapeRasterLock.withLock { ctx.strokePath() }
    }

    let smoothOverall = (continuousCursor + 1.0) / CGFloat(totalSlides)
    let progW = (rect.width - 28 * scale) * max(0.01, min(1.0, smoothOverall))
    ctx.setFillColor(AMColors.withAlpha(AMColors.crimsonLit, 0.72))
    shapeRasterLock.withLock { ctx.fill(CGRect(x: rect.minX + 14 * scale, y: rect.minY + 3.0 * scale, width: progW, height: 3.0 * scale)) }
    ctx.setFillColor(AMColors.goldBright)
    shapeRasterLock.withLock { ctx.fill(CGRect(x: rect.minX + 14 * scale + max(0, progW - 30 * scale), y: rect.minY + 3.0 * scale, width: min(30 * scale, progW), height: 3.0 * scale)) }

    let pillW = min(tapeRight - tapeLeft - 40 * scale, 268.0 * scale)
    let pillH = rect.height - 14 * scale
    let reticleRect = CGRect(x: tapeCenterX - pillW / 2, y: midY - pillH / 2, width: pillW, height: pillH)
    let reticlePath = CGPath(roundedRect: reticleRect, cornerWidth: pillH / 2, cornerHeight: pillH / 2, transform: nil)

    drawRadialGlow(ctx: ctx, center: CGPoint(x: tapeCenterX, y: midY), radius: pillW * 0.80, color: AMColors.crimsonLit, maxAlpha: 0.34 + 0.36 * beatFlash)
    ctx.saveGState()
    ctx.addPath(reticlePath)
    shapeRasterLock.withLock { ctx.clip() }
    drawLinearGradient(
        ctx: ctx,
        rect: reticleRect,
        colors: [AMColors.withAlpha(AMColors.crimson, 0.62), AMColors.withAlpha(AMColors.velvetDeep, 0.94), AMColors.withAlpha(AMColors.crimson, 0.62)],
        start: CGPoint(x: reticleRect.minX, y: midY),
        end: CGPoint(x: reticleRect.maxX, y: midY)
    )
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(reticlePath)
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.goldBright, 0.92))
    ctx.setLineWidth(2.0 * scale)
    shapeRasterLock.withLock { ctx.strokePath() }
    ctx.restoreGState()

    ctx.saveGState()
    shapeRasterLock.withLock { ctx.clip(to: CGRect(x: tapeLeft, y: rect.minY, width: tapeRight - tapeLeft, height: rect.height)) }
    ctx.interpolationQuality = .medium

    let minK = max(0, currentIndex - 3)
    let maxK = min(allSlides.count - 1, currentIndex + 3)
    for k in minK...maxK {
        let rel = CGFloat(k) - continuousCursor
        let cx = tapeCenterX + rel * stepW
        if cx < tapeLeft - 120 * scale || cx > tapeRight + 120 * scale { continue }

        let dist = abs(rel)
        let focus = max(0.0, 1.0 - dist)
        let edgeDist = min(cx - tapeLeft, tapeRight - cx)
        let edgeFade = max(0.0, min(1.0, edgeDist / (70.0 * scale)))

        if dist <= 0.52, let plate = cache.activeDatePlates[k] {
            let popScale = 0.88 + 0.14 * focus
            let pw = CGFloat(plate.width) * popScale
            let ph = CGFloat(plate.height) * popScale
            ctx.saveGState()
            ctx.setAlpha(edgeFade * min(1.0, 0.65 + 0.70 * focus))
            ctx.draw(plate, in: CGRect(x: cx - pw / 2, y: midY - ph / 2, width: pw, height: ph))
            ctx.restoreGState()
        } else if let plate = cache.neighborDatePlates[k] {
            let shrink = max(0.76, 0.96 - dist * 0.08)
            let pw = CGFloat(plate.width) * shrink
            let ph = CGFloat(plate.height) * shrink
            let alpha = (0.20 + 0.30 * max(0, 1.0 - dist * 0.45)) * edgeFade
            ctx.saveGState()
            ctx.setAlpha(alpha)
            ctx.draw(plate, in: CGRect(x: cx - pw / 2, y: midY - ph / 2, width: pw, height: ph))
            ctx.restoreGState()
        }
    }
    ctx.restoreGState()

    ctx.setFillColor(AMColors.withAlpha(AMColors.obsidian, 0.96))
    shapeRasterLock.withLock { ctx.fill(CGRect(x: rect.minX, y: rect.minY, width: leftZoneW - 6 * scale, height: rect.height)) }
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.42))
    ctx.setLineWidth(1.2 * scale)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: tapeLeft - 6 * scale, y: rect.minY + 10 * scale))
    ctx.addLine(to: CGPoint(x: tapeLeft - 6 * scale, y: rect.maxY - 10 * scale))
    shapeRasterLock.withLock { ctx.strokePath() }

    if let actPlate = cache.actPlates[currentIndex] {
        let pw = CGFloat(actPlate.width)
        let ph = CGFloat(actPlate.height)
        ctx.draw(actPlate, in: CGRect(x: rect.minX + 8 * scale, y: midY - ph / 2, width: pw, height: ph))
    }

    ctx.restoreGState()
}

// MARK: - Pre-Rendered Slide Playbill / Literary Text Content Overlay (Content ONLY, so frame & backdrop never dip!)

func buildPlaybillContentOverlay(w: Int, h: Int, slide: SlideInput, layout M: LayoutMetrics, emblem: CGImage?) -> CGImage? {
    let wf = CGFloat(w)
    let hf = CGFloat(h)
    let scale = min(wf, hf) / 1080.0
    let isPortrait = h > w

    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: bgraBitmapInfo) else {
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
        shapeRasterLock.withLock { ctx.fillPath() }
        ctx.addPath(prr)
        ctx.setStrokeColor(AMColors.withAlpha(AMColors.goldBright, 0.62))
        ctx.setLineWidth(1.6 * scale)
        shapeRasterLock.withLock { ctx.strokePath() }
        let innerRR = CGPath(roundedRect: card.insetBy(dx: 10 * scale, dy: 10 * scale), cornerWidth: 10 * scale, cornerHeight: 10 * scale, transform: nil)
        ctx.addPath(innerRR)
        ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.28))
        ctx.setLineWidth(0.9 * scale)
        shapeRasterLock.withLock { ctx.strokePath() }
        ctx.restoreGState()

        // Subtle official HD Ave Mujica crest watermark inside literary card
        drawEmblemImage(ctx: ctx, image: emblem, center: CGPoint(x: card.midX, y: card.minY + 46 * scale), maxWidth: 165 * scale, maxHeight: 68 * scale, alpha: 0.28, scale: scale, glow: false)

        ctx.setFillColor(AMColors.crimsonLit)
        shapeRasterLock.withLock { ctx.fill(CGRect(x: card.midX - 95 * scale, y: card.maxY - 5 * scale, width: 190 * scale, height: 4 * scale)) }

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
                shapeRasterLock.withLock { ctx.strokePath() }
                ctx.setFillColor(AMColors.crimsonLit)
                let dr = 5.5 * scale
                ctx.beginPath()
                ctx.move(to: CGPoint(x: card.midX, y: divY + dr))
                ctx.addLine(to: CGPoint(x: card.midX + dr, y: divY))
                ctx.addLine(to: CGPoint(x: card.midX, y: divY - dr))
                ctx.addLine(to: CGPoint(x: card.midX - dr, y: divY))
                ctx.closePath()
                shapeRasterLock.withLock { ctx.fillPath() }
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
    shapeRasterLock.withLock { ctx.clip() }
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
    shapeRasterLock.withLock { ctx.strokePath() }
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

        drawEmblemImage(ctx: ctx, image: emblem, center: CGPoint(x: panelRect.midX, y: panelRect.minY + 38 * scale), maxWidth: 148 * scale, maxHeight: 56 * scale, alpha: 0.26, scale: scale, glow: false)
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
            shapeRasterLock.withLock { ctx.strokePath() }
            ctx.setFillColor(AMColors.crimsonLit)
            let dr = 4.5 * scale
            ctx.beginPath()
            ctx.move(to: CGPoint(x: px + pw * 0.5, y: divY + dr))
            ctx.addLine(to: CGPoint(x: px + pw * 0.5 + dr, y: divY))
            ctx.addLine(to: CGPoint(x: px + pw * 0.5, y: divY - dr))
            ctx.addLine(to: CGPoint(x: px + pw * 0.5 - dr, y: divY))
            ctx.closePath()
            shapeRasterLock.withLock { ctx.fillPath() }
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

// MARK: - Ave Mujica Cover, Storybook Opening (GIF + Mujica-Framed Map + Cute Stamps), Curtain Interlude & Silent Ending

func drawVelvetDrapes(ctx: CGContext, w: CGFloat, h: CGFloat, closeAmount: CGFloat, scale: CGFloat) {
    let amt = max(0.0, min(1.0, closeAmount))
    if amt <= 0.004 { return }
    let panelW = (w * 0.505) * amt
    let leftDrape = CGRect(x: 0, y: 0, width: panelW, height: h)
    let rightDrape = CGRect(x: w - panelW, y: 0, width: panelW, height: h)

    drawLinearGradient(
        ctx: ctx,
        rect: leftDrape,
        colors: [AMColors.voidBg, AMColors.velvetDeep, AMColors.crimson, AMColors.velvetDeep, AMColors.crimsonLit],
        start: CGPoint(x: 0, y: h * 0.5),
        end: CGPoint(x: panelW, y: h * 0.5)
    )
    drawLinearGradient(
        ctx: ctx,
        rect: rightDrape,
        colors: [AMColors.crimsonLit, AMColors.velvetDeep, AMColors.crimson, AMColors.velvetDeep, AMColors.voidBg],
        start: CGPoint(x: w - panelW, y: h * 0.5),
        end: CGPoint(x: w, y: h * 0.5)
    )

    // Subtle vertical velvet pleats for luxury stage drape depth
    ctx.saveGState()
    let pleatStep = 64.0 * scale
    var px = pleatStep
    while px < panelW - 14 * scale {
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.24))
        shapeRasterLock.withLock { ctx.fill(CGRect(x: px, y: 0, width: 16 * scale, height: h)) }
        shapeRasterLock.withLock { ctx.fill(CGRect(x: w - px - 16 * scale, y: 0, width: 16 * scale, height: h)) }
        px += pleatStep
    }
    ctx.restoreGState()

    // Champagne-gold braided trim along inner edges
    ctx.saveGState()
    ctx.setStrokeColor(AMColors.goldBright)
    ctx.setLineWidth(3.0 * scale)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: panelW, y: 0))
    ctx.addLine(to: CGPoint(x: panelW, y: h))
    ctx.move(to: CGPoint(x: w - panelW, y: 0))
    ctx.addLine(to: CGPoint(x: w - panelW, y: h))
    shapeRasterLock.withLock { ctx.strokePath() }
    if amt > 0.94 {
        drawRadialGlow(ctx: ctx, center: CGPoint(x: w * 0.5, y: h * 0.5), radius: 220 * scale, color: AMColors.auroraWarm, maxAlpha: 0.26 * ((amt - 0.94) / 0.06))
    }
    ctx.restoreGState()
}

func drawMujicaFramedMap(
    ctx: CGContext,
    map: CGImage,
    mapTagPlate: CGImage?,
    rect: CGRect,
    alpha: CGFloat,
    reveal: CGFloat,
    timeSec: Double,
    scale: CGFloat
) {
    if alpha <= 0.005 { return }
    let rEase = 1.0 - pow(1.0 - max(0, min(1, reveal)), 3.0)
    let popScale = 0.95 + 0.05 * rEase

    ctx.saveGState()
    ctx.setAlpha(alpha)
    ctx.translateBy(x: rect.midX, y: rect.midY)
    ctx.scaleBy(x: popScale, y: popScale)
    ctx.translateBy(x: -rect.midX, y: -rect.midY)

    // Crimson-gold stage halo behind the map showcase
    drawRadialGlow(ctx: ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: max(rect.width, rect.height) * 0.72, color: AMColors.crimsonLit, maxAlpha: 0.30)
    drawRadialGlow(ctx: ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: max(rect.width, rect.height) * 0.50, color: AMColors.auroraWarm, maxAlpha: 0.14)

    // Outer velvet mat
    let outerMat = rect.insetBy(dx: -10 * scale, dy: -10 * scale)
    let matPath = CGPath(roundedRect: outerMat, cornerWidth: 14 * scale, cornerHeight: 14 * scale, transform: nil)
    ctx.addPath(matPath)
    ctx.setFillColor(AMColors.withAlpha(AMColors.obsidian, 0.94))
    shapeRasterLock.withLock { ctx.fillPath() }
    ctx.addPath(matPath)
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.goldBright, 0.92))
    ctx.setLineWidth(2.2 * scale)
    shapeRasterLock.withLock { ctx.strokePath() }

    // Inner pre-cropped map image
    let innerRR = CGPath(roundedRect: rect, cornerWidth: 9 * scale, cornerHeight: 9 * scale, transform: nil)
    ctx.saveGState()
    ctx.addPath(innerRR)
    shapeRasterLock.withLock { ctx.clip() }
    let iw = CGFloat(map.width)
    let ih = CGFloat(map.height)
    let s = max(rect.width / max(1, iw), rect.height / max(1, ih)) * (1.02 + 0.02 * CGFloat(sin(timeSec * 0.45)))
    let dw = iw * s
    let dh = ih * s
    ctx.interpolationQuality = .medium
    ctx.draw(map, in: CGRect(x: rect.midX - dw / 2, y: rect.midY - dh / 2, width: dw, height: dh))

    // Subtle gothic vignette + traveling champagne-gold light sheen across the map
    drawLinearGradient(
        ctx: ctx,
        rect: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 34 * scale),
        colors: [AMColors.withAlpha(AMColors.voidBg, 0.55), AMColors.withAlpha(AMColors.voidBg, 0.0)],
        start: CGPoint(x: rect.midX, y: rect.minY),
        end: CGPoint(x: rect.midX, y: rect.minY + 34 * scale)
    )
    if reveal > 0.05 && reveal < 0.98 {
        let sx = rect.minX + (rect.width + 260 * scale) * reveal - 130 * scale
        let sheen = CGRect(x: sx - 90 * scale, y: rect.minY, width: 180 * scale, height: rect.height)
        drawLinearGradient(
            ctx: ctx,
            rect: sheen,
            colors: [AMColors.withAlpha(AMColors.auroraWarm, 0.0), AMColors.withAlpha(AMColors.auroraWarm, 0.24), AMColors.withAlpha(AMColors.auroraWarm, 0.0)],
            start: CGPoint(x: sheen.minX, y: sheen.minY),
            end: CGPoint(x: sheen.maxX, y: sheen.maxY)
        )
    }
    ctx.restoreGState()

    // Inner antique-gold frame line + 4 Ave Mujica corner crimson-gold diamond jewels
    ctx.addPath(innerRR)
    ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.65))
    ctx.setLineWidth(1.1 * scale)
    shapeRasterLock.withLock { ctx.strokePath() }

    let corners: [CGPoint] = [
        CGPoint(x: outerMat.minX + 10 * scale, y: outerMat.maxY - 10 * scale),
        CGPoint(x: outerMat.maxX - 10 * scale, y: outerMat.maxY - 10 * scale),
        CGPoint(x: outerMat.minX + 10 * scale, y: outerMat.minY + 10 * scale),
        CGPoint(x: outerMat.maxX - 10 * scale, y: outerMat.minY + 10 * scale)
    ]
    for pt in corners {
        let dr = 6.5 * scale
        ctx.setFillColor(AMColors.crimsonLit)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: pt.x, y: pt.y + dr))
        ctx.addLine(to: CGPoint(x: pt.x + dr, y: pt.y))
        ctx.addLine(to: CGPoint(x: pt.x, y: pt.y - dr))
        ctx.addLine(to: CGPoint(x: pt.x - dr, y: pt.y))
        ctx.closePath()
        shapeRasterLock.withLock { ctx.fillPath() }
        ctx.setFillColor(AMColors.goldBright)
        shapeRasterLock.withLock { ctx.fillEllipse(in: CGRect(x: pt.x - 2.3 * scale, y: pt.y - 2.3 * scale, width: 4.6 * scale, height: 4.6 * scale)) }
    }

    // Top-center floating baroque caption ribbon (pre-baked text plate)
    let tagW = min(rect.width * 0.64, 340 * scale)
    let tagH = 26 * scale
    let tagRect = CGRect(x: rect.midX - tagW / 2, y: outerMat.maxY - tagH * 0.5, width: tagW, height: tagH)
    let tagPath = CGPath(roundedRect: tagRect, cornerWidth: tagH * 0.5, cornerHeight: tagH * 0.5, transform: nil)
    ctx.addPath(tagPath)
    ctx.setFillColor(AMColors.velvetDeep)
    shapeRasterLock.withLock { ctx.fillPath() }
    ctx.addPath(tagPath)
    ctx.setStrokeColor(AMColors.goldBright)
    ctx.setLineWidth(1.2 * scale)
    shapeRasterLock.withLock { ctx.strokePath() }
    if let plate = mapTagPlate {
        let pw = CGFloat(plate.width)
        let ph = CGFloat(plate.height)
        ctx.interpolationQuality = .medium
        ctx.draw(plate, in: CGRect(x: tagRect.midX - pw / 2, y: tagRect.midY - ph / 2, width: pw, height: ph))
    }

    ctx.restoreGState()
}

func drawAveMujicaStampsRow(
    ctx: CGContext,
    stamps: [CGImage],
    centerX: CGFloat,
    centerY: CGFloat,
    maxWidth: CGFloat,
    stampHeight: CGFloat,
    reveal: CGFloat,
    timeSec: Double,
    scale: CGFloat,
    alpha: CGFloat
) {
    guard !stamps.isEmpty, alpha > 0.005 else { return }
    let n = stamps.count
    let aspect: CGFloat = 200.0 / 165.0
    let gap = max(14.0 * scale, min(38.0 * scale, (maxWidth - CGFloat(n) * stampHeight * aspect) / CGFloat(max(1, n))))
    let maxAllowedW = (maxWidth - gap * CGFloat(max(0, n - 1))) / CGFloat(n)
    let sw = min(stampHeight * aspect, maxAllowedW)
    let sh = sw / aspect
    let totalW = CGFloat(n) * sw + gap * CGFloat(max(0, n - 1))
    let startX = centerX - totalW / 2

    for (i, img) in stamps.enumerated() {
        let delay = CGFloat(i) * 0.09
        let localR = max(0, min(1, (reveal - delay) / max(0.25, 1.0 - delay)))
        if localR <= 0.005 { continue }
        // Playful spring overshoot on pop-in + gentle rhythmic sway
        let spring = localR < 0.7
            ? (1.08 * (1.0 - pow(1.0 - localR / 0.7, 2.5)))
            : (1.08 - 0.08 * ((localR - 0.7) / 0.3))
        let cx = startX + CGFloat(i) * (sw + gap) + sw * 0.5
        let bob = CGFloat(sin(timeSec * 3.2 + Double(i) * 1.15)) * 4.5 * scale
        let tilt = CGFloat(sin(timeSec * 2.1 + Double(i) * 1.4)) * 0.065

        ctx.saveGState()
        ctx.setAlpha(alpha * min(1.0, localR * 1.6))
        ctx.translateBy(x: cx, y: centerY + bob - (1.0 - localR) * 18 * scale)
        ctx.rotate(by: tilt)
        ctx.scaleBy(x: spring, y: spring)
        // Shadow is pre-baked into padded stamp image (ZERO per-frame Gaussian blur!)
        let padRatio: CGFloat = 1.24
        let dw = sw * padRatio
        let dh = sh * padRatio
        ctx.interpolationQuality = .medium
        ctx.draw(img, in: CGRect(x: -dw / 2, y: -dh / 2, width: dw, height: dh))
        ctx.restoreGState()
    }
}

func drawBackdropAtmosphere(
    ctx: CGContext,
    w: CGFloat,
    h: CGFloat,
    bgImg: CGImage?,
    bgAlpha: CGFloat,
    timeSec: Double,
    scale: CGFloat,
    cache: RenderStaticCache,
    prebakedEnding: Bool = false
) {
    let fullRect = CGRect(x: 0, y: 0, width: w, height: h)
    let margin = 34.0 * scale
    let frameClipRect = CGRect(x: margin, y: margin, width: w - margin * 2, height: h - margin * 2).insetBy(dx: 8.5 * scale, dy: 8.5 * scale)

    if prebakedEnding, let ebg = cache.endingBackdrop {
        ctx.saveGState()
        ctx.setBlendMode(.copy)
        ctx.draw(ebg, in: fullRect)
        ctx.restoreGState()
    } else if let bg = cache.curtainBackdrop {
        ctx.saveGState()
        ctx.setBlendMode(.copy)
        ctx.draw(bg, in: fullRect)
        ctx.restoreGState()
        if let fg = bgImg, bgAlpha > 0.005 {
            let iw = CGFloat(fg.width)
            let ih = CGFloat(fg.height)
            let s = max(w / max(1, iw), h / max(1, ih)) * 1.04
            ctx.saveGState()
            shapeRasterLock.withLock { ctx.clip(to: frameClipRect) }
            ctx.setAlpha(bgAlpha)
            ctx.interpolationQuality = .medium
            ctx.draw(fg, in: CGRect(x: (w - iw * s) / 2, y: (h - ih * s) / 2, width: iw * s, height: ih * s))
            ctx.restoreGState()
        }
    } else {
        drawLinearGradient(
            ctx: ctx,
            rect: fullRect,
            colors: [AMColors.voidBg, AMColors.obsidian, AMColors.velvetDeep, AMColors.bg],
            start: CGPoint(x: 0, y: 0),
            end: CGPoint(x: w, y: h)
        )
    }

    // Strictly clip ALL stage lights, radial glows, rose-windows, nebulas, sparks & petals INSIDE the outer gothic frame!
    ctx.saveGState()
    shapeRasterLock.withLock { ctx.clip(to: frameClipRect) }
    drawStageDownlights(ctx: ctx, w: w, h: h, timeSec: timeSec, energy: 0.42, beatFlash: 0.16)
    drawRadialGlow(ctx: ctx, center: CGPoint(x: w * 0.22, y: h * 0.78), radius: w * 0.56, color: AMColors.crimson, maxAlpha: 0.30)
    drawRadialGlow(ctx: ctx, center: CGPoint(x: w * 0.80, y: h * 0.24), radius: w * 0.52, color: AMColors.violet, maxAlpha: 0.26)
    drawRadialGlow(ctx: ctx, center: CGPoint(x: w * 0.50, y: h * 0.52), radius: w * 0.42, color: AMColors.auroraWarm, maxAlpha: 0.11)

    // Luxury Celestial Rose-Window Filigree Halos (ZERO clunky gears!)
    let rot = CGFloat(timeSec * 0.10)
    drawClockworkGear(ctx: ctx, center: CGPoint(x: w * 0.50, y: h * 0.50), radius: min(w, h) * 0.42, teeth: 0, rotation: rot, color: AMColors.gold, alpha: 0.18, scale: scale)
    drawClockworkGear(ctx: ctx, center: CGPoint(x: w * 0.15, y: h * 0.18), radius: min(w, h) * 0.20, teeth: 0, rotation: -rot * 1.3, color: AMColors.crimsonLit, alpha: 0.16, scale: scale)
    drawCrescentMoon(ctx: ctx, center: CGPoint(x: w * 0.86, y: h * 0.82), radius: 48 * scale, tilt: -0.35, alpha: 0.76, scale: scale)
    drawRosePetalsAndStardust(ctx: ctx, w: w, h: h, timeSec: timeSec, energy: 0.42, alpha: 0.94)
    ctx.restoreGState()
}

func drawOpeningBand(ctx: CGContext, band: [FrameAnimation], w: CGFloat, h: CGFloat, elapsed: Double, alpha: CGFloat) {
    let portrait = h > w
    let scale = min(w, h) / 1080
    let spacing = (portrait ? 185.0 : 214.0) * scale
    let baseline = (portrait ? 175.0 : 70.0) * scale
    for (i, clip) in band.enumerated() {
        let local = elapsed - Double(abs(i - 2)) * 0.075
        guard local > 0, let frame = clip.frame(at: local) else { continue }
        let reveal = 1 - pow(1 - min(1, CGFloat(local / 0.5)), 3)
        let cx = w / 2 + CGFloat(i - 2) * spacing
        let y = baseline - (1 - reveal) * 16 * scale
        let factor = (portrait ? 1.0 : 0.75) * scale
        let size = CGSize(width: CGFloat(frame.width) * factor, height: CGFloat(frame.height) * factor)
        ctx.saveGState()
        drawRadialGlow(ctx: ctx, center: CGPoint(x: cx, y: y + size.height * 0.4), radius: spacing * 0.88,
                       color: AMColors.roseGlow, maxAlpha: 0.18 * reveal * alpha)
        ctx.setAlpha(reveal * alpha)
        ctx.interpolationQuality = .medium
        ctx.draw(frame, in: CGRect(x: cx - size.width / 2, y: y, width: size.width, height: size.height))
        ctx.restoreGState()
    }
}

func drawOpeningSequence(
    ctx: CGContext,
    w: CGFloat,
    h: CGFloat,
    avatar: CGImage?,
    introGif: FrameAnimation?,
    band: [FrameAnimation],
    coverBg: CGImage?,
    stamps: [CGImage],
    timeSec: Double,
    introEndSec: Double,
    cache: RenderStaticCache
) {
    let scale = min(w, h) / 1080.0
    let isPortrait = h > w
    let fullRect = CGRect(x: 0, y: 0, width: w, height: h)

    // Phase timing inside [0 .. introEndSec]
    let coverHoldEnd = min(1.30, introEndSec * 0.26)
    let morphDur = min(0.85, introEndSec * 0.18)
    let morphRaw = CGFloat(max(0.0, min(1.0, (timeSec - coverHoldEnd) / max(0.2, morphDur))))
    let morphEase = morphRaw * morphRaw * (3.0 - 2.0 * morphRaw)

    let coverAlpha = 1.0 - morphEase
    let storyAlpha = morphEase
    let storyElapsed = max(0.0, timeSec - coverHoldEnd)
    let storyReveal = CGFloat(min(1.0, storyElapsed / 1.15))

    // 1. Rich atmospheric backdrop (Frame 0 is 100% bright & crisp for video thumbnail!)
    drawBackdropAtmosphere(ctx: ctx, w: w, h: h, bgImg: coverBg, bgAlpha: 0.22 * coverAlpha + 0.08 * storyAlpha, timeSec: timeSec, scale: scale, cache: cache)

    // 2. PHASE 1: Ave Mujica 2026 Annual Summary Poster Cover (clipped strictly inside inner gothic border!)
    let curtainClip = CGRect(x: 34.0 * scale, y: 34.0 * scale, width: w - 68.0 * scale, height: h - 68.0 * scale).insetBy(dx: 8.5 * scale, dy: 8.5 * scale)
    if coverAlpha > 0.005, let plate = cache.coverStaticPlate {
        ctx.saveGState()
        shapeRasterLock.withLock { ctx.clip(to: curtainClip) }
        let coverZoom = 1.0 + 0.024 * CGFloat(min(1.0, timeSec / max(0.5, coverHoldEnd + morphDur))) + 0.04 * morphEase
        ctx.translateBy(x: w * 0.5, y: h * 0.5)
        ctx.scaleBy(x: coverZoom, y: coverZoom)
        ctx.translateBy(x: -w * 0.5, y: -h * 0.5)
        ctx.setAlpha(coverAlpha)
        ctx.interpolationQuality = .medium
        ctx.draw(plate, in: fullRect)
        ctx.restoreGState()
    }

    // 3. PHASE 2: Opening Story Stage (GIF + Pre-baked Title Plate + Mujica-Framed Footprint Map + Cute Ave Mujica Stamps!)
    if storyAlpha > 0.005 {
        ctx.saveGState()
        ctx.setAlpha(storyAlpha)

        if !isPortrait {
            let gifW: CGFloat = 236.0 * scale
            let gifH: CGFloat = 177.0 * scale
            let headerMidY = h - 208.0 * scale
            let gifRect = CGRect(x: w * 0.5 - 525 * scale, y: headerMidY - gifH / 2, width: gifW, height: gifH)

            if let gif = introGif, let gifFrame = gif.frame(at: timeSec) {
                let grr = CGPath(roundedRect: gifRect, cornerWidth: 14 * scale, cornerHeight: 14 * scale, transform: nil)
                drawRadialGlow(ctx: ctx, center: CGPoint(x: gifRect.midX, y: gifRect.midY), radius: gifW * 0.80, color: AMColors.crimsonLit, maxAlpha: 0.32 * storyAlpha)
                ctx.saveGState()
                ctx.addPath(grr)
                shapeRasterLock.withLock { ctx.clip() }
                ctx.interpolationQuality = .medium
                ctx.draw(gifFrame, in: gifRect)
                ctx.restoreGState()
                ctx.addPath(grr)
                ctx.setStrokeColor(AMColors.goldBright)
                ctx.setLineWidth(2.1 * scale)
                shapeRasterLock.withLock { ctx.strokePath() }
            } else if let av = avatar {
                let avRect = CGRect(x: gifRect.midX - 64 * scale, y: gifRect.midY - 64 * scale, width: 128 * scale, height: 128 * scale)
                ctx.saveGState()
                ctx.beginPath()
                ctx.addEllipse(in: avRect)
                shapeRasterLock.withLock { ctx.clip() }
                ctx.draw(av, in: avRect)
                ctx.restoreGState()
            }

            if let txtPlate = cache.storyTextPlate {
                ctx.draw(txtPlate, in: fullRect)
            }

        } else {
            let gifW: CGFloat = 270.0 * scale
            let gifH: CGFloat = 202.0 * scale
            let gifRect = CGRect(x: (w - gifW) / 2, y: h - 410 * scale, width: gifW, height: gifH)

            if let gif = introGif, let gifFrame = gif.frame(at: timeSec) {
                let grr = CGPath(roundedRect: gifRect, cornerWidth: 16 * scale, cornerHeight: 16 * scale, transform: nil)
                drawRadialGlow(ctx: ctx, center: CGPoint(x: gifRect.midX, y: gifRect.midY), radius: gifW * 0.80, color: AMColors.crimsonLit, maxAlpha: 0.34 * storyAlpha)
                ctx.saveGState()
                ctx.addPath(grr)
                shapeRasterLock.withLock { ctx.clip() }
                ctx.interpolationQuality = .medium
                ctx.draw(gifFrame, in: gifRect)
                ctx.restoreGState()
                ctx.addPath(grr)
                ctx.setStrokeColor(AMColors.goldBright)
                ctx.setLineWidth(2.2 * scale)
                shapeRasterLock.withLock { ctx.strokePath() }
            }

            if let txtPlate = cache.storyTextPlate {
                ctx.draw(txtPlate, in: fullRect)
            }

        }

        if let mapImg = cache.croppedFootprintMap {
            let mapW = (isPortrait ? 880 : (band.isEmpty ? 1040 : 784)) * scale
            let mapH = (isPortrait ? 460 : (band.isEmpty ? 486 : 366)) * scale
            let top = (isPortrait ? 1110 : 718) * scale
            let mapRect = CGRect(x: (w - mapW) / 2, y: top - mapH, width: mapW, height: mapH)
            drawMujicaFramedMap(ctx: ctx, map: mapImg, mapTagPlate: cache.mapTagPlate, rect: mapRect, alpha: storyAlpha, reveal: storyReveal, timeSec: timeSec, scale: scale)
        }

        if band.isEmpty {
            drawAveMujicaStampsRow(
                ctx: ctx,
                stamps: stamps,
                centerX: w * 0.5,
                centerY: (isPortrait ? 455 : 138) * scale,
                maxWidth: (isPortrait ? 880 : 960) * scale,
                stampHeight: (isPortrait ? 126 : 112) * scale,
                reveal: storyReveal,
                timeSec: timeSec,
                scale: scale,
                alpha: storyAlpha
            )
        } else {
            shapeRasterLock.withLock { ctx.clip(to: curtainClip) }
            drawOpeningBand(ctx: ctx, band: band, w: w, h: h, elapsed: storyElapsed, alpha: storyAlpha)
        }
        ctx.restoreGState()
    }

    // Storybook luminous champagne-gold light-veil during Cover->Story morph (clipped cleanly inside curtain frame!)
    if morphRaw > 0.01 && morphRaw < 0.99 {
        let peak = sin(morphRaw * CGFloat.pi)
        let sweepX = (w + 360 * scale) * morphRaw - 180 * scale
        let veilRect = CGRect(x: sweepX - 240 * scale, y: 0, width: 480 * scale, height: h)
        ctx.saveGState()
        shapeRasterLock.withLock { ctx.clip(to: curtainClip) }
        drawLinearGradient(
            ctx: ctx,
            rect: veilRect,
            colors: [AMColors.withAlpha(AMColors.auroraWarm, 0.0), AMColors.withAlpha(AMColors.auroraWarm, 0.28 * peak), AMColors.withAlpha(AMColors.crimsonLit, 0.16 * peak), AMColors.withAlpha(AMColors.auroraWarm, 0.0)],
            start: CGPoint(x: veilRect.minX, y: 0),
            end: CGPoint(x: veilRect.maxX, y: h)
        )
        ctx.restoreGState()
    }

    if let frameImg = cache.curtainOuterFrame {
        ctx.draw(frameImg, in: fullRect)
    }

    // Soft golden storybook bloom in the final 0.42s before Day 1 (smooth handoff, ZERO black flash!)
    let exitRem = introEndSec - timeSec
    if exitRem < 0.42 {
        let ep = CGFloat(max(0.0, min(1.0, (0.42 - exitRem) / 0.42)))
        let ease = ep * ep * (3.0 - 2.0 * ep)
        ctx.saveGState()
        shapeRasterLock.withLock { ctx.clip(to: curtainClip) }
        ctx.setFillColor(AMColors.withAlpha(AMColors.voidBg, ease * 0.65))
        shapeRasterLock.withLock { ctx.fill(curtainClip) }
        drawRadialGlow(ctx: ctx, center: CGPoint(x: w * 0.5, y: h * 0.5), radius: max(w, h) * 0.65, color: AMColors.auroraWarm, maxAlpha: ease * 0.22)
        ctx.restoreGState()
    }
}

// Silent Lingering Ending Card (pre-baked static crest + typography plate + bouncing MyGO!!!!! stamps!)
func drawEndingCard(
    ctx: CGContext,
    w: CGFloat,
    h: CGFloat,
    outroBg: CGImage?,
    stamps: [CGImage],
    timeSec: Double,
    revealProgress: CGFloat,
    cache: RenderStaticCache
) {
    let scale = min(w, h) / 1080.0
    let isPortrait = h > w
    let r = max(0.0, min(1.0, revealProgress))
    let ease = 1.0 - pow(1.0 - r, 3.0)
    let fullRect = CGRect(x: 0, y: 0, width: w, height: h)

    drawBackdropAtmosphere(ctx: ctx, w: w, h: h, bgImg: outroBg, bgAlpha: 0.18, timeSec: timeSec, scale: scale, cache: cache, prebakedEnding: true)

    if let frameImg = cache.curtainOuterFrame {
        ctx.draw(frameImg, in: fullRect)
    }

    let centerY = h * (isPortrait ? 0.50 : 0.49)
    let liftY = (1.0 - ease) * (-14.0 * scale)

    if let plate = cache.endingStaticPlate {
        ctx.saveGState()
        ctx.setAlpha(min(1.0, 0.30 + 0.70 * ease))
        ctx.draw(plate, in: CGRect(x: 0, y: liftY, width: w, height: h))
        ctx.restoreGState()
    }

    drawAveMujicaStampsRow(
        ctx: ctx,
        stamps: stamps,
        centerX: w * 0.5,
        centerY: isPortrait ? (centerY - 310 * scale) : 162 * scale,
        maxWidth: (isPortrait ? 860 : 900) * scale,
        stampHeight: (isPortrait ? 126 : 114) * scale,
        reveal: r,
        timeSec: timeSec,
        scale: scale,
        alpha: 0.96
    )
}

// MARK: - Persistent Theater Slide Frame (Zero-Lag Beat Cut + Full-Completeness Justified Gallery!)

func drawStagePhotosOnly(
    ctx: CGContext,
    imgs: [CGImage],
    cells: [MasonryCell],
    stageRect: CGRect,
    slideProg: CGFloat,
    impactScale: CGFloat,
    zoom: CGFloat,
    scale: CGFloat,
    alpha: CGFloat
) {
    if imgs.isEmpty || alpha <= 0.005 { return }
    ctx.saveGState()
    let stageClip = CGPath(roundedRect: stageRect, cornerWidth: 9 * scale, cornerHeight: 9 * scale, transform: nil)
    ctx.addPath(stageClip)
    shapeRasterLock.withLock { ctx.clip() }
    ctx.setAlpha(alpha)

    // Fold beat-punch settle into internal photo zoom (NOT stage-wide scale!) so photo cell gold borders stay 100% stationary & pixel-locked!
    let effectiveZoom = zoom * impactScale
    let cellRadius: CGFloat = imgs.count > 14 ? 4.5 : (imgs.count > 8 ? 5.5 : 7.0)

    for (i, img) in imgs.enumerated() {
        let r = cells[i].rect
        let imgAsp = CGFloat(img.width) / max(1, CGFloat(img.height))
        let boxAsp = r.width / max(1, r.height)
        let ratioMismatch = imgAsp / max(0.01, boxAsp)
        // Whenever an extreme scrolling screenshot or panorama differs >9% from cell aspect, fit 100% of it!
        let useFit = (ratioMismatch < 0.91 || ratioMismatch > 1.10)

        let panX: CGFloat = (i % 2 == 0) ? (slideProg - 0.5) * 0.5 : (0.5 - slideProg) * 0.5
        let panY: CGFloat = (i % 3 == 0) ? (slideProg - 0.5) * 0.35 : 0.0
        drawPhotoCell(ctx: ctx, img: img, rect: r, zoom: effectiveZoom, panX: panX, panY: panY, scale: scale, fitMode: useFit, cornerRadius: cellRadius)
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
    ambientBg: CGImage?,
    cells: [MasonryCell],
    contentOverlay: CGImage?,
    slideProg: CGFloat,
    elapsedSec: Double,
    continuousCursor: CGFloat,
    timeSec: Double,
    edgeCurtainFade: CGFloat,
    beatFlash: CGFloat,
    lyric: StageLyric?,
    layout M: LayoutMetrics,
    cache: RenderStaticCache
) {
    let slide = allSlides[currentIndex]
    let scale = min(w, h) / 1080.0
    let fullRect = CGRect(x: 0, y: 0, width: w, height: h)

    // Razor-sharp beat-locked impact settle (0 -> 1 over 0.15s; 100% photo visibility on Frame 0 so ZERO lag!)
    let settleDur = 0.15
    let rawSettle = CGFloat(min(1.0, max(0.0, elapsedSec / settleDur)))
    let settleEase = 1.0 - pow(1.0 - rawSettle, 3.0)

    let fxDur = min(0.28, max(0.14, (slide.end_time - slide.start_time) * 0.35))
    let rawFx = CGFloat(min(1.0, max(0.0, elapsedSec / fxDur)))
    let fxEase = rawFx * rawFx * (3.0 - 2.0 * rawFx)

    // 1. Pre-baked Solid Persistent Abyssal Masquerade Backdrop (fast .copy blit over recycled buffer!)
    if let bg = cache.slideBackdrop {
        ctx.saveGState()
        ctx.setBlendMode(.copy)
        ctx.draw(bg, in: fullRect)
        ctx.restoreGState()
    } else {
        drawLinearGradient(
            ctx: ctx,
            rect: fullRect,
            colors: [AMColors.voidBg, AMColors.obsidian, AMColors.bg],
            start: CGPoint(x: 0, y: 0),
            end: CGPoint(x: w, y: h)
        )
    }

    // Strictly clip ALL stage visuals, lights, glows, gears, nebulas & petals INSIDE the INNER gothic border
    // so BOTH the outer obsidian matte AND the 8px double-border gold groove remain 100% calm with ZERO gold flicker!
    let innerStageClip = M.outerFrame.insetBy(dx: 8.5 * scale, dy: 8.5 * scale)
    ctx.saveGState()
    shapeRasterLock.withLock { ctx.clip(to: innerStageClip) }

    if let first = ambientBg ?? imgs.first {
        let iw = CGFloat(first.width)
        let ih = CGFloat(first.height)
        let s = max(w / iw, h / ih) * 1.1
        ctx.saveGState()
        ctx.setAlpha(0.13)
        ctx.interpolationQuality = .low
        ctx.draw(first, in: CGRect(x: (w - iw * s) / 2, y: (h - ih * s) / 2, width: iw * s, height: ih * s))
        ctx.restoreGState()
    } else {
        drawRadialGlow(ctx: ctx, center: CGPoint(x: w * 0.5, y: h * 0.56), radius: w * 0.46, color: AMColors.velvet, maxAlpha: 0.34)
    }

    let eBoost = CGFloat(min(1.0, slide.energy * 2.2))
    drawStageDownlights(ctx: ctx, w: w, h: h, timeSec: timeSec, energy: eBoost, beatFlash: beatFlash * 0.25)
    drawRadialGlow(ctx: ctx, center: CGPoint(x: w * 0.14, y: h * 0.88), radius: w * 0.55, color: AMColors.crimson, maxAlpha: 0.16 + 0.12 * eBoost + 0.06 * beatFlash)
    drawRadialGlow(ctx: ctx, center: CGPoint(x: w * 0.86, y: h * 0.20), radius: w * 0.50, color: AMColors.violet, maxAlpha: 0.14 + 0.10 * eBoost)

    lyric?.drawBackdrop(in: ctx, rect: M.projectionRect, time: timeSec)

    // Rotating Ave Mujica Celestial Rose-Windows & Crescent Moon (constant smooth velocity, steady subtle glow!)
    let gearAngle = CGFloat(timeSec * 0.22)
    drawClockworkGear(
        ctx: ctx,
        center: CGPoint(x: M.panelRect.maxX - 36 * scale, y: M.panelRect.maxY - 40 * scale),
        radius: 175 * scale,
        teeth: 24,
        rotation: gearAngle,
        color: AMColors.gold,
        alpha: 0.15,
        scale: scale
    )
    drawClockworkGear(
        ctx: ctx,
        center: CGPoint(x: M.stageRect.minX + 40 * scale, y: M.stageRect.minY + 45 * scale),
        radius: 140 * scale,
        teeth: 20,
        rotation: -gearAngle * 1.3,
        color: AMColors.crimsonLit,
        alpha: 0.16,
        scale: scale
    )
    if imgs.isEmpty {
        drawClockworkGear(ctx: ctx, center: CGPoint(x: w * 0.5, y: h * 0.54), radius: min(w, h) * 0.36, teeth: 28, rotation: gearAngle * 0.7, color: AMColors.goldBright, alpha: 0.13, scale: scale)
    }
    drawCrescentMoon(ctx: ctx, center: CGPoint(x: w - 68 * scale, y: h - 66 * scale), radius: 22 * scale, tilt: -0.4, alpha: 0.62, scale: scale)

    // 2. Persistent Right Playbill Panel Backdrop & Stage Gallery Mat (steady dignified antique-gold borders — ZERO cut strobe!)
    let stageRect = M.stageRect
    if !imgs.isEmpty {
        let srr = CGPath(roundedRect: stageRect, cornerWidth: 9 * scale, cornerHeight: 9 * scale, transform: nil)
        ctx.saveGState()
        ctx.addPath(srr)
        ctx.setFillColor(AMColors.withAlpha(AMColors.obsidian, 0.52))
        shapeRasterLock.withLock { ctx.fillPath() }
        ctx.addPath(srr)
        ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.28))
        ctx.setLineWidth(1.0 * scale)
        shapeRasterLock.withLock { ctx.strokePath() }
        ctx.restoreGState()

        let panelRect = M.panelRect
        let prr = CGPath(roundedRect: panelRect, cornerWidth: 10 * scale, cornerHeight: 10 * scale, transform: nil)
        ctx.saveGState()
        ctx.addPath(prr)
        ctx.setFillColor(AMColors.surface)
        shapeRasterLock.withLock { ctx.fillPath() }
        ctx.addPath(prr)
        ctx.setStrokeColor(AMColors.withAlpha(AMColors.gold, 0.48))
        ctx.setLineWidth(1.25 * scale)
        shapeRasterLock.withLock { ctx.strokePath() }
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(prr)
        shapeRasterLock.withLock { ctx.clip() }
        drawClockworkGear(ctx: ctx, center: CGPoint(x: panelRect.maxX - 24 * scale, y: panelRect.minY + 28 * scale), radius: 84 * scale, teeth: 16, rotation: -gearAngle * 1.5, color: AMColors.gold, alpha: 0.11, scale: scale)
        ctx.restoreGState()

        ctx.setFillColor(AMColors.crimsonLit)
        shapeRasterLock.withLock { ctx.fill(CGRect(x: panelRect.minX, y: panelRect.minY + 18 * scale, width: 4.0 * scale, height: panelRect.height - 36 * scale)) }
    }

    let punchAmp: CGFloat = (slide.is_drop == true) ? 0.032 : (slide.energy >= 0.24 ? 0.021 : 0.013)
    let impactScale = 1.0 + punchAmp * (1.0 - settleEase)
    let zoom = 1.0 + (imgs.count <= 2 ? 0.028 : 0.022) * slideProg

    drawStagePhotosOnly(
        ctx: ctx,
        imgs: imgs,
        cells: cells,
        stageRect: stageRect,
        slideProg: slideProg,
        impactScale: impactScale,
        zoom: zoom,
        scale: scale,
        alpha: 1.0
    )

    // 4. Expressive Ave Mujica Drop Shockwave & Diagonal Crimson-Gold Light Slash!
    if (slide.is_drop == true || slide.month_changed == true) && rawFx < 1.0 {
        let targetBox = imgs.isEmpty ? M.literaryCardRect : stageRect
        let sweepX = targetBox.minX + (targetBox.width + 220 * scale) * fxEase - 110 * scale
        let beamW = 160 * scale
        let sweepAlpha = (1.0 - rawFx) * (slide.is_drop == true ? 0.45 : 0.28)
        let beamRect = CGRect(x: sweepX - beamW / 2, y: targetBox.minY, width: beamW, height: targetBox.height)
        ctx.saveGState()
        shapeRasterLock.withLock { ctx.clip(to: targetBox) }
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

        if slide.is_drop == true {
            let ringR = min(targetBox.width, targetBox.height) * (0.15 + 0.55 * fxEase)
            ctx.saveGState()
            shapeRasterLock.withLock { ctx.clip(to: targetBox) }
            ctx.setStrokeColor(AMColors.withAlpha(AMColors.goldBright, (1.0 - rawFx) * 0.55))
            ctx.setLineWidth(2.4 * scale)
            shapeRasterLock.withLock { ctx.strokeEllipse(in: CGRect(x: targetBox.midX - ringR, y: targetBox.midY - ringR, width: ringR * 2, height: ringR * 2)) }
            ctx.restoreGState()
        }
    }

    // (Removed jarring 4-6.5px goldBright beatFlash rim strobe so stage & playbill borders stay calm and steady!)

    // 5. Instant Playbill text settle (visible immediately on Frame 0, zero ghost lag!)
    if let ov = contentOverlay {
        ctx.saveGState()
        ctx.setAlpha(0.84 + 0.16 * settleEase)
        let textLiftY = (1.0 - settleEase) * (-4.5 * scale)
        ctx.draw(ov, in: CGRect(x: 0, y: textLiftY, width: w, height: h))
        ctx.restoreGState()
    }

    // 6. Floating Rose Petals & Stardust (still clipped inside M.outerFrame!)
    drawRosePetalsAndStardust(ctx: ctx, w: w, h: h, timeSec: timeSec, energy: eBoost, alpha: 0.92)

    // 7. Always-Solid Continuous Scrolling Date Timeline Rail & Foreground Karaoke Lyric
    drawContinuousTimelineRail(
        ctx: ctx,
        rect: M.timelineRect,
        allSlides: allSlides,
        currentIndex: currentIndex,
        continuousCursor: continuousCursor,
        beatFlash: beatFlash,
        scale: scale,
        cache: cache
    )
    lyric?.draw(in: ctx, rect: M.lyricRect, time: timeSec, opacity: 1.0)

    ctx.restoreGState()

    // Crisp Pre-baked Outer Gothic Masquerade Frame cleanly ON TOP of the clipped stage!
    if let frameImg = cache.slideOuterFrame {
        ctx.draw(frameImg, in: fullRect)
    }

    // Smooth fade only on the very first slide's entrance from intro curtain & very last slide's exit to outro curtain!
    if edgeCurtainFade < 0.999 {
        ctx.setFillColor(AMColors.withAlpha(AMColors.voidBg, 1.0 - edgeCurtainFade))
        shapeRasterLock.withLock { ctx.fill(fullRect) }
    }
}

func mixAudio(videoUrl: URL, audioUrl: URL, finalUrl: URL, offsetSec: Double = 0.0, maxDurationSec: Double? = nil) -> Bool {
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
    // Align song end strictly to the end of the last day (bgm_end), leaving the ending curtain & credits 100% silent!
    let targetAudioDur: CMTime
    if let maxD = maxDurationSec, maxD > 0.2 {
        targetAudioDur = CMTimeMinimum(vDur, CMTimeMakeWithSeconds(maxD, preferredTimescale: 600))
    } else {
        targetAudioDur = vDur
    }

    do {
        try compV.insertTimeRange(CMTimeRange(start: .zero, duration: vDur), of: vTrack, at: .zero)
        var cursor = CMTime.zero
        var startInAudio = offsetSec > 0.01 ? CMTimeMakeWithSeconds(min(offsetSec, max(0, aDur.seconds - 1.0)), preferredTimescale: 600) : CMTime.zero
        while cursor < targetAudioDur {
            let remaining = CMTimeSubtract(targetAudioDur, cursor)
            let avail = CMTimeSubtract(aDur, startInAudio)
            let segDur = CMTimeMinimum(avail, remaining)
            if segDur.seconds <= 0.05 { break }
            try compA.insertTimeRange(CMTimeRange(start: startInAudio, duration: segDur), of: aTrack, at: cursor)
            cursor = CMTimeAdd(cursor, segDur)
            startInAudio = CMTime.zero
        }
    } catch {
        return false
    }

    let audioMix = AVMutableAudioMix()
    let params = AVMutableAudioMixInputParameters(track: compA)
    if offsetSec > 0.01 {
        let fadeInEnd = CMTimeMakeWithSeconds(min(0.45, targetAudioDur.seconds * 0.15), preferredTimescale: 600)
        params.setVolumeRamp(fromStartVolume: 0.0, toEndVolume: 0.90, timeRange: CMTimeRange(start: .zero, end: fadeInEnd))
    }
    let fadeOutDur = offsetSec > 0.01 ? min(1.0, targetAudioDur.seconds * 0.15) : 0.65
    let fadeStart = CMTimeMakeWithSeconds(max(0, targetAudioDur.seconds - fadeOutDur), preferredTimescale: 600)
    params.setVolumeRamp(fromStartVolume: 0.90, toEndVolume: 0.0, timeRange: CMTimeRange(start: fadeStart, end: targetAudioDur))
    audioMix.inputParameters = [params]

    try? FileManager.default.removeItem(at: finalUrl)

    // Zero-reencode bit-exact HEVC video passthrough + fade-ramped AAC audio muxer (fast-start MP4!)
    guard let reader = try? AVAssetReader(asset: comp),
          let muxWriter = try? AVAssetWriter(outputURL: finalUrl, fileType: .mp4) else {
        return false
    }
    muxWriter.shouldOptimizeForNetworkUse = true

    let vReaderOut = AVAssetReaderTrackOutput(track: compV, outputSettings: nil)
    vReaderOut.alwaysCopiesSampleData = false
    guard reader.canAdd(vReaderOut) else { return false }
    reader.add(vReaderOut)

    let pcmSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false
    ]
    let aReaderOut = AVAssetReaderAudioMixOutput(audioTracks: [compA], audioSettings: pcmSettings)
    aReaderOut.audioMix = audioMix
    aReaderOut.alwaysCopiesSampleData = false
    guard reader.canAdd(aReaderOut) else { return false }
    reader.add(aReaderOut)

    let vFormatHint = vTrack.formatDescriptions.first.map { $0 as! CMFormatDescription }
    let vWriterIn = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: vFormatHint)
    vWriterIn.expectsMediaDataInRealTime = false
    vWriterIn.transform = vTrack.preferredTransform

    let aacSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: 44100,
        AVNumberOfChannelsKey: 2,
        AVEncoderBitRateKey: 128_000
    ]
    let aWriterIn = AVAssetWriterInput(mediaType: .audio, outputSettings: aacSettings)
    aWriterIn.expectsMediaDataInRealTime = false

    guard muxWriter.canAdd(vWriterIn), muxWriter.canAdd(aWriterIn) else { return false }
    muxWriter.add(vWriterIn)
    muxWriter.add(aWriterIn)

    guard reader.startReading(), muxWriter.startWriting() else { return false }
    muxWriter.startSession(atSourceTime: .zero)

    let group = DispatchGroup()
    let vQueue = DispatchQueue(label: "annual.mux.video")
    let aQueue = DispatchQueue(label: "annual.mux.audio")

    group.enter()
    vWriterIn.requestMediaDataWhenReady(on: vQueue) {
        while vWriterIn.isReadyForMoreMediaData {
            if let sample = vReaderOut.copyNextSampleBuffer() {
                if !vWriterIn.append(sample) {
                    vWriterIn.markAsFinished()
                    group.leave()
                    return
                }
            } else {
                vWriterIn.markAsFinished()
                group.leave()
                return
            }
        }
    }

    group.enter()
    aWriterIn.requestMediaDataWhenReady(on: aQueue) {
        while aWriterIn.isReadyForMoreMediaData {
            if let sample = aReaderOut.copyNextSampleBuffer() {
                if !aWriterIn.append(sample) {
                    aWriterIn.markAsFinished()
                    group.leave()
                    return
                }
            } else {
                aWriterIn.markAsFinished()
                group.leave()
                return
            }
        }
    }

    group.wait()
    let finishSema = DispatchSemaphore(value: 0)
    muxWriter.finishWriting { finishSema.signal() }
    finishSema.wait()
    return muxWriter.status == .completed && reader.status != .failed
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

writer.shouldOptimizeForNetworkUse = true

// Apple Silicon Hardware HEVC (hvc1, 8-bit Main Profile) + Constant-Quality VBR (0.72) + 4s GOP + strictly monotonic PTS==DTS (no B-frame negative-ctts player glitches!)
let videoSettings: [String: Any] = [
    AVVideoCodecKey: AVVideoCodecType.hevc,
    AVVideoWidthKey: W,
    AVVideoHeightKey: H,
    AVVideoCompressionPropertiesKey: [
        AVVideoQualityKey: 0.72,
        AVVideoMaxKeyFrameIntervalKey: Int(FPS) * 4,
        AVVideoAllowFrameReorderingKey: false,
        AVVideoExpectedSourceFrameRateKey: Int(FPS),
        AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main_AutoLevel as String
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

// Eagerly initialize global pre-baked radial glow & rose-window sprite banks before parallel worker threads launch
let _ = prebakedGlowSprites
let _ = prebakedRoseWindowSprites

let globalScale = min(CGFloat(W), CGFloat(H)) / 1080.0
let lyrics = (hasBGM ? cfg.lyrics ?? [] : []).map { StageLyric($0, width: CGFloat(W), scale: globalScale) }
let layoutM = computeLayoutMetrics(w: CGFloat(W), h: CGFloat(H), hasLyrics: !lyrics.isEmpty)
var frameIdx: Int64 = 0
let avatarImg = (cfg.avatar_path?.isEmpty == false) ? loadCGImage(path: cfg.avatar_path!, maxPx: 256) : nil
let introGifAnim = FrameAnimation.load(path: cfg.intro_gif_path)
let emblemImg = (cfg.emblem_path?.isEmpty == false) ? loadCGImage(path: cfg.emblem_path!, maxPx: 1200) : nil
let coverBgImg = (cfg.cover_bg_path?.isEmpty == false) ? loadCGImage(path: cfg.cover_bg_path!, maxPx: 1920) : nil
let outroBgImg = (cfg.outro_bg_path?.isEmpty == false) ? loadCGImage(path: cfg.outro_bg_path!, maxPx: 1920) : nil
let footprintMapImg = (cfg.footprint_map_path?.isEmpty == false) ? loadCGImage(path: cfg.footprint_map_path!, maxPx: 2200) : nil
let introStampImgs = (cfg.intro_stamps ?? []).compactMap { loadCGImage(path: $0, maxPx: 300) }.map { bakeShadowedStamp($0) }
let outroStampImgs = (cfg.outro_stamps ?? []).compactMap { loadCGImage(path: $0, maxPx: 300) }.map { bakeShadowedStamp($0) }

// Pre-bake ALL static backdrops, outer gothic frames, cover/story/ending typography plates, and timeline date plates ONCE!
let staticCache = RenderStaticCache.build(
    w: W,
    h: H,
    layout: layoutM,
    allSlides: cfg.slides,
    cfg: cfg,
    emblem: emblemImg,
    outroBg: outroBgImg,
    footprintMap: footprintMapImg
)

// Lock-free O(log N) binary search for active lyric cue (100% safe for parallel worker threads)
func lyricAt(time: Double) -> StageLyric? {
    var lo = 0
    var hi = lyrics.count - 1
    while lo <= hi {
        let mid = (lo + hi) >> 1
        let cue = lyrics[mid].cue
        if time < cue.start {
            hi = mid - 1
        } else if time >= cue.end {
            lo = mid + 1
        } else {
            return lyrics[mid]
        }
    }
    return nil
}

// Per-slide prepared assets (decoded + pre-scaled once to exact cell size + low-res ambient bg + playbill text overlay)
struct PreparedSlide {
    let imgs: [CGImage]
    let ambientBg: CGImage?
    let cells: [MasonryCell]
    let contentOverlay: CGImage?
}

func prepareSlide(_ slide: SlideInput) -> PreparedSlide {
    let count = slide.images.count
    let maxThumbPx = count <= 1 ? 1600 : (count <= 2 ? 1200 : (count <= 6 ? 880 : (count <= 14 ? 640 : 480)))
    var rawImgs: [CGImage] = []
    if count >= 4 {
        var slots = [CGImage?](repeating: nil, count: count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: count) { i in
            autoreleasepool {
                if let img = loadCGImage(path: slide.images[i], maxPx: maxThumbPx) {
                    lock.lock()
                    slots[i] = img
                    lock.unlock()
                }
            }
        }
        rawImgs = slots.compactMap { $0 }
    } else {
        rawImgs = slide.images.compactMap { loadCGImage(path: $0, maxPx: maxThumbPx) }
    }

    let gridGap: CGFloat = rawImgs.count > 14 ? 5.5 * globalScale : (rawImgs.count >= 5 ? 7.0 * globalScale : 9.0 * globalScale)
    let cells = computeWaterfallOrBentoCells(images: rawImgs, stage: layoutM.stageRect, gap: gridGap)

    var scaledImgs = rawImgs
    if !rawImgs.isEmpty {
        let n = rawImgs.count
        var outSlots = [CGImage?](repeating: nil, count: n)
        let lock = NSLock()
        let scaleWorker: (Int) -> Void = { i in
            autoreleasepool {
                let img = rawImgs[i]
                let r = cells[i].rect
                let iw = CGFloat(img.width)
                let ih = CGFloat(img.height)
                let imgAsp = iw / max(1, ih)
                let boxAsp = r.width / max(1, r.height)
                let ratioMismatch = imgAsp / max(0.01, boxAsp)
                let useFit = (ratioMismatch < 0.91 || ratioMismatch > 1.10)
                let s: CGFloat
                if useFit {
                    let fitS = min(r.width / max(1, iw), r.height / max(1, ih)) * 1.18
                    let minAmbientS = min(280.0 / max(1, min(iw, ih)), 1200.0 / max(1, max(iw, ih)))
                    s = min(1.0, max(fitS, minAmbientS))
                } else {
                    s = min(1.0, max(r.width / max(1, iw), r.height / max(1, ih)) * 1.08)
                }
                let tw = max(8, Int(round(iw * s)))
                let th = max(8, Int(round(ih * s)))
                let res = prescaleCGImage(img, targetW: tw, targetH: th)
                lock.lock()
                outSlots[i] = res
                lock.unlock()
            }
        }
        if n >= 4 {
            DispatchQueue.concurrentPerform(iterations: n, execute: scaleWorker)
        } else {
            for i in 0..<n { scaleWorker(i) }
        }
        scaledImgs = outSlots.enumerated().map { $0.element ?? rawImgs[$0.offset] }
    }

    var ambientBg: CGImage? = nil
    if let first = scaledImgs.first {
        let iw = CGFloat(first.width)
        let ih = CGFloat(first.height)
        let s = min(1.0, 384.0 / max(1, max(iw, ih)))
        ambientBg = prescaleCGImage(first, targetW: max(8, Int(round(iw * s))), targetH: max(8, Int(round(ih * s))))
    }

    let overlay = buildPlaybillContentOverlay(w: W, h: H, slide: slide, layout: layoutM, emblem: emblemImg)
    return PreparedSlide(imgs: scaledImgs, ambientBg: ambientBg, cells: cells, contentOverlay: overlay)
}

// Asynchronous 2-slide background prefetcher (overlaps external HDD photo decoding + playbill overlay prep with rendering!)
final class SlidePrefetcher {
    private let slides: [SlideInput]
    private let lookahead: Int
    private let cond = NSCondition()
    private var cache: [Int: PreparedSlide] = [:]
    private var nextToEnqueue = 0
    private var consumedUpTo = -1
    private let queue = DispatchQueue(label: "annual.slide.prefetch", qos: .userInitiated)

    init(slides: [SlideInput], lookahead: Int = 2) {
        self.slides = slides
        self.lookahead = lookahead
        scheduleMoreLocked()
    }

    private func scheduleMoreLocked() {
        while nextToEnqueue < slides.count && nextToEnqueue <= consumedUpTo + lookahead {
            let idx = nextToEnqueue
            nextToEnqueue += 1
            let slide = slides[idx]
            queue.async { [weak self] in
                autoreleasepool {
                    let prepared = prepareSlide(slide)
                    guard let self = self else { return }
                    self.cond.lock()
                    self.cache[idx] = prepared
                    self.cond.broadcast()
                    self.cond.unlock()
                }
            }
        }
    }

    func take(_ idx: Int) -> PreparedSlide {
        cond.lock()
        while cache[idx] == nil {
            cond.wait()
        }
        let result = cache.removeValue(forKey: idx)!
        consumedUpTo = max(consumedUpTo, idx)
        scheduleMoreLocked()
        cond.unlock()
        return result
    }
}

// M5 Multi-Core Double-Buffered Parallel Frame Renderer -> Serial Hardware H.264 VideoToolbox Encoder
let writerQueue = DispatchQueue(label: "annual.avassetwriter.serial", qos: .userInitiated)
let inFlightBatches = DispatchSemaphore(value: 3)
let fullCanvasRect = CGRect(x: 0, y: 0, width: CGFloat(W), height: CGFloat(H))

func renderFramesParallel(
    count: Int,
    batchSize: Int = 16,
    drawFrame: @escaping (Int, Int64, CGContext, StageLyric?) -> Void
) {
    guard count > 0, let pool = adaptor.pixelBufferPool else { return }
    var localOffset = 0
    while localOffset < count {
        let n = min(batchSize, count - localOffset)
        let batchLocalStart = localOffset
        let batchFrameStart = frameIdx
        frameIdx += Int64(n)
        localOffset += n

        inFlightBatches.wait()
        var buffers = [CVPixelBuffer?](repeating: nil, count: n)
        for i in 0..<n {
            var pb: CVPixelBuffer?
            if CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb) == kCVReturnSuccess {
                buffers[i] = pb
            }
        }

        DispatchQueue.concurrentPerform(iterations: n) { i in
            autoreleasepool {
                guard let pixelBuffer = buffers[i] else { return }
                let absFrame = batchFrameStart + Int64(i)
                let localIdx = batchLocalStart + i
                CVPixelBufferLockBaseAddress(pixelBuffer, [])
                if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
                    let bpr = CVPixelBufferGetBytesPerRow(pixelBuffer)
                    if let ctx = CGContext(data: base, width: W, height: H, bitsPerComponent: 8, bytesPerRow: bpr, space: cs, bitmapInfo: bgraBitmapInfo) {
                        let tSec = Double(absFrame) / Double(FPS)
                        let lyr = lyricAt(time: tSec)
                        drawFrame(localIdx, absFrame, ctx, lyr)
                    }
                }
                CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
            }
        }

        writerQueue.async {
            for i in 0..<n {
                guard let pixelBuffer = buffers[i] else { continue }
                while !writerInput.isReadyForMoreMediaData {
                    Thread.sleep(forTimeInterval: 0.001)
                }
                let pts = CMTime(value: batchFrameStart + Int64(i), timescale: FPS)
                adaptor.append(pixelBuffer, withPresentationTime: pts)
            }
            inFlightBatches.signal()
        }
    }
}

// Kick off background prefetch of Slide 0 & Slide 1 WHILE Intro renders in parallel!
let prefetcher = SlidePrefetcher(slides: cfg.slides, lookahead: 2)

// 1. Opening Video Cover (Frame 0 bright, NO black curtains!) -> Storybook Opening (GIF + Mujica-Framed Map + Cute Stamps)
let introEndFrame = max(1, Int(round(cfg.intro_end * Double(FPS))))
autoreleasepool {
    let paths = cfg.intro_band ?? []
    let clips = paths.count == 5 ? paths.compactMap { path in
        autoreleasepool { FrameAnimation.loadPerformance(path: path, duration: cfg.intro_end) }
    } : []
    renderFramesParallel(count: introEndFrame) { _, absFrame, ctx, _ in
        drawOpeningSequence(
            ctx: ctx,
            w: CGFloat(W),
            h: CGFloat(H),
            avatar: avatarImg,
            introGif: introGifAnim,
            band: clips.count == 5 ? clips : [],
            coverBg: coverBgImg,
            stamps: introStampImgs,
            timeSec: Double(absFrame) / Double(FPS),
            introEndSec: cfg.intro_end,
            cache: staticCache
        )
    }
}
print("PROGRESS 4")
fflush(stdout)

// 2. Beat-Locked Zero-Lag Slides with Continuous Scrolling Date Timeline & Exact-Aspect Justified Packing
let totalSlides = cfg.slides.count
var lastDaySnapshot: CGImage? = nil

for (idx, slide) in cfg.slides.enumerated() {
    autoreleasepool {
        let prepared = prefetcher.take(idx)
        let targetEndFrame = max(Int(frameIdx) + 1, Int(round(slide.end_time * Double(FPS))))
        let nFrames = targetEndFrame - Int(frameIdx)
        let slideStartFrame = frameIdx

        let dur = max(0.2, slide.end_time - slide.start_time)
        let scrollWindow = min(0.38, max(0.16, dur * 0.38))
        let flashFrames = max(1, Int((slide.is_drop == true ? 0.26 : 0.16) * Double(FPS)))
        let edgeFadeFrames = max(1, Int(0.28 * Double(FPS)))

        renderFramesParallel(count: nFrames) { f, absFrame, ctx, lyric in
            let prog = CGFloat(f) / CGFloat(max(1, nFrames - 1))
            let elapsed = Double(f) / Double(FPS)

            var edgeFade: CGFloat = 1.0
            if idx == 0 && f < edgeFadeFrames {
                edgeFade = 0.35 + 0.65 * CGFloat(f + 1) / CGFloat(edgeFadeFrames)
            }

            let scrollRaw = CGFloat(min(1.0, max(0.0, elapsed / scrollWindow)))
            let scrollEase = 1.0 - pow(1.0 - scrollRaw, 3.5)
            let continuousCursor: CGFloat = idx == 0
                ? (scrollEase * 0.0)
                : (CGFloat(idx - 1) + scrollEase)

            let flashRaw = f < flashFrames ? (1.0 - CGFloat(f) / CGFloat(flashFrames)) : 0.0
            let beatFlash = flashRaw * flashRaw * CGFloat(slide.impact)
            let tSec = Double(absFrame) / Double(FPS)

            drawMasqueradeSlideFrame(
                ctx: ctx,
                w: CGFloat(W),
                h: CGFloat(H),
                allSlides: cfg.slides,
                currentIndex: idx,
                imgs: prepared.imgs,
                ambientBg: prepared.ambientBg,
                cells: prepared.cells,
                contentOverlay: prepared.contentOverlay,
                slideProg: prog,
                elapsedSec: elapsed,
                continuousCursor: continuousCursor,
                timeSec: tSec,
                edgeCurtainFade: edgeFade,
                beatFlash: beatFlash,
                lyric: lyric,
                layout: layoutM,
                cache: staticCache
            )
        }

        // Capture final frame of the last day so velvet drapes sweep smoothly CLOSED over it!
        if idx == totalSlides - 1 {
            let lastF = max(0, nFrames - 1)
            let elapsed = Double(lastF) / Double(FPS)
            let tSec = Double(slideStartFrame + Int64(lastF)) / Double(FPS)
            if let snapCtx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: bgraBitmapInfo) {
                snapCtx.setFillColor(AMColors.voidBg)
                shapeRasterLock.withLock { snapCtx.fill(fullCanvasRect) }
                drawMasqueradeSlideFrame(
                    ctx: snapCtx,
                    w: CGFloat(W),
                    h: CGFloat(H),
                    allSlides: cfg.slides,
                    currentIndex: idx,
                    imgs: prepared.imgs,
                    ambientBg: prepared.ambientBg,
                    cells: prepared.cells,
                    contentOverlay: prepared.contentOverlay,
                    slideProg: 1.0,
                    elapsedSec: elapsed,
                    continuousCursor: CGFloat(idx),
                    timeSec: tSec,
                    edgeCurtainFade: 1.0,
                    beatFlash: 0.0,
                    lyric: nil,
                    layout: layoutM,
                    cache: staticCache
                )
                lastDaySnapshot = snapCtx.makeImage()
            }
        }
    }

    if (idx + 1) % 5 == 0 || idx == totalSlides - 1 {
        let pct = 4 + Int(Double(idx + 1) / Double(max(1, totalSlides)) * 86.0)
        print("PROGRESS \(pct)")
        fflush(stdout)
    }
}

// 3. Post-Last-Day Velvet Curtain Close-and-Open Interlude -> Silent Lingering Ending Card (holds bright to the VERY LAST FRAME!)
let finalFrame = max(Int(frameIdx) + Int(4.0 * Double(FPS)), Int(round(cfg.total_duration * Double(FPS))))
let outroFrames = max(1, finalFrame - Int(frameIdx))

let closeEndSec = 0.68
let holdEndSec = 0.88
let openEndSec = 1.66
let snapForOutro = lastDaySnapshot

renderFramesParallel(count: outroFrames) { f, absFrame, ctx, _ in
    let elapsed = Double(f) / Double(FPS)
    let tSec = Double(absFrame) / Double(FPS)
    if elapsed < closeEndSec {
        if let snap = snapForOutro {
            ctx.saveGState()
            ctx.setBlendMode(.copy)
            ctx.draw(snap, in: fullCanvasRect)
            ctx.restoreGState()
        } else {
            ctx.setFillColor(AMColors.voidBg)
            shapeRasterLock.withLock { ctx.fill(fullCanvasRect) }
        }
        let p = CGFloat(elapsed / closeEndSec)
        let closeAmt = p * p * (3.0 - 2.0 * p)
        drawVelvetDrapes(ctx: ctx, w: CGFloat(W), h: CGFloat(H), closeAmount: closeAmt, scale: globalScale)
    } else if elapsed < holdEndSec {
        ctx.setFillColor(AMColors.voidBg)
        shapeRasterLock.withLock { ctx.fill(fullCanvasRect) }
        drawVelvetDrapes(ctx: ctx, w: CGFloat(W), h: CGFloat(H), closeAmount: 1.0, scale: globalScale)
    } else {
        let revealP = CGFloat(min(1.0, (elapsed - holdEndSec) / 1.35))
        drawEndingCard(
            ctx: ctx,
            w: CGFloat(W),
            h: CGFloat(H),
            outroBg: outroBgImg,
            stamps: outroStampImgs,
            timeSec: tSec,
            revealProgress: revealP,
            cache: staticCache
        )
        if elapsed < openEndSec {
            let p = CGFloat((elapsed - holdEndSec) / (openEndSec - holdEndSec))
            let closeAmt = 1.0 - (1.0 - pow(1.0 - p, 3.0))
            drawVelvetDrapes(ctx: ctx, w: CGFloat(W), h: CGFloat(H), closeAmount: closeAmt, scale: globalScale)
        }
    }
}

// Wait for all in-flight VideoToolbox hardware encoding batches to finish cleanly!
writerQueue.sync {}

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
    let ok = mixAudio(videoUrl: rawVideoUrl, audioUrl: URL(fileURLWithPath: bgm), finalUrl: outUrl, offsetSec: cfg.bgm_offset ?? 0.0, maxDurationSec: cfg.bgm_end ?? cfg.outro_start)
    try? FileManager.default.removeItem(at: rawVideoUrl)
    if !ok {
        fputs("Audio mix failed\n", stderr)
        exit(4)
    }
}

print("PROGRESS 100")
print("DONE \(cfg.output)")
fflush(stdout)
