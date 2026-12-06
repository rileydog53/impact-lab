import Foundation
import ImpactPhysics

/// Faster-runs benchmark (research/faster-runs/BENCHMARKS.md). Reporting only; changes no physics.
///
///   ImpactCheck --faster-runs-bench [STEPS] [REPEATS] [THREADS] [SCENE.json ...]
///
/// For each scene it runs up to STEPS steps single-threaded (the two-lane body split is switched off),
/// REPEATS times, and prints the fastest repeat: wall time per step, time in the internal-force
/// loop (the `fem` phase: element kinematics, stress and force scatter) per triangle per step, and a
/// bit-exact FNV-1a hash of every body's final positions and velocities plus the energy ledger, so a
/// before/after pair of builds can be checked for bit-identical results. THREADS > 1 switches on the
/// step-3 prototype that splits each body of at least 1,000 triangles across that many threads (default 1:
/// the normal single-threaded loop).
func runFasterRunsBench(_ arguments: [String]) throws {
    let numbers = arguments.prefix { Int($0) != nil }.compactMap { Int($0) }
    let limit = numbers.first ?? 2000
    let repeats = numbers.dropFirst().first ?? 3
    let threads = numbers.dropFirst(2).first ?? 1
    Simulation.elementThreads = threads
    defer { Simulation.elementThreads = 1 }
    print("faster-runs bench: \(limit) steps max, best of \(repeats), \(threads) thread(s) per large body")
    var paths = Array(arguments.dropFirst(numbers.count))
    if paths.isEmpty {
        paths = ["docs/scene-examples/metal-plate-impact.json", "docs/scene-examples/notched-beam-fracture.json",
                 "docs/scene-examples/linked-chain.json"]
    }
    for path in paths {
        let scene = try AssemblyScene.open(URL(fileURLWithPath: path))
        var best: (wall: Double, fem: UInt64, steps: Int, hash: UInt64, triangles: Int)?
        var hashes = Set<UInt64>()
        for _ in 0..<max(1, repeats) {
            var simulation = try AssemblySimulation(scene)
            simulation.configureParallelFEM(false)
            simulation.work = AssemblyWork()
            var triangles = 0
            for i in 0..<simulation.bodyCount { triangles += simulation.body(i).mesh.elements.count }
            let start = DispatchTime.now().uptimeNanoseconds
            var steps = 0
            while steps < limit && simulation.step() { steps += 1 }
            let wall = Double(DispatchTime.now().uptimeNanoseconds - start) * 1e-9
            let hash = fasterRunsHash(simulation)
            hashes.insert(hash)
            let fem = simulation.work?.fem ?? 0
            if best == nil || wall < best!.wall { best = (wall, fem, steps, hash, triangles) }
            if let failure = simulation.failure { print("  \(path): stopped: \(failure)") }
        }
        guard let best else { continue }
        let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        let perStep = best.wall / Double(max(1, best.steps)) * 1e6
        let perTriangle = Double(best.fem) / Double(max(1, best.steps * best.triangles))
        print(String(format: "%@: %d triangles, %d steps, %.1f µs/step, force loop %.1f ns/triangle, hash %016llx%@",
                     name, best.triangles, best.steps, perStep, perTriangle, best.hash,
                     hashes.count == 1 ? "" : " (REPEATS DISAGREE)"))
    }
}

/// FNV-1a over the bit patterns of every body's positions and velocities and the energy ledger.
func fasterRunsHash(_ simulation: AssemblySimulation) -> UInt64 {
    var hash: UInt64 = 0xcbf29ce484222325
    func mix(_ value: Double) { hash = (hash ^ value.bitPattern) &* 0x100000001b3 }
    for i in 0..<simulation.bodyCount {
        let body = simulation.body(i)
        for p in body.position { mix(p.x); mix(p.y) }
        for v in body.velocity { mix(v.x); mix(v.y) }
    }
    let e = simulation.energies
    for value in [e.kinetic, e.elastic, e.contact, e.connection, e.hardening, e.plastic, e.fracture, e.cohesive,
                  e.gravitational, e.viscous] { mix(value) }
    return hash
}
