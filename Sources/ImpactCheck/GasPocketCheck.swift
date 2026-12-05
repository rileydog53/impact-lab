import Foundation
import ImpactPhysics
import simd

/// `--gas-pocket`: numerical checks of the sealed gas pocket and the simplified energy release.
/// 1. Off switch: a pocket with `enabled: false` gives bit-identical results to no pocket at all.
/// 2. Squeeze: a soft block with an air pocket is crushed by the test machine; the pocket pressure must follow
///    the ideal-gas adiabat p0 (V0/V)^γ and pV = nRT, and the energy ledger must close.
/// 3. Release: a metal block with a pocket and the typical placeholder release; the ledger must close, all of
///    the fill energy must be released, the gas/heat split must match the setting, and the pocket must grow.
/// Numerical correctness only: none of this says the release resembles a real material.
func gasPocketCheck() throws {
    let square: [[Double]] = [[-0.02, -0.02], [0.02, -0.02], [0.02, 0.02], [-0.02, 0.02]]
    let hole = (0..<24).map { k -> [Double] in
        let a = 2 * Double.pi * Double(k) / 24
        return [0.006 * cos(a), 0.006 * sin(a)]
    }

    func scene(material: [String: Any], pocket: [String: Any]?, grip: Bool, duration: Double) throws -> AssemblyScene {
        var part: [String: Any] = ["name": "Block", "shape": "outline", "center": [0, 0], "support": "clampBottom",
                                   "outline": ["outer": square, "holes": [hole], "meshSize": 0.002],
                                   "material": material]
        if grip { part["grip"] = ["edge": "top", "velocity": [0, -2], "ramp": 0.0005] }
        if let pocket { part["gasPocket"] = pocket }
        let document: [String: Any] = ["duration": duration, "monitor": "Block", "parts": [part]]
        return try AssemblyScene.document(try JSONSerialization.data(withJSONObject: document))
    }

    func run(_ scene: AssemblyScene, stepScale: Double = 1, sample: ((AssemblySimulation) -> Void)? = nil) throws -> AssemblySimulation {
        var simulation = try AssemblySimulation(scene, refinement: scene.resolution.rawValue, stepLimit: .infinity, stepScale: stepScale)
        require(simulation.failure == nil, "gas pocket: \(simulation.failure ?? "")")
        while simulation.step() { sample?(simulation) }
        require(simulation.failure == nil, "gas pocket run failed: \(simulation.failure ?? "")")
        return simulation
    }

    func ledgerError(_ s: AssemblySimulation) -> Double {
        let e = s.energies
        let scale = s.initialEnergy + abs(e.gripWork) + e.pocketReleased
        return abs(e.total - s.initialEnergy) / scale
    }

    let soft: [String: Any] = ["young": 5e6, "density": 1100, "poisson": 0.45]

    // 1. Off switch.
    let plain = try run(try scene(material: soft, pocket: nil, grip: true, duration: 0.004))
    let off = try run(try scene(material: soft, pocket: ["enabled": false, "pressure": 3e5], grip: true, duration: 0.004))
    require(plain.body(0).position == off.body(0).position && plain.body(0).velocity == off.body(0).velocity
            && plain.energies.total == off.energies.total, "gas pocket: switched-off pocket changed the results")
    print("Gas pocket off switch: bit-identical positions, velocities and ledger total (\(plain.body(0).position.count) nodes).")

    // 2. Squeeze an air pocket at 3 atm inside a soft block.
    var worstAdiabat = 0.0, worstIdeal = 0.0, worstLedger = 0.0
    let squeezed = try run(try scene(material: soft, pocket: ["pressure": 3e5], grip: true, duration: 0.004)) { s in
        guard let r = s.gasPocketReading(0) else { return }
        worstAdiabat = max(worstAdiabat, abs(r.pressure / r.adiabaticPressure - 1))
        worstIdeal = max(worstIdeal, abs(r.pressure * r.volume / (r.amount * GasPocket.gasConstant * r.temperature) - 1))
        worstLedger = max(worstLedger, ledgerError(s))
    }
    let r = squeezed.gasPocketReading(0)!
    require(r.volume < 0.95 * r.startVolume, "gas pocket squeeze: the pocket barely shrank (V/V0 = \(r.volume / r.startVolume))")
    require(worstAdiabat < 1e-9 && worstIdeal < 1e-9, "gas pocket squeeze: ideal-gas law broken (\(worstAdiabat), \(worstIdeal))")
    require(worstLedger < 0.01, "gas pocket squeeze: ledger off by \(100 * worstLedger)%")
    print(String(format: "Gas pocket squeeze: V/V0 %.3f, p %.0f kPa (adiabat %.0f kPa), T %.1f K; worst adiabat error %.1e, worst pV=nRT error %.1e, worst ledger error %.1e.",
                 r.volume / r.startVolume, r.pressure / 1000, r.adiabaticPressure / 1000, r.temperature,
                 worstAdiabat, worstIdeal, worstLedger))

    // Pressure alone (no grip): a 3 atm pocket in the soft block bulges it; ledger must close.
    var bulgeLedger = 0.0
    let bulge = try run(try scene(material: soft, pocket: ["pressure": 3e5], grip: false, duration: 0.004)) { bulgeLedger = max(bulgeLedger, ledgerError($0)) }
    let b = bulge.gasPocketReading(0)!
    require(b.volume > b.startVolume && bulgeLedger < 0.01, "gas pocket bulge: pocket did not grow or ledger off (\(bulgeLedger))")
    print(String(format: "Gas pocket bulge (3 atm, soft block): V/V0 %.4f, p %.0f kPa, worst ledger error %.1e.",
                 b.volume / b.startVolume, b.pressure / 1000, bulgeLedger))

    // 3. Simplified release in an aluminium block, typical placeholder energy, at two step sizes.
    let metal: [String: Any] = ["profile": "aluminum-6061-t6", "elasticOnly": false]
    let release: [String: Any] = ["trigger": "time", "triggerValue": 1e-5, "duration": 2e-5, "gasShare": 0.3]
    var results: [(GasPocketReading, Double, Double)] = []
    for scale in [1.0, 0.5] {
        var worst = 0.0
        let s = try run(try scene(material: metal, pocket: ["release": release], grip: false, duration: 1e-4), stepScale: scale) {
            worst = max(worst, ledgerError($0))
        }
        let p = s.gasPocketReading(0)!
        let fill = GasPocket.Release.typicalEnergyPerKilogram * GasPocket.Release.typicalFillDensity * p.startVolume
        require(abs(p.released / fill - 1) < 1e-9, "gas pocket release: released \(p.released) J/m of \(fill)")
        require(abs(p.releasedToGas - 0.3 * p.released) < 1e-9 * fill && abs(s.energies.pocketHeat - 0.7 * p.released) < 1e-9 * fill,
                "gas pocket release: gas/heat split wrong")
        require(p.volume > p.startVolume, "gas pocket release: the pocket did not grow")
        require(worst < 0.01, "gas pocket release: ledger off by \(100 * worst)%")
        let rise = IllustrativeHeating.temperatureRise(s.replayBody(0)).max() ?? 0
        require(rise > 0, "gas pocket release: heat share did not reach the temperature view")
        results.append((p, worst, s.energies.plastic))
        print(String(format: "Gas pocket release (step x%.1f): %.0f J/m released (typical placeholder), peak state now p %.1f MPa, T %.0f K, V/V0 %.3f, plastic dissipation %.0f J/m, hottest wall warming %.0f K, worst ledger error %.1e.",
                     scale, p.released, p.pressure / 1e6, p.temperature, p.volume / p.startVolume, s.energies.plastic, rise, worst))
    }
    let change = abs(results[0].0.volume / results[1].0.volume - 1)
    print(String(format: "Gas pocket release: halving the step changes the final pocket volume by %.2e (relative).", change))
    require(change < 0.01, "gas pocket release: result depends on the step size (\(change))")
    print("Gas pocket checks passed (numerical correctness only; the release is a simplified, illustrative cause).")
}
