import Foundation
import simd

// Second gas model, part 1: the gas grid. A 2D compressible ideal gas (Euler equations) on a fixed square grid that
// the solid body is cut into ("cut-cell" or embedded-boundary method). Ported from the research prototype
// (research/gas-prototype, EB2D.swift and Deform2D.swift, stages 2-4; COUPLING.md, STAGE3.md), unsplit update only.
//
// Method, stated so reports can quote it:
// - Unknowns: per-fluid-volume averages of density, momentum, total energy and a passive "pocket gas" tracer
//   (density x share of the gas that started in the pocket). The amount in a cell is kappa x average x h², where kappa
//   is the cell's open (gas) fraction.
// - Geometry comes only from oriented boundary edges (solid on the left of each edge): grid nodes are marked solid or gas
//   by a winding count along grid lines, face apertures by walking each face, and each cut cell's solid area by Green's
//   theorem. Every edge piece inside an open cell is a "wall piece" (cell, edge, length, normal into the solid).
// - Update: MUSCL-Hancock (van Leer limiter, first order next to walls) with HLLC fluxes, both directions from the same
//   start-of-step state. Face fluxes are multiplied by the face's aperture. Walls push on the gas only through the wall
//   pieces (the coupling in GasFlowModel.swift adds the push and the work before the step finishes).
// - Small cells (kappa < 0.5) merge with their fullest neighbour that they share an open face with, so the merge never
//   reaches through a wall. A merged group shares one state. Exactly conservative.
// - Outer edges of the grid: zero-gradient outflow. What leaves is booked (mass, energy, pocket gas).
// - Positivity: a slope that would make density or pressure negative falls back to zero slope; a final floor clamp is
//   counted (it breaks exact conservation, so checks report the count and the energy it added).

/// One piece of a boundary edge inside one open grid cell.
struct GasWallPiece: Sendable {
    var cell: Int
    var a: Int, b: Int          // edge end nodes (solid on the left of a -> b)
    var tMid: Double            // piece midpoint along the edge: 0 at a, 1 at b
    var len: Double
    var normal: Point           // unit normal into the solid
}

/// Phase clock for the gas step (speed profile). Off unless a profile run switches it on; flows step one at a time.
package enum GasClock {
    package static let names = ["heldForces", "prepare", "maxStableDt", "copy", "sweepX", "sweepY", "wallTerms", "finish",
                                "crackFlow", "buildGeometry", "rebuildRest", "wallCoupling", "checks"]
    nonisolated(unsafe) package static var enabled = false
    nonisolated(unsafe) package static var nanoseconds = [UInt64](repeating: 0, count: 13)
    nonisolated(unsafe) private static var last: UInt64 = 0
    /// Watched crack-face terms and slope fall-backs summed across lines, so a comparison can show it exercised both.
    nonisolated(unsafe) package static var watchedTerms = 0, fallbacks = 0
    static func start() { if enabled { last = AssemblyWork.now } }
    static func end(_ phase: Int) {
        guard enabled else { return }
        let now = AssemblyWork.now
        nanoseconds[phase] += now - last
        last = now
    }
}

/// The sweep threading switches, for the profile command.
package enum GasSweep {
    package static var bands: Int {
        get { GasFlowGrid.sweepBands }
        set { GasFlowGrid.sweepBands = newValue }
    }
    package static var minimumCells: Int {
        get { GasFlowGrid.sweepThreadMinimum }
        set { GasFlowGrid.sweepThreadMinimum = newValue }
    }
}

struct GasFlowGrid: Sendable {
    let nx: Int, ny: Int
    let h: Double
    /// Lower-left corner of cell (0, 0).
    let origin: Point
    let gamma: Double
    var cfl = 0.6
    /// Line bands each flux sweep is split into (1: the plain loop), for grids of at least `sweepThreadMinimum` cells.
    nonisolated(unsafe) package static var sweepBands = min(4, ProcessInfo.processInfo.activeProcessorCount)
    nonisolated(unsafe) package static var sweepThreadMinimum = 8_000
    static let rhoFloor = 1e-9, pFloor = 1e-6
    static let smallThreshold = 0.5

    var rho: [Double], mx: [Double], my: [Double], en: [Double], tr: [Double]
    var kappa: [Double]
    var ax: [Double]   // x-faces, (nx + 1) * ny; face f + (nx + 1) j is the left face of cell f
    var ay: [Double]   // y-faces, nx * (ny + 1); face i + nx f is the bottom face of row f
    var groups: [[Int]] = []
    var geomFactor = 1.0
    /// Cells that must join a merge group this step (just uncovered by a moving wall).
    var forced: Set<Int> = []

    // Extensive amounts kappa x U (per h²) during a step.
    var xr: [Double], xm: [Double], xn: [Double], xe: [Double], xt: [Double]

    // Books for what left through the grid's outer edges (per metre of depth).
    var outMass = 0.0, outEnergy = 0.0, outTracer = 0.0
    /// Faces whose mass flow is summed during flux steps (crack throats): face index, slot in `watchedFlow`, and the
    /// sign that turns the face's +x (or +y) flow into flow along the crack. Cleared by the caller.
    var watchX: [(face: Int, slot: Int, sign: Double)] = [], watchY: [(face: Int, slot: Int, sign: Double)] = []
    var watchedFlow: [Double] = []
    /// Still outside air (density and energy per volume), for small cut cells on the grid's edge.
    var ambientRho = 0.0, ambientEnergy = 0.0
    /// Small cut cells on the grid's edge with no gas neighbour inside the grid (a piece leaving the grid has nearly
    /// covered them). Their only open faces lead off the grid, so they are held at still outside air; what they hold
    /// before that is booked as gas that left the grid. Without this a crushed cell sets a vanishing time step.
    var rimCells: [Int] = []
    /// Cells sealed off as tiny crumbs (see buildGroups). The wall does not push on them or work on them: a wall moving
    /// a fraction of a cell would otherwise squeeze a crumb's energy far past anything real.
    var sliver: [Bool] = []
    // Diagnostics.
    var slopeFallbacks = 0, floorClamps = 0, floorEnergy = 0.0
    var geomMismatch = 0

    init(nx: Int, ny: Int, h: Double, origin: Point, gamma: Double) {
        self.nx = nx; self.ny = ny; self.h = h; self.origin = origin; self.gamma = gamma
        let n = nx * ny
        rho = Array(repeating: 1, count: n); mx = Array(repeating: 0, count: n); my = mx
        en = Array(repeating: 1 / (gamma - 1), count: n); tr = mx
        kappa = Array(repeating: 1, count: n)
        ax = Array(repeating: 1, count: (nx + 1) * ny)
        ay = Array(repeating: 1, count: nx * (ny + 1))
        xr = mx; xm = mx; xn = mx; xe = mx; xt = mx
    }

    @inline(__always) func centre(_ k: Int) -> Point {
        Point(origin.x + (Double(k % nx) + 0.5) * h, origin.y + (Double(k / nx) + 0.5) * h)
    }

    @inline(__always) func cellAt(_ p: Point) -> Int? {
        let i = Int(floor((p.x - origin.x) / h)), j = Int(floor((p.y - origin.y) / h))
        return (i >= 0 && i < nx && j >= 0 && j < ny) ? i + nx * j : nil
    }

    @inline(__always) func pressure(_ k: Int) -> Double {
        (gamma - 1) * (en[k] - 0.5 * (mx[k] * mx[k] + my[k] * my[k]) / rho[k])
    }

    // MARK: geometry

    @inline(__always) private static func snap(_ a: Double) -> Double { a < 1e-12 ? 0 : (a > 1 - 1e-12 ? 1 : a) }

    /// Rebuild fractions, apertures and wall pieces from oriented boundary edges (solid on the left of a -> b).
    /// Overlapping or folded outlines are handled by a winding count (covered = count > 0) and kappa is clamped to [0, 1].
    mutating func buildGeometry(edges allEdges: [Edge], position: [Point]) -> [GasWallPiece] {
        // A split that has not opened yet leaves two boundary edges lying exactly on each other, running opposite ways
        // (the two daughters of each node still at one place). No gas touches them, so both are dropped; otherwise a cut
        // cell would push gas on a closed seam. Zero-length edges are dropped too.
        var edges: [Edge] = []
        edges.reserveCapacity(allEdges.count)
        do {
            func key(_ a: Point, _ b: Point) -> SIMD4<UInt64> {
                SIMD4((a.x + 0).bitPattern, (a.y + 0).bitPattern, (b.x + 0).bitPattern, (b.y + 0).bitPattern)
            }
            var open: [SIMD4<UInt64>: [Int]] = [:]
            var keep = [Bool](repeating: true, count: allEdges.count)
            for (k, e) in allEdges.enumerated() {
                let pa = position[e.a], pb = position[e.b]
                if pa == pb { keep[k] = false; continue }
                if var match = open[key(pb, pa)], let m = match.popLast() {
                    keep[m] = false; keep[k] = false
                    open[key(pb, pa)] = match
                } else {
                    open[key(pa, pb), default: []].append(k)
                }
            }
            for k in allEdges.indices where keep[k] { edges.append(allEdges[k]) }
        }
        let ox = origin.x, oy = origin.y
        var hcross = [[(Double, Int)]](repeating: [], count: ny + 1)
        var vcross = [[(Double, Int)]](repeating: [], count: nx + 1)
        for e in edges {
            let pa = position[e.a] - origin, pb = position[e.b] - origin
            let j0 = max(0, Int(floor(min(pa.y, pb.y) / h))), j1 = min(ny, Int(floor(max(pa.y, pb.y) / h)) + 1)
            if j0 <= j1 { for j in j0...j1 {
                let yl = Double(j) * h
                if (pa.y <= yl) != (pb.y <= yl) {
                    // The solid lies on the left of each edge, so scanning in +x, crossing a downward edge enters it.
                    hcross[j].append((pa.x + (yl - pa.y) * (pb.x - pa.x) / (pb.y - pa.y), pb.y < pa.y ? 1 : -1))
                }
            } }
            let i0 = max(0, Int(floor(min(pa.x, pb.x) / h))), i1 = min(nx, Int(floor(max(pa.x, pb.x) / h)) + 1)
            if i0 <= i1 { for i in i0...i1 {
                let xl = Double(i) * h
                if (pa.x <= xl) != (pb.x <= xl) {
                    // Scanning in +y, crossing a rightward edge enters the solid (its left side is +y).
                    vcross[i].append((pa.y + (xl - pa.x) * (pb.y - pa.y) / (pb.x - pa.x), pb.x > pa.x ? 1 : -1))
                }
            } }
        }
        // Note on signs: an edge going down (solid on its left = the +x side) is entered when scanning in +x.
        var nodeIn = [Bool](repeating: false, count: (nx + 1) * (ny + 1))
        for j in 0...ny {
            hcross[j].sort { $0.0 < $1.0 }
            let cr = hcross[j]
            var p = 0, w = 0
            for i in 0...nx {
                let xl = Double(i) * h
                while p < cr.count && cr[p].0 < xl { w += cr[p].1; p += 1 }
                nodeIn[i + (nx + 1) * j] = w > 0
            }
            var q = 0
            w = 0
            for i in 0..<nx {
                let x0 = Double(i) * h, x1 = x0 + h
                while q < cr.count && cr[q].0 < x0 { w += cr[q].1; q += 1 }
                var cov = 0.0, last = x0
                while q < cr.count && cr[q].0 < x1 {
                    if w > 0 { cov += cr[q].0 - last }
                    last = cr[q].0; w += cr[q].1; q += 1
                }
                if w > 0 { cov += x1 - last }
                if (w > 0) != nodeIn[i + 1 + (nx + 1) * j] { geomMismatch += 1 }
                ay[i + nx * j] = Self.snap(1 - cov / h)
            }
        }
        var coverX = [Double](repeating: 0, count: (nx + 1) * ny)
        for i in 0...nx {
            vcross[i].sort { $0.0 < $1.0 }
            let cr = vcross[i]
            var q = 0, w = 0
            // Winding below the grid: count every crossing under y = 0.
            while q < cr.count && cr[q].0 < 0 { w += cr[q].1; q += 1 }
            for j in 0..<ny {
                let y0 = Double(j) * h, y1 = y0 + h
                while q < cr.count && cr[q].0 < y0 { w += cr[q].1; q += 1 }
                var cov = 0.0, last = y0
                while q < cr.count && cr[q].0 < y1 {
                    if w > 0 { cov += cr[q].0 - last }
                    last = cr[q].0; w += cr[q].1; q += 1
                }
                if w > 0 { cov += y1 - last }
                if (w > 0) != nodeIn[i + (nx + 1) * (j + 1)] { geomMismatch += 1 }
                coverX[i + (nx + 1) * j] = cov
                ax[i + (nx + 1) * j] = Self.snap(1 - cov / h)
            }
        }
        // Wall pieces and Green's-theorem areas.
        let n = nx * ny
        var green = [Double](repeating: 0, count: n)
        var cut = [Bool](repeating: false, count: n)
        var raw: [GasWallPiece] = []
        for e in edges {
            let pa = position[e.a], pb = position[e.b]
            let el = simd_distance(pa, pb)
            guard el > 0 else { continue }
            let normal = Point(-(pb.y - pa.y), pb.x - pa.x) / el
            let i0 = max(0, Int(floor((min(pa.x, pb.x) - ox) / h))), i1 = min(nx - 1, Int(floor((max(pa.x, pb.x) - ox) / h)))
            let j0 = max(0, Int(floor((min(pa.y, pb.y) - oy) / h))), j1 = min(ny - 1, Int(floor((max(pa.y, pb.y) - oy) / h)))
            if i0 > i1 || j0 > j1 { continue }
            for j in j0...j1 { for i in i0...i1 {
                let x0 = ox + Double(i) * h, y0 = oy + Double(j) * h
                let c = Self.clip(pa, pb, x0: x0, y0: y0, x1: x0 + h, y1: y0 + h)
                if c.length <= 0 { continue }
                let k = i + nx * j
                green[k] += (0.5 * (c.p.x + c.q.x) - x0) * (c.q.y - c.p.y)
                cut[k] = true
                let t0 = simd_distance(c.p, pa) / el, t1 = simd_distance(c.q, pa) / el
                raw.append(GasWallPiece(cell: k, a: e.a, b: e.b, tMid: 0.5 * (t0 + t1), len: c.length, normal: normal))
            } }
        }
        let area = h * h
        for j in 0..<ny { for i in 0..<nx {
            let k = i + nx * j
            let solidA = cut[k] ? green[k] + h * coverX[i + 1 + (nx + 1) * j] : (nodeIn[i + (nx + 1) * j] ? area : 0)
            kappa[k] = Self.snap(min(1, max(0, 1 - solidA / area)))
        } }
        for j in 0..<ny { for f in 0...nx where (f > 0 && kappa[f - 1 + nx * j] == 0) || (f < nx && kappa[f + nx * j] == 0) {
            ax[f + (nx + 1) * j] = 0
        } }
        for f in 0...ny { for i in 0..<nx where (f > 0 && kappa[i + nx * (f - 1)] == 0) || (f < ny && kappa[i + nx * f] == 0) {
            ay[i + nx * f] = 0
        } }
        return raw.filter { kappa[$0.cell] > 0 }
    }

    /// Liang-Barsky clip of segment a-b against a closed rectangle: the piece's length and end points.
    static func clip(_ a: Point, _ b: Point, x0: Double, y0: Double, x1: Double, y1: Double) -> (length: Double, p: Point, q: Point) {
        let dx = b.x - a.x, dy = b.y - a.y
        var t0 = 0.0, t1 = 1.0
        for (p, q) in [(-dx, a.x - x0), (dx, x1 - a.x), (-dy, a.y - y0), (dy, y1 - a.y)] {
            if p == 0 {
                if q < 0 { return (0, a, a) }
            } else {
                let r = q / p
                if p < 0 { t0 = max(t0, r) } else { t1 = min(t1, r) }
            }
            if t1 <= t0 { return (0, a, a) }
        }
        return ((t1 - t0) * (dx * dx + dy * dy).squareRoot(), Point(a.x + t0 * dx, a.y + t0 * dy), Point(a.x + t1 * dx, a.y + t1 * dy))
    }

    /// Open-face neighbours of cell k (face neighbours sharing an open face; diagonal ones reached through an open
    /// face path), so merges and transfers never cross a wall.
    func connectedNeighbours(_ k: Int, ax: [Double], ay: [Double], kappa: [Double]) -> [Int] {
        let i = k % nx, j = k / nx
        var out: [Int] = []
        out.reserveCapacity(8)
        let right = i < nx - 1 && ax[i + 1 + (nx + 1) * j] > 0 && kappa[k + 1] > 0
        let left = i > 0 && ax[i + (nx + 1) * j] > 0 && kappa[k - 1] > 0
        let up = j < ny - 1 && ay[i + nx * (j + 1)] > 0 && kappa[k + nx] > 0
        let down = j > 0 && ay[i + nx * j] > 0 && kappa[k - nx] > 0
        if right { out.append(k + 1) }
        if left { out.append(k - 1) }
        if up { out.append(k + nx) }
        if down { out.append(k - nx) }
        func diag(_ di: Int, _ dj: Int, _ viaX: Bool, _ viaY: Bool) {
            let a = i + di, b = j + dj
            guard a >= 0 && a < nx && b >= 0 && b < ny else { return }
            let m = a + nx * b
            guard kappa[m] > 0 else { return }
            // via the x-neighbour (a, j) then its y-face, or via the y-neighbour (i, b) then its x-face.
            let xn = a + nx * j, yn = i + nx * b
            let pathX = viaX && ay[a + nx * max(j, b)] > 0 && kappa[xn] > 0
            let pathY = viaY && ax[max(i, a) + (nx + 1) * b] > 0 && kappa[yn] > 0
            if pathX || pathY { out.append(m) }
        }
        diag(1, 1, right, up); diag(-1, 1, left, up); diag(1, -1, right, down); diag(-1, -1, left, down)
        return out
    }

    mutating func buildGroups() {
        let n = nx * ny
        var parent = Array(0..<n)
        func find(_ a: Int) -> Int {
            var a = a
            while parent[a] != a { parent[a] = parent[parent[a]]; a = parent[a] }
            return a
        }
        func union(_ a: Int, _ b: Int) { let ra = find(a), rb = find(b); if ra != rb { parent[ra] = rb } }
        var small: [Int] = []
        for k in 0..<n where kappa[k] > 0 && (kappa[k] < Self.smallThreshold || forced.contains(k)) { small.append(k) }
        var neighbourCache: [Int: [Int]] = [:]
        func nb(_ k: Int) -> [Int] {
            if let c = neighbourCache[k] { return c }
            let c = connectedNeighbours(k, ax: ax, ay: ay, kappa: kappa)
            neighbourCache[k] = c
            return c
        }
        for k in small {
            var best = -1, bk = -1.0
            let isForced = forced.contains(k)
            for m in nb(k) where kappa[m] > bk && !(isForced && forced.contains(m)) { bk = kappa[m]; best = m }
            if best < 0 { for m in nb(k) where kappa[m] > bk { bk = kappa[m]; best = m } }
            if best >= 0 { union(k, best) }
        }
        // Groups still under the threshold link again to the fullest connected cell next to any member.
        if !small.isEmpty {
            for _ in 0..<10 {
                var members: [Int: [Int]] = [:]
                for k in small { members[find(k), default: []].append(k) }
                // Include the non-small cells joined to those roots.
                var roots = Set(members.keys)
                for k in small { for m in nb(k) where roots.contains(find(m)) && !members[find(m)]!.contains(m) { members[find(m)]!.append(m) } }
                var changed = false
                for (root, mem) in members {
                    let tot = mem.reduce(0.0) { $0 + kappa[$1] }
                    if tot >= Self.smallThreshold { continue }
                    var best = -1, bk = -1.0
                    for k in mem { for m in nb(k) where find(m) != find(root) && kappa[m] > bk { bk = kappa[m]; best = m } }
                    if best >= 0 { union(root, best); changed = true; roots.insert(find(root)) }
                }
                if !changed { break }
            }
        }
        var byRoot: [Int: [Int]] = [:]
        var involved = Set<Int>()
        for k in small { involved.insert(k); involved.insert(find(k)) }
        for k in 0..<n where kappa[k] > 0 && involved.contains(find(k)) { byRoot[find(k), default: []].append(k) }
        groups = byRoot.values.filter { $0.count > 1 }.map { $0.sorted() }.sorted { $0[0] < $1[0] }
        // Slivers: small cells, alone or in a group, still under the threshold, which means sealed off from every bigger
        // cell (a crumb of gas trapped between pieces).
        sliver = [Bool](repeating: false, count: n)
        for g in groups where g.reduce(0.0, { $0 + kappa[$1] }) < Self.smallThreshold { for k in g { sliver[k] = true } }
        for k in small where kappa[k] < Self.smallThreshold && find(k) == k && byRoot[k].map({ $0.count <= 1 }) ?? true { sliver[k] = true }
        // Geometric time-step factor: (open outside faces) / (2 x group volume), at least 1.
        var unitOf = [Int](repeating: -1, count: n)
        for (gi, g) in groups.enumerated() { for k in g { unitOf[k] = gi } }
        func same(_ a: Int, _ b: Int) -> Bool { unitOf[a] >= 0 && unitOf[a] == unitOf[b] }
        func factor(_ cells: [Int]) -> Double {
            var sx = 0.0, sy = 0.0, kt = 0.0
            for k in cells {
                let i = k % nx, j = k / nx
                kt += kappa[k]
                if !(i > 0 && same(k, k - 1)) { sx += ax[i + (nx + 1) * j] }
                if !(i < nx - 1 && same(k, k + 1)) { sx += ax[i + 1 + (nx + 1) * j] }
                if !(j > 0 && same(k, k - nx)) { sy += ay[i + nx * j] }
                if !(j < ny - 1 && same(k, k + nx)) { sy += ay[i + nx * (j + 1)] }
            }
            return max(sx, sy) / (2 * kt)
        }
        rimCells = []
        for k in 0..<n where kappa[k] > 0 && kappa[k] < Self.smallThreshold && unitOf[k] < 0 && nb(k).isEmpty {
            let i = k % nx, j = k / nx
            let edge = (i == 0 && ax[(nx + 1) * j] > 0) || (i == nx - 1 && ax[nx + (nx + 1) * j] > 0)
                || (j == 0 && ay[i] > 0) || (j == ny - 1 && ay[i + nx * ny] > 0)
            if edge { rimCells.append(k) }
        }
        let rim = Set(rimCells)
        var gmax = 1.0
        for g in groups { gmax = max(gmax, factor(g)) }
        for k in 0..<n where kappa[k] > 0 && kappa[k] < 1 && unitOf[k] < 0 && !rim.contains(k) { gmax = max(gmax, factor([k])) }
        geomFactor = gmax
    }

    /// Give every merge group one shared state.
    mutating func equalizeGroups() {
        for g in groups {
            var sr = 0.0, sm = 0.0, sn = 0.0, se = 0.0, st = 0.0, sk = 0.0
            for k in g { let w = kappa[k]; sr += w * rho[k]; sm += w * mx[k]; sn += w * my[k]; se += w * en[k]; st += w * tr[k]; sk += w }
            for k in g { rho[k] = sr / sk; mx[k] = sm / sk; my[k] = sn / sk; en[k] = se / sk; tr[k] = st / sk }
        }
    }

    // MARK: totals

    /// Total gas energy, mass and pocket-gas mass in the grid (per metre of depth).
    func totals() -> (energy: Double, mass: Double, tracer: Double, volume: Double) {
        var e = 0.0, m = 0.0, t = 0.0, v = 0.0
        for k in 0..<(nx * ny) where kappa[k] > 0 {
            let w = kappa[k]
            e += w * en[k]; m += w * rho[k]; t += w * tr[k]; v += w
        }
        let a = h * h
        return (e * a, m * a, t * a, v * a)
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
            let p = max((gamma - 1) * (en[k] - 0.5 * r * (u * u + v * v)), Self.pFloor)
            let c = (gamma * p / r).squareRoot()
            sx = max(sx, abs(u) + c); sy = max(sy, abs(v) + c)
        }
        return cfl / (sx / h + sy / h) / geomFactor
    }

    // MARK: flux step

    /// Fill xr...xt with the cell amounts after one flux step of size dt (both directions from the current state).
    /// The caller may add wall terms to them, then calls `finish()`.
    mutating func fluxStep(_ dt: Double) {
        let n = nx * ny
        for k in 0..<n {
            let w = kappa[k]
            xr[k] = w * rho[k]; xm[k] = w * mx[k]; xn[k] = w * my[k]; xe[k] = w * en[k]; xt[k] = w * tr[k]
        }
        GasClock.end(3)
        sweep(x: true, dt)
        GasClock.end(4)
        sweep(x: false, dt)
        GasClock.end(5)
    }

    private mutating func sweep(x isX: Bool, _ dt: Double) {
        let n = isX ? nx : ny
        let lines = isX ? ny : nx
        // Watched faces by line: x-face i + (nx + 1) j sits between local cells i + 1 and i + 2 of line j (flux slot
        // c = i + 1); y-face i + nx j likewise in line i, slot c = j + 1.
        var watched: [Int: [(c: Int, slot: Int, sign: Double)]] = [:]
        for w in isX ? watchX : watchY {
            let line = isX ? w.face / (nx + 1) : w.face % nx
            let c = (isX ? w.face % (nx + 1) : w.face / nx) + 1
            watched[line, default: []].append((c, w.slot, w.sign))
        }
        // Lines only read the start-of-step state and each writes its own cells, so they can run in bands on several
        // threads. The sums that span lines are kept per line and added afterwards in line order, so every number is
        // bit-identical to one thread (research/perf-profile/GAS_SPEEDUP.md).
        let bands = nx * ny >= Self.sweepThreadMinimum ? max(1, min(Self.sweepBands, lines)) : 1
        var watchStart = [Int](repeating: 0, count: lines)
        var watchList: [(c: Int, sign: Double)] = []
        var watchRange = [Range<Int>](repeating: 0..<0, count: lines)
        for line in 0..<lines {
            watchStart[line] = watchList.count
            for w in watched[line] ?? [] { watchList.append((w.c, w.sign)) }
            watchRange[line] = watchStart[line]..<watchList.count
        }
        var watchTerm = [Double](repeating: 0, count: watchList.count)
        var books = [SIMD3<Double>](repeating: .zero, count: lines)
        var fallbacks = [Int](repeating: 0, count: bands)
        kappa.withUnsafeBufferPointer { kappa in
        rho.withUnsafeBufferPointer { rho in
        mx.withUnsafeBufferPointer { mx in
        my.withUnsafeBufferPointer { my in
        en.withUnsafeBufferPointer { en in
        tr.withUnsafeBufferPointer { tr in
        ax.withUnsafeBufferPointer { ax in
        ay.withUnsafeBufferPointer { ay in
        xr.withUnsafeMutableBufferPointer { xr in
        xm.withUnsafeMutableBufferPointer { xm in
        xn.withUnsafeMutableBufferPointer { xn in
        xe.withUnsafeMutableBufferPointer { xe in
        xt.withUnsafeMutableBufferPointer { xt in
        watchList.withUnsafeBufferPointer { watchList in
        watchRange.withUnsafeBufferPointer { watchRange in
        watchTerm.withUnsafeMutableBufferPointer { watchTerm in
        books.withUnsafeMutableBufferPointer { books in
        fallbacks.withUnsafeMutableBufferPointer { fallbacks in
            let kernel = SweepKernel(isX: isX, nx: nx, n: n, lines: lines, bands: bands, g: gamma, dt: dt, h: h,
                                     kappa: kappa, rho: rho, mx: mx, my: my, en: en, tr: tr, ax: ax, ay: ay,
                                     xr: xr, xm: xm, xn: xn, xe: xe, xt: xt, watchList: watchList, watchRange: watchRange,
                                     watchTerm: watchTerm, books: books, fallbacks: fallbacks)
            if bands == 1 { kernel.run(0) } else { DispatchQueue.concurrentPerform(iterations: bands, execute: kernel.run) }
        } } } } } } } } } } } } } } } } } }
        for count in fallbacks { slopeFallbacks += count }
        if GasClock.enabled { GasClock.watchedTerms += watchList.count; GasClock.fallbacks += fallbacks.reduce(0, +) }
        for line in 0..<lines {
            if let ws = watched[line] { for (k, w) in ws.enumerated() { watchedFlow[w.slot] += watchTerm[watchStart[line] + k] } }
            outMass += books[line].x
            outEnergy += books[line].y
            outTracer += books[line].z
        }
    }

    /// Extensive amounts back to per-volume averages; merge groups share one state. Floor clamps are counted.
    mutating func finish() {
        var grouped = [Bool](repeating: false, count: nx * ny)
        for grp in groups {
            var sr = 0.0, sm = 0.0, sn = 0.0, se = 0.0, st = 0.0, sk = 0.0
            for k in grp { sr += xr[k]; sm += xm[k]; sn += xn[k]; se += xe[k]; st += xt[k]; sk += kappa[k]; grouped[k] = true }
            for k in grp { rho[k] = sr / sk; mx[k] = sm / sk; my[k] = sn / sk; en[k] = se / sk; tr[k] = st / sk }
        }
        for k in 0..<(nx * ny) where kappa[k] > 0 && !grouped[k] {
            let w = kappa[k]
            rho[k] = xr[k] / w; mx[k] = xm[k] / w; my[k] = xn[k] / w; en[k] = xe[k] / w; tr[k] = xt[k] / w
        }
        let area = h * h
        for k in rimCells {
            let w = kappa[k] * area
            outMass += w * (rho[k] - ambientRho); outEnergy += w * (en[k] - ambientEnergy); outTracer += w * tr[k]
            rho[k] = ambientRho; mx[k] = 0; my[k] = 0; en[k] = ambientEnergy; tr[k] = 0
        }
        repairPositivity()
    }

    /// Positivity repair, also run after gas is moved by hand (crack flow).
    mutating func repairPositivity() {
        let g = gamma, area = h * h
        // Positivity repair. A cell that ran out of mass stops (its momentum is dropped). A cell whose pressure went
        // non-positive keeps its total energy and gives up speed instead, so a nearly empty cell can never be left
        // with a huge velocity. Energy added by a repair is counted in floorEnergy and reported; it is not hidden in the
        // books, so it shows up as ledger error.
        let eFloor = Self.pFloor / (g - 1)
        for k in 0..<(nx * ny) where kappa[k] > 0 {
            if rho[k] <= Self.rhoFloor || !rho[k].isFinite || !en[k].isFinite || !mx[k].isFinite || !my[k].isFinite {
                floorClamps += 1
                let fixed = max(en[k].isFinite ? en[k] : 0, eFloor)
                floorEnergy += (fixed - (en[k].isFinite ? en[k] : 0)) * kappa[k] * area
                rho[k] = max(rho[k].isFinite ? rho[k] : 0, Self.rhoFloor); mx[k] = 0; my[k] = 0; en[k] = fixed
            }
            tr[k] = min(rho[k], max(0, tr[k]))
            let kin = 0.5 * (mx[k] * mx[k] + my[k] * my[k]) / rho[k]
            if (g - 1) * (en[k] - kin) <= Self.pFloor {
                floorClamps += 1
                if en[k] > 2 * eFloor {
                    let scale = ((en[k] - eFloor) / kin).squareRoot()
                    mx[k] *= scale; my[k] *= scale
                } else {
                    floorEnergy += (eFloor - en[k]) * kappa[k] * area
                    mx[k] = 0; my[k] = 0; en[k] = eFloor
                }
            }
        }
    }

    // MARK: numerics

    @inline(__always) static func vanLeer(_ a: Double, _ b: Double) -> Double {
        let ab = a * b
        return ab > 0 ? 2 * ab / (a + b) : 0
    }

    /// HLLC flux with Einfeldt / Roe-average wave speeds (as the prototype's Euler2D.hllc).
    @inline(__always)
    static func hllc(_ rL: Double, _ uL: Double, _ vL: Double, _ pL: Double,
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

    /// Wall pressure from the exact 1D piston problem (Toro ch. 4): gas state (rho, u toward the wall, p) against a wall
    /// moving at wallU (positive = away from the gas... same sign convention as u). Returns 0 if the wall outruns the gas.
    static func pistonPressure(rho: Double, u: Double, p: Double, wallU: Double, gamma g: Double) -> Double {
        let c = (g * p / rho).squareRoot()
        let du = u - wallU
        if du <= -2 * c / (g - 1) { return 0 }
        var ps = max(1e-12 * p, p + rho * c * du)
        for _ in 0..<60 {
            let fd = riemannF(ps, rho: rho, p: p, g)
            let pn = max(1e-14 * p, ps - (fd.0 - du) / fd.1)
            if abs(pn - ps) <= 1e-15 * (pn + ps) { ps = pn; break }
            ps = pn
        }
        return ps
    }

    @inline(__always) private static func riemannF(_ ps: Double, rho: Double, p: Double, _ g: Double) -> (Double, Double) {
        let c = (g * p / rho).squareRoot()
        if ps > p {
            let a = 2 / ((g + 1) * rho), b = (g - 1) / (g + 1) * p
            let q = (a / (ps + b)).squareRoot()
            return ((ps - p) * q, q * (1 - 0.5 * (ps - p) / (b + ps)))
        } else {
            let pr = ps / p
            return (2 * c / (g - 1) * (pow(pr, (g - 1) / (2 * g)) - 1), 1 / (rho * c) * pow(pr, -(g + 1) / (2 * g)))
        }
    }
}

/// One direction of the flux step, for a band of grid lines. The pointers stay valid for the synchronous dispatch;
/// bands write disjoint cells and disjoint per-line slots.
private struct SweepKernel: @unchecked Sendable {
    let isX: Bool
    let nx: Int, n: Int, lines: Int, bands: Int
    let g: Double, dt: Double, h: Double
    let kappa, rho, mx, my, en, tr, ax, ay: UnsafeBufferPointer<Double>
    let xr, xm, xn, xe, xt: UnsafeMutableBufferPointer<Double>
    let watchList: UnsafeBufferPointer<(c: Int, sign: Double)>
    let watchRange: UnsafeBufferPointer<Range<Int>>
    let watchTerm: UnsafeMutableBufferPointer<Double>
    let books: UnsafeMutableBufferPointer<SIMD3<Double>>
    let fallbacks: UnsafeMutableBufferPointer<Int>

    func run(_ band: Int) {
        let cap = n + 4
        var lr = [Double](repeating: 0, count: cap), lu = lr, lv = lr, lp = lr, lk = lr, la = lr, ls = lr
        var wLr = lr, wLu = lr, wLv = lr, wLp = lr, wLs = lr, wRr = lr, wRu = lr, wRv = lr, wRp = lr, wRs = lr
        var f0 = lr, f1 = lr, f2 = lr, f3 = lr, f4 = lr
        let s = dt / h
        let half = 0.5 * dt / h
        var fallbackCount = 0
        for line in (lines * band / bands)..<(lines * (band + 1) / bands) {
            @inline(__always) func cell(_ c: Int) -> Int { isX ? (c - 2) + nx * line : line + nx * (c - 2) }
            for c in 2..<(n + 2) {
                let k = cell(c)
                let kap = kappa[k]
                lk[c] = kap
                if kap > 0 {
                    let r = rho[k], un = (isX ? mx[k] : my[k]) / r, ut = (isX ? my[k] : mx[k]) / r
                    lr[c] = r; lu[c] = un; lv[c] = ut
                    lp[c] = (g - 1) * (en[k] - 0.5 * r * (un * un + ut * ut))
                    ls[c] = tr[k] / r
                } else {
                    lr[c] = 1; lu[c] = 0; lv[c] = 0; lp[c] = 1; ls[c] = 0
                }
            }
            for c in 1..<(n + 2) { la[c] = isX ? ax[(c - 1) + (nx + 1) * line] : ay[line + nx * (c - 1)] }
            // Outflow ghosts: copies of the edge cell.
            for gc in 0...1 { lk[gc] = 1; lr[gc] = lr[2]; lu[gc] = lu[2]; lv[gc] = lv[2]; lp[gc] = lp[2]; ls[gc] = ls[2] }
            for gc in (n + 2)...(n + 3) { lk[gc] = 1; lr[gc] = lr[n + 1]; lu[gc] = lu[n + 1]; lv[gc] = lv[n + 1]; lp[gc] = lp[n + 1]; ls[gc] = ls[n + 1] }
            for c in 1..<(n + 3) {
                let r = lr[c], u = lu[c], v = lv[c], p = lp[c], q = ls[c]
                let full = lk[c - 1] == 1 && lk[c] == 1 && lk[c + 1] == 1
                var dr = 0.0, du = 0.0, dv = 0.0, dp = 0.0, dq = 0.0
                if full {
                    dr = GasFlowGrid.vanLeer(r - lr[c - 1], lr[c + 1] - r)
                    du = GasFlowGrid.vanLeer(u - lu[c - 1], lu[c + 1] - u)
                    dv = GasFlowGrid.vanLeer(v - lv[c - 1], lv[c + 1] - v)
                    dp = GasFlowGrid.vanLeer(p - lp[c - 1], lp[c + 1] - p)
                    dq = GasFlowGrid.vanLeer(q - ls[c - 1], ls[c + 1] - q)
                }
                var er = u * dr + r * du, eu = u * du + dp / r, ev = u * dv, ep = g * p * du + u * dp, eq = u * dq
                var mr = r - 0.5 * dr - half * er, mp = p - 0.5 * dp - half * ep
                var pr = r + 0.5 * dr - half * er, pp = p + 0.5 * dp - half * ep
                if mr <= GasFlowGrid.rhoFloor || pr <= GasFlowGrid.rhoFloor || mp <= GasFlowGrid.pFloor || pp <= GasFlowGrid.pFloor {
                    fallbackCount += 1
                    dr = 0; du = 0; dv = 0; dp = 0; dq = 0; er = 0; eu = 0; ev = 0; ep = 0; eq = 0
                    mr = r; pr = r; mp = p; pp = p
                }
                wLr[c] = mr; wLu[c] = u - 0.5 * du - half * eu; wLv[c] = v - 0.5 * dv - half * ev; wLp[c] = mp
                wLs[c] = q - 0.5 * dq - half * eq
                wRr[c] = pr; wRu[c] = u + 0.5 * du - half * eu; wRv[c] = v + 0.5 * dv - half * ev; wRp[c] = pp
                wRs[c] = q + 0.5 * dq - half * eq
            }
            for c in 1..<(n + 2) {
                if la[c] > 0 {
                    let f = GasFlowGrid.hllc(wRr[c], wRu[c], wRv[c], wRp[c], wLr[c + 1], wLu[c + 1], wLv[c + 1], wLp[c + 1], gamma: g)
                    f0[c] = f.0; f1[c] = f.1; f2[c] = f.2; f3[c] = f.3
                    f4[c] = f.0 * (f.0 >= 0 ? min(1, max(0, wRs[c])) : min(1, max(0, wLs[c + 1])))
                } else {
                    f0[c] = 0; f1[c] = 0; f2[c] = 0; f3[c] = 0; f4[c] = 0
                }
            }
            // Books for the grid's outer edges (positive = out of the grid).
            let edge = dt * h
            for k in watchRange[line] {
                let w = watchList[k]
                watchTerm[k] = w.sign * edge * la[w.c] * f0[w.c]
            }
            books[line] = SIMD3(edge * (la[n + 1] * f0[n + 1] - la[1] * f0[1]),
                                edge * (la[n + 1] * f3[n + 1] - la[1] * f3[1]),
                                edge * (la[n + 1] * f4[n + 1] - la[1] * f4[1]))
            for c in 2..<(n + 2) {
                let k = cell(c)
                if lk[c] == 0 { continue }
                let aL = la[c - 1], aR = la[c]
                xr[k] -= s * (aR * f0[c] - aL * f0[c - 1])
                let dn = s * (aR * f1[c] - aL * f1[c - 1])
                let dt2 = s * (aR * f2[c] - aL * f2[c - 1])
                if isX { xm[k] -= dn; xn[k] -= dt2 } else { xn[k] -= dn; xm[k] -= dt2 }
                xe[k] -= s * (aR * f3[c] - aL * f3[c - 1])
                xt[k] -= s * (aR * f4[c] - aL * f4[c - 1])
            }
        }
        fallbacks[band] = fallbackCount
    }
}
