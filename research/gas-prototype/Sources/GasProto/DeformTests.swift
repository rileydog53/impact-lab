import Foundation

// Stage 4 gate tests (COUPLING.md): a deforming triangle solid in the 2D cut-cell gas grid.
// Tolerances written before the first run (also in the task's working notes):
//   def-still:   still gas at one pressure inside and around a ring held in place stays still: every
//                cell's speed below 1e-9 of the sound speed after 200 steps; gas mass to 1e-12.
//   def-ring:    the tri-ring steel ring, now pushed by gas: 10 MPa inside (density 1 kg/m^3, a light hot
//                gas, so its pressure stays nearly even), 0.1 MPa outside. Mean outward move within 2% of
//                thin-ring theory and 1% of Lame; period within 1% of thin-ring theory; gas mass to 1e-12;
//                the books between gas and solid (gas energy change + work the gas did on the solid) to
//                1e-12 of the gas energy.
//   burst-solid: validation case VC-08 (PR 94), SCH-40 pipe (outside 60.33 mm, wall 3.73 mm, Grade B steel,
//                yield 450 MPa, UTS 470 MPa, hardening exponent 0.062, all from Zhu 2025 as recorded in
//                research/vessel-data), filled with liquid pumped in slowly. The case gives no numeric
//                band, so I set one: highest pressure within 5% of the measured 66.5 MPa (63.2 to 69.8).
//                Added after the first run (which missed the band at +7.3%, with visible ringing): the
//                pressure averaged over 0.2 ms must be within 2% of this model's own exact answer (plane
//                strain, same steel curve), to separate solver error from material-model error.
//   burst-gas:   the same pipe pressurised by heating gas inside it. Same 5% band; gas mass to 1e-12 and
//                the books (gas energy change + work on the solid - heat added) to 1e-12 of the gas energy.
// The pipe in the test was hydrostatic (water). Gas here is only a way to load the pipe from the gas grid;
// its density and temperatures are not meant to be real.

func ringGrid(cx: Double, cy: Double, halfWidth: Double, h: Double) -> EB2D {
    let n = Int((2 * halfWidth / h).rounded(.up))
    let g = EB2D(nx: n, ny: n, dx: h, dy: h, solids: [])
    g.setAllWalls()
    _ = cx; _ = cy
    return g
}

/// Fill the gas inside radius rSplit of (cx, cy) with one state and outside with another.
func fillRing(_ g: EB2D, cx: Double, cy: Double, rSplit: Double, inside: PrimState, outside: PrimState) {
    for k in 0..<(g.nx * g.ny) {
        let c = cellCentre(g, k)
        let s = hypot(c.x - cx, c.y - cy) < rSplit ? inside : outside
        g.setPrimitive(k % g.nx, k / g.nx, rho: s.rho, u: 0, v: 0, p: s.p)
    }
    g.equalizeGroups()
}

func maxSpeedOverSound(_ g: EB2D) -> Double {
    var w = 0.0
    for k in 0..<(g.nx * g.ny) where g.kappa[k] > 0 {
        let r = g.rho[k], u = g.mx[k] / r, v = g.my[k] / r
        let c = (g.gamma * g.pressure(k) / r).squareRoot()
        w = max(w, hypot(u, v) / c)
    }
    return w
}

func testDefStill() {
    print("== def-still: still gas around a ring held in place ==")
    let rc = RingCase()
    let solid = rc.mesh()
    let g = ringGrid(cx: rc.cx, cy: rc.cy, halfWidth: 0.02425, h: 0.25e-3)
    let cp = DeformCoupler(gas: g, solid: solid)
    fillRing(g, cx: rc.cx, cy: rc.cy, rSplit: rc.rm, inside: PrimState(rho: 1.2, u: 0, p: 1e5), outside: PrimState(rho: 1.2, u: 0, p: 1e5))
    let m0 = g.totals().mass
    print("  grid \(g.nx) x \(g.ny), wall pieces \(cp.pieces.count), node-mark mismatches \(cp.geomMismatch), closure error \(fmtE(cp.closureError())) of a cell side")
    cp.holdSolid = true
    for _ in 0..<200 { cp.step() }
    let w = maxSpeedOverSound(g)
    let dm = abs(g.totals().mass - m0) / m0
    print("  after 200 steps: largest speed / sound speed \(fmtE(w)), gas mass change \(fmtE(dm))")
    verdict("def-still", !cp.broken && w < 1e-9, "still gas stays still (speed below 1e-9 of sound)")
    verdict("def-still", dm < 1e-12, "gas mass kept to 1e-12")
}

func testDefRing() {
    print("== def-ring: steel ring pushed by gas, 10 MPa inside ==")
    let rc = RingCase()
    let solid = rc.mesh()
    let g = ringGrid(cx: rc.cx, cy: rc.cy, halfWidth: 0.02425, h: 0.25e-3)
    let cp = DeformCoupler(gas: g, solid: solid)
    fillRing(g, cx: rc.cx, cy: rc.cy, rSplit: rc.rm, inside: PrimState(rho: 1, u: 0, p: rc.pin), outside: PrimState(rho: 0.1, u: 0, p: rc.pout))
    let t0 = g.totals()
    print("  grid \(g.nx) x \(g.ny) (cell 0.25 mm), \(solid.tri.count) triangles, wall pieces \(cp.pieces.count), closure error \(fmtE(cp.closureError()))")
    var ts: [Double] = [0], us: [Double] = [0]
    let tEnd = 4 * rc.period
    var steps = 0
    while g.time < tEnd && !cp.broken {
        cp.step(maxDt: tEnd - g.time)
        steps += 1
        ts.append(g.time); us.append(meanRadialMove(solid, cx: rc.cx, cy: rc.cy))
    }
    let (per, mean, cyc) = periodAndMean(ts, us)
    let t1 = g.totals()
    let dm = abs(t1.mass - t0.mass) / t0.mass
    let books = (t1.energy - t0.energy + cp.workOnSolid) / t0.energy
    print("  \(steps) gas steps, \(cp.solidSubsteps) solid steps, \(cyc) whole periods; largest node move \(fmt(cp.maxMove, 3)) cell per step")
    print("  mean outward move \(fmtE(mean)) m; thin ring \(fmtE(rc.thin)) (\(fmt(100 * (mean / rc.thin - 1), 3))%), Lame \(fmtE(rc.lame)) (\(fmt(100 * (mean / rc.lame - 1), 3))%)")
    print("  period \(fmtE(per)) s; thin ring \(fmtE(rc.period)) (\(fmt(100 * (per / rc.period - 1), 3))%)")
    print("  gas mass change \(fmtE(dm)); books (gas energy change + work on solid) \(fmtE(books)) of the gas energy")
    print("  work on solid: gas side \(fmtE(cp.workOnSolid)) J/m, solid side \(fmtE(solid.externalWork)) J/m")
    print("  guards: slope fallbacks \(g.slopeFallbacks), floor clamps \(g.floorClamps), node-mark mismatches \(cp.geomMismatch)")
    verdict("def-ring", !cp.broken, "ran without blowing up")
    verdict("def-ring", abs(mean / rc.thin - 1) < 0.02, "mean move within 2% of thin-ring theory")
    verdict("def-ring", abs(mean / rc.lame - 1) < 0.01, "mean move within 1% of Lame")
    verdict("def-ring", abs(per / rc.period - 1) < 0.01, "period within 1% of thin-ring theory")
    verdict("def-ring", dm < 1e-12, "gas mass kept to 1e-12")
    verdict("def-ring", abs(books) < 1e-12, "gas-solid books close to 1e-12")
}

// MARK: - pipe burst (VC-08, SCH-40)

struct PipeCase {
    let od = 60.33e-3, wall = 3.73e-3
    let measured = 66.5e6
    var ro: Double { 0.5 * od }
    var ri: Double { ro - wall }
    let mat = SolidMaterial(rho: 7850, E: 200e9, nu: 0.3, flow: powerLawFlow(yield: 450e6, uts: 470e6, n: 0.062))
    func mesh(cx: Double, cy: Double) -> TriSolid {
        TriSolid.ring(cx: cx, cy: cy, ri: ri, ro: ro, nr: 6, nt: 288, mat: mat)
    }
    /// Exact burst pressure of this model (plane strain, no elasticity, same hardening curve, large
    /// strains): the highest pressure over bore expansions, with the wall's volume kept.
    var modelExact: (p: Double, strain: Double) {
        guard let flow = mat.flow else { return (.nan, .nan) }
        var best = (0.0, 0.0)
        for s in 1..<4000 {
            let a = ri * (1 + Double(s) * 1e-4), c = a * a - ri * ri, b = (ro * ro + c).squareRoot()
            var p = 0.0
            let n = 300
            for i in 0..<n {
                let r = a + (Double(i) + 0.5) * (b - a) / Double(n), r0 = (r * r - c).squareRoot()
                let eq = 2 / 3.0.squareRoot() * log(r / r0)
                p += 2 / 3.0.squareRoot() * flow(eq).0 / r * (b - a) / Double(n)
            }
            if p > best.0 { best = (p, a / ri - 1) }
        }
        return best
    }
    func report(_ test: String, pMax: Double, strain: Double, smoothed: Double) {
        let ex = modelExact
        print(String(format: "  highest pressure %.2f MPa at bore strain %.2f%%; measured %.1f MPa (%+.2f%%)", pMax / 1e6, 100 * strain, measured / 1e6, 100 * (pMax / measured - 1)))
        print(String(format: "  averaged over 0.2 ms (takes out ringing from the loading): highest %.2f MPa (%+.2f%% from measured)", smoothed / 1e6, 100 * (smoothed / measured - 1)))
        print(String(format: "  this model's exact answer (plane strain, same steel curve, no elasticity): %.2f MPa at bore strain %.2f%%; run %+.2f%%, averaged %+.2f%%", ex.p / 1e6, 100 * ex.strain, 100 * (pMax / ex.p - 1), 100 * (smoothed / ex.p - 1)))
        verdict(test, abs(pMax / measured - 1) < 0.05, "burst pressure within 5% of the measured 66.5 MPa")
        verdict(test, abs(smoothed / ex.p - 1) < 0.02, "averaged burst pressure within 2% of this model's exact answer (check added after the first run)")
    }
}

func testBurstSolid() {
    print("== burst-solid: VC-08 SCH-40 pipe, liquid pumped in (solid only) ==")
    let pc = PipeCase()
    let s = pc.mesh(cx: 0, cy: 0)
    let r = pumpTest(s, cx: 0, cy: 0, growth: 0.25, ramp: 3e-3, stopStrain: 0.25, label: "pipe")
    print("  mesh: \(s.tri.count) triangles, \(s.steps) steps")
    verdict("burst-solid", !s.broken, "ran without blowing up")
    pc.report("burst-solid", pMax: r.pMax, strain: r.strainAtMax, smoothed: windowedPeak(r.ts, r.ps, window: 2e-4))
}

func testBurstGas() {
    print("== burst-gas: VC-08 SCH-40 pipe, gas inside heated slowly ==")
    let pc = PipeCase()
    let h = 0.6e-3, half = 0.040
    let cx = half + 1.37e-5, cy = half + 0.71e-5
    let solid = pc.mesh(cx: cx, cy: cy)
    let g = ringGrid(cx: cx, cy: cy, halfWidth: half, h: h)
    let cp = DeformCoupler(gas: g, solid: solid)
    fillRing(g, cx: cx, cy: cy, rSplit: 0.5 * (pc.ri + pc.ro), inside: PrimState(rho: 200, u: 0, p: 5e6), outside: PrimState(rho: 1.2, u: 0, p: 1e5))
    let t0 = g.totals()
    let r0 = solid.loopRadius(1, cx: cx, cy: cy)
    print("  grid \(g.nx) x \(g.ny) (cell 0.6 mm), \(solid.tri.count) triangles, wall pieces \(cp.pieces.count)")
    let rate = 5e10            // target pressure rise, Pa/s (5 to 80 MPa over 1.5 ms)
    var pMax = 0.0, strainAtMax = 0.0, nextPrint = 0.0
    var ts: [Double] = [], ps: [Double] = []
    while g.time < 3e-3 && !cp.broken {
        let dt = cp.step()
        let rIn = solid.loopRadius(1, cx: cx, cy: cy)
        let q = solid.loopArea(1) * rate / (g.gamma - 1) * dt
        cp.addHeat(q, cx: cx, cy: cy, r: rIn - 2 * h)
        let p = cp.meanWallPressure(loop: 1)
        let strain = rIn / r0 - 1
        if p > pMax { pMax = p; strainAtMax = strain }
        ts.append(g.time); ps.append(p)
        if g.time >= nextPrint {
            print(String(format: "  gas t %.3f ms  wall pressure %.2f MPa  bore strain %.3f%%", g.time * 1e3, p / 1e6, 100 * strain))
            nextPrint += 1.5e-4
        }
        if (pMax > 0 && p < 0.85 * pMax && strain > strainAtMax) || strain > 0.25 { break }
    }
    let t1 = g.totals()
    let dm = abs(t1.mass - t0.mass) / t0.mass
    let books = (t1.energy - t0.energy + cp.workOnSolid - cp.heatAdded) / t1.energy
    print("  \(g.steps) gas steps, \(cp.solidSubsteps) solid steps; cells swallowed \(cp.vanished), uncovered \(cp.uncovered); largest node move \(fmt(cp.maxMove, 3)) cell per step")
    print("  gas mass change \(fmtE(dm)); books (gas energy change + work on solid - heat) \(fmtE(books)) of the gas energy")
    print("  guards: slope fallbacks \(g.slopeFallbacks), floor clamps \(g.floorClamps), node-mark mismatches \(cp.geomMismatch)")
    verdict("burst-gas", !cp.broken, "ran without blowing up")
    verdict("burst-gas", dm < 1e-12, "gas mass kept to 1e-12")
    verdict("burst-gas", abs(books) < 1e-12, "gas-solid books close to 1e-12")
    pc.report("burst-gas", pMax: pMax, strain: strainAtMax, smoothed: windowedPeak(ts, ps, window: 2e-4))
}
