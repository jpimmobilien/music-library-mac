import Foundation

/// Werte eines Bildes für die Shader des Music Visualizers – feste Größe (480 Byte), wird an Ort und Stelle
/// beschrieben. Aufbau wie `VisUniforms` im Shader: nur `SIMD4<Float>`, damit Swift und Metal dieselbe Anordnung haben.
public struct VisualizerUniforms {
    public typealias Block = (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>,
                              SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)

    /// x: Breite, y: Höhe (Pixel), z: Zeit (s), w: dunkel (0/1)
    public var a = SIMD4<Float>(1, 1, 0, 1)
    /// Bass, Mitten, Höhen, Gesamtpegel – weich (0…1)
    public var b = SIMD4<Float>(0, 0, 0, 0)
    /// x: Bass-Impuls, y: Fluss (musikabhängige Zeit), z: Energie, w: Bewegung (1 normal, kleiner bei „Bewegung reduzieren“)
    public var c = SIMD4<Float>(0, 0, 0, 1)
    /// Akzentfarbe (rgb), w: Einblenden (0…1)
    public var tint = SIMD4<Float>(0.96, 0.45, 0.62, 1)
    /// Bass, Mitten, Höhen – schnell (≈ 12 ms / 90 ms); w: Szenenverlauf (stetig, +1 je Szenenwechsel)
    public var d = SIMD4<Float>(0, 0, 0, 0)
    /// x: langsame Energie (≈ 4 s), y: Sekunden seit dem letzten Bass-Impuls, z: Anzahl der Impulse (mod 4096),
    /// w: Bild-Zähler (mod 4096, für feines Rauschen)
    public var e = SIMD4<Float>(0, 4, 0, 0)
    /// 48 Bänder (je vier in einem Vektor)
    public var bands: Block = (.zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero)
    /// Spitzenwerte der Bänder (fallen langsam)
    public var peaks: Block = (.zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero)

    public static let bandCount = 48

    public init() {}

    /// Band `i` (0…47).
    public func band(_ i: Int) -> Float {
        var copy = bands
        return withUnsafeBytes(of: &copy) { $0.load(fromByteOffset: min(max(i, 0), 47) * 4, as: Float.self) }
    }

    /// 48 Werte an Ort und Stelle übernehmen.
    public mutating func setBands(_ p: UnsafePointer<Float>) {
        withUnsafeMutableBytes(of: &bands) { $0.baseAddress!.copyMemory(from: p, byteCount: 48 * 4) }
    }

    public mutating func setPeaks(_ p: UnsafePointer<Float>) {
        withUnsafeMutableBytes(of: &peaks) { $0.baseAddress!.copyMemory(from: p, byteCount: 48 * 4) }
    }

    /// Bänder über einen Zugriff je Index beschreiben (ohne Speicheranforderung).
    public mutating func writeBands(_ value: (Int) -> Float, peaks peak: (Int) -> Float) {
        withUnsafeMutableBytes(of: &bands) { raw in
            let p = raw.baseAddress!.assumingMemoryBound(to: Float.self)
            for i in 0..<48 { p[i] = value(i) }
        }
        withUnsafeMutableBytes(of: &peaks) { raw in
            let p = raw.baseAddress!.assumingMemoryBound(to: Float.self)
            for i in 0..<48 { p[i] = peak(i) }
        }
    }
}
