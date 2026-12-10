import Foundation
import ImpactPhysics

/// Realism audit checks 6, 7, 8 and 10 (research/realism-audit/AUDIT_PLAN.md, Part A). Check 9 is not built (see the plan).
/// Called from `realismAudit`; `report` is that function's line printer so verdicts and the summary tally stay in one place.
/// AUDIT-ONLY: nothing here asserts or exits non-zero; a missed tolerance is a result.
typealias AuditReport = (_ id: String, _ what: String, _ run: String, _ values: String, _ error: Double?,
                         _ tolerance: String, _ pass: Bool?, _ kind: String) -> Void

private func auditScene(_ document: [String: Any]) throws -> AssemblyScene {
    try AssemblyScene.document(try JSONSerialization.data(withJSONObject: document))
}

private func polygon(_ points: [(Double, Double)]) -> [[Double]] { points.map { [$0.0, $0.1] } }

private func circlePoints(_ radius: Double, _ count: Int) -> [[Double]] {
    (0..<count).map { k in
        let a = 2 * Double.pi * Double(k) / Double(count)
        return [radius * cos(a), radius * sin(a)]
    }
}

/// Runs until `stop` says so, the scene's duration ends, a step is rejected, or the wall-clock cap passes.
/// Returns nil when the run ended normally (stop condition or duration), else the reason it did not.
private func advance(_ sim: inout AssemblySimulation, clock: Date, cap: Double, stop: (AssemblySimulation) -> Bool) -> String? {
    let end = sim.scene.duration - 1e-15
    while sim.time < end {
        if !sim.step() { return sim.failure ?? "step rejected at \(sim.time) s" }
        if stop(sim) { return nil }
        if Date().timeIntervalSince(clock) > cap { return "stopped at the \(Int(cap)) s time cap, t = \(sim.time) s" }
    }
    return nil
}

private func info(_ id: String, _ what: String, _ run: String, _ values: String, note: String) {
    print("AUDIT \(id) | \(what) | \(run) | \(values) | - | \(note) | INFO (not scored)")
}

func realismAuditUpper(wanted: (String) -> Bool, quick: Bool, report: AuditReport) {
    if wanted("6") { check6(quick: quick, report: report) }
    if wanted("7") { check7(quick: quick, report: report) }
    if wanted("8") { check8(quick: quick, report: report) }
    if wanted("9") {
        print("Check 9: NOT BUILT. The table needs a strip bent to a uniform curvature and then released at one end. The app has no")
        print("  way to start a body pre-bent, and a grip only moves at a steady speed (it cannot let go), so the benchmark cannot be set")
        print("  up without a core change. See research/realism-audit/RESULTS.md for what was done instead.")
        info("9", "curvature wave after release (1.428 x)", "not built", "needs a pre-bent start or a releasable grip", note: "table: +-10%")
    }
    if wanted("10") { check10(quick: quick, report: report) }
}

// MARK: 6. Taylor-style upsetting of a plane-strain copper bar (Wu et al. 2024, section 5.8 set-up).

private func check6(quick: Bool, report: AuditReport) {
    print("Check 6: plane-strain copper bar 30 x 6 mm hits a rigid frictionless wall end-on at 227 m/s; E 117 GPa, nu 0.35, 8930 kg/m3,")
    print("  yield 0.4 GPa, linear hardening 0.1 GPa (the reference's numbers). Full bar, not a symmetry half. Read at 60 us (the file format's shortest run is 100 us, so the run stops at 60).")
    print("  The reference's final outline is a figure; its numbers could not be read here, so length and foot width are reported, not scored.")
    var lengths: [Double] = []
    for resolution in quick ? ["x4"] : ["x4", "x6"] {
        let document: [String: Any] = [
            "duration": 1e-4, "meshResolution": resolution,
            "parts": [
                ["name": "Bar", "size": [0.03, 0.006], "center": [0.0155, 0], "velocity": [-227.0, 0.0], "friction": 0.0,
                 "material": ["young": 117e9, "density": 8930, "poisson": 0.35],
                 "plasticity": ["response": "Elastoplastic", "table": ["points": [[0.0, 4e8], [1.0, 5e8]]]]],
                ["name": "Rigid wall", "size": [0.02, 0.06], "center": [-0.0105, 0], "support": "fixed", "friction": 0.0,
                 "material": ["profile": "structural-steel-a36", "elasticOnly": true]]
            ]
        ]
        let clock = Date()
        do {
            let scene = try auditScene(document)
            var sim = try AssemblySimulation(scene)
            let problem = advance(&sim, clock: clock, cap: 900) { $0.time >= 6e-5 }
            let run = String(format: "%@, %.0f s", resolution, Date().timeIntervalSince(clock))
            if let problem { report("6", "Taylor bar", run, problem, nil, "info", nil, "stop"); continue }
            let xs = sim.body(0).position.map(\.x), ys = sim.body(0).position.map(\.y)
            let xmin = xs.min() ?? 0, xmax = xs.max() ?? 0
            let length = xmax - xmin
            var footLow = Double.infinity, footHigh = -Double.infinity
            for (x, y) in zip(xs, ys) where x <= xmin + 0.0005 { footLow = min(footLow, y); footHigh = max(footHigh, y) }
            let foot = footHigh - footLow
            let widest = (ys.max() ?? 0) - (ys.min() ?? 0)
            let e = sim.energies
            let ledger = abs(e.total - sim.initialEnergy) / max(sim.initialEnergy, 1e-30)
            lengths.append(length)
            let estimate = exp(-8930 * 227 * 227 / (2 * 4e8))
            let l0 = 0.03 * estimate
            var values = String(format: "length %.2f mm (%.3f of 30 mm), foot width %.2f mm, widest %.2f mm (start 6), ", 1000 * length, length / 0.03, 1000 * foot, 1000 * widest)
            values += String(format: "energy ledger off by %.2e of the start energy, bar still moving at %.1f m/s; ", ledger, sim.body(0).centerVelocity.x)
            values += String(format: "1D Taylor estimate with the initial yield %.3f (%.2f mm; not a plane-strain number)", estimate, 1000 * l0)
            info("6", "Taylor bar length and foot at 60 us", run, values, note: "ref 10%/15% needs the figure")
            if ledger > 0.02 { report("6-ledger", "energy ledger", run, String(format: "off by %.2f%% of the start energy", 100 * ledger), ledger, "2%", false, "quiet, energy not conserved") }
            else { report("6-ledger", "energy ledger", run, String(format: "off by %.2e of the start energy", ledger), ledger, "2%", true, "quiet") }
        } catch {
            report("6", "Taylor bar", resolution, "could not start: \(error)", nil, "info", nil, "stop")
        }
    }
    if lengths.count == 2 {
        let change = abs(lengths[1] / lengths[0] - 1)
        info("6-mesh", "length, x6 against x4", "both meshes", String(format: "%.2f%% apart", 100 * change), note: "info")
    }
}

// MARK: 7. Central slit: remote stress at crack growth vs Griffith.

private func check7(quick: Bool, report: AuditReport) {
    let young = 1e9, poisson = 0.2, strength = 1e7, energy = 400.0
    let width = 0.2, height = 0.4, halfSlit = 0.024
    let planeStrainModulus = young / (1 - poisson * poisson)
    // Finite-width correction for a central crack (Feddersen secant): K = sigma sqrt(pi a) sqrt(sec(pi a / W)).
    let secant = 1 / cos(Double.pi * halfSlit / width)
    let griffith = (planeStrainModulus * energy / (Double.pi * halfSlit * secant)).squareRoot()
    let zone = planeStrainModulus * energy / (strength * strength)
    print("Check 7: plate \(Int(1000 * width)) x \(Int(1000 * height)) mm, central slit 2a = \(Int(2000 * halfSlit)) mm, E \(young / 1e9) GPa, nu \(poisson), plane strain,")
    print(String(format: "  cracking strength %.0f MPa, energy %.0f J/m2. Bottom clamped, top pulled at 0.4 m/s after a 1.5 ms ramp (the load rises over ~6 wave crossings of the plate; the finer mesh is not run in CI, it needs about an hour).", strength / 1e6, energy))
    print(String(format: "  Griffith stress with the finite-width factor: %.3f MPa. Process-zone length E' Gc / strength^2 = %.2f mm (slit half-length %.0f mm).", griffith / 1e6, 1000 * zone, 1000 * halfSlit))
    let slitHalfWidth = 0.001
    let a = halfSlit, w = slitHalfWidth
    let slit = polygon([(-a, 0), (-a + w, -w), (a - w, -w), (a, 0), (a - w, w), (-a + w, w)])
    let outer = polygon([(-width / 2, -height / 2), (width / 2, -height / 2), (width / 2, height / 2), (-width / 2, height / 2)])
    for mesh in [0.002] {
        let document: [String: Any] = [
            "duration": 0.008,
            "parts": [
                ["name": "Plate", "shape": "outline", "center": [0, 0], "support": "clampBottom",
                 "outline": ["outer": outer, "holes": [slit], "meshSize": mesh],
                 "material": ["young": young, "density": 1000, "poisson": poisson],
                 "fracture": ["strength": strength, "energy": energy],
                 "grip": ["edge": "top", "velocity": [0.0, 0.4], "ramp": 0.0015]]
            ]
        ]
        let label = String(format: "mesh %.1f mm (%.1f elements across the process zone)", 1000 * mesh, zone / mesh)
        let clock = Date()
        do {
            var sim = try AssemblySimulation(try auditScene(document))
            var onset: (time: Double, stress: Double)?
            var growth: (time: Double, stress: Double, length: Double)?
            var peak = 0.0
            print(String(format: "  [%@: %d elements, dt %.3g us, set by %@ in %@]", label, sim.body(0).mesh.elements.count, 1e6 * sim.dt, sim.timestep.cause.rawValue, sim.timestep.bodyName))
            let problem = advance(&sim, clock: clock, cap: 1200) { s in
                let stress = abs(s.gripReaction(0).y) / width
                peak = max(peak, stress)
                guard let r = s.fractureReading(0) else { return false }
                if onset == nil && r.insertedEdges > 0 { onset = (s.time, stress) }
                if growth == nil && r.crackLength >= 0.25 * halfSlit { growth = (s.time, stress, r.crackLength) }
                return growth != nil
            }
            let run = String(format: "%@, %d elements, dt %.3g us, %.0f s", label, sim.body(0).mesh.elements.count, 1e6 * sim.dt, Date().timeIntervalSince(clock))
            if let problem {
                let reached = String(format: "%@; remote stress reached %.3f MPa at %.2f ms (Griffith %.3f MPa); first seam %@", problem, peak / 1e6, 1000 * sim.time, griffith / 1e6, onset.map { String(format: "at %.3f MPa", $0.stress / 1e6) } ?? "not yet")
                report("7", "slit crack growth", run, reached, nil, "15%", nil, "stop"); continue
            }
            guard let g = growth else {
                report("7", "slit crack growth", run, String(format: "no growth by %.1f ms; peak remote stress %.3f MPa vs Griffith %.3f MPa", 1000 * sim.time, peak / 1e6, griffith / 1e6),
                       nil, "15%", false, "quiet, plate never cracked (or crack stuck)")
                continue
            }
            let err = abs(g.stress / griffith - 1)
            let onsetText = onset.map { String(format: "first seam at %.3f MPa (%.0f us)", $0.stress / 1e6, 1e6 * $0.time) } ?? "no seam before growth"
            report("7", "remote stress at crack growth vs Griffith sqrt(E' Gc / (pi a sec))", run,
                   String(format: "measured %.3f MPa vs %.3f MPa; %@; growth reached %.2f mm at %.0f us; peak %.3f MPa", g.stress / 1e6, griffith / 1e6, onsetText, 1000 * g.length, 1e6 * g.time, peak / 1e6),
                   err, "15%", err <= 0.15, g.stress < griffith ? "quiet, cracks too easily (strength-driven or mesh-driven onset)" : "quiet, too hard to crack")
        } catch {
            report("7", "slit crack growth", label, "could not start: \(error)", nil, "15%", nil, "stop")
        }
    }
}

// MARK: 8. Thin brittle ring pressurised until it opens.

private func check8(quick: Bool, report: AuditReport) {
    let inner = 0.020, outer = 0.021, strength = 1e8
    let mean = (inner + outer) / 2, thickness = outer - inner
    let thin = strength * thickness / mean
    let lame = strength * (outer * outer - inner * inner) / (outer * outer + inner * inner)
    print(String(format: "Check 8: brittle ring, inner radius %.0f mm, wall %.0f mm (t/R %.3f), plane strain (axially restrained tube). Cracking strength %.0f MPa,", 1000 * inner, 1000 * thickness, thickness / mean, strength / 1e6))
    print(String(format: "  E 30 GPa, nu 0.2. Sealed uniform-gas pocket filled slowly (3 ms ramp, about 5 MPa per ms; ring rings in ~37 us). Expected gauge burst pressure: thin wall S t/R_mean %.3f MPa; Lame inner-wall peak %.3f MPa.", thin / 1e6, lame / 1e6))
    print("  No seam is drawn: every wall point is equally stressed, so the mesh picks where the first crack starts.")
    for mesh in quick ? [0.00035] : [0.00035, 0.00025] {
        let document: [String: Any] = [
            "duration": 0.003,
            "parts": [
                ["name": "Ring", "shape": "outline", "center": [0, 0],
                 "outline": ["outer": circlePoints(outer, 360), "holes": [circlePoints(inner, 340)], "meshSize": mesh],
                 "material": ["young": 3e10, "density": 2500, "poisson": 0.2],
                 "fracture": ["strength": strength, "energy": 50.0],
                 "gasPocket": ["pressure": 101_325.0, "temperature": 293.15,
                               "release": ["trigger": "time", "triggerValue": 0.0, "duration": 0.003, "energyPerKilogram": 1.0e6,
                                           "fillDensity": 37.5, "gasPerKilogram": 0.0, "gasShare": 1.0]]]
            ]
        ]
        let label = String(format: "mesh %.2f mm (%.0f elements across the wall)", 1000 * mesh, thickness / mesh)
        let clock = Date()
        do {
            var sim = try AssemblySimulation(try auditScene(document))
            var firstCrack: Double?
            var peak = 0.0
            let problem = advance(&sim, clock: clock, cap: 900) { s in
                let p = s.gasPocketReading(0)?.pressure ?? 0
                peak = max(peak, p)
                if firstCrack == nil, (s.fractureReading(0)?.insertedEdges ?? 0) > 0 { firstCrack = p }
                if let b = s.gasPocketReading(0)?.breachTime, s.time > b + 2e-5 { return true }
                return false
            }
            let run = String(format: "%@, dt %.3g us (set by %@), %.0f s", label, 1e6 * sim.dt, sim.timestep.cause.rawValue, Date().timeIntervalSince(clock))
            if let problem { report("8", "ring opening pressure", run, problem, nil, "15%", nil, "stop"); continue }
            let reading = sim.gasPocketReading(0)
            guard let breach = reading?.breachPressure else {
                report("8", "ring opening pressure", run, String(format: "no through-wall opening; peak gauge pressure %.3f MPa, first seam %@", (peak - 101_325) / 1e6, firstCrack.map { String(format: "%.3f MPa", ($0 - 101_325) / 1e6) } ?? "none"),
                       nil, "15%", false, "quiet, ring never opened")
                continue
            }
            let gauge = breach - 101_325
            let err = abs(gauge / thin - 1)
            let seamText = firstCrack.map { String(format: "first seam at %.3f MPa", ($0 - 101_325) / 1e6) } ?? "no seam logged"
            report("8", "gauge pressure at first through-wall opening vs S t / R", run,
                   String(format: "measured %.3f MPa vs thin-wall %.3f MPa (Lame %.3f MPa); %@; pieces %d; breach at %.0f us", gauge / 1e6, thin / 1e6, lame / 1e6, seamText, sim.fractureReading(0)?.pieces ?? 1, 1e6 * (reading?.breachTime ?? 0)),
                   err, "15%", err <= 0.15, gauge < thin ? "quiet, opens at too low a pressure (wall loading or mesh onset)" : "quiet, opens at too high a pressure")
        } catch {
            report("8", "ring opening pressure", label, "could not start: \(error)", nil, "15%", nil, "stop")
        }
    }
}

// MARK: 10. Doubling the thickness of a slender strip makes it about 8 times stiffer in bending.

private func check10(quick: Bool, report: AuditReport) {
    let span = 0.4, young = 1e9, poisson = 0.2
    print("Check 10: two slender strips, span 400 mm, thickness 20 and 40 mm (span/thickness 20 and 10), E 1 GPa, nu 0.2, plane strain.")
    print("  DIFFERENCE from the table: the app has no pinned support, so each strip is clamped at one end and its other end is moved straight")
    print("  down by a grip (fixed-guided beam, the rig of --bend-rig), not three-point bending. The doubling rule is the same (stiffness ~ h^3).")
    func timoshenko(_ h: Double) -> Double {
        let e = young / (1 - poisson * poisson), g = young / (2 * (1 + poisson)), i = h * h * h / 12
        return 1 / (span * span * span / (12 * e * i) + span / (5.0 / 6 * g * h))
    }
    for resolution in quick ? ["x4"] : ["x4", "x6"] {
        var slopes: [Double] = []
        var failed = false
        for h in [0.02, 0.04] {
            let document: [String: Any] = [
                "duration": 0.4, "meshResolution": resolution,
                "parts": [
                    ["name": "Strip", "size": [span, h], "center": [0, 0], "support": "clampLeft",
                     "material": ["young": young, "density": 1000, "poisson": poisson],
                     "grip": ["edge": "right", "velocity": [0.0, -0.004], "ramp": 0.1]]
                ]
            ]
            let clock = Date()
            do {
                var sim = try AssemblySimulation(try auditScene(document))
                var points: [(Double, Double)] = []
                let problem = advance(&sim, clock: clock, cap: 900) { s in
                    if s.time > 0.2 { points.append((-s.gripDisplacement(0).y, -s.gripReaction(0).y)) }
                    return false
                }
                let run = String(format: "%@, thickness %.0f mm, dt %.3g us, %.0f s", resolution, 1000 * h, 1e6 * sim.dt, Date().timeIntervalSince(clock))
                if let problem { report("10", "strip stiffness", run, problem, nil, "10%", nil, "stop"); failed = true; break }
                let n = Double(points.count)
                let mx = points.reduce(0.0) { $0 + $1.0 } / n, my = points.reduce(0.0) { $0 + $1.1 } / n
                var sxy = 0.0, sxx = 0.0
                for p in points { sxy += (p.0 - mx) * (p.1 - my); sxx += (p.0 - mx) * (p.0 - mx) }
                let slope = sxy / sxx
                slopes.append(slope)
                info("10-stiffness", "fitted stiffness of one strip", run,
                     String(format: "%.4g N/m per m vs Timoshenko %.4g (%+.2f%%)", slope, timoshenko(h), 100 * (slope / timoshenko(h) - 1)), note: "info")
            } catch {
                report("10", "strip stiffness", resolution, "could not start: \(error)", nil, "10%", nil, "stop"); failed = true; break
            }
        }
        if failed || slopes.count != 2 { continue }
        let ratio = slopes[1] / slopes[0]
        let err = abs(ratio / 8 - 1)
        report("10", "stiffness ratio, thickness doubled", resolution,
               String(format: "measured %.3f vs 8 (Timoshenko, with the small shear share: %.3f)", ratio, timoshenko(0.04) / timoshenko(0.02)),
               err, "10%", err <= 0.10, "quiet, wrong thickness trend (bending resolution or support compliance)")
    }
}
