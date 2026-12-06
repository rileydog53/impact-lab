import Foundation

// Compressible Euler equations for an ideal gas on a uniform 2D Cartesian grid.
//
// Method (stated so the report can quote it):
// - Finite volume, conserved variables (density, x-momentum, y-momentum, total energy) per unit depth.
// - MUSCL-Hancock (Toro, "Riemann Solvers and Numerical Methods for Fluid Dynamics", ch. 14):
//   piecewise-linear reconstruction of the PRIMITIVE variables (density, normal velocity,
//   tangential velocity, pressure) with the van Leer slope limiter, then a half-step
//   predictor in primitive form.
// - HLLC flux (Toro, Spruce & Speares 1994, Shock Waves 4, 25-34) with Einfeldt (Roe-average)
//   wave-speed estimates for S_L and S_R and the standard S* formula.
// - 2D by dimensional splitting: each step is an x-sweep then a y-sweep with the same dt,
//   and the order alternates every step (XY, YX, XY, ...). Each sweep is conservative.
// - Time step dt = CFL * min(dx / max(|u|+c), dy / max(|v|+c)), CFL = 0.8 by default.
// - Positivity guard: (1) if a reconstructed or half-step state has density or pressure at or
//   below the floor, that cell drops to first order (zero slope) for this sweep;
//   (2) if a cell's density or pressure after the update is still at or below the floor, it is
//   clamped to the floor. Both events are counted and printed by every test.
// - Boundaries: reflecting wall (mirror state, normal velocity negated; the wall face carries
//   exactly zero mass, energy and tangential-momentum flux) or outflow (zero gradient copy).

enum Boundary { case wall, outflow }

struct Totals {
    var mass = 0.0, momX = 0.0, momY = 0.0, energy = 0.0
}

@inline(__always) func vanLeer(_ a: Double, _ b: Double) -> Double {
    let ab = a * b
    return ab > 0 ? 2 * ab / (a + b) : 0
}

final class Euler2D {
    let nx: Int, ny: Int
    let dx: Double, dy: Double
    let gamma: Double
    var cfl = 0.8
    var bcLeft = Boundary.outflow, bcRight = Boundary.outflow
    var bcBottom = Boundary.outflow, bcTop = Boundary.outflow
    let rhoFloor = 1e-10, pFloor = 1e-10

    // Conserved fields, row-major, index = i + nx * j. Interior cells only.
    let rho: UnsafeMutablePointer<Double>
    let mx: UnsafeMutablePointer<Double>
    let my: UnsafeMutablePointer<Double>
    let en: UnsafeMutablePointer<Double>

    var time = 0.0
    var steps = 0
    var slopeFallbacks = 0     // positivity guard (1)
    var floorClamps = 0        // positivity guard (2)

    // Line work buffers (n + 4 with 2 ghost cells each side).
    private let cap: Int
    private let lr, lu, lv, lp: UnsafeMutablePointer<Double>          // primitive line
    private let wLr, wLu, wLv, wLp: UnsafeMutablePointer<Double>      // left-face (minus) state of each cell
    private let wRr, wRu, wRv, wRp: UnsafeMutablePointer<Double>      // right-face (plus) state of each cell
    private let f0, f1, f2, f3: UnsafeMutablePointer<Double>          // face fluxes
    private let cr, cn, ct, ce: UnsafeMutablePointer<Double>          // conserved line

    init(nx: Int, ny: Int, dx: Double, dy: Double, gamma: Double = 1.4) {
        self.nx = nx; self.ny = ny; self.dx = dx; self.dy = dy; self.gamma = gamma
        let n = nx * ny
        rho = .allocate(capacity: n); mx = .allocate(capacity: n)
        my = .allocate(capacity: n); en = .allocate(capacity: n)
        rho.initialize(repeating: 0, count: n); mx.initialize(repeating: 0, count: n)
        my.initialize(repeating: 0, count: n); en.initialize(repeating: 0, count: n)
        let lineCap = max(nx, ny) + 4
        cap = lineCap
        let buf = { () -> UnsafeMutablePointer<Double> in
            let p = UnsafeMutablePointer<Double>.allocate(capacity: lineCap)
            p.initialize(repeating: 0, count: lineCap)
            return p
        }
        lr = buf(); lu = buf(); lv = buf(); lp = buf()
        wLr = buf(); wLu = buf(); wLv = buf(); wLp = buf()
        wRr = buf(); wRu = buf(); wRv = buf(); wRp = buf()
        f0 = buf(); f1 = buf(); f2 = buf(); f3 = buf()
        cr = buf(); cn = buf(); ct = buf(); ce = buf()
    }

    deinit {
        for p in [rho, mx, my, en, lr, lu, lv, lp, wLr, wLu, wLv, wLp, wRr, wRu, wRv, wRp,
                  f0, f1, f2, f3, cr, cn, ct, ce] { p.deallocate() }
    }

    func setAllBoundaries(_ b: Boundary) { bcLeft = b; bcRight = b; bcBottom = b; bcTop = b }

    /// Set one cell from primitive variables.
    func setPrimitive(_ i: Int, _ j: Int, rho r: Double, u: Double, v: Double, p: Double) {
        let k = i + nx * j
        rho[k] = r; mx[k] = r * u; my[k] = r * v
        en[k] = p / (gamma - 1) + 0.5 * r * (u * u + v * v)
    }

    /// Set one cell from conserved variables (used for sub-cell averaged initial data).
    func setConserved(_ i: Int, _ j: Int, rho r: Double, mx a: Double, my b: Double, e: Double) {
        let k = i + nx * j
        rho[k] = r; mx[k] = a; my[k] = b; en[k] = e
    }

    @inline(__always) func pressure(_ k: Int) -> Double {
        let r = rho[k]
        return (gamma - 1) * (en[k] - 0.5 * (mx[k] * mx[k] + my[k] * my[k]) / r)
    }

    func totals() -> Totals {
        var t = Totals()
        let n = nx * ny
        for k in 0..<n { t.mass += rho[k]; t.momX += mx[k]; t.momY += my[k]; t.energy += en[k] }
        let a = dx * dy
        t.mass *= a; t.momX *= a; t.momY *= a; t.energy *= a
        return t
    }

    func hasNaN() -> Bool {
        for k in 0..<(nx * ny) where !(rho[k].isFinite && en[k].isFinite && mx[k].isFinite && my[k].isFinite) {
            return true
        }
        return false
    }

    func maxStableDt() -> Double {
        var sx = 1e-300, sy = 1e-300
        for k in 0..<(nx * ny) {
            let r = rho[k], u = mx[k] / r, v = my[k] / r
            let p = max((gamma - 1) * (en[k] - 0.5 * r * (u * u + v * v)), pFloor)
            let c = (gamma * p / r).squareRoot()
            sx = max(sx, abs(u) + c); sy = max(sy, abs(v) + c)
        }
        var dt = dx / sx
        if ny > 1 { dt = min(dt, dy / sy) }
        return cfl * dt
    }

    /// One time step of size dt (caller chooses dt, normally maxStableDt()).
    func step(_ dt: Double) {
        if ny == 1 {
            sweepX(dt)
        } else if steps % 2 == 0 {
            sweepX(dt); sweepY(dt)
        } else {
            sweepY(dt); sweepX(dt)
        }
        time += dt
        steps += 1
    }

    /// Advance to exactly tEnd. Returns number of steps taken.
    @discardableResult
    func run(to tEnd: Double, maxSteps: Int = Int.max) -> Int {
        var n = 0
        while time < tEnd - 1e-14 * max(1, tEnd) && n < maxSteps {
            var dt = maxStableDt()
            if time + dt > tEnd { dt = tEnd - time }
            step(dt)
            n += 1
        }
        return n
    }

    // MARK: sweeps

    private func sweepX(_ dt: Double) {
        for j in 0..<ny {
            let base = nx * j
            for i in 0..<nx {
                let k = base + i
                cr[i + 2] = rho[k]; cn[i + 2] = mx[k]; ct[i + 2] = my[k]; ce[i + 2] = en[k]
            }
            sweepLine(n: nx, dt: dt, h: dx, lo: bcLeft, hi: bcRight)
            for i in 0..<nx {
                let k = base + i
                rho[k] = cr[i + 2]; mx[k] = cn[i + 2]; my[k] = ct[i + 2]; en[k] = ce[i + 2]
            }
        }
    }

    private func sweepY(_ dt: Double) {
        for i in 0..<nx {
            for j in 0..<ny {
                let k = i + nx * j
                cr[j + 2] = rho[k]; cn[j + 2] = my[k]; ct[j + 2] = mx[k]; ce[j + 2] = en[k]
            }
            sweepLine(n: ny, dt: dt, h: dy, lo: bcBottom, hi: bcTop)
            for j in 0..<ny {
                let k = i + nx * j
                rho[k] = cr[j + 2]; my[k] = cn[j + 2]; mx[k] = ct[j + 2]; en[k] = ce[j + 2]
            }
        }
    }

    /// 1D MUSCL-Hancock + HLLC update of one grid line held in cr/cn/ct/ce[2 ..< n+2].
    /// "n" = normal momentum, "t" = tangential momentum (passively advected).
    private func sweepLine(n: Int, dt: Double, h: Double, lo: Boundary, hi: Boundary) {
        let g = gamma
        let gm1 = g - 1
        // Conserved -> primitive for interior cells.
        for c in 2..<(n + 2) {
            let r = cr[c], u = cn[c] / r, v = ct[c] / r
            lr[c] = r; lu[c] = u; lv[c] = v
            lp[c] = gm1 * (ce[c] - 0.5 * r * (u * u + v * v))
        }
        // Ghost cells (2 each side).
        for k in 0..<2 {
            let gl = 1 - k, il = 2 + k          // ghost 1 mirrors cell 2, ghost 0 mirrors cell 3
            let gh = n + 2 + k, ih = n + 1 - k  // ghost n+2 mirrors n+1, ghost n+3 mirrors n
            switch lo {
            case .wall:    lr[gl] = lr[il]; lu[gl] = -lu[il]; lv[gl] = lv[il]; lp[gl] = lp[il]
            case .outflow: lr[gl] = lr[2];  lu[gl] = lu[2];   lv[gl] = lv[2];  lp[gl] = lp[2]
            }
            switch hi {
            case .wall:    lr[gh] = lr[ih]; lu[gh] = -lu[ih]; lv[gh] = lv[ih]; lp[gh] = lp[ih]
            case .outflow: lr[gh] = lr[n + 1]; lu[gh] = lu[n + 1]; lv[gh] = lv[n + 1]; lp[gh] = lp[n + 1]
            }
        }
        // Reconstruction + half-step predictor for cells 1 ... n+2.
        let half = 0.5 * dt / h
        for c in 1..<(n + 3) {
            let r = lr[c], u = lu[c], v = lv[c], p = lp[c]
            var dr = vanLeer(r - lr[c - 1], lr[c + 1] - r)
            var du = vanLeer(u - lu[c - 1], lu[c + 1] - u)
            var dv = vanLeer(v - lv[c - 1], lv[c + 1] - v)
            var dp = vanLeer(p - lp[c - 1], lp[c + 1] - p)
            // Half-step change in primitive form: A(W) * dW.
            var er = u * dr + r * du
            var eu = u * du + dp / r
            var ev = u * dv
            var ep = g * p * du + u * dp
            var mr = r - 0.5 * dr - half * er, mp = p - 0.5 * dp - half * ep
            var pr = r + 0.5 * dr - half * er, pp = p + 0.5 * dp - half * ep
            if mr <= rhoFloor || pr <= rhoFloor || mp <= pFloor || pp <= pFloor {
                slopeFallbacks += 1
                dr = 0; du = 0; dv = 0; dp = 0; er = 0; eu = 0; ev = 0; ep = 0
                mr = r; pr = r; mp = p; pp = p
            }
            wLr[c] = mr; wLu[c] = u - 0.5 * du - half * eu; wLv[c] = v - 0.5 * dv - half * ev; wLp[c] = mp
            wRr[c] = pr; wRu[c] = u + 0.5 * du - half * eu; wRv[c] = v + 0.5 * dv - half * ev; wRp[c] = pp
        }
        // Fluxes at faces c+1/2 for c = 1 ... n+1 (face between cell c and c+1), stored at index c.
        for c in 1..<(n + 2) {
            hllc(wRr[c], wRu[c], wRv[c], wRp[c], wLr[c + 1], wLu[c + 1], wLv[c + 1], wLp[c + 1], at: c)
        }
        // Rigid wall faces: exactly zero mass, tangential momentum and energy flux.
        if lo == .wall { f0[1] = 0; f2[1] = 0; f3[1] = 0 }
        if hi == .wall { f0[n + 1] = 0; f2[n + 1] = 0; f3[n + 1] = 0 }
        // Conservative update of interior cells 2 ... n+1.
        let s = dt / h
        for c in 2..<(n + 2) {
            var r = cr[c] - s * (f0[c] - f0[c - 1])
            let a = cn[c] - s * (f1[c] - f1[c - 1])
            let b = ct[c] - s * (f2[c] - f2[c - 1])
            var e = ce[c] - s * (f3[c] - f3[c - 1])
            if r <= rhoFloor {
                floorClamps += 1
                r = rhoFloor
            }
            let kin = 0.5 * (a * a + b * b) / r
            if gm1 * (e - kin) <= pFloor {
                floorClamps += 1
                e = kin + pFloor / gm1
            }
            cr[c] = r; cn[c] = a; ct[c] = b; ce[c] = e
        }
    }

    /// HLLC flux (Toro, Spruce & Speares 1994) with Einfeldt / Roe-average wave speeds.
    @inline(__always)
    private func hllc(_ rL: Double, _ uL: Double, _ vL: Double, _ pL: Double,
                      _ rR: Double, _ uR: Double, _ vR: Double, _ pR: Double, at c: Int) {
        let g = gamma, gm1 = g - 1
        let eL = pL / gm1 + 0.5 * rL * (uL * uL + vL * vL)
        let eR = pR / gm1 + 0.5 * rR * (uR * uR + vR * vR)
        let cL = (g * pL / rL).squareRoot(), cR = (g * pR / rR).squareRoot()
        let sqL = rL.squareRoot(), sqR = rR.squareRoot(), inv = 1 / (sqL + sqR)
        let uT = (sqL * uL + sqR * uR) * inv
        let vT = (sqL * vL + sqR * vR) * inv
        let hT = (sqL * (eL + pL) / rL + sqR * (eR + pR) / rR) * inv
        let cT = max(gm1 * (hT - 0.5 * (uT * uT + vT * vT)), 1e-300).squareRoot()
        let sL = min(uL - cL, uT - cT)
        let sR = max(uR + cR, uT + cT)
        if sL >= 0 {
            f0[c] = rL * uL; f1[c] = rL * uL * uL + pL; f2[c] = rL * uL * vL; f3[c] = (eL + pL) * uL
            return
        }
        if sR <= 0 {
            f0[c] = rR * uR; f1[c] = rR * uR * uR + pR; f2[c] = rR * uR * vR; f3[c] = (eR + pR) * uR
            return
        }
        let aL = rL * (sL - uL), aR = rR * (sR - uR)
        let sStar = (pR - pL + uL * aL - uR * aR) / (aL - aR)
        if sStar >= 0 {
            let k = aL / (sL - sStar)
            let us0 = k, us1 = k * sStar, us2 = k * vL
            let us3 = k * (eL / rL + (sStar - uL) * (sStar + pL / aL))
            f0[c] = rL * uL + sL * (us0 - rL)
            f1[c] = rL * uL * uL + pL + sL * (us1 - rL * uL)
            f2[c] = rL * uL * vL + sL * (us2 - rL * vL)
            f3[c] = (eL + pL) * uL + sL * (us3 - eL)
        } else {
            let k = aR / (sR - sStar)
            let us0 = k, us1 = k * sStar, us2 = k * vR
            let us3 = k * (eR / rR + (sStar - uR) * (sStar + pR / aR))
            f0[c] = rR * uR + sR * (us0 - rR)
            f1[c] = rR * uR * uR + pR + sR * (us1 - rR * uR)
            f2[c] = rR * uR * vR + sR * (us2 - rR * vR)
            f3[c] = (eR + pR) * uR + sR * (us3 - eR)
        }
    }
}
