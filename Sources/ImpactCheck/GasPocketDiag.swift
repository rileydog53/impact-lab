import Foundation
import ImpactPhysics
import simd

/// `--gas-pocket-diag [scene.json]`: how far the example's pocket expands, and what changes that. Reads results only.
/// For each variant of the released energy and gas share it reports the peak gas pressure, the largest cavity volume
/// as a multiple of its start, the peak kinetic energy of the block, the largest bent-for-good strain and the peak gas
/// temperature. Numbers from the solver, not validation.
func gasPocketDiag() throws {
    setvbuf(stdout, nil, _IOLBF, 0)
    let args = CommandLine.arguments
    let base: AssemblyScene
    if let i = args.firstIndex(of: "--gas-pocket-diag"), args.indices.contains(i + 1), !args[i + 1].hasPrefix("--") {
        base = try AssemblyScene.open(URL(fileURLWithPath: args[i + 1]))
    } else {
        base = try ShowcasePreset.gasPocket.scene()
    }
    var variants: [(String, Double, Double)] = [("placeholder 1 MJ/kg, 30% gas", 1e6, 0.3)]
    for energy in [5e6, 2e7] { for share in [0.3, 0.6] { variants.append(("\(Int(energy / 1e6)) MJ/kg, \(Int(share * 100))% gas", energy, share)) } }
    // GAS_DIAG="2:0.3,3:0.45" (MJ/kg:gas share) replaces the default list.
    if let custom = ProcessInfo.processInfo.environment["GAS_DIAG"] {
        variants = custom.split(separator: ",").compactMap { item in
            let parts = item.split(separator: ":").compactMap { Double($0) }
            guard parts.count == 2 else { return nil }
            return ("\(parts[0]) MJ/kg, \(Int(parts[1] * 100))% gas", parts[0] * 1e6, parts[1])
        }
    }
    for (label, energy, share) in variants {
        var scene = base
        guard var pocket = scene.parts[0].gasPocket, var release = pocket.release else { print("scene has no pocket release"); return }
        release.energyPerKilogram = energy
        release.gasShare = share
        pocket.release = release
        scene.parts[0].gasPocket = pocket
        var sim = try AssemblySimulation(scene, refinement: scene.resolution.rawValue, stepLimit: .infinity)
        var peakP = 0.0, peakT = 0.0, maxV = 0.0, peakKE = 0.0, maxPlastic = 0.0, startV = 0.0, trigger: Double?
        var steps = 0
        while sim.step() {
            steps += 1
            if let r = sim.gasPocketReading(0) {
                peakP = max(peakP, r.pressure); peakT = max(peakT, r.temperature)
                if startV == 0 { startV = r.startVolume }
                maxV = max(maxV, r.volume)
                if trigger == nil, let s = r.releaseStart { trigger = s }
            }
            peakKE = max(peakKE, sim.kineticEnergy(0))
            if steps % 200 == 0 { maxPlastic = max(maxPlastic, sim.plasticStrain(0).max() ?? 0) }
        }
        maxPlastic = max(maxPlastic, sim.plasticStrain(0).max() ?? 0)
        let released = sim.gasPocketReading(0)?.released ?? 0
        print(String(format: "  %@: released %.0f J/m, peak gas pressure %.0f MPa, cavity up to %.2f× its start volume, peak block kinetic %.0f J/m, bent-for-good strain up to %.1f%%, gas up to %.0f K, release started %@ (%d steps)",
                     label, released, peakP / 1e6, startV > 0 ? maxV / startV : 0, peakKE, maxPlastic * 100, peakT,
                     trigger.map { String(format: "%.0f µs", $0 * 1e6) } ?? "never", steps))
    }
}
