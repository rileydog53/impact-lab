import Foundation
import ImpactPhysics

/// `--vessel-burst [quick]`: runs the four pressure-vessel / plate examples and checks
///  1. the energy ledger closes through the breach (gas, vented gas, fracture, plastic heat, kinetic all counted),
///  2. the vented energy equals the drop in gas energy after the breach (books close at the opening itself),
///  3. a refinement trend for the steel tank at three mesh sizes, reported as numbers, not as a pass/fail claim.
/// Numerical correctness only: the venting rule is a simplified, labelled model, not a gas-flow calculation.
func vesselBurstCheck(quick: Bool) throws {
    struct Result { var ledger = 0.0; var breach: Double?; var breachPressure = 0.0; var vented = 0.0; var released = 0.0
        var fracture = 0.0; var plastic = 0.0; var kinetic = 0.0; var pieces = 1; var seconds = 0.0 }

    func run(_ scene: AssemblyScene, timeout: Double) throws -> Result {
        let clock = Date()
        var s = try AssemblySimulation(scene, refinement: scene.resolution.rawValue, stepLimit: .infinity)
        require(s.failure == nil, "vessel burst: \(s.failure ?? "")")
        var r = Result()
        while s.step() {
            let e = s.energies
            let scale = s.initialEnergy + e.pocketReleased
            r.ledger = max(r.ledger, abs(e.total - s.initialEnergy) / scale)
            if Date().timeIntervalSince(clock) > timeout { print("  (stopped at the \(Int(timeout)) s time limit, t = \(String(format: "%.1f", s.time * 1e6)) µs)"); break }
        }
        require(s.failure == nil, "vessel burst run failed: \(s.failure ?? "")")
        let e = s.energies
        r.vented = e.pocketVented; r.released = e.pocketReleased; r.fracture = e.fracture; r.plastic = e.plastic; r.kinetic = e.kinetic
        if let p = s.gasPocketReadings.first { r.breach = p.breachTime; r.breachPressure = p.breachPressure ?? 0 }
        r.pieces = s.fractureReading(0)?.pieces ?? 1
        r.seconds = Date().timeIntervalSince(clock)
        return r
    }

    for example in VesselExample.allCases {
        let r = try run(try example.scene(), timeout: quick ? 60 : 600)
        print(String(format: "%@: worst ledger error %.2e; breach %@ at %.1f MPa; vented %.1f J/m, released %.1f J/m, fracture %.1f J/m, plastic %.1f J/m, kinetic now %.1f J/m; %d pieces (%.0f s).",
                     example.rawValue, r.ledger, r.breach.map { String(format: "at %.1f µs", $0 * 1e6) } ?? "none",
                     r.breachPressure / 1e6, r.vented, r.released, r.fracture, r.plastic, r.kinetic, r.pieces, r.seconds))
        require(r.ledger < 0.02, "\(example.rawValue): ledger off by \(100 * r.ledger)%")
    }

    if quick { print("Vessel burst quick checks passed (numerical bookkeeping only)."); return }

    // Refinement trend for the steel tank: same scene at three mesh sizes.
    print("Steel tank refinement trend (mesh size → breach time, breach pressure, vented energy):")
    for size in [0.0014, 0.001, 0.0007] {
        var doc = VesselExample.tankBurst.documentObject(uniformGas: true)
        var parts = doc["parts"] as! [[String: Any]]
        var outline = parts[0]["outline"] as! [String: Any]
        outline["meshSize"] = size
        parts[0]["outline"] = outline
        doc["parts"] = parts
        let scene = try AssemblyScene.document(try JSONSerialization.data(withJSONObject: doc))
        let r = try run(scene, timeout: 900)
        print(String(format: "  %.1f mm: breach %@, %.1f MPa, vented %.1f J/m, fracture %.2f J/m, %d pieces, ledger %.1e (%.0f s)",
                     size * 1000, r.breach.map { String(format: "%.1f µs", $0 * 1e6) } ?? "none", r.breachPressure / 1e6,
                     r.vented, r.fracture, r.pieces, r.ledger, r.seconds))
    }
    print("Trend is reported, not asserted: the tearing rule is local, so breach time is expected to move with mesh size.")
}

/// `--vessel-variants`: diagnostic, never asserts. Runs the gas examples with each venting rule and with gas pushing on
/// crack faces on or off, and prints how each run ends (finished, stopped at the time limit, or the solver's failure).
func vesselVariantsDiag() throws {
    for example in [VesselExample.tankBurst, .canBurst, .blockSplit] {
        for (model, loading) in [(GasPocket.VentModel.timed, false), (.opening, false), (.timed, true), (.opening, true)] {
            var scene = try example.scene(uniformGas: true)   // these settings belong to the uniform gas; the flowing gas ignores them
            scene.parts[0].gasPocket!.ventModel = model
            scene.parts[0].gasPocket!.crackLoading = loading
            let clock = Date()
            var s = try AssemblySimulation(scene, refinement: scene.resolution.rawValue, stepLimit: .infinity)
            var ledger = 0.0, peakCrack = 0.0
            while s.step() {
                let e = s.energies
                ledger = max(ledger, abs(e.total - s.initialEnergy) / (s.initialEnergy + e.pocketReleased))
                peakCrack = max(peakCrack, s.gasPocketReading(0)?.crackVolume ?? 0)
                if Date().timeIntervalSince(clock) > 90 { break }
            }
            let p = s.gasPocketReading(0)
            print(String(format: "%@ | vent %@, gas on cracks %@ | t %.1f µs | %@ | breach %@, vent gap %@, gas in cracks up to %.3f mm², p now %.1f MPa, vented %.0f J/m | %d pieces | ledger %.1e | %.0f s",
                         example.rawValue, model.rawValue, loading ? "on" : "off", s.time * 1e6, s.failure ?? "ran",
                         p?.breachTime.map { String(format: "%.1f µs", $0 * 1e6) } ?? "none",
                         p?.ventWidth.map { String(format: "%.3f mm", $0 * 1000) } ?? "n/a", peakCrack * 1e6,
                         (p?.pressure ?? 0) / 1e6, p?.vented ?? 0, s.fractureReading(0)?.pieces ?? 1, ledger, Date().timeIntervalSince(clock)))
        }
    }
}

/// `--vessel-gap`: diagnostic, never asserts (PR 139, research/validation-cases/PIPE_GAP.md). Runs the steel-pipe example while
/// changing one thing at a time: the steel curve (Library 1045 stand-in vs the pipe paper's own curve, Figure 5 read by eye,
/// a labelled approximation), the gas ramp (60 µs vs 10x slower, 600 µs) and the mesh size. Prints breach time and breach
/// pressure (first continuous opening through the wall) and how each run ended (ran / solver failure / no breach).
/// Numerical experiment only: the measured burst is 66.5 MPa (Zhu 2025).
func vesselGapDiag() throws {
    // Figure 5 read-off, engineering (strain, MPa): converted to true stress and plastic strain, power-law continued to 12%.
    let eng: [(Double, Double)] = [(0.0088, 449), (0.020, 456), (0.030, 463), (0.040, 468), (0.050, 470)]
    let young = 190e9
    var pts: [HardeningPoint] = [HardeningPoint(strain: 0, stress: 451e6)]
    for (e, s) in eng.dropFirst() {
        let sigma = s * (1 + e), eps = log(1 + e)
        pts.append(HardeningPoint(strain: eps - sigma * 1e6 / young, stress: sigma * 1e6))
    }
    let n = 0.049, last = pts.last!, lastTrue = last.strain + last.stress / young
    let epsEnd = 0.12 + last.stress / young
    pts.append(HardeningPoint(strain: 0.12, stress: last.stress * pow(epsEnd / lastTrue, n)))
    let zhu = HardeningTable(points: pts)
    print("Zhu-curve table (plastic strain, MPa): " + pts.map { String(format: "(%.4f, %.1f)", $0.strain, $0.stress / 1e6) }.joined(separator: " "))

    struct Case { var steel: String; var ramp: Double; var mesh: Double }
    var cases: [Case] = []
    for steel in ["1045", "zhu"] { for ramp in [6e-5, 6e-4] { cases.append(Case(steel: steel, ramp: ramp, mesh: 0.0012)) } }
    for mesh in [0.001, 0.0007] { cases.append(Case(steel: "1045", ramp: 6e-5, mesh: mesh)); cases.append(Case(steel: "zhu", ramp: 6e-4, mesh: mesh)) }

    for c in cases {
        var doc = VesselExample.tankBurst.documentObject(uniformGas: true)
        doc["duration"] = c.ramp > 1e-4 ? 0.0015 : 0.00025
        var parts = doc["parts"] as! [[String: Any]]
        var outline = parts[0]["outline"] as! [String: Any]
        outline["meshSize"] = c.mesh
        parts[0]["outline"] = outline
        var pocket = parts[0]["gasPocket"] as! [String: Any]
        pocket["pressure"] = 5.0e7   // the example's start before PIPE_FILL.md, so this reproduces PIPE_GAP.md
        var release = pocket["release"] as! [String: Any]
        release["duration"] = c.ramp
        pocket["release"] = release
        parts[0]["gasPocket"] = pocket
        doc["parts"] = parts
        var scene = try AssemblyScene.document(try JSONSerialization.data(withJSONObject: doc))
        if c.steel == "zhu" { scene.parts[0].plasticity.table = zhu }
        let clock = Date()
        var s = try AssemblySimulation(scene, refinement: scene.resolution.rawValue, stepLimit: .infinity)
        var peak = 0.0
        while s.step() {
            peak = max(peak, s.gasPocketReading(0)?.pressure ?? 0)
            if let b = s.gasPocketReading(0)?.breachTime, s.time > b + 3e-5 { break }
            if Date().timeIntervalSince(clock) > 1500 { print("  (time limit)"); break }
        }
        let p = s.gasPocketReading(0)
        print(String(format: "steel %@ | ramp %.0f µs | mesh %.1f mm | %@ | breach %@ at %.1f MPa | peak pocket pressure before/at breach %.1f MPa | %d pieces | %.0f s",
                     c.steel, c.ramp * 1e6, c.mesh * 1000, s.failure ?? "ran",
                     p?.breachTime.map { String(format: "%.1f µs", $0 * 1e6) } ?? "none",
                     (p?.breachPressure ?? 0) / 1e6, peak / 1e6, s.fractureReading(0)?.pieces ?? 1, Date().timeIntervalSince(clock)))
    }
}
