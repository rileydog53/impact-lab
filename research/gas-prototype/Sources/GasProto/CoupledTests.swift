import Foundation

// Coupled gas + solid tests (1D). Exact references:
// - couple-spring / couple-light: a gas column closed at x = 0 with a movable wall of mass M per area
//   at x = L and constant pressure p0 behind it. Its slowest natural mode satisfies
//   (kL) tan(kL) = rho0 L / M with omega = c0 k (linear acoustics). Heavy wall: a "gas spring";
//   weightless wall: a quarter-wave organ pipe, frequency c0 / 4L.
// - couple-bar: gas at 10 MPa suddenly loads the free end of an unstressed bar. The interface
//   pressure p* satisfies f_gas(p*) + p* / (rho_s c_s) = 0 (gas rarefaction meets a solid stress wave).

let airP0 = 1.0e5, airRho0 = 1.189

func modeRoot(_ mu: Double) -> Double {         // x tan x = mu on (0, pi/2)
    var lo = 0.0, hi = Double.pi / 2 - 1e-15
    for _ in 0..<200 { let mid = 0.5 * (lo + hi); if mid * tan(mid) < mu { lo = mid } else { hi = mid } }
    return 0.5 * (lo + hi)
}

struct ModeRun {
    var period = Double.nan, exact = Double.nan
    var stable = true, ledger = Double.nan, massDrift = Double.nan
    var decayPerPeriod = Double.nan, steps = 0, subSteps = 0, splits = 0, merges = 0, seconds = 0.0
}

/// Column 0..L of air in its slowest natural mode (pressure amplitude eps * p0), wall = `bar`.
func runMode(bar: ElasticBar, wallMass M: Double, L: Double = 0.1, cells: Int = 200, eps: Double = 0.01,
             periods: Double = 5, scheme: CouplingScheme) -> ModeRun {
    let g = gammaAir, h = L / Double(cells)
    let c0 = (g * airP0 / airRho0).squareRoot()
    let x = modeRoot(airRho0 * L / M), k = x / L, omega = c0 * k
    let B = -eps * airP0 / (airRho0 * c0 * c0 * k)        // gas displacement amplitude
    let xiL = B * sin(k * L)
    let gas = GasColumn(cell: h, wall: L + xiL, rho: airRho0, u: 0, p: airP0, gamma: g, capacity: cells * 4)
    func setCell(_ xc: Double) -> (Double, Double) {
        let p = airP0 * (1 + eps * cos(k * xc))
        let rho = airRho0 * pow(p / airP0, 1 / g)
        return (rho, p / (g - 1))
    }
    for i in 0..<gas.nr { let s = setCell((Double(i) + 0.5) * h); gas.r[i] = s.0; gas.m[i] = 0; gas.e[i] = s.1 }
    let sw = setCell(Double(gas.nr) * h + 0.5 * gas.ell)
    gas.qr = sw.0 * gas.ell; gas.qm = 0; gas.qe = sw.1 * gas.ell
    for i in 0...bar.n { bar.u[i] = xiL; bar.v[i] = 0 }
    bar.lastHalfV0 = 0
    // Mode energy scale: acoustic energy at t = 0 (all potential), integral of p'^2 / (2 rho0 c0^2).
    var eMode = 0.0
    for i in 0..<10000 { let xc = (Double(i) + 0.5) * L / 10000; let pp = eps * airP0 * cos(k * xc); eMode += pp * pp / (2 * airRho0 * c0 * c0) * L / 10000 }
    var out = ModeRun(); out.exact = 2 * Double.pi / omega
    let t0 = gas.totals(), e0 = t0.energy + bar.energy()
    let vScale = eps * airP0 / (airRho0 * c0)
    var t = 0.0, prevV = 0.0, prevT = 0.0, crossings: [Double] = [], peaks: [Double] = [], cycleMax = 0.0
    let tEnd = periods * out.exact
    let clock = Date()
    while t < tEnd {
        let dt = coupledStep(gas, bar, scheme: scheme, maxDt: tEnd - t)
        t += dt; out.steps += 1
        let v = bar.meanV                 // the wall as a whole (an elastic wall also rings inside)
        if gas.broken || !v.isFinite || abs(v) > 100 * vScale + 100 * omega * abs(xiL) || dt == 0 { out.stable = false; break }
        cycleMax = max(cycleMax, abs(v))
        if prevV > 0 && v <= 0 {
            crossings.append(prevT + (t - prevT) * prevV / (prevV - v))
            peaks.append(cycleMax); cycleMax = 0
        }
        prevV = v; prevT = t
    }
    out.seconds = Date().timeIntervalSince(clock)
    out.subSteps = bar.subSteps; out.splits = gas.splits; out.merges = gas.merges
    if out.stable {
        if crossings.count >= 3 { out.period = (crossings.last! - crossings.first!) / Double(crossings.count - 1) }
        if peaks.count >= 3 { out.decayPerPeriod = 1 - pow(peaks.last! / peaks[1], 1 / Double(peaks.count - 2)) }
        let t1 = gas.totals()
        out.ledger = abs(t1.energy + bar.energy() - e0) / eMode
        out.massDrift = abs(t1.mass - t0.mass) / t0.mass
    }
    return out
}

func printMode(_ r: ModeRun) {
    if !r.stable { print("    BLEW UP after \(r.steps) steps"); return }
    print("    period \(fmt(r.period * 1e3, 6)) ms vs exact \(fmt(r.exact * 1e3, 6)) ms (error \(fmt(100 * (r.period / r.exact - 1), 3))%)")
    print("    energy ledger (gas + wall) change / mode energy: \(fmtE(r.ledger)); gas mass drift \(fmtE(r.massDrift))")
    print("    amplitude loss per period (numerical damping in the gas): \(fmt(100 * r.decayPerPeriod, 3))%")
    print("    gas steps \(r.steps), solid sub-steps \(r.subSteps), wall-cell splits \(r.splits) merges \(r.merges), \(fmt(r.seconds, 3)) s")
}

// MARK: - couple-spring

func testCoupleSpring() {
    print("\n== couple-spring: 2 mm steel wall (elastic, 8 elements) on a 10 cm air column, 1 atm ==")
    print("  wall cell kept 1 to 2 gas cells long; wall pressure from the exact piston problem; solid sub-cycles")
    let M = 7850 * 0.002
    print("  tolerances, set before the run: period within 1% of exact, energy ledger within 1% of the mode's energy, gas mass to 1e-12")
    for scheme in [CouplingScheme.traditional, .impedance] {
        let bar = ElasticBar(elements: 8, length: 0.002, density: 7850, modulus: 200e9, front: 0.1, fixedBack: false, pBack: airP0)
        let r = runMode(bar: bar, wallMass: M, scheme: scheme)
        print("  scheme: \(scheme == .traditional ? "traditional (pressure frozen over a step)" : "impedance-corrected")")
        printMode(r)
        let tag = scheme == .traditional ? "traditional" : "impedance"
        verdict("couple-spring", r.stable && abs(r.period / r.exact - 1) < 0.01, "\(tag): period within 1%")
        verdict("couple-spring", r.stable && r.ledger < 0.01, "\(tag): energy ledger closes within 1% of mode energy")
        verdict("couple-spring", r.stable && r.massDrift < 1e-12, "\(tag): gas mass conserved to 1e-12")
    }
}

// MARK: - couple-light

func testCoupleLight() {
    print("\n== couple-light: rigid wall of decreasing mass on the same air column (the light-wall risk) ==")
    print("  gas 'added mass' per step here: rho0 c0 dt = \(fmtE(airRho0 * 343.2 * 0.8 * 0.0005 / 343.2)) kg/m^2")
    print("  PASS needs the impedance-corrected scheme stable with period within 1% and ledger within 1% at every mass;")
    print("  the traditional scheme is reported for comparison (expected to blow up below some mass)")
    let masses: [(Double, String)] = [(2.7, "1 mm aluminium"), (0.27, "0.1 mm aluminium"), (0.027, "10 um foil"),
                                      (2.7e-3, "1 um film"), (2.7e-4, "0.1 um film"), (2.7e-6, "near weightless")]
    for (M, label) in masses {
        print("  wall \(fmtE(M)) kg/m^2 (\(label)), gas/wall mass ratio \(fmt(airRho0 * 0.1 / M, 4))")
        for scheme in [CouplingScheme.traditional, .impedance] {
            let bar = ElasticBar(elements: 0, length: 0, density: 0, modulus: 0, front: 0.1, fixedBack: false, pBack: airP0, rigidMass: M)
            let r = runMode(bar: bar, wallMass: M, scheme: scheme)
            print("   \(scheme == .traditional ? "traditional" : "impedance  "):")
            printMode(r)
            if scheme == .impedance {
                verdict("couple-light", r.stable && abs(r.period / r.exact - 1) < 0.01 && r.ledger < 0.01,
                        "impedance scheme at \(fmtE(M)) kg/m^2: stable, period within 1%, ledger within 1%")
            }
        }
    }
}

// MARK: - couple-bar

func interfacePressure(gas s: PrimState, solidImpedance zs: Double) -> Double {
    var lo = 1e-9 * s.p, hi = s.p
    for _ in 0..<200 {
        let mid = 0.5 * (lo + hi)
        if ExactRiemann.f(mid, s, gammaAir).0 + mid / zs < 0 { lo = mid } else { hi = mid }
    }
    return 0.5 * (lo + hi)
}

struct BarRun { var drop = 0.0, stress = 0.0, gasDrop = 0.0, wallP = 0.0, ledger = 0.0, seconds = 0.0, steps = 0, subSteps = 0, splits = 0, broken = false }

func runBar(E: Double, rho: Double, tEnd: Double, scheme: CouplingScheme, lock: Bool) -> (BarRun, Double) {
    let p0 = 1.0e7, rhoG = p0 / (287.05 * 293.15)
    let L = 0.1, h = 0.0005
    let gas = GasColumn(cell: h, wall: L, rho: rhoG, u: 0, p: p0, gamma: gammaAir, capacity: 2000)
    let bar = ElasticBar(elements: 400, length: 0.2, density: rho, modulus: E, front: L, fixedBack: true, pBack: 0)
    let pStar = interfacePressure(gas: PrimState(rho: rhoG, u: 0, p: p0), solidImpedance: (E * rho).squareRoot())
    let e0 = gas.totals().energy + bar.energy()
    var t = 0.0, out = BarRun()
    let clock = Date()
    while t < tEnd {
        let dt = coupledStep(gas, bar, scheme: scheme, lockToSolid: lock, maxDt: tEnd - t)
        if gas.broken || dt == 0 { out.broken = true; break }
        t += dt; out.steps += 1
    }
    out.seconds = Date().timeIntervalSince(clock)
    // Average stress behind the wave: skip 5 elements at the front and 30 behind the wave front.
    let reach = Int(bar.waveSpeed * tEnd / bar.h)
    var s = 0.0, cnt = 0
    for e in 5..<max(6, reach - 30) { s += bar.stress(element: e); cnt += 1 }
    out.stress = -s / Double(cnt)                         // compressive stress, positive
    out.drop = p0 - out.stress                            // drop seen from the solid side
    out.wallP = gas.wallState.p
    out.gasDrop = p0 - out.wallP                          // drop seen from the gas side
    out.ledger = abs(gas.totals().energy + bar.energy() - e0) / max(bar.energy(), 1e-300)
    out.subSteps = bar.subSteps; out.splits = gas.splits
    return (out, p0 - pStar)
}

func testCoupleBar() {
    print("\n== couple-bar: air at 10 MPa suddenly loads the end of a 20 cm bar (other end held) ==")
    print("  exact interface pressure p* from gas rarefaction + solid stress wave. Two views of the answer:")
    print("  gas side: pressure in the gas next to the wall; solid side: average compressive stress behind the solid's wave front.")
    print("  tolerances (revised once, see COUPLING.md): pressure drop p0 - p* seen from the gas within 2%;")
    print("  solid stress within 0.5% of p*; ledger (gas + bar energy) within 1e-3 of the energy put into the bar;")
    print("  sub-cycled vs gas-locked-to-solid steps: gas-side drop within 1%, solid stress within 0.05%")
    let cases: [(String, Double, Double, Double)] = [("steel", 200e9, 7850, 30e-6), ("soft plastic, 100 MPa", 1e8, 1000, 200e-6)]
    for (name, E, rho, tEnd) in cases {
        for scheme in [CouplingScheme.traditional, .impedance] {
            let (r, exactDrop) = runBar(E: E, rho: rho, tEnd: tEnd, scheme: scheme, lock: false)
            let pStar = 1e7 - exactDrop
            let tag = "\(name), \(scheme == .traditional ? "traditional" : "impedance")"
            print("  \(tag):")
            if r.broken { print("    BLEW UP"); verdict("couple-bar", false, "\(tag): ran"); continue }
            print("    exact p* \(fmt(pStar, 8)) Pa (drop \(fmt(exactDrop, 6)) Pa)")
            print("    gas side: wall pressure \(fmt(r.wallP, 8)) Pa, drop \(fmt(r.gasDrop, 6)) (error \(fmt(100 * (r.gasDrop / exactDrop - 1), 3))%)")
            print("    solid side: stress \(fmt(r.stress, 8)) Pa (error \(fmt(100 * (r.stress / pStar - 1), 3))%), drop \(fmt(r.drop, 6)) (error \(fmt(100 * (r.drop / exactDrop - 1), 3))%)")
            print("    ledger \(fmtE(r.ledger)); gas steps \(r.steps), solid sub-steps \(r.subSteps), wall-cell splits \(r.splits), \(fmt(r.seconds * 1e3, 3)) ms")
            verdict("couple-bar", abs(r.gasDrop / exactDrop - 1) < 0.02, "\(tag): gas-side drop within 2%")
            verdict("couple-bar", abs(r.stress / pStar - 1) < 0.005, "\(tag): solid stress within 0.5% of p*")
            verdict("couple-bar", r.ledger < 1e-3, "\(tag): energy ledger within 1e-3")
        }
    }
    let (sub, _) = runBar(E: 200e9, rho: 7850, tEnd: 30e-6, scheme: .impedance, lock: false)
    let (lock, exactDrop) = runBar(E: 200e9, rho: 7850, tEnd: 30e-6, scheme: .impedance, lock: true)
    print("  steel, gas forced to the solid's step: gas-side drop \(fmt(lock.gasDrop, 6)) Pa (exact \(fmt(exactDrop, 6))), stress \(fmt(lock.stress, 8)), gas steps \(lock.steps), \(fmt(lock.seconds * 1e3, 3)) ms")
    print("  steel, gas takes its own step, solid sub-cycles: gas-side drop \(fmt(sub.gasDrop, 6)) Pa, stress \(fmt(sub.stress, 8)), gas steps \(sub.steps), \(fmt(sub.seconds * 1e3, 3)) ms (speed-up \(fmt(lock.seconds / sub.seconds, 3))x)")
    verdict("couple-bar", abs(sub.gasDrop / lock.gasDrop - 1) < 0.01 && abs(sub.stress / lock.stress - 1) < 5e-4,
            "sub-cycled and locked runs agree (gas-side drop within 1%, stress within 0.05%)")
}
