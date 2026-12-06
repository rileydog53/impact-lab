import Foundation
import Dispatch

// Stage 5 extra test (added at Joey's go-ahead after resolved-slit missed its band): gas only, flow from a
// large reservoir through a thin sharp-edged slit, against published ideal-gas theory.
//
// Reference: Kosolapov and Sivoborod (1984), Fluid Dynamics (Mekh. Zhidk. Gaza) no. 2, pp. 109-115,
// formula (1.3) for a plane slit in a flat wall (wall angle 90 deg), infinite vessel, valid for
// 0.1 <= p_back/p0 <= 0.528, stated accuracy 0.3%. Its end values agree with Linfield (2000, PhD thesis,
// Univ. of Toronto, Tables 2.1 and 2.4: critical 0.74456, choked 0.84923) and Benson and Pool (1965, 0.853).
// Discharge coefficient = actual mass flow / ideal one-dimensional choked flow through the slit width.
//
// Tolerance written before the first run (also in the working notes):
//   thin-slit: at the finer grid (half-slit 48 cells), the coefficient at back-pressure ratios 0.1, 0.3
//   and 0.5 is each within 3% of formula (1.3) (0.8489, 0.8220, 0.7596), and the flow through the slit is
//   steady to 1% over the last quarter of the run. The coarser grid (24 cells) is reported only.
//
// First run (2026-12-06, kept on record in results/run-linux-stage5.txt): FAIL. The left edge held the
// ghost cells at the reservoir state at rest; the gas speeding up through that edge loses about 6.5% of its
// stagnation pressure before it reaches the slit, so the coefficient read about 6% low on both grids.
// Against the stagnation state actually reached in the reservoir it was 0.4% low (ratio 0.1, 24 cells).
// Second run (Joey's yes, 2026-12-06 20:08Z): the left edge is a stagnation inlet (EBBoundary.stagnation),
// everything else unchanged. Same tolerance, written before the second run: within 3% at 48 cells and steady
// to 1%. THIN_SLIT_HELD=1 repeats the first run's inlet. The second run passed the 3% check and failed the
// steady check (5 to 7% swings, the reservoir ringing). Third run (Joey's yes): four times longer, nothing
// else changed; both checks passed. THIN_SLIT_LENGTH=40 repeats the shorter runs.
// Setup: half the slit (the bottom edge is a mirror wall), a plate 4 cells thick, reservoir 4 half-slits
// upstream fed through the left edge (ghost cells held at the reservoir state), outlet region 6 half-slits
// long held at the back pressure through the right edge, channel height 10 half-slits (open area ratio
// 0.1; Kosolapov and Sivoborod report about +2% at 0.3 for a finite vessel, so expect well under 1%).

func kosolapovSlitCd(_ e: Double, gamma: Double = 1.4) -> Double {
    let k = 1.691 * e * e * e - 1.686 * e * e + 0.3797 * e - 0.07779
    let b = -2.6218 * e * e * e + 2.1473 * e * e - 0.5482 * e + 0.96189
    return k * gamma + b
}

func thinSlitRun(cells b: Int, ratio: Double, h: Double = 0.1e-3, heldInlet: Bool = false) -> (cd: Double, steady: Double, steps: Int, bad: Bool, cdUp: Double, p0Up: Double, t0Up: Double) {
    let plate = 4, up = 4 * b, down = 6 * b
    let nx = up + plate + down, ny = 10 * b
    let xp = Double(up) * h, xq = Double(up + plate) * h, yb = Double(b) * h, yt = Double(ny) * h
    let wall = ConvexPolygon(v: [Pt(x: xp, y: yb), Pt(x: xq, y: yb), Pt(x: xq, y: yt + h), Pt(x: xp, y: yt + h)])
    let g = EB2D(nx: nx, ny: ny, dx: h, dy: h, solids: [wall])
    g.unsplit = true
    let p0 = 1e6, rho0 = p0 / (287.0 * 300), gm = g.gamma
    let pb = ratio * p0, rhob = rho0 * pow(ratio, 1 / gm)   // ambient at the reservoir's entropy
    let xm = 0.5 * (xp + xq)
    g.bcLeft = .exact; g.bcRight = .exact; g.bcBottom = .wall; g.bcTop = .wall
    g.exact = { x, _, _ in x < xm ? (rho0, 0, 0, p0) : (rhob, 0, 0, pb) }
    if !heldInlet { g.bcLeft = .stagnation; g.stagnationState = (rho0, p0) }
    for k in 0..<(nx * ny) {
        let c = cellCentre(g, k)
        if c.x < xm { g.setPrimitive(k % nx, k / nx, rho: rho0, u: 0, v: 0, p: p0) }
        else { g.setPrimitive(k % nx, k / nx, rho: rhob, u: 0, v: 0, p: pb) }
    }
    g.equalizeGroups()
    let c0 = (gm * p0 / rho0).squareRoot()
    let phi = pow(2 / (gm + 1), (gm + 1) / (2 * (gm - 1)))
    let ideal = yb * rho0 * c0 * phi
    // Run length in units of half-slit / c0: 40 in the first and second runs, 160 from the third run on
    // (Joey's yes, so the reservoir's ringing settles). THIN_SLIT_LENGTH changes it.
    let runLength = Double(ProcessInfo.processInfo.environment["THIN_SLIT_LENGTH"] ?? "") ?? 160
    let tEnd = runLength * yb / c0
    func slitFlux() -> Double {
        var s = 0.0
        for i in up..<(up + plate) { for j in 0..<b { s += g.mx[i + nx * j] * h } }
        return s / Double(plate)
    }
    // Added after the first run (reported, not gated): the stagnation state actually reached in the
    // reservoir, mass-flux weighted over the column halfway up the reservoir, so the coefficient can also
    // be quoted against the upstream stagnation state (the usual definition) rather than the held p0, T0.
    let iu = up / 2, rgas = 287.0, cp = gm * rgas / (gm - 1)
    func upstream() -> (w: Double, p0: Double, t0: Double) {
        var w = 0.0, sp = 0.0, st = 0.0
        for j in 0..<ny {
            let k = iu + nx * j, r = g.rho[k], u = g.mx[k] / r, v = g.my[k] / r
            let p = (gm - 1) * (g.en[k] - 0.5 * r * (u * u + v * v)), t = p / (r * rgas)
            let t0 = t + 0.5 * (u * u + v * v) / cp, p0j = p * pow(t0 / t, gm / (gm - 1))
            let f = g.mx[k]
            w += f; sp += f * p0j; st += f * t0
        }
        return (w, sp / w, st / w)
    }
    var up0 = 0.0, ut0 = 0.0, uw = 0.0
    var sum = 0.0, wsum = 0.0, firstHalf = 0.0, fw = 0.0
    let tq = 0.75 * tEnd, tmid = 0.875 * tEnd
    while g.time < tEnd {
        let dt = g.maxStableDt()
        g.step(min(dt, tEnd - g.time))
        if g.hasNaN() { return (.nan, .nan, g.steps, true, .nan, .nan, .nan) }
        if g.time > tq {
            let f = slitFlux(), w = min(dt, tEnd - g.time)
            sum += f * w; wsum += w
            if g.time < tmid { firstHalf += f * w; fw += w }
            let q = upstream()
            if q.w > 0 { up0 += q.p0 * w; ut0 += q.t0 * w; uw += w }
        }
    }
    let mean = sum / wsum
    let early = firstHalf / fw, late = (sum - firstHalf) / (wsum - fw)
    let p0m = up0 / uw, t0m = ut0 / uw
    let idealUp = yb * p0m * (gm / (rgas * t0m)).squareRoot() * phi
    return (mean / ideal, abs(late / early - 1), g.steps, g.floorClamps > 0, mean / idealUp, p0m / p0, t0m / 300)
}

func testThinSlit() {
    let held = ProcessInfo.processInfo.environment["THIN_SLIT_HELD"] == "1"
    print("== thin-slit: gas through a thin sharp-edged slit, against published ideal-gas theory ==")
    print(held ? "  first-run inlet (reservoir state held at rest in the left ghost cells)"
               : "  second run: stagnation inlet on the left edge (the first run's held inlet lost about 6.5% of the reservoir pressure)")
    let ratios = [0.1, 0.3, 0.5], grids = [24, 48]
    var runs = [(cd: Double, steady: Double, steps: Int, bad: Bool, cdUp: Double, p0Up: Double, t0Up: Double)?](repeating: nil, count: 6)
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: 6) { n in   // the six runs are independent; run them side by side
        let r = thinSlitRun(cells: grids[n % 2], ratio: ratios[n / 2], heldInlet: held)
        lock.lock(); runs[n] = r; lock.unlock()
    }
    var ok = true, steadyOk = true
    for (m, ratio) in ratios.enumerated() {
        let ref = kosolapovSlitCd(ratio), a = runs[2 * m]!, b = runs[2 * m + 1]!
        print("  back pressure \(fmt(ratio, 2)) of the reservoir: published \(fmt(ref, 4)); 24 cells \(fmt(a.cd, 4)) (\(fmt(100 * (a.cd / ref - 1), 3))%), 48 cells \(fmt(b.cd, 4)) (\(fmt(100 * (b.cd / ref - 1), 3))%), steady to \(fmtE(b.steady)), \(b.steps) steps")
        print("    against the stagnation state reached in the reservoir (reported only): 24 cells \(fmt(a.cdUp, 4)) (\(fmt(100 * (a.cdUp / ref - 1), 3))%), 48 cells \(fmt(b.cdUp, 4)) (\(fmt(100 * (b.cdUp / ref - 1), 3))%); reservoir stagnation pressure \(fmt(b.p0Up, 4)) and temperature \(fmt(b.t0Up, 4)) of the held values")
        if b.bad || !(abs(b.cd / ref - 1) < 0.03) { ok = false }
        if !(b.steady < 0.01) { steadyOk = false }
    }
    verdict("thin-slit", ok, "discharge coefficient within 3% of Kosolapov and Sivoborod (1984) at 0.1, 0.3, 0.5")
    verdict("thin-slit", steadyOk, "flow through the slit steady to 1% over the last quarter")
}

// Diagnostic (not part of `all`): one thin-slit case, THIN_SLIT_B cells and THIN_SLIT_RATIO back pressure.
func testThinSlitOne() {
    let env = ProcessInfo.processInfo.environment
    let b = Int(env["THIN_SLIT_B"] ?? "24") ?? 24, ratio = Double(env["THIN_SLIT_RATIO"] ?? "0.1") ?? 0.1
    let held = env["THIN_SLIT_HELD"] == "1"
    let ref = kosolapovSlitCd(ratio), r = thinSlitRun(cells: b, ratio: ratio, heldInlet: held)
    print("thin-slit-one\(held ? " (held inlet)" : "") b \(b) ratio \(fmt(ratio, 2)): published \(fmt(ref, 4)); held reservoir \(fmt(r.cd, 4)) (\(fmt(100 * (r.cd / ref - 1), 3))%); reached reservoir \(fmt(r.cdUp, 4)) (\(fmt(100 * (r.cdUp / ref - 1), 3))%); stagnation p \(fmt(r.p0Up, 4)), T \(fmt(r.t0Up, 4)); steady \(fmtE(r.steady)); \(r.steps) steps; clamps \(r.bad)")
}
