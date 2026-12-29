import Foundation
import AVFoundation

// Decodes an audio file to mono Float32 PCM, computes 20ms frame RMS & bass/onset flux,
// detects exact BPM, phase-locked beats, and high-energy transient hits -> outputs JSON.
guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: beat_analyzer <audio_path>\n", stderr)
    exit(1)
}
let audioPath = CommandLine.arguments[1]
let url = URL(fileURLWithPath: audioPath)

guard let audioFile = try? AVAudioFile(forReading: url) else {
    fputs("Failed to open audio file\n", stderr)
    exit(2)
}

let format = audioFile.processingFormat
let sr = format.sampleRate
let totalFrames = AVAudioFrameCount(audioFile.length)
guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: totalFrames) else {
    fputs("Failed to allocate PCM buffer\n", stderr)
    exit(3)
}
try audioFile.read(into: buffer)

let frameCount = Int(buffer.frameLength)
let chCount = Int(format.channelCount)
let duration = Double(frameCount) / sr

// Downmix to mono
var mono = [Float](repeating: 0, count: frameCount)
if let chData = buffer.floatChannelData {
    for c in 0..<chCount {
        let ptr = chData[c]
        let inv = 1.0 / Float(chCount)
        for i in 0..<frameCount {
            mono[i] += ptr[i] * inv
        }
    }
}

// Compute energy & transient onset envelope at hop = 10ms (100 Hz)
let hop = Int(sr * 0.010)
let win = Int(sr * 0.025)
let numHops = max(1, (frameCount - win) / hop)
var rms = [Double](repeating: 0, count: numHops)
var lowRms = [Double](repeating: 0, count: numHops)

// Simple 1-pole low-pass filter (~180 Hz) for kick drum emphasis
let alpha = Float(1.0 - exp(-2.0 * Double.pi * 180.0 / sr))
var lp: Float = 0
var lowMono = [Float](repeating: 0, count: frameCount)
for i in 0..<frameCount {
    lp += alpha * (mono[i] - lp)
    lowMono[i] = lp
}

for h in 0..<numHops {
    let start = h * hop
    var s: Double = 0
    var ls: Double = 0
    for i in start..<(start + win) {
        let v = Double(mono[i])
        let lv = Double(lowMono[i])
        s += v * v
        ls += lv * lv
    }
    rms[h] = sqrt(s / Double(win))
    lowRms[h] = sqrt(ls / Double(win))
}

// Positive first-difference onset strength (weighted low + full)
var onset = [Double](repeating: 0, count: numHops)
for h in 2..<numHops {
    let dFull = max(0, rms[h] - rms[h - 1])
    let dLow = max(0, lowRms[h] - lowRms[h - 1])
    onset[h] = dFull * 0.45 + dLow * 0.55
}

// Smooth local mean energy (1.0s window) for section classification
var energy1s = [Double](repeating: 0, count: numHops)
var runSum: Double = 0
let w1s = 100
for h in 0..<numHops {
    runSum += rms[h]
    if h >= w1s { runSum -= rms[h - w1s] }
    energy1s[h] = runSum / Double(min(h + 1, w1s))
}

// Estimate tempo via autocorrelation of onset envelope in [115..200] BPM (lag = 30..52 hops @ 100Hz)
// Focus on energetic portion (25s..240s)
let acStart = min(numHops - 1, 2500)
let acEnd = min(numHops - 1, 24000)
var bestLag = 36
var bestScore: Double = -1
for lag in 30...55 {
    var score: Double = 0
    for h in acStart..<(acEnd - lag) {
        score += onset[h] * onset[h + lag]
    }
    if score > bestScore {
        bestScore = score
        bestLag = lag
    }
}
// Fine sub-hop period search using comb filter on onset envelope
var bestPeriodSec = Double(bestLag) * 0.010
var bestComb: Double = -1
var bestPhase: Double = 0
for pMs in stride(from: bestPeriodSec * 1000.0 - 15.0, through: bestPeriodSec * 1000.0 + 15.0, by: 0.5) {
    let pSec = pMs / 1000.0
    for phMs in stride(from: 0.0, to: pMs, by: 10.0) {
        let phSec = phMs / 1000.0
        var sum: Double = 0
        var t = 21.0 + phSec
        while t < duration - 25.0 {
            let idx = Int(round(t * 100.0))
            if idx >= 1 && idx < numHops - 1 {
                sum += max(onset[idx - 1], max(onset[idx], onset[idx + 1]))
            }
            t += pSec
        }
        if sum > bestComb {
            bestComb = sum
            bestPeriodSec = pSec
            bestPhase = phSec
        }
    }
}

let bpm = 60.0 / bestPeriodSec

// Generate phase-locked beat grid snapped slightly (±40ms) to local onset peak
var beats: [[String: Double]] = []
var t = bestPhase
while t < 21.0 { t += bestPeriodSec }
while t > bestPeriodSec { t -= bestPeriodSec }

var beatIdx = 0
while t < duration - 0.1 {
    let center = Int(round(t * 100.0))
    var bestIdx = center
    var bestVal = (center >= 0 && center < numHops) ? onset[center] : 0
    for off in -4...4 {
        let k = center + off
        if k >= 0 && k < numHops && onset[k] > bestVal * 1.15 {
            bestVal = onset[k]
            bestIdx = k
        }
    }
    let snappedT = Double(bestIdx) * 0.010
    let e = (bestIdx >= 0 && bestIdx < numHops) ? energy1s[bestIdx] : 0
    beats.append([
        "t": (snappedT * 1000.0).rounded() / 1000.0,
        "strength": (bestVal * 10000.0).rounded() / 10000.0,
        "energy": (e * 10000.0).rounded() / 10000.0,
        "idx": Double(beatIdx)
    ])
    t += bestPeriodSec
    beatIdx += 1
}

// Compute 1-second energy profile for section inspection
var profile: [[String: Double]] = []
for sec in 0..<Int(duration) {
    let idx = min(numHops - 1, sec * 100 + 50)
    profile.append([
        "sec": Double(sec),
        "energy": (energy1s[idx] * 1000.0).rounded() / 1000.0
    ])
}

let outObj: [String: Any] = [
    "duration": (duration * 1000.0).rounded() / 1000.0,
    "bpm": (bpm * 100.0).rounded() / 100.0,
    "beat_period": (bestPeriodSec * 10000.0).rounded() / 10000.0,
    "beat_count": beats.count,
    "beats": beats,
    "energy_profile": profile
]

if let data = try? JSONSerialization.data(withJSONObject: outObj),
   let s = String(data: data, encoding: .utf8) {
    print(s)
}
