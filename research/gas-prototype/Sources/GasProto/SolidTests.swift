import Foundation

// Stage 4 checks of the standalone triangle solid on its own (no gas). Tolerances written before the
// first run (also in the task's working notes):
//   tri-ring:  a steel ring (mean radius 20 mm, wall 1 mm, plane strain) with 10 MPa inside and 0.1 MPa
//              outside, applied suddenly and held. Its mean outward movement must be within 2% of thin-ring
//              theory and 1% of the exact thick-cylinder (Lame) answer; its breathing period within 1% of
//              thin-ring theory, 2 pi Rm sqrt(rho / E'), E' = E / (1 - nu^2).
//   tri-limit: a thick steel cylinder (bore 20 mm, outside 40 mm) that yields with no hardening at
//              250 MPa, filled with a liquid that is pumped in slowly. The highest pressure must be within
//              2% of the exact collapse pressure (2 / sqrt 3) x 250 MPa x ln 2 = 200.1 MPa.

let steelElastic = SolidMaterial(rho: 7850, E: 200e9, nu: 0.3, flow: nil)

/// Radial movement of every node, averaged, for a ring centred at (cx, cy).
func meanRadialMove(_ s: TriSolid, cx: Double, cy: Double) -> Double {
    var sum = 0.0
    for i in 0..<s.x.count {
        sum += hypot(s.x[i] - cx, s.y[i] - cy) - hypot(s.x0[i] - cx, s.y0[i] - cy)
    }
    return sum / Double(s.x.count)
}

/// Period and mean of an oscillating signal: crossings of the mid level, mean over whole periods.
func periodAndMean(_ t: [Double], _ u: [Double]) -> (period: Double, mean: Double, cycles: Int) {
    guard let lo = u.min(), let hi = u.max(), u.count > 4 else { return (.nan, .nan, 0) }
    let mid = 0.5 * (lo + hi)
    var ups: [(Int, Double)] = []
    for i in 1..<u.count where u[i - 1] < mid && u[i] >= mid {
        let f = (mid - u[i - 1]) / (u[i] - u[i - 1])
        ups.append((i, t[i - 1] + f * (t[i] - t[i - 1])))
    }
    guard ups.count >= 2 else { return (.nan, mid, 0) }
    let period = (ups.last!.1 - ups.first!.1) / Double(ups.count - 1)
    var s = 0.0, w = 0.0
    for i in ups.first!.0..<ups.last!.0 { let dt = t[i] - t[i - 1]; s += 0.5 * (u[i] + u[i - 1]) * dt; w += dt }
    return (period, s / w, ups.count - 1)
}

/// Lame plane-strain radial displacement, averaged over the wall (a..b), for pressures pi inside, po outside.
func lameMeanMove(E: Double, nu: Double, a: Double, b: Double, pi: Double, po: Double) -> Double {
    let A = (pi * a * a - po * b * b) / (b * b - a * a), B = (pi - po) * a * a * b * b / (b * b - a * a)
    var s = 0.0
    let n = 400
    for i in 0..<n {
        let r = a + (Double(i) + 0.5) * (b - a) / Double(n)
        s += (1 + nu) / E * ((1 - 2 * nu) * A * r + B / r)
    }
    return s / Double(n)
}

struct RingCase {
    let cx = 0.0241371, cy = 0.0240713     // off-grid centre (for the gas runs)
    let ri = 0.0195, ro = 0.0205
    let pin = 10e6, pout = 0.1e6
    var rm: Double { 0.5 * (ri + ro) }
    var thin: Double {
        let ep = steelElastic.E / (1 - steelElastic.nu * steelElastic.nu)
        return rm * (pin * ri - pout * ro) / (ep * (ro - ri))
    }
    var period: Double {
        let ep = steelElastic.E / (1 - steelElastic.nu * steelElastic.nu)
        return 2 * Double.pi * rm * (steelElastic.rho / ep).squareRoot()
    }
    var lame: Double { lameMeanMove(E: steelElastic.E, nu: steelElastic.nu, a: ri, b: ro, pi: pin, po: pout) }
    func mesh() -> TriSolid {
        TriSolid.ring(cx: cx, cy: cy, ri: ri, ro: ro, nr: 4, nt: 503, mat: steelElastic)
    }
}

func testTriRing() {
    print("== tri-ring: steel ring, 10 MPa inside, held (solid only) ==")
    let rc = RingCase()
    let s = rc.mesh()
    let tEnd = 4 * rc.period
    var ts: [Double] = [0], us: [Double] = [0]
    var wMax = 0.0, eMax = 0.0
    let dt = s.stableDt()
    while s.time < tEnd && !s.broken {
        s.clearForces()
        s.addPressure(loop: 1, p: rc.pin)
        s.addPressure(loop: 0, p: rc.pout)
        s.step(dt)
        ts.append(s.time); us.append(meanRadialMove(s, cx: rc.cx, cy: rc.cy))
        wMax = max(wMax, abs(s.externalWork)); eMax = max(eMax, abs(s.kineticEnergy + s.internalWork - s.externalWork))
    }
    let (per, mean, cyc) = periodAndMean(ts, us)
    print("  mesh: \(s.tri.count) triangles, step \(fmtE(dt)) s, \(s.steps) steps, \(cyc) whole periods measured")
    print("  mean outward move \(fmtE(mean)) m; thin ring \(fmtE(rc.thin)) (\(fmt(100 * (mean / rc.thin - 1), 3))%), Lame \(fmtE(rc.lame)) (\(fmt(100 * (mean / rc.lame - 1), 3))%)")
    print("  period \(fmtE(per)) s; thin ring \(fmtE(rc.period)) (\(fmt(100 * (per / rc.period - 1), 3))%)")
    print("  solid energy: largest |kinetic + stored - work in| over the run = \(fmtE(eMax / wMax)) of the largest work in (explicit scheme, not exact)")
    verdict("tri-ring", !s.broken, "ran without blowing up")
    verdict("tri-ring", abs(mean / rc.thin - 1) < 0.02, "mean move within 2% of thin-ring theory")
    verdict("tri-ring", abs(mean / rc.lame - 1) < 0.01, "mean move within 1% of Lame")
    verdict("tri-ring", abs(per / rc.period - 1) < 0.01, "period within 1% of thin-ring theory")
}

/// A liquid filling loop `l` of the solid: pressure K (Vt - V) / Vt, never below zero.
func liquidPressure(_ s: TriSolid, loop l: Int, targetVolume vt: Double, bulk k: Double) -> Double {
    max(0, k * (vt - s.loopArea(l)) / vt)
}

/// Pump liquid into loop 1 so the free liquid volume grows by `growth` (fraction) linearly over `ramp`
/// seconds. Returns the highest pressure, the bore strain there, and the run's end state.
func pumpTest(_ s: TriSolid, cx: Double, cy: Double, growth: Double, ramp: Double, stopStrain: Double,
              label: String) -> (pMax: Double, strainAtMax: Double, s: TriSolid, ts: [Double], ps: [Double]) {
    let v0 = s.loopArea(1), r0 = s.loopRadius(1, cx: cx, cy: cy)
    let dt = s.stableDt()
    var pMax = 0.0, strainAtMax = 0.0, nextPrint = 0.0
    var ts: [Double] = [], ps: [Double] = []
    while s.time < ramp && !s.broken {
        let vt = v0 * (1 + growth * s.time / ramp)
        let p = liquidPressure(s, loop: 1, targetVolume: vt, bulk: 2.2e9)
        s.clearForces(); s.addPressure(loop: 1, p: p)
        s.step(dt)
        let strain = s.loopRadius(1, cx: cx, cy: cy) / r0 - 1
        if p > pMax { pMax = p; strainAtMax = strain }
        ts.append(s.time); ps.append(p)
        if s.time >= nextPrint {
            print(String(format: "  %@ t %.3f ms  pressure %.2f MPa  bore strain %.3f%%", label, s.time * 1e3, p / 1e6, 100 * strain))
            nextPrint += ramp / 10
        }
        if strain > stopStrain || (pMax > 0 && p < 0.85 * pMax) { break }
    }
    return (pMax, strainAtMax, s, ts, ps)
}

/// Highest value of a signal averaged over a sliding time window (removes ringing from the loading).
func windowedPeak(_ t: [Double], _ p: [Double], window w: Double) -> Double {
    guard p.count > 2 else { return .nan }
    var best = -Double.infinity
    var lo = 0, sum = 0.0
    for hi in 1..<p.count {
        sum += 0.5 * (p[hi] + p[hi - 1]) * (t[hi] - t[hi - 1])
        while t[hi] - t[lo] > w { sum -= 0.5 * (p[lo + 1] + p[lo]) * (t[lo + 1] - t[lo]); lo += 1 }
        if t[hi] - t[lo] > 0.9 * w { best = max(best, sum / (t[hi] - t[lo])) }
    }
    return best
}

func testTriLimit() {
    print("== tri-limit: thick cylinder, no hardening, liquid pumped in (solid only) ==")
    let sy = 250e6
    let mat = SolidMaterial(rho: 7850, E: 200e9, nu: 0.3, flow: { _ in (sy, 0) })
    let s = TriSolid.ring(cx: 0, cy: 0, ri: 0.010, ro: 0.020, nr: 10, nt: 96, mat: mat)
    let exact = 2 / 3.0.squareRoot() * sy * log(2.0)
    let r = pumpTest(s, cx: 0, cy: 0, growth: 0.25, ramp: 4e-3, stopStrain: 0.05, label: "limit")
    print("  mesh: \(s.tri.count) triangles, \(s.steps) steps")
    print("  highest pressure \(fmt(r.pMax / 1e6, 3)) MPa at bore strain \(fmt(100 * r.strainAtMax, 2))%; exact collapse \(fmt(exact / 1e6, 3)) MPa (\(fmt(100 * (r.pMax / exact - 1), 3))%)")
    let eBal = (s.kineticEnergy + s.internalWork - s.externalWork) / s.externalWork
    print("  solid energy: kinetic + stored - work in = \(fmtE(eBal)) of the work in; plastic share \(fmt(100 * s.plasticWork / s.internalWork, 1))%")
    verdict("tri-limit", !s.broken, "ran without blowing up")
    verdict("tri-limit", abs(r.pMax / exact - 1) < 0.02, "highest pressure within 2% of the exact collapse pressure")
}
