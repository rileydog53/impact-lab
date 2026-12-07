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

enum EBBoundary { case wall, outflow, exact, stagnation }   // stagnation: added in stage 5 (thin-slit second run)

final class EB2D {
    let nx: Int, ny: Int
    let dx: Double, dy: Double
    let gamma: Double
    var cfl = 0.8
    var bcLeft = EBBoundary.outflow, bcRight = EBBoundary.outflow
    var bcBottom = EBBoundary.outflow, bcTop = EBBoundary.outflow
    /// Exact solution (x, y, t) -> (rho, u, v, p), used by .exact boundaries.
    var exact: ((Double, Double, Double) -> (Double, Double, Double, Double))?
    /// Reservoir state for .stagnation boundaries (added in stage 5): a subsonic inlet that keeps the
    /// stagnation pressure and temperature of a gas at rest at (rho0, p0). The ghost takes the edge cell's
    /// normal speed, no sideways speed, and the static state that speed implies along the reservoir's
    /// isentrope (c^2 = c0^2 - (gamma-1)/2 u^2).
    var stagnationState: (rho0: Double, p0: Double)?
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

    // Stage 3: one moving rigid body (translation only, along moveDir). Only its front edge
    // (frontA -> frontB, the face that meets the gas) is wetted; its other edges must lie against
    // fixed solids. The front face's normal must be moveDir (a flat piston face).
    private(set) var fixedSolids: [ConvexPolygon] = []
    private(set) var body: ConvexPolygon?
    private(set) var frontA = Pt(x: 0, y: 0), frontB = Pt(x: 0, y: 0)
    private(set) var moveDir = Pt(x: 1, y: 0)
    /// Body speed along moveDir during the current step (set by the coupling before step()).
    var bodyVh = 0.0
    /// true: the moving face pushes on the gas inside each sweep (per-sweep piston pressure);
    /// the coupling then adds only the difference to the body's impulse. false: the face is
    /// silent in the sweeps and the coupling applies the body's whole impulse afterwards.
    var frontInSweeps = true
    /// Unsplit update (stage 3): both directions' fluxes and the wall pressures come from the same
    /// start-of-step state and are applied together, with the wall pressure from the gas speed along the
    /// wall's true normal. False = the stage 2 split sweeps (x then y, alternating). See STAGE3.md.
    var unsplit = false
    private var dr0: [Double] = [], dm0: [Double] = [], dn0: [Double] = [], de0: [Double] = []
    /// Impulse (per unit depth) the gas pushed onto the moving face during the last step, in x and y.
    private(set) var sweepImpulseX = 0.0, sweepImpulseY = 0.0
    var flen: [Double]                 // length of the front face inside each cell
    private var wmx: [Double], wmy: [Double], pwm: [Double]
    var forced = Set<Int>()            // cells that must join a group this step (newly uncovered)
    var vanishedTransfers = 0, newCells = 0

    // Extensive (kappa * U) work arrays. Internal (not private) so the stage 4 coupling can add the
    // deforming walls' push to them before the step finishes.
    var xr: [Double], xm: [Double], xn: [Double], xe: [Double]
    /// Stage 4: called in the unsplit step after both directions' fluxes are in xr...xe and before they are
    /// turned back into cell averages. nil (the default) leaves stages 2 and 3 unchanged.
    var beforeFinish: ((Double) -> Void)?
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
        flen = xr; wmx = xr; wmy = xr; pwm = xr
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
        fixedSolids = solids
        updateGeometry(i0: 0, i1: nx - 1, j0: 0, j1: ny - 1)
        buildGroups()
    }

    /// All solid polygons at their current positions (fixed ones plus the moving body, if any).
    private var currentSolids: [ConvexPolygon] { body.map { fixedSolids + [$0] } ?? fixedSolids }

    /// Recompute fractions, apertures and wall pieces for cells i0...i1, j0...j1 (clamped to the grid).
    func updateGeometry(i0: Int, i1: Int, j0: Int, j1: Int) {
        let i0 = max(0, i0), i1 = min(nx - 1, i1), j0 = max(0, j0), j1 = min(ny - 1, j1)
        if i1 < i0 || j1 < j0 { return }
        let solids = currentSolids
        let cellArea = dx * dy
        for j in j0...j1 {
            for i in i0...i1 {
                let x0 = Double(i) * dx, y0 = Double(j) * dy
                var covered = 0.0
                for s in solids { covered += s.clipArea(x0: x0, y0: y0, x1: x0 + dx, y1: y0 + dy) }
                kappa[i + nx * j] = snap(1 - covered / cellArea)
            }
        }
        for j in j0...j1 {
            for f in i0...(i1 + 1) {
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
        for f in j0...(j1 + 1) {
            for i in i0...i1 {
                let y = Double(f) * dy
                var c = 0.0
                for s in solids { c += s.clipSegment(Pt(x: Double(i) * dx, y: y), Pt(x: Double(i + 1) * dx, y: y)) }
                var a = snap(1 - c)
                if f > 0 && kappa[i + nx * (f - 1)] == 0 { a = 0 }
                if f < ny && kappa[i + nx * f] == 0 { a = 0 }
                ay[i + nx * f] = a
            }
        }
        // Wall pieces (cells next to the region too, since their shared faces may have changed).
        let wi0 = max(0, i0 - 1), wi1 = min(nx - 1, i1 + 1), wj0 = max(0, j0 - 1), wj1 = min(ny - 1, j1 + 1)
        for j in wj0...wj1 {
            for i in wi0...wi1 {
                let k = i + nx * j
                wmx[k] = 0; wmy[k] = 0; flen[k] = 0
                guard kappa[k] > 0 else { wallX[k] = 0; wallY[k] = 0; continue }
                wallX[k] = (ax[i + (nx + 1) * j] - ax[i + 1 + (nx + 1) * j]) / dx
                wallY[k] = (ay[i + nx * j] - ay[i + nx * (j + 1)]) / dy
            }
        }
        if body != nil {
            // Front-face length in each cell. A piece lying on a grid line, or in a cell whose fluid
            // fraction snapped to zero, goes to the open cell whose closed faces hold it, so the face is
            // counted exactly once and always where the cell's own wall pieces say it is.
            let tol = 1e-10 * min(dx, dy), shift = 1e-7 * min(dx, dy)
            func cellAt(_ p: Pt) -> Int {
                let a = Int(floor(p.x / dx)), b = Int(floor(p.y / dy))
                return (a >= 0 && a < nx && b >= 0 && b < ny) ? a + nx * b : -1
            }
            func clip(_ k: Int) -> (length: Double, p: Pt, q: Pt) {
                let x0 = Double(k % nx) * dx, y0 = Double(k / nx) * dy
                return segmentClipInRect(frontA, frontB, x0: x0, y0: y0, x1: x0 + dx, y1: y0 + dy)
            }
            for j in wj0...wj1 {
                for i in wi0...wi1 {
                    let k = i + nx * j
                    let c = clip(k)
                    guard c.length > 1e-12 * dx else { continue }
                    let x0 = Double(i) * dx, y0 = Double(j) * dy
                    let onEdge = (abs(c.p.x - x0) < tol && abs(c.q.x - x0) < tol) || (abs(c.p.x - x0 - dx) < tol && abs(c.q.x - x0 - dx) < tol)
                        || (abs(c.p.y - y0) < tol && abs(c.q.y - y0) < tol) || (abs(c.p.y - y0 - dy) < tol && abs(c.q.y - y0 - dy) < tol)
                    if kappa[k] > 0 && !onEdge { flen[k] += c.length; continue }
                    let m = Pt(x: 0.5 * (c.p.x + c.q.x), y: 0.5 * (c.p.y + c.q.y))
                    var owner = cellAt(Pt(x: m.x + shift * moveDir.x, y: m.y + shift * moveDir.y))
                    if owner < 0 || kappa[owner] == 0 { owner = cellAt(Pt(x: m.x - shift * moveDir.x, y: m.y - shift * moveDir.y)) }
                    guard owner >= 0, kappa[owner] > 0 else { continue }
                    if owner == k || (kappa[k] == 0 && clip(owner).length <= 1e-12 * dx) { flen[owner] += c.length }
                }
            }
            for j in wj0...wj1 {
                for i in wi0...wi1 {
                    let k = i + nx * j
                    wmx[k] = flen[k] * moveDir.x / dy     // in aperture units for the x-sweep
                    wmy[k] = flen[k] * moveDir.y / dx
                }
            }
        }
        minKappa = 1
        for k in 0..<(nx * ny) where kappa[k] > 0 && kappa[k] < 1 { minKappa = min(minKappa, kappa[k]) }
    }

    func buildGroups() {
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
        for k in 0..<n where kappa[k] > 0 && (kappa[k] < smallThreshold || forced.contains(k)) {
            isSmall[k] = true; smallCells += 1
        }
        if mergeSmallCells || !forced.isEmpty {
            for k in 0..<n where isSmall[k] && (mergeSmallCells || forced.contains(k)) {
                // A newly uncovered cell holds nothing yet, so it links to a cell that does.
                var best = -1, bk = -1.0
                for m in neighbours(k) where kappa[m] > bk && !(forced.contains(k) && forced.contains(m)) { bk = kappa[m]; best = m }
                if best < 0 { for m in neighbours(k) where kappa[m] > bk { bk = kappa[m]; best = m } }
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

    func setAllWalls() { bcLeft = .wall; bcRight = .wall; bcBottom = .wall; bcTop = .wall }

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
        if unsplit { return cfl / (sx / dx + sy / dy) / geomFactor }   // both directions act at once
        return cfl * min(dx / sx, dy / sy) / geomFactor
    }

    func step(_ dt: Double) {
        sweepImpulseX = 0; sweepImpulseY = 0
        if unsplit {
            let n = nx * ny
            if dr0.count != n { dr0 = .init(repeating: 0, count: n); dm0 = dr0; dn0 = dr0; de0 = dr0 }
            sweep(x: true, dt, finish: false)
            for k in 0..<n where kappa[k] > 0 {
                let w = kappa[k]
                dr0[k] = xr[k] - w * rho[k]; dm0[k] = xm[k] - w * mx[k]; dn0[k] = xn[k] - w * my[k]; de0[k] = xe[k] - w * en[k]
            }
            sweep(x: false, dt, finish: false)
            for k in 0..<n where kappa[k] > 0 { xr[k] += dr0[k]; xm[k] += dm0[k]; xn[k] += dn0[k]; xe[k] += de0[k] }
            beforeFinish?(dt)
            finishAmounts()
        } else if steps % 2 == 0 { sweep(x: true, dt); sweep(x: false, dt) } else { sweep(x: false, dt); sweep(x: true, dt) }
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

    private func sweep(x isX: Bool, _ dt: Double, finish: Bool = true) {
        let g = gamma
        // Wall pressure in every cell that holds a wall piece, from the start-of-sweep state.
        let dSweep = isX ? moveDir.x : moveDir.y
        for k in 0..<(nx * ny) where kappa[k] > 0 {
            let wm = isX ? wmx[k] : wmy[k]
            let wf = (isX ? wallX[k] * dx : wallY[k] * dy) - wm     // fixed part of the wall piece
            if wf == 0 && wm == 0 { continue }
            let r = rho[k], u = mx[k] / r, v = my[k] / r
            let p = max((g - 1) * (en[k] - 0.5 * r * (u * u + v * v)), pFloor)
            let us = isX ? u : v
            // Speed into the wall piece. Split sweeps (stage 2): the sweep-direction velocity, signed toward
            // the solid (a first version used the full normal speed u.n in both split sweeps; that
            // over-pushed at sloped walls, plateau 1.7% low at 30 degrees). Unsplit (stage 3): the full
            // normal speed u.n, the same in both directions, since both use the start-of-step state.
            if wf != 0 {
                var toward = wf > 0 ? us : -us
                if unsplit {
                    let wx = (wallX[k] * dx - wmx[k]) * dy, wy = (wallY[k] * dy - wmy[k]) * dx
                    let len = (wx * wx + wy * wy).squareRoot()
                    toward = (u * wx + v * wy) / len
                }
                pw[k] = pistonPressure(PrimState(rho: r, u: toward, p: p), wallU: 0, gamma: g).p
            }
            if wm != 0 {
                let sg = wm > 0 ? 1.0 : -1.0
                if !frontInSweeps {
                    pwm[k] = 0
                } else if unsplit {
                    pwm[k] = pistonPressure(PrimState(rho: r, u: u * moveDir.x + v * moveDir.y, p: p), wallU: bodyVh, gamma: g).p
                } else {
                    pwm[k] = pistonPressure(PrimState(rho: r, u: sg * us, p: p), wallU: sg * bodyVh * dSweep, gamma: g).p
                }
            }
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
                    case .stagnation:
                        let (r0, p0) = stagnationState!
                        let un = lu[edgeCell], c02 = g * p0 / r0
                        let c2 = max(c02 - 0.5 * (g - 1) * un * un, 1e-6 * c02), ratio = c2 / c02
                        lr[gc] = r0 * pow(ratio, 1 / (g - 1)); lu[gc] = un; lv[gc] = 0
                        lp[gc] = p0 * pow(ratio, g / (g - 1))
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
                var wallF = 0.0, wallW = 0.0
                let wm = isX ? wmx[k] : wmy[k]
                let wf = (aL - aR) - wm
                if wf != 0 { wallF = pw[k] * wf }
                if wm != 0 {
                    let fm = pwm[k] * wm
                    wallF += fm
                    wallW = fm * bodyVh * dSweep            // work done by the moving face on the gas
                    let imp = fm * (isX ? dy : dx) * dt     // impulse on the body, per unit depth
                    if isX { sweepImpulseX += imp } else { sweepImpulseY += imp }
                }
                xr[k] = kap * r - s * (aR * f0[c] - aL * f0[c - 1])
                let nNew = kap * r * un - s * (aR * f1[c] - aL * f1[c - 1] + wallF)
                let tNew = kap * r * ut - s * (aR * f2[c] - aL * f2[c - 1])
                xe[k] = kap * e - s * (aR * f3[c] - aL * f3[c - 1] + wallW)
                if isX { xm[k] = nNew; xn[k] = tNew } else { xn[k] = nNew; xm[k] = tNew }
            }
        }
        if finish { finishAmounts() }
    }

    /// New extensive amounts (xr, xm, xn, xe) back to per-volume averages; small-cell groups share one state.
    private func finishAmounts() {
        let g = gamma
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

    // MARK: moving body

    /// Add the moving body. `shape` is its polygon at zero displacement; frontA -> frontB is its wetted
    /// face. The gas sits on the -dir side of that face, so the gas pushes the body along +dir.
    /// Rebuilds all geometry.
    func setBody(shape: ConvexPolygon, frontA a: Pt, frontB b: Pt, dir: Pt) {
        let l = (dir.x * dir.x + dir.y * dir.y).squareRoot()
        moveDir = Pt(x: dir.x / l, y: dir.y / l)
        body = shape; frontA = a; frontB = b
        bodyShape0 = shape; frontA0 = a; frontB0 = b; bodyS = 0
        updateGeometry(i0: 0, i1: nx - 1, j0: 0, j1: ny - 1)
        buildGroups()
    }
    private var bodyShape0 = ConvexPolygon(v: []), frontA0 = Pt(x: 0, y: 0), frontB0 = Pt(x: 0, y: 0)
    private(set) var bodyS = 0.0

    /// Front-face cells and their share of the face (by length inside the cell).
    func frontCells() -> [(Int, Double)] {
        var out: [(Int, Double)] = []
        var tot = 0.0
        for k in 0..<(nx * ny) where flen[k] > 0 { out.append((k, flen[k])); tot += flen[k] }
        return out.map { ($0.0, $0.1 / tot) }
    }

    /// Hand the gas an extra impulse dJ along moveDir (per unit depth) on the front face, with the
    /// matching work dJ * vHalf, spread over the front cells by face length. Conservative bookkeeping:
    /// the caller gives the body the opposite impulse.
    func applyFrontImpulse(_ dJ: Double, vHalf: Double) {
        let a = dx * dy
        for (k, share) in frontCells() {
            let w = kappa[k] * a
            mx[k] -= dJ * share * moveDir.x / w
            my[k] -= dJ * share * moveDir.y / w
            en[k] -= dJ * share * vHalf / w
        }
        equalizeGroups()
    }

    /// Move the body by ds along moveDir and remap the gas conservatively onto the new cut cells.
    func moveBody(by ds: Double) {
        let n = nx * ny
        bodyS += ds
        let off = Pt(x: bodyS * moveDir.x, y: bodyS * moveDir.y)
        // Cells that can change: around the front face, before and after the move.
        let xs = [frontA.x, frontB.x, frontA0.x + off.x, frontB0.x + off.x]
        let ys = [frontA.y, frontB.y, frontA0.y + off.y, frontB0.y + off.y]
        let i0 = Int(floor(xs.min()! / dx)) - 2, i1 = Int(floor(xs.max()! / dx)) + 2
        let j0 = Int(floor(ys.min()! / dy)) - 2, j1 = Int(floor(ys.max()! / dy)) + 2
        let ci0 = max(0, i0), ci1 = min(nx - 1, i1), cj0 = max(0, j0), cj1 = min(ny - 1, j1)
        // Amounts (kappa * U) and old fractions in the region.
        var old: [Int: (Double, Double, Double, Double, Double)] = [:]
        for j in cj0...cj1 { for i in ci0...ci1 {
            let k = i + nx * j, w = kappa[k]
            old[k] = (w, w * rho[k], w * mx[k], w * my[k], w * en[k])
        } }
        body = ConvexPolygon(v: bodyShape0.v.map { Pt(x: $0.x + off.x, y: $0.y + off.y) })
        frontA = Pt(x: frontA0.x + off.x, y: frontA0.y + off.y)
        frontB = Pt(x: frontB0.x + off.x, y: frontB0.y + off.y)
        updateGeometry(i0: i0, i1: i1, j0: j0, j1: j1)
        forced.removeAll()
        var gain: [Int: (Double, Double, Double, Double)] = [:]
        for (k, o) in old {
            let w = kappa[k]
            if o.0 > 0 && w == 0 {
                // Swallowed by the advancing face: hand everything to the fullest open neighbour.
                let i = k % nx, j = k / nx
                var best = -1, bk = 0.0
                for (di, dj) in [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, 1), (1, -1), (-1, -1)] {
                    let a = i + di, b = j + dj
                    if a >= 0 && a < nx && b >= 0 && b < ny && kappa[a + nx * b] > bk { bk = kappa[a + nx * b]; best = a + nx * b }
                }
                precondition(best >= 0, "swallowed cell has no open neighbour (body moved too far in one step)")
                let gsum = gain[best] ?? (0, 0, 0, 0)
                gain[best] = (gsum.0 + o.1, gsum.1 + o.2, gsum.2 + o.3, gsum.3 + o.4)
                vanishedTransfers += 1
            }
            if o.0 == 0 && w > 0 { forced.insert(k); newCells += 1 }
        }
        for (k, o) in old where kappa[k] > 0 {
            let w = kappa[k]
            let gk = gain[k] ?? (0, 0, 0, 0)
            if o.0 == 0 && gk.0 == 0 {
                rho[k] = 0; mx[k] = 0; my[k] = 0; en[k] = 0       // empty until its group shares
            } else {
                rho[k] = (o.1 + gk.0) / w; mx[k] = (o.2 + gk.1) / w; my[k] = (o.3 + gk.2) / w; en[k] = (o.4 + gk.3) / w
            }
        }
        // Gains into cells outside the region (cannot happen: neighbours of region cells inside
        // the 2-cell margin) are checked here.
        for (k, _) in gain { precondition(old[k] != nil, "transfer left the remap region") }
        buildGroups()
        equalizeGroups()
        forced.removeAll()
        _ = n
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

/// Length of segment a->b inside the rectangle [x0,x1] x [y0,y1] (Liang-Barsky clipping).
func segmentLengthInRect(_ a: Pt, _ b: Pt, x0: Double, y0: Double, x1: Double, y1: Double) -> Double {
    segmentClipInRect(a, b, x0: x0, y0: y0, x1: x1, y1: y1).length
}

/// Liang-Barsky clip of segment a-b against a closed rectangle: the piece's length and end points.
func segmentClipInRect(_ a: Pt, _ b: Pt, x0: Double, y0: Double, x1: Double, y1: Double) -> (length: Double, p: Pt, q: Pt) {
    let dx = b.x - a.x, dy = b.y - a.y
    var t0 = 0.0, t1 = 1.0
    let none = (0.0, a, a)
    for (p, q) in [(-dx, a.x - x0), (dx, x1 - a.x), (-dy, a.y - y0), (dy, y1 - a.y)] {
        if p == 0 {
            if q < 0 { return none }
        } else {
            let r = q / p
            if p < 0 { t0 = max(t0, r) } else { t1 = min(t1, r) }
        }
        if t1 <= t0 { return none }
    }
    return ((t1 - t0) * (dx * dx + dy * dy).squareRoot(), Pt(x: a.x + t0 * dx, y: a.y + t0 * dy), Pt(x: a.x + t1 * dx, y: a.y + t1 * dy))
}
