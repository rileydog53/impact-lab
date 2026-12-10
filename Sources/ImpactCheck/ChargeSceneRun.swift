import Foundation
import ImpactPhysics
import simd

// `ImpactCheck --charge-scene <scene.json> --timeout <s> [--cell <mm>] [--centred] [--extra <steps>] [--max-steps <n>]`
// (J7): runs a saved scene that has a charge body in the open-gas engine (ConsumedCharge.swift) and prints its energy
// books: chemical energy let out versus what the gas holds, what left the grid, and the bodies' motion. The scene's
// category values are TYPICAL, UNCHECKED; this is a numbers check of the books, not checked against experiments.

private struct ChargeSceneFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

func chargeSceneCommand(_ args: [String]) throws {
    func value(_ flag: String) -> String? { args.firstIndex(of: flag).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil } }
    guard let path = args.first(where: { !$0.hasPrefix("--") }) else { throw ChargeSceneFailure(message: "give a scene file") }
    guard let timeout = value("--timeout").flatMap(Double.init), timeout > 0 else {
        throw ChargeSceneFailure(message: "--timeout <seconds> is required (no open-ended runs)")
    }
    let cell = (value("--cell").flatMap(Double.init) ?? 1.0) * 1e-3
    let extra = value("--extra").flatMap(Int.init) ?? 200
    let maxSteps = value("--max-steps").flatMap(Int.init) ?? 200_000
    let scene = try AssemblyScene.document(Data(contentsOf: URL(fileURLWithPath: path)))
    var run = try OpenGasScene(scene: scene, cellSize: cell, marginCells: value("--margin").flatMap(Int.init) ?? 20,
                               gridShift: args.contains("--centred") ? Point(0.5, 0.5) : nil)
    print("Charge scene \(path), gas cell \(cell * 1e3) mm")
    print("  " + OpenGasScene.sceneRunLimits)
    for note in run.sceneNotes { print("  note: " + note) }
    let start = run.books()
    let clock = Date()
    var gone = -1, steps = 0, stopped = "charge gone + \(extra) steps"
    while steps < maxSteps {
        guard run.step() else { throw ChargeSceneFailure(message: "step \(steps) failed at t = \(run.time) s: \(run.failure)") }
        steps += 1
        if gone < 0 && run.books().chargeArea == 0 { gone = steps }
        if gone >= 0 && steps >= gone + extra { break }
        if Date().timeIntervalSince(clock) > timeout { stopped = "TIMEOUT after \(Int(timeout)) s wall clock"; break }
    }
    if steps >= maxSteps { stopped = "max steps" }
    let b = run.books()
    let names = scene.parts.map(\.name)
    print(String(format: "  stopped: %@; %d steps of %.3g us, t = %.4g ms, %.1f s wall clock; charge burnt out at step %d",
                 stopped, steps, run.dt * 1e6, run.time * 1e3, Date().timeIntervalSince(clock), gone))
    print(String(format: "  charge area left %.3g mm2 (start %.4g mm2)", b.chargeArea * 1e6, start.chargeArea * 1e6))
    // Energy books, J per metre of depth, measured from the start (outside air at rest is zero).
    let gasNow = b.gasStored + b.vented - (start.gasStored + start.vented)
    let kineticBodies = run.bodyKinetic()
    let pushed = kineticBodies.reduce(0) { $0 + $1.kinetic }
    let chargeKinetic = b.kinetic - pushed
    print(String(format: "  ENERGY BOOKS (J/m): chemical energy let out %.5g", b.released))
    print(String(format: "    gas (in the grid %.5g + left the grid %.5g) %.5g = %.1f%% of it", b.gasStored - start.gasStored, b.vented - start.vented,
                 gasNow, 100 * gasNow / max(b.released, 1e-300)))
    for (key, k) in kineticBodies { print(String(format: "    motion of %@: %.5g = %.3f%%", names[key], k, 100 * k / max(b.released, 1e-300))) }
    print(String(format: "    motion of what is left of the charge %.4g; stored in bent bodies %.5g = %.3f%%", chargeKinetic,
                 b.elastic - start.elastic, 100 * (b.elastic - start.elastic) / max(b.released, 1e-300)))
    print(String(format: "    books close to %.3g of the energy let out (lost to swallowed cells %.3g, outside air added %.3g, gas repairs %.3g)",
                 abs(b.balance - start.balance) / max(b.released, 1e-300), b.lostEnergy, b.addedEnergy - run.repairEnergy, run.repairEnergy))
    for (key, p) in run.bodyMomenta() { print(String(format: "    momentum of %@: (%.5g, %.5g) N s/m", names[key], p.x, p.y)) }
    let net = run.bodyMomenta().reduce(Point.zero) { $0 + $1.momentum }
    let scale = run.bodyMomenta().reduce(0.0) { $0 + simd_length($1.momentum) }
    print(String(format: "    sum of the pushed bodies' momenta (%.4g, %.4g) = %.3g of their total size", net.x, net.y, simd_length(net) / max(scale, 1e-300)))
}
