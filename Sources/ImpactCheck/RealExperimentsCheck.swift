import Foundation
import ImpactPhysics

/// `--real-experiments`: runs the published experiments the lab can run today and prints sim next to measured.
/// Each line starting `RESULT` is what gets copied into RealExperimentResults.swift. Nothing is asserted about
/// agreement (a gap is a finding, not a failure); only a crash or a rejected step fails the run.
/// Measured numbers: research/validation-cases/CASES.md. Numerical result of the solver, not real-world validity.
func realExperimentsCheck() throws {
    setvbuf(stdout, nil, _IOLBF, 0)
    print("Real experiments: lab (2D plane strain) next to measured. Gaps are reported, not hidden.")

    // VC-01 Taylor: copper slab 7.595 mm thick (the rod's diameter), 25.4 mm long, hits a rigid wall end-on.
    func taylor(speed: Double, resolution: String) throws -> Double {
        let text = """
        { "duration": 0.0003, "meshResolution": "\(resolution)",
          "parts": [
            { "name": "Slab", "size": [0.0254, 0.007595], "center": [0.0129, 0], "velocity": [-\(speed), 0],
              "material": { "profile": "copper-c11000-annealed" } },
            { "name": "Rigid wall", "size": [0.02, 0.06], "center": [-0.01, 0], "support": "fixed",
              "material": { "profile": "structural-steel-a36", "elasticOnly": true } } ] }
        """
        let scene = try AssemblyScene.document(Data(text.utf8))
        var sim = try AssemblySimulation(scene)
        require(sim.initialIssue == nil, sim.initialIssue ?? "")
        while sim.time < scene.duration - 1e-15 {
            require(sim.step(), "Taylor \(speed) m/s \(resolution): \(sim.failure ?? "step rejected") at \(sim.time)")
        }
        let xs = sim.body(0).position.map(\.x)
        return (xs.max()! - xs.min()!) / 0.0254
    }
    var finest = 0.0
    for resolution in ["x4", "x6"] {
        for speed in [120.0, 166.0] {
            let ratio = try taylor(speed: speed, resolution: resolution)
            // House's straight-line fit for OFHC copper: Lf/L0 = 1.124 - 0.0020 V.
            let measured = 1.124 - 0.0020 * speed
            print(String(format: "  VC-01 copper, %.0f m/s, %@: Lf/L0 %.3f (House fit %.3f, %+.1f%%)", speed, resolution, ratio, measured, 100 * (ratio / measured - 1)))
            if speed == 166 { finest = ratio }
            if speed == 166 && resolution == "x6" { print(String(format: "RESULT VC-01 %.4f mesh=x6", finest)) }
        }
    }

    // VC-08 pipe burst: the 'Pressure tank bursts' example. Breach pressure is the gas pressure when the wall opens.
    let tank = try VesselExample.tankBurst.scene()
    var s = try AssemblySimulation(tank, refinement: tank.resolution.rawValue, stepLimit: .infinity)
    require(s.failure == nil, "tank burst: \(s.failure ?? "")")
    let clock = Date()
    while s.step() { if Date().timeIntervalSince(clock) > 1500 { print("  (tank run stopped at the 1500 s limit)"); break } }
    require(s.failure == nil, "tank burst run failed: \(s.failure ?? "")")
    if let p = s.gasPocketReadings.first, let pressure = p.breachPressure {
        print(String(format: "  VC-08 tank: opened at %.1f MPa (measured 66.5 MPa)", pressure / 1e6))
        print(String(format: "RESULT VC-08 %.2f mesh=1.2mm", pressure / 1e6))
    } else {
        print("  VC-08 tank: the wall did not open in this run (measured burst 66.5 MPa)")
        print("RESULT VC-08 none")
    }
    print("Real experiments run finished (numerical result only).")
}
