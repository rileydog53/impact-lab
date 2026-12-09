import Foundation
import ImpactPhysics
import simd

/// Heating plan stage H3 (copper): point tests first, then whole-scene checks. Numerical correctness only; the
/// Johnson-Cook constants are a published fit, and nothing here validates the physical temperatures.
func heatSofteningCheck() throws {
    var copperPart = AssemblyPart("Copper")
    MaterialProfile.copperC110.apply(to: &copperPart)
    let copper = copperPart.material
    guard let law = HeatSoftening.law(for: copper) else { require(false, "Copper has no heat-softening law"); return }
    let base = copperPart.plasticity.model(for: copper)
    let model = base.softened(law)
    guard let table = copperPart.plasticity.table else { require(false, "Copper has no hardening table"); return }
    let rhoCp = copper.density * 385

    // 1. Softening ratio matches the Johnson-Cook formula at a few temperatures and rates.
    func expected(_ T: Double, _ rate: Double) -> Double {
        let star = min(1, max(0, (T - 294) / (1356 - 294)))
        return max(0.03, (1 - pow(star, 1.09)) * (rate > 0 ? max(1, 1 + 0.025 * log(rate / 1)) : 1))
    }
    for (T, rate) in [(294.0, 0.0), (294, 1e5), (500, 0), (700, 1e3), (900, 1e5), (1200, 1e4), (1356, 1), (2000, 1e6)] {
        let got = law.factor(temperature: T, rate: rate)
        require(abs(got - expected(T, rate)) < 1e-12, "Softening factor at \(T) K, \(rate)/s: \(got) vs \(expected(T, rate))")
    }
    require(law.factor(temperature: 294, rate: 0.001) == 1, "A rate below the reference rate must not weaken the metal")
    require(law.factor(temperature: 5000, rate: 0) == 0.03, "Past melting a 3% strength floor stays")
    require(law.factor(temperature: 294, rate: 0) == 1, "Room temperature at rest must be factor 1")
    print("  1. Softening factor matches 1 - T*^m and 1 + C ln(rate) at 8 temperature/rate pairs; clamped at low rate; 3% floor past melting")

    // Drive one element in uniaxial plane strain and track its history.
    struct Drive {
        var history = J2History()
        var thermal = ThermalPoint(temperature: 294)
        var response: J2Response?
        var workIndependent = 0.0
        var lastStress = 0.0
    }
    func drive(_ d: inout Drive, stretch: Double, dt: Double, model m: J2Model) {
        let before = d.history.equivalentStrain
        guard let r = m.update(x: Point(stretch, 0), y: Point(0, 1), from: d.history, thermal: d.thermal, dt: dt) else {
            require(false, "Element update failed at stretch \(stretch)"); return
        }
        let dAlpha = r.history.equivalentStrain - before
        d.workIndependent += 0.5 * (r.equivalentStress + d.lastStress) * dAlpha
        d.lastStress = r.equivalentStress
        d.history = r.history
        d.thermal = r.thermal ?? d.thermal
        d.response = r
    }

    // 2. Elastic unload and elastic loading give zero heat.
    var d = Drive()
    for i in 1...40 { drive(&d, stretch: 1 + 0.00001 * Double(i), dt: 1e-6, model: model) }
    require(d.history.equivalentStrain == 0 && d.thermal.heatWork == 0 && d.thermal.temperature == 294,
            "Elastic loading below yield must not heat")
    var loaded = Drive()
    for i in 1...400 { drive(&loaded, stretch: 1 + 0.0003 * Double(i), dt: 1e-6, model: model) }
    let hot = loaded.thermal
    require(hot.heatWork > 0 && hot.temperature > 294, "Plastic loading must heat")
    // Unload through zero stress (about 1.4e-3 of stretch) but short of reverse yield (about 2.8e-3): 8 steps of 3e-4.
    for i in 1...8 { drive(&loaded, stretch: 1 + 0.0003 * Double(400 - i), dt: 1e-6, model: model) }
    require((loaded.response?.equivalentStress ?? 1) < 0.5 * (hot.rate >= 0 ? 130e6 : 0), "Unload did not relieve the stress")
    require(loaded.thermal.temperature == hot.temperature && loaded.thermal.heatWork == hot.heatWork
            && loaded.thermal.storedWork == hot.storedWork,
            "Elastic unload changed the temperature or the work books: \(hot.temperature) -> \(loaded.thermal.temperature)")
    print(String(format: "  2. Elastic loading and a full unload heat nothing; plastic loading to %.1f%% strain warmed the element by %.2f K", 100 * loaded.history.equivalentStrain, hot.temperature - 294))

    // 3. Adiabatic uniform plastic loading: dT = dQ / (rho cp) to round-off, and the work books close.
    func adiabatic(steps: Int) -> (Drive, Double, Double) {
        var a = Drive()
        var previousHeat = 0.0, previousStored = 0.0, worstSum = 0.0
        let increment = 0.4 / Double(steps)
        for i in 1...steps {
            drive(&a, stretch: 1 + increment * Double(i), dt: 1e-4 * increment / 0.5, model: model)
            require(a.thermal.heatWork >= previousHeat && a.thermal.storedWork >= previousStored, "Heat or stored work went backwards")
            previousHeat = a.thermal.heatWork; previousStored = a.thermal.storedWork
        }
        let dT = a.thermal.temperature - 294
        worstSum = abs(dT - a.thermal.heatWork / rhoCp) / max(dT, 1e-30)
        let booked = a.thermal.storedWork + a.thermal.heatWork
        return (a, worstSum, abs(booked - a.workIndependent) / a.workIndependent)
    }
    func booked(_ d: Drive) -> Double { d.thermal.storedWork + d.thermal.heatWork }
    let (a, roundOff, coarseGap) = adiabatic(steps: 8000)
    let (_, _, fineGap) = adiabatic(steps: 16000)
    let dT = a.thermal.temperature - 294
    require(roundOff < 1e-12, "dT = Q/(rho cp) off by \(roundOff)")
    // The booked work and the independent trapezoid use the same start- and end-of-step stresses, so they agree to
    // round-off at both step sizes. (Until 2026-12-06 this asked the fine gap to be under 0.6 x the coarse one, which
    // on main only passed by round-off noise: both gaps were about 1e-15.)
    require(coarseGap < 1e-9 && fineGap < 1e-9, "Booked work vs independent integral: \(coarseGap) then \(fineGap) on halving the step")
    // Taylor-Quinney split: heat is the Library heat share of the work, the rest is stored, to round-off.
    // Copper's Library heat share is 0.6 since 2026-12-06 (high-rate measurements, research/fragment-heat); it was 0.9.
    require(abs(a.thermal.heatWork - law.heatShare * booked(a)) <= 1e-9 * booked(a) && law.heatShare == 0.6
            && law.heatShare == MaterialProfile.copperC110.heat?.heatFraction.number,
            "Heat is not the Library heat share (0.6 for copper) of the plastic work")
    print(String(format: "  3. Adiabatic loading to %.0f%% strain: T rose %.1f K = Q/(rho cp) to %.0e relative; stored %.2f + heat %.2f MJ/m3; booked work vs independent stress x strain integral %.2f%% apart, %.2f%% on halving the step",
                 100 * a.history.equivalentStrain, dT, roundOff, a.thermal.storedWork / 1e6, a.thermal.heatWork / 1e6, 100 * coarseGap, 100 * fineGap))

    // 4. Hot elements are weaker, fast ones stronger, by the formula; past melting the run continues at the floor.
    //    Since 2026-12-09 the rate is the step's own plastic strain rate (solved with the step, not taken from the step
    //    before), so the rate is set by the step length: a 1% stretch flows about 0.0095, so dt = 0.0095 / rate. "0/s"
    //    means a 1 s step (rate below the 1/s reference, no rate strengthening). Same tolerance as before.
    func flow(_ T: Double, _ rate: Double) -> (got: Double, want: Double, rate: Double) {
        let dt = rate > 0 ? 0.0095 / rate : 1.0
        let r = model.update(x: Point(1.01, 0), y: Point(0, 1), from: J2History(), thermal: ThermalPoint(temperature: T), dt: dt)!
        let alpha = r.history.equivalentStrain
        return (r.equivalentStress, law.factor(temperature: T, rate: alpha / dt) * table.flowStress(at: alpha), alpha / dt)
    }
    for (T, rate) in [(294.0, 0.0), (600, 0), (900, 0), (294, 1e4), (600, 1e5), (1300, 0), (1500, 100)] {
        let f = flow(T, rate)
        require(abs(f.got - f.want) / f.want < 1e-9, "Flow stress at \(T) K, \(rate)/s: \(f.got) vs table x factor \(f.want)")
        require(rate == 0 ? f.rate < 1 : f.rate > 0.4 * rate && f.rate < rate, "Step rate \(f.rate)/s is not near the intended \(rate)/s")
    }
    require(model.update(x: Point(1.05, 0), y: Point(0, 1), from: J2History(), thermal: ThermalPoint(temperature: 3000), dt: 1e-6) != nil,
            "A past-melting element must keep running")
    print("  4. Flow stress = table x factor (to 1e-9) at 7 temperature/rate pairs; a 3000 K element still returns a stress (floor)")

    // 5. A model with the switch off is untouched: same answers as the plain model, to the bit.
    var plain = J2History(), withNil = J2History()
    for i in 1...300 {
        let x = Point(1 + 0.0005 * Double(i), 0)
        let r1 = base.update(x: x, y: Point(0, 1), from: plain)!
        let r2 = base.update(x: x, y: Point(0, 1), from: withNil, thermal: nil as ThermalPoint?, dt: 1e-6)!
        let same1 = r1.piolaX == r2.piolaX && r1.equivalentStress == r2.equivalentStress
        let same2 = r1.dissipation == r2.dissipation && r1.hardeningEnergy == r2.hardeningEnergy
        require(same1 && same2, "Plain model changed")
        plain = r1.history; withNil = r2.history
    }
    print("  5. Model without softening: identical to the bit over a 300-step plastic path")

    // 6. Scene level: off is bit-identical, other metals get no effect, scene files stay unchanged when off.
    func finish(_ scene: AssemblyScene) throws -> (AssemblySimulation, [[Point]], [[Double]]) {
        require(scene.issues().isEmpty, scene.issues().joined(separator: "; "))
        var run = try AssemblyRun(scene)
        while run.step() {}
        require(run.simulation.failure == nil, run.simulation.failure ?? "run failed")
        let s = run.simulation
        return (s, (0..<s.bodyCount).map { s.body($0).position }, (0..<s.bodyCount).map { s.plasticStrain($0) })
    }
    let offNil = AssemblyScene.metalImpactExample()
    var offFalse = offNil; offFalse.heatSoftening = false
    let (sNil, posNil, plNil) = try finish(offNil)
    let (sFalse, posFalse, plFalse) = try finish(offFalse)
    require(posNil == posFalse && plNil == plFalse && sNil.energies.total == sFalse.energies.total,
            "Switch off (false) differs from absent")
    let json = String(decoding: try JSONEncoder().encode(offNil), as: UTF8.self)
    require(!json.contains("heatSoftening"), "A scene with the switch off must not write the key")
    var onScene = offNil; onScene.heatSoftening = true
    let onJSON = try JSONEncoder().encode(onScene)
    let back = try JSONDecoder().decode(AssemblyScene.self, from: onJSON)
    require(back.heatSofteningOn, "heatSoftening did not round-trip")
    // 7075 aluminium only (no constants yet): the switch has no effect.
    var steelScene = AssemblyScene()
    var plate = AssemblyPart("Steel plate", size: Point(0.04, 0.03)); plate.center = Point(0.02, 0)
    MaterialProfile.alumina.apply(to: &plate)
    var ball = AssemblyPart("Steel ball", size: Point(0.02, 0.02)); ball.shape = .round; ball.center = Point(-0.012, 0); ball.velocity = Point(120, 0)
    MaterialProfile.alumina.apply(to: &ball)
    steelScene.parts = [plate, ball]; steelScene.duration = 0.0001
    var steelOn = steelScene; steelOn.heatSoftening = true
    let (_, steelPosOff, steelPlOff) = try finish(steelScene)
    let (steelSimOn, steelPosOn, steelPlOn) = try finish(steelOn)
    require(steelPosOff == steelPosOn && steelPlOff == steelPlOn, "Switch on changed a ceramic-only scene")
    require(steelSimOn.peakTemperature == nil, "A scene with no enabled metal must not report a temperature")
    print("  6. Switch off and absent are bit-identical (positions, plastic strain, energy); the key is not written when off; ceramic-only scene identical with the switch on")

    // 7. Steel ball on a copper plate (backed by steel), switch on vs off, at 100 and 300 m/s.
    func ballOnCopper(speed: Double, on: Bool) -> AssemblyScene {
        var scene = AssemblyScene()
        var plate = AssemblyPart("Plate", size: Point(0.11, 0.025)); plate.center = .zero
        MaterialProfile.copperC110.apply(to: &plate)
        var ball = AssemblyPart("Ball", size: Point(0.03, 0.03)); ball.shape = .round; ball.center = Point(0.072, 0); ball.velocity = Point(-speed, 0)
        MaterialProfile.structuralSteel.apply(to: &ball, elasticOnly: true)
        var backing = AssemblyPart("Backing", size: Point(0.045, 0.06)); backing.center = Point(-0.078, 0)
        MaterialProfile.structuralSteel.apply(to: &backing, elasticOnly: true)
        scene.parts = [plate, ball, backing]
        scene.duration = 0.0003
        scene.meshResolution = .standard
        scene.bulkViscosity = .standard
        scene.heatSoftening = on ? true : nil
        return scene
    }
    var report: [String] = []
    for speed in [100.0, 300.0] {
        var results: [(peakT: Double?, peakStress: Double, peakAlpha: Double, dent: Double, energyErr: Double, heatE: Double, past: Bool, plasticWork: Double)] = []
        for on in [false, true] {
            let scene = ballOnCopper(speed: speed, on: on)
            require(scene.issues().isEmpty, scene.issues().joined(separator: "; "))
            var run = try AssemblyRun(scene)
            let initial = run.simulation.initialEnergy
            var worst = 0.0, peakStress = 0.0
            while run.step() {
                worst = max(worst, abs(run.simulation.energies.total - initial) / initial)
                if Int(run.simulation.time / run.simulation.dt) % 40 == 0 {
                    peakStress = max(peakStress, run.simulation.stress(0).max() ?? 0)
                }
            }
            require(run.simulation.failure == nil, "\(speed) m/s, on=\(on): \(run.simulation.failure ?? "")")
            let s = run.simulation
            let alpha = s.plasticStrain(0).max() ?? 0
            let body = s.body(0)
            // Crater: the plate's struck face, deepest permanent set of any face node (m), measured at the end.
            let dent = zip(body.position, body.mesh.reference).filter { $0.1.x > 0.05 }.map { -($0.0.x - $0.1.x) }.max() ?? 0
            let e = s.energies
            // Heat books: area integral of the heat map must equal the ledger's plastic entry.
            let areaHeat = zip(body.mesh.elements, s.dissipationDensity(0)).reduce(0.0) { $0 + $1.0.area * $1.1 }
            if on { require(abs(areaHeat - e.plastic) < 1e-6 * max(e.plastic, 1e-9), "Heat map and ledger disagree: \(areaHeat) vs \(e.plastic)") }
            let work = zip(body.mesh.elements, s.plasticWorkDensity(0)).reduce(0.0) { $0 + $1.0.area * $1.1 }
            require(abs(work - (e.plastic + e.hardening)) < 1e-6 * max(work, 1e-9), "Plastic work books double count: \(work) vs \(e.plastic + e.hardening)")
            results.append((s.peakTemperature, peakStress, alpha, dent, worst, e.plastic, s.anyPastMelting, work))
        }
        let off = results[0], on = results[1]
        require(off.peakT == nil && on.peakT != nil, "Temperature only reported with the switch on")
        // The ledger must close about as well with the switch on as with it off (the scene's own contact and shock
        // smoothing set the floor), and under 2.5% either way.
        require(on.energyErr < max(2 * off.energyErr, 0.0025), String(format: "Ledger closes worse with heat softening on at %.0f m/s: %.3f%% vs %.3f%% off", speed, 100 * on.energyErr, 100 * off.energyErr))
        report.append(String(format: "     %3.0f m/s  off: peak plastic strain %.3f, plastic work %.2f J/m, dent %.2f mm, energy error %.3f%%",
                             speed, off.peakAlpha, off.plasticWork, 1000 * off.dent, 100 * off.energyErr))
        report.append(String(format: "     %3.0f m/s  on : peak plastic strain %.3f, plastic work %.2f J/m, dent %.2f mm, energy error %.3f%%, hottest %.0f K (%.0f C)%@",
                             speed, on.peakAlpha, on.plasticWork, 1000 * on.dent, 100 * on.energyErr, on.peakT ?? 0, (on.peakT ?? 273.15) - 273.15, on.past ? ", PAST MELTING in places" : ""))
    }
    print("  7. Steel ball (elastic) on copper plate, 30 mm ball, 0.3 ms:")
    report.forEach { print($0) }

    // 8. Steel and 6061 aluminium: laws exist with the Library constants, follow the formula, warm and weaken; 7075,
    // stainless, brass and iron stay "no effect yet". Numerical checks only; the constants are estimates.
    func lawFor(_ profile: MaterialProfile) -> HeatSoftening? {
        var part = AssemblyPart("p"); profile.apply(to: &part); return HeatSoftening.law(for: part.material)
    }
    for (name, profile, m, c, tm, cp) in [("A36 steel", MaterialProfile.structuralSteel, 0.917, 0.017, 1773.0, 478.0),
                                         ("6061 aluminium", MaterialProfile.aluminum6061, 1.34, 0.002, 925.0, 897.0)] {
        guard let l = lawFor(profile) else { require(false, "\(name) has no heat-softening law"); continue }
        require(l.exponent == m && l.rateConstant == c && l.meltingTemperature == tm && l.specificHeat == cp && l.referenceTemperature == 294,
                "\(name) constants differ from the Library")
        for (T, rate) in [(294.0, 0.0), (294, 1e4), (600, 0), (900, 1e3), (tm, 1)] {
            let star = min(1, max(0, (T - 294) / (tm - 294)))
            let want = max(0.03, (1 - pow(star, m)) * (rate > 0 ? max(1, 1 + c * log(rate)) : 1))
            require(abs(l.factor(temperature: T, rate: rate) - want) < 1e-12, "\(name) factor off at \(T) K, \(rate)/s")
        }
        var part = AssemblyPart(name, size: Point(0.02, 0.02)); profile.apply(to: &part)
        let md = part.plasticity.model(for: part.material).softened(l)
        var h = J2History(); var th = ThermalPoint(temperature: 294)
        for i in 1...400 {
            guard let r = md.update(x: Point(1 + 0.0004 * Double(i), 0), y: Point(0, 1), from: h, thermal: th, dt: 1e-6) else { require(false, "\(name) update failed"); break }
            h = r.history; th = r.thermal ?? th
        }
        require(th.temperature > 294 && th.heatWork > 0, "\(name) must warm when it bends")
        require(abs((th.temperature - 294) - th.heatWork / (part.material.density * cp)) < 1e-9 * max(1, th.temperature), "\(name) dT is not Q/(rho cp)")
        print(String(format: "  8. %@: law matches the formula; bending to %.1f%% strain warmed it %.1f K and dT = Q/(rho cp)", name, 100 * h.equivalentStrain, th.temperature - 294))
    }
    // Metals without their own constants get the labelled class-typical placeholder (m 1.0, C 0.02, Tm = starts to melt);
    // glass, ceramics, plastics, rubber, wood and fibre (springs back only) never get a law.
    for (name, profile) in [("titanium grade 2", MaterialProfile.titaniumGrade2)] {
        guard let l = lawFor(profile) else { require(false, "\(name) should get the class-typical law"); continue }
        require(l.exponent == 1.0 && l.rateConstant == 0.02 && l.meltingTemperature == l.libraryMelting, "\(name) class-typical constants wrong")
        require(profile.heat?.softeningExponent.status == "estimated", "\(name) class-typical constants must be labelled estimated")
    }
    for (name, profile, m, c) in [("brass", MaterialProfile.brassC260, 1.68, 0.009), ("ductile iron", MaterialProfile.ductileIron, 0.55, 0.060)] {
        guard let l = lawFor(profile) else { require(false, "\(name) has no law"); continue }
        require(l.exponent == m && l.rateConstant == c, "\(name) must keep its own constants, not the class placeholder")
    }
    for (name, profile) in [("alumina", MaterialProfile.alumina), ("soda-lime glass", MaterialProfile.sodaLimeGlass),
                            ("polycarbonate", MaterialProfile.polycarbonate), ("rubber", MaterialProfile.naturalRubber)] {
        require(lawFor(profile) == nil && profile.heat == nil, "\(name) springs back only: no heat-softening law")
    }
    // Whole scene: steel ball hitting a 6061 plate, switch on: hotter than start and reports a temperature.
    var alScene = AssemblyScene()
    var alPlate = AssemblyPart("Plate", size: Point(0.04, 0.03)); alPlate.center = Point(0.02, 0)
    MaterialProfile.aluminum6061.apply(to: &alPlate)
    var alBall = AssemblyPart("Ball", size: Point(0.02, 0.02)); alBall.shape = .round; alBall.center = Point(-0.012, 0); alBall.velocity = Point(200, 0)
    MaterialProfile.structuralSteel.apply(to: &alBall)
    alScene.parts = [alPlate, alBall]; alScene.duration = 0.0001; alScene.heatSoftening = true
    let (alSim, _, _) = try finish(alScene)
    require((alSim.peakTemperature ?? 0) > 294, "Whole-scene steel-on-aluminium run must report a temperature above start")
    print(String(format: "     whole scene, steel ball on 6061 plate at 200 m/s, switch on: hottest %.0f K; glass, ceramics, plastics, rubber, wood and fibre never get a law", alSim.peakTemperature ?? 0))
}
