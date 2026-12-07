import Foundation

// Stage 5 of the coupling plan (COUPLING.md): a crack opens in the deforming solid and gas vents through it.
//
// The crack path is chosen in advance: a radial seam of duplicated nodes (crackedRing in TriSolid.swift).
// This is a test of the coupling, not a model of where real metal tears. The seam goes through three modes:
// 1. sealed: the two sides of the seam are tied and move as one node. The gas sees a closed wall.
// 2. orifice: the tie is released (by a plastic-strain limit, or by hand in a test). While the narrowest
//    gap is under `openCells` gas cells wide (6 since Dec 6, was 2), the gas grid still sees a closed wall through the seam
//    midpoints, and gas crosses by the orifice formula: choked or subsonic flow through a slot as wide as
//    the narrowest gap, times a discharge coefficient (`coefficient`: by default the papers' sharp-edged
//    plane-slit values against back-pressure ratio, see sharpSlitCd below; or a fixed number). Mass, momentum and energy are moved exactly from
//    the cells at one mouth of the crack to the cells at the other, so gas totals are kept to round-off.
// 3. resolved: once the gap is wide enough, the outline becomes one loop round the opened ring, the cells
//    in the gap are uncovered (stage 4 remap, exact) and the gas flows through the gap on the grid.
// Not modelled: the jet's push back on the crack faces while in orifice mode (the gas sees the closed
// midpoint wall instead), and gas inside the narrow gap.

enum CrackMode { case sealed, orifice, resolved }

enum OrificeCoefficient { case fixed(Double), sharpSlit }

/// Discharge coefficient of a sharp-edged slit in a plane wall (inviscid, 90 degree edge, plane flow), against
/// the ratio r of back pressure to upstream stagnation pressure. Three pieces, each from a paper:
/// - r <= 0.1: 0.8489, the value of Kosolapov & Sivoborod (1984) formula (1.3) at r = 0.1. Their formula is
///   stated for r from 0.1 up to the critical ratio. It agrees with the fully choked plane-slot value
///   0.84923 of Linfield (2000, Toronto thesis, Tables 2.1 and 2.4), which is reached at r = 0.039.
/// - 0.1 < r <= critical (0.5283 for gamma 1.4): Kosolapov & Sivoborod (1984), Fluid Dynamics (Mekh. Zhidk.
///   Gaza) no. 2, pp. 109-115, formula (1.3), plane slit: mu = k(r) gamma + b(r),
///   k = 1.691 r^3 - 1.686 r^2 + 0.3797 r - 0.07779, b = -2.6218 r^3 + 2.1473 r^2 - 0.5482 r + 0.96189.
/// - r > critical (subsonic): linear between the hodograph values in Jobson (1955), Proc. Inst. Mech. Eng.
///   169, Table 1 (p. 771), computed from the tables of Ferguson & Lighthill (1947), for gamma 1.4 only.
///   0.611 at r = 1 is the incompressible value pi / (pi + 2).
/// The pieces meet with a step at the critical ratio: 0.7472 from the formula, 0.745 from the table (0.3%).
/// Not smoothed. The subsonic table is for gamma 1.4; other gammas use it unchanged (the prototype runs 1.4).
func sharpSlitCd(_ r: Double, gamma g: Double) -> Double {
    let crit = pow(2 / (g + 1), g / (g - 1))
    func kos(_ e: Double) -> Double {
        let k = 1.691 * e * e * e - 1.686 * e * e + 0.3797 * e - 0.07779
        let b = -2.6218 * e * e * e + 2.1473 * e * e - 0.5482 * e + 0.96189
        return k * g + b
    }
    if r <= 0.1 { return kos(0.1) }
    if r <= crit { return kos(r) }
    let rs = jobsonTable1.r, cs = jobsonTable1.c
    if r >= rs[0] { return cs[0] }
    for i in 1..<rs.count where r >= rs[i] {
        let f = (r - rs[i]) / (rs[i - 1] - rs[i])
        return cs[i] + f * (cs[i - 1] - cs[i])
    }
    return cs[cs.count - 1]   // between the table's last point (0.528) and a slightly higher critical ratio
}

/// Jobson (1955) Table 1, contraction coefficient of a slit in a plane wall, gamma 1.4 (read from the page image).
let jobsonTable1: (r: [Double], c: [Double]) = (
    r: [1.000, 0.932, 0.867, 0.805, 0.747, 0.692, 0.639, 0.590, 0.543, 0.528],
    c: [0.611, 0.623, 0.636, 0.650, 0.665, 0.681, 0.699, 0.717, 0.738, 0.745])

struct FlowRecord { let t: Double; let resolved: Bool; let cells: Double; let ideal: Double; let grid: Double; let net: Double }

final class CrackSeam {
    let pairs: [(Int, Int)]            // (original, copy), bore (k = 0) to outside (k = last)
    let copyOf: [Int: Int]
    let openLoop: [Int]
    let midWall: [Int]
    var mode: CrackMode = .sealed
    /// Discharge coefficient of the orifice model. Default: sharp-edged plane slit from the papers
    /// (sharpSlitCd). `.fixed(1)` is the ideal slot (the upper limit), as before.
    var coefficient: OrificeCoefficient = .sharpSlit
    /// Coefficient used on the last orifice step, and (if set to []) a log of (time, coefficient, mass moved).
    var lastCd = 0.0
    var cdLog: [(t: Double, cd: Double, dm: Double)]?
    /// Switch from the orifice model to resolved flow when the narrowest gap reaches this many cells.
    /// 6 since Dec 6 (was 2), at Joey's call (the papers' coefficient for narrow cracks, the grid for big
    /// openings, the cutoff left to judgment). Measured in tear-vent: with cutoffs of 2 and 6 cells the solid
    /// behaves the same (seam strain 0.050, crack 36.1 and 36.3 mm at 0.275 ms); with 12, 24 and 48 the
    /// closed stand-in wall across the gap loads the crack wrongly (seam strain 0.37, 0.77, 0.77). The grid
    /// reads about 14% high at 6 cells (0.970 against the papers' 0.849), falling to about 1% at 48 cells.
    /// 6 is the widest tested cutoff that keeps the solid right; choosing it over flow accuracy is judgment.
    var openCells = 6.0
    /// Release the tie when the mean plastic strain of the triangles touching the seam reaches this. nil = by hand.
    var releaseStrain: Double?
    /// Smallest stencil radius at each mouth, in cells. The radius grows with the gap (at least the gap's
    /// width), so a wide crack draws on enough gas; under 2 cells wide this is the same as before.
    var stencilCells = 2.0
    /// After the switch to the grid, hold the flow through the crack to the orifice formula (papers'
    /// coefficient) while the narrowest gap is under holdCells cells, blending to the grid's own flow from
    /// blendFromCells to holdCells. 0 turns the hold off. Measured: the grid alone reads 0.97 / 0.94 / 0.92 at
    /// 6 / 12 / 24 cells in the ring test, and 0.898 / 0.885 / 0.875 / 0.854 at 6 / 12 / 24 / 48 in steady flow
    /// (side thread, PR 137), against about 0.83 to 0.85 from the papers; about 3% high by 48. The numbers 24
    /// and 48 and the straight-line fade are judgment.
    var holdCells = 48.0
    var blendFromCells = 24.0
    var holdSteps = 0, holdLimitHits = 0, holdBad = 0
    var holdTarget = 0.0, holdGrid = 0.0, holdNet = 0.0
    /// Per-step flow record (set to [] to keep one): ideal = coefficient-1 formula mass, grid = what the grid
    /// moved out of the vessel (resolved only), net = what left after any correction. All signed, per unit depth.
    var flowLog: [FlowRecord]?
    // Ledger and diagnostics.
    var orificeMass = 0.0, orificeEnergy = 0.0
    var chokedSteps = 0, subsonicSteps = 0, reverseSteps = 0, limitHits = 0, badCells = 0
    var releaseTime: Double?, resolveTime: Double?
    var lastWidth = 0.0, lastMdot = 0.0, lastP0 = 0.0, lastPb = 0.0
    private(set) var seamTris: [Int] = []

    init(pairs: [(Int, Int)], openLoop: [Int], midWall: [Int], solid: TriSolid) {
        self.pairs = pairs; self.openLoop = openLoop; self.midWall = midWall
        var m: [Int: Int] = [:]
        for (a, b) in pairs { m[a] = b }
        copyOf = m
        let seamNodes = Set(pairs.flatMap { [$0.0, $0.1] })
        for (t, (a, b, c)) in solid.tri.enumerated() where seamNodes.contains(a) || seamNodes.contains(b) || seamNodes.contains(c) {
            seamTris.append(t)
        }
    }

    /// Narrowest distance between the two sides of the seam.
    func width(_ s: TriSolid) -> Double {
        pairs.reduce(Double.infinity) { min($0, hypot(s.x[$1.0] - s.x[$1.1], s.y[$1.0] - s.y[$1.1])) }
    }

    func meanSeamStrain(_ s: TriSolid) -> Double {
        seamTris.reduce(0.0) { $0 + s.epsP[$1] } / Double(seamTris.count)
    }

    /// Release the tie: from now on the two sides move on their own.
    func release(_ s: TriSolid, time: Double) {
        s.ties = []
        mode = .orifice
        releaseTime = time
    }
}

/// Point in polygon (even-odd rule).
func pointInPolygon(_ px: Double, _ py: Double, _ xs: [Double], _ ys: [Double]) -> Bool {
    var inside = false
    var j = xs.count - 1
    for i in 0..<xs.count {
        if (ys[i] > py) != (ys[j] > py) && px < (xs[j] - xs[i]) * (py - ys[i]) / (ys[j] - ys[i]) + xs[i] { inside.toggle() }
        j = i
    }
    return inside
}

extension DeformCoupler {
    /// Is the centre of cell k inside the mid-wall polygon (inside the vessel)?
    func isInside(_ k: Int, _ s: CrackSeam) -> Bool {
        let c = cellCentre(gas, k)
        return pointInPolygon(c.x, c.y, s.midWall.map { solid.x[$0] }, s.midWall.map { solid.y[$0] })
    }

    /// Gas mass inside and outside the vessel (cells sorted by the mid-wall polygon).
    func regionMass(_ s: CrackSeam) -> (inside: Double, outside: Double) {
        let xs = s.midWall.map { solid.x[$0] }, ys = s.midWall.map { solid.y[$0] }
        var mi = 0.0, mo = 0.0
        let a = gas.dx * gas.dy
        for k in 0..<(gas.nx * gas.ny) where gas.kappa[k] > 0 {
            let c = cellCentre(gas, k), m = gas.kappa[k] * a * gas.rho[k]
            if pointInPolygon(c.x, c.y, xs, ys) { mi += m } else { mo += m }
        }
        return (mi, mo)
    }

    /// Mass-weighted mean state (density, speeds, pressure) of the vessel's gas.
    func insideState(_ s: CrackSeam) -> (rho: Double, p: Double, u: Double, v: Double, volume: Double) {
        let xs = s.midWall.map { solid.x[$0] }, ys = s.midWall.map { solid.y[$0] }
        var m = 0.0, px = 0.0, py = 0.0, e = 0.0, vol = 0.0
        let a = gas.dx * gas.dy
        for k in 0..<(gas.nx * gas.ny) where gas.kappa[k] > 0 {
            let c = cellCentre(gas, k)
            if !pointInPolygon(c.x, c.y, xs, ys) { continue }
            let w = gas.kappa[k] * a
            m += w * gas.rho[k]; px += w * gas.mx[k]; py += w * gas.my[k]; e += w * gas.en[k]; vol += w
        }
        let r = m / vol, u = px / m, v = py / m
        return (r, (gas.gamma - 1) * (e / vol - 0.5 * r * (u * u + v * v)), u, v, vol)
    }

    /// Before each step: release the seam if its strain limit is reached, and open the outline once the
    /// gap is wide enough for the grid.
    func seamBeforeStep(_ s: CrackSeam) {
        if s.mode == .sealed, let lim = s.releaseStrain, s.meanSeamStrain(solid) >= lim {
            s.release(solid, time: gas.time)
        }
        s.lastWidth = s.width(solid)
        if s.mode == .orifice && s.lastWidth >= s.openCells * min(gas.dx, gas.dy) {
            s.mode = .resolved
            s.resolveTime = gas.time
            solid.loops = [s.openLoop]
            remap()
        }
    }

    /// Open cells whose centres are within r of (x, y) and on the given side of the mid-wall polygon.
    private func stencil(_ x: Double, _ y: Double, r: Double, inside: Bool, _ s: CrackSeam) -> [Int] {
        let xs = s.midWall.map { solid.x[$0] }, ys = s.midWall.map { solid.y[$0] }
        let nx = gas.nx, ny = gas.ny, dx = gas.dx, dy = gas.dy
        let i0 = max(0, Int(floor((x - r) / dx))), i1 = min(nx - 1, Int(floor((x + r) / dx)))
        let j0 = max(0, Int(floor((y - r) / dy))), j1 = min(ny - 1, Int(floor((y + r) / dy)))
        var out: [Int] = []
        if i0 > i1 || j0 > j1 { return out }
        for j in j0...j1 { for i in i0...i1 {
            let k = i + nx * j
            if gas.kappa[k] <= 0 { continue }
            let c = cellCentre(gas, k)
            if hypot(c.x - x, c.y - y) > r { continue }
            if pointInPolygon(c.x, c.y, xs, ys) == inside { out.append(k) }
        } }
        return out
    }

    typealias StencilMean = (m: Double, vol: Double, rho: Double, u: Double, v: Double, p: Double)
    /// The orifice formula at the crack as it stands now: mouth stencils, their mean states, direction and
    /// the mass flow (per unit depth) with the seam's coefficient. nil if a stencil is empty.
    struct OrificeRate {
        let cin: [Int], cout: [Int]
        let sIn: StencilMean, sOut: StencilMean
        let forward: Bool, choked: Bool
        let h0: Double, p0: Double, pb: Double, ratio: Double
        let cd: Double, mdot: Double, ue: Double
        let ex: Double, ey: Double
    }

    /// `vessel`: take the inside (upstream) stagnation state from these cells instead of the inner mouth
    /// stencil. The hold uses the whole vessel, since on the grid the gas near the mouth is already speeding
    /// up into the crack, and the papers' coefficient is defined against the reservoir's stagnation state.
    func orificeRate(_ s: CrackSeam, vessel: [Int]? = nil) -> OrificeRate? {
        let pin = s.pairs.first!, pout = s.pairs.last!
        let xi = 0.5 * (solid.x[pin.0] + solid.x[pin.1]), yi = 0.5 * (solid.y[pin.0] + solid.y[pin.1])
        let xo = 0.5 * (solid.x[pout.0] + solid.x[pout.1]), yo = 0.5 * (solid.y[pout.0] + solid.y[pout.1])
        let dl = hypot(xo - xi, yo - yi)
        let ex = (xo - xi) / dl, ey = (yo - yi) / dl            // along the crack, bore to outside
        let r = max(s.stencilCells * min(gas.dx, gas.dy), s.width(solid))
        let cin = stencil(xi, yi, r: r, inside: true, s), cout = stencil(xo, yo, r: r, inside: false, s)
        if cin.isEmpty || cout.isEmpty { return nil }
        let g = gas.gamma, a = gas.dx * gas.dy
        func mean(_ cs: [Int]) -> StencilMean {
            var m = 0.0, mx = 0.0, my = 0.0, e = 0.0, vol = 0.0
            for k in cs { let w = gas.kappa[k] * a; m += w * gas.rho[k]; mx += w * gas.mx[k]; my += w * gas.my[k]; e += w * gas.en[k]; vol += w }
            let rho = m / vol, u = mx / m, v = my / m
            return (m, vol, rho, u, v, (g - 1) * (e / vol - 0.5 * rho * (u * u + v * v)))
        }
        let sIn = mean(cin), sOut = mean(cout)
        func stag(_ q: StencilMean) -> (p0: Double, rho0: Double, h0: Double) {
            let c2 = g * q.p / q.rho, m2 = (q.u * q.u + q.v * q.v) / c2
            let f = 1 + 0.5 * (g - 1) * m2
            return (q.p * pow(f, g / (g - 1)), q.rho * pow(f, 1 / (g - 1)), g / (g - 1) * q.p / q.rho + 0.5 * (q.u * q.u + q.v * q.v))
        }
        let stIn = stag(vessel.map { mean($0) } ?? sIn), stOut = stag(sOut)
        // Flow goes from the side with the higher stagnation pressure.
        let forward = stIn.p0 >= stOut.p0
        let up = forward ? stIn : stOut
        let pb = forward ? sOut.p : sIn.p
        let c0 = ((g - 1) * up.h0).squareRoot()
        let ratio = min(1, pb / up.p0)
        let crit = pow(2 / (g + 1), g / (g - 1))
        let flux: Double, ue: Double
        let choked = ratio <= crit
        if choked {
            flux = pow(2 / (g + 1), (g + 1) / (2 * (g - 1)))
            ue = c0 * (2 / (g + 1)).squareRoot()
        } else {
            flux = (2 / (g - 1) * (pow(ratio, 2 / g) - pow(ratio, (g + 1) / g))).squareRoot()
            ue = c0 * (2 / (g - 1) * (1 - pow(ratio, (g - 1) / g))).squareRoot()
        }
        let width = s.width(solid)
        let cd: Double
        switch s.coefficient {
        case .fixed(let v): cd = v
        case .sharpSlit: cd = sharpSlitCd(ratio, gamma: g)
        }
        let mdot = cd * width * up.rho0 * c0 * flux
        return OrificeRate(cin: cin, cout: cout, sIn: sIn, sOut: sOut, forward: forward, choked: choked,
                           h0: up.h0, p0: up.p0, pb: pb, ratio: ratio, cd: cd, mdot: mdot, ue: ue, ex: ex, ey: ey)
    }

    /// Move mass dm (> 0) of gas from `donors` (total mass donorMass) to `receivers` (total volume recvVol),
    /// with total enthalpy h0 per unit mass. Donors lose mass and energy in proportion to their mass and
    /// momentum in proportion to what they keep; receivers get mass and energy by volume, plus momentum
    /// along the crack at the jet speed when jet is given. Returns the number of cells left with no pressure.
    private func moveGas(_ dm: Double, h0: Double, donors: [Int], donorMass: Double, receivers: [Int], recvVol: Double,
                         jet: (ue: Double, sgn: Double, ex: Double, ey: Double)?) -> Int {
        let g = gas.gamma, a = gas.dx * gas.dy
        let de = dm * h0
        var bad = 0
        for k in donors {
            let w = gas.kappa[k] * a
            let f = w * gas.rho[k] / donorMass
            let rho1 = gas.rho[k] - dm * f / w
            let mx1 = gas.mx[k] * (1 - dm / donorMass), my1 = gas.my[k] * (1 - dm / donorMass)
            let en1 = gas.en[k] - de * f / w
            if !(rho1 > 0) || (g - 1) * (en1 - 0.5 * (mx1 * mx1 + my1 * my1) / rho1) <= 0 { bad += 1 }
            gas.rho[k] = rho1; gas.mx[k] = mx1; gas.my[k] = my1; gas.en[k] = en1
        }
        for k in receivers {
            gas.rho[k] += dm / recvVol
            if let j = jet { gas.mx[k] += dm * j.ue * j.sgn * j.ex / recvVol; gas.my[k] += dm * j.ue * j.sgn * j.ey / recvVol }
            gas.en[k] += de / recvVol
        }
        return bad
    }

    /// Gas through the crack by the orifice formula for one step dt (per unit depth).
    func orificeStep(_ s: CrackSeam, _ dt: Double) {
        guard let q = orificeRate(s) else { s.badCells += 1; return }
        if !q.forward { s.reverseSteps += 1 }
        if q.choked { s.chokedSteps += 1 } else { s.subsonicSteps += 1 }
        s.lastCd = q.cd
        let upMass = q.forward ? q.sIn.m : q.sOut.m
        var dm = q.mdot * dt
        if dm > 0.2 * upMass { dm = 0.2 * upMass; s.limitHits += 1 }
        s.lastMdot = q.mdot; s.lastP0 = q.p0; s.lastPb = q.pb
        s.cdLog?.append((gas.time, q.cd, dm))
        let sgn = q.forward ? 1.0 : -1.0
        s.flowLog?.append(FlowRecord(t: gas.time, resolved: false, cells: s.width(solid) / min(gas.dx, gas.dy),
                                     ideal: sgn * q.mdot / q.cd * dt, grid: .nan, net: sgn * max(dm, 0)))
        if dm <= 0 { return }
        // Take from the upstream cells in proportion to their mass (and their own momentum); give to the
        // downstream cells in proportion to their volume, moving along the crack at the jet speed. (To keep
        // the books of what moved, the jet's momentum is new: the reaction on the walls is not applied, see
        // the header.)
        s.badCells += moveGas(dm, h0: q.h0, donors: q.forward ? q.cin : q.cout, donorMass: upMass,
                              receivers: q.forward ? q.cout : q.cin, recvVol: q.forward ? q.sOut.vol : q.sIn.vol,
                              jet: (q.ue, sgn, q.ex, q.ey))
        s.orificeMass += sgn * dm
        s.orificeEnergy += sgn * (dm * q.h0)
    }

    // MARK: Holding the flow on the grid to the papers' value (Joey's "Build the fix", Dec 6)

    struct HoldStart {
        let cells: [Int]          // open cells inside the mid-wall polygon at the start of the step
        let m0: Double            // their gas mass
        let target: Double        // orifice-formula mass for this step, signed (+ = bore to outside)
        let ideal: Double         // the same with coefficient 1
        let h0: Double, forward: Bool, ue: Double, ex: Double, ey: Double
        let blend: Double         // share left to the grid's own flow (0 = fully held, 1 = grid)
        let cellsAcross: Double
    }

    /// Mass of gas in the given cells.
    private func cellMass(_ cs: [Int]) -> Double {
        let a = gas.dx * gas.dy
        return cs.reduce(0.0) { $0 + gas.kappa[$1] * a * gas.rho[$1] }
    }

    /// Before the gas step, in resolved mode: the target flow for this step, if the crack is narrower than
    /// holdCells (or a flow log is kept).
    func holdBegin(_ s: CrackSeam, _ dt: Double) -> HoldStart? {
        let h = min(gas.dx, gas.dy)
        let n = s.width(solid) / h
        let held = n < s.holdCells
        if !held && s.flowLog == nil { return nil }
        let xs = s.midWall.map { solid.x[$0] }, ys = s.midWall.map { solid.y[$0] }
        var cells: [Int] = []
        for k in 0..<(gas.nx * gas.ny) where gas.kappa[k] > 0 {
            let c = cellCentre(gas, k)
            if pointInPolygon(c.x, c.y, xs, ys) { cells.append(k) }
        }
        guard let q = orificeRate(s, vessel: cells) else { s.holdBad += 1; return nil }
        let sgn = q.forward ? 1.0 : -1.0
        let blend = held ? min(1, max(0, (n - s.blendFromCells) / (s.holdCells - s.blendFromCells))) : 1
        return HoldStart(cells: cells, m0: cellMass(cells), target: sgn * q.mdot * dt, ideal: sgn * q.mdot / q.cd * dt,
                         h0: q.h0, forward: q.forward, ue: q.ue, ex: q.ex, ey: q.ey, blend: blend, cellsAcross: n)
    }

    /// After the gas step, before the remap: correct the flow the grid passed toward the target.
    func holdFinish(_ s: CrackSeam, _ hs: HoldStart) {
        let grid = hs.m0 - cellMass(hs.cells)     // what the grid moved out of the vessel this step
        var corr = (1 - hs.blend) * (grid - hs.target)   // > 0: the grid passed too much; move it back
        if corr != 0 {
            guard let q = orificeRate(s) else { s.holdBad += 1; return }
            // corr > 0 moves gas from the outer mouth back to the inner one, corr < 0 the other way.
            let toInside = corr > 0
            let donors = toInside ? q.cout : q.cin, recv = toInside ? q.cin : q.cout
            let donorMass = toInside ? q.sOut.m : q.sIn.m, recvVol = toInside ? q.sIn.vol : q.sOut.vol
            var dm = abs(corr)
            if dm > 0.2 * donorMass { dm = 0.2 * donorMass; s.holdLimitHits += 1 }
            corr = toInside ? dm : -dm
            // Gas pushed the way the flow goes leaves at the jet speed; gas sent back against it gets no new momentum.
            let downstream = toInside != hs.forward
            let sgn = hs.forward ? 1.0 : -1.0
            s.holdBad += moveGas(dm, h0: hs.h0, donors: donors, donorMass: donorMass, receivers: recv, recvVol: recvVol,
                                 jet: downstream ? (hs.ue, sgn, hs.ex, hs.ey) : nil)
        }
        if hs.blend < 1 { s.holdSteps += 1 }
        s.holdTarget += hs.target; s.holdGrid += grid; s.holdNet += grid - corr
        s.flowLog?.append(FlowRecord(t: gas.time, resolved: true, cells: hs.cellsAcross, ideal: hs.ideal, grid: grid, net: grid - corr))
    }
}
