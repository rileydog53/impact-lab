import Foundation
import ImpactPhysics

/// Speed audit profile (research/perf-profile/PROFILE.md). Reporting only; changes no physics.
///
///   ImpactCheck --phase-profile SCENE STEPS [--timed] [--record]
///
/// SCENE is a scene JSON file or `copperTear`, `tankBurst`, `gasActuator`. One run per process, so memory
/// readings belong to that run. STEPS 0 runs the scene to its end. Threading is the app's (body lanes plus
/// element threads). Prints one `PROFILE key=value ...` line.
func runPhaseProfile(_ arguments: [String]) throws {
    guard arguments.count >= 2, let limit = Int(arguments[1]) else {
        print("Usage: ImpactCheck --phase-profile SCENE STEPS [--timed] [--record]"); exit(64)
    }
    let name = arguments[0], record = arguments.contains("--record")
    let scene: AssemblyScene
    switch name {
    case "copperTear": scene = .copperTearExample()
    case "tankBurst": scene = try VesselExample.tankBurst.scene()
    case "gasActuator": scene = try VesselExample.gasActuator.scene()
    case "airBumper": scene = try VesselExample.airBumper.scene()
    case "canBurst": scene = try VesselExample.canBurst.scene()
    default: scene = try AssemblyScene.open(URL(fileURLWithPath: name))
    }
    var run = try AssemblyRun(scene)
    if let issue = run.simulation.initialIssue { print("rejected: \(issue)"); exit(2) }
    let timed = arguments.contains("--timed")
    if timed { run.measureWork(parallelFEM: true) } else { run.useAppThreading() }
    var ordinary: [Double] = [], splitting: [Double] = []
    if timed { ordinary.reserveCapacity(400_000) }
    // --bands N and --band-min CELLS control the gas sweep threading; --gas-clock prints the gas phase split.
    if let i = arguments.firstIndex(of: "--bands") { GasSweep.bands = Int(arguments[i + 1])! }
    if let i = arguments.firstIndex(of: "--band-min") { GasSweep.minimumCells = Int(arguments[i + 1])! }
    GasClock.enabled = arguments.contains("--gas-clock")
    let label = URL(fileURLWithPath: name).deletingPathExtension().lastPathComponent
    var triangles = 0
    for i in 0..<run.simulation.bodyCount { triangles += run.simulation.body(i).mesh.elements.count }
    var replay: AssemblyReplay? = record ? AssemblyReplay(run) : nil
    let dt = run.simulation.dt
    let logStarted = Date()
    let start = DispatchTime.now().uptimeNanoseconds
    var steps = 0
    // --trace FILE writes one hash of the gas state per step (for comparing builds; the wall time then means nothing).
    let tracePath = arguments.firstIndex(of: "--trace").map { arguments[$0 + 1] }
    var trace: [String] = []
    while limit == 0 || steps < limit {
        let before = timed ? run.work!.splitSteps : 0
        let began = timed ? DispatchTime.now().uptimeNanoseconds : 0
        let more = record ? run.step(recording: &replay!) : run.step()
        if !more { break }
        if timed {
            let ms = Double(DispatchTime.now().uptimeNanoseconds - began) * 1e-6
            if run.work!.splitSteps == before { ordinary.append(ms) } else { splitting.append(ms) }
        }
        steps += 1
        if tracePath != nil { trace.append(String(run.simulation.gasStateHash, radix: 16) + ":" + String(run.simulation.contactStateHash, radix: 16)) }
    }
    if record { replay!.finish(run) }
    if let tracePath {
        try trace.joined(separator: "\n").write(toFile: tracePath, atomically: true, encoding: .utf8)
    }
    if GasClock.enabled {
        let split = zip(GasClock.names, GasClock.nanoseconds).map { String(format: "%@=%.4f", $0, Double($1) * 1e-9) }
        print("GAS scene=\(label) substeps=\(run.simulation.gasSubsteps) watchedTerms=\(GasClock.watchedTerms) fallbacks=\(GasClock.fallbacks) " + split.joined(separator: " "))
    }
    for size in run.simulation.gasGridSizes { print("GRID scene=\(label) nx=\(size.x) ny=\(size.y) cells=\(size.x * size.y)") }
    let wall = Double(DispatchTime.now().uptimeNanoseconds - start) * 1e-9
    var end = 0, yielded = 0
    for i in 0..<run.simulation.bodyCount {
        end += run.simulation.body(i).mesh.elements.count
        yielded += run.simulation.plasticStrain(i).reduce(0) { $0 + ($1 > 0 ? 1 : 0) }
    }
    var line = String(format: "PROFILE scene=%@ tris=%d trisEnd=%d dt=%.4g steps=%d simTime=%.6g wall=%.4f msPerStep=%.5f nsPerTriStep=%.2f wallPerSimSec=%.4g yielded=%d footprintMB=%.1f hash=%016llx",
                      label, triangles, end, dt, steps, run.simulation.time, wall, wall / Double(max(1, steps)) * 1e3,
                      wall * 1e9 / Double(max(1, steps) * max(1, triangles)), wall / max(run.simulation.time, 1e-30),
                      yielded, footprintMB(), fasterRunsHash(run.simulation))
    if let replay { line += " frames=\(replay.frames.count) replayHash=\(String(replayFingerprint(replay), radix: 16))" }
    if let failure = run.simulation.failure { line += " failure=\"\(failure)\"" }
    if let w = run.work {
        let phases: [(String, UInt64)] = [("drift", w.drift), ("force", w.fem), ("reduction", w.reduction),
            ("lanes", w.parallelPreparation), ("fracture", w.fracture), ("rebuild", w.rebuild),
            ("selfContact", w.selfContact), ("contact", w.contact), ("gas", w.gas), ("heat", w.heat),
            ("integration", w.integration), ("energyCheck", w.energy), ("commit", w.commit), ("replay", w.output)]
        for (key, value) in phases { line += String(format: " t_%@=%.4f", key, Double(value) * 1e-9) }
        var edges = 0
        for i in 0..<run.simulation.bodyCount { edges += run.simulation.fractureReading(i)?.insertedEdges ?? 0 }
        line += " triSteps=\(w.triangleSteps) splitSteps=\(w.splitSteps) edges=\(edges) gasSubsteps=\(run.simulation.gasSubsteps) laneSteps=\(w.parallelSteps)"
    }
    print(line)
    if let file = RunLog.location(forTool: true), run.work != nil {
        let (ending, detail) = RunLog.ending(of: run, cancelled: limit != 0 && steps >= limit)
        RunLog.append(RunLog.record(run: run, name: label, source: "impactcheck-profile", build: "ImpactCheck", started: logStarted,
                                    wall: wall, ending: ending, detail: detail), to: file)
    }
    if timed {
        func stats(_ values: [Double]) -> String {
            guard !values.isEmpty else { return "n=0" }
            let s = values.sorted()
            return String(format: "n=%d mean=%.5f p50=%.5f p99=%.5f max=%.4f", s.count, s.reduce(0, +) / Double(s.count),
                          s[s.count / 2], s[min(s.count - 1, s.count * 99 / 100)], s[s.count - 1])
        }
        print("STEPLAT scene=\(label) ordinaryMs[\(stats(ordinary))] splitMs[\(stats(splitting))]")
    }
}

/// Physical memory footprint now (what Activity Monitor shows), while the run and its replay are still held.
private func footprintMB() -> Double {
#if os(macOS)
    var info = rusage_info_v4()
    let ok = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
    }
    return ok == 0 ? Double(info.ri_phys_footprint) / 1_048_576 : 0
#else
    return 0
#endif
}
