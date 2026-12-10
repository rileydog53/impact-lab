import Foundation
import ImpactPhysics

/// `ImpactCheck --crack-step [only=copper,glass,ice] [factors=30,3,1] [until=<µs>] [timeout=<s>]` (research/crack-step).
///
/// For three cracking examples, prints what sets the time step (the wave step, the step without crack faces, and the
/// step the run takes) and then runs each example once per crack-face stiffness factor (`CrackFaceStiffness`; 30 is
/// today's value and uses the default code path). Each run prints wall time, steps, the first crack-face opening (time,
/// and pocket pressure where the scene has a pocket), pieces, crack faces and the worst energy-books error, plus a line
/// of full digits so two builds or two factors can be compared bit for bit. Numerical results only.
///
/// Examples: copper = the off-centre copper plate (steel ball at 400 m/s, ductile tearing), glass = "First crack, slow
/// motion" (glass plate with a window, steel ball at 8 m/s), ice = the job example's 120 × 30 mm ice sheet with a buried
/// charge (the smaller of the two ice scenes).
func crackStepCheck(arguments: [String]) throws {
    setvbuf(stdout, nil, _IOLBF, 0)
    func value(_ key: String) -> String? { arguments.first { $0.hasPrefix(key + "=") }.map { String($0.dropFirst(key.count + 1)) } }
    let only = value("only").map { Set($0.split(separator: ",").map(String.init)) }
    let factors = (value("factors") ?? "30,3,1").split(separator: ",").compactMap { Double($0) }
    let until = value("until").flatMap(Double.init).map { $0 * 1e-6 }
    let timeout = value("timeout").flatMap(Double.init) ?? 900

    let examples: [(String, () throws -> AssemblyScene)] = [
        ("copper", { try AIShowcase.copperOffCentre.scene() }),
        ("glass", { try ShowcasePreset.glassWindow.scene() }),
        ("ice", { try JobExample.iceBreakup.scene() }),
    ]
    print("Crack-face time step (numerical results only; factor 30 = today's code path)." + (CrackFaceStiffness.sizedSelfContact ? " Own-piece contact reservation: sized (experimental)." : ""))
    for (name, make) in examples where only?.contains(name) ?? true {
        for factor in factors {
            CrackFaceStiffness.factor = factor == CrackFaceStiffness.standardFactor ? nil : factor
            defer { CrackFaceStiffness.factor = nil }
            let scene = try make()
            let end = min(scene.duration, until ?? scene.duration)
            let build = Date()
            var s = try AssemblySimulation(scene)
            let d = s.timestep
            print(String(format: "STEP %@ factor %g: dt %.4g ns, without crack faces %.4g ns, materials alone %.4g ns, set by %@ on %@, smallest element %.3g mm; crack faces make the step %.1fx shorter (%.0f%% of the steps are due to them); build %.1f s",
                         name, factor, 1e9 * d.dt, 1e9 * d.withoutFractureStep, 1e9 * d.materialStep, d.cause.rawValue, d.bodyName,
                         1e3 * d.elementSize, d.withoutFractureStep / d.dt, 100 * (1 - d.dt / d.withoutFractureStep),
                         Date().timeIntervalSince(build)))
            let clock = Date()
            var steps = 0, ledger = 0.0, stopped = false
            var firstOpen: (time: Double, pressure: Double?)?
            while s.time < end - 1e-15 {
                guard s.step() else { break }
                steps += 1
                let e = s.energies
                let scale = s.initialEnergy + abs(e.gripWork) + e.pocketReleased
                if scale > 0 { ledger = max(ledger, abs(e.total - s.initialEnergy) / scale) }
                if firstOpen == nil, (0..<s.bodyCount).contains(where: { (s.fractureReading($0)?.insertedEdges ?? 0) > 0 }) {
                    firstOpen = (s.time, (0..<s.bodyCount).compactMap { s.gasPocketReading($0)?.pressure }.first)
                }
                if steps % 256 == 0, Date().timeIntervalSince(clock) > timeout { stopped = true; break }
            }
            let seconds = Date().timeIntervalSince(clock)
            let e = s.energies
            let pieces = (0..<s.bodyCount).compactMap { s.fractureReading($0)?.pieces }.reduce(0, +)
            let faces = (0..<s.bodyCount).reduce(0) { $0 + s.crackFaces($1).count }
            let onset = firstOpen.map { o in
                String(format: "first crack %.3f µs%@", 1e6 * o.time, o.pressure.map { String(format: " at pocket %.3f MPa", $0 / 1e6) } ?? "")
            } ?? "no crack"
            print(String(format: "RESULT %@ factor %g: %@t %.1f of %.1f µs, %d steps, %.1f s wall (%.3g ms per step); %@; pieces %d, crack faces %d; worst books %.2e; fracture %.4g J/m, kinetic %.4g J/m; deepest overlap %.3g%% of an edge",
                         name, factor, s.failure.map { "FAILED: \($0); " } ?? (stopped ? "STOPPED at time limit; " : ""),
                         1e6 * s.time, 1e6 * end, steps, seconds, 1e3 * seconds / Double(max(1, steps)), onset, pieces, faces, ledger,
                         e.fracture, e.kinetic, 100 * s.peakRelativePenetration))
            print(String(format: "EXACT %@ factor %g: kinetic %.17g, elastic %.17g, fracture %.17g, steps %d",
                         name, factor, e.kinetic, e.elastic, e.fracture, steps))
        }
    }
}
