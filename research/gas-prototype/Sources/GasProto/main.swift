import Foundation

// GasProto: standalone 2D compressible gas solver prototype (research only).
// Usage: GasProto <sod1d | sod2d | box | reflect | timing | stress | couple-spring | couple-light | couple-bar | eb-box | eb-wedge | eb-slide | eb-piston | eb-lid | eb-push | tri-ring | tri-limit | def-still | def-ring | burst-solid | burst-gas | crack-sealed | orifice-cd | orifice-blow | orifice-blow-slit | orifice-wide | resolved-slit | resolved-held | thin-slit | tear-vent | all>
// All tests are dimensionless (gamma = 1.4) except the cavity estimate in `timing`, which is SI.
// Every test prints mass, momentum and energy totals at start and end, the positivity-guard
// counters, its numbers, and PASS or FAIL against a tolerance stated before the run.

setvbuf(stdout, nil, _IOLBF, 0)

let gammaAir = 1.4
var failures: [String] = []

func fmt(_ x: Double, _ digits: Int = 6) -> String { String(format: "%.\(digits)g", x) }
func fmtE(_ x: Double) -> String { String(format: "%.3e", x) }

func printTotals(_ label: String, _ t: Totals) {
    print("  totals \(label): mass \(fmt(t.mass, 15))  momX \(fmt(t.momX, 15))  momY \(fmt(t.momY, 15))  energy \(fmt(t.energy, 15))")
}

func printGuards(_ s: Euler2D) {
    print("  positivity guard: slope fallbacks \(s.slopeFallbacks), floor clamps \(s.floorClamps)  (steps \(s.steps))")
}

func verdict(_ test: String, _ ok: Bool, _ what: String) {
    print("  \(ok ? "PASS" : "FAIL"): \(what)")
    if !ok { failures.append("\(test): \(what)") }
}

let sodL = PrimState(rho: 1, u: 0, p: 1)
let sodR = PrimState(rho: 0.125, u: 0, p: 0.1)

/// 1D Riemann problem on [0,1], diaphragm at x0, outflow ends. Returns (L1 density error, solver).
func riemann1D(cells n: Int, left: PrimState, right: PrimState, x0: Double, tEnd: Double,
               verbose: Bool = false) -> (Double, Euler2D) {
    let h = 1.0 / Double(n)
    // dy = 1 so the printed totals are the 1D integrals over [0,1].
    let s = Euler2D(nx: n, ny: 1, dx: h, dy: 1, gamma: gammaAir)
    s.setAllBoundaries(.outflow)
    for i in 0..<n {
        let x = (Double(i) + 0.5) * h
        let w = x < x0 ? left : right
        s.setPrimitive(i, 0, rho: w.rho, u: w.u, v: 0, p: w.p)
    }
    let t0 = s.totals()
    s.run(to: tEnd)
    let exact = ExactRiemann(left: left, right: right, gamma: gammaAir)
    var l1 = 0.0
    for i in 0..<n {
        let x = (Double(i) + 0.5) * h
        l1 += abs(s.rho[i] - exact.sample((x - x0) / tEnd).rho) * h
    }
    if verbose {
        printTotals("start", t0); printTotals("end  ", s.totals()); printGuards(s)
    }
    return (l1, s)
}

// MARK: - sod1d

func testSod1D() {
    print("\n== sod1d: Sod shock tube, 1D, t = 0.2, against the exact Riemann solution ==")
    print("  method: MUSCL-Hancock, van Leer limiter on primitive variables, HLLC flux, CFL 0.8")
    let ex = ExactRiemann(left: sodL, right: sodR, gamma: gammaAir)
    print("  exact solver: p* = \(fmt(ex.pStar, 8)), u* = \(fmt(ex.uStar, 8)) (Toro's tabulated values: 0.30313, 0.92745)")
    verdict("sod1d", abs(ex.pStar - 0.30313) < 1e-4 && abs(ex.uStar - 0.92745) < 1e-4,
            "exact solver matches Toro's tabulated p*, u* within 1e-4")
    var errs: [Double] = []
    for n in [100, 200, 400, 800] {
        print("  -- \(n) cells")
        let (l1, _) = riemann1D(cells: n, left: sodL, right: sodR, x0: 0.5, tEnd: 0.2, verbose: true)
        print("  L1 density error = \(fmtE(l1))")
        errs.append(l1)
    }
    var orders: [Double] = []
    for k in 1..<errs.count { orders.append(log2(errs[k - 1] / errs[k])) }
    print("  momentum grows by (p_left - p_right) x t = 0.18 because the two open ends hold different pressures; mass and energy stay fixed until waves reach the ends")
    print("  observed order: 100->200 \(fmt(orders[0], 3)), 200->400 \(fmt(orders[1], 3)), 400->800 \(fmt(orders[2], 3))")
    print("  (a shock-capturing scheme converges at about first order or below on Sod in L1; second order is not expected)")
    verdict("sod1d", errs[3] < 3e-3, "L1 density error at 800 cells < 3e-3 (got \(fmtE(errs[3])))")
    verdict("sod1d", orders.allSatisfy { $0 > 0.6 && $0 < 1.3 },
            "observed order between 0.6 and 1.3 for every refinement")
}

// MARK: - sod2d

func bilinear(_ s: Euler2D, _ field: UnsafeMutablePointer<Double>, x: Double, y: Double,
              x0: Double, y0: Double) -> Double {
    let fx = (x - x0) / s.dx - 0.5, fy = (y - y0) / s.dy - 0.5
    let i = Int(fx.rounded(.down)), j = Int(fy.rounded(.down))
    let a = fx - Double(i), b = fy - Double(j)
    let i0 = max(0, min(s.nx - 1, i)), i1 = max(0, min(s.nx - 1, i + 1))
    let j0 = max(0, min(s.ny - 1, j)), j1 = max(0, min(s.ny - 1, j + 1))
    let v00 = field[i0 + s.nx * j0], v10 = field[i1 + s.nx * j0]
    let v01 = field[i0 + s.nx * j1], v11 = field[i1 + s.nx * j1]
    return (1 - a) * (1 - b) * v00 + a * (1 - b) * v10 + (1 - a) * b * v01 + a * b * v11
}

func testSod2D() {
    print("\n== sod2d: Sod tube on a 2D grid, diaphragm rotated 30 degrees, compared along the normal ==")
    let n = 400, size = 2.0, h = size / Double(n), lo = -1.0
    let angle = 30.0 * Double.pi / 180
    let nxv = cos(angle), nyv = sin(angle)
    let s = Euler2D(nx: n, ny: n, dx: h, dy: h, gamma: gammaAir)
    s.setAllBoundaries(.outflow)
    // Initial data: 8x8 sub-cell average of conserved variables, so cut cells get the right mix.
    let sub = 8
    let eL = sodL.p / (gammaAir - 1), eR = sodR.p / (gammaAir - 1)
    for j in 0..<n {
        for i in 0..<n {
            var fl = 0.0
            for a in 0..<sub {
                for b in 0..<sub {
                    let x = lo + (Double(i) + (Double(a) + 0.5) / Double(sub)) * h
                    let y = lo + (Double(j) + (Double(b) + 0.5) / Double(sub)) * h
                    if x * nxv + y * nyv < 0 { fl += 1 }
                }
            }
            fl /= Double(sub * sub)
            s.setConserved(i, j, rho: fl * sodL.rho + (1 - fl) * sodR.rho, mx: 0, my: 0, e: fl * eL + (1 - fl) * eR)
        }
    }
    print("  grid \(n) x \(n) on [-1,1]^2, h = \(h); diaphragm through the centre, normal at 30 degrees; outflow edges")
    printTotals("start", s.totals())
    s.run(to: 0.2)
    printTotals("end  ", s.totals())
    printGuards(s)
    let ex = ExactRiemann(left: sodL, right: sodR, gamma: gammaAir)
    // Velocity field as primitive for sampling.
    let un = UnsafeMutablePointer<Double>.allocate(capacity: n * n)
    let ut = UnsafeMutablePointer<Double>.allocate(capacity: n * n)
    defer { un.deallocate(); ut.deallocate() }
    for k in 0..<(n * n) {
        let u = s.mx[k] / s.rho[k], v = s.my[k] / s.rho[k]
        un[k] = u * nxv + v * nyv; ut[k] = -u * nyv + v * nxv
    }
    // Sample along the normal line (tangential offset 0) and two parallel lines (offset +-0.3).
    var l1s: [Double] = []
    var maxTang = 0.0
    for off in [0.0, 0.3, -0.3] {
        var l1 = 0.0
        let m = Int((1.0 / h).rounded())
        for k in 0..<m {
            let sn = -0.5 + (Double(k) + 0.5) * h
            let x = sn * nxv - off * nyv, y = sn * nyv + off * nxv
            let r = bilinear(s, s.rho, x: x, y: y, x0: lo, y0: lo)
            l1 += abs(r - ex.sample(sn / 0.2).rho) * h
            maxTang = max(maxTang, abs(bilinear(s, ut, x: x, y: y, x0: lo, y0: lo)))
        }
        l1s.append(l1)
        print("  line at tangential offset \(fmt(off, 2)): L1 density error over |s| <= 0.5 = \(fmtE(l1))")
    }
    let (l1ref, _) = riemann1D(cells: 200, left: sodL, right: sodR, x0: 0.5, tEnd: 0.2)
    let ratio = l1s[0] / l1ref
    let spread = (l1s.max()! - l1s.min()!) / l1s[0]
    print("  1D reference at the same spacing (200 cells on [0,1]): L1 = \(fmtE(l1ref))")
    print("  ratio 2D(30 deg) / 1D = \(fmt(ratio, 4)); spread between the three lines = \(fmt(100 * spread, 3))%")
    print("  largest velocity along the front (should be 0): \(fmtE(maxTang)) (u* = \(fmt(ex.uStar, 5)))")
    verdict("sod2d", ratio <= 2.0, "2D rotated L1 within 2x of the grid-aligned 1D L1 at the same spacing")
    verdict("sod2d", spread <= 0.05, "the three parallel lines agree within 5% (no position dependence along the front)")
    verdict("sod2d", maxTang <= 0.05 * ex.uStar, "spurious velocity along the front <= 5% of u*")
}

// MARK: - box

func testBox() {
    print("\n== box: closed rigid box, off-centre pressure bump, many wave crossings ==")
    let n = 200, h = 1.0 / Double(n)
    let s = Euler2D(nx: n, ny: n, dx: h, dy: h, gamma: gammaAir)
    s.setAllBoundaries(.wall)
    for j in 0..<n {
        for i in 0..<n {
            let x = (Double(i) + 0.5) * h - 0.4, y = (Double(j) + 0.5) * h - 0.45
            let p = 1 + 2 * exp(-(x * x + y * y) / (2 * 0.05 * 0.05))
            s.setPrimitive(i, j, rho: 1, u: 0, v: 0, p: p)
        }
    }
    let c0 = (gammaAir * 1.0 / 1.0).squareRoot()
    let tEnd = 30.0
    print("  grid \(n) x \(n) on [0,1]^2, all four edges rigid walls; bump peak p = 3 on p = 1, rho = 1")
    print("  run to t = \(tEnd): about \(Int(tEnd * c0)) sound crossings of the box")
    let t0 = s.totals()
    printTotals("start", t0)
    let w0 = ProcessInfo.processInfo.systemUptime
    s.run(to: tEnd)
    let wall = ProcessInfo.processInfo.systemUptime - w0
    let t1 = s.totals()
    printTotals("end  ", t1)
    printGuards(s)
    let dm = (t1.mass - t0.mass) / t0.mass, de = (t1.energy - t0.energy) / t0.energy
    var pmin = Double.infinity, pmax = -Double.infinity
    for k in 0..<(n * n) { let p = s.pressure(k); pmin = min(pmin, p); pmax = max(pmax, p) }
    print("  relative drift: mass \(fmtE(dm)), energy \(fmtE(de)); wall time \(fmt(wall, 3)) s")
    print("  pressure range at end: \(fmt(pmin, 5)) to \(fmt(pmax, 5)) (waves still sloshing; no physical damping in the model)")
    print("  momentum is not conserved by design here: the walls push on the gas")
    verdict("box", abs(dm) < 1e-10 && abs(de) < 1e-10, "mass and energy drift below 1e-10 (round-off level)")
    verdict("box", !s.hasNaN() && s.floorClamps == 0, "no NaN and no floor clamps")
}

// MARK: - reflect

func testReflect() {
    print("\n== reflect: Mach 2 shock running into a rigid wall ==")
    let g = gammaAir
    let pre = PrimState(rho: 1, u: 0, p: 1)
    let c1 = (g * pre.p / pre.rho).squareRoot()
    let ms = 2.0
    let ws = ms * c1
    // Post-incident-shock state (Rankine-Hugoniot).
    let r2 = pre.rho * (g + 1) * ms * ms / ((g - 1) * ms * ms + 2)
    let p2 = pre.p * (1 + 2 * g / (g + 1) * (ms * ms - 1))
    let u2 = ws * (1 - pre.rho / r2)
    let post = PrimState(rho: r2, u: u2, p: p2)
    let ref = reflectedShock(post, gamma: g)
    print("  incident shock: Mach \(ms), speed \(fmt(ws, 6)); behind it rho \(fmt(r2, 6)), u \(fmt(u2, 6)), p \(fmt(p2, 6))")
    print("  exact reflected shock (jump conditions): speed \(fmt(ref.speed, 6)), p \(fmt(ref.pressure, 6)), rho \(fmt(ref.density, 6))")
    // Cross-check with the exact Riemann solver (symmetric problem, u* must be 0).
    let mirror = ExactRiemann(left: post, right: PrimState(rho: r2, u: -u2, p: p2), gamma: g)
    print("  cross-check by exact Riemann solver (mirror problem): p* \(fmt(mirror.pStar, 6)), u* \(fmtE(mirror.uStar))")

    let n = 800, h = 1.0 / Double(n)
    let s = Euler2D(nx: n, ny: 1, dx: h, dy: 1, gamma: g)
    s.bcLeft = .outflow; s.bcRight = .wall
    let xs0 = 0.5
    for i in 0..<n {
        let x = (Double(i) + 0.5) * h
        let w = x < xs0 ? post : pre
        s.setPrimitive(i, 0, rho: w.rho, u: w.u, v: 0, p: w.p)
    }
    let tot0 = s.totals()
    printTotals("start", tot0)
    let tHit = (1 - xs0) / ws
    // Reflected-shock position: where pressure crosses (p2 + p5) / 2, searching from the wall.
    func shockPos() -> Double {
        let mid = 0.5 * (p2 + ref.pressure)
        var i = n - 1
        while i > 0 && s.pressure(i) > mid { i -= 1 }
        let pa = s.pressure(i), pb = s.pressure(i + 1)
        return (Double(i) + 0.5 + (mid - pa) / (pb - pa)) * h
    }
    let tA = tHit + 0.05, tB = tHit + 0.20
    s.run(to: tA); let xA = shockPos()
    s.run(to: tB); let xB = shockPos()
    let tot1 = s.totals()
    printTotals("end  ", tot1)
    printGuards(s)
    // The left edge is an open (zero-gradient) boundary that keeps feeding the uniform post-shock
    // gas in, so the totals grow by exactly the inflow; check that budget.
    let e2 = p2 / (g - 1) + 0.5 * r2 * u2 * u2
    let massIn = r2 * u2 * tB, energyIn = (e2 + p2) * u2 * tB
    let mRes = (tot1.mass - tot0.mass - massIn) / tot1.mass
    let eRes = (tot1.energy - tot0.energy - energyIn) / tot1.energy
    print("  budget with the open left edge: mass in \(fmt(massIn, 8)), energy in \(fmt(energyIn, 8)); unexplained change: mass \(fmtE(mRes)), energy \(fmtE(eRes)) (relative)")
    let speed = (xB - xA) / (tB - tA)
    let xExact = 1 + ref.speed * (tB - tHit)
    // Plateau between shock and wall, excluding 10 cells next to each.
    let iShock = Int(xB / h)
    var psum = 0.0, rsum = 0.0, cnt = 0.0
    for i in (iShock + 10)..<(n - 10) { psum += s.pressure(i); rsum += s.rho[i]; cnt += 1 }
    let pNum = psum / cnt, rNum = rsum / cnt
    let rWall = s.rho[n - 1]
    print("  measured reflected shock speed (t = \(fmt(tA, 4)) to \(fmt(tB, 4))): \(fmt(speed, 6))  error \(fmt(100 * (speed / ref.speed - 1), 3))%")
    print("  shock position at t = \(fmt(tB, 4)): measured \(fmt(xB, 6)), exact \(fmt(xExact, 6))  (\(fmt((xB - xExact) / h, 3)) cells)")
    print("  plateau pressure \(fmt(pNum, 6)) (error \(fmt(100 * (pNum / ref.pressure - 1), 3))%), plateau density \(fmt(rNum, 6)) (error \(fmt(100 * (rNum / ref.density - 1), 3))%)")
    print("  density in the cell touching the wall: \(fmt(rWall, 6)) vs exact \(fmt(ref.density, 6)) (error \(fmt(100 * (rWall / ref.density - 1), 3))%: 'wall heating' artefact)")
    verdict("reflect", abs(mRes) < 1e-10 && abs(eRes) < 1e-10, "mass and energy budget closes to 1e-10 (wall face passes nothing)")
    verdict("reflect", abs(speed / ref.speed - 1) < 0.01, "reflected shock speed within 1% of the jump conditions")
    verdict("reflect", abs(pNum / ref.pressure - 1) < 0.01, "pressure behind the reflected shock within 1%")
    verdict("reflect", abs(mirror.uStar) < 1e-9 && abs(mirror.pStar / ref.pressure - 1) < 1e-6,
            "two independent exact answers agree (jump conditions vs exact Riemann solver)")
}

// MARK: - stress (extra, not in the original spec): where it breaks

func testStress() {
    print("\n== stress (extra): hard 1D problems from Toro's book, to see how it fails ==")
    let cases: [(String, PrimState, PrimState, Double)] = [
        ("near-vacuum (Toro test 2, '123 problem')", PrimState(rho: 1, u: -2, p: 0.4), PrimState(rho: 1, u: 2, p: 0.4), 0.15),
        ("strong shock (Toro test 3, pressure ratio 1e5)", PrimState(rho: 1, u: 0, p: 1000), PrimState(rho: 1, u: 0, p: 0.01), 0.012),
    ]
    for (name, l, r, t) in cases {
        print("  -- \(name), 400 cells, t = \(t)")
        let (l1, s) = riemann1D(cells: 400, left: l, right: r, x0: 0.5, tEnd: t, verbose: true)
        let ex = ExactRiemann(left: l, right: r, gamma: gammaAir)
        // Worst relative density error, and the minimum density/pressure the solver produced.
        var rmin = Double.infinity, pmin = Double.infinity
        for i in 0..<400 { rmin = min(rmin, s.rho[i]); pmin = min(pmin, s.pressure(i)) }
        print("  L1 density error \(fmtE(l1)); exact p* \(fmt(ex.pStar, 5)); min density \(fmtE(rmin)), min pressure \(fmtE(pmin))")
        verdict("stress", !s.hasNaN() && rmin > 0 && pmin > 0, "\(name): runs to the end with positive density and pressure")
    }
    // Vacuum actually forms (|u| beyond the vacuum limit 2(cL+cR)/(gamma-1) = 7.48 for p 0.4, rho 1).
    // The exact solver does not handle vacuum, so this only checks survival and the guard.
    for speedOut in [5.0, 20.0, 100.0] {
        print("  -- vacuum forms (rho 1, p 0.4, u = -\(Int(speedOut)) | +\(Int(speedOut))), 400 cells, t = \(fmt(0.4 / speedOut, 3)); no exact comparison")
        let n = 400, h = 1.0 / Double(n)
        let s = Euler2D(nx: n, ny: 1, dx: h, dy: 1, gamma: gammaAir)
        for i in 0..<n {
            s.setPrimitive(i, 0, rho: 1, u: (Double(i) + 0.5) * h < 0.5 ? -speedOut : speedOut, v: 0, p: 0.4)
        }
        printTotals("start", s.totals())
        s.run(to: 0.4 / speedOut)
        printTotals("end  ", s.totals())
        printGuards(s)
        var rmin = Double.infinity, pmin = Double.infinity, iMin = 0
        for i in 0..<n {
            if s.rho[i] < rmin { rmin = s.rho[i]; iMin = i }
            pmin = min(pmin, s.pressure(i))
        }
        let tRatio = (s.pressure(iMin) / s.rho[iMin]) / (0.4 / 1.0)
        print("  min density \(fmtE(rmin)), min pressure \(fmtE(pmin)); in the emptiest cell p/rho is \(fmt(tRatio, 3))x the starting gas's (a real expansion only cools)")
        verdict("stress", !s.hasNaN(), "vacuum case u = +-\(Int(speedOut)): no NaN (guard counters above say whether it was needed)")
    }
}

// MARK: - timing

func testTiming() {
    print("\n== timing: single thread, box problem, cells per second ==")
    #if arch(x86_64)
    let arch = "x86_64"
    #elseif arch(arm64)
    let arch = "arm64"
    #else
    let arch = "other"
    #endif
    var cpu = "unknown"
    #if os(macOS)
    var size = 0
    if sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 {
        var buf = [CChar](repeating: 0, count: size)
        if sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0) == 0 { cpu = String(cString: buf) }
    }
    #endif
    if let info = try? String(contentsOfFile: "/proc/cpuinfo", encoding: .utf8),
       let line = info.split(separator: "\n").first(where: { $0.hasPrefix("model name") }) {
        cpu = line.split(separator: ":", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? cpu
    }
    print("  machine: \(arch), CPU \(cpu), \(ProcessInfo.processInfo.activeProcessorCount) logical CPUs (one used)")
    var best: [Int: Double] = [:]
    for n in [200, 400] {
        let h = 1.0 / Double(n)
        let s = Euler2D(nx: n, ny: n, dx: h, dy: h, gamma: gammaAir)
        s.setAllBoundaries(.wall)
        for j in 0..<n {
            for i in 0..<n {
                let x = (Double(i) + 0.5) * h - 0.4, y = (Double(j) + 0.5) * h - 0.45
                s.setPrimitive(i, j, rho: 1, u: 0, v: 0, p: 1 + 2 * exp(-(x * x + y * y) / 0.005))
            }
        }
        let steps = n == 200 ? 200 : 60
        for _ in 0..<5 { s.step(s.maxStableDt()) }   // warm-up
        var bestRate = 0.0
        for _ in 0..<5 {
            let t0 = ProcessInfo.processInfo.systemUptime
            for _ in 0..<steps { s.step(s.maxStableDt()) }
            let dt = ProcessInfo.processInfo.systemUptime - t0
            bestRate = max(bestRate, Double(n * n * steps) / dt)
        }
        best[n] = bestRate
        print("  \(n) x \(n): \(fmt(bestRate / 1e6, 4)) million cell-steps per second (best of 5 runs of \(steps) steps; one step = x and y sweep + time-step search)")
    }
    // Cavity estimate (SI units).
    let rate = min(best[200]!, best[400]!)
    let cell = 0.25e-3, side = 0.06
    let cells = Int((side / cell).rounded())
    let nCells = Double(cells * cells)
    let gasSteps = rate / nCells
    let cAir = (1.4 * 287.0 * 293.0).squareRoot()
    let cHot = (1.4 * 287.0 * 3000.0).squareRoot()
    let cSteel = 5900.0
    let dtSolid = 0.8 * cell / cSteel
    let dtGasCold = 0.8 * cell / cAir
    let dtGasHot = 0.8 * cell / (cHot + 600)
    print("  -- estimate: 6 cm x 6 cm cavity at 0.25 mm cells = \(cells) x \(cells) = \(Int(nCells)) cells")
    print("  gas steps per second (using the slower of the two measured rates): \(fmt(gasSteps, 4)); \(fmt(1000 / gasSteps, 3)) ms per gas step")
    print("  solid step if set by steel (c = 5.9 km/s) on 0.25 mm elements, CFL 0.8: \(fmt(dtSolid * 1e9, 3)) ns")
    print("  gas step allowed by its own CFL: room-temperature air (c = \(fmt(cAir, 3)) m/s) \(fmt(dtGasCold * 1e9, 3)) ns; hot gas 3000 K moving at 600 m/s (c = \(fmt(cHot, 4)) m/s) \(fmt(dtGasHot * 1e9, 3)) ns")
    let simPerSecLock = gasSteps * dtSolid
    let simPerSecHot = gasSteps * dtGasHot
    print("  if the gas steps every solid step: \(fmt(simPerSecLock * 1e6, 3)) microseconds of physical time per second of computing")
    print("  if the gas takes its own (hot-gas) step and the solid sub-cycles: \(fmt(simPerSecHot * 1e6, 3)) microseconds per second")
    print("  for scale: 100 microseconds of event needs \(fmt(100e-6 / dtSolid, 4)) solid steps")
    print("  (gas cost per solid step if locked: \(fmt(1000 / gasSteps, 3)) ms; cost per solid step if the gas steps every \(Int(dtGasHot / dtSolid)) solid steps: \(fmt(1000 / gasSteps / Double(Int(dtGasHot / dtSolid)), 3)) ms)")
    let coldRatio = Int(dtGasCold / dtSolid)
    print("  (room-temperature air could step every \(coldRatio) solid steps: \(fmt(1000 / gasSteps / Double(coldRatio), 3)) ms per solid step)")
    // Pass/fail threshold, my choice, set before the first timing run: the hot-gas case must cost
    // no more than 2 ms per solid step, about 10x the solid's own step on this same kind of VM
    // (0.1 to 0.3 ms per step for the 2,000 to 3,000-triangle example scenes, research/faster-runs/BENCHMARKS.md).
    let costPerSolidStepMs = 1000 / gasSteps / Double(max(1, Int(dtGasHot / dtSolid)))
    verdict("timing", costPerSolidStepMs <= 2.0,
            "hot-gas cavity costs <= 2 ms per solid step (about 10x an example scene's solid step) when the gas takes its own step (got \(fmt(costPerSolidStepMs, 3)) ms)")
}

// MARK: - dispatch

let args = CommandLine.arguments.dropFirst()
let which = args.first ?? "all"
let tests: [String: () -> Void] = [
    "sod1d": testSod1D, "sod2d": testSod2D, "box": testBox, "reflect": testReflect,
    "timing": testTiming, "stress": testStress,
    "couple-spring": testCoupleSpring, "couple-light": testCoupleLight, "couple-bar": testCoupleBar,
    "eb-box": testEBBox, "eb-wedge": testEBWedge, "eb-piston": testEBPiston, "eb-lid": testEBLid, "eb-slide": testEBSlide, "eb-push": testEBPush,
    "tri-ring": testTriRing, "tri-limit": testTriLimit, "def-still": testDefStill, "def-ring": testDefRing,
    "burst-solid": testBurstSolid, "burst-gas": testBurstGas,
    "crack-sealed": testCrackSealed, "orifice-blow": testOrificeBlow, "orifice-blow-slit": testOrificeBlowSlit, "orifice-wide": testOrificeWide, "orifice-cd": testOrificeCd, "resolved-slit": testResolvedSlit, "resolved-held": testResolvedHeld, "tear-vent": testTearVent, "thin-slit": testThinSlit, "thin-slit-one": testThinSlitOne, "resolved-slit-one": testResolvedSlitOne,
]
if which == "all" {
    for name in ["sod1d", "sod2d", "box", "reflect", "stress", "timing", "couple-spring", "couple-light", "couple-bar", "eb-box", "eb-wedge", "eb-slide", "eb-piston", "eb-lid", "eb-push", "tri-ring", "tri-limit", "def-still", "def-ring", "burst-solid", "burst-gas", "crack-sealed", "orifice-cd", "orifice-blow", "orifice-blow-slit", "orifice-wide", "resolved-slit", "resolved-held", "thin-slit", "tear-vent"] { tests[name]!() }
} else if let t = tests[which] {
    t()
} else {
    print("usage: GasProto <sod1d | sod2d | box | reflect | timing | stress | couple-spring | couple-light | couple-bar | eb-box | eb-wedge | eb-slide | eb-piston | eb-lid | eb-push | tri-ring | tri-limit | def-still | def-ring | burst-solid | burst-gas | crack-sealed | orifice-cd | orifice-blow | orifice-blow-slit | orifice-wide | resolved-slit | resolved-held | thin-slit | tear-vent | all>")
    exit(2)
}
print("")
if failures.isEmpty {
    print("ALL PASS (\(which))")
} else {
    print("FAILURES (\(failures.count)):")
    for f in failures { print("  - \(f)") }
    exit(1)
}
