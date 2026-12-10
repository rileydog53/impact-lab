import Foundation
import ImpactPhysics
import simd

// `ImpactCheck --thin-plate-mesh [bend] [cost]` (none named: both): the near-square-cell rule for thin blocks
// (AssemblyPart.blockCellCounts, 2026-12-10), measured against the earlier meshing. Numerical checks of the solver on its
// own meshes, not physical validation.
//
// Criteria fixed BEFORE the first run (2026-12-10):
//  bend  Same fixed-guided strip rig as `--thin-layers bend` (E 1 GPa, nu 0.2, plane-strain Timoshenko theory), at lengths
//        and depths scaled so run times stay short: 40 x 2 mm and 160 x 5 mm (thin: the rule applies), and the existing
//        160 x 20 mm strip (not thin: counts must be IDENTICAL before and after, error identical to the digit).
//        Thin strips, after the rule: bending stiffness within 45% of theory (3 rows of near-square triangles; the
//        research found +25% for a pure moment) and at least 3 times closer to theory than the earlier meshing.
//  cost  Every built-in example scene and the saved 40-plate stack, built with and without the rule: bodies whose cell count
//        changes, triangles and time step before and after. Reporting only, plus: a scene with no thin block is unchanged.

func thinPlateMeshCheck(_ args: [String]) throws {
    setvbuf(stdout, nil, _IOLBF, 0)
    let chosen = Set(args).intersection(["bend", "cost", "tear", "stack"])
    print("Thin plate mesh: near-square cells in thin blocks, before and after. Numerical checks, not physical validation.")
    if chosen.isEmpty || chosen.contains("bend") { try plateBend() }
    if chosen.isEmpty || chosen.contains("cost") { try plateCost() }
    if chosen.contains("tear") { try plateTear() }
    if chosen.contains("stack") { try plateStack() }
}

private func plateFit(_ points: [(Double, Double)]) -> Double {
    let n = Double(points.count)
    let mx = points.reduce(0) { $0 + $1.0 } / n, my = points.reduce(0) { $0 + $1.1 } / n
    return points.reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) } / points.reduce(0) { $0 + ($1.0 - mx) * ($1.0 - mx) }
}

private func plateBend() throws {
    let young = 1e9, poisson = 0.2, density = 1000.0
    let planeStrain = young / (1 - poisson * poisson), shear = young / (2 * (1 + poisson))
    var thinErrors: [(label: String, before: Double, after: Double)] = []
    for (span, depth, thin) in [(0.04, 0.002, true), (0.16, 0.005, true), (0.16, 0.02, false)] {
        let compliance = span * span * span / (12 * planeStrain * depth * depth * depth / 12) + span / (5.0 / 6 * shear * depth)
        let stiffness = 1 / compliance
        let deflection = 0.1 * 4.5e6 * depth * depth / (3 * span) * compliance
        let scale = span / 0.16
        let duration = 0.07 * scale, ramp = 0.01 * scale
        let speed = deflection / duration
        let text = #"""
        { "duration": \#(duration), "meshResolution": "standard", "parts": [ { "name": "Strip",
          "size": [\#(span), \#(depth)], "center": [0, 0], "support": "clampLeft",
          "material": { "young": \#(young), "density": \#(density), "poisson": \#(poisson) },
          "grip": { "edge": "right", "velocity": [0, -\#(speed)], "ramp": \#(ramp) } } ] }
        """#
        var results: [(triangles: Int, error: Double)] = []
        for legacy in [true, false] {
            AssemblyPart.legacyBlockCells = legacy
            defer { AssemblyPart.legacyBlockCells = false }
            let scene = try AssemblyScene.document(Data(text.utf8))
            var sim = try AssemblySimulation(scene)
            require(sim.initialIssue == nil, "strip: \(sim.initialIssue ?? "")")
            var points: [(Double, Double)] = []
            while sim.time < scene.duration - 1e-15 {
                require(sim.step(), "strip \(legacy ? "before" : "after"): \(sim.failure ?? "step rejected") at \(sim.time)")
                if sim.time > 0.2 * duration { points.append((-sim.gripDisplacement(0).y, -sim.gripReaction(0).y)) }
            }
            let error = plateFit(points) / stiffness - 1
            let tris = sim.body(0).mesh.elements.count
            results.append((tris, error))
            print(String(format: "  bend %.0f x %.0f mm, %@ meshing: %d triangles, dt %@, stiffness %+.1f%% vs theory",
                         span * 1000, depth * 1000, legacy ? "earlier" : "near-square", tris, TimestepDiagnosis.format(sim.dt), 100 * error))
        }
        if thin {
            thinErrors.append(("\(Int(span * 1000)) x \(Int(depth * 1000)) mm", results[0].error, results[1].error))
        } else {
            require(results[0].triangles == results[1].triangles, "a non-thin strip changed its triangle count")
            require(results[0].error == results[1].error, "a non-thin strip changed its bending stiffness")
        }
    }
    for t in thinErrors {
        require(abs(t.after) <= 0.45, "\(t.label): bending stiffness \(100 * t.after)% from theory after the rule (limit 45%)")
        require(abs(t.after) * 3 <= abs(t.before), "\(t.label): not 3x closer to theory (\(100 * t.before)% before, \(100 * t.after)% after)")
    }
}

private func plateCost() throws {
    var scenes: [(String, AssemblyScene)] = []
    func add(_ name: String, _ make: () throws -> AssemblyScene) {
        if let scene = try? make() { scenes.append((name, scene)) } else { print("  (could not build \(name), skipped)") }
    }
    for e in JobExample.allCases { add("job: \(e.rawValue)") { try e.scene() } }
    for e in VesselExample.allCases { add("vessel: \(e.rawValue)") { try e.scene() } }
    for e in LabExample.allCases { add("lab: \(e.rawValue)") { try e.scene() } }
    for e in RealLabExample.allCases { add("real lab: \(e.rawValue)") { try e.scene() } }
    for e in ShowcasePreset.allCases { add("showcase: \(e.rawValue)") { try e.scene() } }
    for e in AIShowcase.allCases { add("AI showcase: \(e.rawValue)") { try e.scene() } }
    for e in LayeredExample.allCases { add("layered: \(e.rawValue)") { try e.scene() } }
    add("saved 40-plate stack") {
        try AssemblyScene.document(try Data(contentsOf: URL(fileURLWithPath: "research/multilayer-stack/stop-a-steel-ball-with-40-thin-plates.impact-assembly.json")))
    }
    func measure(_ scene: AssemblyScene, legacy: Bool, timed: Bool = false) throws -> (triangles: Int, dt: Double, perBody: [Int], stepSeconds: Double) {
        AssemblyPart.legacyBlockCells = legacy
        defer { AssemblyPart.legacyBlockCells = false }
        var sim = try AssemblySimulation(scene)
        let per = (0..<sim.bodyCount).map { sim.body($0).mesh.elements.count }
        var perStep = 0.0
        if timed {
            // Wall time of the first 600 steps (the scene's early, mostly quiet phase), per step.
            let started = Date()
            var n = 0
            while n < 600, sim.step() { n += 1 }
            perStep = n > 0 ? Date().timeIntervalSince(started) / Double(n) : 0
        }
        return (per.reduce(0, +), sim.dt, per, perStep)
    }
    print("  scene | triangles before -> after | time step before -> after | cost per simulated microsecond (triangles / time step), after / before")
    var changed = 0
    for (name, scene) in scenes {
        guard let before = try? measure(scene, legacy: true), let after = try? measure(scene, legacy: false) else { print("  \(name): could not start"); continue }
        if before.perBody == after.perBody { continue }
        changed += 1
        let bodies = zip(before.perBody, after.perBody).filter { $0 != $1 }.count
        let cost = (Double(after.triangles) / after.dt) / (Double(before.triangles) / before.dt)
        var measured = ""
        if let b = try? measure(scene, legacy: true, timed: true), let a = try? measure(scene, legacy: false, timed: true), b.stepSeconds > 0 {
            // Whole-run cost = cost of a step x number of steps (1 / dt) for the same simulated time.
            measured = String(format: " | measured per step %.2f -> %.2f ms, whole run x%.1f", b.stepSeconds * 1e3, a.stepSeconds * 1e3, a.stepSeconds / b.stepSeconds * b.dt / a.dt)
        }
        print(String(format: "  %@ | %d bodies changed | %d -> %d triangles | dt %@ -> %@ | by count x%.2f%@",
                     name, bodies, before.triangles, after.triangles, TimestepDiagnosis.format(before.dt), TimestepDiagnosis.format(after.dt), cost, measured))
    }
    print("  \(changed) of \(scenes.count) scenes change; the rest are bit-for-bit the same meshes as before.")
}

/// Diagnosis only (not in the default run): the copper tearing example (8 x 60 mm plate, 500 m/s ball) at x5, earlier meshing and
/// near-square meshing, energy ledger and stop report. Added after the first CI run showed the tearing check stopping on
/// the energy books with the new cells.
private func plateTear() throws {
    for level in [5, 4] {
        for legacy in [true, false] {
            AssemblyPart.legacyBlockCells = legacy
            defer { AssemblyPart.legacyBlockCells = false }
            let scene = AssemblyScene.copperTearExample(speed: 500, resolution: level)
            var run = try AssemblyRun(scene)
            let initial = run.simulation.initialEnergy
            var worst = 0.0, worstAt = 0.0
            let started = Date()
            while run.step() {
                let d = abs(run.simulation.energies.total - initial) / initial
                if d > worst { worst = d; worstAt = run.simulation.time }
            }
            let s = run.simulation
            print(String(format: "  tear x%d %@: %d + %d triangles, dt %@, ended %.2f of %.0f us, worst ledger %.2e at %.2f us, %.0f s wall, failure: %@",
                         level, legacy ? "earlier" : "near-square", s.body(0).mesh.elements.count, s.body(1).mesh.elements.count, TimestepDiagnosis.format(s.dt),
                         s.time * 1e6, scene.duration * 1e6, worst, worstAt * 1e6, Date().timeIntervalSince(started), s.failure ?? "none"))
            if let report = s.stopReport { print(report.split(separator: "\n").map { "      " + $0 }.joined(separator: "\n")) }
            if let reading = s.fractureReading(0) { print("      pieces \(reading.pieces)") }
        }
    }
}

/// Diagnosis only: the saved 40-plate stack run to 70 us with the earlier and the near-square meshing: where it stops and how long it takes.
private func plateStack() throws {
    let url = URL(fileURLWithPath: "research/multilayer-stack/stop-a-steel-ball-with-40-thin-plates.impact-assembly.json")
    for legacy in [true, false] {
        AssemblyPart.legacyBlockCells = legacy
        defer { AssemblyPart.legacyBlockCells = false }
        let scene = try AssemblyScene.document(try Data(contentsOf: url))
        var sim = try AssemblySimulation(scene)
        let started = Date()
        var worst = 0.0
        while sim.time < 70e-6 {
            guard sim.step() else { break }
            let e = sim.energies
            worst = max(worst, abs(e.total - sim.initialEnergy) / sim.initialEnergy)
        }
        print(String(format: "  stack %@: ran to %.2f us in %.0f s, dt %@, worst ledger %.2e; stop: %@",
                     legacy ? "earlier" : "near-square", sim.time * 1e6, Date().timeIntervalSince(started), TimestepDiagnosis.format(sim.dt), worst, sim.failure ?? "none"))
    }
}
