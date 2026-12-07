#if canImport(CoreGraphics)
import Foundation
import ImpactPhysics
import simd

/// Frame pacing of the replay viewer's per-frame work, measured without a window. For every recorded frame it times
/// the same steps the canvas takes before painting: the smooth-field recovery and the raster of each body, at the size
/// a 700-point-wide workspace gives on a Retina screen. A 60 Hz display allows 16.7 ms for everything. This measures
/// this Mac's cost of preparing frames, not the display; it says nothing about the physics.
func playbackPacingCheck(extra: [String] = []) throws {
    var scenes: [(String, AssemblyScene)] = []
    var copper = AssemblyScene.metalImpactExample()
    copper.heatSoftening = true


    for preset in [ShowcasePreset.edgeChip] {
        if let scene = try? preset.scene() { scenes.append((preset.rawValue + ", heat on", scene.withHeatDefault())) }
    }
    for (name, scene) in scenes {
        var run = try AssemblyRun(scene)
        var replay = AssemblyReplay(run, density: .smooth)
        let clock = ProcessInfo.processInfo.systemUptime
        while run.step(recording: &replay) {}
        replay.finish(run)
        let solve = ProcessInfo.processInfo.systemUptime - clock
        let scale = 7000.0
        var images: [FieldRaster.Output?] = []
        var digest: UInt64 = 14695981039346656037
        var costs: [Double] = [], recovery: [Double] = []
        for frame in replay.frames {
            let t0 = ProcessInfo.processInfo.systemUptime
            for item in frame.bodies {
                let body = item.body
                let values = item.strain
                let nodes = body.position.map { CGPoint(x: $0.x * scale, y: -$0.y * scale) }
                let r0 = ProcessInfo.processInfo.systemUptime
                let corners = body.scalarField(elementValues: values).recoveredCorners()
                recovery.append((ProcessInfo.processInfo.systemUptime - r0) * 1000)
                let out = FieldRaster.render(screen: nodes, triangles: body.mesh.elements.map { SIMD3($0.a, $0.b, $0.c) },
                                       corners: corners, limit: 0.01, signed: true, scale: 2)
                images.append(out)
            }
            costs.append((ProcessInfo.processInfo.systemUptime - t0) * 1000)
            if frame.time.truncatingRemainder(dividingBy: 1e-3) < 1e-4 || true, let data = images.last??.image.dataProvider?.data as Data? {
                for byte in data { digest = (digest ^ UInt64(byte)) &* 1099511628211 }
            }
            images.removeAll()
        }
        print("  \(name): raster pixel digest \(String(digest, radix: 16)) (must not change when the raster is optimised)")
        let sparkFrames = replay.frames.filter { $0.bodies.contains { !FragmentSparks.sparks(in: $0).isEmpty } }
        let hottest = replay.frames.flatMap { $0.bodies.flatMap(\.pieces) }.compactMap(\.temperature).max() ?? 0
        print("  \(name): frames with spark streaks \(sparkFrames.count), hottest piece \(Int(hottest - 273.15)) C, peak pieces \(replay.frames.map { $0.bodies.map(\.pieces.count).max() ?? 0 }.max() ?? 0)")
        if let f = replay.frames.last { print("  \(name): triangles per frame \(f.bodies.map { $0.body.mesh.elements.count })") }
        costs.sort()
        print(String(format: "  %@: field recovery alone, mean per body %.1f ms", name, recovery.reduce(0, +) / Double(max(1, recovery.count))))
        func q(_ p: Double) -> Double { costs[min(costs.count - 1, Int(p * Double(costs.count)))] }
        print(String(format: "  %@: %d frames over %.1f ms of physics (solve %.1f s). Per-frame prep ms: median %.1f, p95 %.1f, max %.1f (budget 16.7)",
                     name, replay.frames.count, (replay.frames.last?.time ?? 0) * 1000, solve, q(0.5), q(0.95), costs.last ?? 0))
    }
}
#else
import Foundation

// The pacing check times the viewer's CoreGraphics drawing, so it runs on macOS only.
func playbackPacingCheck(extra: [String] = []) throws { throw MacOnlyCheck(name: "--playback-pacing") }
#endif
