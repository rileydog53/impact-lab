import Foundation
import ImpactPhysics

/// `--pocket-fills`: checks that a gas pocket's energy comes from its fill's own materials-sheet value, and that the two
/// gas-spring examples behave as an ideal gas should.
/// 1. Every energetic row of the materials sheet resolves as a fill; a scene naming a fill gets that row's energy per
///    kilogram and density; an explicit value in the scene still wins; the document round-trips unchanged.
/// 2. Release with a named fill: total released = sheet energy x density x fill share x starting pocket area, the gas/heat
///    split matches the fill's share, and the ledger closes.
/// 3. Air bumper (no release), with the uniform gas and as shipped (flowing gas): the uniform gas follows its adiabat p0 (V0/V)^γ;
///    both warm while squeezed, the weight is pushed back up,
///    and the ledger closes.
/// 4. Gas actuator (as shipped, flowing gas): the ram is driven upward, the gas cools as it expands once the burn has ended, and the ledger closes.
/// Numerical correctness only: none of this says a real cartridge or bumper behaves this way.
func pocketFillCheck(quick: Bool = false) throws {
    // 1. Fills resolve from the sheet.
    require(PocketFill.all.count == MaterialProfile.energeticData.count, "pocket fills: not every energetic sheet row resolves")
    for fill in PocketFill.all {
        let json = #"{"fill": "\#(fill.record.id)"}"#
        let release = try JSONDecoder().decode(GasPocket.Release.self, from: Data(json.utf8))
        require(release.energyPerKilogram == (fill.record.energyReleased ?? 0) * 1e6 && release.fillDensity == fill.record.density,
                "pocket fills: \(fill.record.id) did not take its sheet energy and density")
        require(release.energySource.hasPrefix("materials sheet"), "pocket fills: \(fill.record.id) energy not labelled as from the sheet")
        let again = try JSONDecoder().decode(GasPocket.Release.self, from: try JSONEncoder().encode(release))
        require(again == release, "pocket fills: \(fill.record.id) does not round-trip")
        print(String(format: "Fill %@: %.3f MJ/kg, %.0f kg/m³ (sheet, %@); typical gas %.1f mol/kg, gas share %.2f.",
                     fill.record.name, release.energyPerKilogram / 1e6, release.fillDensity, fill.record.status, release.gasPerKilogram, release.gasShare))
    }
    let explicit = try JSONDecoder().decode(GasPocket.Release.self, from: Data(#"{"fill": "tnt", "energyPerKilogram": 2e6}"#.utf8))
    require(explicit.energyPerKilogram == 2e6 && explicit.energySource == "set in the scene", "pocket fills: explicit energy did not win over the fill")
    let unknown = #"{"duration": 0.001, "parts": [{"name": "B", "shape": "outline", "center": [0, 0], "outline": {"outer": [[-0.01,-0.01],[0.01,-0.01],[0.01,0.01],[-0.01,0.01]], "holes": [[[-0.003,-0.003],[0.003,-0.003],[0.003,0.003],[-0.003,0.003]]]}, "material": {"young": 5e6, "density": 1100, "poisson": 0.45}, "gasPocket": {"release": {"fill": "no-such-fill"}}}]}"#
    require((try? AssemblyScene.document(Data(unknown.utf8))) == nil, "pocket fills: an unknown fill name was accepted")

    func run(_ scene: AssemblyScene, sample: (AssemblySimulation) -> Void) throws -> AssemblySimulation {
        var s = try AssemblySimulation(scene, refinement: scene.resolution.rawValue, stepLimit: .infinity)
        require(s.failure == nil, "pocket fills: \(s.failure ?? "")")
        while s.step() { sample(s) }
        require(s.failure == nil, "pocket fills run failed: \(s.failure ?? "")")
        return s
    }
    func ledger(_ s: AssemblySimulation) -> Double {
        let e = s.energies
        return abs(e.total - s.initialEnergy) / (s.initialEnergy + abs(e.gripWork) + e.pocketReleased)
    }
    func meanVelocityY(_ s: AssemblySimulation, _ part: Int) -> Double {
        let v = s.body(part).velocity
        return v.reduce(0) { $0 + $1.y } / Double(max(v.count, 1))
    }

    // 2. Release with a named fill: the granite block split uses smokeless powder at 4.7% of the pocket (full suite only:
    //    the fine granite mesh makes it the slowest run here).
    if !quick {
        let clock = Date()
        let scene = try VesselExample.blockSplit.scene()
        let release = scene.parts[0].gasPocket!.release!
        var worst = 0.0
        let s = try run(scene) { worst = max(worst, ledger($0)) }
        let p = s.gasPocketReading(0)!
        let expected = 4.0e6 * 1600 * 0.047 * p.startVolume
        require(abs(p.released / expected - 1) < 1e-9, "pocket fills: released \(p.released) J/m, expected \(expected) from the sheet")
        require(abs(p.releasedToGas - release.gasShare * p.released) < 1e-9 * expected, "pocket fills: gas/heat split wrong")
        require(worst < 0.02, "pocket fills: block split ledger off by \(100 * worst)%")
        print(String(format: "Block split with smokeless powder: %.0f J/m released (= sheet 4.0 MJ/kg x 1600 kg/m³ x 4.7%% x pocket area), %.0f%% into gas; breach %@; worst ledger error %.1e (%.0f s).",
                     p.released, 100 * release.gasShare, p.breachTime.map { String(format: "at %.1f µs", $0 * 1e6) } ?? "none", worst, Date().timeIntervalSince(clock)))
    }

    // 3. Air bumper: adiabatic gas spring. Run twice: with the uniform gas, which must follow its adiabat exactly, and as
    //    shipped (flowing gas since 2026-12-07), where pressure differs across the chamber, so only the rest is checked.
    for flowing in [false, true] {
        let clock = Date()
        var worstAdiabat = 0.0, worst = 0.0, peakT = 0.0, minV = Double.infinity, lowestWeightV = 0.0
        // Quick mode (PR check) meshes the bumper and weight coarser: the invariants checked below (ideal-gas adiabat, warming,
        // rebound, closed ledger) do not depend on mesh size. The full suite runs the example as shipped.
        var bumperDocument = VesselExample.airBumper.documentObject()
        var parts = bumperDocument["parts"] as! [[String: Any]]
        if !flowing {
            var pocket = parts[0]["gasPocket"] as! [String: Any]
            pocket["flow"] = nil
            parts[0]["gasPocket"] = pocket
        }
        if quick {
            let factor = 1.6   // 283 s -> about 75 s on the same machine; smallest chamber, peak warming and rebound within 1% of the full run
            for i in parts.indices {
                var outline = parts[i]["outline"] as! [String: Any]
                outline["meshSize"] = (outline["meshSize"] as! Double) * factor
                parts[i]["outline"] = outline
            }
        }
        bumperDocument["parts"] = parts
        let bumperScene = try AssemblyScene.document(try JSONSerialization.data(withJSONObject: bumperDocument))
        let s = try run(bumperScene) { s in
            let r = s.gasPocketReading(0)!
            worstAdiabat = max(worstAdiabat, abs(r.pressure / r.adiabaticPressure - 1))
            worst = max(worst, ledger(s))
            peakT = max(peakT, r.temperature); minV = min(minV, r.volume / r.startVolume)
            lowestWeightV = min(lowestWeightV, meanVelocityY(s, 1))
        }
        let name = flowing ? "air bumper (flowing gas, as shipped)" : "air bumper (uniform gas)"
        let finalV = meanVelocityY(s, 1)
        if !flowing { require(worstAdiabat < 1e-9, "\(name): gas left its adiabat (\(worstAdiabat))") }
        require(peakT > 294.15, "\(name): the air did not warm when squeezed (peak \(peakT) K)")
        require(finalV > 0, "\(name): the weight was not pushed back up (final mean velocity \(finalV) m/s)")
        require(worst < 0.02, "\(name): ledger off by \(100 * worst)%")
        print(String(format: "Air bumper, %@: smallest chamber %.3f of start, air peaks at %.1f K (+%.1f K), weight %.2f m/s down -> %.2f m/s up at the end; worst %@ error %.1e, worst ledger error %.1e (%.0f s).",
                     flowing ? "flowing gas (as shipped)" : "uniform gas", minV, peakT, peakT - 293.15, -lowestWeightV, finalV,
                     flowing ? "distance from the uniform adiabat (not required)" : "adiabat", worstAdiabat, worst, Date().timeIntervalSince(clock)))
    }

    // 4. Gas actuator, as shipped (flowing gas since 2026-12-07): diaphragm drives the ram; gas cools as it expands after the burn.
    do {
        let clock = Date()
        let release = try VesselExample.gasActuator.scene().parts[0].gasPocket!.release!
        var worst = 0.0, peakP = 0.0, peakT = 0.0, tAtBurnEnd: Double?, vAtBurnEnd = 0.0
        let s = try run(try VesselExample.gasActuator.scene()) { s in
            let r = s.gasPocketReading(0)!
            worst = max(worst, ledger(s))
            peakP = max(peakP, r.pressure); peakT = max(peakT, r.temperature)
            if tAtBurnEnd == nil, let start = r.releaseStart, s.time >= start + release.duration {
                tAtBurnEnd = r.temperature; vAtBurnEnd = r.volume
            }
        }
        let r = s.gasPocketReading(0)!
        let ramV = meanVelocityY(s, 1)
        require(ramV > 0.1, "gas actuator: the ram was not driven upward (mean velocity \(ramV) m/s)")
        require(worst < 0.02, "gas actuator: ledger off by \(100 * worst)%")
        if let t0 = tAtBurnEnd, r.breachTime == nil, r.volume > vAtBurnEnd {
            require(r.temperature < t0, "gas actuator: the gas did not cool while expanding after the burn")
        }
        print(String(format: "Gas actuator: %.0f J/m released (%@), peak %.1f MPa and %.0f K; at burn end %@; at the end %.1f MPa, %.0f K, chamber %.3f of start; ram %.1f m/s up; breach %@; worst ledger error %.1e (%.0f s).",
                     r.released, release.fillDescription, peakP / 1e6, peakT, tAtBurnEnd.map { String(format: "%.0f K", $0) } ?? "not reached",
                     r.pressure / 1e6, r.temperature, r.volume / r.startVolume, ramV,
                     r.breachTime.map { String(format: "at %.1f µs", $0 * 1e6) } ?? "none", worst, Date().timeIntervalSince(clock)))
    }
    print("Pocket fill checks passed (numerical correctness only; typical gas yields and shares are unchecked values).")
}
