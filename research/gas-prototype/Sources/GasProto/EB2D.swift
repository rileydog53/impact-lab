import Foundation

// Stage 2 of the coupling plan (COUPLING.md): 2D gas flowing around FIXED solid shapes that are cut
// into the Cartesian grid ("embedded boundary" or cut-cell method). Research prototype only.
//
// Method (stated so the report can quote it):
// - Geometry: solids are convex polygons (assumed not to overlap). For every cell the exact fluid
//   volume fraction kappa (0 = covered, 1 = full) is found by clipping the cell rectangle against each
//   polygon (Sutherland-Hodgman) and taking the area; every cell face gets an exact aperture alpha
//   (open fraction of the face) by clipping the face segment. Values within 1e-12 of 0 or 1 snap.
// - Unknowns: cell averages over the FLUID part of the cell. The conserved amount in a cell is
//   kappa * U * dx * dy.
// - Update: same split MUSCL-Hancock + HLLC sweeps as Euler2D (XY then YX alternating). Each face flux
//   is multiplied by its aperture. A cut cell also feels the wall: by the divergence theorem the wall
//   piece inside a cell has outward (fluid-to-solid) normal vector
//   W = ((alphaLeft - alphaRight) dy, (alphaBottom - alphaTop) dx),
//   so in the x-sweep the cell's x-momentum gets -dt/dx * pWall * (alphaLeft - alphaRight), and the
//   same in y. Mass and energy get nothing from a fixed wall. Uniform gas at rest therefore stays
//   exactly at rest next to any wall shape.
// - Wall pressure pWall: exact 1D piston (reflection) problem against a wall at rest
//   (pistonPressure from Coupled1D.swift), solved separately in each sweep for the sweep-direction
//   velocity toward the wall piece's projection. Each split sweep is then a consistent 1D problem with
//   a wall of area |alphaLeft - alphaRight|. Using the full normal speed u.n in both sweeps (first
//   version) over-pushed: 1.7% low plateau pressure at a 30-degree wall. See STAGE2.md.
// - Slopes are set to zero in a cell if it or either in-line neighbour is not full (first order at the
//   wall, second order away from it).
// - Small cells: every cell with 0 < kappa < 0.5 is linked to its fullest neighbour (8 around it);
//   linked cells form groups (union-find), and a group whose total kappa is still below 0.5 links again.
//   After each sweep every group gets the single average state of all its conserved amounts. This is
//   exactly conservative (it only moves amounts inside the group) and removes the 1/kappa blow-up.
// - Time step: dt = CFL * (usual Cartesian limit) / G, where G >= 1 is a geometric factor: for every
//   group (or ungrouped cell) and direction, (sum of apertures of its outside faces) / (2 * total kappa).
//   G = 1 on a grid with no solids.
// - Positivity guard as in Euler2D (zero-slope fallback, then floor clamp), both counted. A floor clamp
//   breaks exact conservation, so tests require zero clamps.
// - Outer boundaries: rigid wall, zero-gradient outflow, or "exact": ghost cells filled from a supplied
//   exact solution (used only to check the interior scheme against a known answer).

struct Pt { var x: Double, y: Double }

/// Convex polygon, vertices counter-clockwise.
struct ConvexPolygon {
    var v: [Pt]

    /// Signed area (positive for counter-clockwise).
    static func area(_ p: [Pt]) -> Double {
        var a = 0.0
        for i in 0..<p.count {
            let q = p[i], r = p[(i + 1) % p.count]
            a += q.x * r.y - r.x * q.y
        }
        return 0.5 * a
    }

    /// Area of (rectangle [x0,x1] x [y0,y1]) intersected with this polygon.
    /// Works in coordinates relative to the cell corner (x0, y0) so the round-off is relative to the
    /// cell size, not to the distance from the origin; a cell wholly inside returns its exact area.
    func clipArea(x0: Double, y0: Double, x1: Double, y1: Double) -> Double {
        let w = x1 - x0, hgt = y1 - y0
        let loc = v.map { Pt(x: $0.x - x0, y: $0.y - y0) }
        var poly = [Pt(x: 0, y: 0), Pt(x: w, y: 0), Pt(x: w, y: hgt), Pt(x: 0, y: hgt)]
        var allInside = true
        for e in 0..<loc.count {
            let a = loc[e], b = loc[(e + 1) % loc.count]
            let ex = b.x - a.x, ey = b.y - a.y
            for p in poly where ex * (p.y - a.y) - ey * (p.x - a.x) < 0 { allInside = false }
        }
        if allInside { return w * hgt }
        for e in 0..<loc.count {
            let a = loc[e], b = loc[(e + 1) % loc.count]
            let ex = b.x - a.x, ey = b.y - a.y
            @inline(__always) func side(_ p: Pt) -> Double { ex * (p.y - a.y) - ey * (p.x - a.x) }
            var out: [Pt] = []
            out.reserveCapacity(poly.count + 2)
            for i in 0..<poly.count {
                let p = poly[i], q = poly[(i + 1) % poly.count]
                let sp = side(p), sq = side(q)
                if sp >= 0 { out.append(p) }
                if (sp >= 0) != (sq >= 0) {
                    let t = sp / (sp - sq)
                    out.append(Pt(x: p.x + t * (q.x - p.x), y: p.y + t * (q.y - p.y)))
                }
            }
            poly = out
            if poly.count < 3 { return 0 }
        }
        return max(0, ConvexPolygon.area(poly))
    }

    /// Fraction of segment a->b that lies inside this polygon.
    func clipSegment(_ a: Pt, _ b: Pt) -> Double {
        var t0 = 0.0, t1 = 1.0
        let dx = b.x - a.x, dy = b.y - a.y
        for e in 0..<v.count {
            let p = v[e], q = v[(e + 1) % v.count]
            let ex = q.x - p.x, ey = q.y - p.y
            // inside if ex*(y - p.y) - ey*(x - p.x) >= 0, along the segment: s0 + t * ds
            let s0 = ex * (a.y - p.y) - ey * (a.x - p.x)
            let ds = ex * dy - ey * dx
            if ds == 0 {
                if s0 < 0 { return 0 }
            } else {
                let t = -s0 / ds
                if ds > 0 { t0 = max(t0, t) } else { t1 = min(t1, t) }
            }
            if t1 <= t0 { return 0 }
        }
        return t1 - t0
    }
}

enum EBBoundary { case wall, outflow, exact }

final class EB2D {
    let nx: Int, ny: Int
    let dx: Double, dy: Double
    let gamma: Double
    var cfl = 0.8
    var bcLeft = EBBoundary.outflow, bcRight = EBBoundary.outflow
    var bcBottom = EBBoundary.outflow, bcTop = EBBoundary.outflow
    /// Exact solution (x, y, t) -> (rho, u, v, p), used by .exact boundaries.
    var exact: ((Double, Double, Double) -> (Double, Double, Double, Double))?
    let rhoFloor = 1e-10, pFloor = 1e-10
    let smallThreshold = 0.5
    var mergeSmallCells = true

    // Per-fluid-volume conserved averages, index i + nx*j.
    var rho: [Double], mx: [Double], my: [Double], en: [Double]
    var kappa: [Double]
    var ax: [Double]   // x-face apertures, (nx+1) * ny, face i is the left face of cell i
    var ay: [Double]   // y-face apertures, nx * (ny+1), face j is the bottom face of cell j
    var wallX: [Double], wallY: [Double]   // W per unit (dx dy) cell: ((aL-aR)/dx, (aB-aT)/dy)

    // Small-cell groups.
    var groups: [[Int]] = []
    var geomFactor = 1.0
    var minKappa = 1.0          // smallest nonzero kappa
    var smallCells = 0
    var maxGroupSize = 1
    var minGroupKappa = 1.0

    var time = 0.0, steps = 0
    var slopeFallbacks = 0, floorClamps = 0

    // Extensive (kappa * U) work arrays.
    private var xr: [Double], xm: [Double], xn: [Double], xe: [Double]
    private var pw: [Double]
    // Line buffers.
    private var lr, lu, lv, lp, lk, la: [Double]
    private var wLr, wLu, wLv, wLp, wRr, wRu, wRv, wRp: [Double]
    private var f0, f1, f2, f3: [Double]

    init(nx: Int, ny: Int, dx: Double, dy: Double, gamma: Double = 1.4, solids: [ConvexPolygon],
         merge: Bool = true) {
        self.nx = nx; self.ny = ny; self.dx = dx; self.dy = dy; self.gamma = gamma
        self.mergeSmallCells = merge
        let n = nx * ny
        rho = Array(repeating: 1, count: n); mx = Array(repeating: 0, count: n)
        my = Array(repeating: 0, count: n); en = Array(repeating: 1 / (gamma - 1), count: n)
        kappa = Array(repeating: 1, count: n)
        ax = Array(repeating: 1, count: (nx + 1) * ny)
        ay = Array(repeating: 1, count: nx * (ny + 1))
        wallX = Array(repeating: 0, count: n); wallY = Array(repeating: 0, count: n)
        xr = Array(repeating: 0, count: n); xm = xr; xn = xr; xe = xr; pw = xr
        let cap = max(nx, ny) + 4
        lr = Array(repeating: 0, count: cap); lu = lr; lv = lr; lp = lr; lk = lr; la = lr
        wLr = lr; wLu = lr; wLv = lr; wLp = lr; wRr = lr; wRu = lr; wRv = lr; wRp = lr
        f0 = lr; f1 = lr; f2 = lr; f3 = lr
        buildGeometry(solids)
    }

    @inline(__always) private func snap(_ a: Double) -> Double {
        a < 1e-12 ? 0 : (a > 1 - 1e-12 ? 1 : a)
    }

    private func buildGeometry(_ solids: [ConvexPolygon]) {
        let cellArea = dx * dy
        for j in 0..<ny {
            for i in 0..<nx {
                let x0 = Double(i) * dx, y0 = Double(j) * dy
                var covered = 0.0
                for s in solids { covered += s.clipArea(x0: x0, y0: y0, x1: x0 + dx, y1: y0 + dy) }
                kappa[i + nx * j] = snap(1 - covered / cellArea)
            }
        }
        for j in 0..<ny {
            for f in 0...nx {
                let x = Double(f) * dx
                var c = 0.0
                for s in solids { c += s.clipSegment(Pt(x: x, y: Double(j) * dy), Pt(x: x, y: Double(j + 1) * dy)) }
                var a = snap(1 - c)
                // A face is closed if either neighbour cell is fully covered (keeps geometry consistent).
                if f > 0 && kappa[f - 1 + nx * j] == 0 { a = 0 }
                if f < nx && kappa[f + nx * j] == 0 { a = 0 }
                ax[f + (nx + 1) * j] = a
            }
        }
        for f in 0...ny {
            for i in 0..<nx {
                let y = Double(f) * dy
                var c = 0.0
                for s in solids { c += s.clipSegment(Pt(x: Double(i) * dx, y: y), Pt(x: Double(i + 1) * dx, y: y)) }
                var a = snap(1 - c)
                if f > 0 && kappa[i + nx * (f - 1)] == 0 { a = 0 }
                if f < ny && kappa[i + nx * f] == 0 { a = 0 }
                ay[i + nx * f] = a
            }
        }
        for j in 0..<ny {
            for i in 0..<nx {
                let k = i + nx * j
                guard kappa[k] > 0 else { continue }
                wallX[k] = (ax[i + (nx + 1) * j] - ax[i + 1 + (nx + 1) * j]) / dx
                wallY[k] = (ay[i + nx * j] - ay[i + nx * (j + 1)]) / dy
                if kappa[k] < 1 { minKappa = min(minKappa, kappa[k]) }
            }
        }
        // Outer domain edges are not "wall pieces inside a cell": the divergence-theorem wall vector
        // above treats an open outer face like an interior face, which is right because the outer
        // boundary flux is applied through that face.
        buildGroups()
    }

    private func buildGroups() {
        let n = nx * ny
        var parent = Array(0..<n)
        func find(_ a: Int) -> Int {
            var a = a
            while parent[a] != a { parent[a] = parent[parent[a]]; a = parent[a] }
            return a
        }
        func union(_ a: Int, _ b: Int) { let ra = find(a), rb = find(b); if ra != rb { parent[ra] = rb } }
        func neighbours(_ k: Int) -> [Int] {
            let i = k % nx, j = k / nx
            var out: [Int] = []
            // Face neighbours first so they win ties.
            for (di, dj) in [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, 1), (1, -1), (-1, -1)] {
                let a = i + di, b = j + dj
                if a >= 0 && a < nx && b >= 0 && b < ny && kappa[a + nx * b] > 0 { out.append(a + nx * b) }
            }
            return out
        }
        var isSmall = Array(repeating: false, count: n)
        smallCells = 0
        for k in 0..<n where kappa[k] > 0 && kappa[k] < smallThreshold {
            isSmall[k] = true; smallCells += 1
        }
        if mergeSmallCells {
            for k in 0..<n where isSmall[k] {
                var best = -1, bk = -1.0
                for m in neighbours(k) where kappa[m] > bk { bk = kappa[m]; best = m }
                if best >= 0 { union(k, best) }
            }
            // Groups still under the threshold link again to the fullest cell next to any member.
            for _ in 0..<10 {
                var members: [Int: [Int]] = [:]
                for k in 0..<n where kappa[k] > 0 { members[find(k), default: []].append(k) }
                var changed = false
                for (root, mem) in members where mem.count > 1 || isSmall[mem[0]] {
                    let tot = mem.reduce(0.0) { $0 + kappa[$1] }
                    if tot >= smallThreshold { continue }
                    var best = -1, bk = -1.0
                    for k in mem { for m in neighbours(k) where find(m) != find(root) && kappa[m] > bk { bk = kappa[m]; best = m } }
                    if best >= 0 { union(root, best); changed = true }
                }
                if !changed { break }
            }
        }
        var byRoot: [Int: [Int]] = [:]
        for k in 0..<n where kappa[k] > 0 { byRoot[find(k), default: []].append(k) }
        groups = byRoot.values.filter { $0.count > 1 }.map { $0.sorted() }.sorted { $0[0] < $1[0] }
        maxGroupSize = groups.map { $0.count }.max() ?? 1
        minGroupKappa = groups.map { g in g.reduce(0.0) { $0 + kappa[$1] } }.min() ?? 1
        // Geometric time-step factor.
        var unitOf = Array(repeating: -1, count: n)
        for (gi, g) in groups.enumerated() { for k in g { unitOf[k] = gi } }
        var gmax = 1.0
        func sameUnit(_ a: Int, _ b: Int) -> Bool { unitOf[a] >= 0 && unitOf[a] == unitOf[b] }
        func factor(_ cells: [Int]) -> Double {
            var sx = 0.0, sy = 0.0, kt = 0.0
            for k in cells {
                let i = k % nx, j = k / nx
                kt += kappa[k]
                if !(i > 0 && sameUnit(k, k - 1)) { sx += ax[i + (nx + 1) * j] }
                if !(i < nx - 1 && sameUnit(k, k + 1)) { sx += ax[i + 1 + (nx + 1) * j] }
                if !(j > 0 && sameUnit(k, k - nx)) { sy += ay[i + nx * j] }
                if !(j < ny - 1 && sameUnit(k, k + nx)) { sy += ay[i + nx * (j + 1)] }
            }
            return max(sx, sy) / (2 * kt)
        }
        for g in groups { gmax = max(gmax, factor(g)) }
        for k in 0..<n where kappa[k] > 0 && unitOf[k] < 0 && kappa[k] < 1 { gmax = max(gmax, factor([k])) }
        geomFactor = gmax
    }

    // MARK: state access

    func setPrimitive(_ i: Int, _ j: Int, rho r: Double, u: Double, v: Double, p: Double) {
        let k = i + nx * j
        rho[k] = r; mx[k] = r * u; my[k] = r * v
        en[k] = p / (gamma - 1) + 0.5 * r * (u * u + v * v)
    }

    func setConserved(_ i: Int, _ j: Int, rho r: Double, mx a: Double, my b: Double, e: Double) {
        let k = i + nx * j
        rho[k] = r; mx[k] = a; my[k] = b; en[k] = e
    }

    /// Give every small-cell group one shared state (call once after setting initial data).
    func equalizeGroups() {
        for g in groups {
            var sr = 0.0, sm = 0.0, sn = 0.0, se = 0.0, sk = 0.0
            for k in g { let w = kappa[k]; sr += w * rho[k]; sm += w * mx[k]; sn += w * my[k]; se += w * en[k]; sk += w }
            for k in g { rho[k] = sr / sk; mx[k] = sm / sk; my[k] = sn / sk; en[k] = se / sk }
        }
    }

    @inline(__always) func pressure(_ k: Int) -> Double {
        (gamma - 1) * (en[k] - 0.5 * (mx[k] * mx[k] + my[k] * my[k]) / rho[k])
    }

    func totals() -> Totals {
        var t = Totals()
        for k in 0..<(nx * ny) where kappa[k] > 0 {
            let w = kappa[k]
            t.mass += w * rho[k]; t.momX += w * mx[k]; t.momY += w * my[k]; t.energy += w * en[k]
        }
        let a = dx * dy
        t.mass *= a; t.momX *= a; t.momY *= a; t.energy *= a
        return t
    }

    func hasNaN() -> Bool {
        for k in 0..<(nx * ny) where kappa[k] > 0 {
            if !(rho[k].isFinite && mx[k].isFinite && my[k].isFinite && en[k].isFinite) { return true }
        }
        return false
    }

    func maxStableDt() -> Double {
        var sx = 1e-300, sy = 1e-300
        for k in 0..<(nx * ny) where kappa[k] > 0 {
            let r = rho[k], u = mx[k] / r, v = my[k] / r
            let p = max((gamma - 1) * (en[k] - 0.5 * r * (u * u + v * v)), pFloor)
            let c = (gamma * p / r).squareRoot()
            sx = max(sx, abs(u) + c); sy = max(sy, abs(v) + c)
        }
        return cfl * min(dx / sx, dy / sy) / geomFactor
    }

    func step(_ dt: Double) {
        if steps % 2 == 0 { sweep(x: true, dt); sweep(x: false, dt) } else { sweep(x: false, dt); sweep(x: true, dt) }
        time += dt; steps += 1
    }

    @discardableResult
    func run(to tEnd: Double, maxSteps: Int = Int.max, fixedDt: Double? = nil) -> Int {
        var n = 0
        while time < tEnd - 1e-14 * max(1, tEnd) && n < maxSteps {
            var dt = fixedDt ?? maxStableDt()
            if time + dt > tEnd { dt = tEnd - time }
            step(dt)
            n += 1
            if fixedDt != nil && n % 50 == 0 && hasNaN() { break }
        }
        return n
    }

    // MARK: sweep

    private func sweep(x isX: Bool, _ dt: Double) {
        let g = gamma
        // Wall pressure in every cell that holds a wall piece, from the start-of-sweep state.
        for k in 0..<(nx * ny) where kappa[k] > 0 {
            let wx = wallX[k], wy = wallY[k]
            let need = isX ? wx != 0 : wy != 0
            if !need { continue }
            let r = rho[k], u = mx[k] / r, v = my[k] / r
            let p = (g - 1) * (en[k] - 0.5 * r * (u * u + v * v))
            // Speed into the wall piece as this sweep sees it: the sweep-direction velocity, signed
            // toward the solid. (A first version used the full 3D-normal speed u.n in both sweeps;
            // that over-pushed and cooled the gas at sloped walls: plateau 1.7% low at 30 degrees.)
            let un = isX ? (wx > 0 ? u : -u) : (wy > 0 ? v : -v)
            pw[k] = pistonPressure(PrimState(rho: r, u: un, p: max(p, pFloor)), wallU: 0, gamma: g).p
        }
        let n = isX ? nx : ny
        let lines = isX ? ny : nx
        let h = isX ? dx : dy
        let lo = isX ? bcLeft : bcBottom, hi = isX ? bcRight : bcTop
        for line in 0..<lines {
            @inline(__always) func cell(_ c: Int) -> Int { isX ? (c - 2) + nx * line : line + nx * (c - 2) }
            @inline(__always) func aperture(_ c: Int) -> Double {   // face between line cells c and c+1
                isX ? ax[(c - 1) + (nx + 1) * line] : ay[line + nx * (c - 1)]
            }
            for c in 2..<(n + 2) {
                let k = cell(c)
                let kap = kappa[k]
                lk[c] = kap
                if kap > 0 {
                    let r = rho[k], un = (isX ? mx[k] : my[k]) / r, ut = (isX ? my[k] : mx[k]) / r
                    lr[c] = r; lu[c] = un; lv[c] = ut
                    lp[c] = (g - 1) * (en[k] - 0.5 * r * (un * un + ut * ut))
                } else {
                    lr[c] = 1; lu[c] = 0; lv[c] = 0; lp[c] = 1   // placeholder, never used by an open face
                }
            }
            for c in 1..<(n + 2) { la[c] = aperture(c) }
            // Ghost cells.
            for gk in 0..<2 {
                let gl = 1 - gk, il = 2 + gk
                let gh = n + 2 + gk, ih = n + 1 - gk
                lk[gl] = 1; lk[gh] = 1
                for (gc, ic, b, edgeCell) in [(gl, il, lo, 2), (gh, ih, hi, n + 1)] {
                    switch b {
                    case .wall:
                        lr[gc] = lr[ic]; lu[gc] = -lu[ic]; lv[gc] = lv[ic]; lp[gc] = lp[ic]
                    case .outflow:
                        lr[gc] = lr[edgeCell]; lu[gc] = lu[edgeCell]; lv[gc] = lv[edgeCell]; lp[gc] = lp[edgeCell]
                    case .exact:
                        let s = Double(gc - 2) + 0.5   // cell-centre position along the line, in cells
                        let along = s * h
                        let across = (Double(line) + 0.5) * (isX ? dy : dx)
                        let (er, eu, ev, ep) = exact!(isX ? along : across, isX ? across : along, time)
                        lr[gc] = er; lu[gc] = isX ? eu : ev; lv[gc] = isX ? ev : eu; lp[gc] = ep
                    }
                }
            }
            // Reconstruction + half-step predictor.
            let half = 0.5 * dt / h
            for c in 1..<(n + 3) {
                let r = lr[c], u = lu[c], v = lv[c], p = lp[c]
                let full = lk[c - 1] == 1 && lk[c] == 1 && lk[c + 1] == 1
                var dr = 0.0, du = 0.0, dv = 0.0, dp = 0.0
                if full {
                    dr = vanLeer(r - lr[c - 1], lr[c + 1] - r)
                    du = vanLeer(u - lu[c - 1], lu[c + 1] - u)
                    dv = vanLeer(v - lv[c - 1], lv[c + 1] - v)
                    dp = vanLeer(p - lp[c - 1], lp[c + 1] - p)
                }
                var er = u * dr + r * du, eu = u * du + dp / r, ev = u * dv, ep = g * p * du + u * dp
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
            for c in 1..<(n + 2) {
                if la[c] > 0 {
                    hllcEB(wRr[c], wRu[c], wRv[c], wRp[c], wLr[c + 1], wLu[c + 1], wLv[c + 1], wLp[c + 1], at: c)
                } else {
                    f0[c] = 0; f1[c] = 0; f2[c] = 0; f3[c] = 0
                }
            }
            if lo == .wall { f0[1] = 0; f2[1] = 0; f3[1] = 0 }
            if hi == .wall { f0[n + 1] = 0; f2[n + 1] = 0; f3[n + 1] = 0 }
            // Conservative update of the extensive amounts kappa * U.
            let s = dt / h
            for c in 2..<(n + 2) {
                let k = cell(c)
                let kap = lk[c]
                if kap == 0 { continue }
                let aL = la[c - 1], aR = la[c]
                let r = lr[c], un = lu[c], ut = lv[c]
                let e = lp[c] / (g - 1) + 0.5 * r * (un * un + ut * ut)
                var wallF = 0.0
                if aL != aR { wallF = pw[k] * (aL - aR) }
                xr[k] = kap * r - s * (aR * f0[c] - aL * f0[c - 1])
                let nNew = kap * r * un - s * (aR * f1[c] - aL * f1[c - 1] + wallF)
                let tNew = kap * r * ut - s * (aR * f2[c] - aL * f2[c - 1])
                xe[k] = kap * e - s * (aR * f3[c] - aL * f3[c - 1])
                if isX { xm[k] = nNew; xn[k] = tNew } else { xn[k] = nNew; xm[k] = tNew }
            }
        }
        // Back to per-volume averages: small-cell groups share one state.
        var grouped = [Bool](repeating: false, count: nx * ny)
        for grp in groups {
            var sr = 0.0, sm = 0.0, sn = 0.0, se = 0.0, sk = 0.0
            for k in grp { sr += xr[k]; sm += xm[k]; sn += xn[k]; se += xe[k]; sk += kappa[k]; grouped[k] = true }
            for k in grp { rho[k] = sr / sk; mx[k] = sm / sk; my[k] = sn / sk; en[k] = se / sk }
        }
        for k in 0..<(nx * ny) where kappa[k] > 0 && !grouped[k] {
            let w = kappa[k]
            rho[k] = xr[k] / w; mx[k] = xm[k] / w; my[k] = xn[k] / w; en[k] = xe[k] / w
        }
        for k in 0..<(nx * ny) where kappa[k] > 0 {
            if rho[k] <= rhoFloor || !rho[k].isFinite { floorClamps += 1; rho[k] = rhoFloor }
            let kin = 0.5 * (mx[k] * mx[k] + my[k] * my[k]) / rho[k]
            if (g - 1) * (en[k] - kin) <= pFloor { floorClamps += 1; en[k] = kin + pFloor / (g - 1) }
        }
    }

    @inline(__always)
    private func hllcEB(_ rL: Double, _ uL: Double, _ vL: Double, _ pL: Double,
                        _ rR: Double, _ uR: Double, _ vR: Double, _ pR: Double, at c: Int) {
        let (a, b, cc, d) = hllcFlux(rL, uL, vL, pL, rR, uR, vR, pR, gamma: gamma)
        f0[c] = a; f1[c] = b; f2[c] = cc; f3[c] = d
    }
}

/// HLLC flux with Einfeldt / Roe-average wave speeds (same formulas as Euler2D.hllc).
@inline(__always)
func hllcFlux(_ rL: Double, _ uL: Double, _ vL: Double, _ pL: Double,
              _ rR: Double, _ uR: Double, _ vR: Double, _ pR: Double,
              gamma g: Double) -> (Double, Double, Double, Double) {
    let gm1 = g - 1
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
    if sL >= 0 { return (rL * uL, rL * uL * uL + pL, rL * uL * vL, (eL + pL) * uL) }
    if sR <= 0 { return (rR * uR, rR * uR * uR + pR, rR * uR * vR, (eR + pR) * uR) }
    let aL = rL * (sL - uL), aR = rR * (sR - uR)
    let sStar = (pR - pL + uL * aL - uR * aR) / (aL - aR)
    if sStar >= 0 {
        let k = aL / (sL - sStar)
        let us3 = k * (eL / rL + (sStar - uL) * (sStar + pL / aL))
        return (rL * uL + sL * (k - rL), rL * uL * uL + pL + sL * (k * sStar - rL * uL),
                rL * uL * vL + sL * (k * vL - rL * vL), (eL + pL) * uL + sL * (us3 - eL))
    } else {
        let k = aR / (sR - sStar)
        let us3 = k * (eR / rR + (sStar - uR) * (sStar + pR / aR))
        return (rR * uR + sR * (k - rR), rR * uR * uR + pR + sR * (k * sStar - rR * uR),
                rR * uR * vR + sR * (k * vR - rR * vR), (eR + pR) * uR + sR * (us3 - eR))
    }
}
