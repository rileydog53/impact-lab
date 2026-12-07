import Foundation
import ImpactPhysics
import simd

/// `--tearing-mesh-trend [copper|tank] [legacy] [gf=<J/m2>]`: does ductile tearing settle as the mesh
/// is refined? Runs the copper plate (steel ball at 500 m/s) at x4, x5, x6 and x7 and the steel pressure tank at three,
/// and prints per run: first tear, torn faces, pieces split by mass (large ≥ 5% of the body, fragments 1–5%, slivers
/// < 1%), tearing energy, hottest element and hottest fragment, energy-ledger error. Then the x4→x5 and x5→x7 changes.
///
/// Variants (A/B against the pre-Dec-2026 rules, for the report only; the app never uses them):
///   legacy        tearing energy ½ × traction × 0.05 mm (the pre-Dec-2026 rule)
///   (none)        current app rule: fixed tearing energy G_f per metal on the crack face
///   soften[=w]    damage softening trial (off in the app): a one-element crack band softens to w (default 0.5), then
///                 the face opens and pays the rest of G_f
///   oneface       add the one-face-per-torn-triangle rule (report step 3.0) to whichever rules are chosen
///   nonlocal[=mm] average each element's damage increment over a fixed radius (report step 3.2, default 3 mm)
///   gate          with nonlocal: an element takes the average only when its own increment is positive
///   gate=stress   with nonlocal: an element takes the average only while it is not in strong compression
///   levels=a,b    copper meshes to run (default 4,5,6,7)
/// `gf=<value>` overrides every metal's G_f (J/m²) for a sensitivity row.
///
/// Numbers are reported, not asserted: this is a trend study, one mesh per size, no random jitter (so no seed spread).
/// A settled trend means the numbers stop depending on the mesh; it does not mean they match real copper or steel.
func tearingMeshTrend(arguments: [String]) throws {
    let soften = arguments.first(where: { $0.hasPrefix("soften") })
    var variant = arguments.contains("legacy") ? "legacy" : soften != nil ? "damage softening" : "current"
    DuctileDamage.legacyTearEnergy = variant == "legacy"
    // Since Dec 6 2026 each AssemblySimulation sets DuctileDamage.softeningOff from its scene's damageSoftening when it
    // starts, so the variant has to travel on the scene (see `tearingTrendScene`); setting the switch here alone is
    // overwritten. The switch is still set here so the variant label below reads it.
    let softening = soften != nil && variant != "legacy"
    DuctileDamage.softeningOff = !softening
    if let w = soften?.split(separator: "=").last.flatMap({ Double($0) }) { DuctileDamage.maximumSoftening = w }
    if !DuctileDamage.softeningOff { variant += String(format: " to w = %.2f", DuctileDamage.maximumSoftening) }
    DuctileDamage.oneFacePerTear = arguments.contains("oneface")
    if DuctileDamage.oneFacePerTear { variant += " + one face per torn triangle" }
    if let nonlocal = arguments.first(where: { $0.hasPrefix("nonlocal") }) {
        DuctileDamage.nonlocalRadius = 1e-3 * (nonlocal.split(separator: "=").last.flatMap { Double($0) } ?? 3)
        variant += String(format: " + nonlocal damage over %.2f mm", 1e3 * DuctileDamage.nonlocalRadius)
        DuctileDamage.nonlocalGate = arguments.contains("gate=stress") ? 2 : arguments.contains("gate") ? 1 : 0
        if DuctileDamage.nonlocalGate == 1 { variant += " (gated by the element's own increment)" }
        if DuctileDamage.nonlocalGate == 2 { variant += " (gated by the element's own stress: not strong compression)" }
    }
    if let gf = arguments.first(where: { $0.hasPrefix("gf=") }).flatMap({ Double($0.dropFirst(3)) }) {
        DuctileDamage.tearEnergyOverride = gf
    }
    let wantCopper = !arguments.contains("tank"), wantTank = !arguments.contains("copper")
    print("Tearing mesh trend, rules: \(variant)\(DuctileDamage.tearEnergyOverride.map { String(format: ", G_f overridden to %.0f J/m²", $0) } ?? "")")

    struct Row { var label = ""; var firstTear: Double?; var torn = 0; var large = 0; var fragments = 0; var slivers = 0
        var fracture = 0.0; var bulk = 0.0; var hottest = 0.0; var hottestFragment: Double?; var ledger = 0.0; var seconds = 0.0
        var breach: Double?; var stopped: String?; var crushed = 0; var through: Double?; var blocked: Bool? }

    func run(_ base: AssemblyScene, label: String, timeout: Double) throws -> Row {
        let clock = Date()
        let scene = tearingTrendScene(base, softening: softening)
        var s = try AssemblySimulation(scene, refinement: scene.resolution.rawValue, stepLimit: .infinity)
        var row = Row(label: label)
        func centre(_ b: Body) -> Point { b.position.reduce(Point.zero, +) / Double(b.position.count) }
        let ballStart = s.bodyCount > 1 ? centre(s.body(1)) : .zero
        let plateStart = s.body(0).position
        var trace: [String] = []
        var stepCount = 0
        while s.step() {
            stepCount += 1
            if s.time > 1.6e-4, stepCount % 1500 == 0 {
                // Fastest node in any body, for the stop diagnosis below (last 12 samples kept).
                var fastest = 0.0, at = Point.zero, kin = 0.0, fastBody = 0, over = 0
                for b in 0..<s.bodyCount {
                    let body = s.body(b)
                    for n in body.velocity.indices {
                        let v = simd_length(body.velocity[n])
                        if v > 1000 { over += 1 }
                        if v > fastest { fastest = v; at = body.position[n]; fastBody = b }
                    }
                }
                kin = s.energies.kinetic
                trace.append(String(format: "t %.3f µs dt %.4g µs K %.4g fastest node %.4g m/s (body %d) at (%.2f, %.2f) mm, %d nodes over 1000 m/s", 1e6 * s.time, 1e6 * s.dt, kin, fastest, fastBody, 1e3 * at.x, 1e3 * at.y, over))
                if trace.count > 120 { trace.removeFirst() }
            }
            let e = s.energies
            row.ledger = max(row.ledger, abs(e.total - s.initialEnergy) / (s.initialEnergy + e.pocketReleased))
            if Date().timeIntervalSince(clock) > timeout { row.stopped = String(format: "time limit at %.1f µs", 1e6 * s.time); break }
        }
        if let failure = s.failure { row.stopped = "STOPPED (a crash, not a quiet error): \(failure)" }
        if s.failure != nil { for line in trace { print("    trace " + line) } }
        if s.failure != nil, let rejected = s.rejectedEnergy {
            // Which energy term jumped in the step that was refused (J/m, trial minus last accepted).
            let before = s.energies
            func d(_ a: Double, _ b: Double) -> Double { a - b }
            print(String(format: "    refused step at %.3f µs: ΔK %+.4g, Δelastic %+.4g, Δcontact %+.4g, Δhardening %+.4g, Δplastic %+.4g, Δfracture %+.4g, Δcohesive %+.4g, Δviscous %+.4g, ΔpocketGas %+.4g, ΔpocketHeat %+.4g, ΔpocketReleased %+.4g, ΔpocketVented %+.4g, Δtotal %+.4g; starting energy %.4g",
                         1e6 * (s.time + s.dt), d(rejected.kinetic, before.kinetic), d(rejected.elastic, before.elastic),
                         d(rejected.contact, before.contact), d(rejected.hardening, before.hardening), d(rejected.plastic, before.plastic),
                         d(rejected.fracture, before.fracture), d(rejected.cohesive, before.cohesive), d(rejected.viscous, before.viscous),
                         d(rejected.pocketGas, before.pocketGas), d(rejected.pocketHeat, before.pocketHeat),
                         d(rejected.pocketReleased, before.pocketReleased), d(rejected.pocketVented, before.pocketVented),
                         d(rejected.total, before.total), s.initialEnergy))
        }
        let reading = s.fractureReading(0)
        row.firstTear = reading?.firstTear
        row.torn = reading?.tornEdges ?? 0
        let pieces = s.materialPieces(0)
        let total = pieces.reduce(0) { $0 + $1.mass }
        row.large = pieces.filter { $0.mass >= 0.05 * total }.count
        row.fragments = pieces.filter { $0.mass >= 0.01 * total && $0.mass < 0.05 * total }.count
        row.slivers = pieces.filter { $0.mass < 0.01 * total }.count
        row.hottestFragment = pieces.filter { $0.mass < 0.05 * total }.compactMap(\.temperature).max()
        row.fracture = s.energies.fracture
        row.bulk = s.bulkTearingWork(0)
        row.hottest = s.temperatureField(0).max() ?? 0
        row.breach = s.gasPocketReadings.first?.breachTime
        row.crushed = reading?.peakCrushedFaces ?? 0
        if s.bodyCount > 1 {
            // Explicit perforation check: how far the striker's centre ended past the plate's far (unstrained) face,
            // along its starting direction of travel, from positions at the start of the run. Positive = it went through.
            let plate = plateStart, ball = s.body(1), start = ballStart
            let plateCentre = plate.reduce(Point.zero, +) / Double(plate.count)
            let travel = simd_normalize(plateCentre - start)
            let far = plate.map { simd_dot($0 - plateCentre, travel) }.max() ?? 0
            row.through = simd_dot(centre(ball) - plateCentre, travel) - far
            // Stricter: is any triangle of the plate's largest piece still in front of the ball (ahead of its centre
            // along the travel direction, within one ball radius sideways)? If so, the plate has bulged, not been
            // punched through.
            let body = s.body(0), ids = s.elementPieces(0)
            var mass: [Int: Double] = [:]
            for (e, t) in body.mesh.elements.enumerated() { mass[ids[e], default: 0] += t.area }
            if let main = mass.max(by: { $0.value < $1.value })?.key {
                let radius = ball.position.map { simd_distance($0, centre(ball)) }.max() ?? 0
                let c = centre(ball)
                row.blocked = body.mesh.elements.indices.contains { e in
                    guard ids[e] == main else { return false }
                    let t = body.mesh.elements[e]
                    let m = (body.position[t.a] + body.position[t.b] + body.position[t.c]) / 3
                    let along = simd_dot(m - c, travel), side = abs(simd_dot(m - c, Point(-travel.y, travel.x)))
                    return along > 0 && side < radius
                }
            }
        }
        row.seconds = Date().timeIntervalSince(clock)
        return row
    }

    func show(_ r: Row) {
        let tear = r.firstTear.map { String(format: "%.1f µs", 1e6 * $0) } ?? "none"
        let frag = r.hottestFragment.map { String(format: "%+.0f °C", $0 - 294) } ?? "n/a"
        print(String(format: "  %@: first tear %@%@, torn faces %d, pieces %d large + %d fragments (1-5%%) + %d slivers (<1%%), tearing energy %.1f J/m (faces %.1f + softening band %.1f), hottest element %+.0f °C, hottest small piece %@, ledger %.3f%%, %.0f s%@",
                     r.label, tear, r.breach.map { String(format: ", breach %.1f µs", 1e6 * $0) } ?? "", r.torn, r.large, r.fragments,
                     r.slivers, r.fracture + r.bulk, r.fracture, r.bulk, r.hottest - 294, frag, 100 * r.ledger, r.seconds, r.stopped.map { " [\($0)]" } ?? "")
              + (r.crushed > 0 ? ", crushed closed faces (peak at once) \(r.crushed)" : "")
              + (r.through.map { String(format: ", ball centre %@ the far face by %.1f mm", $0 > 0 ? "PAST" : "short of", 1e3 * abs($0)) } ?? "")
              + (r.blocked.map { $0 ? ", NOT THROUGH (main plate still in front of the ball)" : ", ball THROUGH (no main-plate material in front)" } ?? ""))
    }

    func trend(_ rows: [Row]) {
        guard rows.count >= 3 else { return }
        func change(_ a: Double?, _ b: Double?) -> String {
            guard let a, let b, a != 0 else { return "n/a" }
            return String(format: "%+.0f%%", 100 * (b - a) / abs(a))
        }
        let pick: [(String, (Row) -> Double?)] = [
            ("first tear", { $0.firstTear }), ("large+fragments", { Double($0.large + $0.fragments) }),
            ("all pieces", { Double($0.large + $0.fragments + $0.slivers) }), ("tearing energy", { $0.fracture + $0.bulk }),
            ("hottest element rise", { $0.hottest - 294 })]
        for i in 1..<rows.count {
            let a = rows[i - 1], b = rows[i]
            print("    \(a.label) → \(b.label): " + pick.map { "\($0.0) \(change($0.1(a), $0.1(b)))" }.joined(separator: ", "))
        }
    }

    if wantCopper {
        print("Copper plate (8 x 60 mm) struck by a 10 mm elastic steel ball at 500 m/s:")
        var rows: [Row] = []
        let levels = arguments.first(where: { $0.hasPrefix("levels=") }).map { $0.dropFirst(7).split(separator: ",").compactMap { Int($0) } } ?? [4, 5, 6, 7]
        for level in levels {
            let scene = DuctileTearingScene.copperPlate(speed: 500, resolution: level)
            let r = try run(scene, label: String(format: "x%d (%.2f mm)", level, 9.0 / Double(level)), timeout: 900)
            show(r); rows.append(r)
        }
        trend(rows)
    }
    if wantTank {
        print("Steel pressure tank (1045 steel, 60 mm pipe, 3.7 mm wall, gas ramp):")
        var rows: [Row] = []
        let wanted = arguments.first(where: { $0.hasPrefix("sizes=") })?.dropFirst(6).split(separator: ",").compactMap { Double($0) }.map { $0 / 1000 }
        for size in wanted ?? [0.0014, 0.001, 0.0007] {
            var doc = VesselExample.tankBurst.documentObject()
            var parts = doc["parts"] as! [[String: Any]]
            var outline = parts[0]["outline"] as! [String: Any]
            outline["meshSize"] = size
            parts[0]["outline"] = outline
            doc["parts"] = parts
            let scene = try AssemblyScene.document(try JSONSerialization.data(withJSONObject: doc))
            let r = try run(scene, label: String(format: "%.1f mm", 1000 * size), timeout: 1200)
            show(r); rows.append(r)
        }
        trend(rows)
    }
    print("Trend only: one mesh per size, no jitter seeds. Settled means the numbers stop moving with the mesh, not that they match a real test.")
}

/// The scene a tearing trend runs: the damage softening trial goes on the scene itself, because AssemblySimulation sets
/// `DuctileDamage.softeningOff` from `scene.damageSoftening` every time a run starts. Off leaves the scene as it was.
func tearingTrendScene(_ scene: AssemblyScene, softening: Bool) -> AssemblyScene {
    guard softening else { return scene }
    var copy = scene
    copy.damageSoftening = true
    return copy
}
