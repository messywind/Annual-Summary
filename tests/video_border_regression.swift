import AVFoundation
import ImageIO

let renderer = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "tools/video_maker")
let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let photo = dir.appendingPathComponent("photo.png")

func makePhoto() {
    let ctx = CGContext(data: nil, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setFillColor(red: 0.2, green: 0.3, blue: 0.4, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: 160, height: 90))
    let png = CGImageDestinationCreateWithURL(photo as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(png, ctx.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(png))
}

func render(width: Int, height: Int, into output: URL) throws {
    let slide: [String: Any] = [
        "images": Array(repeating: photo.path, count: 4), "start_time": 0.5, "end_time": 3.0,
        "energy": 0.3, "impact": 0.5, "act": "ACT I", "date": "2026.01.01", "weekday": "",
        "location": "", "day_title": "Test", "summary": "", "part_label": ""
    ]
    let config: [String: Any] = [
        "width": width, "height": height, "fps": 30, "title": "Test", "subtitle": "", "stats_line": "",
        "output": output.path, "intro_end": 0.5, "outro_start": 3.0, "total_duration": 7.0, "slides": [slide]
    ]
    let job = dir.appendingPathComponent("job.json")
    try JSONSerialization.data(withJSONObject: config).write(to: job)
    let process = Process()
    process.executableURL = renderer
    process.arguments = [job.path]
    try process.run()
    process.waitUntilExit()
    precondition(process.terminationStatus == 0, "Renderer exited with \(process.terminationStatus)")
}

func dayFrames(_ url: URL) throws -> (AVAssetReader, AVAssetReaderTrackOutput) {
    let asset = AVURLAsset(url: url)
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: asset.tracks(withMediaType: .video)[0], outputSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    ])
    reader.timeRange = CMTimeRange(start: CMTime(value: 1, timescale: 1), duration: CMTime(value: 2, timescale: 1))
    reader.add(output)
    precondition(reader.startReading())
    return (reader, output)
}

func checkFrame(_ a: CVPixelBuffer, _ b: CVPixelBuffer, time: CMTime) throws {
    CVPixelBufferLockBaseAddress(a, .readOnly)
    CVPixelBufferLockBaseAddress(b, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(a, .readOnly); CVPixelBufferUnlockBaseAddress(b, .readOnly) }
    let width = CVPixelBufferGetWidthOfPlane(a, 0), height = CVPixelBufferGetHeightOfPlane(a, 0)
    let ap = CVPixelBufferGetBaseAddressOfPlane(a, 0)!.assumingMemoryBound(to: UInt8.self)
    let bp = CVPixelBufferGetBaseAddressOfPlane(b, 0)!.assumingMemoryBound(to: UInt8.self)
    var brightDifferences = 0
    for y in 0..<height {
        let rowA = ap + y * CVPixelBufferGetBytesPerRowOfPlane(a, 0)
        let rowB = bp + y * CVPixelBufferGetBytesPerRowOfPlane(b, 0)
        if memcmp(rowA, rowB, width) == 0 { continue }
        for x in 0..<width where abs(Int(rowA[x]) - Int(rowB[x])) > 32 { brightDifferences += 1 }
    }
    // Allow isolated codec rounding differences, not a visible cluster of single-frame flashes.
    if brightDifferences >= 16 {
        throw NSError(domain: "VideoBorderRegression", code: 1, userInfo: [NSLocalizedDescriptionKey:
            "\(brightDifferences) inconsistent bright pixels at \(time.seconds)s (\(width)x\(height))"])
    }
}

func checkExports(width: Int, height: Int) throws {
    let first = dir.appendingPathComponent("a-\(width).mp4"), second = dir.appendingPathComponent("b-\(width).mp4")
    try render(width: width, height: height, into: first)
    try render(width: width, height: height, into: second)
    let (readerA, outputA) = try dayFrames(first), (readerB, outputB) = try dayFrames(second)
    var count = 0
    while let a = outputA.copyNextSampleBuffer() {
        guard let b = outputB.copyNextSampleBuffer() else { fatalError("Missing frame in second export") }
        let time = CMSampleBufferGetPresentationTimeStamp(a)
        precondition(time == CMSampleBufferGetPresentationTimeStamp(b))
        try checkFrame(CMSampleBufferGetImageBuffer(a)!, CMSampleBufferGetImageBuffer(b)!, time: time)
        count += 1
    }
    precondition(outputB.copyNextSampleBuffer() == nil && readerA.status == .completed && readerB.status == .completed && count == 60)
    print("\(width)x\(height): \(count) corresponding frames passed")
}

do {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    makePhoto()
    try checkExports(width: 1920, height: 1080)
    try checkExports(width: 1080, height: 1920)
} catch {
    fputs("\(error.localizedDescription)\n", stderr)
    exit(1)
}
