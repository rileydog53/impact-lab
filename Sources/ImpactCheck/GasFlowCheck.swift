import Foundation
import ImpactPhysics

/// `--gas-flow [quick] [only=<name>]`: checks of the second gas model (gas flow on a grid), which is off by default.
/// 1. Still gas: a rigid-ish block with a sealed air pocket and no load. The gas must stay still and the books close.
/// 2. Each gas example run twice, once with the usual uniform gas and once with gas flow: energy books (within 2%),
///    breach time and pressure, pieces, and wall-clock time, side by side.
/// 3. VC-08: the steel pipe ('Pressure tank bursts') breach pressure against the measured 66.5 MPa (Zhu 2025), at the
///    example's 60 µs fill (in 2) and at a ten times slower fill.
/// Numerical checks only. A closed ledger and a plausible burst pressure do not show the flow is right in detail.
func gasFlowCheck(quick: Bool, only: String?) throws {
    setvbuf(stdout, nil, _IOLBF, 0)  // print each line as it comes, for long runs written to a file
    struct Result {
        var ledger = 0.0, breach: Double?, breachPressure = 0.0, vented = 0.0, released = 0.0, fracture = 0.0
        var kinetic = 0.0, pieces = 1, seconds = 0.0, steps = 0, time = 0.0, failure: String?, stopped = false
        var reading: GasPocketReading?, diagnostics = ""
    }

    func run(_ scene: AssemblyScene, timeout: Double, sample: ((AssemblySimulation) -> Void)? = nil) -> Result {
        let clock = Date()
        var r = Result()
        var s: AssemblySimulation
        do { s = try AssemblySimulation(scene, refinement: scene.resolution.rawValue, stepLimit: .infinity) } catch {
            r.failure = "could not start: \(error)"; return r
        }
        if let failure = s.failure { r.failure = failure; return r }
        while s.step() {
            r.steps += 1
            let e = s.energies
            r.ledger = max(r.ledger, abs(e.total - s.initialEnergy) / (s.initialEnergy + abs(e.gripWork) + e.pocketReleased))
            sample?(s)
            if Date().timeIntervalSince(clock) > timeout { r.stopped = true; break }
        }
        r.failure = s.failure
        let e = s.energies
        r.vented = e.pocketVented; r.released = e.pocketReleased; r.fracture = e.fracture; r.kinetic = e.kinetic
        r.reading = s.gasPocketReadings.first
        if let p = r.reading { r.breach = p.breachTime; r.breachPressure = p.breachPressure ?? 0 }
        r.pieces = s.fractureReading(0)?.pieces ?? 1
        r.time = s.time
        r.seconds = Date().timeIntervalSince(clock)
        r.diagnostics = s.gasFlowDiagnostics(0) ?? ""
        return r
    }

    func describe(_ r: Result) -> String {
        var text = String(format: "t %.1f µs in %d steps, %.0f s; ", r.time * 1e6, r.steps, r.seconds)
        text += r.failure.map { "FAILED: \($0); " } ?? (r.stopped ? "stopped at time limit; " : "finished; ")
        text += String(format: "worst ledger %.2e; breach %@ at %.1f MPa; vented %.1f J/m, released %.1f J/m, fracture %.1f J/m, kinetic %.1f J/m; %d pieces",
                       r.ledger, r.breach.map { String(format: "%.1f µs", $0 * 1e6) } ?? "none", r.breachPressure / 1e6,
                       r.vented, r.released, r.fracture, r.kinetic, r.pieces)
        if let p = r.reading, p.isFlowModel {
            text += String(format: "; grid %d cells of %.2f mm, pressure spread now %.1f%%", p.gridCells, p.cellSize * 1000, 100 * p.pressureSpread)
            for note in p.flowNotes { text += "; note: \(note)" }
        }
        return text
    }

    // 1. Still gas in a stiff steel block, no load: nothing should move.
    if only == nil || only == "still" {
        let square: [[Double]] = [[-0.02, -0.02], [0.02, -0.02], [0.02, 0.02], [-0.02, 0.02]]
        let hole = (0..<24).map { k -> [Double] in
            let a = 2 * Double.pi * Double(k) / 24
            return [0.006 * cos(a), 0.006 * sin(a)]
        }
        let part: [String: Any] = ["name": "Block", "shape": "outline", "center": [0, 0], "support": "clampBottom",
                                   "outline": ["outer": square, "holes": [hole], "meshSize": 0.002],
                                   "material": ["young": 2e11, "density": 7800, "poisson": 0.3],
                                   "gasPocket": ["pressure": 101_325, "flow": [String: Any]()]]
        let document: [String: Any] = ["duration": 0.0005, "monitor": "Block", "parts": [part]]
        let scene = try AssemblyScene.document(try JSONSerialization.data(withJSONObject: document))
        var spread = 0.0
        let r = run(scene, timeout: 300) { s in spread = max(spread, s.gasPocketReading(0)?.pressureSpread ?? 0) }
        print("Still gas (sealed air at 1 atm in a steel block, no load): " + describe(r) + String(format: "; worst spread %.1e", spread))
        if !r.diagnostics.isEmpty { print("  " + r.diagnostics) }
        require(r.failure == nil, "gas flow still gas: \(r.failure ?? "")")
        require(spread < 1e-6 && r.ledger < 1e-6, "gas flow still gas: the gas moved (spread \(spread), ledger \(r.ledger))")
    }

    // 2. Every gas example, uniform gas then gas flow.
    let examples: [VesselExample] = [.tankBurst, .canBurst, .blockSplit, .airBumper, .gasActuator]
    for example in examples where only == nil || only == "\(example)" {
        let timeout = quick ? 120.0 : 1800.0
        var uniform = try example.scene()
        uniform.parts[0].gasPocket!.flow = nil   // the air bumper and gas actuator ship with flowing gas
        let lumped = run(uniform, timeout: timeout)
        var scene = try example.scene()
        scene.parts[0].gasPocket!.flow = GasFlow()
        let flow = run(scene, timeout: timeout)
        print("\(example.rawValue):")
        print("  uniform gas: " + describe(lumped))
        print("  gas flow:    " + describe(flow))
        if !flow.diagnostics.isEmpty { print("  " + flow.diagnostics) }
        if example == .tankBurst {
            if flow.breach != nil {
                print(String(format: "  VC-08: gas flow opens the pipe at %.1f MPa, uniform gas at %.1f MPa, measured 66.5 MPa (%+.1f%%)",
                             flow.breachPressure / 1e6, lumped.breachPressure / 1e6, 100 * (flow.breachPressure / 66.5e6 - 1)))
                print(String(format: "RESULT VC-08-flow %.2f", flow.breachPressure / 1e6))
            } else {
                print("  VC-08: the pipe did not open in the gas-flow run")
            }
        }
        if flow.failure == nil { require(flow.ledger < 0.02, "\(example.rawValue): gas-flow ledger off by \(100 * flow.ledger)%") }
    }
    // 3. The steel pipe with the gas added ten times more slowly (600 µs instead of the example's 60 µs), with gas flow.
    //    `--vessel-gap` (research/validation-cases/PIPE_GAP.md) shows the fast ramp is the main reason the uniform-gas
    //    pipe opens far above the measured 66.5 MPa; this asks the same of gas flow.
    if only == "vc08" || (only == nil && !quick) {
        var scene = try VesselExample.tankBurst.scene()
        scene.parts[0].gasPocket!.release!.duration *= 10
        scene.duration = 1.2e-3
        scene.parts[0].gasPocket!.flow = GasFlow()
        var peak = 0.0
        let r = run(scene, timeout: 7200) { s in
            if let p = s.gasPocketReading(0), p.breachTime == nil { peak = max(peak, p.pressure) }
        }
        print(String(format: "VC-08, gas flow, 600 µs fill: highest pressure while sealed %.1f MPa, opens at %@ (measured 66.5 MPa)",
                     peak / 1e6, r.breach == nil ? "never" : String(format: "%.1f MPa", r.breachPressure / 1e6)))
        print("  " + describe(r))
        if !r.diagnostics.isEmpty { print("  " + r.diagnostics) }
        if r.breach != nil { print(String(format: "RESULT VC-08-flow-slow %.2f", r.breachPressure / 1e6)) }
        if r.failure == nil { require(r.ledger < 0.02, "VC-08 slow fill: gas-flow ledger off by \(100 * r.ledger)%") }
    }
    print("Gas flow checks finished (numerical bookkeeping only).")
}
