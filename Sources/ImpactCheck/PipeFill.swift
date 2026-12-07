import Foundation
import ImpactPhysics

/// `ImpactCheck --pipe-fill [p0=<MPa>] [rate=<MPa/µs>] [mesh=<mm>] [flow] [tmax=<µs>] [steel=zhu]`
///
/// Diagnostic for the steel pipe example (VC-08). Runs the "Pressure tank bursts" scene with a chosen starting gas
/// pressure and a chosen fill speed, and prints the pocket pressure and bore growth every 10 µs up to the breach.
/// The fill speed is given as the nominal pressure rise per microsecond with the bore held still,
/// (γ − 1) · gasShare · energy per kg · fill density / ramp length; the real pressure rises more slowly while the
/// wall yields. The aim is to find a fill slow enough that the breach pressure stops depending on it (the real test
/// took about three minutes, far too long to simulate; see research/validation-cases/PIPE_FILL.md).
/// Numerical results from this solver only. They say nothing about real-world validity.
func pipeFillDiag() throws {
    func value(_ key: String) -> Double? {
        CommandLine.arguments.first { $0.hasPrefix(key + "=") }.flatMap { Double($0.dropFirst(key.count + 1)) }
    }
    let p0 = (value("p0") ?? 50) * 1e6
    let rate = (value("rate") ?? 0.4) * 1e12          // Pa/s
    let mesh = (value("mesh") ?? 1.2) / 1000
    let flow = CommandLine.arguments.contains("flow")
    let zhu = CommandLine.arguments.contains("steel=zhu")
    let timeout = value("timeout") ?? 7200

    var doc = VesselExample.tankBurst.documentObject(uniformGas: true)
    var parts = doc["parts"] as! [[String: Any]]
    var outline = parts[0]["outline"] as! [String: Any]
    outline["meshSize"] = mesh
    parts[0]["outline"] = outline
    doc["parts"] = parts
    var scene = try AssemblyScene.document(try JSONSerialization.data(withJSONObject: doc))
    var pocket = scene.parts[0].gasPocket!
    var release = pocket.release!
    pocket.pressure = p0
    let rise = (pocket.gamma - 1) * release.gasShare * release.energyPerKilogram * release.fillDensity * release.fillFraction
    release.duration = rise / rate
    pocket.release = release
    if flow { pocket.flow = GasFlow() }
    scene.parts[0].gasPocket = pocket
    // Long enough to reach the measured pressure from the start at the nominal rate, plus room for the wall to yield.
    scene.duration = (value("tmax") ?? max(300, 3 * (70e6 - p0) / rate * 1e6)) * 1e-6
    if zhu {
        // Same Figure 5 read-off as --vessel-gap (approximate, ±3 MPa).
        let eng: [(Double, Double)] = [(0.0088, 449), (0.020, 456), (0.030, 463), (0.040, 468), (0.050, 470)]
        let young = 190e9
        var pts: [HardeningPoint] = [HardeningPoint(strain: 0, stress: 451e6)]
        for (e, s) in eng.dropFirst() {
            let sigma = s * (1 + e), eps = log(1 + e)
            pts.append(HardeningPoint(strain: eps - sigma * 1e6 / young, stress: sigma * 1e6))
        }
        let last = pts.last!, lastTrue = last.strain + last.stress / young, epsEnd = 0.12 + last.stress / young
        pts.append(HardeningPoint(strain: 0.12, stress: last.stress * pow(epsEnd / lastTrue, 0.049)))
        scene.parts[0].plasticity.table = HardeningTable(points: pts)
    }

    print(String(format: "pipe fill | start %.2f MPa | nominal rate %.4f MPa/µs (ramp %.0f µs) | mesh %.2f mm | %@ | %@ steel | run up to %.0f µs",
                 p0 / 1e6, rate / 1e12, release.duration * 1e6, mesh * 1000, flow ? "flowing gas" : "uniform gas",
                 zhu ? "Zhu Fig. 5" : "1045 stand-in", scene.duration * 1e6))
    let clock = Date()
    var s = try AssemblySimulation(scene, refinement: scene.resolution.rawValue, stepLimit: .infinity)
    if let f = s.failure { print("could not start: \(f)"); return }
    var peak = 0.0, ledger = 0.0, nextPrint = 0.0
    var stoppedAt: Double?
    while s.step() {
        let e = s.energies
        ledger = max(ledger, abs(e.total - s.initialEnergy) / (s.initialEnergy + abs(e.gripWork) + e.pocketReleased))
        guard let p = s.gasPocketReading(0) else { continue }
        if p.breachTime == nil { peak = max(peak, p.pressure) }
        if s.time >= nextPrint {
            // Bore growth from the pocket area (area ∝ r²).
            let bore = sqrt(p.volume / p.startVolume) - 1
            print(String(format: "  t %6.1f µs | pressure %6.2f MPa | bore growth %6.3f%%%@", s.time * 1e6, p.pressure / 1e6, 100 * bore,
                         p.breachTime == nil ? "" : " | open"))
            nextPrint += 1e-5
        }
        if let b = p.breachTime, s.time > b + 2e-5 { break }
        if Date().timeIntervalSince(clock) > timeout { stoppedAt = s.time; break }
    }
    let p = s.gasPocketReading(0)
    let bore = p.map { sqrt($0.volume / $0.startVolume) - 1 } ?? 0
    print(String(format: "RESULT pipe-fill p0 %.2f rate %.4f mesh %.2f %@%@ | %@ | breach %@ at %.2f MPa | highest pressure while sealed %.2f MPa | bore growth at stop %.2f%% | %d pieces | worst ledger %.1e | %.0f s",
                 p0 / 1e6, rate / 1e12, mesh * 1000, flow ? "flow" : "uniform", zhu ? " zhu" : "",
                 s.failure ?? (stoppedAt != nil ? "time limit" : "ran"),
                 p?.breachTime.map { String(format: "%.1f µs", $0 * 1e6) } ?? "none", (p?.breachPressure ?? 0) / 1e6,
                 peak / 1e6, 100 * bore, s.fractureReading(0)?.pieces ?? 1, ledger, Date().timeIntervalSince(clock)))
}
