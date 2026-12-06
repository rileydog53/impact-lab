import Foundation

// Stage 3 of the coupling plan (COUPLING.md): one moving rigid body in the 2D cut-cell gas grid.
//
// The body is a convex polygon that slides (no rotation) along one direction `dir`, like a piston in a
// channel; only its front face touches the gas. Each coupled step:
// 1. The gas limits the step (its own CFL, and the body may move at most a quarter cell).
// 2. The body's gas force is predicted from every front cell's exact piston problem along the face
//    normal, linearised in the body's speed: F(V) = FA - Z V, Z = sum of gas impedance x face length.
//    The body's mid-step speed is then solved implicitly (impedance scheme, as in the 1D test and
//    Banks, Henshaw & Sjogreen 2013), or explicitly with Z = 0 (traditional scheme).
// 3. The gas takes its split step with the face moving at that mid-step speed. In the default mode the
//    moving face pushes inside each sweep (per-sweep piston pressure, as for fixed walls in stage 2);
//    the difference between the body's impulse and what the sweeps applied is then handed to the front
//    cells, so the gas receives exactly the body's impulse and work: the ledger closes to round-off.
// 4. The body moves by (mid-step speed x dt) and the gas is remapped onto the new cut cells: a cell the
//    face swallows hands its contents to its fullest open neighbour; a newly uncovered cell joins a
//    small-cell group so it fills from gas next to it. Both moves are exact transfers.

final class RigidPiston {
    let mass: Double            // per unit depth (kg/m in SI)
    var v = 0.0                 // speed along dir
    var vLastHalf = 0.0         // mid-step speed of the last step (what the gas saw)
    let backForce: Double       // constant force along dir (per unit depth), e.g. -p0 * width
    var prescribedV: Double?    // if set, the body moves at this speed whatever the gas does
    var workOnBody = 0.0        // total work the gas did on the body
    var impulseOnBody = 0.0
    var maxCorrection = 0.0     // largest |dJ| / |J| handed over after the sweeps
    var broken = false          // set instead of crashing when a run blows up

    init(mass: Double, backForce: Double, prescribedV: Double? = nil) {
        self.mass = mass; self.backForce = backForce; self.prescribedV = prescribedV
        if let p = prescribedV { v = p; vLastHalf = p }
    }
}

@discardableResult
func movingStep(_ gas: EB2D, _ body: RigidPiston, scheme: CouplingScheme = .impedance,
                maxDt: Double = .infinity) -> Double {
    let h = min(gas.dx, gas.dy)
    if body.broken { return 0 }
    var dt = min(gas.maxStableDt(), maxDt)
    let vEst = max(abs(body.v), abs(body.vLastHalf), 1e-300)
    dt = min(dt, 0.25 * h / vEst)
    let d = gas.moveDir
    // Predicted gas force on the body, linearised in the body's speed.
    let vW = scheme == .impedance ? body.vLastHalf : body.v
    var fA = 0.0, z = 0.0
    for k in 0..<(gas.nx * gas.ny) where gas.flen[k] > 0 {
        let r = gas.rho[k], u = gas.mx[k] / r, w = gas.my[k] / r
        let p = max((gas.gamma - 1) * (gas.en[k] - 0.5 * r * (u * u + w * w)), gas.pFloor)
        let pz = pistonPressure(PrimState(rho: r, u: u * d.x + w * d.y, p: p), wallU: vW, gamma: gas.gamma)
        if scheme == .impedance {
            fA += (pz.p + pz.z * vW) * gas.flen[k]; z += pz.z * gas.flen[k]
        } else {
            fA += pz.p * gas.flen[k]
        }
    }
    let vh: Double
    if let pv = body.prescribedV {
        vh = pv
    } else {
        vh = (body.mass * body.v + 0.5 * dt * (fA + body.backForce)) / (body.mass + 0.5 * dt * z)
    }
    if !(dt.isFinite && dt > 0 && vh.isFinite && fA.isFinite) { body.broken = true; return 0 }
    gas.bodyVh = vh
    gas.step(dt)
    let jSweep = gas.sweepImpulseX * d.x + gas.sweepImpulseY * d.y
    var j = jSweep
    if body.prescribedV == nil || !gas.frontInSweeps {
        j = (fA - z * vh) * dt
        let dJ = j - jSweep
        if j != 0 { body.maxCorrection = max(body.maxCorrection, abs(dJ / j)) }
        gas.applyFrontImpulse(dJ, vHalf: vh)
    }
    body.impulseOnBody += j
    body.workOnBody += j * vh
    if body.prescribedV == nil { body.v += (j + body.backForce * dt) / body.mass }
    body.vLastHalf = vh
    if !(body.v.isFinite && j.isFinite) { body.broken = true; return dt }
    gas.moveBody(by: vh * dt)
    return dt
}

/// A straight channel of width w tilted `degrees` to the grid: closed at xi = 0, with a piston whose
/// face is at xi = face (xi runs along the channel, eta across it). Everything outside the channel is
/// solid. Returns the grid and a map from (xi, eta) to grid (x, y).
func makeChannel(degrees: Double, length L: Double, width w: Double, cell h: Double, face: Double,
                 room: Double) -> (EB2D, (Double, Double) -> Pt) {
    let a = degrees * Double.pi / 180
    let d = Pt(x: cos(a), y: sin(a)), e = Pt(x: -sin(a), y: cos(a))
    // Bounding box of the gas region xi in [0, L + room], eta in [-w/2, w/2].
    let corners = [(0.0, -w / 2), (0.0, w / 2), (L + room, -w / 2), (L + room, w / 2)]
    let px = corners.map { $0.0 * d.x + $0.1 * e.x }, py = corners.map { $0.0 * d.y + $0.1 * e.y }
    let ox = 2 * h - px.min()!, oy = 2 * h - py.min()!
    let nx = Int(((px.max()! - px.min()!) / h).rounded(.up)) + 4
    let ny = Int(((py.max()! - py.min()!) / h).rounded(.up)) + 4
    func map(_ xi: Double, _ eta: Double) -> Pt { Pt(x: ox + xi * d.x + eta * e.x, y: oy + xi * d.y + eta * e.y) }
    func box(_ x0: Double, _ x1: Double, _ e0: Double, _ e1: Double) -> ConvexPolygon {
        ConvexPolygon(v: [map(x0, e0), map(x1, e0), map(x1, e1), map(x0, e1)])
    }
    let big = 10 * (L + room + w)
    let solids = [box(-big, big, w / 2, big),          // side wall (everything on one side)
                  box(-big, big, -big, -w / 2),        // side wall (everything on the other side)
                  box(-big, 0, -w / 2, w / 2)]         // closed end
    let gas = EB2D(nx: nx, ny: ny, dx: h, dy: h, solids: solids)
    gas.setAllWalls()
    gas.setBody(shape: box(face, big, -w / 2, w / 2), frontA: map(face, w / 2), frontB: map(face, -w / 2), dir: d)
    return (gas, map)
}
