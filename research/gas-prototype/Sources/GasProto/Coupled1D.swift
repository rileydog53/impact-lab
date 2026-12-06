import Foundation

// Two-way coupling prototype, 1D: a gas column on [0, X(t)] whose right end is the front face of an
// elastic solid that moves. This tests the coupling machinery the 2D app would need, in the simplest
// geometry where exact answers exist:
//
// - Moving wall INSIDE a fixed gas grid (cut cell): the last gas cell runs from a fixed grid face to the
//   wall and is kept between 1 and 2 cells long by splitting and merging, so there are never tiny cells.
// - Wall pressure from the exact one-sided Riemann problem ("piston problem") between the gas next to
//   the wall and the wall's current speed.
// - Explicit partitioned (staggered) coupling: the gas step sets the coupling interval; the solid takes
//   as many small explicit sub-steps as its own (steel) stability limit needs, under that constant
//   wall pressure; the gas then sees the wall's actual displacement over the step.
// - Energy handed across: the gas loses exactly p_wall x (wall displacement), and the solid gains exactly
//   the same work, so the combined ledger closes to the solid integrator's own error.
// - Solid: a 1D linear-elastic bar (lumped-mass linear finite elements, velocity Verlet), the same
//   kind of explicit scheme the app uses for triangles. Zero elements = a rigid piston.

final class ElasticBar {
    let n: Int                   // elements (0 = rigid piston, one node)
    let h: Double                // element length
    let density: Double, modulus: Double
    var u: [Double], v: [Double]
    let mass: [Double]
    let x0: Double               // rest position of the front face
    var fixedBack: Bool
    var pBack: Double            // constant pressure on the back face if not fixed
    var subSteps = 0

    init(elements n: Int, length: Double, density: Double, modulus: Double, front x0: Double,
         fixedBack: Bool, pBack: Double, rigidMass: Double = 0) {
        self.n = n; self.density = density; self.modulus = modulus; self.x0 = x0
        self.fixedBack = fixedBack; self.pBack = pBack
        h = n > 0 ? length / Double(n) : length
        var m = [Double](repeating: 0, count: n + 1)
        if n == 0 { m[0] = rigidMass } else {
            for e in 0..<n { m[e] += 0.5 * density * h; m[e + 1] += 0.5 * density * h }
        }
        mass = m
        u = .init(repeating: 0, count: n + 1); v = .init(repeating: 0, count: n + 1)
    }

    var waveSpeed: Double { (modulus / density).squareRoot() }
    var maxDt: Double { n > 0 ? 0.9 * h / waveSpeed : .infinity }
    var frontX: Double { x0 + u[0] }
    var frontV: Double { v[0] }
    /// Mass-weighted mean speed (the wall as a whole, without its own internal ringing).
    var meanV: Double { var p = 0.0, m = 0.0; for i in 0...n { p += mass[i] * v[i]; m += mass[i] }; return p / m }

    var lastHalfV0 = 0.0         // front speed over the last sub-step (what the gas actually saw)
    private var f: [Double] = []

    /// Forces per unit area from the bar itself and the back face (no gas term).
    private func innerForces() {
        if f.count != n + 1 { f = .init(repeating: 0, count: n + 1) }
        for i in 0...n { f[i] = 0 }
        if n > 0 {
            for e in 0..<n {
                let s = modulus * (u[e + 1] - u[e]) / h   // stress (tension positive)
                f[e] += s; f[e + 1] -= s
            }
        }
        if !fixedBack { f[n] -= pBack }
    }

    /// Advance by dt with sub-steps no longer than the bar's own stable step.
    /// Gas pressure on the front face during the step: p = pA - zg * (front speed).
    /// zg = 0 is the traditional scheme (pressure frozen for the whole step). zg > 0 is the
    /// gas's own resistance to the wall moving (its acoustic impedance), taken implicitly on the
    /// front node, which is what keeps very light walls stable (Banks, Henshaw & Sjogreen 2013).
    /// Returns the front displacement and the exact impulse and work the gas handed over.
    func advance(_ dt: Double, pA: Double, zg: Double) -> (disp: Double, impulse: Double, work: Double) {
        let start = u[0]
        let k = max(1, Int((dt / maxDt).rounded(.up)))
        let ds = dt / Double(k)
        var imp = 0.0, work = 0.0
        innerForces()
        for _ in 0..<k {
            let m0 = mass[0], f0old = f[0]
            let F = f0old + pA, D = m0 + 0.5 * ds * zg
            let vh0 = (m0 * v[0] + 0.5 * ds * F) / D
            let p = pA - zg * vh0
            let netOld = m0 * (F - zg * v[0]) / D           // = f0old + p, without cancellation
            if n > 0 { for i in 1...n { v[i] += 0.5 * ds * f[i] / mass[i] } }
            v[0] = vh0
            for i in 0...n { u[i] += ds * v[i] }
            if fixedBack && n > 0 { u[n] = 0; v[n] = 0 }
            imp += p * ds; work += p * ds * vh0
            lastHalfV0 = vh0
            innerForces()
            v[0] += 0.5 * ds * ((f[0] - f0old) + netOld) / m0
            if n > 0 { for i in 1...n { v[i] += 0.5 * ds * f[i] / mass[i] } }
            if fixedBack && n > 0 { v[n] = 0 }
        }
        subSteps += k
        return (u[0] - start, imp, work)
    }

    /// Kinetic + strain energy + potential of the constant back pressure (per unit area).
    func energy() -> Double {
        var e = 0.0
        for i in 0...n { e += 0.5 * mass[i] * v[i] * v[i] }
        if n > 0 {
            for k in 0..<n { let d = u[k + 1] - u[k]; e += 0.5 * modulus * d * d / h }
        }
        if !fixedBack { e += pBack * u[n] }
        return e
    }

    func stress(element e: Int) -> Double { modulus * (u[e + 1] - u[e]) / h }  // tension positive
}

/// Gas wall pressure for gas state `s` on the LEFT of a wall moving with speed `wallU`
/// (exact one-sided Riemann problem, Toro ch. 4), and the gas impedance there, -dp/d(wallU).
/// Returns (0, 0) if the wall outruns the gas (vacuum).
func pistonPressure(_ s: PrimState, wallU: Double, gamma g: Double) -> (p: Double, z: Double) {
    let c = (g * s.p / s.rho).squareRoot()
    let du = s.u - wallU        // f_L(p*) must equal du
    if du <= -2 * c / (g - 1) { return (0, 0) }
    var p = max(1e-12 * s.p, s.p + s.rho * c * du)
    var d = 1.0
    for _ in 0..<60 {
        let fd = ExactRiemann.f(p, s, g)
        d = fd.1
        let pn = max(1e-14 * s.p, p - (fd.0 - du) / d)
        if abs(pn - p) <= 1e-15 * (pn + p) { p = pn; break }
        p = pn
    }
    d = ExactRiemann.f(p, s, g).1
    return (p, 1 / d)
}

final class GasColumn {
    let h: Double
    let gamma: Double
    var cfl = 0.8
    var r: [Double], m: [Double], e: [Double]   // regular cells, per length
    var nr: Int                                  // number of regular cells
    var qr = 0.0, qm = 0.0, qe = 0.0             // wall cell totals (per unit area)
    var ell: Double                              // wall cell length, kept in [h, 2h)
    var splits = 0, merges = 0
    var vacuumEvents = 0
    var broken = false          // set instead of crashing when a run blows up

    /// Uniform gas from x = 0 to xWall.
    init(cell h: Double, wall xWall: Double, rho: Double, u: Double, p: Double, gamma: Double, capacity: Int) {
        self.h = h; self.gamma = gamma
        r = .init(repeating: 0, count: capacity); m = r; e = r
        nr = Int((xWall / h).rounded(.down)) - 1
        ell = xWall - Double(nr) * h
        let en = p / (gamma - 1) + 0.5 * rho * u * u
        for i in 0..<nr { r[i] = rho; m[i] = rho * u; e[i] = en }
        qr = rho * ell; qm = rho * u * ell; qe = en * ell
    }

    var wallX: Double { Double(nr) * h + ell }
    var wallState: PrimState {
        let rr = qr / ell, uu = qm / qr
        return PrimState(rho: rr, u: uu, p: (gamma - 1) * (qe / ell - 0.5 * rr * uu * uu))
    }
    func totals() -> (mass: Double, energy: Double) {
        var ms = qr, es = qe
        for i in 0..<nr { ms += r[i] * h; es += e[i] * h }
        return (ms, es)
    }

    func maxDt() -> Double {
        var smax = 1e-300
        func upd(_ rr: Double, _ mm: Double, _ ee: Double) {
            let uu = mm / rr, p = max((gamma - 1) * (ee - 0.5 * rr * uu * uu), 1e-300)
            smax = max(smax, abs(uu) + (gamma * p / rr).squareRoot())
        }
        for i in 0..<nr { upd(r[i], m[i], e[i]) }
        upd(qr / ell, qm / ell, qe / ell)
        return cfl * h / smax
    }

    /// One gas step given the wall pressure used for the solid this step and the wall's displacement.
    func step(_ dt: Double, impulse: Double, work: Double, wallDisp dX: Double) {
        if broken { return }
        if !(ell + dX > 0.05 * h) || !dX.isFinite { broken = true; return }
        let g = gamma, gm1 = g - 1
        let n = nr
        // Primitive line: cells 0..n-1 regular, cell n = wall cell (constant state), ghosts by mirror.
        let ws = wallState
        var pr = [Double](repeating: 0, count: n + 4), pu = pr, pp = pr
        for i in 0..<n {
            let rr = r[i], uu = m[i] / rr
            pr[i + 2] = rr; pu[i + 2] = uu; pp[i + 2] = gm1 * (e[i] - 0.5 * rr * uu * uu)
        }
        pr[n + 2] = ws.rho; pu[n + 2] = ws.u; pp[n + 2] = ws.p
        pr[n + 3] = ws.rho; pu[n + 3] = ws.u; pp[n + 3] = ws.p
        // Left reflecting wall at x = 0.
        pr[1] = pr[2]; pu[1] = -pu[2]; pp[1] = pp[2]
        pr[0] = pr[3]; pu[0] = -pu[3]; pp[0] = pp[3]
        // MUSCL-Hancock on cells 1...n+1 (wall cell n+2 kept constant).
        let half = 0.5 * dt / h
        var lR = pr, lU = pu, lP = pp, rR = pr, rU = pu, rP = pp
        for c in 1...(n + 1) {
            let rr = pr[c], uu = pu[c], p = pp[c]
            let dr = vanLeer(rr - pr[c - 1], pr[c + 1] - rr)
            let du = vanLeer(uu - pu[c - 1], pu[c + 1] - uu)
            let dp = vanLeer(p - pp[c - 1], pp[c + 1] - p)
            let er = uu * dr + rr * du, eu = uu * du + dp / rr, ep = g * p * du + uu * dp
            let a1 = rr - 0.5 * dr - half * er, a2 = rr + 0.5 * dr - half * er
            let b1 = p - 0.5 * dp - half * ep, b2 = p + 0.5 * dp - half * ep
            if a1 > 0 && a2 > 0 && b1 > 0 && b2 > 0 {
                lR[c] = a1; lU[c] = uu - 0.5 * du - half * eu; lP[c] = b1
                rR[c] = a2; rU[c] = uu + 0.5 * du - half * eu; rP[c] = b2
            }
        }
        // Fluxes at faces between c and c+1 for c = 1 ... n+1 (index c).
        var f0 = [Double](repeating: 0, count: n + 3), f1 = f0, f2 = f0
        for c in 1...(n + 1) {
            let f = hllc1D(rR[c], rU[c], rP[c], lR[c + 1], lU[c + 1], lP[c + 1], g)
            f0[c] = f.0; f1[c] = f.1; f2[c] = f.2
        }
        f0[1] = 0; f2[1] = 0       // reflecting wall at x = 0 passes no mass or energy
        let s = dt / h
        for i in 0..<n {
            let c = i + 2
            r[i] -= s * (f0[c] - f0[c - 1]); m[i] -= s * (f1[c] - f1[c - 1]); e[i] -= s * (f2[c] - f2[c - 1])
        }
        // Wall cell: in through its fixed left face, out through the moving wall:
        // mass 0, momentum = the impulse the solid received, energy = the work the solid received.
        qr += dt * f0[n + 1]
        qm += dt * f1[n + 1] - impulse
        qe += dt * f2[n + 1] - work
        ell += dX
        // Keep the wall cell between h and 2h long (conservative split / merge).
        while ell >= 2 * h {
            let frac = h / ell
            r[nr] = qr * frac / h; m[nr] = qm * frac / h; e[nr] = qe * frac / h
            qr *= 1 - frac; qm *= 1 - frac; qe *= 1 - frac
            nr += 1; ell -= h; splits += 1
        }
        while ell < h && nr > 0 {
            nr -= 1
            qr += r[nr] * h; qm += m[nr] * h; qe += e[nr] * h
            ell += h; merges += 1
        }
        if ell <= 0 || !qe.isFinite || wallState.p <= 0 { broken = true }
    }
}

@inline(__always)
func hllc1D(_ rL: Double, _ uL: Double, _ pL: Double, _ rR: Double, _ uR: Double, _ pR: Double,
            _ g: Double) -> (Double, Double, Double) {
    let gm1 = g - 1
    let eL = pL / gm1 + 0.5 * rL * uL * uL, eR = pR / gm1 + 0.5 * rR * uR * uR
    let cL = (g * pL / rL).squareRoot(), cR = (g * pR / rR).squareRoot()
    let sqL = rL.squareRoot(), sqR = rR.squareRoot(), inv = 1 / (sqL + sqR)
    let uT = (sqL * uL + sqR * uR) * inv
    let hT = (sqL * (eL + pL) / rL + sqR * (eR + pR) / rR) * inv
    let cT = max(gm1 * (hT - 0.5 * uT * uT), 1e-300).squareRoot()
    let sL = min(uL - cL, uT - cT), sR = max(uR + cR, uT + cT)
    if sL >= 0 { return (rL * uL, rL * uL * uL + pL, (eL + pL) * uL) }
    if sR <= 0 { return (rR * uR, rR * uR * uR + pR, (eR + pR) * uR) }
    let aL = rL * (sL - uL), aR = rR * (sR - uR)
    let sS = (pR - pL + uL * aL - uR * aR) / (aL - aR)
    if sS >= 0 {
        let k = aL / (sL - sS)
        let q2 = k * (eL / rL + (sS - uL) * (sS + pL / aL))
        return (rL * uL + sL * (k - rL), rL * uL * uL + pL + sL * (k * sS - rL * uL), (eL + pL) * uL + sL * (q2 - eL))
    } else {
        let k = aR / (sR - sS)
        let q2 = k * (eR / rR + (sS - uR) * (sS + pR / aR))
        return (rR * uR + sR * (k - rR), rR * uR * uR + pR + sR * (k * sS - rR * uR), (eR + pR) * uR + sR * (q2 - eR))
    }
}

enum CouplingScheme { case traditional, impedance }

/// One coupled step: wall pressure from current gas and wall speed, solid sub-steps, then the gas.
/// `lockToSolid` forces the gas to the solid's own step (for comparison runs). Returns dt used.
@discardableResult
func coupledStep(_ gas: GasColumn, _ bar: ElasticBar, scheme: CouplingScheme = .impedance,
                 lockToSolid: Bool = false, maxDt: Double = .infinity) -> Double {
    if gas.broken { return 0 }
    var dt = min(gas.maxDt(), maxDt)
    if lockToSolid { dt = min(dt, bar.maxDt) }
    let ws = gas.wallState
    guard ws.rho > 0, ws.p > 0, ws.u.isFinite, dt.isFinite, dt > 0 else { gas.broken = true; return 0 }
    let vW = scheme == .impedance ? bar.lastHalfV0 : bar.frontV
    let pz = pistonPressure(ws, wallU: vW, gamma: gas.gamma)
    if pz.p == 0 { gas.vacuumEvents += 1 }
    let r = scheme == .impedance
        ? bar.advance(dt, pA: pz.p + pz.z * vW, zg: pz.z)
        : bar.advance(dt, pA: pz.p, zg: 0)
    gas.step(dt, impulse: r.impulse, work: r.work, wallDisp: r.disp)
    return dt
}
