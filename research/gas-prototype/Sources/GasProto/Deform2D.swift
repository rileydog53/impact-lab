import Foundation

// Stage 4 of the coupling plan (COUPLING.md): a deforming triangle solid (TriSolid) inside the 2D cut-cell
// gas grid (EB2D, unsplit update).
//
// Geometry. The solid's outline is its boundary loops (outer edges counter-clockwise, holes clockwise, so
// the solid is always on the left). Each step the grid is rebuilt from the loops alone:
// - grid nodes are marked solid or gas by counting loop crossings along each grid line;
// - each cell face's covered length comes from walking along it from its start node, switching at every
//   loop crossing;
// - each cut cell's solid area comes from Green's theorem: the loop pieces inside the cell plus the
//   covered part of the cell's right face (the other faces add nothing to the integral of x dy, taken
//   from the cell's left edge).
// Every loop edge piece inside an open cell is a "wall piece": its length, its normal (into the solid)
// and where it sits along its edge.
//
// One coupled step (the traditional scheme, solid sub-stepping inside the gas step):
// 1. Step size from the gas, and no boundary node may move more than a quarter cell.
// 2. Each cut cell's wall pressure from the exact piston problem along the cell's wall normal, with the
//    wall's speed taken from the nodes' last speeds.
// 3. Each wall piece's force (pressure x length x normal) is shared between its edge's two nodes by where
//    the piece sits along the edge. That force is held for the whole step.
// 4. The gas takes its flux step. Then the solid takes its own smaller steps under the held force.
// 5. The gas receives, piece by piece, exactly the opposite impulse, and loses exactly the work the held
//    force did over the nodes' actual movement. So the books between gas and solid close to round-off.
// 6. The grid is rebuilt for the new outline and the gas remapped as in stage 3: a cell the solid
//    swallows hands its contents to its fullest open neighbour, a cell it uncovers joins a merge group.
//
// Not done here: the impedance (light wall) correction of stages 1 and 3. Steel walls don't need it; foil
// would. COUPLING.md lists it for the app version.

struct WallPiece {
    var cell: Int
    var a: Int, b: Int          // edge end nodes (solid on the left of a -> b)
    var loop: Int
    var tMid: Double            // piece midpoint along the edge, 0 at a, 1 at b
    var len: Double
    var nx: Double, ny: Double  // unit normal into the solid
}

final class DeformCoupler {
    let gas: EB2D
    let solid: TriSolid
    private(set) var pieces: [WallPiece] = []
    private(set) var cellP: [Double]          // wall pressure of each cut cell in the current step
    private var nodeIn: [Bool]
    private var coverX: [Double]              // covered length of each vertical face (x-face)
    // Ledger (per unit depth).
    var workOnSolid = 0.0                     // work the gas did on the solid
    var impulseX = 0.0, impulseY = 0.0
    var heatAdded = 0.0
    // Diagnostics.
    var geomMismatch = 0                      // node marks that disagreed with a face walk
    var vanished = 0, uncovered = 0
    var solidSubsteps = 0
    var maxMove = 0.0                         // largest node move in one step, in cells
    var broken = false
    /// Keep the solid where it is (for the still-gas check): it takes no steps.
    var holdSolid = false
    /// Stage 5: a crack seam, if the solid has one (see Crack2D.swift).
    var seam: CrackSeam?

    init(gas: EB2D, solid: TriSolid) {
        self.gas = gas; self.solid = solid
        gas.unsplit = true
        let n = gas.nx * gas.ny
        cellP = .init(repeating: 0, count: n)
        nodeIn = .init(repeating: false, count: (gas.nx + 1) * (gas.ny + 1))
        coverX = .init(repeating: 0, count: (gas.nx + 1) * gas.ny)
        for k in 0..<n { gas.wallX[k] = 0; gas.wallY[k] = 0 }   // walls act through the pieces, not the sweeps
        geometry()
        gas.buildGroups()
    }

    /// Rebuild fractions, apertures and wall pieces from the solid's current outline.
    func geometry() {
        let nx = gas.nx, ny = gas.ny, dx = gas.dx, dy = gas.dy
        let (sx, sy) = outlineXY()
        var hcross = [[Double]](repeating: [], count: ny + 1)
        var vcross = [[Double]](repeating: [], count: nx + 1)
        for lp in solid.loops {
            for e in 0..<lp.count {
                let a = lp[e], b = lp[(e + 1) % lp.count]
                let xa = sx[a], ya = sy[a], xb = sx[b], yb = sy[b]
                let j0 = max(0, Int(floor(min(ya, yb) / dy))), j1 = min(ny, Int(floor(max(ya, yb) / dy)) + 1)
                if j0 <= j1 { for j in j0...j1 {
                    let yl = Double(j) * dy
                    if (ya <= yl) != (yb <= yl) { hcross[j].append(xa + (yl - ya) * (xb - xa) / (yb - ya)) }
                } }
                let i0 = max(0, Int(floor(min(xa, xb) / dx))), i1 = min(nx, Int(floor(max(xa, xb) / dx)) + 1)
                if i0 <= i1 { for i in i0...i1 {
                    let xl = Double(i) * dx
                    if (xa <= xl) != (xb <= xl) { vcross[i].append(ya + (xl - xa) * (yb - ya) / (xb - xa)) }
                } }
            }
        }
        // Node marks and horizontal (y-) faces.
        for j in 0...ny {
            hcross[j].sort()
            let cr = hcross[j]
            var p = 0
            var inside = false
            for i in 0...nx {
                let xl = Double(i) * dx
                while p < cr.count && cr[p] < xl { inside.toggle(); p += 1 }
                nodeIn[i + (nx + 1) * j] = inside
            }
            do {
                // Faces on line j (bottom faces of row j; the top boundary line is j = ny).
                var q = 0
                for i in 0..<nx {
                    let x0 = Double(i) * dx, x1 = x0 + dx
                    var st = nodeIn[i + (nx + 1) * j]
                    while q < cr.count && cr[q] < x0 { q += 1 }
                    var cov = 0.0, last = x0
                    while q < cr.count && cr[q] < x1 {
                        if st { cov += cr[q] - last }
                        last = cr[q]; st.toggle(); q += 1
                    }
                    if st { cov += x1 - last }
                    if st != nodeIn[i + 1 + (nx + 1) * j] { geomMismatch += 1 }
                    gas.ay[i + nx * j] = snap(1 - cov / dx)
                }
            }
        }
        // Vertical (x-) faces.
        for i in 0...nx {
            vcross[i].sort()
            let cr = vcross[i]
            var q = 0
            for j in 0..<ny {
                let y0 = Double(j) * dy, y1 = y0 + dy
                var st = nodeIn[i + (nx + 1) * j]
                while q < cr.count && cr[q] < y0 { q += 1 }
                var cov = 0.0, last = y0
                while q < cr.count && cr[q] < y1 {
                    if st { cov += cr[q] - last }
                    last = cr[q]; st.toggle(); q += 1
                }
                if st { cov += y1 - last }
                if st != nodeIn[i + (nx + 1) * (j + 1)] { geomMismatch += 1 }
                coverX[i + (nx + 1) * j] = cov
                gas.ax[i + (nx + 1) * j] = snap(1 - cov / dy)
            }
        }
        // Wall pieces and Green's-theorem areas.
        let n = nx * ny
        var green = [Double](repeating: 0, count: n)
        var cut = [Bool](repeating: false, count: n)
        var raw: [WallPiece] = []
        for (li, lp) in solid.loops.enumerated() {
            for e in 0..<lp.count {
                let a = lp[e], b = lp[(e + 1) % lp.count]
                let pa = Pt(x: sx[a], y: sy[a]), pb = Pt(x: sx[b], y: sy[b])
                let el = hypot(pb.x - pa.x, pb.y - pa.y)
                let nxe = -(pb.y - pa.y) / el, nye = (pb.x - pa.x) / el
                let i0 = max(0, Int(floor(min(pa.x, pb.x) / dx))), i1 = min(nx - 1, Int(floor(max(pa.x, pb.x) / dx)))
                let j0 = max(0, Int(floor(min(pa.y, pb.y) / dy))), j1 = min(ny - 1, Int(floor(max(pa.y, pb.y) / dy)))
                if i0 > i1 || j0 > j1 { continue }
                for j in j0...j1 { for i in i0...i1 {
                    let x0 = Double(i) * dx, y0 = Double(j) * dy
                    let c = segmentClipInRect(pa, pb, x0: x0, y0: y0, x1: x0 + dx, y1: y0 + dy)
                    if c.length <= 0 { continue }
                    let k = i + nx * j
                    green[k] += (0.5 * (c.p.x + c.q.x) - x0) * (c.q.y - c.p.y)
                    cut[k] = true
                    let t0 = hypot(c.p.x - pa.x, c.p.y - pa.y) / el, t1 = hypot(c.q.x - pa.x, c.q.y - pa.y) / el
                    raw.append(WallPiece(cell: k, a: a, b: b, loop: li, tMid: 0.5 * (t0 + t1), len: c.length, nx: nxe, ny: nye))
                } }
            }
        }
        let area = dx * dy
        for j in 0..<ny { for i in 0..<nx {
            let k = i + nx * j
            let solidA = cut[k] ? green[k] + dx * coverX[i + 1 + (nx + 1) * j] : (nodeIn[i + (nx + 1) * j] ? area : 0)
            gas.kappa[k] = snap(1 - solidA / area)
        } }
        // A face is closed if either neighbour cell is fully covered.
        for j in 0..<ny { for f in 0...nx {
            if (f > 0 && gas.kappa[f - 1 + nx * j] == 0) || (f < nx && gas.kappa[f + nx * j] == 0) { gas.ax[f + (nx + 1) * j] = 0 }
        } }
        for f in 0...ny { for i in 0..<nx {
            if (f > 0 && gas.kappa[i + nx * (f - 1)] == 0) || (f < ny && gas.kappa[i + nx * f] == 0) { gas.ay[i + nx * f] = 0 }
        } }
        pieces = raw.filter { gas.kappa[$0.cell] > 0 }
        var mk = 1.0
        for k in 0..<n where gas.kappa[k] > 0 && gas.kappa[k] < 1 { mk = min(mk, gas.kappa[k]) }
        gas.minKappa = mk
    }

    @inline(__always) private func snap(_ a: Double) -> Double { a < 1e-12 ? 0 : (a > 1 - 1e-12 ? 1 : a) }

    /// Largest difference, over cut cells, between the wall pieces' summed normal x length and what the
    /// cell's apertures say it must be (relative to the cell size). Uniform still gas stays still only if
    /// this is round-off.
    func closureError() -> Double {
        let nx = gas.nx, dx = gas.dx, dy = gas.dy
        var sx = [Double](repeating: 0, count: nx * gas.ny), sy = sx
        for p in pieces { sx[p.cell] += p.nx * p.len; sy[p.cell] += p.ny * p.len }
        var worst = 0.0
        for k in 0..<(nx * gas.ny) where gas.kappa[k] > 0 {
            let i = k % nx, j = k / nx
            let ex = (gas.ax[i + (nx + 1) * j] - gas.ax[i + 1 + (nx + 1) * j]) * dy
            let ey = (gas.ay[i + nx * j] - gas.ay[i + nx * (j + 1)]) * dx
            worst = max(worst, abs(sx[k] - ex) / dx, abs(sy[k] - ey) / dy)
        }
        return worst
    }

    /// Node speed at a point along an edge.
    @inline(__always) private func edgeV(_ p: WallPiece) -> (Double, Double) {
        let t = p.tMid
        let (vxa, vya) = outlineV(p.a), (vxb, vyb) = outlineV(p.b)
        return ((1 - t) * vxa + t * vxb, (1 - t) * vya + t * vyb)
    }

    /// Node positions as the gas sees them. While a crack seam is sealed or leaking only through the
    /// orifice model, the gas sees a closed outline through the midpoint of each seam pair.
    func outlineXY() -> ([Double], [Double]) {
        var px = solid.x, py = solid.y
        if let s = seam, s.mode != .resolved {
            for (a, b) in s.pairs { px[a] = 0.5 * (solid.x[a] + solid.x[b]); py[a] = 0.5 * (solid.y[a] + solid.y[b]) }
        }
        return (px, py)
    }

    @inline(__always) private func outlineV(_ i: Int) -> (Double, Double) {
        if let s = seam, s.mode != .resolved, let b = s.copyOf[i] {
            return (0.5 * (solid.vx[i] + solid.vx[b]), 0.5 * (solid.vy[i] + solid.vy[b]))
        }
        return (solid.vx[i], solid.vy[i])
    }

    /// Put a force on an outline node: on a seam midpoint it is shared half and half by the pair, so the
    /// work it does is the force times the midpoint's move.
    @inline(__always) private func addNodeForce(_ i: Int, _ fx: Double, _ fy: Double) {
        if let s = seam, s.mode != .resolved, let b = s.copyOf[i] {
            solid.fx[i] += 0.5 * fx; solid.fy[i] += 0.5 * fy
            solid.fx[b] += 0.5 * fx; solid.fy[b] += 0.5 * fy
        } else {
            solid.fx[i] += fx; solid.fy[i] += fy
        }
    }

    /// One coupled step. Returns the step size.
    @discardableResult
    func step(maxDt: Double = .infinity) -> Double {
        if broken || solid.broken { broken = true; return 0 }
        let nx = gas.nx, h = min(gas.dx, gas.dy)
        if let s = seam { seamBeforeStep(s) }
        var vmax = 1e-300
        for lp in solid.loops { for i in lp { vmax = max(vmax, hypot(solid.vx[i], solid.vy[i])) } }
        if let s = seam { for (_, b) in s.pairs { vmax = max(vmax, hypot(solid.vx[b], solid.vy[b])) } }
        let dt = min(gas.maxStableDt(), maxDt, 0.25 * h / vmax)
        if !(dt.isFinite && dt > 0) { broken = true; return 0 }
        // Wall pressure per cut cell.
        var nsx = [Double](repeating: 0, count: nx * gas.ny), nsy = nsx, wvn = nsx, ln = nsx
        for p in pieces {
            let (vx, vy) = edgeV(p)
            nsx[p.cell] += p.nx * p.len; nsy[p.cell] += p.ny * p.len
            wvn[p.cell] += (vx * p.nx + vy * p.ny) * p.len    // wall speed into the solid, summed
            ln[p.cell] += p.len
        }
        let g = gas.gamma
        for k in 0..<(nx * gas.ny) where ln[k] > 0 {
            let r = gas.rho[k], u = gas.mx[k] / r, v = gas.my[k] / r
            let pr = max((g - 1) * (gas.en[k] - 0.5 * r * (u * u + v * v)), gas.pFloor)
            let nl = hypot(nsx[k], nsy[k])
            if nl < 1e-9 * ln[k] { cellP[k] = pr; continue }   // pieces cancel (sliver); use the cell pressure
            let ex = nsx[k] / nl, ey = nsy[k] / nl
            let wn = wvn[k] / ln[k]
            cellP[k] = pistonPressure(PrimState(rho: r, u: u * ex + v * ey, p: pr), wallU: wn, gamma: g).p
        }
        // Held nodal forces.
        solid.clearForces()
        for p in pieces {
            let f = cellP[p.cell] * p.len
            let wa = 1 - p.tMid, wb = p.tMid
            addNodeForce(p.a, wa * f * p.nx, wa * f * p.ny)
            addNodeForce(p.b, wb * f * p.nx, wb * f * p.ny)
        }
        extraForce?(solid)
        let area = gas.dx * gas.dy
        gas.beforeFinish = { [self] dts in
            let (x0, y0) = outlineXY()
            if !holdSolid {
                let m = max(1, Int((dts / solid.stableDt()).rounded(.up)))
                for _ in 0..<m { solid.step(dts / Double(m)) }
                solidSubsteps += m
            }
            let (x1, y1) = outlineXY()
            var w = 0.0
            for p in pieces {
                let f = cellP[p.cell] * p.len
                let wa = 1 - p.tMid, wb = p.tMid
                let mx = wa * (x1[p.a] - x0[p.a]) + wb * (x1[p.b] - x0[p.b])
                let my = wa * (y1[p.a] - y0[p.a]) + wb * (y1[p.b] - y0[p.b])
                let work = f * (p.nx * mx + p.ny * my)
                gas.xm[p.cell] -= f * p.nx * dts / area
                gas.xn[p.cell] -= f * p.ny * dts / area
                gas.xe[p.cell] -= work / area
                impulseX += f * p.nx * dts; impulseY += f * p.ny * dts
                w += work
            }
            workOnSolid += w
            for lp in solid.loops { for i in lp {
                maxMove = max(maxMove, hypot(x1[i] - x0[i], y1[i] - y0[i]) / h)
            } }
        }
        var hold: HoldStart?
        if let s = seam, s.mode == .resolved { hold = holdBegin(s, dt) }
        gas.step(dt)
        gas.beforeFinish = nil
        if solid.broken { broken = true; return dt }
        if let s = seam, let hs = hold { holdFinish(s, hs) }
        remap()
        if let s = seam, s.mode == .orifice { orificeStep(s, dt) }
        if gas.hasNaN() { broken = true }
        return dt
    }

    /// Optional extra loads on the solid each step (added after the gas forces).
    var extraForce: ((TriSolid) -> Void)?

    /// Rebuild the grid for the solid's new outline and move the gas onto it conservatively.
    func remap() {
        let n = gas.nx * gas.ny, nx = gas.nx, ny = gas.ny
        let oldK = gas.kappa
        var amt = [(Double, Double, Double, Double)](repeating: (0, 0, 0, 0), count: n)
        for k in 0..<n where oldK[k] > 0 {
            let w = oldK[k]
            amt[k] = (w * gas.rho[k], w * gas.mx[k], w * gas.my[k], w * gas.en[k])
        }
        geometry()
        gas.forced.removeAll()
        for k in 0..<n where oldK[k] > 0 && gas.kappa[k] == 0 {
            let i = k % nx, j = k / nx
            var best = -1, bk = 0.0
            for (di, dj) in [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, 1), (1, -1), (-1, -1)] {
                let a = i + di, b = j + dj
                if a >= 0 && a < nx && b >= 0 && b < ny && gas.kappa[a + nx * b] > bk { bk = gas.kappa[a + nx * b]; best = a + nx * b }
            }
            if best < 0 { broken = true; return }
            let o = amt[k]
            let t = amt[best]
            amt[best] = (t.0 + o.0, t.1 + o.1, t.2 + o.2, t.3 + o.3)
            amt[k] = (0, 0, 0, 0)
            vanished += 1
        }
        for k in 0..<n where gas.kappa[k] > 0 {
            let w = gas.kappa[k]
            if oldK[k] == 0 { gas.forced.insert(k); uncovered += 1 }
            let a = amt[k]
            gas.rho[k] = a.0 / w; gas.mx[k] = a.1 / w; gas.my[k] = a.2 / w; gas.en[k] = a.3 / w
        }
        gas.buildGroups()
        gas.equalizeGroups()
        gas.forced.removeAll()
    }

    /// Add heat q (per unit depth) evenly by volume to the open, uncut cells whose centres are within
    /// radius r of (cx, cy).
    func addHeat(_ q: Double, cx: Double, cy: Double, r: Double) {
        var vol = 0.0
        var sel: [Int] = []
        for k in 0..<(gas.nx * gas.ny) where gas.kappa[k] == 1 {
            let c = cellCentre(gas, k)
            if hypot(c.x - cx, c.y - cy) < r { sel.append(k); vol += gas.dx * gas.dy }
        }
        if vol == 0 { return }
        for k in sel { gas.en[k] += q / vol }
        heatAdded += q
    }

    /// Length-weighted mean wall pressure on loop l in the last step.
    func meanWallPressure(loop l: Int) -> Double {
        var s = 0.0, w = 0.0
        for p in pieces where p.loop == l { s += cellP[p.cell] * p.len; w += p.len }
        return w > 0 ? s / w : 0
    }
}
