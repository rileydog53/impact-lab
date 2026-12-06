import Foundation

// Stage 2 gate tests (COUPLING.md): gas around fixed solid shapes cut into the grid.
// Pass/fail tolerances below were written before the first run.
//   eb-box:   closed rigid box with a tilted block and a 30-degree slanted wall in one corner.
//             Mass and energy kept to 1e-12 (relative), no NaN, no floor clamps, the geometry really
//             has tiny cells (smallest fluid fraction below 0.01), fluid area matches the exact polygon
//             area to 1e-12, and still gas next to the sloped walls stays still to 1e-12.
//   eb-wedge: Mach 2 shock hitting a wall tilted 30 degrees to the grid. Reflected shock speed, and
//             pressure and density behind it, within 1% of the exact jump conditions; pressure in the
//             cut cells along the wall within 2% (cut cells are first order).

/// Diagnostic only: EB_UNSPLIT=1 runs the stage 2 tests with the stage 3 unsplit update.
func ebDiagMode(_ s: EB2D) {
    if ProcessInfo.processInfo.environment["EB_UNSPLIT"] != nil { s.unsplit = true }
}

func printGuardsEB(_ s: EB2D) {
    print("  positivity guard: slope fallbacks \(s.slopeFallbacks), floor clamps \(s.floorClamps)  (steps \(s.steps))")
}

func printGeometryEB(_ s: EB2D) {
    var cut = 0, covered = 0
    for k in 0..<(s.nx * s.ny) {
        if s.kappa[k] == 0 { covered += 1 } else if s.kappa[k] < 1 { cut += 1 }
    }
    print("  cells: \(s.nx * s.ny) total, \(covered) covered by solid, \(cut) cut by a wall, \(s.smallCells) small (fluid fraction below \(s.smallThreshold))")
    print("  smallest fluid fraction \(fmtE(s.minKappa)); \(s.groups.count) merge groups, largest \(s.maxGroupSize) cells, smallest group fraction \(fmt(s.minGroupKappa, 4))")
    print("  time-step factor from the cut geometry: \(fmt(s.geomFactor, 4)) (dt is divided by this)")
}

func rotatedSquare(cx: Double, cy: Double, half: Double, degrees: Double) -> ConvexPolygon {
    let a = degrees * Double.pi / 180, c = cos(a), s = sin(a)
    let corners = [(-half, -half), (half, -half), (half, half), (-half, half)]
    return ConvexPolygon(v: corners.map { Pt(x: cx + c * $0.0 - s * $0.1, y: cy + s * $0.0 + c * $0.1) })
}

func ebBoxSolids() -> [ConvexPolygon] {
    let block = rotatedSquare(cx: 0.58, cy: 0.62, half: 0.15, degrees: 30)
    // Corner wedge whose sloped face rises at 30 degrees; it pokes out past the box on two sides.
    let t30 = tan(30 * Double.pi / 180)
    let wedge = ConvexPolygon(v: [Pt(x: 0.4, y: -0.05), Pt(x: 1.1, y: -0.05), Pt(x: 1.1, y: -0.05 + 0.7 * t30)])
    return [block, wedge]
}

// MARK: - eb-box

func testEBBox() {
    print("\n== eb-box: closed rigid box with a tilted block and a 30-degree slanted wall ==")
    print("  method: cut cells with exact volume and face fractions, small cells merged with neighbours (EB2D.swift)")
    let n = 128, h = 1.0 / Double(n)
    let solids = ebBoxSolids()
    let s = EB2D(nx: n, ny: n, dx: h, dy: h, gamma: gammaAir, solids: solids)
    ebDiagMode(s)
    s.bcLeft = .wall; s.bcRight = .wall; s.bcBottom = .wall; s.bcTop = .wall
    print("  grid \(n) x \(n) on [0,1]^2; block: square of side 0.3 turned 30 degrees; wedge in the lower right corner")
    printGeometryEB(s)
    // Geometry bookkeeping: fluid area from the cell fractions against the exact polygon areas.
    var fluidArea = 0.0
    for k in 0..<(n * n) { fluidArea += s.kappa[k] * h * h }
    var solidArea = 0.0
    for p in solids { solidArea += p.clipArea(x0: 0, y0: 0, x1: 1, y1: 1) }
    let areaErr = abs(fluidArea - (1 - solidArea))
    print("  fluid area: from cells \(fmt(fluidArea, 15)), exact \(fmt(1 - solidArea, 15)), difference \(fmtE(areaErr))")
    verdict("eb-box", areaErr < 1e-12, "fluid area from the cell fractions matches the exact polygon area to 1e-12")
    verdict("eb-box", s.minKappa < 0.01, "the geometry really has tiny cut cells (smallest fluid fraction below 0.01, got \(fmtE(s.minKappa)))")

    // 1) Still gas must stay still next to the sloped walls.
    let still = EB2D(nx: n, ny: n, dx: h, dy: h, gamma: gammaAir, solids: solids)
    ebDiagMode(still)
    still.bcLeft = .wall; still.bcRight = .wall; still.bcBottom = .wall; still.bcTop = .wall
    still.run(to: 1e9, maxSteps: 200)
    var vmax = 0.0, dpmax = 0.0
    for k in 0..<(n * n) where still.kappa[k] > 0 {
        vmax = max(vmax, (still.mx[k] * still.mx[k] + still.my[k] * still.my[k]).squareRoot() / still.rho[k])
        dpmax = max(dpmax, abs(still.pressure(k) - 1))
    }
    print("  still gas (rho = 1, p = 1, at rest) after 200 steps: largest speed \(fmtE(vmax)), largest pressure change \(fmtE(dpmax))")
    verdict("eb-box", vmax < 1e-12 && dpmax < 1e-12, "still gas stays still next to the sloped walls (speed and pressure change below 1e-12)")

    // 2) Pressure bump sloshing around the block for a long time.
    func setBump(_ e: EB2D) {
        for j in 0..<n {
            for i in 0..<n {
                let x = (Double(i) + 0.5) * h - 0.25, y = (Double(j) + 0.5) * h - 0.3
                e.setPrimitive(i, j, rho: 1, u: 0, v: 0, p: 1 + 4 * exp(-(x * x + y * y) / 0.005))
            }
        }
        e.equalizeGroups()
    }
    setBump(s)
    let tEnd = 3.0
    print("  pressure bump peak p = 5 on p = 1 at (0.25, 0.3); run to t = \(tEnd), about \(Int(tEnd * 1.18)) sound crossings")
    let t0 = s.totals()
    printTotals("start", t0)
    let w0 = ProcessInfo.processInfo.systemUptime
    s.run(to: tEnd)
    let wall = ProcessInfo.processInfo.systemUptime - w0
    let t1 = s.totals()
    printTotals("end  ", t1)
    printGuardsEB(s)
    let dm = (t1.mass - t0.mass) / t0.mass, de = (t1.energy - t0.energy) / t0.energy
    var pmin = Double.infinity, pmax = -Double.infinity
    for k in 0..<(n * n) where s.kappa[k] > 0 { let p = s.pressure(k); pmin = min(pmin, p); pmax = max(pmax, p) }
    print("  relative drift: mass \(fmtE(dm)), energy \(fmtE(de)); wall time \(fmt(wall, 3)) s, \(fmt(1000 * wall / Double(s.steps), 3)) ms per step")
    print("  pressure range at end: \(fmt(pmin, 5)) to \(fmt(pmax, 5))")
    verdict("eb-box", abs(dm) < 1e-12 && abs(de) < 1e-12, "mass and energy drift below 1e-12 (got \(fmtE(dm)), \(fmtE(de)))")
    verdict("eb-box", !s.hasNaN() && s.floorClamps == 0, "no NaN and no floor clamps (no small-cell blow-up)")

    // 3) For contrast only (no pass/fail): the same run without merging small cells, at the same dt.
    let raw = EB2D(nx: n, ny: n, dx: h, dy: h, gamma: gammaAir, solids: solids, merge: false)
    ebDiagMode(raw)
    raw.bcLeft = .wall; raw.bcRight = .wall; raw.bcBottom = .wall; raw.bcTop = .wall
    setBump(raw)
    let dtFixed = 0.8 * h / (1.18 * 2.2) / s.geomFactor
    let r0 = raw.totals()
    raw.run(to: 0.5, fixedDt: dtFixed)
    let r1 = raw.totals()
    print("  contrast, small cells NOT merged, fixed dt \(fmtE(dtFixed)), to t = \(fmt(raw.time, 3)): NaN \(raw.hasNaN()), floor clamps \(raw.floorClamps), mass drift \(fmtE((r1.mass - r0.mass) / r0.mass))")
}

// MARK: - eb-wedge

func testEBWedge() {
    print("\n== eb-wedge: Mach 2 shock hitting a wall tilted 30 degrees to the grid ==")
    let g = gammaAir
    let pre = PrimState(rho: 1, u: 0, p: 1)
    let c1 = (g * pre.p / pre.rho).squareRoot()
    let ms = 2.0, ws = ms * c1
    let r2 = pre.rho * (g + 1) * ms * ms / ((g - 1) * ms * ms + 2)
    let p2 = pre.p * (1 + 2 * g / (g + 1) * (ms * ms - 1))
    let u2 = ws * (1 - pre.rho / r2)
    let ref = reflectedShock(PrimState(rho: r2, u: u2, p: p2), gamma: g)
    print("  same shock as the 1D reflect test: behind it rho \(fmt(r2, 6)), speed \(fmt(u2, 6)), p \(fmt(p2, 6))")
    print("  exact reflected shock: speed \(fmt(-ref.speed, 6)) away from the wall, p \(fmt(ref.pressure, 6)), rho \(fmt(ref.density, 6))")

    // EB_ANGLE=<degrees> runs the same check at another wall angle (diagnostic; the gate is 30).
    let degrees = Double(ProcessInfo.processInfo.environment["EB_ANGLE"] ?? "30") ?? 30
    if degrees != 30 { print("  NOTE: EB_ANGLE set, wall tilted \(degrees) degrees instead of 30") }
    let ang = degrees * Double.pi / 180
    let nx = cos(ang), ny = sin(ang)          // wall normal, pointing into the solid
    let tx = -ny, ty = nx                      // along the wall
    let cx = 0.8, cy = 0.62                    // a point on the wall; the measuring line runs back from it
    let solid = ConvexPolygon(v: [Pt(x: cx - 3 * tx, y: cy - 3 * ty), Pt(x: cx - 3 * tx + 3 * nx, y: cy - 3 * ty + 3 * ny),
                                  Pt(x: cx + 3 * tx + 3 * nx, y: cy + 3 * ty + 3 * ny), Pt(x: cx + 3 * tx, y: cy + 3 * ty)])
    let l0 = 0.25
    let tHit = l0 / ws
    // Exact 1D answer along the wall normal.
    func exactState(_ x: Double, _ y: Double, _ t: Double) -> (Double, Double, Double, Double) {
        let sd = nx * (x - cx) + ny * (y - cy)       // signed distance, negative in the gas
        if sd >= 0 { return (pre.rho, 0, 0, pre.p) }
        if t < tHit {
            if sd < -l0 + ws * t { return (r2, u2 * nx, u2 * ny, p2) }
            return (pre.rho, 0, 0, pre.p)
        }
        if sd > ref.speed * (t - tHit) { return (ref.density, 0, 0, ref.pressure) }
        return (r2, u2 * nx, u2 * ny, p2)
    }
    let n = 400, h = 1.0 / Double(n)
    let s = EB2D(nx: n, ny: n, dx: h, dy: h, gamma: g, solids: [solid])
    ebDiagMode(s)
    s.bcLeft = .exact; s.bcRight = .exact; s.bcBottom = .exact; s.bcTop = .exact
    s.exact = exactState
    print("  grid \(n) x \(n) on [0,1]^2; outer edges take the exact answer (so only the wall and the interior are being tested)")
    printGeometryEB(s)
    // Initial data: 4 x 4 sub-cell average of the conserved variables.
    for j in 0..<n {
        for i in 0..<n {
            var a = 0.0, b = 0.0, c = 0.0, d = 0.0
            for q in 0..<4 {
                for r in 0..<4 {
                    let x = (Double(i) + (Double(q) + 0.5) / 4) * h, y = (Double(j) + (Double(r) + 0.5) / 4) * h
                    let (er, eu, ev, ep) = exactState(x, y, 0)
                    a += er; b += er * eu; c += er * ev; d += ep / (g - 1) + 0.5 * er * (eu * eu + ev * ev)
                }
            }
            s.setConserved(i, j, rho: a / 16, mx: b / 16, my: c / 16, e: d / 16)
        }
    }
    s.equalizeGroups()

    func sample(_ f: (Int) -> Double, _ x: Double, _ y: Double) -> Double {
        let fx = x / h - 0.5, fy = y / h - 0.5
        let i = Int(floor(fx)), j = Int(floor(fy))
        let a = fx - Double(i), b = fy - Double(j)
        let k = i + n * j
        return (1 - a) * (1 - b) * f(k) + a * (1 - b) * f(k + 1) + (1 - a) * b * f(k + n) + a * b * f(k + n + 1)
    }
    func pAt(_ d: Double) -> Double { sample({ s.pressure($0) }, cx - d * nx, cy - d * ny) }
    func rAt(_ d: Double) -> Double { sample({ s.rho[$0] }, cx - d * nx, cy - d * ny) }
    // Reflected shock: distance from the wall where pressure crosses (p2 + p5)/2, searching outward.
    func shockDist() -> Double {
        let mid = 0.5 * (p2 + ref.pressure)
        var d = 6 * h, step = 0.25 * h
        while pAt(d + step) > mid { d += step }
        let pa = pAt(d), pb = pAt(d + step)
        return d + step * (pa - mid) / (pa - pb)
    }
    let tA = tHit + 0.05, tB = tHit + 0.20
    let w0 = ProcessInfo.processInfo.systemUptime
    s.run(to: tA); let dA = shockDist()
    s.run(to: tB); let dB = shockDist()
    let wall = ProcessInfo.processInfo.systemUptime - w0
    printGuardsEB(s)
    print("  wall time \(fmt(wall, 3)) s, \(fmt(1000 * wall / Double(s.steps), 3)) ms per step on \(n * n) cells")
    let speed = (dB - dA) / (tB - tA)
    print("  reflected shock distance from the wall: \(fmt(dA, 6)) at t = \(fmt(tA, 4)), \(fmt(dB, 6)) at t = \(fmt(tB, 4)) (exact \(fmt(-ref.speed * (tB - tHit), 6)))")
    print("  measured speed \(fmt(speed, 6)), error \(fmt(100 * (speed / -ref.speed - 1), 3))%")
    // Plateau between shock and wall along the measuring line, 10 cells clear of each.
    var ps = 0.0, rs = 0.0, cnt = 0.0
    var d = 10 * h
    while d < dB - 10 * h { ps += pAt(d); rs += rAt(d); cnt += 1; d += 0.5 * h }
    let pNum = ps / cnt, rNum = rs / cnt
    if ProcessInfo.processInfo.environment["EB_PROFILE"] != nil {   // diagnostic: print the normal-line profile
        var dd = 0.5 * h
        while dd < 0.35 { print("    profile d/h \(fmt(dd / h, 4)) p \(fmt(pAt(dd), 6)) rho \(fmt(rAt(dd), 6))"); dd += dd < 20 * h ? 1 * h : 5 * h }
    }
    print("  behind the reflected shock (along the normal line): p \(fmt(pNum, 6)) (error \(fmt(100 * (pNum / ref.pressure - 1), 3))%), rho \(fmt(rNum, 6)) (error \(fmt(100 * (rNum / ref.density - 1), 3))%)")
    // Cut cells along the wall within 0.15 of the measuring line.
    var pc = 0.0, nc = 0.0, pcMin = Double.infinity, pcMax = -Double.infinity
    var rc = 0.0
    for j in 0..<n {
        for i in 0..<n {
            let k = i + n * j
            guard s.kappa[k] > 0 && s.kappa[k] < 1 else { continue }
            let x = (Double(i) + 0.5) * h, y = (Double(j) + 0.5) * h
            if abs(tx * (x - cx) + ty * (y - cy)) > 0.15 { continue }
            let p = s.pressure(k)
            pc += p; rc += s.rho[k]; nc += 1; pcMin = min(pcMin, p); pcMax = max(pcMax, p)
        }
    }
    pc /= nc; rc /= nc
    print("  \(Int(nc)) cut cells along the wall: mean p \(fmt(pc, 6)) (error \(fmt(100 * (pc / ref.pressure - 1), 3))%), range \(fmt(pcMin, 5)) to \(fmt(pcMax, 5)); mean rho \(fmt(rc, 6)) (error \(fmt(100 * (rc / ref.density - 1), 3))%)")
    verdict("eb-wedge", !s.hasNaN() && s.floorClamps == 0, "no NaN and no floor clamps")
    verdict("eb-wedge", abs(speed / -ref.speed - 1) < 0.01, "reflected shock speed within 1% of exact")
    verdict("eb-wedge", abs(pNum / ref.pressure - 1) < 0.01, "pressure behind the reflected shock within 1%")
    verdict("eb-wedge", abs(rNum / ref.density - 1) < 0.01, "density behind the reflected shock within 1%")
    verdict("eb-wedge", abs(pc / ref.pressure - 1) < 0.02, "pressure in the cut cells along the wall within 2%")
}
