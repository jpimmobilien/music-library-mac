import XCTest
import Metal
import CoreGraphics
import MLCore
@testable import MLVisualizer

/// Music Visualizer 2.8.1: Werteblock, Aufbereitung des synthetischen Songs, Shader und Feedback-Darstellung.
final class VisualizerModuleTests: XCTestCase {

    func testUniformLayoutMatchesShader() {
        // Muss zu `struct VisUniforms` im Shader passen (6 × float4, dann je 12 × float4 Bänder und Spitzen).
        XCTAssertEqual(MemoryLayout<VisualizerUniforms>.size, 480)
        XCTAssertEqual(MemoryLayout<VisualizerUniforms>.offset(of: \.tint), 48)
        XCTAssertEqual(MemoryLayout<VisualizerUniforms>.offset(of: \.d), 64)
        XCTAssertEqual(MemoryLayout<VisualizerUniforms>.offset(of: \.e), 80)
        XCTAssertEqual(MemoryLayout<VisualizerUniforms>.offset(of: \.bands), 96)
        XCTAssertEqual(MemoryLayout<VisualizerUniforms>.offset(of: \.peaks), 288)
        XCTAssertTrue(VisualizerShaderSource.source.contains("float4 bands[12];"))
    }

    func testSyntheticSongDrivesAllRanges() {
        let frames = VisualizerMusicSim.uniforms(seconds: 50, fps: 30)
        XCTAssertEqual(frames.count, 1500)
        func avg(_ range: ClosedRange<Double>, _ key: (VisualizerUniforms) -> Float) -> Float {
            let slice = frames[Int(range.lowerBound * 30)...Int(range.upperBound * 30)]
            return slice.map(key).reduce(0, +) / Float(slice.count)
        }
        // Ruhiger Anfang leiser als der Drop, Höhen erst mit den Hi-Hats
        XCTAssertLessThan(avg(2...8) { $0.b.w }, avg(20...30) { $0.b.w } * 0.6)
        XCTAssertGreaterThan(avg(20...30) { $0.b.z }, avg(2...8) { $0.b.z } + 0.08)
        // Bass-Impulse im Drop, keine im ruhigen Teil
        XCTAssertGreaterThan(avg(20...30) { $0.c.x }, 0.15)
        XCTAssertLessThan(avg(3...7) { $0.c.x }, 0.1)
        // Szenen wechseln im Lauf des Songs
        XCTAssertGreaterThan(frames.last!.d.w, 0.9)
        XCTAssertLessThan(frames[60].d.w, 0.1)
        // Schläge werden gezählt
        XCTAssertGreaterThan(frames.last!.e.z, 30)
    }

    func testShadersCompileAndAllThemesDraw() throws {
        guard let renderer = VisualizerRenderer.shared else { throw XCTSkip("kein Metal-Gerät") }
        XCTAssertNil(renderer.prepareSynchronously())
        let song = VisualizerMusicSim.uniforms(seconds: 22, fps: 30)
        var signatures: [[Double]] = []
        for theme in VisualizerTheme.allCases {
            let shots = renderer.renderSequence(theme: theme, width: 160, height: 96, count: song.count, frame: { i in
                var u = song[i]
                u.a.w = 1
                return u
            }, capture: { $0 == song.count - 1 || $0 == song.count - 4 })
            XCTAssertEqual(shots.count, 2, "\(theme)")
            guard shots.count == 2 else { continue }
            let a = Self.luma(shots[0].1), b = Self.luma(shots[1].1)
            let mean = a.reduce(0, +) / Double(a.count)
            let spread = (a.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(a.count)).squareRoot()
            XCTAssertGreaterThan(spread, 6, "\(theme) zeigt kein Bild")
            let motion = zip(a, b).map { abs($0 - $1) }.reduce(0, +) / Double(a.count)
            XCTAssertGreaterThan(motion, 0.5, "\(theme) bewegt sich nicht")
            signatures.append(a)
        }
        for i in 0..<signatures.count {
            for j in (i + 1)..<signatures.count {
                let d = zip(signatures[i], signatures[j]).map { abs($0 - $1) }.reduce(0, +) / Double(signatures[i].count)
                XCTAssertGreaterThan(d, 8, "Themes \(i) und \(j) sehen gleich aus")
            }
        }
    }

    func testDemoImageForEveryTheme() throws {
        guard let renderer = VisualizerRenderer.shared else { throw XCTSkip("kein Metal-Gerät") }
        for theme in VisualizerTheme.allCases {
            var base = VisualizerUniforms()
            base.a.w = theme.alwaysDark ? 1 : 0
            let image = renderer.renderImage(theme: theme, base: base, time: 6, width: 120, height: 80, warmup: 20)
            XCTAssertNotNil(image, "\(theme)")
            XCTAssertEqual(image?.width, 120)
        }
    }

    static func luma(_ image: CGImage) -> [Double] {
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let ctx = CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        var out: [Double] = []
        out.reserveCapacity(image.width * image.height)
        for i in stride(from: 0, to: data.count, by: 4) {
            let r = Double(data[i]), g = Double(data[i + 1]), b = Double(data[i + 2])
            out.append(0.2126 * r + 0.7152 * g + 0.0722 * b)
        }
        return out
    }
}
