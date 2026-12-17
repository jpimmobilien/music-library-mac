import XCTest
import Metal

/// Protokolliert, welche Grafik der Rechner bietet (Visualizer 2.8) – auf den virtuellen Macs von GitHub zur
/// Einordnung der Messwerte.
final class MetalProbeTests: XCTestCase {
    func testLogMetalDevice() {
        let devices = MTLCopyAllDevices()
        print("[Metal] Standardgerät: \(MTLCreateSystemDefaultDevice()?.name ?? "keins")")
        for d in devices {
            print("[Metal] Gerät: \(d.name) · lowPower \(d.isLowPower) · headless \(d.isHeadless) · unified \(d.hasUnifiedMemory)")
        }
        if devices.isEmpty { print("[Metal] keine Metal-Geräte") }
    }
}
