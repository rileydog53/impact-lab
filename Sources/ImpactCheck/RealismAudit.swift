import Foundation
import ImpactPhysics

/// `--realism-audit [only=1,2,4,5,6,7,8,10] [quick]`: realism audit checks 1 to 5 (research/realism-audit/AUDIT_PLAN.md, the
/// ranked table of 2026-12-09). AUDIT-ONLY: a check that misses its tolerance is a RESULT, printed as FAIL with what
/// kind of failure it is, and the command still exits 0. Only a crash of the tool itself exits non-zero. Tolerances
/// are the table's proposed game-quality bands, fixed before the first run; do not loosen them here.
///
/// Every line starting with "AUDIT" has the form
///     AUDIT <id> | <what> | <run> | <measured vs expected> | <error> | tol <tolerance> | PASS / FAIL (quiet) / STOP (run stopped)
/// PASS and FAIL are numerical results on this solver, not proof of real-world behaviour.
/// Check 3 (adiabatic heating) is not repeated here: it is `ImpactCheck --heat-audit`, lines 1a to 1f (heat thread).
func realismAudit(arguments: [String]) throws {
    setvbuf(stdout, nil, _IOLBF, 0)
    let only: Set<String>? = arguments.first { $0.hasPrefix("only=") }
        .map { Set($0.dropFirst(5).split(separator: ",").map(String.init)) }
    let quick = arguments.contains("quick")
    func wanted(_ id: String) -> Bool { only?.contains(id) ?? true }
    var tally = (pass: 0, fail: 0, stop: 0)

    func line(_ id: String, _ what: String, _ run: String, _ values: String, error: Double?, tolerance: String,
              pass: Bool?, kind: String = "quiet") {
        let verdict: String
        switch pass {
        case .some(true): verdict = "PASS"; tally.pass += 1
        case .some(false): verdict = "FAIL (\(kind))"; tally.fail += 1
        case .none: verdict = "STOP (run stopped)"; tally.stop += 1
        }
        let err = error.map { String(format: "%.3f%%", 100 * $0) } ?? "-"
        print("AUDIT \(id) | \(what) | \(run) | \(values) | \(err) | tol \(tolerance) | \(verdict)")
    }
    func pct(_ a: Double, _ b: Double) -> Double { abs(a - b) / abs(b) }

    // MARK: 1. Elastic wave speeds and energy over five traversals (steel-like: E 200 GPa, nu 0.3, 7850 kg/m3).
    if wanted("1") {
        print("Check 1: elastic waves and energy. Undamped strip 1 m long, unit depth, free (reflecting) ends; nodes held to")
        print("  the pulse's direction of motion, standing in for periodic sides. App's element law and time step.")
        let meshes = quick ? [(200, 4, "coarse 200x4 cells of 5 mm")] : [(200, 4, "coarse 200x4 cells of 5 mm"), (400, 8, "fine 400x8 cells of 2.5 mm")]
        for (columns, rows, label) in meshes {
            for kind in [RealismAuditKernels.WaveKind.longitudinal, .transverse] {
                let clock = Date()
                let r = RealismAuditKernels.elasticWave(kind: kind, columns: columns, rows: rows)
                let name = kind == .longitudinal ? "P" : "S"
                let id = "1\(name == "P" ? "a" : "b")"
                let run = "\(label), \(r.steps) steps of \(String(format: "%.3g", r.dt)) s, \(String(format: "%.1f", Date().timeIntervalSince(clock))) s"
                if let failure = r.failure {
                    line(id, "\(name) wave speed", run, failure, error: nil, tolerance: "3%", pass: nil)
                    line(id + "-energy", "\(name) pulse energy", run, failure, error: nil, tolerance: "2%", pass: nil)
                    continue
                }
                let speedError = pct(r.measuredSpeed, r.expectedSpeed)
                line(id, "\(name) wave speed", run,
                     String(format: "measured %.1f m/s vs expected %.1f m/s", r.measuredSpeed, r.expectedSpeed),
                     error: speedError, tolerance: "3%", pass: speedError <= 0.03)
                line(id + "-energy", "\(name) pulse energy, kinetic + elastic", run,
                     String(format: "worst drift over %.2f traversals %.4f%%, end %+.4f%% of %.4g J/m", r.traversals,
                            100 * r.worstEnergyDrift, 100 * r.finalEnergyDrift, r.startEnergy),
                     error: r.worstEnergyDrift, tolerance: "2%", pass: r.worstEnergyDrift <= 0.02,
                     kind: r.finalEnergyDrift > 0 ? "quiet, energy grew" : "quiet, energy lost")
            }
        }
    }

    // MARK: 2. Plastic yield, unloading and rate/temperature flow-stress ratios in simple shear (copper C110).
    if wanted("2") {
        print("Check 2: simple shear of one material point of copper C110 (the Library's table and its Johnson-Cook heat")
        print("  softening and rate hardening); every triangle of a homogeneously sheared patch sees exactly this state.")
        var part = AssemblyPart("Copper")
        MaterialProfile.copperC110.apply(to: &part)
        let copper = part.material
        let base = part.plasticity.model(for: copper)
        if let law = HeatSoftening.law(for: copper) {
            let model = base.softened(law)
            let shear = copper.young / (2 * (1 + copper.poisson))
            let yield = base.flowStress(at: 0)
            let gammaYield = yield / (3.0.squareRoot() * shear)
            struct Curve { var alpha: [Double] = []; var flow: [Double] = []; var onsetTau = 0.0; var unloadSlope = 0.0
                var unloadAlphaChange = 0.0; var failure: String?
                var plasticSteps = 0, loadingSteps = 0, lowFactor = Double.infinity, highFactor = 0.0 }
            func shearRun(rate: Double, hold: Double, unload: Bool) -> Curve {
                var c = Curve()
                var history = J2History()
                var thermal = ThermalPoint(temperature: hold)
                var gamma = 0.0, lastTau = 0.0, lastGamma = 0.0
                var onsetFound = false
                func tau(_ r: J2Response, _ g: Double) -> Double {
                    // Cauchy shear stress, J = 1 in simple shear: tau_xy = P_xY (and P_yX + g P_yY, averaged).
                    0.5 * (r.piolaY.x + r.piolaX.y + g * r.piolaY.y)
                }
                func advance(to g: Double, dt: Double) -> J2Response? {
                    thermal.temperature = hold
                    guard let r = model.update(x: Point(1, 0), y: Point(g, 1), from: history, thermal: thermal, dt: dt) else { return nil }
                    history = r.history
                    thermal = r.thermal ?? thermal
                    thermal.temperature = hold
                    return r
                }
                let fine = gammaYield / 400, coarse = gammaYield / 40
                while gamma < 0.15 {
                    let increment = gamma < 2 * gammaYield ? fine : coarse
                    let next = gamma + increment
                    // Equivalent plastic strain rate in simple shear is the shear rate / sqrt 3.
                    let dt = increment / (3.0.squareRoot() * rate)
                    guard let r = advance(to: next, dt: dt) else { c.failure = "update failed at shear \(next)"; return c }
                    let t = tau(r, next)
                    if onsetFound {
                        // Diagnostics: how often a loading step flowed plastically, and the strength factor the step used.
                        c.loadingSteps += 1
                        if history.equivalentStrain > c.alpha.last ?? 0 { c.plasticSteps += 1 }
                        c.lowFactor = min(c.lowFactor, thermal.factor); c.highFactor = max(c.highFactor, thermal.factor)
                    }
                    if !onsetFound && history.equivalentStrain > 0 {
                        onsetFound = true
                        c.onsetTau = 0.5 * (t + lastTau)
                    }
                    c.alpha.append(history.equivalentStrain)
                    c.flow.append(3.0.squareRoot() * t)
                    lastTau = t; lastGamma = next; gamma = next
                }
                if unload {
                    let alphaBefore = history.equivalentStrain
                    let back = 0.5 * gammaYield
                    var g = lastGamma
                    for _ in 0..<10 {
                        g -= back / 10
                        guard let r = advance(to: g, dt: (back / 10) / (3.0.squareRoot() * rate)) else { c.failure = "unload failed"; return c }
                        c.unloadSlope = (lastTau - tau(r, g)) / (lastGamma - g)
                    }
                    c.unloadAlphaChange = history.equivalentStrain - alphaBefore
                }
                return c
            }
            func flow(_ c: Curve, at a: Double) -> Double? {
                guard c.alpha.count >= 2 else { return nil }
                for i in 1..<c.alpha.count where c.alpha[i] >= a && c.alpha[i - 1] < a {
                    let s = (a - c.alpha[i - 1]) / (c.alpha[i] - c.alpha[i - 1])
                    return c.flow[i - 1] + s * (c.flow[i] - c.flow[i - 1])
                }
                return nil
            }
            let reference = shearRun(rate: law.referenceRate, hold: law.referenceTemperature, unload: true)
            let fastRate = 1e3, hot = 600.0
            let fast = shearRun(rate: fastRate, hold: law.referenceTemperature, unload: false)
            let warm = shearRun(rate: law.referenceRate, hold: hot, unload: false)
            let run = String(format: "Y %.1f MPa, mu %.2f GPa, reference %.3g /s at %.0f K", yield / 1e6, shear / 1e9, law.referenceRate, law.referenceTemperature)
            if let failure = reference.failure ?? fast.failure ?? warm.failure {
                line("2", "simple shear", run, failure, error: nil, tolerance: "5%", pass: nil)
            } else {
                let expectedTau = yield / 3.0.squareRoot()
                let e1 = pct(reference.onsetTau, expectedTau)
                line("2a", "first yield in shear, tau_y = Y / sqrt 3", run,
                     String(format: "measured %.2f MPa vs %.2f MPa", reference.onsetTau / 1e6, expectedTau / 1e6),
                     error: e1, tolerance: "5%", pass: e1 <= 0.05, kind: "quiet, wrong yield in shear")
                let e2 = pct(reference.unloadSlope, shear)
                line("2b", "unloading slope = mu", run,
                     String(format: "measured %.2f GPa vs %.2f GPa; plastic strain change while unloading %.2e", reference.unloadSlope / 1e9, shear / 1e9, reference.unloadAlphaChange),
                     error: e2, tolerance: "5%", pass: e2 <= 0.05 && reference.unloadAlphaChange == 0, kind: "quiet, wrong unloading")
                let matched = 0.05
                if let f0 = flow(reference, at: matched), let f1 = flow(fast, at: matched), let f2 = flow(warm, at: matched) {
                    let tableFlow = base.flowStress(at: matched)
                    let expectRate = max(1, 1 + law.rateConstant * log(fastRate / law.referenceRate))
                    let star = min(1, max(0, (hot - law.referenceTemperature) / (law.meltingTemperature - law.referenceTemperature)))
                    let expectHot = 1 - pow(star, law.exponent)
                    let e3 = pct(f1 / f0, expectRate)
                    line("2c", "rate hardening ratio at plastic strain 0.05, 1e3 /s vs reference", run,
                         String(format: "measured %.4f vs Johnson-Cook %.4f (C %.4g); reference flow %.1f MPa vs table %.1f MPa; fast run: %.0f%% of loading steps flowed, factor used %.4f to %.4f", f1 / f0, expectRate, law.rateConstant, f0 / 1e6, tableFlow / 1e6, 100 * Double(fast.plasticSteps) / Double(max(1, fast.loadingSteps)), fast.lowFactor, fast.highFactor),
                         error: e3, tolerance: "5%", pass: e3 <= 0.05, kind: f1 < f0 ? "quiet, reversed rate effect" : "quiet")
                    let e4 = pct(f2 / f0, expectHot)
                    line("2d", "heat softening ratio at plastic strain 0.05, held \(Int(hot)) K vs \(Int(law.referenceTemperature)) K", run,
                         String(format: "measured %.4f vs Johnson-Cook %.4f (m %.3g, Tm %.0f K)", f2 / f0, expectHot, law.exponent, law.meltingTemperature),
                         error: e4, tolerance: "5%", pass: e4 <= 0.05, kind: f2 > f0 ? "quiet, reversed temperature effect" : "quiet")
                } else {
                    line("2c", "flow-stress ratios", run, "plastic strain 0.05 not reached", error: nil, tolerance: "5%", pass: nil)
                }
            }
        } else {
            line("2", "simple shear", "copper C110", "no heat-softening law in the Library for copper", error: nil, tolerance: "5%", pass: nil)
        }
    }

    // MARK: 3. Adiabatic plastic heating: owned by the heat thread's single-element test.
    if wanted("3") {
        print("Check 3: adiabatic heating is ImpactCheck --heat-audit (lines 1a-1f: simple shear of one element, rho cp dT vs")
        print("  beta x external work minus elastic energy, 0.2% bound). Run that command for its result; not repeated here.")
    }

    // MARK: 4. Sod shock tube on the app's gas grid.
    if wanted("4") {
        print("Check 4: Sod shock tube on the app's flowing-gas grid (MUSCL-Hancock + HLLC), unit length, gamma 1.4, t = 0.2.")
        for cells in quick ? [200] : [200, 400] {
            let clock = Date()
            let r = RealismAuditKernels.sod(cells: cells)
            let run = String(format: "%d cells, %d steps, %.1f s, mass change %.1e, floor clamps %d", cells, r.steps, Date().timeIntervalSince(clock), r.massChange, r.floorClamps)
            if let failure = r.failure {
                line("4", "Sod shock tube", run, failure, error: nil, tolerance: "5% / 2 cells", pass: nil)
                continue
            }
            let positive = r.minDensity > 0 && r.minPressure > 0
            line("4-positive", "density and pressure stay positive", run,
                 String(format: "lowest density %.4g, lowest pressure %.4g", r.minDensity, r.minPressure),
                 error: nil, tolerance: "> 0", pass: positive, kind: "hard failure")
            let ep = pct(r.plateauPressure, 0.3031), eu = pct(r.plateauVelocity, 0.9275)
            line("4a", "plateau pressure", run, String(format: "measured %.4f vs 0.3031 (exact %.5f)", r.plateauPressure, r.exactPressure),
                 error: ep, tolerance: "5%", pass: ep <= 0.05)
            line("4b", "plateau velocity", run, String(format: "measured %.4f vs 0.9275 (exact %.5f)", r.plateauVelocity, r.exactVelocity),
                 error: eu, tolerance: "5%", pass: eu <= 0.05)
            let h = 1.0 / Double(cells)
            let ds = abs(r.shockX - 0.8504), dc = abs(r.contactX - 0.6855)
            line("4c", "shock position", run, String(format: "measured x %.4f vs 0.8504 (exact %.4f), off by %.2f cells", r.shockX, r.exactShockX, ds / h),
                 error: nil, tolerance: "2 cells", pass: ds.isFinite && ds <= 2 * h, kind: "quiet, wrong wave location")
            line("4d", "contact position", run, String(format: "measured x %.4f vs 0.6855 (exact %.4f), off by %.2f cells", r.contactX, r.exactContactX, dc / h),
                 error: nil, tolerance: "2 cells", pass: dc.isFinite && dc <= 2 * h, kind: "quiet, wrong location or too much smearing")
        }
    }

    // MARK: 5. Gas-wall work: slowly squeezed sealed gas column.
    if wanted("5") {
        print("Check 5: a sealed air chamber (44 x 16 mm, room pressure, flowing-gas model) in a 60 x 30 mm natural-rubber")
        print("  block, bottom clamped, top edge driven down slowly by a grip (1 m/s after a 1 ms ramp). The chamber's top wall")
        print("  is the piston. This differs from the table's rigid flat piston: the rubber's own elastic energy is in the books.")
        for (mesh, label) in quick ? [(0.002, "mesh 2 mm")] : [(0.002, "mesh 2 mm"), (0.001, "mesh 1 mm")] {
            let block: [[Double]] = [[-0.03, -0.015], [0.03, -0.015], [0.03, 0.015], [-0.03, 0.015]]
            let chamber: [[Double]] = [[-0.022, -0.008], [0.022, -0.008], [0.022, 0.008], [-0.022, 0.008]]
            let document: [String: Any] = [
                "duration": 0.007,
                "monitor": "Rubber column",
                "parts": [
                    ["name": "Rubber column", "shape": "outline", "center": [0, 0], "support": "clampBottom",
                     "outline": ["outer": block, "holes": [chamber], "meshSize": mesh],
                     "material": ["profile": "natural-rubber"],
                     "gasPocket": ["pressure": 101_325.0, "temperature": 293.15, "flow": [String: Any]()],
                     "grip": ["edge": "top", "velocity": [0, -1.0], "ramp": 0.001]]
                ]
            ]
            let clock = Date()
            var sim: AssemblySimulation
            do {
                let scene = try AssemblyScene.document(try JSONSerialization.data(withJSONObject: document))
                sim = try AssemblySimulation(scene)
            } catch {
                line("5", "gas-wall work", label, "could not start: \(error)", error: nil, tolerance: "3% / 2%", pass: nil)
                continue
            }
            guard let start = sim.gasPocketReadings.first else {
                line("5", "gas-wall work", label, "no gas pocket reading", error: nil, tolerance: "3% / 2%", pass: nil)
                continue
            }
            let gamma = start.gamma
            let invariant0 = start.pressure * pow(start.volume, gamma)
            var worstInvariant = 0.0, worstResidual = 0.0
            var gasWork = 0.0
            var lastP = start.pressure, lastV = start.volume
            var steps = 0
            var stopped = false
            while sim.step() {
                steps += 1
                guard let r = sim.gasPocketReadings.first else { break }
                worstInvariant = max(worstInvariant, abs(r.pressure * pow(r.volume, gamma) / invariant0 - 1))
                gasWork -= 0.5 * (r.pressure + lastP) * (r.volume - lastV)
                lastP = r.pressure; lastV = r.volume
                let e = sim.energies
                worstResidual = max(worstResidual, abs(e.total - sim.initialEnergy))
                if Date().timeIntervalSince(clock) > 1500 { stopped = true; break }
            }
            let e = sim.energies
            let end = sim.gasPocketReadings.first ?? start
            let ledger = abs(e.gripWork) > 0 ? abs(e.total - sim.initialEnergy) / abs(e.gripWork) : .nan
            // The table's measure: worst residual over the run as a share of the whole stroke's work.
            let worstLedger = abs(e.gripWork) > 0 ? worstResidual / abs(e.gripWork) : .nan
            let gasEnergyChange = (end.pressure * end.volume - start.pressure * start.volume) / (gamma - 1)
            let numbers = String(format: "%d steps to %.2f ms, %.0f s, volume %.1f%% of start, pressure %.3f bar, spread %.1f%%",
                                 steps, sim.time * 1e3, Date().timeIntervalSince(clock), 100 * end.volume / start.volume,
                                 end.pressure / 1e5, 100 * end.pressureSpread)
            let run = "\(label), \(numbers)" + (stopped ? ", stopped at the 25 min cap" : "")
            if let failure = sim.failure {
                line("5", "gas-wall work", run, "run stopped: \(failure)", error: nil, tolerance: "3% / 2%", pass: nil)
                continue
            }
            line("5a", "p V^gamma stays at its start value", run,
                 String(format: "worst deviation %.3f%% (gamma %.3f)", 100 * worstInvariant, gamma),
                 error: worstInvariant, tolerance: "3%", pass: worstInvariant <= 0.03, kind: "quiet, wrong swept volume or wall work")
            line("5b", "energy change of everything vs grip (stroke) work", run,
                 String(format: "grip work %.4g J/m, ledger residual now %.3f%%, worst %.3f%% of it", e.gripWork, 100 * ledger, 100 * worstLedger),
                 error: worstLedger, tolerance: "2% of stroke work", pass: worstLedger <= 0.02, kind: "quiet, interface work wrong or counted twice")
            let gasGap = abs(gasEnergyChange) > 0 ? abs(gasWork - gasEnergyChange) / abs(gasEnergyChange) : .nan
            line("5c", "chamber gas: work done on it (-integral p dV) vs its energy rise p V / (gamma - 1)", run,
                 String(format: "work %.4g J/m vs energy rise %.4g J/m (both from the mean pocket pressure)", gasWork, gasEnergyChange),
                 error: gasGap, tolerance: "info (3%)", pass: gasGap <= 0.03, kind: "quiet, work applied twice or lost")
        }
    }

    realismAuditUpper(wanted: wanted, quick: quick) { id, what, run, values, error, tolerance, pass, kind in
        line(id, what, run, values, error: error, tolerance: tolerance, pass: pass, kind: kind)
    }

    print(String(format: "Realism audit summary: %d pass, %d fail, %d stopped. Audit-only: failures are results, not CI errors.", tally.pass, tally.fail, tally.stop))
}
