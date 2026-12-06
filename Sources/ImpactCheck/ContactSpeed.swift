import Foundation
import ImpactPhysics
import simd

// Fast-hit contact check (2026-12-06). Measures how deep bodies push into each other at high closing speeds, what the
// run costs, and whether the run finishes, on the scenes Joseph hit:
//  - "Steel ball tears a copper plate" (the start-screen example, 500 m/s; also 250 and 1000 m/s),
//  - the sprayed-ceramic-coated steel plate with its ball raised to 50 m/s (feedback finding 44 stopped there),
//  - the steel-ball-on-aluminium metal plate example at 500 m/s.
// NUMERICAL ROBUSTNESS ONLY: a clean contact says nothing about whether the physics at that speed is right.
// Gate (fixed before the change was measured): every case finishes, and the copper example at 500 m/s peaks under
// 3% of an edge, the app's warning line (AssemblyScene.overlapWarningFraction).
func contactSpeedCheck(_ arguments: [String]) throws -> Bool {
    setvbuf(stdout, nil, _IOLBF, 0)
    func value(_ flag: String) -> Double? { arguments.firstIndex(of: flag).flatMap { Double(arguments[$0 + 1]) } }
    let only = arguments.indices.first { !arguments[$0].hasPrefix("--") && ($0 == 0 || !arguments[$0 - 1].hasPrefix("--")) }.map { arguments[$0] }
    let scale = value("--scale")
    if let friction = value("--friction") { AssemblySimulation.frictionOverride = friction }
    if let damping = value("--damping") { AssemblySimulation.approachDamping = damping }
    if arguments.contains("--no-heat") { AssemblySimulation.contactHeatOn = false }
    let trace = value("--trace").map(Int.init)
    print("Fast-hit contact check. Numerical robustness only, not physical validation.")
    func scaled(_ scene: AssemblyScene, part: Int, speed: Double) -> AssemblyScene {
        var scene = scene
        let base = simd_length(scene.parts[part].velocity)
        scene.parts[part].velocity = speed / base * scene.parts[part].velocity
        return scene
    }
    let coated = try LayeredExample.coated_steel_plate.scene()
    let striker = coated.parts.indices.max { simd_length(coated.parts[$0].velocity) < simd_length(coated.parts[$1].velocity) }!
    let plate = try AssemblyScene.open(URL(fileURLWithPath: "docs/scene-examples/metal-plate-impact.json"))
    let plateStriker = plate.parts.indices.max { simd_length(plate.parts[$0].velocity) < simd_length(plate.parts[$1].velocity) }!
    var plate500 = scaled(plate, part: plateStriker, speed: 500)
    plate500.duration = max(0.0001, plate.duration * simd_length(plate.parts[plateStriker].velocity) / 500)
    let cases: [(String, AssemblyScene, Bool)] = [
        ("copper-500", AssemblyScene.copperTearExample(speed: 500), true),
        ("copper-250", AssemblyScene.copperTearExample(speed: 250), false),
        ("copper-1000", AssemblyScene.copperTearExample(speed: 1000), false),
        ("coated-20", coated, false),
        ("coated-50", scaled(coated, part: striker, speed: 50), false),
        ("coated-100", scaled(coated, part: striker, speed: 100), false),
        ("coated-200", scaled(coated, part: striker, speed: 200), false),
        ("plate-500", plate500, false),
    ]
    var passed = true
    for (name, scene, gated) in cases where only == nil || name.hasPrefix(only!) {
        let start = ProcessInfo.processInfo.systemUptime
        var sim = try AssemblySimulation(scene, refinement: scene.resolution.rawValue, stepLimit: .infinity,
                                         interbodyStiffnessScale: scale)
        let initial = sim.initialEnergy
        print(String(format: "  %@: contact stiffness x%.2f", name, sim.contactStiffnessScale))
        var steps = 0, worst = 0.0, failure: String?, peakAt = 0.0, peak = 0.0
        while sim.time < scene.duration - 1e-15 {
            guard sim.step() else { failure = sim.failure ?? "step rejected"; break }
            steps += 1
            if sim.peakRelativePenetration > peak { peak = sim.peakRelativePenetration; peakAt = sim.time }
            worst = max(worst, abs(sim.energies.total - initial) / initial)
            if let trace, steps % trace == 0 {
                let e = sim.energies
                print(String(format: "    t %.3f µs residual %+.4g kinetic %.6g elastic %.4g contact %.4g plastic %.4g hardening %.4g fracture %.4g cohesive %.4g loss %.4g",
                             1e6 * sim.time, e.total - initial, e.kinetic, e.elastic, e.contact, e.plastic, e.hardening, e.fracture, e.cohesive, e.contactLoss))
            }
        }
        let pieces = (0..<sim.bodyCount).compactMap { sim.fractureReading($0)?.pieces }.reduce(0, +)
        let hot = sim.peakTemperature.map { String(format: ", hottest %.0f K", $0) } ?? ""
        print(String(format: "  %@: %@ %d steps, dt %.3g ns (set by %@; materials alone %.3g ns), %.1f s, energy error %.3f%%, peak overlap %.2f%% of an edge, plastic %.4g J/m, contact loss %.4g J/m, %d pieces%@%@",
                     name, failure == nil ? "finished" : "STOPPED", steps, 1e9 * sim.dt, sim.timestep.cause.rawValue, 1e9 * sim.timestep.materialStep,
                     ProcessInfo.processInfo.systemUptime - start, 100 * worst, 100 * sim.peakRelativePenetration,
                     sim.energies.plastic, sim.energies.contactLoss, pieces, hot,
                     failure.map { " — at \(String(format: "%.4g", 1e6 * sim.time)) µs: \($0)" } ?? ""))
        let where_ = sim.peakContactDomains.map { d in d.x == d.z ? "two pieces of body \(d.x)" : "bodies \(d.x) and \(d.z)" } ?? "bodies (intact)"
        print(String(format: "    deepest overlap at %.3g µs, between %@", 1e6 * peakAt, where_))
        if failure != nil { passed = false }
        if gated && sim.peakRelativePenetration > AssemblyScene.overlapWarningFraction { passed = false }
    }
    print("Fast-hit contact check " + (passed ? "PASSED" : "FAILED"))
    return passed
}
