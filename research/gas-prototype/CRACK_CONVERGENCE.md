# Why the wide-crack number keeps dropping with finer cells (2026-12-06)

Side investigation run beside stage 5 (draft PR 131). Research notes only: no solver code here changes,
and nothing in the app uses this. The code that made these numbers is in the appendix. It needs PR 131's
code (the stagnation inlet and the crack ring) to build.

## The answer in plain words

- **Cause (inferred from the runs below):** on coarse grids the jet leaving the crack's sharp entrance
  clings to the crack's spreading walls. The grid smears the flow a little, which acts like a small amount
  of stickiness. That pulls the pressure along the walls below the outside pressure, and the low pressure
  pulls more gas through. Finer cells smear less, the jet clings less, and the number falls. At 48 cells
  across the jet has let go of the walls.
- **It is not mainly the grid rounding off the sharp corner:** a straight channel with the same sharp
  corner and the same depth settles by about 12 cells across.
- **Where it heads:** toward the thin-slit value. At 96 cells across the steady crack reads 0.843 and the
  straight channel 0.831. The gap between them roughly halves each time the cells halve (0.068, 0.044,
  0.034, 0.020, 0.012). My best estimate for the steady crack at back pressure 0.3 is **0.83 ± 0.01**
  (inferred), next to Kosolapov and Sivoborod's thin-slit 0.822.
- **The ring blowdown reads higher than the steady case at the same cell size,** by about 7% at 6 cells
  across. Part of that is gas sloshing in the small vessel, and part is how the test defines the vessel
  state. The rest is unexplained.
- **What to do:**
  1. A crack needs about 48 cells across before the grid's flow rate is within about 3% (96 cells for about 1.5%). In the
     app it will almost never have that, so trust the grid for where the gas goes and not for the flow
     rate.
  2. Give the orifice model the papers' thin-slit coefficient (Kosolapov formula 1.3: about 0.85 choked,
     0.76 at half the reservoir pressure) instead of the ideal 1. This is about an hour of work.
  3. Do not build local grid refinement near the crack yet (my rough estimate is 40 to 80 hours). Finer
     cells would only reach the slit value the papers already give, and the clinging comes from missing
     stickiness, not just from too few cells. Whether a real crack's jet clings depends on real viscosity,
     which is outside this model.

## What was run (computed on Linux, Swift 6.1.3, 4-core VM)

### Steady flow through three opening shapes

The setup is the same as `thin-slit` on PR 131: half the opening with a mirror wall at the bottom, a
stagnation inlet at 1 MPa and 300 K, and back pressure 0.3 of the reservoir. Mass flow is measured on
full-fluid columns upstream of the wall, so no cut cells are involved. Each run lasts 120 half-width
sound-crossing times and is averaged over the last quarter, and every run was steady to under 0.6%. The
coefficient is mass flow over the ideal choked flow through the opening's narrowest width.

- **crack:** as deep as it is wide, faces spreading 10.8 degrees each, which is resolved-slit's crack
  shape. The inner wall is flat and the reservoir is large, unlike the ring.
- **channel:** the same depth and the same sharp entrance, with parallel walls.
- **thin:** a plate 4 cells thick, as in `thin-slit`. At 6 and 12 cells across the plate is thick
  compared with the opening, so these numbers are not a clean thin slit.

Coefficient against cells across the opening:

- **6 cells:** crack 0.8979, channel 0.8302, thin 0.8313
- **12 cells:** crack 0.8848, channel 0.8407, thin 0.8487
- **24 cells:** crack 0.8747, channel 0.8405, thin 0.8501
- **48 cells:** crack 0.8540, channel 0.8340, thin 0.8383 (from PR 131's thin-slit coarse run, run there for 160 crossing times)
- **96 cells:** crack 0.8427, channel 0.8306, thin 0.8290 (from PR 131's thin-slit fine run)
- **Reference:** 0.8220 (Kosolapov and Sivoborod 1984, formula 1.3, thin slit)

### Gas next to the spreading walls

Each entry is the pressure over the reservoir pressure and the Mach number, in the fluid cell just inside
the wall at a quarter, half and three quarters of the depth. Outside pressure is 0.3.

- **crack, 6 cells:** 0.35 / 0.24 / 0.22; Mach 0.91 / 1.17 / 1.25. The jet clings: fast gas runs along
  the wall below the outside pressure.
- **crack, 12 cells:** 0.21 / 0.26 / 0.22; Mach 1.06 / 0.96 / 1.13.
- **crack, 24 cells:** 0.23 / 0.25 / 0.28; Mach 0.55 / 0.63 / 0.59.
- **crack, 48 cells:** 0.27 / 0.28 / 0.28; Mach 0.05 / 0.08 / 0.15. The gas by the wall is nearly still
  and the jet has let go.
- **channel, 24 cells:** 0.38 / 0.38 / 0.35; Mach 0.18 / 0.34 / 0.55. Above the outside pressure.
- **channel, 48 cells:** 0.33 / 0.35 / 0.35; Mach 0.12 / 0.04 / 0.40.

- **crack, 96 cells:** 0.34 / 0.35 / 0.34; Mach 0.09 / 0.06 / 0.06. Now above the outside pressure, the
  same as the channel. The jet has let go of the walls completely.
- **channel, 96 cells:** 0.23 / 0.34 / 0.36; Mach 0.67 / 0.09 / 0.44 (a recirculating eddy near the
  entrance).

### The ring blowdown, 0.05 ms at a time (0.5 mm cells, 6 cells across)

This is resolved-slit's own case. The coefficient is taken over each 0.05 ms window, against the vessel's
mean state (as resolved-slit does) and against the stagnation state of the gas within 3 mm of the
vessel's centre.

- **0 to 0.05 ms:** 0.818 against the mean state, 0.806 against the centre (start-up)
- **0.05 to 0.10 ms:** 1.004, 0.989
- **0.10 to 0.15 ms:** 0.937, 0.926
- **0.15 to 0.20 ms:** 0.977, 0.967
- **0.20 to 0.25 ms:** 0.966, 0.956
- **0.25 to 0.30 ms:** 0.954, 0.941
- **0.30 to 0.35 ms:** 0.981, 0.968

The window value swings by about 3% as gas sloshes in the small vessel. Using the centre's stagnation
state lowers it by about 1.2%. Even so, it sits about 7% above the steady crack at the same cell size.
Untested candidates for the rest of the gap: the small closed vessel (an opening about a fifth of the bore
diameter; Kosolapov and Sivoborod report about +2% for a finite vessel), the curved bore, and the changing
pressure ratio.

### Extrapolating the ring numbers (inferred)

The ring values 0.970, 0.941 and 0.922 shrink by a factor of about 0.66 per halving, an observed order of
about 0.6, and extrapolate to about 0.885. The steady crack did not keep a steady ratio: it fell faster
between 24 and 48 cells, once the jet let go, then settled toward the channel value. So an extrapolation from three coarse levels is not
reliable here, and I would quote the ring's fine-grid value as about 0.88 ± 0.03 at best.

## Tested and inferred

- **Tested (run here):** the steady coefficients and wall pressures above, the ring window values, and
  that the straight channel settles by 12 cells.
- **Inferred:** that clinging is the cause (it fits the wall pressures and the channel comparison, but I
  did not add viscosity to prove it); the 0.83 ± 0.01 limit; the ring extrapolation; the causes of the
  blowdown offset; and the refinement effort.
- **Not checked:** other pressure ratios, the corner's position inside a cell, and macOS.

## Appendix: the code that made these numbers

Add this file to `Sources/GasProto/` on PR 131's branch, and register `"crack-conv": testCrackConv,
"blowdown-diag": testBlowdownDiag` in `main.swift`. Then:

    CC_CASES="crack,3,0.3;crack,6,0.3;crack,12,0.3;channel,12,0.3" swift run -c release GasProto crack-conv
    swift run -c release GasProto blowdown-diag

`b` in `CC_CASES` is half the opening in cells.

```swift
import Foundation
import Dispatch

// Side investigation (not part of PR 131): why the wide-crack coefficient keeps falling with finer cells.
// Steady flow from a stagnation reservoir through an opening in a wall, same setup as thin-slit
// (half the opening, mirror wall at the bottom, stagnation inlet left, back pressure right), but with a
// configurable wall: depth (in half-widths) and face spread angle. "crack" = as deep as it is wide
// (depth 2 half-widths), faces spreading 10.8 deg each, like resolved-slit's crack.
// Mass flow is measured on full-fluid columns upstream of the wall (no cut cells there).
// CC_OFF shifts the entrance corner by a fraction of a cell in x and y (corner position test).

func openingRun(b: Int, depth: Double, angleDeg: Double, ratio: Double, off: Double = 0,
                length: Double = 120, h: Double = 0.1e-3, plateCells: Int? = nil) -> (cd: Double, cdUp: Double, steady: Double, steps: Int, bad: Bool, face: String) {
    let bb = Double(b) + off
    let dCells = plateCells.map(Double.init) ?? depth * bb
    let up = 4 * b, down = 6 * b
    let nx = up + Int(dCells.rounded(.up)) + 2 + down, ny = 10 * b
    let xp = (Double(up) + off) * h, xq = xp + dCells * h, yb = bb * h, yt = Double(ny) * h
    let spread = tan(angleDeg * .pi / 180) * (xq - xp)
    let wall = ConvexPolygon(v: [Pt(x: xp, y: yb), Pt(x: xq, y: yb + spread), Pt(x: xq, y: yt + h), Pt(x: xp, y: yt + h)])
    let g = EB2D(nx: nx, ny: ny, dx: h, dy: h, solids: [wall])
    g.unsplit = true
    let p0 = 1e6, rho0 = p0 / (287.0 * 300), gm = g.gamma
    let pb = ratio * p0, rhob = rho0 * pow(ratio, 1 / gm)
    let xm = 0.5 * (xp + xq)
    g.bcLeft = .stagnation; g.stagnationState = (rho0, p0)
    g.bcRight = .exact; g.bcBottom = .wall; g.bcTop = .wall
    g.exact = { x, _, _ in x < xm ? (rho0, 0, 0, p0) : (rhob, 0, 0, pb) }
    for k in 0..<(nx * ny) {
        let c = cellCentre(g, k)
        if c.x < xm { g.setPrimitive(k % nx, k / nx, rho: rho0, u: 0, v: 0, p: p0) }
        else { g.setPrimitive(k % nx, k / nx, rho: rhob, u: 0, v: 0, p: pb) }
    }
    g.equalizeGroups()
    let c0 = (gm * p0 / rho0).squareRoot()
    let phi = pow(2 / (gm + 1), (gm + 1) / (2 * (gm - 1)))
    let ideal = yb * rho0 * c0 * phi
    let tEnd = length * yb / c0
    let cols = Array(max(1, up - b)..<(up - 1))
    func flux() -> Double {
        var s = 0.0
        for i in cols { for j in 0..<ny { s += g.mx[i + nx * j] * h } }
        return s / Double(cols.count)
    }
    let iu = up / 2, rgas = 287.0, cp = gm * rgas / (gm - 1)
    func upstream() -> (w: Double, p0: Double, t0: Double) {
        var w = 0.0, sp = 0.0, st = 0.0
        for j in 0..<ny {
            let k = iu + nx * j, r = g.rho[k], u = g.mx[k] / r, v = g.my[k] / r
            let p = (gm - 1) * (g.en[k] - 0.5 * r * (u * u + v * v)), t = p / (r * rgas)
            let t0 = t + 0.5 * (u * u + v * v) / cp, p0j = p * pow(t0 / t, gm / (gm - 1))
            w += g.mx[k]; sp += g.mx[k] * p0j; st += g.mx[k] * t0
        }
        return (w, sp / w, st / w)
    }
    var up0 = 0.0, ut0 = 0.0, uw = 0.0, sum = 0.0, wsum = 0.0, firstHalf = 0.0, fw = 0.0
    let tq = 0.75 * tEnd, tmid = 0.875 * tEnd
    while g.time < tEnd {
        let dt = min(g.maxStableDt(), tEnd - g.time)
        g.step(dt)
        if g.hasNaN() { return (.nan, .nan, .nan, g.steps, true, "") }
        if g.time > tq {
            let f = flux()
            sum += f * dt; wsum += dt
            if g.time < tmid { firstHalf += f * dt; fw += dt }
            let q = upstream()
            if q.w > 0 { up0 += q.p0 * dt; ut0 += q.t0 * dt; uw += dt }
        }
    }
    let mean = sum / wsum
    let early = firstHalf / fw, late = (sum - firstHalf) / (wsum - fw)
    let idealUp = yb * (up0 / uw) * (gm / (rgas * (ut0 / uw))).squareRoot() * phi
    // Face diagnostics: the fluid cell just inside the wall face at 1/4, 1/2, 3/4 of the depth: p/p0 and Mach.
    var face = ""
    if xq > xp {
        for f in [0.25, 0.5, 0.75] {
            let i = Int((xp + f * (xq - xp)) / h)
            var jt = -1
            for j in 0..<ny where g.kappa[i + nx * j] > 0.5 { jt = j }
            if jt >= 0 {
                let k = i + nx * jt, r = g.rho[k], u = g.mx[k] / r, v = g.my[k] / r
                let p = (gm - 1) * (g.en[k] - 0.5 * r * (u * u + v * v))
                face += " [\(fmt(f, 2)): p/p0 \(fmt(p / p0, 3)) M \(fmt((u * u + v * v).squareRoot() / (gm * p / r).squareRoot(), 3)) u \(fmt(u, 3))]"
            }
        }
    }
    return (mean / ideal, mean / idealUp, abs(late / early - 1), g.steps, g.floorClamps > 0, face)
}

// CC_CASES: semicolon-separated list of "shape,b,ratio[,off]" with shape crack | channel | thin.
func testCrackConv() {
    let env = ProcessInfo.processInfo.environment
    let spec = env["CC_CASES"] ?? "crack,3,0.3;crack,6,0.3;crack,12,0.3"
    let length = Double(env["CC_LENGTH"] ?? "") ?? 120
    let cases = spec.split(separator: ";").map { $0.split(separator: ",").map(String.init) }
    var out = [String](repeating: "", count: cases.count)
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: cases.count) { n in
        let c = cases[n], shape = c[0], b = Int(c[1])!, ratio = Double(c[2])!
        let off = c.count > 3 ? Double(c[3])! : 0
        let t0 = Date()
        let r: (cd: Double, cdUp: Double, steady: Double, steps: Int, bad: Bool, face: String)
        switch shape {
        case "crack": r = openingRun(b: b, depth: 2, angleDeg: 10.8, ratio: ratio, off: off, length: length)
        case "channel": r = openingRun(b: b, depth: 2, angleDeg: 0, ratio: ratio, off: off, length: length)
        default: r = openingRun(b: b, depth: 0, angleDeg: 0, ratio: ratio, off: off, length: length, plateCells: 4)
        }
        let line = "\(shape) b \(b) (\(2 * b) cells across) ratio \(fmt(ratio, 2)) off \(fmt(off, 2)): cd \(fmt(r.cd, 5)) cdUp \(fmt(r.cdUp, 5)) ref \(fmt(kosolapovSlitCd(ratio), 4)) steady \(fmtE(r.steady)) steps \(r.steps) clamps \(r.bad) wall \(Int(Date().timeIntervalSince(t0)))s face\(r.face)"
        lock.lock(); out[n] = line; print(line); fflush(stdout); lock.unlock()
    }
    print("-- summary --")
    for l in out { print(l) }
}

// Blowdown diagnostic: the resolved-slit case, coefficient per 0.05 ms window, against (a) the vessel's
// mass-weighted mean state (as in resolved-slit) and (b) the stagnation state of the gas near the vessel's
// centre (within 3 mm), plus the mass flow through the crack at mid-depth from the vessel's loss.
func testBlowdownDiag() {
    let h = Double(ProcessInfo.processInfo.environment["RESOLVED_SLIT_H"] ?? "") ?? 0.5e-3
    let cc = CrackCase()
    let (solid, seam) = cc.build(CrackCase.steel)
    cc.openHeld(solid, seam, gap: 2 * asin(3e-3 / (2 * cc.ri)))
    seam.mode = .resolved
    solid.loops = [seam.openLoop]
    let g = cc.box(h: h)
    let cp = DeformCoupler(gas: g, solid: solid)
    cp.seam = seam
    cp.holdSolid = true
    let gm = g.gamma
    fillVessel(g, cp, seam, inside: PrimState(rho: 11.61, u: 0, p: 1e6), outside: PrimState(rho: 1.161, u: 0, p: 1e5))
    let w = seam.width(solid)
    let phi = pow(2 / (gm + 1), (gm + 1) / (2 * (gm - 1)))
    func meanRate() -> Double {
        let s = cp.insideState(seam)
        let c2 = gm * s.p / s.rho, m2 = (s.u * s.u + s.v * s.v) / c2, f = 1 + 0.5 * (gm - 1) * m2
        return w * s.rho * pow(f, 1 / (gm - 1)) * (c2 * f).squareRoot() * phi
    }
    func centreRate() -> (rate: Double, p0: Double) {
        var m = 0.0, sr = 0.0, sp = 0.0
        for k in 0..<(g.nx * g.ny) where g.kappa[k] > 0.99 {
            let c = cellCentre(g, k), dx = c.x - cc.cx, dy = c.y - cc.cy
            if dx * dx + dy * dy > 9e-6 { continue }
            let r = g.rho[k], u = g.mx[k] / r, v = g.my[k] / r
            let p = (gm - 1) * (g.en[k] - 0.5 * r * (u * u + v * v)), c2 = gm * p / r
            let f = 1 + 0.5 * (gm - 1) * (u * u + v * v) / c2
            m += r; sr += r * r * pow(f, 1 / (gm - 1)); sp += r * p * pow(f, gm / (gm - 1))
        }
        let r0 = sr / m, p0 = sp / m
        return (w * r0 * (gm * p0 / r0).squareRoot() * phi, p0)
    }
    var t = 0.0, mPrev = cp.regionMass(seam).inside
    var iM = 0.0, iC = 0.0, prev = (meanRate(), centreRate().rate)
    var edge = 0.05e-3
    print("blowdown-diag cell \(fmt(h * 1e3, 3)) mm, crack \(fmt(w * 1e3, 4)) mm (\(fmt(w / h, 3)) cells)")
    while g.time < 0.35e-3 && !cp.broken {
        cp.step(maxDt: edge - g.time)
        let dt = g.time - t; t = g.time
        let r = (meanRate(), centreRate().rate)
        iM += 0.5 * (prev.0 + r.0) * dt; iC += 0.5 * (prev.1 + r.1) * dt; prev = r
        if g.time >= edge - 1e-15 {
            let m = cp.regionMass(seam).inside, s = cp.insideState(seam), cs = centreRate()
            print("  \(fmt((edge - 0.05e-3) * 1e3, 3))-\(fmt(edge * 1e3, 3)) ms: cd vs mean state \(fmt((mPrev - m) / iM, 4)), vs centre stagnation \(fmt((mPrev - m) / iC, 4)); mean p \(fmtE(s.p)), centre p0 \(fmtE(cs.p0))")
            mPrev = m; iM = 0; iC = 0; edge += 0.05e-3
        }
    }
}
```
