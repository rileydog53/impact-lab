import Foundation

// Stage 3 gate tests (COUPLING.md): one moving rigid body in the 2D cut-cell gas grid.
// Pass/fail tolerances below were written before the first run.
//   eb-piston: a piston pushed at a set speed into still gas in a channel tilted 30 degrees to the grid
//              (dimensionless, rho = 1, p = 1, piston speed 1). Exact answer: the 1D piston problem.
//              Plateau pressure and gas speed behind the shock within 1%, shock speed within 1%,
//              gas mass to 1e-12, energy books (gas energy change + work the gas did on the piston)
//              to 1e-12 of the gas energy, no NaN, no floor clamps.
//   eb-lid:    the stage 1 (couple-light) test in 2D: a 10 cm air column at 1 atm in its slowest
//              natural mode, closed by a free rigid lid of mass M per area with 1 atm behind it, the
//              channel tilted 30 degrees. Masses from 2 mm steel down to near weightless.
//              PASS needs the impedance scheme stable at every mass with period within 1% of exact,
//              energy books (gas + lid kinetic energy - work by the back pressure) within 1% of the
//              mode's energy, and gas mass to 1e-12. The traditional scheme is reported only.
//   eb-slide (added after the first eb-piston run found the problem, so its tolerance was set after a
//              diagnostic run): gas sliding along a channel tilted 30 degrees at speed 1 must keep sliding;
//              every cell, cut cells included, keeps speed, density and pressure within 1e-9.
// All three use the unsplit update (EB2D.unsplit, see STAGE3.md); the stage 2 split sweeps are reported
// alongside for comparison.

/// Inverse of the channel map: grid point -> (xi, eta).
struct ChannelFrame {
    let o: Pt, d: Pt, e: Pt
    init(_ map: (Double, Double) -> Pt) {
        o = map(0, 0)
        let a = map(1, 0), b = map(0, 1)
        d = Pt(x: a.x - o.x, y: a.y - o.y); e = Pt(x: b.x - o.x, y: b.y - o.y)
    }
    func coords(_ p: Pt) -> (Double, Double) {
        let rx = p.x - o.x, ry = p.y - o.y
        return (rx * d.x + ry * d.y, rx * e.x + ry * e.y)
    }
}

func cellCentre(_ s: EB2D, _ k: Int) -> Pt {
    Pt(x: (Double(k % s.nx) + 0.5) * s.dx, y: (Double(k / s.nx) + 0.5) * s.dy)
}

// MARK: - eb-piston

struct PistonSnapshot { var shock = Double.nan, plateauP = Double.nan, plateauU = Double.nan, face = Double.nan }

/// Shock position along the channel (half-way pressure crossing of cell averages binned by xi) and
/// the plateau between shock and piston face (middle half of it, full cells away from the side walls).
func pistonSnapshot(_ s: EB2D, frame: ChannelFrame, width w: Double, face: Double, p0: Double, pRef: Double) -> PistonSnapshot {
    let h = s.dx
    let nb = Int((face / h).rounded(.up)) + 2
    var sum = [Double](repeating: 0, count: nb), cnt = [Double](repeating: 0, count: nb)
    var cells: [(Double, Double, Double)] = []      // xi, p, u along channel
    for k in 0..<(s.nx * s.ny) where s.kappa[k] > 0 {
        let (xi, eta) = frame.coords(cellCentre(s, k))
        guard xi > 0, xi < face, abs(eta) < 0.5 * w - 1.5 * h else { continue }
        let p = s.pressure(k)
        let u = (s.mx[k] * frame.d.x + s.my[k] * frame.d.y) / s.rho[k]
        let b = Int(xi / h)
        if b >= 0 && b < nb { sum[b] += p; cnt[b] += 1 }
        if s.kappa[k] == 1 { cells.append((xi, p, u)) }
    }
    var out = PistonSnapshot(); out.face = face
    let mid = 0.5 * (p0 + pRef)
    var prevX = Double.nan, prevP = Double.nan
    for b in 0..<nb where cnt[b] > 0 {
        let x = (Double(b) + 0.5) * h, p = sum[b] / cnt[b]
        if p > mid {
            out.shock = prevX.isNaN ? x : prevX + (x - prevX) * (mid - prevP) / (p - prevP)
            break
        }
        prevX = x; prevP = p
    }
    let a = out.shock + 0.25 * (face - out.shock), c = face - 0.25 * (face - out.shock)
    var sp = 0.0, su = 0.0, n = 0.0
    for (xi, p, u) in cells where xi > a && xi < c { sp += p; su += u; n += 1 }
    out.plateauP = sp / n; out.plateauU = su / n
    return out
}

func testEBPiston() {
    print("\n== eb-piston: piston pushed at a set speed into still gas, channel tilted 30 degrees ==")
    print("  method: moving cut cells, the face pushes inside each sweep, gas remapped onto the new cells (Moving2D.swift)")
    let g = gammaAir, p0 = 1.0, r0 = 1.0, vp = -1.0
    let L = 1.0, w = 0.25, h = 1.0 / 160
    let angle = Double(ProcessInfo.processInfo.environment["EB_ANGLE"] ?? "") ?? 30   // diagnostic only
    let (gas, map) = makeChannel(degrees: angle, length: L, width: w, cell: h, face: L, room: 2 * h)
    if angle != 30 { print("  DIAGNOSTIC RUN: channel at \(fmt(angle)) degrees (EB_ANGLE)") }
    let frame = ChannelFrame(map)
    let exact = pistonPressure(PrimState(rho: r0, u: 0, p: p0), wallU: vp, gamma: g)
    let c0 = (g * p0 / r0).squareRoot()
    let shockSpeed = c0 * ((g + 1) / (2 * g) * exact.p / p0 + (g - 1) / (2 * g)).squareRoot()
    print("  grid \(gas.nx) x \(gas.ny), cell \(fmt(h)); channel length \(L), width \(w); piston speed \(-vp) into the gas")
    printGeometryEB(gas)
    print("  exact (1D piston problem): pressure behind the shock \(fmt(exact.p)), gas speed \(fmt(vp)), shock speed \(fmt(shockSpeed))")
    print("  tolerances, set before the run: plateau pressure and speed within 1%, shock speed within 1%,")
    print("  mass to 1e-12, energy books to 1e-12 of the gas energy, no NaN, no floor clamps")
    let body = RigidPiston(mass: 1, backForce: 0, prescribedV: vp)
    gas.unsplit = ProcessInfo.processInfo.environment["EB_SPLIT"] == nil     // diagnostic: stage 2 sweeps
    if !gas.unsplit { print("  DIAGNOSTIC RUN: stage 2 split sweeps (EB_SPLIT)") }
    let t0 = gas.totals()
    printTotals("start", t0)
    var snaps: [(Double, PistonSnapshot)] = []
    let clock = Date()
    for tStop in [0.15, 0.3] {
        while gas.time < tStop - 1e-14 && !body.broken {
            movingStep(gas, body, maxDt: tStop - gas.time)
        }
        let face = L + gas.bodyS
        snaps.append((gas.time, pistonSnapshot(gas, frame: frame, width: w, face: face, p0: p0, pRef: exact.p)))
    }
    let secs = Date().timeIntervalSince(clock)
    if ProcessInfo.processInfo.environment["EB_PROFILE"] != nil {     // diagnostic only
        let face = L + gas.bodyS
        var rows: [Int: (Double, Double, Double, Double)] = [:]
        for k in 0..<(gas.nx * gas.ny) where gas.kappa[k] > 0 {
            let (xi, eta) = frame.coords(cellCentre(gas, k))
            guard abs(eta) < 0.5 * w - 1.5 * h, xi > face - 30 * h else { continue }
            let b = Int(((face - xi) / h).rounded(.down))
            let u = (gas.mx[k] * frame.d.x + gas.my[k] * frame.d.y) / gas.rho[k]
            let r = rows[b] ?? (0, 0, 0, 0)
            rows[b] = (r.0 + gas.rho[k], r.1 + u, r.2 + gas.pressure(k), r.3 + 1)
        }
        print("  profile: cells behind the face (distance in cells), density, speed along channel, pressure")
        for b in rows.keys.sorted() { let r = rows[b]!; print("   \(b)  \(fmt(r.0 / r.3, 5))  \(fmt(r.1 / r.3, 5))  \(fmt(r.2 / r.3, 5))") }
    }
    let t1 = gas.totals()
    printTotals("end  ", t1)
    printGuardsEB(gas)
    print("  face moved \(fmt(gas.bodyS)) (exact \(fmt(vp * 0.3))); cells swallowed by the face \(gas.vanishedTransfers); \(fmt(secs, 3)) s")
    for (t, s) in snaps {
        print("  t = \(fmt(t, 4)): shock at xi = \(fmt(s.shock)) (exact \(fmt(L - shockSpeed * t))), plateau pressure \(fmt(s.plateauP)), plateau speed \(fmt(s.plateauU))")
    }
    let sA = snaps[0].1, sB = snaps[1].1
    let speed = (sA.shock - sB.shock) / (snaps[1].0 - snaps[0].0)
    let ePErr = sB.plateauP / exact.p - 1, eUErr = sB.plateauU / vp - 1, eSErr = speed / shockSpeed - 1
    print("  shock speed from the two times \(fmt(speed)) (error \(fmt(100 * eSErr, 3))%); plateau pressure error \(fmt(100 * ePErr, 3))%, speed error \(fmt(100 * eUErr, 3))%")
    let massErr = abs(t1.mass - t0.mass) / t0.mass
    let books = abs(t1.energy - t0.energy + body.workOnBody) / t0.energy
    print("  gas energy change \(fmtE(t1.energy - t0.energy)), work the gas did on the piston \(fmtE(body.workOnBody)); books off by \(fmtE(books)); mass drift \(fmtE(massErr))")
    verdict("eb-piston", !body.broken && !gas.hasNaN(), "no NaN, run finished")
    verdict("eb-piston", abs(ePErr) < 0.01 && abs(eUErr) < 0.01, "plateau pressure and gas speed within 1% of the 1D piston answer")
    verdict("eb-piston", abs(eSErr) < 0.01, "shock speed within 1% of the 1D piston answer")
    verdict("eb-piston", massErr < 1e-12, "gas mass kept to 1e-12")
    verdict("eb-piston", books < 1e-12, "energy books close to 1e-12 (gas energy change = minus the work done on the piston)")
    verdict("eb-piston", gas.floorClamps == 0, "no floor clamps")
}

// MARK: - eb-lid

/// Free rigid lid on a 2D air channel in its slowest mode (the 2D version of runMode).
func runLid(mass M: Double, degrees: Double = 30, L: Double = 0.1, w: Double = 0.02, cells: Int = 80,
            eps: Double = 0.01, periods: Double = 4, scheme: CouplingScheme, frontInSweeps: Bool = true) -> (ModeRun, Double, Int) {
    let g = gammaAir, h = L / Double(cells)
    let c0 = (g * airP0 / airRho0).squareRoot()
    let x = modeRoot(airRho0 * L / M), k = x / L, omega = c0 * k
    let B = -eps * airP0 / (airRho0 * c0 * c0 * k)
    let xiL = B * sin(k * L)
    let (gas, map) = makeChannel(degrees: degrees, length: L, width: w, cell: h, face: L + xiL, room: 2 * h)
    gas.frontInSweeps = frontInSweeps
    gas.unsplit = true
    let frame = ChannelFrame(map)
    for kk in 0..<(gas.nx * gas.ny) where gas.kappa[kk] > 0 {
        let (xi, _) = frame.coords(cellCentre(gas, kk))
        let p = airP0 * (1 + eps * cos(k * max(0, xi)))
        gas.setPrimitive(kk % gas.nx, kk / gas.nx, rho: airRho0 * pow(p / airP0, 1 / g), u: 0, v: 0, p: p)
    }
    gas.equalizeGroups()
    let body = RigidPiston(mass: M * w, backForce: -airP0 * w)
    var eMode = 0.0
    for i in 0..<10000 { let xc = (Double(i) + 0.5) * L / 10000; let pp = eps * airP0 * cos(k * xc); eMode += pp * pp / (2 * airRho0 * c0 * c0) * L / 10000 }
    eMode *= w
    var out = ModeRun(); out.exact = 2 * Double.pi / omega
    let t0 = gas.totals()
    let vScale = eps * airP0 / (airRho0 * c0)
    var t = 0.0, prevV = 0.0, prevT = 0.0, crossings: [Double] = [], peaks: [Double] = [], cycleMax = 0.0
    var runMax = 0.0, armed = false
    let tEnd = periods * out.exact
    let clock = Date()
    while t < tEnd {
        let dt = movingStep(gas, body, scheme: scheme, maxDt: tEnd - t)
        t += dt; out.steps += 1
        let v = body.v
        if body.broken || !v.isFinite || abs(v) > 100 * vScale + 100 * omega * abs(xiL) || dt == 0 { out.stable = false; break }
        cycleMax = max(cycleMax, abs(v))
        // A very light lid's speed jitters by a few percent from step to step, so a downward zero
        // crossing only counts once the speed has been above 30% of its largest value so far since the
        // last one (changed after the first run, where jitter at the near-weightless lid gave extra
        // crossings; the motion itself had the right period).
        runMax = max(runMax, abs(v))
        if v > 0.3 * runMax { armed = true }
        if armed && prevV > 0 && v <= 0 {
            crossings.append(prevT + (t - prevT) * prevV / (prevV - v))
            peaks.append(cycleMax); cycleMax = 0; armed = false
        }
        prevV = v; prevT = t
    }
    out.seconds = Date().timeIntervalSince(clock)
    if out.stable && gas.hasNaN() { out.stable = false }
    if out.stable {
        if crossings.count >= 3 { out.period = (crossings.last! - crossings.first!) / Double(crossings.count - 1) }
        if peaks.count >= 3 { out.decayPerPeriod = 1 - pow(peaks.last! / peaks[1], 1 / Double(peaks.count - 2)) }
        let t1 = gas.totals()
        let books = (t1.energy - t0.energy) + 0.5 * body.mass * body.v * body.v - body.backForce * gas.bodyS
        out.ledger = abs(books) / eMode
        out.massDrift = abs(t1.mass - t0.mass) / t0.mass
    }
    out.subSteps = gas.vanishedTransfers; out.splits = gas.newCells
    return (out, body.maxCorrection, gas.floorClamps)
}

func printLid(_ r: (ModeRun, Double, Int)) {
    let m = r.0
    if !m.stable { print("    BLEW UP after \(m.steps) steps"); return }
    print("    period \(fmt(m.period * 1e3, 6)) ms vs exact \(fmt(m.exact * 1e3, 6)) ms (error \(fmt(100 * (m.period / m.exact - 1), 3))%)")
    print("    energy books (gas + lid) change / mode energy: \(fmtE(m.ledger)); gas mass drift \(fmtE(m.massDrift))")
    print("    amplitude loss per period (numerical damping in the gas): \(fmt(100 * m.decayPerPeriod, 3))%")
    print("    steps \(m.steps), largest after-sweep impulse fix \(fmtE(r.1)) of the step impulse, floor clamps \(r.2), \(fmt(m.seconds, 3)) s")
}

func testEBLid() {
    print("\n== eb-lid: free rigid lid of decreasing mass on a 10 cm air column, channel tilted 30 degrees ==")
    print("  the 2D version of couple-spring / couple-light: slowest natural mode, 1 atm behind the lid, 80 cells along, 16 across")
    print("  PASS needs the impedance scheme stable with period within 1%, energy books within 1% of the mode energy")
    print("  and gas mass to 1e-12 at every mass; the traditional scheme is reported for comparison")
    let masses: [(Double, String)] = [(7850 * 0.002, "2 mm steel"), (2.7, "1 mm aluminium"), (0.27, "0.1 mm aluminium"),
                                      (0.027, "10 um foil"), (2.7e-3, "1 um film"), (2.7e-4, "0.1 um film"), (2.7e-6, "near weightless")]
    for (M, label) in masses {
        print("  lid \(fmtE(M)) kg/m^2 (\(label)), gas/lid mass ratio \(fmt(airRho0 * 0.1 / M, 4))")
        for scheme in [CouplingScheme.traditional, .impedance] {
            let r = runLid(mass: M, scheme: scheme)
            print("   \(scheme == .traditional ? "traditional" : "impedance  "):")
            printLid(r)
            if scheme == .impedance {
                let m = r.0
                verdict("eb-lid", m.stable && abs(m.period / m.exact - 1) < 0.01 && m.ledger < 0.01 && m.massDrift < 1e-12,
                        "impedance scheme at \(fmtE(M)) kg/m^2: stable, period within 1%, books within 1%, mass to 1e-12")
            }
        }
    }
}

// MARK: - eb-slide

/// Gas sliding at speed 1 along a closed channel tilted 30 degrees; returns the largest deviations from
/// the uniform state in the middle stretch (xi 0.35 to 0.65) at t = 0.1, and the slowest speed there.
func runSlide(unsplit: Bool) -> (dev: Double, slowest: Double, cut: Int, clamps: Int) {
    let L = 1.0, w = 0.25, h = 1.0 / 160
    let (gas, map) = makeChannel(degrees: 30, length: L, width: w, cell: h, face: L, room: 2 * h)
    gas.unsplit = unsplit
    let fr = ChannelFrame(map)
    for k in 0..<(gas.nx * gas.ny) where gas.kappa[k] > 0 { gas.setPrimitive(k % gas.nx, k / gas.nx, rho: 1, u: -fr.d.x, v: -fr.d.y, p: 1) }
    gas.equalizeGroups()
    gas.run(to: 0.1)
    var dev = 0.0, slowest = 1.0, cut = 0
    for k in 0..<(gas.nx * gas.ny) where gas.kappa[k] > 0 {
        let (xi, _) = fr.coords(cellCentre(gas, k))
        guard xi > 0.35, xi < 0.65 else { continue }
        if gas.kappa[k] < 1 { cut += 1 }
        let ud = (gas.mx[k] * fr.d.x + gas.my[k] * fr.d.y) / gas.rho[k], ue = (gas.mx[k] * fr.e.x + gas.my[k] * fr.e.y) / gas.rho[k]
        dev = max(dev, abs(ud + 1), abs(ue), abs(gas.rho[k] - 1), abs(gas.pressure(k) - 1))
        slowest = min(slowest, -ud)
    }
    return (dev, slowest, cut, gas.floorClamps)
}

func testEBSlide() {
    print("\n== eb-slide: gas sliding at speed 1 along a closed channel tilted 30 degrees ==")
    print("  a slip wall must let gas slide freely; the middle of the channel (xi 0.35 to 0.65) is checked at t = 0.1,")
    print("  before the waves from the two closed ends arrive")
    print("  tolerance (set after the diagnostic run that found the problem): every cell within 1e-9 of the start state")
    let u = runSlide(unsplit: true), s = runSlide(unsplit: false)
    print("  unsplit update (stage 3): largest deviation \(fmtE(u.dev)), slowest gas speed \(fmt(u.slowest)), \(u.cut) cut cells checked, floor clamps \(u.clamps)")
    print("  split sweeps (stage 2), for comparison: largest deviation \(fmtE(s.dev)), slowest gas speed \(fmt(s.slowest)) (gas next to the walls held back)")
    verdict("eb-slide", u.dev < 1e-9 && u.clamps == 0, "unsplit update: sliding gas stays uniform to 1e-9, cut cells included")
}

// MARK: - eb-push

// Tolerances, written before the first run: a free lid pushed out by gas at 2 atm (1 atm behind it) must
// travel within 1% of the 1D coupled solver's travel (Coupled1D.swift, same cell size), with its speed
// within 2%; gas mass to 1e-12; energy books (gas energy + lid kinetic energy - work by the back
// pressure) to 1e-10 of the gas energy; the impedance scheme must do this at every mass. The traditional
// scheme is reported only. This checks a free body moving many cells, which eb-lid (sub-micron motion)
// does not.

func testEBPush() {
    print("\n== eb-push: free lid pushed out by 2 atm air (1 atm behind it), channel tilted 30 degrees ==")
    print("  compared with the 1D coupled solver (stage 1) at the same cell size; the lid moves many cells,")
    print("  so cells keep opening up behind it")
    print("  tolerances, set before the run: lid travel within 1% and speed within 2% of the 1D run; gas mass to 1e-12;")
    print("  energy books to 1e-10 of the gas energy; impedance scheme at every mass, traditional reported only")
    let L = 0.1, w = 0.02, cells = 80, h = L / Double(cells), tEnd = 1.5e-4
    let p1 = 2 * airP0, r1 = 2 * airRho0, g = gammaAir
    let masses: [(Double, String)] = [(2.7, "1 mm aluminium"), (0.027, "10 um foil"), (2.7e-4, "0.1 um film")]
    for (M, label) in masses {
        print("  lid \(fmtE(M)) kg/m^2 (\(label))")
        // 1D reference (impedance scheme).
        let col = GasColumn(cell: h, wall: L, rho: r1, u: 0, p: p1, gamma: g, capacity: cells * 8)
        let bar = ElasticBar(elements: 0, length: 0, density: 0, modulus: 0, front: L, fixedBack: false, pBack: airP0, rigidMass: M)
        var t1 = 0.0
        while t1 < tEnd && !col.broken { t1 += coupledStep(col, bar, scheme: .impedance, maxDt: tEnd - t1) }
        let s1 = bar.u[0], v1 = bar.v[0]
        print("    1D reference: lid travel \(fmt(s1 * 1e3)) mm (\(fmt(s1 / h, 3)) cells), speed \(fmt(v1)) m/s")
        for scheme in [CouplingScheme.traditional, .impedance] {
            let (gas, _) = makeChannel(degrees: 30, length: L, width: w, cell: h, face: L, room: 0.03)
            gas.unsplit = true
            for k in 0..<(gas.nx * gas.ny) where gas.kappa[k] > 0 { gas.setPrimitive(k % gas.nx, k / gas.nx, rho: r1, u: 0, v: 0, p: p1) }
            gas.equalizeGroups()
            let body = RigidPiston(mass: M * w, backForce: -airP0 * w)
            let e0 = gas.totals()
            var t = 0.0
            while t < tEnd && !body.broken { t += movingStep(gas, body, scheme: scheme, maxDt: tEnd - t) }
            let name = scheme == .traditional ? "traditional" : "impedance  "
            if body.broken || gas.hasNaN() {
                print("    \(name): BLEW UP after \(gas.steps) steps")
                if scheme == .impedance { verdict("eb-push", false, "impedance scheme at \(fmtE(M)) kg/m^2: matches 1D travel and speed, books close") }
                continue
            }
            let e1 = gas.totals()
            let books = abs((e1.energy - e0.energy) + 0.5 * body.mass * body.v * body.v - body.backForce * gas.bodyS) / e0.energy
            let mass = abs(e1.mass - e0.mass) / e0.mass
            let ds = gas.bodyS / s1 - 1, dv = body.v / v1 - 1
            print("    \(name): travel \(fmt(gas.bodyS * 1e3)) mm (\(fmt(100 * ds, 3))%), speed \(fmt(body.v)) m/s (\(fmt(100 * dv, 3))%)")
            print("      books \(fmtE(books)) of gas energy, mass drift \(fmtE(mass)), cells opened \(gas.newCells), steps \(gas.steps), floor clamps \(gas.floorClamps)")
            if scheme == .impedance {
                verdict("eb-push", abs(ds) < 0.01 && abs(dv) < 0.02 && mass < 1e-12 && books < 1e-10 && gas.floorClamps == 0,
                        "impedance scheme at \(fmtE(M)) kg/m^2: travel within 1% and speed within 2% of 1D, mass 1e-12, books 1e-10")
            }
        }
    }
}
