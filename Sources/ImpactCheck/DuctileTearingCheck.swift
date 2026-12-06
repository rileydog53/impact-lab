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
        // (hardening) energy rather than heat. Real metals keep roughly 10% (Taylor-Quinney); see PLAN.md.
        let temps = s.temperatureField(0)
        let heatJ = e.plastic, storedJ = e.hardening
        rows.append(String(format: "         heat books: hottest element %.0f K, plastic work %.0f J/m of which %.0f%% booked as stored, %.0f%% as heat",
            temps.max() ?? 0, heatJ + storedJ, 100 * storedJ / max(heatJ + storedJ, 1e-30), 100 * heatJ / max(heatJ + storedJ, 1e-30)))
        require(worst < 0.02, String(format: "Energy ledger off by %.2f%% at x%d (quietly wrong, not a crash)", 100 * worst, level))
        require((reading?.tornEdges ?? 0) > 0, "Copper plate never tore at \(speed) m/s, x\(level)")
    }
    print(String(format: "  3. Elastic steel ball (10 mm) into an 8 mm copper plate at %.0f m/s:", speed))
    rows.forEach { print($0) }
    print("     Mesh dependence: the criterion is local (no length scale), so tear time and fragment count change with mesh size; compare the rows above, do not read one row as a prediction.")
}

enum DuctileTearingScene {
    /// Copper plate (8 mm x 60 mm) struck edge-on through its thickness by a 10 mm elastic steel ball. Heat softening and
    /// ductile tearing on, shock smoothing off.
    static func copperPlate(speed: Double, resolution: Int) -> AssemblyScene {
        var scene = AssemblyScene()
        var plate = AssemblyPart("Copper plate", size: Point(0.008, 0.06)); plate.center = Point(0.004, 0)
        MaterialProfile.copperC110.apply(to: &plate)
        var ball = AssemblyPart("Steel ball", size: Point(0.01, 0.01)); ball.shape = .round
        ball.center = Point(-0.0051, 0); ball.velocity = Point(speed, 0)
        MaterialProfile.structuralSteel.apply(to: &ball, elasticOnly: true)
        scene.parts = [plate, ball]
        scene.duration = 0.0001
        scene.meshResolution = AssemblyScene.Resolution(rawValue: resolution)
        // Shock smoothing off: with it on, crushing a torn sliver trips its step guard and the run stops (a loud stop,
        // reported in PLAN.md). TEAR_VISC=1 turns it back on to reproduce that.
        scene.bulkViscosity = ProcessInfo.processInfo.environment["TEAR_VISC"] == nil ? nil : .standard
        scene.heatSoftening = true
        scene.ductileTearing = true
        scene.monitor = plate.id
        return scene
    }
}
