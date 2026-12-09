import Foundation
import ImpactPhysics
import simd

/// Heat audit (2026-12-09, from an outside review of how metals heat). Numerical checks of the plastic-heat update and
/// of where the reported temperatures come from. Nothing here says the temperatures match real metal.
///
///     ImpactCheck --heat-audit                 1 one-element tests, 2 lead pad work-backward + friction, 3 melt cap
///     ImpactCheck --heat-audit copper          also the copper tear example (x7) work-backward + friction (~1-2 min)
///     ImpactCheck --heat-audit trend [levels=3,6,12] [disk=3,1.5]
///                                              hotspot mesh trend on the copper tear (report only, not asserted; slow)
func heatAudit(arguments: [String]) throws {
    let lagged = arguments.contains("lagged")
    if lagged { print("A/B: rate hardening from the previous step (the rule before 2026-12-09)") }
    if arguments.contains("trend") { HeatSoftening.laggedRate = lagged; try heatTrend(arguments: arguments); return }
    if lagged {
        HeatSoftening.laggedRate = true
        try heatSceneAudit(try JobExample.leadPad.scene(), label: "Lead pad (app example)", strict: false)
        if arguments.contains("copper") { try heatSceneAudit(AssemblyScene.copperTearExample(), label: "Copper tear (app example, x7)", strict: false) }
        return
    }
    try heatElementTests()
    try heatSceneAudit(try JobExample.leadPad.scene(), label: "Lead pad (app example)", strict: true)
    meltCapCheck()
    if arguments.contains("copper") {
        try heatSceneAudit(AssemblyScene.copperTearExample(), label: "Copper tear (app example, x7)", strict: false)
    }
}

// MARK: 1. One element

private struct ElementDrive {
    let model: J2Model
    var history = J2History()
    var thermal = ThermalPoint(temperature: MaterialHeat.referenceTemperature)
    var x = Point(1, 0), y = Point(0, 1)
    var piolaX = Point.zero, piolaY = Point.zero
    var external = 0.0      // ∫ P : dF per reference volume (J/m³), trapezoid; Fzz = 1 does no work
    var elastic = 0.0
    var response: J2Response?
    init(_ model: J2Model) { self.model = model }

    mutating func go(x newX: Point, y newY: Point, dt: Double) {
        guard let r = model.update(x: newX, y: newY, from: history, thermal: thermal, dt: dt) else {
            require(false, "One-element update failed"); return
        }
        let dx = newX - x, dy = newY - y
        external += 0.5 * (simd_dot(piolaX + r.piolaX, dx) + simd_dot(piolaY + r.piolaY, dy))
        piolaX = r.piolaX; piolaY = r.piolaY; x = newX; y = newY
        history = r.history; thermal = r.thermal ?? thermal; elastic = r.elasticEnergy; response = r
    }
    /// Plastic work from the outside: work done on the element less the elastic energy it holds now (J/m³).
    var dissipatedFromOutside: Double { external - elastic }
    /// Kirchhoff shear stress tau_xy = (P Fᵀ)_xy (Pa).
    var shearStress: Double { piolaX.x * x.y + piolaY.x * y.y }
}

private func heatElementTests() throws {
    print("1. One element, adiabatic (no heat leaves it)")
    let T0 = MaterialHeat.referenceTemperature
    // Copper-like elastic constants, perfectly plastic at 200 MPa, softening switched off in effect (fit melting point
    // 1e12 K, no rate term), heat share 0.9.
    let material = Material(young: 120e9, density: 8960, poisson: 0.34)
    let yield = 200e6, rho = 8960.0, cp = 385.0, beta = 0.9
    let flat = HardeningTable(points: [HardeningPoint(strain: 0, stress: yield), HardeningPoint(strain: 1, stress: yield)])
    let law = HeatSoftening.check(referenceTemperature: T0, meltingTemperature: 1e12, exponent: 1, rateConstant: 0, referenceRate: 1,
                                  libraryMelting: 1e12, density: rho, specificHeat: cp, strengthFloor: 0.03, heatShare: beta)
    let model = J2Model(material: material, table: flat).softened(law)
    require(model.softening != nil, "The flat-table model did not take the heat law")

    // 1a. Simple shear to gamma = 0.3 in 3000 steps. Heat books vs the work done from outside, and vs tau dgamma by hand.
    struct Sample { let gamma, tau, T: Double }
    func shear(_ steps: Int, to gamma: Double, totalTime: Double, model m: J2Model) -> (ElementDrive, [Sample]) {
        var d = ElementDrive(m)
        var trace: [Sample] = []
        for i in 1...steps {
            let g = gamma * Double(i) / Double(steps)
            d.go(x: Point(1, 0), y: Point(g, 1), dt: totalTime / Double(steps))
            trace.append(Sample(gamma: g, tau: d.shearStress, T: d.thermal.temperature))
        }
        return (d, trace)
    }
    let (s, trace) = shear(3000, to: 0.3, totalTime: 3e-5, model: model)
    let rise = s.thermal.temperature - T0
    let fromOutside = s.dissipatedFromOutside
    let ledgerError = abs(rho * cp * rise - beta * fromOutside) / (beta * fromOutside)
    let heatDensity: Double = rho * cp * rise
    let expectedHeat: Double = beta * fromOutside
    require(ledgerError < 2e-3, String(format: "Simple shear: rho cp dT = %.4g J/m³ but 0.9 × (work in − elastic energy) = %.4g (%.2f%% off)",
                                       heatDensity, expectedHeat, 100 * ledgerError))
    require(abs(s.thermal.heatWork + s.thermal.storedWork - fromOutside) / fromOutside < 2e-3, "Heat + stored work does not match the work from outside")
    // Hand check over gamma 0.1 to 0.3 (fully plastic, elastic strain no longer changing): rho cp dT = beta tau dgamma_p.
    let window = trace.filter { $0.gamma >= 0.1 }
    let a = window.first!, b = window.last!
    let meanTau = window.reduce(0.0) { $0 + $1.tau } / Double(window.count)
    let span = b.gamma - a.gamma
    let handRise = beta * meanTau * span / (rho * cp)
    let gotRise = b.T - a.T
    let handError = abs(gotRise - handRise) / handRise
    require(handError < 0.01, String(format: "tau dgamma hand check: %.3f K vs %.3f K", gotRise, handRise))
    // Units: von Mises shear yield is 200/√3 = 115.5 MPa; 0.9 × 115.5e6 / (8960 × 385) = 30.1 K per unit of shear.
    let perUnit: Double = gotRise / span
    let handPerUnit: Double = beta * yield / 3.0.squareRoot() / (rho * cp)
    require(abs(perUnit / handPerUnit - 1) < 0.03, String(format: "%.2f K per unit shear vs %.2f by hand (a unit mix-up would be 10⁶ off)", perUnit, handPerUnit))
    print(String(format: "  1a. Simple shear to 0.3, perfectly plastic 200 MPa: rise %.3f K; rho cp dT agrees with 0.9 × (work in from outside − elastic energy) to %.3f%%; over shear 0.1→0.3, %.3f K vs 0.9 τ Δγ/(ρ cp) = %.3f K by hand (mean τ %.1f MPa, %.2f%%); %.2f K per unit shear vs 30.1 by hand",
                 rise, 100 * ledgerError, gotRise, handRise, meanTau / 1e6, 100 * handError, perUnit))

    // 1b. Elastic shear to about 40% of yield and back: no heat, temperature unchanged to the bit.
    var e = ElementDrive(model)
    for i in 1...50 { e.go(x: Point(1, 0), y: Point(0.001 * Double(i) / 50, 1), dt: 1e-7) }
    for i in stride(from: 49, through: 0, by: -1) { e.go(x: Point(1, 0), y: Point(0.001 * Double(i) / 50, 1), dt: 1e-7) }
    require(e.history.equivalentStrain == 0 && e.thermal.heatWork == 0 && e.thermal.temperature == T0,
            "Elastic loading and unloading heated the element")
    require(abs(e.external) < 1e-6 * 0.5 * (120e9 / 2.68) * 0.001 * 0.001, String(format: "Elastic cycle left %.3g J/m³ of work", e.external))
    print("  1b. Elastic shear to 40% of yield and back: no plastic strain, no heat, temperature unchanged to the bit, net work zero")

    // 1c. Plane strain stretch (x pulled, y and z held): the out-of-plane stress and plastic strain are real; the books
    //     still close against the work done from outside (which has no z term, because z never moves). Volume kept
    //     (y shrinks as x grows), as in plastic flow.
    var p = ElementDrive(model)
    for i in 1...3000 { let l = 1 + 0.2 * Double(i) / 3000; p.go(x: Point(l, 0), y: Point(0, 1 / l), dt: 1e-8) }
    let zz = p.response?.cauchyZZ ?? 0
    let planeError = abs(rho * cp * (p.thermal.temperature - T0) - beta * p.dissipatedFromOutside) / (beta * p.dissipatedFromOutside)
    require(planeError < 2e-3, String(format: "Plane strain stretch: heat vs work from outside off by %.2f%%", 100 * planeError))
    // Plane strain flow: x and y principal stresses differ by 2/√3 × yield and z sits halfway between them; the
    // equivalent plastic strain is 2/√3 × ln 1.2, so the heat is beta × yield × 2/√3 × ln 1.2 / (rho cp) less the
    // elastic part at the start.
    let tauXX = p.piolaX.x * p.x.x, tauYY = p.piolaY.y * p.y.y, tauZZ = zz * p.x.x * p.y.y
    require(abs(tauZZ - 0.5 * (tauXX + tauYY)) < 0.02 * yield, String(format: "Plane strain: z stress %.1f MPa is not halfway between x %.1f and y %.1f",
                                                                    tauZZ / 1e6, tauXX / 1e6, tauYY / 1e6))
    let planeHand = beta * 2 / 3.0.squareRoot() * yield * log(1.2) / (rho * cp)
    require(abs((p.thermal.temperature - T0) / planeHand - 1) < 0.03, "Plane strain rise is not the hand value")
    print(String(format: "  1c. Plane strain stretch to 1.2 (volume kept): out-of-plane stress %.1f MPa, halfway between the in-plane %.1f and %.1f MPa as plane-strain flow requires; rise %.3f K vs hand value 0.9 × (2/√3) × 200 MPa × ln 1.2 / (ρ c_p) = %.3f K; heat matches 0.9 × work from outside to %.3f%%",
                 tauZZ / 1e6, tauXX / 1e6, tauYY / 1e6, p.thermal.temperature - T0, planeHand, 100 * planeError))

    // 1d. Step size: the same shear in 1500, 3000 and 6000 steps over the same time gives the same rise.
    let half = shear(1500, to: 0.3, totalTime: 3e-5, model: model).0.thermal.temperature - T0
    let double = shear(6000, to: 0.3, totalTime: 3e-5, model: model).0.thermal.temperature - T0
    require(abs(half / rise - 1) < 1e-3 && abs(double / rise - 1) < 1e-3,
            String(format: "Step size changed the rise: %.5f / %.5f / %.5f K", half, rise, double))

    // 1e. The real copper law (hardening table, Johnson-Cook softening and rate hardening, copper's heat share) through
    //     shear 0.5 at 10⁴/s: books close against the work from outside, and the rise does not depend on the step size.
    var copperPart = AssemblyPart("Copper")
    MaterialProfile.copperC110.apply(to: &copperPart)
    guard let copperLaw = HeatSoftening.law(for: copperPart.material) else { require(false, "Copper has no heat law"); return }
    let copper = copperPart.plasticity.model(for: copperPart.material).softened(copperLaw)
    var rises: [Double] = []
    var copperError = 0.0
    for n in [1000, 2000, 4000] {
        let d = shear(n, to: 0.5, totalTime: 5e-5, model: copper).0
        rises.append(d.thermal.temperature - T0)
        let heat = copperLaw.density * copperLaw.specificHeat * (d.thermal.temperature - T0)
        copperError = max(copperError, abs(heat - copperLaw.heatShare * d.dissipatedFromOutside) / (copperLaw.heatShare * d.dissipatedFromOutside))
    }
    require(copperError < 5e-3, String(format: "Copper: heat vs heat share × work from outside off by %.2f%%", 100 * copperError))
    require(abs(rises[0] / rises[2] - 1) < 5e-3 && abs(rises[1] / rises[2] - 1) < 5e-3,
            String(format: "Copper rise changed with step size: %.3f / %.3f / %.3f K", rises[0], rises[1], rises[2]))
    // 1f. A/B, the rule before 2026-12-09 (rate from the previous step): the same copper shear at small steps alternates
    //     plastic and elastic steps and loses about half its rate strengthening. Reported, not asserted.
    HeatSoftening.laggedRate = true
    let laggedRises = [1000, 4000, 16000].map { shear($0, to: 0.5, totalTime: 5e-5, model: copper).0.thermal.temperature - T0 }
    HeatSoftening.laggedRate = false
    print(String(format: "  1d. Same shear in 1500 / 3000 / 6000 steps: %.4f / %.4f / %.4f K (step size does not change the rise)", half, rise, double))
    print(String(format: "  1e. Real copper law (heat share %.1f, softening and rate on), shear 0.5 at 10⁴/s in 1000 / 2000 / 4000 steps: %.2f / %.2f / %.2f K; heat = share × work from outside to %.2f%%",
                 copperLaw.heatShare, rises[0], rises[1], rises[2], 100 * copperError))
    print(String(format: "  1f. Same copper shear with the old rule (rate taken from the previous step): %.2f / %.2f / %.2f K in 1000 / 4000 / 16000 steps. Once a step's strain is small the element alternates plastic and elastic steps and keeps only about half its rate strengthening, so the answer depended on the time step (quietly wrong, not a crash). Fixed 2026-12-09.",
                 laggedRises[0], laggedRises[1], laggedRises[2]))
}

// MARK: 2. Work backward from a scene's hottest element

private func heatSceneAudit(_ scene: AssemblyScene, label: String, strict: Bool) throws {
    print("2. \(label): where the hottest element's heat came from")
    let clock = Date()
    var s = try AssemblySimulation(scene, refinement: scene.resolution.rawValue, stepLimit: .infinity)
    let bodies = (0..<s.bodyCount).filter { !s.thermalPoints($0).isEmpty }
    require(!bodies.isEmpty, "\(label): no body tracks temperature")
    let initialKinetic = (0..<s.bodyCount).reduce(0) { $0 + s.kineticEnergy($1) }
    // Independent plastic work per element: trapezoid of the equivalent (Cauchy) stress read from the stress field the
    // app draws, times the plastic strain increment read from the plastic-strain field. Not the solver's own books.
    var work = bodies.map { [Double](repeating: 0, count: s.body($0).mesh.elements.count) }
    var lastStress = bodies.map { s.stress($0) }
    var lastStrain = bodies.map { s.plasticStrain($0) }
    var tracked = bodies.map { _ in true }
    var peak = (T: 0.0, time: 0.0)
    while s.step() {
        for (k, b) in bodies.enumerated() where tracked[k] {
            let stress = s.stress(b), strain = s.plasticStrain(b)
            guard stress.count == work[k].count, strain.count == work[k].count else { tracked[k] = false; continue }
            for i in strain.indices where strain[i] > lastStrain[k][i] {
                work[k][i] += 0.5 * (stress[i] + lastStress[k][i]) * (strain[i] - lastStrain[k][i])
            }
            lastStress[k] = stress; lastStrain[k] = strain
        }
        if let t = s.peakTemperature, t > peak.T { peak = (t, s.time) }
    }
    if let failure = s.failure { require(false, "\(label) stopped (a crash, not a quiet error): \(failure)") }
    // Hottest element over the heat-tracking bodies.
    var best: (body: Int, k: Int, element: Int, T: Double)?
    for (k, b) in bodies.enumerated() {
        for (i, point) in s.thermalPoints(b).enumerated() where point.temperature > (best?.T ?? -1) { best = (b, k, i, point.temperature) }
    }
    guard let hot = best, let law = s.heatLaw(hot.body, element: hot.element) else { require(false, "\(label): no hottest element"); return }
    let point = s.thermalPoints(hot.body)[hot.element]
    let T0 = MaterialHeat.referenceTemperature
    let rhoCp = law.density * law.specificHeat
    let rise = point.temperature - T0
    let plasticRise = point.heatWork / rhoCp
    let contactRise = rise - plasticRise
    let solverWork = point.heatWork + point.storedWork
    let independent = tracked[hot.k] ? work[hot.k][hot.element] : .nan
    // Advisor's work-backward number: plastic work the plastic part of the rise needs, rho cp dT / beta.
    let needed = rhoCp * plasticRise / law.heatShare
    let strain = s.plasticStrain(hot.body)[hot.element]
    let meanFlow = strain > 0 ? independent / strain : 0
    let e = s.energies
    let plastic = e.plastic + e.hardening
    let mass = s.body(hot.body).mesh.elements.reduce(0) { $0 + $1.area } * law.density
    let averageRise = e.plastic / mass / law.specificHeat
    print(String(format: "  hottest element: +%.2f °C at the end (peak over the run +%.2f °C at %.0f µs), of which plastic heat +%.2f °C and contact (friction) heat +%.2f °C",
                 rise, peak.T - T0, 1e6 * peak.time, plasticRise, contactRise))
    print(String(format: "  work backward: plastic part needs ρ c_p ΔT / β = %.3f MJ/m³ (β %.1f, c_p %.0f J/kg·K, ρ %.0f kg/m³); solver books %.3f MJ/m³; independent sum of σ dε_p from the drawn fields %.3f MJ/m³ (plastic strain %.3f, mean flow stress %.1f MPa)",
                 needed / 1e6, law.heatShare, law.specificHeat, law.density, solverWork / 1e6, independent / 1e6, strain, meanFlow / 1e6))
    print(String(format: "  whole body: plastic work %.1f J/m (heat %.1f, stored %.1f), friction work %.2f J/m (%.1f%% of plastic), moving energy at start %.1f J/m; average rise of the heated body from plastic heat %.3f °C; %.0f s",
                 plastic, e.plastic, e.hardening, e.contactLoss, 100 * e.contactLoss / max(plastic, 1e-30), initialKinetic, averageRise, Date().timeIntervalSince(clock)))
    // The books agree when the independent sum matches what the heat needs. Damage softening's released elastic energy
    // (copper tear) also heats, so there the solver's heat can exceed the share of plastic work; reported, not asserted.
    let mismatch = abs(independent - solverWork) / max(solverWork, 1e-30)
    print(String(format: "  agreement: independent vs solver plastic work %.2f%%; heat booked vs share × plastic work %.2f%%%@",
                 100 * mismatch, 100 * abs(point.heatWork - law.heatShare * solverWork) / max(point.heatWork, 1e-30),
                 point.tearWork > 0 ? String(format: " (tear work %.3f MJ/m³ includes released elastic energy that also heats)", point.tearWork / 1e6) : ""))
    if strict {
        require(mismatch < 0.05, String(format: "\(label): independent plastic work differs from the solver's by %.1f%% (quietly wrong)", 100 * mismatch))
        require(abs(point.heatWork - law.heatShare * solverWork) <= 1e-9 * max(point.heatWork, 1), "\(label): heat is not the heat share of the plastic work")
        require(contactRise >= -1e-9, "\(label): hottest element is colder than its own plastic heat")
    }
}

// MARK: 3. Past melting

private func meltCapCheck() {
    print("3. Past melting")
    var copperPart = AssemblyPart("Copper")
    MaterialProfile.copperC110.apply(to: &copperPart)
    guard let law = HeatSoftening.law(for: copperPart.material) else { require(false, "Copper has no heat law"); return }
    // The softening factor stays finite and at the floor at and past the fit's melting point, at any rate.
    for T in [law.meltingTemperature, law.meltingTemperature + 1, 2 * law.meltingTemperature, 1e6] {
        for rate in [0.0, 1.0, 1e6] {
            let f = law.factor(temperature: T, rate: rate)
            require(f.isFinite && f >= law.strengthFloor && f <= law.strengthFloor * max(1, 1 + law.rateConstant * log(max(rate, 1))) + 1e-12,
                    "Softening factor \(f) at \(T) K, rate \(rate)")
        }
        require(law.homologous(T) == 1, "Homologous temperature not clamped at \(T) K")
    }
    require(law.homologous(100) == 0 && law.factor(temperature: 100, rate: 0) == 1, "Below room temperature must not strengthen the metal")
    require(law.isPastMelting(law.libraryMelting) && !law.isPastMelting(law.libraryMelting - 1), "Past-melting flag")
    // Drive one copper element hard enough to pass melting: the run keeps going (strength floor), energy is kept as
    // temperature (no cap that throws heat away), and the element is flagged.
    var d = ElementDrive(J2Model(material: copperPart.material, table: copperPart.plasticity.table!).softened(law))
    d.thermal.temperature = law.libraryMelting - 0.5
    for i in 1...400 { d.go(x: Point(1, 0), y: Point(2.0 * Double(i) / 400, 1), dt: 1e-7) }
    require(d.thermal.temperature.isFinite && d.thermal.temperature > law.libraryMelting, "Element did not pass melting")
    require(abs(law.density * law.specificHeat * (d.thermal.temperature - law.libraryMelting + 0.5) - law.heatShare * d.dissipatedFromOutside)
            / (law.heatShare * d.dissipatedFromOutside) < 0.01, "Heat past melting does not match the work done")
    print(String(format: "  softening factor clamps to the %.0f%% floor at and past the fit's melting point (%.0f K) at any rate; temperature is not capped, so no heat is thrown away; an element driven past the Library melting point (%.0f K) keeps going and is flagged \"past melting in places\". No latent heat of melting is modelled (the run reports it, it does not melt).",
                 100 * law.strengthFloor, law.meltingTemperature, law.libraryMelting))
}

// MARK: 4. Hotspot mesh trend (report only)

private func heatTrend(arguments: [String]) throws {
    func list(_ key: String, _ fallback: [Double]) -> [Double] {
        arguments.first { $0.hasPrefix(key + "=") }.map { $0.dropFirst(key.count + 1).split(separator: ",").compactMap { Double($0) } } ?? fallback
    }
    let levels = list("levels", [3, 6, 12]).map { Int($0) }
    let disks = list("disk", [3, 1.5]).map { $0 / 1000 }
    let interval = 0.5e-6
    let T0 = MaterialHeat.referenceTemperature
    print("Hotspot mesh trend, copper tear example (steel ball 500 m/s into 8 mm copper), sampled every \(interval * 1e6) µs")
    print("  level  size     elements  heat J/m  friction J/m  stored J/m  raw peak °C  " + disks.map { String(format: "%.1f mm disk °C", $0 * 1000) }.joined(separator: "  ") + "  time s")
    for level in levels {
        let clock = Date()
        var s = try AssemblySimulation(AssemblyScene.copperTearExample(), refinement: level, stepLimit: .infinity)
        var raw = 0.0, patch = disks.map { _ in 0.0 }, next = 0.0
        func sample() {
            raw = max(raw, s.peakTemperature ?? 0)
            for (k, d) in disks.enumerated() { patch[k] = max(patch[k], s.hottestPatch(diameter: d) ?? 0) }
        }
        while s.step() { if s.time >= next { sample(); next += interval } }
        sample()
        let e = s.energies
        let stopped = s.failure.map { " STOPPED (a crash): \($0)" } ?? ""
        print(String(format: "  x%-4d %.2f mm  %8d  %8.1f  %12.2f  %10.1f  %11.0f  ", level, 9.0 / Double(level), s.body(0).mesh.elements.count,
                     e.plastic, e.contactLoss, e.hardening, raw - T0)
              + patch.map { String(format: "%14.0f", $0 - T0) }.joined(separator: "  ") + String(format: "  %6.0f", Date().timeIntervalSince(clock)) + stopped)
    }
    print("  Raw peak = hottest single element at any sample. Disk = hottest area average over a disk of that diameter in the plate.")
}
