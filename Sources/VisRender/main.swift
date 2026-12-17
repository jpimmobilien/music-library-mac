// Vorschau-Werkzeug des Music Visualizers (2.8.1): übersetzt die Shader, spielt einen synthetischen Song durch die
// echte Analyse und zeichnet alle fünf Themes außerhalb des Bildschirms – Einzelbilder an markanten Stellen,
// Bildstreifen für die Bewegung, kleine Fenstergröße, Kennzahlen und GPU-Zeiten. Läuft im Workflow „Visualizer“.
//
//   swift run -c release VisRender --out <Ordner> [--seconds 56] [--size 960x540]

import Foundation
import Metal
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import MLCore
import MLVisualizer

var outDir = "vis-out"
var seconds = 56.0
var width = 960, height = 540
var args = CommandLine.arguments.dropFirst()
while let a = args.first {
    args = args.dropFirst()
    switch a {
    case "--out": outDir = args.first ?? outDir; args = args.dropFirst()
    case "--seconds": seconds = Double(args.first ?? "") ?? seconds; args = args.dropFirst()
    case "--size":
        let parts = (args.first ?? "").split(separator: "x").compactMap { Int($0) }
        if parts.count == 2 { width = parts[0]; height = parts[1] }
        args = args.dropFirst()
    default: break
    }
}

func log(_ s: String) {
    print(s)
    fflush(stdout)
}

let fm = FileManager.default
try? fm.createDirectory(atPath: outDir, withIntermediateDirectories: true)
var report: [String] = []
func note(_ s: String) {
    log(s)
    report.append(s)
}

guard let renderer = VisualizerRenderer.shared else {
    note("[Visualizer] kein Metal-Gerät")
    try? report.joined(separator: "\n").write(toFile: outDir + "/bericht.txt", atomically: true, encoding: .utf8)
    exit(2)
}
note("[Visualizer] Gerät: \(renderer.device.name) · Apple-GPU \(renderer.isAppleGPU)")
let t0 = Date()
if let error = renderer.prepareSynchronously() {
    note("[Visualizer] SHADER-FEHLER:\n\(error)")
    try? report.joined(separator: "\n").write(toFile: outDir + "/bericht.txt", atomically: true, encoding: .utf8)
    exit(1)
}
note(String(format: "[Visualizer] Shader übersetzt in %.2f s", Date().timeIntervalSince(t0)))

// Song durch die echte Analyse
let t1 = Date()
let fps = 60.0
let frames = VisualizerMusicSim.uniforms(seconds: seconds, fps: fps)
note(String(format: "[Visualizer] Song analysiert: %d Bilder in %.1f s", frames.count, Date().timeIntervalSince(t1)))
for t in stride(from: 2.0, to: seconds, by: 4.0) {
    let u = frames[min(Int(t * fps), frames.count - 1)]
    note(String(format: "  %5.1f s %-10@ Bass %.2f/%.2f Mitten %.2f/%.2f Höhen %.2f/%.2f Impuls %.2f Szene %.2f Energie langsam %.2f",
                t, VisualizerMusicSim.section(at: t) as NSString, u.b.x, u.d.x, u.b.y, u.d.y, u.b.z, u.d.z, u.c.x, u.d.w, u.e.x))
}

func save(_ image: CGImage, _ name: String) {
    let url = URL(fileURLWithPath: outDir).appendingPathComponent(name)
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}

func pixels(_ image: CGImage) -> [UInt8] {
    var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let ctx = CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return data
}

func stats(_ p: [UInt8]) -> (mean: Double, spread: Double) {
    var sum = 0.0, sq = 0.0, n = 0.0
    for i in stride(from: 0, to: p.count, by: 4) {
        let l = 0.2126 * Double(p[i]) + 0.7152 * Double(p[i + 1]) + 0.0722 * Double(p[i + 2])
        sum += l; sq += l * l; n += 1
    }
    let m = sum / n
    return (m, max(0, sq / n - m * m).squareRoot())
}

func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
    var d = 0.0
    for i in 0..<min(a.count, b.count) where i % 4 != 3 { d += abs(Double(a[i]) - Double(b[i])) }
    return d / Double(a.count / 4 * 3)
}

func sheet(_ images: [CGImage], columns: Int, scale: Double) -> CGImage? {
    guard let first = images.first else { return nil }
    let w = Int(Double(first.width) * scale), h = Int(Double(first.height) * scale)
    let rows = (images.count + columns - 1) / columns
    let gap = 6
    let W = columns * w + (columns + 1) * gap, H = rows * h + (rows + 1) * gap
    guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.setFillColor(CGColor(gray: 0.5, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
    ctx.interpolationQuality = .high
    for (i, img) in images.enumerated() {
        let c = i % columns, r = i / columns
        let x = gap + c * (w + gap)
        let y = H - (gap + (r + 1) * h + r * gap)
        ctx.draw(img, in: CGRect(x: x, y: y, width: w, height: h))
    }
    return ctx.makeImage()
}

// Markante Zeitpunkte: ruhig, Aufbau, Drop (mit und ohne Impuls), Breakdown, Drop 2
let marks: [Double] = [5, 12, 16.5, 19.0, 19.24, 23, 27.6, 31, 37, 40.5, 44, 47.5, 51, 54]
let stripStart = 22.0          // Bildstreifen im Drop: 8 Bilder im Abstand von 0,1 s
let stripFrames = (0..<8).map { Int((stripStart + Double($0) * 0.1) * fps) }
var sheetsByTheme: [VisualizerTheme: [CGImage]] = [:]
var markImages: [VisualizerTheme: [[UInt8]]] = [:]

for theme in VisualizerTheme.allCases {
    let slug = theme.rawValue.lowercased().replacingOccurrences(of: "_", with: "-")
    let markFrames = Set(marks.map { Int($0 * fps) })
    let wanted = markFrames.union(stripFrames)
    let total = min(frames.count, Int(seconds * fps))
    let tr = Date()
    let shots = renderer.renderSequence(theme: theme, width: width, height: height, count: total, frame: { i in
        var u = frames[i]
        u.a.w = 1
        u.tint = SIMD4(0.83, 0.34, 0.44, 1)
        return u
    }, capture: { wanted.contains($0) })
    let elapsed = Date().timeIntervalSince(tr)
    var markShots: [CGImage] = []
    var stripShots: [CGImage] = []
    var markPixels: [[UInt8]] = []
    for (i, img) in shots {
        if markFrames.contains(i) {
            markShots.append(img)
            markPixels.append(pixels(img))
            save(img, String(format: "%@-%05.1fs.png", slug, Double(i) / fps))
        }
        if stripFrames.contains(i) { stripShots.append(img) }
    }
    sheetsByTheme[theme] = markShots
    markImages[theme] = markPixels
    if let s = sheet(markShots, columns: 4, scale: 0.5) { save(s, "\(slug)-uebersicht.png") }
    if let s = sheet(stripShots, columns: 4, scale: 0.5) { save(s, "\(slug)-bewegung.png") }
    // Kennzahlen
    let st = markPixels.map(stats)
    var motion: [Double] = []
    let stripPixels = stripShots.map(pixels)
    for k in 1..<max(stripPixels.count, 1) { motion.append(difference(stripPixels[k - 1], stripPixels[k])) }
    let calm = markPixels.first.map(stats)
    note(String(format: "[Visualizer] %@: %d Bilder in %.1f s · Helligkeit %.0f–%.0f · Streuung %.0f–%.0f · Bewegung je 0,1 s im Drop %.1f (min %.1f) · ruhig Helligkeit %.0f",
                theme.label as NSString, total, elapsed,
                st.map(\.mean).min() ?? 0, st.map(\.mean).max() ?? 0,
                st.map(\.spread).min() ?? 0, st.map(\.spread).max() ?? 0,
                motion.isEmpty ? 0 : motion.reduce(0, +) / Double(motion.count), motion.min() ?? 0, calm?.mean ?? 0))
    // Hell (nur Themes mit hellem Modus)
    if !theme.alwaysDark {
        let light = renderer.renderSequence(theme: theme, width: width, height: height, count: Int(24 * fps), frame: { i in
            var u = frames[i]
            u.a.w = 0
            u.tint = SIMD4(0.83, 0.34, 0.44, 1)
            return u
        }, capture: { $0 == Int(23.5 * fps) })
        if let img = light.last?.1 {
            save(img, "\(slug)-hell.png")
            let s = stats(pixels(img))
            note(String(format: "[Visualizer] %@ hell: Helligkeit %.0f · Streuung %.0f", theme.label as NSString, s.mean, s.spread))
        }
    }
    // Kleines Fenster
    let small = renderer.renderSequence(theme: theme, width: 360, height: 220, count: Int(20 * fps), frame: { i in
        var u = frames[i]
        u.a.w = 1
        return u
    }, capture: { $0 == Int(19.5 * fps) })
    if let img = small.last?.1 { save(img, "\(slug)-klein.png") }
    // GPU-Zeit
    let hd = renderer.measure(theme: theme, width: 1920, height: 1080, frames: 30) ?? -1
    let mid = renderer.measure(theme: theme, width: 1280, height: 720, frames: 30) ?? -1
    note(String(format: "[Visualizer] GPU %@: 1920×1080 %.2f ms · 1280×720 %.2f ms", theme.label as NSString, hd, mid))
}

// Unterschiede zwischen den Themes (gleiche Zeitpunkte)
let all = VisualizerTheme.allCases
var minPair = Double.infinity
for i in 0..<all.count {
    for j in (i + 1)..<all.count {
        guard let a = markImages[all[i]], let b = markImages[all[j]], !a.isEmpty, !b.isEmpty else { continue }
        var d = 0.0
        for k in 0..<min(a.count, b.count) { d += difference(a[k], b[k]) }
        d /= Double(min(a.count, b.count))
        minPair = min(minPair, d)
        note(String(format: "[Visualizer] Unterschied %@ ↔ %@: %.1f", all[i].label as NSString, all[j].label as NSString, d))
    }
}
// Alle Themes im Drop nebeneinander
let dropIndex = marks.firstIndex(of: 23) ?? 5
let together = all.compactMap { sheetsByTheme[$0]?.indices.contains(dropIndex) == true ? sheetsByTheme[$0]![dropIndex] : nil }
if let s = sheet(together, columns: 3, scale: 0.5) { save(s, "alle-themes-drop.png") }
try? report.joined(separator: "\n").write(toFile: outDir + "/bericht.txt", atomically: true, encoding: .utf8)
log("[Visualizer] fertig")
