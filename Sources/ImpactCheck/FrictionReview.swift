import Foundation
import ImpactPhysics
import simd

// Friction and contact review check (2026-12-06). An outside review of the contact and friction code (PRs 104 and
// 116) listed suspected faults. Each case below is a tiny scene that reproduces one of them; after the fixes the same
// scenes are regression gates. NUMERICAL CHECKS ONLY: they test that the books balance and that friction only ever
// takes energy out, not that any friction value is physically right.
//
//   heat       (#3) friction heat stored in the two bodies equals the booked friction loss, split half and half.
//   clamped    (#1) a heavy slider rubbing a light plate next to a clamped corner: friction may never feed energy in.
//   pinch      (#2) a light strip held by three heavy blocks at once: friction may never feed energy in.
//   crack      (#4) a ball sliding over a copper plate that tears: friction loss is booked on the steps a crack opens.
//   fixture-dt (#7) a coarse light foam block landing on a finely meshed steel fixture: the run must not blow up.
//   grip       (#9) a gripped block rubbing a light block: the gripped side counts as infinitely heavy.
//   damping   (#11) the (normally off) approach damper: its work is booked so the energy books still balance.
//   prescribed      gripped nodes pushed into a fixture with the damper on: no huge damper force between two
//                   infinitely heavy sides (follow-up review, 2026-12-07).

private struct RunStats {
    var steps = 0
    var failure: String?
    var initial = 0.0
    var worstResidual = 0.0          // |total − initial| / initial
    var worstAbsolute = 0.0          // |total − initial| (J/m), for scenes that start at rest
    var minStepLoss = 0.0            // most negative one-step change of the booked contact loss (J/m)
    var peakKinetic = 0.0
    var contactLoss = 0.0
    var heat: [Double] = []          // contact + plastic heat now stored in each body (J/m)
    var heatSwing: [Double] = []     // largest one-step drop of stored heat per body (J/m), a sign of lost heat
}

private func storedHeat(_ sim: AssemblySimulation, _ i: Int, _ part: AssemblyPart) -> Double {
    let temperatures = sim.temperatureField(i)
    guard !temperatures.isEmpty, let law = HeatSoftening.law(for: part.material) else { return 0 }
    let elements = sim.body(i).mesh.elements
    var heat = 0.0
    for (e, t) in temperatures.enumerated() where e < elements.count {
        heat += elements[e].area * law.density * law.specificHeat * (t - law.referenceTemperature)
    }
    return heat
}

private func run(_ scene: AssemblyScene, until duration: Double? = nil, stepLimit: Double = .infinity) throws -> RunStats {
    var sim = try AssemblySimulation(scene, refinement: scene.resolution.rawValue, stepLimit: stepLimit)
    var stats = RunStats()
    guard sim.initialIssue == nil else { stats.failure = sim.initialIssue; return stats }
    stats.initial = sim.initialEnergy
    stats.heat = Array(repeating: 0, count: sim.bodyCount)
    stats.heatSwing = stats.heat
    var lastLoss = sim.energies.contactLoss
    var lastHeat = scene.parts.indices.map { storedHeat(sim, $0, scene.parts[$0]) }
    let end = duration ?? scene.duration
    while sim.time < end - 1e-15 {
        guard sim.step() else { stats.failure = sim.failure ?? "step rejected"; break }
        stats.steps += 1
        let e = sim.energies
        stats.worstAbsolute = max(stats.worstAbsolute, abs(e.total - stats.initial))
        stats.worstResidual = stats.initial > 0 ? max(stats.worstResidual, abs(e.total - stats.initial) / stats.initial) : 0
        stats.minStepLoss = min(stats.minStepLoss, e.contactLoss - lastLoss)
        lastLoss = e.contactLoss
        stats.peakKinetic = max(stats.peakKinetic, e.kinetic)
        let heat = scene.parts.indices.map { storedHeat(sim, $0, scene.parts[$0]) }
        for i in heat.indices { stats.heatSwing[i] = max(stats.heatSwing[i], lastHeat[i] - heat[i]) }
        lastHeat = heat
    }
    stats.contactLoss = sim.energies.contactLoss
    stats.heat = lastHeat
    return stats
}

private func describe(_ name: String, _ s: RunStats) -> String {
    String(format: "%@: %@ after %d steps; energy error %.3g%%, peak kinetic %.4g J/m (start %.4g), most negative one-step friction loss %.3g J/m, booked friction loss %.4g J/m",
           name, s.failure == nil ? "finished" : "STOPPED (\(s.failure!))", s.steps, 100 * s.worstResidual, s.peakKinetic,
           s.initial, s.minStepLoss, s.contactLoss)
}

func frictionReviewCheck(_ arguments: [String]) throws -> Bool {
    setvbuf(stdout, nil, _IOLBF, 0)
    let only = arguments.indices.first { !arguments[$0].hasPrefix("--") && ($0 == 0 || !arguments[$0 - 1].hasPrefix("--v")) }.map { arguments[$0] }
    let measure = arguments.contains("--measure")     // print only, no gates
    var passed = true
    func gate(_ ok: Bool, _ what: String) {
        print("    " + (ok ? "ok: " : "FAILED: ") + what)
        if !ok && !measure { passed = false }
    }
    // "quick" (the fast PR check) skips the two long runs: the copper tear and the fine fixture.
    let quick = only == "quick"
    func wanted(_ name: String) -> Bool {
        if quick { return !["crack", "fixture-dt"].contains(name) }
        return only == nil || only == name
    }
    func value(_ flag: String) -> Double? { arguments.firstIndex(of: flag).flatMap { Double(arguments[$0 + 1]) } }
    print("Friction and contact review check. Numerical books only, not physical validation.")

    // #3: copper slider on a fixed steel bench, both tracking temperature. Light glancing hit so nothing yields.
    if wanted("heat") {
        var scene = AssemblyScene()
        var bench = AssemblyPart("Steel bench", center: Point(0, -0.0025), size: Point(0.06, 0.005))
        MaterialProfile.structuralSteel.apply(to: &bench)
        bench.support = .clampBottom   // a rigid fixture must be elastic, and an elastic body tracks no temperature
        var slider = AssemblyPart("Copper slider", center: Point(-0.01, 0.0025 + 2e-6), size: Point(0.012, 0.005))
        MaterialProfile.copperC110.apply(to: &slider)
        slider.velocity = Point(20, -2)
        scene.parts = [bench, slider]
        scene.heatSoftening = true
        scene.meshResolution = .x4
        scene.duration = 1e-4
        let s = try run(scene, until: 12e-6)
        print("  " + describe("heat", s))
        print(String(format: "    heat now in slider %.4g J/m, in bench %.4g J/m; largest one-step heat drop: slider %.3g, bench %.3g J/m",
                     s.heat[1], s.heat[0], s.heatSwing[1], s.heatSwing[0]))
        gate(s.failure == nil, "run finishes")
        gate(s.contactLoss > 0, "friction took energy out")
        let total = s.heat[0] + s.heat[1]
        gate(abs(total - s.contactLoss) <= 0.02 * s.contactLoss,
             String(format: "stored heat %.4g J/m matches booked friction loss %.4g J/m within 2%%", total, s.contactLoss))
        gate(abs(s.heat[0] - s.heat[1]) <= 0.02 * s.contactLoss, "heat split half and half between slider and bench")
        gate(s.heatSwing[0] <= 1e-6 * s.contactLoss && s.heatSwing[1] <= 1e-6 * s.contactLoss, "no body loses stored heat between steps")
    }

    // #1: dense slider rubbing a very light plate right next to its clamped left edge, high friction.
    if wanted("clamped") {
        var scene = AssemblyScene()
        var plate = AssemblyPart("Light plate", center: Point(0, -0.005), size: Point(0.04, 0.01))
        plate.material = Material(young: 5e8, density: 100, poisson: 0.3)
        plate.support = .clampLeft
        plate.friction = 2
        var slider = AssemblyPart("Dense slider", center: Point(-0.012, 0.002 + 2e-6), size: Point(0.012, 0.004))
        slider.material = Material(young: 5e8, density: 25000, poisson: 0.3)
        slider.friction = 2
        slider.velocity = Point(value("--vx") ?? -0.05, value("--vy") ?? -1)
        scene.parts = [plate, slider]
        scene.meshResolution = .fine
        scene.duration = 400e-6
        let s = try run(scene)
        print("  " + describe("clamped", s))
        gate(s.failure == nil, "run finishes")
        gate(s.peakKinetic <= s.initial * (1 + 1e-6), "kinetic energy never rises above the start (nothing feeds energy in)")
        gate(s.minStepLoss >= -1e-6 * s.initial, "friction never does positive work in a step")
        gate(s.worstResidual < 0.01, "energy books balance within 1%")
    }

    // #2: a light strip whose end corner is pressed by three dense blocks at once, sliding.
    if wanted("pinch") {
        var scene = AssemblyScene()
        var strip = AssemblyPart("Light strip", center: Point(0, 0), size: Point(0.03, 0.004))
        strip.material = Material(young: 5e8, density: 100, poisson: 0.3)
        strip.friction = 2
        strip.velocity = Point(value("--vx") ?? 0.05, 0)
        func block(_ name: String, _ center: Point, _ size: Point, _ v: Point) -> AssemblyPart {
            var b = AssemblyPart(name, center: center, size: size)
            b.material = Material(young: 5e8, density: 25000, poisson: 0.3)
            b.friction = 2; b.velocity = v
            return b
        }
        let gap = 2e-6
        let above = block("Above", Point(0.008, 0.002 + 0.002 + gap), Point(0.014, 0.004), Point(0, -0.3))
        let below = block("Below", Point(0.008, -0.002 - 0.002 - gap), Point(0.014, 0.004), Point(0, 0.3))
        let end = block("End", Point(0.015 + 0.003 + gap, 0), Point(0.006, 0.0039), Point(-0.3, 0))
        scene.parts = [strip, above, below, end]
        scene.meshResolution = .fine
        scene.duration = 200e-6
        let s = try run(scene)
        print("  " + describe("pinch", s))
        gate(s.failure == nil, "run finishes")
        gate(s.peakKinetic <= s.initial * (1 + 1e-6), "kinetic energy never rises above the start")
        gate(s.minStepLoss >= -1e-6 * s.initial, "friction never does positive work in a step")
    }

    // #4: the start-screen copper tear (friction on, cracks open while the ball slides through).
    if wanted("crack") {
        let scene = AssemblyScene.copperTearExample(speed: 500)
        let s = try run(scene, until: 30e-6)
        print("  " + describe("crack", s))
        gate(s.failure == nil, "run finishes")
        gate(s.worstResidual < 0.005, "energy books balance within 0.5% while cracks open under sliding")
    }

    // #7: a coarse, very light foam block landing on a finely meshed steel fixture.
    if wanted("fixture-dt") {
        var scene = AssemblyScene()
        var fixture = AssemblyPart("Fine steel fixture", center: Point(0, -0.0015), size: Point(0.003, 0.003))
        MaterialProfile.structuralSteel.apply(to: &fixture, elasticOnly: true)
        fixture.support = .fixed
        fixture.refinement = .x7
        var foam = AssemblyPart("Coarse foam", center: Point(0, 0.02 + 2e-6), size: Point(0.1, 0.04))
        foam.material = Material(young: 1e7, density: 100, poisson: 0.3)
        foam.refinement = .standard
        foam.velocity = Point(0, -5)
        scene.parts = [fixture, foam]
        scene.duration = 2e-3
        let s = try run(scene)
        print("  " + describe("fixture-dt", s))
        gate(s.failure == nil, "run finishes")
        gate(s.worstResidual < 0.01, "energy books balance within 1%")
    }

    // #9: a block driven by a grip rubbing a light block (grip nodes are prescribed, so infinitely heavy).
    if wanted("grip") {
        var scene = AssemblyScene()
        var driver = AssemblyPart("Gripped block", center: Point(0, 0.003 + 2e-6), size: Point(0.02, 0.006))
        driver.material = Material(young: 5e8, density: 100, poisson: 0.3)
        driver.grip = AssemblyPart.Grip(edge: .top, velocity: Point(0.5, -0.2), ramp: 1e-6)
        driver.friction = 2
        var light = AssemblyPart("Light block", center: Point(0, -0.004), size: Point(0.03, 0.008))
        light.material = Material(young: 5e8, density: 100, poisson: 0.3)
        light.friction = 2
        light.support = .clampBottom
        scene.parts = [driver, light]
        scene.meshResolution = .fine
        scene.duration = 1e-4
        let s = try run(scene)
        print("  " + describe("grip", s))
        gate(s.failure == nil, "run finishes")
        gate(s.minStepLoss >= -1e-6 * s.contactLoss, "friction never does positive work in a step")
        gate(s.worstAbsolute < 0.01 * s.contactLoss, String(format: "energy books balance within 1%% of the friction work (off by %.3g J/m)", s.worstAbsolute))
    }

    // #11: approach damper switched on (debug setting): its work must be booked.
    if wanted("damping") {
        AssemblySimulation.approachDamping = 0.3
        defer { AssemblySimulation.approachDamping = 0 }
        var scene = AssemblyScene()
        var bench = AssemblyPart("Bench", center: Point(0, -0.005), size: Point(0.06, 0.01))
        bench.material = Material(young: 5e8, density: 1000, poisson: 0.3)
        bench.support = .fixed
        var block = AssemblyPart("Block", center: Point(0, 0.004 + 2e-6), size: Point(0.012, 0.008))
        block.material = Material(young: 5e8, density: 1000, poisson: 0.3)
        block.velocity = Point(0, -3)
        scene.parts = [bench, block]
        scene.meshResolution = .fine
        scene.duration = 1e-4
        let s = try run(scene)
        print("  " + describe("damping", s))
        gate(s.failure == nil, "run finishes")
        gate(s.contactLoss > 0, "damper work is booked")
        gate(s.worstResidual < 0.01, "energy books balance within 1%")
    }

    // Follow-up review #3: two prescribed sides touching (gripped nodes pushed into a fixture) with the approach damper
    // on. Both sides are infinitely heavy, so the damper has nothing to act on and must stay out.
    if wanted("prescribed") {
        AssemblySimulation.approachDamping = 0.3
        defer { AssemblySimulation.approachDamping = 0 }
        var scene = AssemblyScene()
        var bench = AssemblyPart("Bench", center: Point(0, -0.005), size: Point(0.06, 0.01))
        bench.material = Material(young: 5e8, density: 1000, poisson: 0.3)
        bench.support = .fixed
        var block = AssemblyPart("Gripped block", center: Point(0, 0.004 + 2e-6), size: Point(0.012, 0.008))
        block.material = Material(young: 5e8, density: 1000, poisson: 0.3)
        block.grip = AssemblyPart.Grip(edge: .bottom, velocity: Point(0.2, -0.5), ramp: 1e-6)
        scene.parts = [bench, block]
        scene.meshResolution = .fine
        scene.duration = 1e-4
        let s = try run(scene, until: 20e-6)
        print("  " + describe("prescribed", s))
        gate(s.failure == nil, "run finishes")
        gate(s.contactLoss.isFinite && abs(s.contactLoss) < 1, String(format: "damper and friction work stay small (%.3g J/m)", s.contactLoss))
        gate(s.peakKinetic < 1, String(format: "kinetic energy stays small (%.3g J/m)", s.peakKinetic))
    }

    print("Friction review check " + (passed ? "PASSED" : "FAILED"))
    return passed
}
