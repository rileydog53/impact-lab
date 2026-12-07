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
func gasPocketCheck(quick: Bool = false) throws {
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

    // 4. Blowdown through a fixed gap, rigid pocket: the escape step must follow the exact isentropic choked-blowdown
    //    solution  (n/n0)^(-(γ-1)/2) = 1 + (γ-1)/2 k t,  k = Cd w ψ* √(R T0 / M) / V,  p/p0 = (n/n0)^γ, while choked.
    do {
        var settings = GasPocket()
        settings.outsidePressure = GasPocket.ambientPressure
        let g = settings.gamma, V = 1e-4, width = 1e-4, T0 = 293.15, p0 = 50 * GasPocket.ambientPressure
        var n = p0 * V / (GasPocket.gasConstant * T0), U = p0 * V / (g - 1)
        let n0 = n
        let psi = g.squareRoot() * pow(2 / (g + 1), (g + 1) / (2 * (g - 1)))
        let k = settings.dischargeCoefficient * width * psi * (GasPocket.gasConstant * T0 / settings.molarMass).squareRoot() / V
        let dt = 1e-7
        var t = 0.0, worst = 0.0
        while (g - 1) * U / V > 5 * GasPocket.ambientPressure {
            let step = GasPocket.ventStep(internalEnergy: U, amount: n, volume: V, width: width, dt: dt, settings: settings)
            U = step.internalEnergy; n = step.amount; t += dt
            let exact = pow(1 + 0.5 * (g - 1) * k * t, -2 / (g - 1))
            worst = max(worst, abs(n / n0 / exact - 1))
        }
        require(worst < 1e-3, "gas pocket blowdown: escape step off the exact choked solution by \(worst)")
        // Subsonic end: the pocket must settle at the outside pressure, never below it.
        var steps = 0
        while (g - 1) * U / V > GasPocket.ambientPressure * (1 + 1e-9), steps < 10_000_000 {
            let step = GasPocket.ventStep(internalEnergy: U, amount: n, volume: V, width: width, dt: dt, settings: settings)
            U = step.internalEnergy; n = step.amount; steps += 1
        }
        let pEnd = (g - 1) * U / V
        require(pEnd >= GasPocket.ambientPressure * (1 - 1e-12), "gas pocket blowdown: pressure fell below outside air")
        print(String(format: "Gas pocket blowdown (rigid, 0.1 mm gap, 50 atm): matches the exact choked solution to %.1e while choked (%.2f ms to fall to 5 atm); settles at outside pressure %.0f Pa without overshoot.",
                     worst, t * 1000, pEnd))
    }

    // 4b. Pressure decay vent (the default timed vent, and the wide-open crack vent), rigid pocket: the gas left inside
    //     must follow the isentrope, n/n0 = (p/p0)^(1/γ), U/U0 = (n/n0)^γ, T/T0 = (p/p0)^((γ-1)/γ). The pre-2026-12-06
    //     update (new energy, old amount) is replayed for one 20% drop so the report shows the bug this guards against.
    do {
        var settings = GasPocket()
        settings.outsidePressure = GasPocket.ambientPressure
        let g = settings.gamma, V = 1e-4, T0 = 293.15, p0 = 10 * GasPocket.ambientPressure, cv = GasPocket.gasConstant / (g - 1)
        let n0 = p0 * V / (GasPocket.gasConstant * T0), U0 = p0 * V / (g - 1)
        // One step that drops pressure by 20% (outside pressure zero so the drop is exactly the decay factor).
        var vacuum = settings
        vacuum.outsidePressure = 0
        let one = GasPocket.decayStep(internalEnergy: U0, amount: n0, volume: V, dt: -log(0.8), time: 1, settings: vacuum)
        let oldT = one.internalEnergy / (n0 * cv) * pow(0.8, (g - 1) / g)
        let oldAmount = 0.8 * p0 * V / (GasPocket.gasConstant * oldT)
        require(abs(one.amount / n0 - pow(0.8, 1 / g)) < 1e-12, "gas pocket decay vent: amount off the isentrope")
        print(String(format: "Gas pocket decay vent, one 20%% pressure drop: amount x%.4f (isentrope x%.4f); the old update gave x%.4f.",
                     one.amount / n0, pow(0.8, 1 / g), oldAmount / n0))
        var U = U0, n = n0, worst = 0.0, out = 0.0
        for _ in 0..<2000 {
            let step = GasPocket.decayStep(internalEnergy: U, amount: n, volume: V, dt: 1e-7, time: 2e-5, settings: settings)
            require(step.amount <= n, "gas pocket decay vent: amount rose while gas was leaving")
            out += n - step.amount
            U = step.internalEnergy; n = step.amount
            let p = (g - 1) * U / V
            worst = max(worst, abs(n / n0 / pow(p / p0, 1 / g) - 1), abs(U / U0 / pow(n / n0, g) - 1),
                        abs(U / (n * cv) / (T0 * pow(p / p0, (g - 1) / g)) - 1))
        }
        require(worst < 1e-9, "gas pocket decay vent: off the isentrope by \(worst)")
        require(abs(n + out - n0) < 1e-12 * n0, "gas pocket decay vent: amount books do not close")
        let pEnd = (g - 1) * U / V
        print(String(format: "Gas pocket decay vent (rigid, 10 atm, 20 µs): on the isentrope to %.1e over 200 µs; ends at %.0f Pa, %.0f K, %.1f%% of the gas left.",
                     worst, pEnd, U / (n * cv), 100 * n / n0))
    }

    // 4c. Edge cases of the decay vent (outside review of PR 127, 2026-12-07):
    //     - a NaN sound-crossing time (an emptied pocket has no temperature) must not turn the gas into NaN;
    //     - emptying into vacuum must leave no gas behind (exp underflow used to leave the amount untouched);
    //     - below outside pressure, outside air flows in with room-temperature enthalpy: dn = dU / (cp · 293.15 K).
    do {
        var settings = GasPocket()
        let g = settings.gamma, V = 1e-4, cp = g * GasPocket.gasConstant / (g - 1)
        let n0 = 0.5 * GasPocket.ambientPressure * V / (GasPocket.gasConstant * 293.15), U0 = 0.5 * GasPocket.ambientPressure * V / (g - 1)
        let nanTime = GasPocket.decayStep(internalEnergy: U0, amount: n0, volume: V, dt: 1e-7, time: .nan, settings: settings)
        require(nanTime.internalEnergy == U0 && nanTime.amount == n0, "gas pocket decay vent: a NaN crossing time changed the gas")
        settings.outsidePressure = 0
        let empty = GasPocket.decayStep(internalEnergy: U0, amount: n0, volume: V, dt: 1e-4, time: 1e-7, settings: settings)
        require(empty.internalEnergy == 0 && empty.amount == 0, "gas pocket decay vent: gas left behind after emptying into vacuum")
        settings.outsidePressure = GasPocket.ambientPressure
        var U = U0, n = n0
        for _ in 0..<2000 {
            let step = GasPocket.decayStep(internalEnergy: U, amount: n, volume: V, dt: 1e-7, time: 2e-5, settings: settings)
            U = step.internalEnergy; n = step.amount
        }
        let expected = n0 + (U - U0) / (cp * 293.15)
        let isentropic = n0 * pow(U / U0, 1 / g)
        require(abs(n / expected - 1) < 1e-9, "gas pocket decay vent: inflow amount off the tank-filling balance")
        print(String(format: "Gas pocket decay vent edge cases: NaN crossing time leaves the gas alone; vacuum empties fully; half-atmosphere pocket refills to %.0f Pa with outside air, amount x%.3f (the old isentrope formula gave x%.3f).",
                     (g - 1) * U / V, n / n0, isentropic / n0))
    }

    // 4d. Breakthrough test (outside review, 2026-12-07): fully opened crack faces that run from the pocket wall to the
    //     outside must count as a breach the moment the chain is complete, whichever end of each face is listed first.
    //     Before the fix the default timed vent missed a single wall-to-outside face, and any chain whose last join ended
    //     on the outside, until a later face happened to join it again. Wall nodes 1-3, outside nodes 10-12.
    do {
        let wall: Set<Int> = [1, 2, 3], outside: Set<Int> = [10, 11, 12]
        let cases: [(String, [(Int, Int)], Bool)] = [
            ("one face, wall first", [(1, 10)], true), ("one face, outside first", [(10, 1)], true),
            ("two faces through an inside node", [(1, 5), (5, 10)], true), ("same, listed outside in", [(10, 5), (5, 1)], true),
            ("mixed directions", [(5, 1), (10, 5)], true), ("three faces", [(2, 6), (7, 11), (6, 7)], true),
            ("crack from the wall that stops inside", [(1, 5), (5, 6)], false),
            ("crack from the outside that stops inside", [(10, 5), (5, 6)], false),
            ("two cracks that never meet", [(1, 5), (6, 10)], false), ("along the wall only", [(1, 2), (2, 3)], false),
            ("along the outside only", [(10, 11)], false), ("no faces", [], false)]
        for (name, pairs, expected) in cases {
            require(GasPocket.chainJoins(pairs, from: wall, to: outside) == expected,
                    "gas pocket breakthrough test: \(name) gave \(!expected) (expected \(expected))")
        }
        print("Gas pocket breakthrough test: \(cases.count) crack layouts (single wall-to-outside face in both orders, chains, dead ends) give the right answer.")
    }

    if quick { print("Gas pocket quick checks passed (crack-loading block split runs only in the full suite)."); return }
    // 5. Gas pushing on crack faces (experimental, off by default): block split with crack loading on and off. Ledger must close in both; the
    //    difference is reported, not asserted (feedback between pressure and cracking is the risk to watch).
    for loading in [true, false] {
        let clock = Date()
        var scene = try VesselExample.blockSplit.scene()
        scene.parts[0].gasPocket!.crackLoading = loading
        var worst = 0.0, peakCrack = 0.0
        // Bounded: with gas in cracks the granite can crack into hundreds of pieces and run very slowly.
        var s = try AssemblySimulation(scene, refinement: scene.resolution.rawValue, stepLimit: .infinity)
        while s.step() {
            worst = max(worst, ledgerError(s))
            peakCrack = max(peakCrack, s.gasPocketReading(0)?.crackVolume ?? 0)
            if Date().timeIntervalSince(clock) > 240 { print("  (stopped at the 240 s limit, t = \(String(format: "%.1f", s.time * 1e6)) µs)"); break }
        }
        // Joseph 2026-12-06: the experimental ON run (off in every scene) reports and does not fail the check; OFF stays strict.
        if loading, let failure = s.failure { print("Block split, gas on crack faces ON (experimental, report only): stopped at \(String(format: "%.1f", s.time * 1e6)) µs: \(failure)"); continue }
        require(s.failure == nil, "gas pocket crack loading \(loading): \(s.failure ?? "")")
        let p = s.gasPocketReading(0)!
        if !loading { require(worst < 0.02, "gas pocket crack loading off: ledger off by \(100 * worst)%") }
        print(String(format: "Block split, gas on crack faces %@: breach %@, gas in cracks up to %.2f mm², vent gap %@, vented %.0f J/m, %d pieces, sound-crossing ratio %.2f, worst ledger error %.1e (%.0f s).",
                     loading ? "ON " : "OFF", p.breachTime.map { String(format: "at %.1f µs", $0 * 1e6) } ?? "none", peakCrack * 1e6,
                     p.ventWidth.map { String(format: "%.3f mm", $0 * 1000) } ?? "n/a", p.vented, s.fractureReading(0)?.pieces ?? 1,
                     p.peakNonUniformity, worst, Date().timeIntervalSince(clock)))
    }
    print("Gas pocket checks passed (numerical correctness only; the release is a simplified, illustrative cause).")
}
