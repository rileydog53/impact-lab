import Foundation
import ImpactPhysics
import simd

// `ImpactCheck --charge-in-app [scene.json ...] [--timeout <s>] [--report]` (2026-12-10): runs scenes with a charge body
// in the app's own engine (AssemblySimulation), where the charge burns into flowing gas and the pushed bodies crack,
// bend and touch as usual, and prints the energy and mass books. With no files it runs the two examples in
// docs/charge-examples and checks them. The category numbers are TYPICAL, UNCHECKED; this checks the books and that the
// pieces work together, not agreement with experiments.

private struct ChargeInAppFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct ChargeInAppResult {
    var steps = 0
    var finished = false
    var stop: String?
    var released = 0.0
    var residual = 0.0
    var burnt = 0.0
    var momentum: [Point] = []
    var kinetic: [Double] = []
    var pieces: [Int] = []
    var massError = 0.0
    /// Largest |books off| on any step, over the chemical energy let out by then (the energy available to do work).
    var worstShare = 0.0
}

func runChargeInApp(_ scene: AssemblyScene, timeout: Double, label: String, until: Double? = nil, print show: Bool = true) throws -> ChargeInAppResult {
    var sim = try AssemblySimulation(scene)
    if let issue = sim.initialIssue { throw ChargeInAppFailure(message: "\(label): \(issue)") }
    let start = sim.energies.total
    let startMass = (0..<sim.bodyCount).reduce(0.0) { $0 + sim.body($1).totalMass }
    let startGas = sim.chargeGasMass!
    let clock = Date()
    var result = ChargeInAppResult()
    var nextReport = scene.duration / 10
    while sim.step() {
        result.steps += 1
        let out = sim.chargeReadings.reduce(0) { $0 + $1.released }
        if out > 0 { result.worstShare = max(result.worstShare, abs(sim.energies.total - sim.initialEnergy) / out) }
        if show && sim.time >= nextReport {
            nextReport += scene.duration / 10
            let c = sim.chargeReadings.first!
            print(String(format: "    t = %.4g ms: burnt %.1f%%, let out %.4g J/m, books off by %.3g J/m, pressure factor %.2g, gas substeps %d",
                         sim.time * 1e3, 100 * c.burnt, c.released, sim.energies.total - sim.initialEnergy, c.pressureFactor, sim.chargeGasSubsteps))
        }
        if Date().timeIntervalSince(clock) > timeout { result.stop = "TIMEOUT after \(Int(timeout)) s wall clock"; break }
        if let until, sim.time >= until { break }
    }
    result.finished = sim.time >= (until ?? scene.duration) * (1 - 1e-9)
    if result.stop == nil, !result.finished { result.stop = sim.failure ?? "stopped" }
    let e = sim.energies
    let readings = sim.chargeReadings
    result.released = readings.reduce(0) { $0 + $1.released }
    result.burnt = readings.first?.burnt ?? 0
    result.residual = e.total - sim.initialEnergy
    _ = start
    for i in 0..<sim.bodyCount {
        let b = sim.body(i)
        result.momentum.append(b.totalMass * b.centerVelocity)
        result.kinetic.append(sim.kineticEnergy(i))
        result.pieces.append(sim.fractureReading(i)?.pieces ?? 1)
    }
    // Mass: solid now + gas above the still air it started with + what left the grid, against the solid at the start.
    let gas = sim.chargeGasMass!
    let solid = (0..<sim.bodyCount).reduce(0.0) { $0 + sim.body($1).totalMass }
    let gasGain = (gas.inGrid - startGas.inGrid) + (gas.out - startGas.out) + gas.pending + (gas.lost - startGas.lost)
    let burntMass = startMass - solid
    result.massError = burntMass > 0 ? abs(gasGain - burntMass) / burntMass : 0
    if show {
        let names = scene.parts.map(\.name)
        print(String(format: "  %@: %d steps of %.3g us to t = %.4g ms in %.1f s; %@", label, result.steps, sim.dt * 1e6, sim.time * 1e3,
                     Date().timeIntervalSince(clock), result.finished ? "ran to the end" : "STOPPED: \(result.stop!)"))
        for c in readings {
            print(String(format: "    %@: set off at %@, burnt %.2f%% of its mass", c.name, c.start.map { String(format: "%.3g ms", $0 * 1e3) } ?? "never", 100 * c.burnt))
        }
        print(String(format: "    ENERGY BOOKS (J/m): chemical energy let out into the gas %.6g", result.released))
        print(String(format: "      gas now (in the grid + work on the outside air) %.6g, carried out of the grid %.6g",
                     e.pocketGas, e.pocketVented))
        for i in 0..<sim.bodyCount where !(scene.parts[i].support?.isFixture ?? false) {
            print(String(format: "      %@: motion %.5g J/m, momentum (%.4g, %.4g) N s/m, pieces %d", names[i], result.kinetic[i],
                         result.momentum[i].x, result.momentum[i].y, result.pieces[i]))
        }
        print(String(format: "      stored in bent bodies %.5g, cracking %.5g, contact %.5g, bending for good %.5g",
                     e.elastic, e.fracture + e.cohesive, e.contact + e.contactLoss, e.plastic + e.hardening))
        print(String(format: "      books off by %.4g J/m = %.3g%% of the energy let out", result.residual,
                     100 * abs(result.residual) / max(result.released, 1e-300)))
        print(String(format: "      worst on any step: %.3g%% of the energy let out by then", 100 * result.worstShare))
        print(String(format: "    MASS BOOKS (kg/m): burnt off the charge %.6g, gas gained %.6g (off by %.3g%%)", burntMass, gasGain, 100 * result.massError))
    }
    return result
}

func chargeInAppCheck(_ args: [String]) throws {
    func value(_ flag: String) -> String? { args.firstIndex(of: flag).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil } }
    let timeout = value("--timeout").flatMap(Double.init) ?? 900
    var skip = Set<Int>()
    for (i, a) in args.enumerated() where a == "--timeout" { skip.insert(i + 1) }
    let files = args.enumerated().filter { !$0.element.hasPrefix("--") && !skip.contains($0.offset) }.map(\.element)
    print("Charge in the app's own run (typical, unchecked category numbers; books checked, not experiments)")
    if !files.isEmpty {
        for path in files {
            let scene = try AssemblyScene.document(Data(contentsOf: URL(fileURLWithPath: path)))
            _ = try runChargeInApp(scene, timeout: timeout, label: path)
        }
        return
    }
    var failures: [String] = []
    func require(_ ok: Bool, _ message: String) { print("    [\(ok ? "PASS" : "FAIL")] \(message)"); if !ok { failures.append(message) } }
    // The app's embedded copies match the files.
    for example in ChargeExample.allCases {
        // Same parser and writer on both sides (sorted keys), so the comparison does not depend on how a platform's
        // Foundation compares parsed numbers.
        func canonical(_ data: Data) throws -> Data {
            try JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: data), options: [.sortedKeys])
        }
        let file = try canonical(Data(contentsOf: URL(fileURLWithPath: "docs/charge-examples/" + example.fileName)))
        let embedded = try canonical(Data(example.json.utf8))
        require(file == embedded, "the app's copy of \(example.fileName) matches the file")
    }

    let plate = try AssemblyScene.document(Data(contentsOf: URL(fileURLWithPath: "docs/charge-examples/charge-pushes-free-plate.json")))
    let p = try runChargeInApp(plate, timeout: timeout, label: "Push a free plate with a charge in open air")
    require(p.finished, "the open-air run reaches its end")
    require(p.burnt > 0.99, String(format: "the charge burns away (%.2f%%)", 100 * p.burnt))
    require(p.momentum[1].x > 0, String(format: "the gas pushes the plate away from the charge (%.4g N s/m)", p.momentum[1].x))
    require(p.worstShare < 0.01, String(format: "energy books stay within 1%% of the energy let out on every step (worst %.3g%%)", 100 * p.worstShare))
    require(p.massError < 1e-6, String(format: "mass books close (%.3g)", p.massError))

    // The ice example's first 30 us, so the check stays a few minutes long.
    let ice = try AssemblyScene.document(Data(contentsOf: URL(fileURLWithPath: "docs/charge-examples/charge-splits-ice-block.json")))
    let q = try runChargeInApp(ice, timeout: timeout, label: "Split an ice block with a buried charge (first 30 us, 3 mm ice mesh)", until: 3e-5)
    require(q.burnt > 0.5, String(format: "the buried charge is burning away (%.2f%%)", 100 * q.burnt))
    require(q.pieces[0] > 1, "the ice block cracks into pieces (\(q.pieces[0]))")
    require(q.finished || q.stop?.contains("energy books") == false, "the ice run does not stop on the energy books (\(q.stop ?? "ran to the end"))")
    require(q.worstShare < 0.02, String(format: "energy books stay within 2%% of the energy let out on every step (worst %.3g%%)", 100 * q.worstShare))
    require(q.massError < 1e-6, String(format: "mass books close (%.3g)", q.massError))
    if !failures.isEmpty { throw ChargeInAppFailure(message: failures.joined(separator: "; ")) }
    print("Charge in the app: all checks passed")
}
