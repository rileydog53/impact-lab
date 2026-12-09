import Foundation
import ImpactPhysics
import simd

/// Ductile tearing (Johnson-Cook damage as a failure criterion). Numerical checks only: the damage constants are
/// published fits quoted second-hand, and a local criterion like this one is mesh dependent, which is reported, not hidden.
///
///     ImpactCheck --ductile-tearing            point tests, switch-off identity, copper case at three mesh sizes
///     ImpactCheck --ductile-tearing quick      point tests, switch-off identity, copper case at one mesh size
func ductileTearingCheck(quick: Bool) throws {
    // 1. Point test: one copper element pulled in plane strain. Damage = sum of dε_p / ε_f(η, rate, T*); compression
    //    below the cutoff adds none; with no criterion on the law the element answers exactly as before.
    var copperPart = AssemblyPart("Copper")
    MaterialProfile.copperC110.apply(to: &copperPart)
    let copper = copperPart.material
    guard let heat = HeatSoftening.law(for: copper), let damageLaw = DuctileDamage.law(for: copper) else {
        require(false, "Copper has no heat-softening or tearing law"); return
    }
    require(damageLaw == .ofhcCopper, "Copper must use the OFHC copper constants")
    let base = copperPart.plasticity.model(for: copper)
    let plain = base.softened(heat), tearing = base.softened(heat.tearing(damageLaw))
    var h1 = J2History(), h2 = J2History(), t1 = ThermalPoint(temperature: 294), t2 = ThermalPoint(temperature: 294)
    var independent = 0.0, etaRange = (Double.infinity, -Double.infinity)
    for i in 1...600 {
        // Stretch along x with a small lateral contraction, so the metal flows with a moderate positive triaxiality.
        let stretch = 1 + 0.002 * Double(i)
        let x = Point(stretch, 0), y = Point(0, pow(stretch, -0.8)), dt = 1e-6
        guard let r1 = plain.update(x: x, y: y, from: h1, thermal: t1, dt: dt),
              let r2 = tearing.update(x: x, y: y, from: h2, thermal: t2, dt: dt) else { require(false, "update failed"); return }
        require(r1.piolaX == r2.piolaX && r1.equivalentStress == r2.equivalentStress && r1.thermal!.temperature == r2.thermal!.temperature,
                "The tearing criterion changed the stress or temperature (it must only count damage)")
        let dAlpha = r2.history.equivalentStrain - h2.equivalentStrain
        if dAlpha > 0 {
            // Independent recomputation from the returned stress: Kirchhoff tau = P F^T with F = diag(x, 1, 1).
            let tauXX = r2.piolaX.x * x.x, tauYY = r2.piolaY.y * y.y, tauZZ = r2.cauchyZZ * x.x * y.y
            let eta = (tauXX + tauYY + tauZZ) / 3 / r2.equivalentStress
            independent += damageLaw.increment(dAlpha, triaxiality: eta, rate: dAlpha / dt, referenceRate: heat.referenceRate,
                                               homologous: heat.homologous(r2.thermal!.temperature))
            etaRange = (min(etaRange.0, eta), max(etaRange.1, eta))
        }
        h1 = r1.history; t1 = r1.thermal!; h2 = r2.history; t2 = r2.thermal!
    }
    require(t1.damage == 0, "No criterion: damage must stay 0")
    require(t2.damage > 0, "Plastic stretching must add damage")
    let alpha = h2.equivalentStrain
    require(abs(t2.damage - independent) <= 1e-9 * independent,
            String(format: "Damage %.6f vs independent sum %.6f", t2.damage, independent))
    // Pure compression: no damage.
    var hc = J2History(), tc = ThermalPoint(temperature: 294)
    for i in 1...300 {
        let s = 1 - 0.001 * Double(i)
        guard let r = tearing.update(x: Point(s, 0), y: Point(0, s), from: hc, thermal: tc, dt: 1e-6) else { break }
        hc = r.history; tc = r.thermal!
    }
    require(tc.damage == 0, "Equal biaxial compression added damage \(tc.damage)")
    print(String(format: "  1. Point tests: plastic strain %.3f in plane-strain tension gave damage %.3f (independent sum of dε_p/ε_f from the returned stress agrees to 1e-9; triaxiality %.2f…%.2f, stretch with partial contraction); stress and temperature identical with and without the criterion; biaxial compression adds none",
                 alpha, t2.damage, etaRange.0, etaRange.1))

    // 1b. Damage softening, one copper element pulled past onset with a 1.8 mm element size. Until damage reaches 1 the
    //     answer is the same as with no element size (no softening). After it, the stiffness loss w rises to its
    //     maximum and the stress falls to the kept share; the work done by the stress equals elastic + stored + heat
    //     (energy closes); the work of tearing per volume is about G_f / h (the crack band); squeezing the torn
    //     element back gives the same pressure as an intact one (it is not crushed).
    do {
        // The trial is off in the app; switch it on for this point test only, and back off after.
        DuctileDamage.softeningOff = false
        defer { DuctileDamage.softeningOff = true }
        let h = 0.0018
        var hs = J2History(), ts = ThermalPoint(temperature: 294), hn = J2History(), tn = ThermalPoint(temperature: 294)
        var work = 0.0, previous: (Point, Point, Point, Point)? = nil, peak = 0.0, last = 0.0, onsetSame = true
        var stretch = 1.0, lateral = 1.0
        for _ in 1...6000 {
            // Nearly volume-keeping stretch (a real metal barely changes volume), slightly dilating so it tears.
            stretch *= 1.001; lateral = pow(stretch, -0.999)
            let x = Point(stretch, 0), y = Point(0, lateral), dt = 1e-7
            guard let rs = tearing.update(x: x, y: y, from: hs, thermal: ts, dt: dt, size: h),
                  let rn = tearing.update(x: x, y: y, from: hn, thermal: tn, dt: dt) else { require(false, "softening update failed"); return }
            if ts.damage < 1 && (rs.piolaX != rn.piolaX || rs.thermal!.temperature != rn.thermal!.temperature) { onsetSame = false }
            if let (px, py, ox, oy) = previous { work += 0.5 * simd_dot(px + rs.piolaX, x - ox) + 0.5 * simd_dot(py + rs.piolaY, y - oy) }
            previous = (rs.piolaX, rs.piolaY, x, y)
            peak = max(peak, rs.equivalentStress); last = rs.equivalentStress
            hs = rs.history; ts = rs.thermal!; hn = rn.history; tn = rn.thermal!
            if ts.softening >= DuctileDamage.maximumSoftening && ts.tearStretch > 0 { break }
        }
        require(onsetSame, "Softening changed the answer before damage reached 1")
        require(ts.softening >= DuctileDamage.maximumSoftening, String(format: "Stiffness loss only reached %.3f", ts.softening))
        guard let final = tearing.update(x: previous!.2, y: previous!.3, from: hs, thermal: ts, dt: 1e-7, size: h) else { require(false, "update failed"); return }
        let books = final.elasticEnergy + final.hardeningEnergy + final.dissipation
        // Work counted from the first step on (the first increment's work is the elastic energy of step 1 to good accuracy).
        let closure = abs(work - books) / books
        require(closure < 2e-3, String(format: "Softening element: work %.4g J/m³ vs elastic+stored+heat %.4g (%.3f%%)", work, books, 100 * closure))
        require(last <= 1.2 * (1 - DuctileDamage.maximumSoftening) * peak,
                String(format: "Torn element still carries %.0f MPa of %.0f MPa peak", last / 1e6, peak / 1e6))
        let opened = DuctileDamage.maximumSoftening
        let band = ts.tearWork, expected = damageLaw.resolvedTearEnergy * (1 - (1 - opened) * (1 - opened)) / h
        // Released elastic energy + plastic work after onset, per volume, against the share of G_f the band pays before
        // the face opens, over h (linear softening: G_f × (1 − (1 − w)²); the face pays the rest).
        require(band > 0.5 * expected && band < 2 * expected, String(format: "Band work %.3g J/m³ vs G_f/h %.3g", band, expected))
        // Squeeze the torn element and an intact one by 2% in volume from the unstrained shape.
        let squeeze = Point(0.98, 0), keep = Point(0, 1)
        guard let torn = tearing.update(x: squeeze, y: keep, from: J2History(), thermal: ts, dt: 1e-7, size: h),
              let sound = tearing.update(x: squeeze, y: keep, from: J2History(), thermal: { var t = ts; t.tearStretch = 0; t.softening = 0; return t }(), dt: 1e-7, size: h)
        else { require(false, "squeeze update failed"); return }
        require(torn.piolaX == sound.piolaX && torn.piolaY == sound.piolaY,
                String(format: "Squeezed torn element stress %.4g vs intact %.4g", torn.piolaX.x, sound.piolaX.x))
        print(String(format: "  1b. Damage softening trial, off in the app (h = 1.8 mm): identical to no softening before onset; stress fell from %.0f to %.1f MPa (stiffness loss %.2f); work of the stress vs elastic + stored + heat agrees to %.3f%%; band work %.2g J/m³ vs its share of G_f over h %.2g; squeezed 2%% the torn element pushes back exactly as an intact one (shear and pressure)",
                     peak / 1e6, last / 1e6, ts.softening, 100 * closure, band, expected))
    }

    // 1d. Shear tearing (off in the app): one copper element sheared with a slight squeeze (triaxiality below 0 but above
    //     the −1/3 cutoff), 1.8 mm element size. Damage reaches 1 either way (the Johnson-Cook sum already counts this
    //     state). With the switch off the crack band never opens, as before; with it on the band opens and the stress
    //     falls to the kept share. Before onset both answers are identical.
    do {
        DuctileDamage.softeningOff = false
        defer { DuctileDamage.softeningOff = true; DuctileDamage.shearTearing = false }
        let h = 0.0018, squeeze = 0.9998
        func shear(_ on: Bool) -> (thermal: ThermalPoint, peak: Double, last: Double, gamma: Double, eta: (Double, Double), trace: [Double])? {
            DuctileDamage.shearTearing = on
            var hs = J2History(), ts = ThermalPoint(temperature: 294), peak = 0.0, last = 0.0, gamma = 0.0
            var eta = (Double.infinity, -Double.infinity), trace: [Double] = []
            while gamma < 40 {
                gamma += 0.002
                let x = Point(squeeze, 0), y = Point(gamma, 1), dt = 1e-7
                guard let r = tearing.update(x: x, y: y, from: hs, thermal: ts, dt: dt, size: h) else { return nil }
                if r.history.equivalentStrain > hs.equivalentStrain, ts.damage < 1 {
                    // Independent triaxiality from the returned stress: Kirchhoff τ = P Fᵀ, so tr τ = P·F column by
                    // column plus τzz = σzz × J (J = det F = the squeeze).
                    let mean = (simd_dot(r.piolaX, x) + simd_dot(r.piolaY, y) + r.cauchyZZ * squeeze) / 3
                    let value = mean / r.equivalentStress
                    eta = (min(eta.0, value), max(eta.1, value))
                }
                if ts.damage < 1 { trace.append(r.equivalentStress) }
                peak = max(peak, r.equivalentStress); last = r.equivalentStress
                hs = r.history; ts = r.thermal!
                // Off: go on well past onset (damage 1.5) to show the band stays shut. On: stop once it has opened fully.
                if on ? ts.softening >= DuctileDamage.maximumSoftening && ts.tearStretch > 0 : ts.damage >= 1.5 { break }
            }
            return (ts, peak, last, gamma, eta, trace)
        }
        guard let off = shear(false), let on = shear(true) else { require(false, "shear update failed"); return }
        require(off.thermal.damage >= 1, String(format: "Sheared copper reached only damage %.3f by shear %.1f", off.thermal.damage, off.gamma))
        require(off.thermal.tearStretch == 0 && off.thermal.softening == 0,
                "With shear tearing off, a sheared and squeezed element opened its crack band (it must not, as before)")
        require(on.eta.1 < 0 && on.eta.0 > DuctileDamage.triaxialityCutoff,
                String(format: "Triaxiality %.3f…%.3f is not between the −1/3 cutoff and 0", on.eta.0, on.eta.1))
        let common = min(off.trace.count, on.trace.count)
        require(common > 0 && zip(off.trace.prefix(common), on.trace.prefix(common)).allSatisfy { $0 == $1 },
                "Shear tearing changed the answer before damage reached 1")
        require(on.thermal.tearStretch > 0 && on.thermal.softening >= DuctileDamage.maximumSoftening,
                String(format: "With shear tearing on, the band opened %.3g m and lost %.3f stiffness", on.thermal.tearStretch, on.thermal.softening))
        require(on.last <= 1.2 * (1 - DuctileDamage.maximumSoftening) * on.peak,
                String(format: "Sheared torn element still carries %.0f MPa of %.0f MPa peak", on.last / 1e6, on.peak / 1e6))
        print(String(format: "  1d. Shear tearing, off in the app (h = 1.8 mm, shear with a 0.02%% squeeze, triaxiality %.3f…%.3f): damage reached 1 at shear %.1f; off, the band stays shut (as before); on, identical until onset, then the stress fell from %.0f to %.1f MPa by shear %.1f (stiffness loss %.2f)",
                     on.eta.0, on.eta.1, off.trace.count == 0 ? 0 : 0.002 * Double(off.trace.count), on.peak / 1e6, on.last / 1e6, on.gamma, on.thermal.softening))
    }

    // 1e. Shear tearing at a torn triangle's faces: a uniform squeeze p on every side plus a shear p/2 leaves every face
    //     in compression, and the largest shear-to-squeeze ratio any face can have is 1/√3 (at 15° off the axes; worked
    //     by hand: (½cos φ)/(1 − ½sin φ) peaks at sin φ = ½). So with the switch off no face opens; with friction 0.8
    //     (above 1/√3) none opens either; with friction 0.2 faces open, and each one that opened passes Coulomb's test
    //     |τ| ≥ μ|σn| on its own orientation.
    do {
        defer { DuctileDamage.softeningOff = true; DuctileDamage.shearTearing = false }
        let scene = DuctileTearingScene.copperPlate(speed: 500, resolution: 4)
        let simulation = try AssemblySimulation(scene, refinement: scene.resolution.rawValue, stepLimit: .infinity)
        guard let index = scene.parts.indices.first(where: { DuctileDamage.law(for: scene.parts[$0].material) == .ofhcCopper }) else {
            require(false, "The copper plate scene has no copper part"); return
        }
        let body = simulation.body(index), mesh = body.mesh
        let p = 200e6
        let load = mesh.elements.map { _ in ElementPiola(Point(-p, 0.5 * p), Point(0.5 * p, -p)) }
        // One torn triangle near the middle of the plate.
        let middle = mesh.reference.reduce(Point.zero, +) / Double(mesh.reference.count)
        func centre(_ i: Int) -> Point { let e = mesh.elements[i]; return (mesh.reference[e.a] + mesh.reference[e.b] + mesh.reference[e.c]) / 3 }
        let torn = mesh.elements.indices.min { simd_length(centre($0) - middle) < simd_length(centre($1) - middle) }!
        var damage = Array(repeating: 0.0, count: mesh.elements.count); damage[torn] = 1.2
        func opened(_ friction: Double?) -> Int {
            var specimen = MaterialFracture(tearingBody: body, tearEnergy: 1e4, slidingFriction: friction)
            guard let split = specimen.insert(position: mesh.reference, piola: load, mesh: mesh, damage: damage) else { return 0 }
            return split.mesh.reference.count - mesh.reference.count
        }
        let none = opened(nil), high = opened(0.8), low = opened(0.2)
        require(none == 0, "With shear tearing off, a squeezed torn triangle opened \(none) new nodes")
        require(high == 0, "Friction 0.8 is above the largest shear-to-squeeze ratio (1/√3) but faces opened")
        require(low > 0, "Friction 0.2 is below the shear-to-squeeze ratio of the torn triangle's faces but none opened")
        // Hand check per face of the torn triangle: which faces should pass at friction 0.2.
        let e = mesh.elements[torn]
        var passing = 0
        for (a, b) in [(e.a, e.b), (e.b, e.c), (e.c, e.a)] {
            let t = simd_normalize(mesh.reference[b] - mesh.reference[a]), n = Point(t.y, -t.x)
            let traction = n.x * Point(-p, 0.5 * p) + n.y * Point(0.5 * p, -p)
            let sn = simd_dot(traction, n), tau = simd_dot(traction, t)
            require(sn < 0, "A face of the torn triangle was not squeezed")
            require(abs(tau) / -sn <= 1 / 3.0.squareRoot() + 1e-12, "A face's shear-to-squeeze ratio passed 1/√3")
            if abs(tau) >= 0.2 * -sn { passing += 1 }
        }
        require(passing > 0, "By hand no face of the torn triangle passes Coulomb at friction 0.2")
        print(String(format: "  1e. Sliding faces (squeeze %.0f MPa, shear %.0f MPa, so every face is squeezed): off, no face opens; friction 0.8 (above the largest ratio 1/√3), none opens; friction 0.2, %d new node(s) where %d of the torn triangle's 3 faces pass Coulomb by hand",
                     p / 1e6, 0.5 * p / 1e6, low, passing))
    }

    // 1c. Nonlocal damage averaging on plain strips (1 mm and 0.5 mm squares, radius 3 mm): a field that is the same
    //     everywhere stays the same; a straight-line field is kept away from the ends (the bell weight is symmetric);
    //     one damaged element spreads only within the radius, by the same physical distance on both meshes; nothing
    //     crosses a cut (two strips side by side whose nodes are not shared).
    do {
        let radius = 0.003
        func strip(_ columns: Int, rows: Int) -> Mesh { Mesh.bar(columns: columns, rows: rows, width: 0.04, height: 0.004) }
        func centre(_ m: Mesh, _ i: Int) -> Point { let e = m.elements[i]; return (m.reference[e.a] + m.reference[e.b] + m.reference[e.c]) / 3 }
        var spreads: [Double] = []
        for (columns, rows) in [(40, 4), (80, 8)] {
            let mesh = strip(columns, rows: rows)
            let n = mesh.elements.count
            let avg = NonlocalDamage(mesh: mesh, radius: radius) { _ in 0 }
            let flat = (0..<n).map { _ in 0.37 }
            require((0..<n).allSatisfy { abs(avg.average($0, flat) - 0.37) < 1e-14 }, "Nonlocal averaging changed a uniform field")
            let line = (0..<n).map { centre(mesh, $0).x }
            let interior = (0..<n).filter { centre(mesh, $0).x > -0.04 + radius && centre(mesh, $0).x < -radius }
            let worst = interior.map { abs(avg.average($0, line) - line[$0]) }.max() ?? 1
            require(worst < 0.02 * radius, String(format: "Nonlocal averaging moved a straight-line field by %.3g mm", 1e3 * worst))
            // One element in the middle of the strip, at mid-height, damaged.
            let middle = (0..<n).min { simd_length(centre(mesh, $0) - Point(-0.02, 0)) < simd_length(centre(mesh, $1) - Point(-0.02, 0)) }!
            var spike = [Double](repeating: 0, count: n); spike[middle] = 1
            let reach = (0..<n).filter { avg.average($0, spike) > 0 }.map { simd_length(centre(mesh, $0) - centre(mesh, middle)) }.max() ?? 0
            require(reach < radius, String(format: "Damage spread %.2f mm, beyond the %.1f mm radius", 1e3 * reach, 1e3 * radius))
            spreads.append(reach)
        }
        require(abs(spreads[0] - spreads[1]) < 1.01e-3, String(format: "Spread %.2f vs %.2f mm on the two meshes", 1e3 * spreads[0], 1e3 * spreads[1]))
        // A cut: two strips touching along x = 0 with separate nodes.
        let left = strip(20, rows: 4)
        let shifted = left.reference.map { $0 + Point(0.04, 0) }
        let offset = left.reference.count
        let tris = left.elements.map { ($0.a, $0.b, $0.c) } + left.elements.map { ($0.a + offset, $0.b + offset, $0.c + offset) }
        let cut = Mesh(reference: left.reference + shifted, triangles: tris, boundary: [])
        let avg = NonlocalDamage(mesh: cut, radius: radius) { _ in 0 }
        let n = cut.elements.count
        let edge = (0..<(n / 2)).max { centre(cut, $0).x < centre(cut, $1).x }!
        var spike = [Double](repeating: 0, count: n); spike[edge] = 1
        require((n / 2..<n).allSatisfy { avg.average($0, spike) == 0 }, "Nonlocal damage crossed a cut")
        require((0..<(n / 2)).filter { avg.average($0, spike) > 0 }.count > 3, "Nonlocal damage did not spread on its own side")
        print(String(format: "  1c. Nonlocal damage averaging (radius %.0f mm): uniform field unchanged, straight-line field kept to 2%% of the radius, one damaged element spreads %.2f / %.2f mm on 1 / 0.5 mm meshes (within the radius), nothing crosses a cut",
                     1e3 * radius, 1e3 * spreads[0], 1e3 * spreads[1]))
    }

    // 2. Switch off is bit-identical: tearing absent, false, or true without heat softening.
    func finish(_ scene: AssemblyScene) throws -> AssemblySimulation {
        require(scene.issues().isEmpty, scene.issues().joined(separator: "; "))
        var run = try AssemblyRun(scene)
        while run.step() {}
        require(run.simulation.failure == nil, run.simulation.failure ?? "run failed")
        return run.simulation
    }
    func same(_ a: AssemblySimulation, _ b: AssemblySimulation) -> Bool {
        (0..<a.bodyCount).allSatisfy { a.body($0).position == b.body($0).position && a.plasticStrain($0) == b.plasticStrain($0) }
            && a.energies.total == b.energies.total && a.dt == b.dt
    }
    var heatOn = AssemblyScene.metalImpactExample(); heatOn.heatSoftening = true
    var tearFalse = heatOn; tearFalse.ductileTearing = false
    var tearNoHeat = AssemblyScene.metalImpactExample(); tearNoHeat.ductileTearing = true
    let refHeat = try finish(heatOn), refPlain = try finish(AssemblyScene.metalImpactExample())
    require(same(refHeat, try finish(tearFalse)), "ductileTearing false differs from absent")
    require(same(refPlain, try finish(tearNoHeat)), "ductileTearing without heat softening must do nothing")
    let json = String(decoding: try JSONEncoder().encode(heatOn), as: UTF8.self)
    require(!json.contains("ductileTearing"), "A scene with tearing unset must not write the key")
    var onScene = heatOn; onScene.ductileTearing = true
    let back = try JSONDecoder().decode(AssemblyScene.self, from: try JSONEncoder().encode(onScene))
    require(back.ductileTearingOn, "ductileTearing did not round-trip")
    // The app's own Open goes through the strict document reader, which once rejected these switches, so a saved
    // experiment with any of them set could not be reopened (Joseph's 40-plate scene, 2026-12-08).
    var switches = onScene; switches.damageSoftening = false; switches.shearTearing = true; switches.averagedCracking = true
    let reopened = try AssemblyScene.document(try JSONEncoder().encode(switches))
    require(reopened == switches, "A saved scene with every tearing switch set did not reopen unchanged")
    var softOn = onScene; softOn.damageSoftening = true
    require(try AssemblyScene.document(try JSONEncoder().encode(softOn)).damageSofteningOn, "damageSoftening true did not reopen as on")
    print("  2. Switch off (absent, false, or on without heat softening) is bit-identical in positions, plastic strain, energy and step; the key is not written when unset")

    // 3. Copper plate struck by an elastic steel ball. Tear time, torn faces, pieces and their heat at several mesh
    //    sizes; energy closure every step.
    let speed = Double(ProcessInfo.processInfo.environment["TEAR_SPEED"] ?? "") ?? 500
    let levels: [Int] = quick ? [5] : [4, 5, 7]
    var rows: [String] = []
    for level in levels {
        let scene = DuctileTearingScene.copperPlate(speed: speed, resolution: level)
        require(scene.issues().isEmpty, scene.issues().joined(separator: "; "))
        var run = try AssemblyRun(scene)
        let initial = run.simulation.initialEnergy
        var worst = 0.0
        let started = Date()
        while run.step() {
            worst = max(worst, abs(run.simulation.energies.total - initial) / initial)
        }
        let s = run.simulation
        if let failure = s.failure {
            rows.append(String(format: "     x%d: STOPPED (a crash, not a quiet error) at %.1f us: %@", level, 1e6 * s.time, failure))
            require(false, "Copper tearing run stopped at x\(level): \(failure)")
            continue
        }
        let reading = s.fractureReading(0)
        let pieces = s.materialPieces(0)
        // A "fragment" is a piece under 5% of the plate's mass; bigger pieces are the plate broken into large parts.
        let total = pieces.reduce(0) { $0 + $1.mass }
        let shed = pieces.filter { $0.mass < 0.05 * total }
        let large = pieces.count - shed.count
        let hottest = shed.compactMap(\.temperature).max()
        let fastest = shed.map { simd_length($0.velocity) }.max() ?? 0
        let e = s.energies
        rows.append(String(format: "     x%d (%.2f mm): first tear %@, torn faces %d, pieces %d (%d large, %d fragments totalling %.1f g/m), hottest fragment %@, fastest %.0f m/s, fracture energy %.1f J/m, plastic+stored %.0f J/m, worst energy error %.3f%%, %.0f s",
            level, 9.0 / Double(level), reading?.firstTear.map { String(format: "%.1f us", 1e6 * $0) } ?? "none",
            reading?.tornEdges ?? 0, pieces.count, large, shed.count, 1000 * shed.reduce(0) { $0 + $1.mass },
            hottest.map { String(format: "%.0f K", $0) } ?? "n/a", fastest, e.fracture, e.plastic + e.hardening, 100 * worst,
            Date().timeIntervalSince(started)))
        // Heat books: peak element temperature, and what share of the plastic work the solver kept as stored
        // (hardening) energy rather than heat: 1 − the Library heat share (copper 0.6 since 2026-12-06, so 40% stored).
        let temps = s.temperatureField(0)
        let heatJ = e.plastic, storedJ = e.hardening
        rows.append(String(format: "         heat books: hottest element %.0f K, plastic work %.0f J/m of which %.0f%% booked as stored, %.0f%% as heat",
            temps.max() ?? 0, heatJ + storedJ, 100 * storedJ / max(heatJ + storedJ, 1e-30), 100 * heatJ / max(heatJ + storedJ, 1e-30)))
        require(worst < 0.02, String(format: "Energy ledger off by %.2f%% at x%d (quietly wrong, not a crash)", 100 * worst, level))
        require((reading?.tornEdges ?? 0) > 0, "Copper plate never tore at \(speed) m/s, x\(level)")
    }
    print(String(format: "  3. Elastic steel ball (10 mm) into an 8 mm copper plate at %.0f m/s:", speed))
    rows.forEach { print($0) }
    print("     Mesh dependence: each torn face costs a fixed tearing energy (G_f), but where a tear starts is decided element by element, so tear time and the count of small slivers still change with mesh size; compare the rows above, do not read one row as a prediction. Fuller study: ImpactCheck --tearing-mesh-trend.")

    // 4. The damage softening trial reaches the run when the mesh trend asks for it (`--tearing-mesh-trend soften`).
    //    Since Dec 6 2026 every run sets the global switch from its scene, which silently undid the trend's own switch.
    //    Now the trial travels on the scene: a run built with it softens (softening-band work above zero), a run built
    //    without it leaves the switch off even if it was left on before, and the off scene is the scene unchanged.
    do {
        defer { DuctileDamage.softeningOff = true }
        let base = DuctileTearingScene.copperPlate(speed: 500, resolution: 4)
        let off = tearingTrendScene(base, softening: false), on = tearingTrendScene(base, softening: true)
        // Since 2026-12-07 softening is on by default: a scene that does not say is on, and the trend's off row says off.
        require(base.damageSofteningOn, "Damage softening is not on by default for a tearing scene")
        require(!off.damageSofteningOn && on.damageSofteningOn, "The trend's off/on rows did not set damage softening off/on")
        DuctileDamage.softeningOff = false
        _ = try AssemblySimulation(off, refinement: off.resolution.rawValue, stepLimit: .infinity)
        require(DuctileDamage.softeningOff, "A run without the softening trial left damage softening on")
        var s = try AssemblySimulation(on, refinement: on.resolution.rawValue, stepLimit: .infinity)
        require(!DuctileDamage.softeningOff, "A run with the softening trial started with damage softening off")
        let started = Date()
        while s.bulkTearingWork(0) <= 0, s.step() {}
        require(s.failure == nil, "Softening run stopped: \(s.failure ?? "")")
        let band = s.bulkTearingWork(0)
        require(band > 0, "The softening trial did no softening-band work on the x4 copper plate")
        print(String(format: "  4. Mesh trend softening switch reaches the run: x4 copper plate with the trial did %.3g J/m of softening-band work by %.1f us (stopped there, %.0f s); with it set off the switch stays off; a scene that does not say has it on (the default)",
                     band, 1e6 * s.time, Date().timeIntervalSince(started)))
    }
}

enum DuctileTearingScene {
    static func copperPlate(speed: Double, resolution: Int) -> AssemblyScene {
        var scene = AssemblyScene.copperTearExample(speed: speed, resolution: resolution)
        // TEAR_VISC=1 turns shock smoothing back on to reproduce its step-guard stop.
        if ProcessInfo.processInfo.environment["TEAR_VISC"] != nil { scene.bulkViscosity = .standard }
        return scene
    }
}
