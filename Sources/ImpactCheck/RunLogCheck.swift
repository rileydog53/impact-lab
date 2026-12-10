import Foundation
import ImpactPhysics

/// Run history (RunLog).
///
///   ImpactCheck --run-log-summary [FILE]   prints the readable summary of a run log (default: the app's log)
///   ImpactCheck --run-log-check            checks that logging is reporting-only and the file round-trips
///
/// The check runs a small scene twice, once with timers on (as the app and `ImpactCheck run` do) and once with
/// them off, and requires bit-identical results; then writes two records (finished and cancelled) to a temporary
/// file and reads them back. Timing numbers themselves are not compared (they vary by machine).
func runLogSummaryCommand(_ arguments: [String]) {
    guard let file = arguments.first.map({ URL(fileURLWithPath: $0) }) ?? RunLog.location() else {
        print("Run logging is switched off (IMPACT_LAB_RUN_LOG=off)."); return
    }
    guard let records = try? RunLog.records(at: file) else { print("No run log at \(file.path) yet."); return }
    print("Run log: \(file.path)")
    print(RunLog.summary(of: records))
}

func runLogCheck() throws -> Bool {
    var failures: [String] = []
    func require(_ condition: Bool, _ message: String) { if !condition { failures.append(message); print("FAIL \(message)") } }

    var scene = AssemblyScene.bendingFractureExample()
    scene.duration = 0.004
    var plain = try AssemblyRun(scene), timed = try AssemblyRun(scene)
    timed.measureWork(parallelFEM: false)
    var started = Date()
    while plain.step() {}
    started = Date()
    while timed.step() {}
    require(plain.simulation.time == timed.simulation.time && plain.simulation.energies.total == timed.simulation.energies.total
            && plain.simulation.kineticEnergy(0) == timed.simulation.kineticEnergy(0)
            && plain.samples.count == timed.samples.count,
            "Timers changed the result (time, energy total, kinetic energy or sample count differ)")

    let (ending, detail) = RunLog.ending(of: timed, cancelled: false)
    require(ending == "finished" && detail == nil, "A finished run should be logged as finished, got \(ending)")
    let finished = RunLog.record(run: timed, name: "check-scene", source: "impactcheck-run", build: "check", started: started,
                                 wall: 1.5, ending: ending)
    require(finished.steps > 0 && finished.bodies == scene.parts.count && finished.triangles > 0, "Counts missing from the record")
    require(finished.physics.contains("cracking"), "Cracking was on but not listed: \(finished.physics)")
    require(Set(finished.phases.keys) == Set(RunLog.phaseNames), "Phase names differ from RunLog.phaseNames")
    require(finished.phases.values.allSatisfy { $0 >= 0 } && finished.phases.values.reduce(0, +) > 0, "Phase times empty or negative")
    require(finished.slowestStepMilliseconds > 0 && finished.rateLimiting != "unknown", "Slowest step or rate-limiting phase missing")

    var early = try AssemblyRun(scene)
    early.measureWork(parallelFEM: false)
    for _ in 0..<5 { early.step() }
    let (cancelledEnding, _) = RunLog.ending(of: early, cancelled: true)
    require(cancelledEnding == "cancelled", "An unfinished run asked to stop should be logged as cancelled, got \(cancelledEnding)")
    let cancelled = RunLog.record(run: early, name: "check-cancelled", source: "app", build: "check", started: started,
                                  wall: 0.2, ending: cancelledEnding)

    let file = FileManager.default.temporaryDirectory.appendingPathComponent("impactlab-runlog-\(UUID().uuidString)/run-log.jsonl")
    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    require(RunLog.append(finished, to: file) && RunLog.append(cancelled, to: file), "Could not write the log")
    // A half-written line must not hide the lines around it.
    if let handle = try? FileHandle(forWritingTo: file) {
        handle.seekToEndOfFile(); handle.write(Data("{\"format\":\"impactlab-run-log/1\",\"sce\n".utf8)); try? handle.close()
    }
    _ = RunLog.append(finished, to: file)
    let back = try RunLog.records(at: file)
    require(back.count == 3 && back[0] == finished && back[1] == cancelled, "Records did not round-trip (got \(back.count))")
    let text = try String(contentsOf: RunLog.summaryLocation(for: file), encoding: .utf8)
    require(text.contains("3 runs") && text.contains("check-cancelled") && text.contains("cancelled 1"), "Summary file is missing expected lines")
    print(text)
    print(failures.isEmpty ? "PASS run log: timers leave results bit-identical; records round-trip; summary written" : "FAILED \(failures.count) run-log check(s)")
    return failures.isEmpty
}
