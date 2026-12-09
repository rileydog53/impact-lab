import Foundation
import ImpactPhysics

/// `ImpactCheck --multilayer-diagnose SCENE.json [stepScale] [fromMicroseconds] [every]`: steps a scene and prints the
/// energy books every `every` steps from `fromMicroseconds` on, then the stop reason. Investigation tool for Joseph's
/// 40-plate aluminium/rubber stack (2026-12-08). Prints; checks nothing.
func multilayerDiagnose(_ args: [String]) throws {
    let scene = try AssemblyScene.document(try Data(contentsOf: URL(fileURLWithPath: args[0])))
    let scale = args.count > 1 ? Double(args[1])! : 1
    let from = (args.count > 2 ? Double(args[2])! : 0) * 1e-6
    let every = args.count > 3 ? Int(args[3])! : 500
    var sim = try AssemblySimulation(scene, refinement: scene.resolution.rawValue, stepLimit: .infinity, stepScale: scale)
    let e0 = sim.energies.total
    print(String(format: "dt %.4g ns, start %.1f J/m", sim.dt * 1e9, e0))
    print("t_us kinetic elastic contact plastic+hard fracture+coh total drift% pen%")
    var n = 0
    func row() {
        let e = sim.energies
        print(String(format: "%.4f %.1f %.1f %.1f %.1f %.1f %.1f %+.3f %.2f", sim.time * 1e6, e.kinetic, e.elastic, e.contact,
                     e.plastic + e.hardening, e.fracture + e.cohesive, e.total, 100 * (e.total - e0) / e0,
                     100 * sim.peakRelativePenetration))
    }
    while sim.time < scene.duration {
        let before = sim.energies.contact
        let faces = (0..<sim.bodyCount).map { sim.crackFaces($0).count }, pieces = (0..<sim.bodyCount).map { sim.materialPieces($0).count }
        guard sim.step() else { break }
        if sim.energies.contact - before > 1000 {
            print(String(format: "JUMP at %.4f us: contact %+.1f", sim.time * 1e6, sim.energies.contact - before))
            for b in 0..<sim.bodyCount where sim.crackFaces(b).count != faces[b] || sim.materialPieces(b).count != pieces[b] {
                print("  body \(b) \(scene.parts[b].name): faces \(faces[b])->\(sim.crackFaces(b).count) pieces \(pieces[b])->\(sim.materialPieces(b).count)")
            }
        }
        n += 1
        if sim.time >= from && n % every == 0 { row(); if !sim.bornOverlaps.isEmpty { print("  born overlaps held: \(sim.bornOverlaps.count), deepest \(String(format: "%.3f", sim.bornOverlaps[0].depth * 1000)) mm") } }
    }
    row()
    for b in sim.bornOverlaps.prefix(8) {
        print(String(format: "  born overlap: %@ node %d inside %@ by %.3f mm", scene.parts[b.part].name, b.node, scene.parts[b.other].name, b.depth * 1000))
    }
    print("stop:", sim.failure ?? "none", String(format: "at %.3f us after %d steps", sim.time * 1e6, n))
}

/// `--multilayer-stack`: Joseph's saved 40-plate experiment (aluminium and rubber plates, a tungsten-alloy striker at
/// 400 m/s; research/multilayer-stack/). Before the fix it could not be reopened by the app, and on Linux it stopped at
/// 34 µs after a crack face in an aluminium plate finished opening onto rubber already squeezed into the crack: the new
/// contact spring put about 18,000 J/m (1.4%) into one step. Checks that the file opens, the run reaches 40 µs with no
/// stop, and the energy books stay within 0.1% on the way. Numerical bookkeeping only: the scene is far outside what
/// the mesh resolves (2 mm plates, ~9 mm triangles, 3 MPa rubber hit at about 2.4x its own wave speed).
func multilayerStackCheck() throws {
    let url = URL(fileURLWithPath: "research/multilayer-stack/stop-a-steel-ball-with-40-thin-plates.impact-assembly.json")
    let scene = try AssemblyScene.document(try Data(contentsOf: url))
    require(scene.damageSoftening == false && scene.shearTearingOn, "The saved switches did not reopen as saved")
    var sim = try AssemblySimulation(scene)
    let start = sim.energies.total
    var worst = 0.0, held = 0, deepest = 0.0
    while sim.time < 40e-6 {
        guard sim.step() else { break }
        worst = max(worst, abs(sim.energies.total - start) / start)
        held = max(held, sim.bornOverlaps.count)
        deepest = max(deepest, sim.bornOverlaps.first?.depth ?? 0)
    }
    print(String(format: "40-plate stack: reached %.2f µs, worst energy drift %.4f%%, peak overlap %.2f%% of an edge; up to %d node(s) started inside another body after a crack opened (deepest %.3f mm)",
                 sim.time * 1e6, 100 * worst, 100 * sim.peakRelativePenetration, held, 1000 * deepest))
    require(sim.failure == nil, "40-plate stack stopped early: \(sim.failure ?? "")")
    require(worst < 0.001, "40-plate stack energy books off by \(100 * worst)%")
}
