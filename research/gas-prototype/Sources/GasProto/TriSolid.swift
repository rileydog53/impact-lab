import Foundation

// Stage 4 of the coupling plan (COUPLING.md): a standalone deforming triangle solid, plane strain.
//
// This is a small solver written for the prototype, not the app's solver (using the app's solver behind an
// adapter would need Joey's approval). It is the textbook explicit scheme:
// - three-node constant-strain triangles, lumped masses, central-difference (leapfrog) time steps;
// - meshes are quads cut into four triangles by both diagonals ("crossed triangles", Nagtegaal, Parks and
//   Rice 1974), which keeps plain triangles from locking up in plastic flow, where volume can't change;
// - stresses updated from the rate of deformation, turned with the element's spin (Jaumann rate), so large
//   motions and rotations are handled;
// - von Mises plasticity by radial return, with any hardening curve.
// The thickness out of the plane is 1 (every force and mass is per unit depth).

struct SolidMaterial {
    let rho: Double, E: Double, nu: Double
    /// Flow stress (Pa) and its slope as functions of equivalent plastic strain. nil = elastic only.
    let flow: ((Double) -> (Double, Double))?
    var lambda: Double { E * nu / ((1 + nu) * (1 - 2 * nu)) }
    var mu: Double { E / (2 * (1 + nu)) }
    /// Plane-strain wave speed (dilatational), sets the solid's time step.
    var waveSpeed: Double { ((lambda + 2 * mu) / rho).squareRoot() }
}

final class TriSolid {
    var x: [Double], y: [Double]
    let x0: [Double], y0: [Double]
    var vx: [Double], vy: [Double]
    var mass: [Double]
    let tri: [(Int, Int, Int)]
    var sxx: [Double], syy: [Double], sxy: [Double], szz: [Double], epsP: [Double]
    let mat: SolidMaterial
    /// External nodal force, set by the caller and held constant over a step (per unit depth).
    var fx: [Double], fy: [Double]
    /// Mass-proportional damping rate (1/s); 0 = none.
    var damping = 0.0
    /// Boundary loops as node indices, each traversed with the solid on its left
    /// (outer boundaries counter-clockwise, holes clockwise).
    var loops: [[Int]] = []
    var time = 0.0, steps = 0
    // Ledger (per unit depth): work by the external forces, work absorbed by the stresses, plastic part of
    // it, and work removed by damping.
    var externalWork = 0.0, internalWork = 0.0, plasticWork = 0.0, dampingWork = 0.0
    var broken = false
    /// Node pairs held together (stage 5 crack seam before it tears). Each pair must start at the same
    /// place with the same speed; then they stay exactly together.
    var ties: [(Int, Int)] = []

    private var gx: [Double], gy: [Double]

    init(x: [Double], y: [Double], tri: [(Int, Int, Int)], mat: SolidMaterial) {
        self.x = x; self.y = y; x0 = x; y0 = y
        let n = x.count
        vx = .init(repeating: 0, count: n); vy = vx; mass = vx; fx = vx; fy = vx; gx = vx; gy = vx
        self.mat = mat
        // Orient every triangle counter-clockwise.
        var t2: [(Int, Int, Int)] = []
        for (a, b, c) in tri {
            let ar = (x[b] - x[a]) * (y[c] - y[a]) - (x[c] - x[a]) * (y[b] - y[a])
            t2.append(ar > 0 ? (a, b, c) : (a, c, b))
        }
        self.tri = t2
        let m = t2.count
        sxx = .init(repeating: 0, count: m); syy = sxx; sxy = sxx; szz = sxx; epsP = sxx
        for (a, b, c) in t2 {
            let ar = 0.5 * abs((x[b] - x[a]) * (y[c] - y[a]) - (x[c] - x[a]) * (y[b] - y[a]))
            let w = mat.rho * ar / 3
            mass[a] += w; mass[b] += w; mass[c] += w
        }
    }

    /// Largest stable step (CFL 0.8 on the smallest triangle height).
    func stableDt() -> Double {
        var hmin = Double.infinity
        for (a, b, c) in tri {
            let ar2 = (x[b] - x[a]) * (y[c] - y[a]) - (x[c] - x[a]) * (y[b] - y[a])
            let e1 = hypot(x[b] - x[a], y[b] - y[a]), e2 = hypot(x[c] - x[b], y[c] - y[b]), e3 = hypot(x[a] - x[c], y[a] - y[c])
            hmin = min(hmin, ar2 / max(e1, e2, e3))
        }
        return 0.8 * hmin / mat.waveSpeed
    }

    var kineticEnergy: Double {
        var k = 0.0
        for i in 0..<x.count { k += 0.5 * mass[i] * (vx[i] * vx[i] + vy[i] * vy[i]) }
        return k
    }

    /// One leapfrog step: forces from the current stresses and shape, new half-step speeds and positions,
    /// then stresses updated from the deformation rate at the mid-step shape.
    func step(_ dt: Double) {
        if broken { return }
        let n = x.count
        for i in 0..<n { gx[i] = fx[i]; gy[i] = fy[i] }
        for (t, (a, b, c)) in tri.enumerated() {
            let xa = x[a], ya = y[a], xb = x[b], yb = y[b], xc = x[c], yc = y[c]
            // Force on node i = -A * (B_i^T sigma), with A * dN/dx = (y_j - y_k) / 2, A * dN/dy = (x_k - x_j) / 2.
            let bxa = 0.5 * (yb - yc), bya = 0.5 * (xc - xb)
            let bxb = 0.5 * (yc - ya), byb = 0.5 * (xa - xc)
            let bxc = 0.5 * (ya - yb), byc = 0.5 * (xb - xa)
            let s1 = sxx[t], s2 = syy[t], s3 = sxy[t]
            gx[a] -= s1 * bxa + s3 * bya; gy[a] -= s3 * bxa + s2 * bya
            gx[b] -= s1 * bxb + s3 * byb; gy[b] -= s3 * bxb + s2 * byb
            gx[c] -= s1 * bxc + s3 * byc; gy[c] -= s3 * bxc + s2 * byc
        }
        let cd = 0.5 * damping * dt
        var ox = x, oy = y
        // New half-step speeds. Tied pairs (a crack seam not yet released, stage 5) move as one node: they
        // share the momentum-weighted speed, which is the same as summing their forces and masses.
        var nvxs = vx, nvys = vy
        for i in 0..<n {
            // Damping is centred in time: v+ = ((1 - c dt/2) v- + dt f/m) / (1 + c dt/2).
            nvxs[i] = ((1 - cd) * vx[i] + dt * gx[i] / mass[i]) / (1 + cd)
            nvys[i] = ((1 - cd) * vy[i] + dt * gy[i] / mass[i]) / (1 + cd)
        }
        for (a, b) in ties {
            let m = mass[a] + mass[b]
            let ux = (mass[a] * nvxs[a] + mass[b] * nvxs[b]) / m, uy = (mass[a] * nvys[a] + mass[b] * nvys[b]) / m
            nvxs[a] = ux; nvxs[b] = ux; nvys[a] = uy; nvys[b] = uy
        }
        for i in 0..<n {
            let nvx = nvxs[i], nvy = nvys[i]
            if damping > 0 {
                let ax = 0.5 * (vx[i] + nvx), ay = 0.5 * (vy[i] + nvy)
                dampingWork += damping * mass[i] * (ax * ax + ay * ay) * dt
            }
            vx[i] = nvx; vy[i] = nvy
            x[i] += dt * nvx; y[i] += dt * nvy
            externalWork += fx[i] * (x[i] - ox[i]) + fy[i] * (y[i] - oy[i])
        }
        // Mid-step shape for the deformation rate.
        for i in 0..<n { ox[i] = 0.5 * (ox[i] + x[i]); oy[i] = 0.5 * (oy[i] + y[i]) }
        let lam = mat.lambda, mu = mat.mu
        for (t, (a, b, c)) in tri.enumerated() {
            let xa = ox[a], ya = oy[a], xb = ox[b], yb = oy[b], xc = ox[c], yc = oy[c]
            let ar2 = (xb - xa) * (yc - ya) - (xc - xa) * (yb - ya)
            if !(ar2 > 0) { broken = true; return }
            let inv = 1 / ar2
            let dxa = (yb - yc) * inv, dya = (xc - xb) * inv
            let dxb = (yc - ya) * inv, dyb = (xa - xc) * inv
            let dxc = (ya - yb) * inv, dyc = (xb - xa) * inv
            let lxx = vx[a] * dxa + vx[b] * dxb + vx[c] * dxc
            let lxy = vx[a] * dya + vx[b] * dyb + vx[c] * dyc
            let lyx = vy[a] * dxa + vy[b] * dxb + vy[c] * dxc
            let lyy = vy[a] * dya + vy[b] * dyb + vy[c] * dyc
            let dxy = 0.5 * (lxy + lyx), w = 0.5 * (lxy - lyx)
            var s1 = sxx[t], s2 = syy[t], s3 = sxy[t], s4 = szz[t]
            // Jaumann rotation.
            let r1 = 2 * w * s3 * dt, r3 = w * (s2 - s1) * dt
            s1 += r1; s2 -= r1; s3 += r3
            let rot1 = s1, rot2 = s2, rot3 = s3, rot4 = s4
            // Elastic trial.
            let tr = (lxx + lyy) * dt
            s1 += lam * tr + 2 * mu * lxx * dt
            s2 += lam * tr + 2 * mu * lyy * dt
            s4 += lam * tr
            s3 += 2 * mu * dxy * dt
            // Radial return.
            if let flow = mat.flow {
                let pm = (s1 + s2 + s4) / 3
                let d1 = s1 - pm, d2 = s2 - pm, d4 = s4 - pm
                let q = (1.5 * (d1 * d1 + d2 * d2 + d4 * d4 + 2 * s3 * s3)).squareRoot()
                let ep = epsP[t]
                if q > flow(ep).0 {
                    var dg = 0.0
                    for _ in 0..<30 {
                        let (sy, hh) = flow(ep + dg)
                        let f = q - 3 * mu * dg - sy
                        let step = f / (3 * mu + hh)
                        dg += step
                        if abs(step) < 1e-14 * (1 + dg) { break }
                    }
                    let k = (q - 3 * mu * dg) / q
                    s1 = pm + k * d1; s2 = pm + k * d2; s4 = pm + k * d4; s3 *= k
                    epsP[t] = ep + dg
                    plasticWork += (q - 3 * mu * dg) * dg * 0.5 * ar2
                }
            }
            // Stress power with the mid-step stress (average of the turned old stress and the new one).
            internalWork += 0.5 * ar2 * dt * (0.5 * (rot1 + s1) * lxx + 0.5 * (rot2 + s2) * lyy + (rot3 + s3) * dxy)
            _ = rot4
            sxx[t] = s1; syy[t] = s2; sxy[t] = s3; szz[t] = s4
        }
        time += dt; steps += 1
        if !(x[0].isFinite && vx[0].isFinite) { broken = true }
    }

    /// Set fx, fy to a uniform follower pressure p on boundary loop `l` (pushing into the solid).
    func addPressure(loop l: Int, p: Double) {
        let lp = loops[l]
        for e in 0..<lp.count {
            let a = lp[e], b = lp[(e + 1) % lp.count]
            // Solid on the left of a -> b, so (-dy, dx) points into the solid, with length |ab|.
            let nx = -(y[b] - y[a]), ny = x[b] - x[a]
            fx[a] += 0.5 * p * nx; fy[a] += 0.5 * p * ny
            fx[b] += 0.5 * p * nx; fy[b] += 0.5 * p * ny
        }
    }

    func clearForces() { for i in 0..<x.count { fx[i] = 0; fy[i] = 0 } }

    /// Area enclosed by loop l, positive (shoelace, sign taken off).
    func loopArea(_ l: Int) -> Double {
        let lp = loops[l]
        var a = 0.0
        for e in 0..<lp.count {
            let p = lp[e], q = lp[(e + 1) % lp.count]
            a += x[p] * y[q] - x[q] * y[p]
        }
        return abs(0.5 * a)
    }

    /// Mean distance of loop l's nodes from (cx, cy).
    func loopRadius(_ l: Int, cx: Double, cy: Double) -> Double {
        let lp = loops[l]
        return lp.reduce(0.0) { $0 + hypot(x[$1] - cx, y[$1] - cy) } / Double(lp.count)
    }

    /// A ring (annulus) centred at (cx, cy): nr quads through the wall, nt around, each quad cut into four
    /// triangles by its diagonals. Loop 0 is the outer edge (counter-clockwise), loop 1 the inner (clockwise).
    static func ring(cx: Double, cy: Double, ri: Double, ro: Double, nr: Int, nt: Int, mat: SolidMaterial) -> TriSolid {
        var x: [Double] = [], y: [Double] = []
        for k in 0...nr {
            let r = ri + (ro - ri) * Double(k) / Double(nr)
            for i in 0..<nt {
                let th = 2 * Double.pi * Double(i) / Double(nt)
                x.append(cx + r * cos(th)); y.append(cy + r * sin(th))
            }
        }
        func c(_ i: Int, _ k: Int) -> Int { k * nt + (i % nt) }
        var tris: [(Int, Int, Int)] = []
        for k in 0..<nr {
            for i in 0..<nt {
                let a = c(i, k), b = c(i + 1, k), cc = c(i + 1, k + 1), d = c(i, k + 1)
                // Centre node at the quad's centre in polar terms (keeps it inside the curved quad).
                let r = ri + (ro - ri) * (Double(k) + 0.5) / Double(nr)
                let th = 2 * Double.pi * (Double(i) + 0.5) / Double(nt)
                let m = x.count
                x.append(cx + r * cos(th)); y.append(cy + r * sin(th))
                tris += [(a, b, m), (b, cc, m), (cc, d, m), (d, a, m)]
            }
        }
        let s = TriSolid(x: x, y: y, tri: tris, mat: mat)
        s.loops = [(0..<nt).map { c($0, nr) }, (0..<nt).reversed().map { c($0, 0) }]
        return s
    }
}

/// Stage 5: a ring with a crack seam along the radial line at angle 0. The quads just below the line
/// (the last column) use their own copies of the seam nodes, so the ring can split there. Returns the solid
/// (loops as for an unbroken ring, through the original seam nodes, and the seam copies tied to them), the
/// seam pairs (original, copy) from the bore (k = 0) to the outside (k = nr), the outline to use once the
/// crack is open (one loop, solid on the left) and the mid-wall polygon (to tell inside gas from outside).
func crackedRing(cx: Double, cy: Double, ri: Double, ro: Double, nr: Int, nt: Int, mat: SolidMaterial)
    -> (solid: TriSolid, pairs: [(Int, Int)], openLoop: [Int], midWall: [Int]) {
    var x: [Double] = [], y: [Double] = []
    for k in 0...nr {
        let r = ri + (ro - ri) * Double(k) / Double(nr)
        for i in 0..<nt {
            let th = 2 * Double.pi * Double(i) / Double(nt)
            x.append(cx + r * cos(th)); y.append(cy + r * sin(th))
        }
    }
    func c(_ i: Int, _ k: Int) -> Int { k * nt + (i % nt) }
    // Copies of the seam nodes (i = 0), used by the last column of quads.
    var copy: [Int] = []
    for k in 0...nr { copy.append(x.count); x.append(x[c(0, k)]); y.append(y[c(0, k)]) }
    var tris: [(Int, Int, Int)] = []
    for k in 0..<nr {
        for i in 0..<nt {
            let last = i == nt - 1
            let a = c(i, k), b = last ? copy[k] : c(i + 1, k), cc = last ? copy[k + 1] : c(i + 1, k + 1), d = c(i, k + 1)
            let r = ri + (ro - ri) * (Double(k) + 0.5) / Double(nr)
            let th = 2 * Double.pi * (Double(i) + 0.5) / Double(nt)
            let m = x.count
            x.append(cx + r * cos(th)); y.append(cy + r * sin(th))
            tris += [(a, b, m), (b, cc, m), (cc, d, m), (d, a, m)]
        }
    }
    let s = TriSolid(x: x, y: y, tri: tris, mat: mat)
    s.loops = [(0..<nt).map { c($0, nr) }, (0..<nt).reversed().map { c($0, 0) }]
    let pairs = (0...nr).map { (c(0, $0), copy[$0]) }
    s.ties = pairs
    // Open outline: outside counter-clockwise from the original seam's outer corner to the copy's outer
    // corner, down the copy face to the bore, the bore clockwise back to the original's bore corner, then
    // up the original face.
    var open: [Int] = (0..<nt).map { c($0, nr) }
    open += (0...nr).reversed().map { copy[$0] }
    open += (1..<nt).reversed().map { c($0, 0) }
    open += (0..<nr).map { c(0, $0) }
    let mid = (0..<nt).map { c($0, nr / 2) }
    return (s, pairs, open, mid)
}

/// Power-law hardening fitted the way Zhu (2025) states it: flow stress K (eps0 + epsP)^n, with
/// K = UTS (e/n)^n (the true stress at the engineering UTS) and eps0 set so that the curve starts at the
/// yield strength.
func powerLawFlow(yield ys: Double, uts: Double, n: Double) -> (Double) -> (Double, Double) {
    let k = uts * pow(M_E / n, n)
    let e0 = pow(ys / k, 1 / n)
    return { ep in
        let s = k * pow(e0 + ep, n)
        return (s, n * s / (e0 + ep))
    }
}
