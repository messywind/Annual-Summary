import Foundation
import ImageIO
import AVFoundation
import CoreGraphics
import UniformTypeIdentifiers

// Usage: thumb_gen <input_path> <output_jpg_path> [max_px]
let args = CommandLine.arguments
guard args.count >= 3 else {
    fputs("Usage: thumb_gen <input> <output.jpg> [max_px]\n", stderr)
    exit(1)
}
let inputPath = args[1]
let outputPath = args[2]
let maxPx = args.count >= 4 ? (Int(args[3]) ?? 480) : 480

let url = URL(fileURLWithPath: inputPath)
let ext = url.pathExtension.lowercased()
let videoExts: Set<String> = ["mov", "mp4", "m4v", "avi", "mkv", "3gp"]

var cgImage: CGImage? = nil

if videoExts.contains(ext) {
    let asset = AVURLAsset(url: url)
    let gen = AVAssetImageGenerator(asset: asset)
    gen.appliesPreferredTrackTransform = true
    gen.maximumSize = CGSize(width: maxPx, height: maxPx)
    let time = CMTime(seconds: 0.5, preferredTimescale: 600)
    cgImage = try? gen.copyCGImage(at: time, actualTime: nil)
    if cgImage == nil {
        cgImage = try? gen.copyCGImage(at: CMTime.zero, actualTime: nil)
    }
} else {
    if let src = CGImageSourceCreateWithURL(url as CFURL, nil) {
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPx,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        cgImage = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }
}

guard let img = cgImage else {
    fputs("Failed to decode: \(inputPath)\n", stderr)
    exit(2)
}

let outUrl = URL(fileURLWithPath: outputPath)
guard let dest = CGImageDestinationCreateWithURL(outUrl as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
    fputs("Failed to create destination: \(outputPath)\n", stderr)
    exit(3)
}
let props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.84]
CGImageDestinationAddImage(dest, img, props as CFDictionary)
if !CGImageDestinationFinalize(dest) {
    fputs("Failed to finalize JPEG\n", stderr)
    exit(4)
}
