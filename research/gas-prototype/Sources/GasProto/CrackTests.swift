import Foundation

// Stage 5 gate tests (COUPLING.md): a crack opens and gas vents through it.
// Tolerances written before the first run (also in the task's working notes):
//   crack-sealed:  an elastic steel ring with a tied crack seam, 2 MPa gas inside, 0.1 MPa outside, coupled
//                  for 2000 steps. Gas inside the ring changes by at most 1e-12 of its mass (no gas through a
//                  closed wall); the tied seam stays exactly shut (gap below 1e-15 m); total gas mass 1e-12.
//   orifice-blow:  ring held still, crack opened 0.4 mm at the bore (0.8 of a cell, so the orifice model
//                  carries the flow, discharge coefficient fixed at 1). 1 MPa inside, 0.1 MPa outside, closed 80 mm
//                  box. Gas left inside within 1% of the exact blowdown of a vessel through a choked slot
//                  (isentropic, ideal gas) at half and one time constant; the mass the orifice booked equals
//                  what the vessel lost to 1e-12 of the starting mass; total gas mass and energy to 1e-12.
//   resolved-slit: ring held still, crack opened 3 mm at the bore (6 cells, gas flows on the grid). Same gas.
//                  Discharge coefficient (vessel's mass loss over 0.15 to 0.35 ms against the ideal choked
//                  slot formula at the vessel's mean state) within 0.75 to 0.95. That band is a guess from
//                  measured thick-orifice data (about 0.82 to 0.87, circular holes) and unverified theory;
//                  the sources that would settle it are paywalled. Gas mass to 1e-12. A finer grid
//                  (0.25 mm) is run and reported, not gated.
//   tear-vent:     coupled demonstration. A ring of a made-up test metal (steel's density and stiffness,
//                  yield 100 MPa, no hardening: not a real alloy), 40 MPa gas inside. The seam lets go when
//                  the mean plastic strain of the triangles touching it reaches 0.05 (made-up limit). Runs
//                  to 0.3 ms. Must not blow up, must open and switch to flow on the grid, gas mass to 1e-12,
//                  books (gas energy change + work on the solid) to 1e-12 of the gas energy, no floor clamps.
// The crack path is chosen in advance. These tests check the gas side of a tear (sealing, orifice flow,
// the switch to resolved flow, exact books), not where or when real metal tears.

struct CrackCase {
    // Centre slightly off the grid lines so no seam lies exactly on one.
    let cx = 0.04 + 0.13e-3, cy = 0.04 + 0.21e-3
    let ri = 8e-3, ro = 11e-3, nr = 6, nt = 100
    static let steel = SolidMaterial(rho: 7850, E: 200e9, nu: 0.3, flow: nil)

    func build(_ mat: SolidMaterial) -> (TriSolid, CrackSeam) {
        let r = crackedRing(cx: cx, cy: cy, ri: ri, ro: ro, nr: nr, nt: nt, mat: mat)
        return (r.solid, CrackSeam(pairs: r.pairs, openLoop: r.openLoop, midWall: r.midWall, solid: r.solid))
    }

    /// Open the crack for a held test: squeeze every node's angle round the centre so the copy side ends up
    /// `gap` radians short of the original side. The bore gap is then 2 ri sin(gap / 2).
    func openHeld(_ s: TriSolid, _ seam: CrackSeam, gap: Double) {
        let copies = Set(seam.pairs.map { $0.1 })
        for i in 0..<s.x.count {
            let dx = s.x[i] - cx, dy = s.y[i] - cy
            let r = hypot(dx, dy)
            var th = atan2(dy, dx)
            if th < 0 { th += 2 * Double.pi }
            if copies.contains(i) { th = 2 * Double.pi }
            if th < 1e-12 && !copies.contains(i) { th = 0 }
            let t2 = th * (2 * Double.pi - gap) / (2 * Double.pi)
            s.x[i] = cx + r * cos(t2); s.y[i] = cy + r * sin(t2)
        }
        s.ties = []
    }

    func box(h: Double) -> EB2D { ringGrid(cx: cx, cy: cy, halfWidth: 0.04, h: h) }
}

/// Fill by the mid-wall polygon: one state inside the vessel, another outside.
func fillVessel(_ g: EB2D, _ cp: DeformCoupler, _ s: CrackSeam, inside: PrimState, outside: PrimState) {
    for k in 0..<(g.nx * g.ny) {
        let st = cp.isInside(k, s) ? inside : outside
        g.setPrimitive(k % g.nx, k / g.nx, rho: st.rho, u: 0, v: 0, p: st.p)
    }
    g.equalizeGroups()
}

func testCrackSealed() {
    print("== crack-sealed: no gas through a tied crack seam ==")
    let cc = CrackCase()
    let (solid, seam) = cc.build(CrackCase.steel)
    let g = cc.box(h: 0.5e-3)
    let cp = DeformCoupler(gas: g, solid: solid)
    cp.seam = seam
    fillVessel(g, cp, seam, inside: PrimState(rho: 1, u: 0, p: 2e6), outside: PrimState(rho: 0.1, u: 0, p: 1e5))
    let m0 = cp.regionMass(seam), t0 = g.totals()
    print("  grid \(g.nx) x \(g.ny) (cell 0.5 mm), \(solid.tri.count) triangles, closure error \(fmtE(cp.closureError()))")
    var worstIn = 0.0, worstGap = 0.0
    for _ in 0..<2000 {
        cp.step()
        if cp.broken { break }
        let m = cp.regionMass(seam)
        worstIn = max(worstIn, abs(m.inside - m0.inside) / m0.inside)
        for (a, b) in seam.pairs { worstGap = max(worstGap, hypot(solid.x[a] - solid.x[b], solid.y[a] - solid.y[b])) }
    }
    let t1 = g.totals()
    let dm = abs(t1.mass - t0.mass) / t0.mass
    print("  \(g.steps) gas steps to \(fmtE(g.time)) s, \(cp.solidSubsteps) solid steps; mean bore move \(fmtE(solid.loopRadius(1, cx: cc.cx, cy: cc.cy) - cc.ri)) m")
    print("  largest change of the gas inside the ring \(fmtE(worstIn)) of its mass; largest seam gap \(fmtE(worstGap)) m; total mass change \(fmtE(dm))")
    print("  guards: slope fallbacks \(g.slopeFallbacks), floor clamps \(g.floorClamps), node-mark mismatches \(cp.geomMismatch)")
    verdict("crack-sealed", !cp.broken, "ran without blowing up")
    verdict("crack-sealed", worstIn <= 1e-12, "no gas through the closed wall (inside mass to 1e-12)")
    verdict("crack-sealed", worstGap < 1e-15, "tied seam stays shut")
    verdict("crack-sealed", dm < 1e-12, "gas mass kept to 1e-12")
}

func testOrificeBlow() {
    print("== orifice-blow: vessel empties through a narrow crack (orifice model, coefficient fixed at 1) ==")
    orificeBlow(sharp: false)
}

// Added Dec 6 after the stage 5 runs, at Joey's ask: the same blowdown with the papers' sharp-slit coefficient.
func testOrificeBlowSlit() {
    print("== orifice-blow-slit: the same blowdown with the papers' sharp-slit coefficient ==")
    orificeBlow(sharp: true)
}

/// The vessel empties through a narrow crack. With `sharp` false the coefficient is fixed at 1 and the exact
/// choked blowdown is the reference (the original test, unchanged). With `sharp` true the coefficient is the
/// papers' sharp-slit value (sharpSlitCd), which changes with the pressure ratio at the mouth; the reference
/// is then the exact isentropic blowdown taken step by step with the coefficient the model used on each step
/// (so it checks the transfer and the books, not the coefficient itself, which orifice-cd checks).
func orificeBlow(sharp: Bool) {
    let name = sharp ? "orifice-blow-slit" : "orifice-blow"
    let cc = CrackCase()
    let (solid, seam) = cc.build(CrackCase.steel)
    let gap = 2 * asin(0.4e-3 / (2 * cc.ri))
    cc.openHeld(solid, seam, gap: gap)
    seam.mode = .orifice
    seam.coefficient = sharp ? .sharpSlit : .fixed(1)
    if sharp { seam.cdLog = [] }
    let g = cc.box(h: 0.5e-3)
    let cp = DeformCoupler(gas: g, solid: solid)
    cp.seam = seam
    cp.holdSolid = true
    let gm = g.gamma
    fillVessel(g, cp, seam, inside: PrimState(rho: 11.61, u: 0, p: 1e6), outside: PrimState(rho: 1.161, u: 0, p: 1e5))
    let t0 = g.totals()
    let st0 = cp.insideState(seam)
    let m0 = cp.regionMass(seam).inside
    let w = seam.width(solid)
    let c0 = (gm * st0.p / st0.rho).squareRoot()
    let phi = pow(2 / (gm + 1), (gm + 1) / (2 * (gm - 1)))
    let tau = st0.volume / (w * phi * c0)          // time constant with coefficient 1
    func exact(_ t: Double, cd: Double) -> Double { pow(1 + 0.5 * (gm - 1) * t * cd / tau, -2 / (gm - 1)) }
    /// Exact choked isentropic blowdown, step by step, with the coefficient the model used on each step.
    func stepped(to tEnd: Double) -> Double {
        let log = seam.cdLog ?? []
        var m = 1.0
        for (i, e) in log.enumerated() where e.t < tEnd {
            let t1 = i + 1 < log.count ? min(log[i + 1].t, tEnd) : tEnd
            let c = c0 * pow(m, 0.5 * (gm - 1))
            let tauI = st0.volume / (e.cd * w * phi * c)
            m *= pow(1 + 0.5 * (gm - 1) * (t1 - e.t) / tauI, -2 / (gm - 1))
        }
        return m
    }
    print("  grid \(g.nx) x \(g.ny), crack \(fmt(w * 1e3, 4)) mm at the bore (\(fmt(w / g.dx, 3)) cells), vessel \(fmtE(st0.volume)) m^2, time constant (coefficient 1) \(fmtE(tau)) s")
    var checks: [(t: Double, m: Double, ref: Double, cdUsed: Double)] = []
    for target in [0.5 * tau, tau] {
        while g.time < target && !cp.broken { cp.step(maxDt: target - g.time) }
        let m = cp.regionMass(seam).inside / m0
        checks.append((target, m, sharp ? stepped(to: target) : exact(target, cd: 1), seam.lastCd))
    }
    let t1 = g.totals()
    let lost = m0 - cp.regionMass(seam).inside
    let dmTot = abs(t1.mass - t0.mass) / t0.mass, deTot = abs(t1.energy - t0.energy) / t0.energy
    let st1 = cp.insideState(seam)
    print("  \(g.steps) gas steps; choked steps \(seam.chokedSteps), subsonic \(seam.subsonicSteps), reverse \(seam.reverseSteps), 20% limit hits \(seam.limitHits), bad cells \(seam.badCells)")
    print("  at the end: vessel pressure \(fmtE(st1.p)) Pa, outside pressure at the mouth \(fmtE(seam.lastPb)) Pa (ratio \(fmt(seam.lastPb / seam.lastP0, 3)); choked below 0.528)")
    let refName = sharp ? "exact, step by step with the coefficient used" : "exact"
    for c in checks {
        print("  t = \(fmtE(c.t)) s: gas left inside \(fmt(c.m, 6)), \(refName) \(fmt(c.ref, 6)) (\(fmt(100 * (c.m / c.ref - 1), 3))%); coefficient on the last step \(fmt(c.cdUsed, 4))")
    }
    if sharp, let log = seam.cdLog, let first = log.first {
        print("  coefficient used: first step \(fmt(first.cd, 4)), last step \(fmt(seam.lastCd, 4)) (papers' sharp slit, falls as the vessel empties)")
        for c in checks {
            print("  for comparison at t = \(fmtE(c.t)) s: coefficient 1 exact \(fmt(exact(c.t, cd: 1), 6)); fixed 0.8489 exact \(fmt(exact(c.t, cd: 0.8489), 6))")
        }
    }
    print("  orifice booked \(fmtE(seam.orificeMass)) kg/m, vessel lost \(fmtE(lost)) kg/m, difference \(fmtE(abs(seam.orificeMass - lost) / m0)) of the starting mass")
    print("  total mass change \(fmtE(dmTot)), total energy change \(fmtE(deTot)); floor clamps \(g.floorClamps)")
    verdict(name, !cp.broken, "ran without blowing up")
    if sharp {
        verdict(name, seam.subsonicSteps == 0 && seam.reverseSteps == 0 && seam.limitHits == 0, "choked throughout, so the reference applies")
        verdict(name, checks.allSatisfy { abs($0.m / $0.ref - 1) < 0.01 }, "gas left inside within 1% of the exact blowdown with the coefficient used")
    } else {
        verdict(name, checks.allSatisfy { abs($0.m / $0.ref - 1) < 0.01 }, "gas left inside within 1% of exact choked blowdown")
    }
    verdict(name, abs(seam.orificeMass - lost) / m0 < 1e-12, "orifice books match the vessel's loss to 1e-12")
    verdict(name, dmTot < 1e-12 && deTot < 1e-12, "gas mass and energy kept to 1e-12")
}

// Added Dec 6 while choosing the cutoff: a 3 mm crack (6 cells) held in orifice mode with the cutoff set to
// 48 for this test (the default is 6, which would switch it to the grid at once). Same check as
// orifice-blow-slit on a crack wide enough that the mouth stencils must grow with the gap.
func testOrificeWide() {
    print("== orifice-wide: vessel empties through a 3 mm crack held in orifice mode (cutoff set to 48 for this test) ==")
    let cc = CrackCase()
    let (solid, seam) = cc.build(CrackCase.steel)
    let gap = 2 * asin(3e-3 / (2 * cc.ri))
    cc.openHeld(solid, seam, gap: gap)
    seam.mode = .orifice
    seam.openCells = 48
    seam.cdLog = []
    let g = cc.box(h: 0.5e-3)
    let cp = DeformCoupler(gas: g, solid: solid)
    cp.seam = seam
    cp.holdSolid = true
    let gm = g.gamma
    fillVessel(g, cp, seam, inside: PrimState(rho: 11.61, u: 0, p: 1e6), outside: PrimState(rho: 1.161, u: 0, p: 1e5))
    let t0 = g.totals()
    let st0 = cp.insideState(seam)
    let m0 = cp.regionMass(seam).inside
    let w = seam.width(solid)
    let c0 = (gm * st0.p / st0.rho).squareRoot()
    let phi = pow(2 / (gm + 1), (gm + 1) / (2 * (gm - 1)))
    let tau = st0.volume / (w * phi * c0)
    func stepped(to tEnd: Double) -> Double {
        let log = seam.cdLog ?? []
        var m = 1.0
        for (i, e) in log.enumerated() where e.t < tEnd {
            let t1 = i + 1 < log.count ? min(log[i + 1].t, tEnd) : tEnd
            let c = c0 * pow(m, 0.5 * (gm - 1))
            m *= pow(1 + 0.5 * (gm - 1) * (t1 - e.t) * e.cd * w * phi * c / st0.volume, -2 / (gm - 1))
        }
        return m
    }
    print("  grid \(g.nx) x \(g.ny), crack \(fmt(w * 1e3, 4)) mm at the bore (\(fmt(w / g.dx, 3)) cells, cutoff \(fmt(seam.openCells, 3))), time constant (coefficient 1) \(fmtE(tau)) s")
    var checks: [(t: Double, m: Double, ref: Double, cd: Double)] = []
    for target in [0.5 * tau, tau] {
        while g.time < target && !cp.broken { cp.step(maxDt: target - g.time) }
        checks.append((target, cp.regionMass(seam).inside / m0, stepped(to: target), seam.lastCd))
    }
    let t1 = g.totals()
    let lost = m0 - cp.regionMass(seam).inside
    let dmTot = abs(t1.mass - t0.mass) / t0.mass, deTot = abs(t1.energy - t0.energy) / t0.energy
    print("  \(g.steps) gas steps; mode \(seam.mode); choked steps \(seam.chokedSteps), subsonic \(seam.subsonicSteps), reverse \(seam.reverseSteps), 20% limit hits \(seam.limitHits), bad cells \(seam.badCells)")
    for c in checks {
        print("  t = \(fmtE(c.t)) s: gas left inside \(fmt(c.m, 6)), exact step by step with the coefficient used \(fmt(c.ref, 6)) (\(fmt(100 * (c.m / c.ref - 1), 3))%); coefficient \(fmt(c.cd, 4)); with the grid's 0.970 it would be \(fmt(pow(1 + 0.5 * (gm - 1) * c.t * 0.970 / tau, -2 / (gm - 1)), 6))")
    }
    print("  orifice booked \(fmtE(seam.orificeMass)) kg/m, vessel lost \(fmtE(lost)) kg/m, difference \(fmtE(abs(seam.orificeMass - lost) / m0)) of the starting mass")
    print("  total mass change \(fmtE(dmTot)), total energy change \(fmtE(deTot)); floor clamps \(g.floorClamps)")
    verdict("orifice-wide", !cp.broken && seam.mode == .orifice, "ran without blowing up, stayed in orifice mode")
    verdict("orifice-wide", seam.subsonicSteps == 0 && seam.reverseSteps == 0 && seam.limitHits == 0, "choked throughout, no reverse flow, no limit hits")
    verdict("orifice-wide", checks.allSatisfy { abs($0.m / $0.ref - 1) < 0.01 }, "gas left inside within 1% of the exact blowdown with the coefficient used")
    verdict("orifice-wide", abs(seam.orificeMass - lost) / m0 < 1e-12, "orifice books match the vessel's loss to 1e-12")
    verdict("orifice-wide", dmTot < 1e-12 && deTot < 1e-12, "gas mass and energy kept to 1e-12")
}

// Added Dec 6: the sharp-slit coefficient reproduces the papers' numbers it is built from.
func testOrificeCd() {
    print("== orifice-cd: the sharp-slit coefficient against its sources ==")
    let g = 1.4
    let kos: [(Double, Double)] = [(0.1, 0.8489), (0.3, 0.8220), (0.5, 0.7596)]
    var worstKos = 0.0
    for (r, v) in kos {
        let c = sharpSlitCd(r, gamma: g)
        worstKos = max(worstKos, abs(c - v))
        print("  r \(fmt(r, 3)): \(fmt(c, 5)) (Kosolapov and Sivoborod 1984: \(fmt(v, 4)))")
    }
    var worstTab = 0.0
    for (r, v) in zip(jobsonTable1.r, jobsonTable1.c) where r > pow(2 / (g + 1), g / (g - 1)) {
        worstTab = max(worstTab, abs(sharpSlitCd(r, gamma: g) - v))
    }
    let crit = pow(2 / (g + 1), g / (g - 1))
    print("  Jobson Table 1 points above the critical ratio: largest difference \(fmtE(worstTab))")
    print("  at the critical ratio \(fmt(crit, 4)): \(fmt(sharpSlitCd(crit, gamma: g), 4)) (formula), just above: \(fmt(sharpSlitCd(crit + 1e-9, gamma: g), 4)) (table)")
    print("  r 0: \(fmt(sharpSlitCd(0, gamma: g), 4)), r 1: \(fmt(sharpSlitCd(1, gamma: g), 4))")
    var rises = 0, lo = 1.0, hi = 0.0, prev = Double.infinity
    for i in 0...2000 {
        let c = sharpSlitCd(Double(i) / 2000, gamma: g)
        if c > prev + 1e-12 { rises += 1 }
        prev = c; lo = min(lo, c); hi = max(hi, c)
    }
    print("  sweep r 0 to 1 (2001 points): range \(fmt(lo, 4)) to \(fmt(hi, 4)), rises \(rises)")
    verdict("orifice-cd", worstKos < 1e-4, "matches Kosolapov and Sivoborod at r 0.1, 0.3, 0.5 to 1e-4")
    verdict("orifice-cd", worstTab < 1e-9, "matches Jobson's Table 1 points")
    verdict("orifice-cd", abs(sharpSlitCd(1, gamma: g) - 0.611) < 1e-9, "0.611 with no compressibility (r = 1)")
    verdict("orifice-cd", rises == 0 && lo >= 0.61 && hi <= 0.85, "never rises with r, stays within 0.61 to 0.85")
}

struct SlitRun { let cd: Double; let dm: Double; let de: Double; let broken: Bool; let seam: CrackSeam
    let lost: Double; let target: Double; let cdApplied: Double }

func resolvedSlit(h: Double, verbose: Bool, hold: Bool = false) -> SlitRun {
    let cc = CrackCase()
    let (solid, seam) = cc.build(CrackCase.steel)
    let gap = 2 * asin(3e-3 / (2 * cc.ri))
    cc.openHeld(solid, seam, gap: gap)
    seam.mode = .resolved
    // The grid's own flow unless the hold is asked for (resolved-held).
    seam.holdCells = hold ? 48 : 0
    if hold { seam.flowLog = [] }
    solid.loops = [seam.openLoop]
    let g = cc.box(h: h)
    let cp = DeformCoupler(gas: g, solid: solid)
    cp.seam = seam
    cp.holdSolid = true
    let gm = g.gamma
    fillVessel(g, cp, seam, inside: PrimState(rho: 11.61, u: 0, p: 1e6), outside: PrimState(rho: 1.161, u: 0, p: 1e5))
    let t0 = g.totals()
    let w = seam.width(solid)
    let phi = pow(2 / (gm + 1), (gm + 1) / (2 * (gm - 1)))
    let (ta, tb) = (0.15e-3, 0.35e-3)
    var ideal = 0.0, mA = 0.0
    var prev: (t: Double, mdot: Double)?
    func idealRate() -> Double {
        let s = cp.insideState(seam)
        let c2 = gm * s.p / s.rho, m2 = (s.u * s.u + s.v * s.v) / c2, f = 1 + 0.5 * (gm - 1) * m2
        let rho0 = s.rho * pow(f, 1 / (gm - 1)), c0 = (c2 * f).squareRoot()
        return w * rho0 * c0 * phi
    }
    while g.time < ta && !cp.broken { cp.step(maxDt: ta - g.time) }
    mA = cp.regionMass(seam).inside
    prev = (g.time, idealRate())
    let targetA = seam.holdTarget
    var cdTime = 0.0, tSum = 0.0
    while g.time < tb && !cp.broken {
        let dt = cp.step(maxDt: tb - g.time)
        if hold, let rec = seam.flowLog?.last, rec.ideal != 0 { cdTime += dt * (rec.net / rec.ideal); tSum += dt }
        let r = idealRate()
        ideal += 0.5 * (prev!.mdot + r) * (g.time - prev!.t)
        prev = (g.time, r)
    }
    let mB = cp.regionMass(seam).inside
    let cd = (mA - mB) / ideal
    let t1 = g.totals()
    let dm = abs(t1.mass - t0.mass) / t0.mass
    let de = abs(t1.energy - t0.energy) / t0.energy
    let target = seam.holdTarget - targetA
    if verbose {
        let s = cp.insideState(seam)
        print("  cell \(fmt(h * 1e3, 3)) mm: grid \(g.nx) x \(g.ny), crack \(fmt(w * 1e3, 4)) mm at the bore (\(fmt(w / h, 3)) cells), \(g.steps) gas steps")
        print("    vessel pressure at 0.35 ms \(fmtE(s.p)) Pa; mass left the vessel \(fmtE(mA - mB)) kg/m against ideal \(fmtE(ideal)); discharge coefficient \(fmt(cd, 4))")
        print("    total mass change \(fmtE(dm)); slope fallbacks \(g.slopeFallbacks), floor clamps \(g.floorClamps), cells uncovered \(cp.uncovered)")
    }
    return SlitRun(cd: cd, dm: dm, de: de, broken: cp.broken, seam: seam, lost: mA - mB, target: target,
                   cdApplied: tSum > 0 ? cdTime / tSum : .nan)
}

// resolved-held (tolerances written before the first run): the resolved-slit case (3 mm crack, 0.5 mm
// cells, so 6 cells across) with the hold on. (a) What left the vessel over 0.15 to 0.35 ms equals the
// hold's target summed over those steps to 1e-9 relative; (b) the resolved-slit coefficient (vessel's
// loss against the ideal choked formula at the vessel's mean state) within 3% of the time-weighted mean
// papers' coefficient the hold applied; (c) gas mass and energy kept to 1e-12; (d) no bad cells and no
// limit hits.
func testResolvedHeld() {
    print("== resolved-held: crack open on the grid, flow held to the papers' coefficient ==")
    let r = resolvedSlit(h: 0.5e-3, verbose: true, hold: true)
    let s = r.seam
    let rel = abs(r.lost - r.target) / abs(r.target)
    print("    hold steps \(s.holdSteps), limit hits \(s.holdLimitHits), bad cells \(s.holdBad); grid alone moved \(fmtE(s.holdGrid)) kg/m in all, target \(fmtE(s.holdTarget)), net \(fmtE(s.holdNet))")
    print("    0.15 to 0.35 ms: vessel lost \(fmtE(r.lost)) kg/m, target \(fmtE(r.target)) (difference \(fmtE(rel))); coefficient \(fmt(r.cd, 4)) against papers' mean applied \(fmt(r.cdApplied, 4)) (\(fmt(100 * (r.cd / r.cdApplied - 1), 3))%)")
    print("    gas mass change \(fmtE(r.dm)), energy change \(fmtE(r.de))")
    verdict("resolved-held", !r.broken, "ran without blowing up")
    verdict("resolved-held", rel < 1e-9, "vessel loss equals the held target to 1e-9")
    verdict("resolved-held", abs(r.cd / r.cdApplied - 1) < 0.03, "coefficient within 3% of the papers' value applied")
    verdict("resolved-held", r.dm < 1e-12 && r.de < 1e-12, "gas mass and energy kept to 1e-12")
    verdict("resolved-held", s.holdBad == 0 && s.holdLimitHits == 0, "no bad cells and no limit hits")
}

func testResolvedSlit() {
    print("== resolved-slit: gas through a crack wide enough for the grid ==")
    let a = resolvedSlit(h: 0.5e-3, verbose: true)
    let b = resolvedSlit(h: 0.25e-3, verbose: true)
    _ = a.seam
    print("  finer grid changes the discharge coefficient by \(fmt(100 * (b.cd / a.cd - 1), 3))% (reported, not gated)")
    verdict("resolved-slit", !a.broken, "ran without blowing up")
    verdict("resolved-slit", a.cd >= 0.75 && a.cd <= 0.95, "discharge coefficient within 0.75 to 0.95")
    verdict("resolved-slit", a.dm < 1e-12, "gas mass kept to 1e-12")
}

func testTearVent() {
    print("== tear-vent: a pressurised ring tears along its seam and vents (demonstration) ==")
    let cc = CrackCase()
    let mat = SolidMaterial(rho: 7850, E: 200e9, nu: 0.3, flow: { _ in (100e6, 0) })
    let (solid, seam) = cc.build(mat)
    seam.releaseStrain = 0.05
    // Diagnostic (added while choosing the cutoff): TEAR_VENT_CUTOFF sets the cutoff in cells for a comparison run.
    if let c = Double(ProcessInfo.processInfo.environment["TEAR_VENT_CUTOFF"] ?? "") { seam.openCells = c }
    // TEAR_VENT_HOLD=0 turns the hold off (the code before the fix), for the before-and-after comparison.
    if ProcessInfo.processInfo.environment["TEAR_VENT_HOLD"] == "0" { seam.holdCells = 0 }
    seam.flowLog = []
    print("  orifice-to-grid cutoff \(fmt(seam.openCells, 3)) cells; flow held to the papers' coefficient below \(fmt(seam.holdCells, 3)) cells (blend from \(fmt(seam.blendFromCells, 3)))")
    let g = cc.box(h: 0.5e-3)
    let cp = DeformCoupler(gas: g, solid: solid)
    cp.seam = seam
    fillVessel(g, cp, seam, inside: PrimState(rho: 232, u: 0, p: 40e6), outside: PrimState(rho: 1.161, u: 0, p: 1e5))
    let t0 = g.totals()
    let m0 = cp.regionMass(seam).inside
    let limit = 2 / 3.0.squareRoot() * 100e6 * log(cc.ro / cc.ri)
    print("  grid \(g.nx) x \(g.ny), \(solid.tri.count) triangles; collapse pressure of this ring \(fmtE(limit)) Pa")
    let tEnd = 0.3e-3
    var next = 0.025e-3
    var orificeAtSwitch = 0.0
    while g.time < tEnd && !cp.broken {
        let wasOrifice = seam.mode == .orifice
        cp.step(maxDt: tEnd - g.time)
        if wasOrifice && seam.mode == .resolved { orificeAtSwitch = seam.orificeMass }
        if g.time >= next {
            let s = cp.insideState(seam)
            print("  t \(fmtE(g.time)) s: mode \(seam.mode), crack \(fmt(seam.lastWidth * 1e3, 4)) mm, vessel \(fmtE(s.p)) Pa, gas inside \(fmt(cp.regionMass(seam).inside / m0, 4)), seam strain \(fmt(seam.meanSeamStrain(solid), 3))")
            next += 0.025e-3
        }
    }
    let t1 = g.totals()
    let dm = abs(t1.mass - t0.mass) / t0.mass
    let books = (t1.energy - t0.energy + cp.workOnSolid) / t0.energy
    print("  released at \(seam.releaseTime.map { fmtE($0) } ?? "never") s, resolved at \(seam.resolveTime.map { fmtE($0) } ?? "never") s; orifice carried \(fmtE(orificeAtSwitch)) kg/m (\(fmt(100 * orificeAtSwitch / m0, 3))% of the gas) before the switch")
    print("  orifice steps: choked \(seam.chokedSteps), subsonic \(seam.subsonicSteps), limit hits \(seam.limitHits), bad cells \(seam.badCells)")
    print("  hold steps \(seam.holdSteps), limit hits \(seam.holdLimitHits), bad cells \(seam.holdBad); on the grid the grid alone moved \(fmtE(seam.holdGrid)) kg/m, net after the hold \(fmtE(seam.holdNet))")
    reportJump(seam.flowLog ?? [])
    print("  \(g.steps) gas steps, \(cp.solidSubsteps) solid steps; cells swallowed \(cp.vanished), uncovered \(cp.uncovered); largest node move \(fmt(cp.maxMove, 3)) cell")
    print("  gas mass change \(fmtE(dm)); books \(fmtE(books)) of the gas energy; work on solid \(fmtE(cp.workOnSolid)) J/m (solid side \(fmtE(solid.externalWork)))")
    print("  guards: slope fallbacks \(g.slopeFallbacks), floor clamps \(g.floorClamps), node-mark mismatches \(cp.geomMismatch)")
    verdict("tear-vent", !cp.broken, "ran without blowing up")
    verdict("tear-vent", seam.releaseTime != nil && seam.resolveTime != nil, "crack opened and switched to flow on the grid")
    verdict("tear-vent", dm < 1e-12, "gas mass kept to 1e-12")
    verdict("tear-vent", abs(books) < 1e-12, "gas-solid books close to 1e-12")
    verdict("tear-vent", g.floorClamps == 0, "no floor clamps")
}

// Diagnostic (not part of `all`, added after the first run): the resolved-slit case at one cell size,
// RESOLVED_SLIT_H in metres (default 0.125 mm), to see where the wide crack's coefficient settles.
func testResolvedSlitOne() {
    let h = Double(ProcessInfo.processInfo.environment["RESOLVED_SLIT_H"] ?? "") ?? 0.125e-3
    print("== resolved-slit-one: the wide crack at cell \(fmt(h * 1e3, 4)) mm (diagnostic, reported only) ==")
    let r = resolvedSlit(h: h, verbose: true)
    print("  discharge coefficient \(fmt(r.cd, 4)); gas mass change \(fmtE(r.dm)); blew up \(r.broken)")
}

/// Flow through the crack per step as an effective coefficient (what left / coefficient-1 formula), around
/// the switch to the grid and around 48 cells across. Mean of 5 steps each side.
func reportJump(_ log: [FlowRecord]) {
    func eff(_ r: FlowRecord) -> Double { r.ideal != 0 ? r.net / r.ideal : .nan }
    func gridEff(_ r: FlowRecord) -> Double { r.ideal != 0 && r.resolved ? r.grid / r.ideal : .nan }
    func mean(_ xs: [Double]) -> Double { xs.isEmpty ? .nan : xs.reduce(0, +) / Double(xs.count) }
    func show(_ name: String, at i: Int) {
        let lo = max(0, i - 5), hi = min(log.count, i + 5)
        let before = (lo..<i).map { eff(log[$0]) }, after = (i..<hi).map { eff(log[$0]) }
        let line = (lo..<hi).map { j in "\(fmt(log[j].cells, 3))c \(log[j].resolved ? "grid" : "orif") \(fmt(eff(log[j]), 4))" + (log[j].resolved ? " (grid alone \(fmt(gridEff(log[j]), 4)))" : "") }
        print("  \(name): 5 steps before \(fmt(mean(before), 4)), 5 after \(fmt(mean(after), 4)), jump \(fmt(100 * (mean(after) / mean(before) - 1), 3))%")
        for l in line { print("    \(l)") }
    }
    // Whole-band averages (mass-weighted: sum of what left / sum of the coefficient-1 formula).
    let edges: [Double] = [0, 6, 12, 24, 36, 48, 72, 1e9]
    for i in 0..<(edges.count - 1) {
        let band = log.filter { $0.cells >= edges[i] && $0.cells < edges[i + 1] }
        if band.isEmpty { continue }
        let id = band.reduce(0.0) { $0 + $1.ideal }, net = band.reduce(0.0) { $0 + $1.net }
        let gr = band.filter { $0.resolved }
        let gid = gr.reduce(0.0) { $0 + $1.ideal }, gg = gr.reduce(0.0) { $0 + $1.grid }
        let hi = edges[i + 1] > 1e8 ? "up" : fmt(edges[i + 1], 3)
        print("  \(fmt(edges[i], 3)) to \(hi) cells: \(band.count) steps, effective coefficient \(fmt(net / id, 4))" + (gr.isEmpty ? "" : ", grid alone \(fmt(gg / gid, 4))"))
    }
    guard let sw = log.firstIndex(where: { $0.resolved }) else { print("  no switch to the grid"); return }
    show("switch to the grid", at: sw)
    if let i48 = log.firstIndex(where: { $0.resolved && $0.cells >= 48 }) { show("48 cells across", at: i48) }
    else { print("  crack never reached 48 cells") }
}
