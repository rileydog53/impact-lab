import Foundation
import ImpactPhysics

/// Speed audit: how long J2Model.update takes on inputs taken from a real run, with each rewrite switched on
/// (research/perf-profile/J2_SPEEDUP.md). Reporting only.
///
///   ImpactCheck --j2-bench SCENE STEPS [EVERY]
///
/// Runs SCENE for STEPS steps (0 = to the end) keeping every EVERY-th update call (default 997), then replays those
/// inputs through each variant. Prints `J2 ...` lines.
func runJ2Bench(_ arguments: [String]) throws {
    guard arguments.count >= 2, let limit = Int(arguments[1]) else { print("Usage: ImpactCheck --j2-bench SCENE STEPS [EVERY]"); exit(64) }
    let name = arguments[0], every = arguments.count > 2 ? Int(arguments[2])! : 997
    let scene: AssemblyScene
    switch name {
    case "copperTear": scene = .copperTearExample()
    default: scene = try AssemblyScene.open(URL(fileURLWithPath: name))
    }
    var run = try AssemblyRun(scene)
    run.useAppThreading()
    J2Variant.recordEvery = every
    var steps = 0
    let began = DispatchTime.now().uptimeNanoseconds
    while limit == 0 || steps < limit { if !run.step() { break }; steps += 1 }
    let runSeconds = Double(DispatchTime.now().uptimeNanoseconds - began) * 1e-9
    J2Variant.recordEvery = 0
    let samples = J2Variant.samples
    print("J2 scene=\(name) steps=\(steps) updateCalls=\(J2Variant.calls) samples=\(samples.count) instrumentedWall=\(String(format: "%.2f", runSeconds))")
    guard !samples.isEmpty else { return }

    typealias Flags = (a: Bool, b: Bool, c: Bool, d: Bool, e: Bool)
    func set(_ f: Flags) { J2Variant.a = f.a; J2Variant.b = f.b; J2Variant.c = f.c; J2Variant.d = f.d; J2Variant.e = f.e }
    // One private model copy per distinct model, so reference counts are not shared with the recording.
    var models: [J2Model] = [], index: [Int] = []
    for s in samples {
        if let k = models.firstIndex(where: { $0.sameParameters(as: s.model) }) { index.append(k) } else { models.append(s.model.threadPrivateCopy()); index.append(models.count - 1) }
    }
    func responses(_ f: Flags) -> [J2Response?] {
        set(f); defer { set((false, false, false, false, false)) }
        return samples.indices.map { i in let s = samples[i]; return models[index[i]].update(x: s.x, y: s.y, from: s.history, thermal: s.thermal, dt: s.dt, size: s.size) }
    }
    let reference = responses((false, false, false, false, false))
    let plastic = samples.indices.map { i in reference[i].map { $0.history.equivalentStrain != samples[i].history.equivalentStrain } ?? false }
    let elasticCount = samples.indices.filter { !plastic[$0] && reference[$0] != nil }.count
    print("J2 classes plastic=\(plastic.filter { $0 }.count) elastic=\(elasticCount) rejected=\(reference.filter { $0 == nil }.count) withHeatState=\(samples.filter { $0.thermal != nil }.count)")

    func time(_ f: Flags, _ indices: [Int]) -> Double {
        set(f); defer { set((false, false, false, false, false)) }
        var best = Double.infinity, sink = 0.0
        for _ in 0..<7 {
            let t0 = DispatchTime.now().uptimeNanoseconds
            for i in indices {
                let s = samples[i]
                if let r = models[index[i]].update(x: s.x, y: s.y, from: s.history, thermal: s.thermal, dt: s.dt, size: s.size) { sink += r.elasticEnergy }
            }
            best = min(best, Double(DispatchTime.now().uptimeNanoseconds - t0) / Double(indices.count))
        }
        if sink == 42.5 { print("") }
        return best
    }
    let all = Array(samples.indices), plasticIdx = all.filter { plastic[$0] }, elasticIdx = all.filter { !plastic[$0] }
    let variants: [(String, Flags)] = [
        ("old", (false, false, false, false, false)),
        ("A:e(skip table walk)", (false, false, false, false, true)),
        ("a(one log)", (true, false, false, false, false)),
        ("b(log1p)", (false, true, false, false, false)),
        ("c(exp pair)", (false, false, true, false, false)),
        ("d(sqrt)", (false, false, false, true, false)),
        ("B:a+b+c+d", (true, true, true, true, false)),
        ("B+e", (true, true, true, true, true)),
    ]
    for (label, f) in variants {
        let ns = time(f, all), nsP = plasticIdx.isEmpty ? 0 : time(f, plasticIdx), nsE = elasticIdx.isEmpty ? 0 : time(f, elasticIdx)
        let r = responses(f)
        var identical = 0, maxPiola = 0.0, maxEnergy = 0.0, maxStress = 0.0, maxStrain = 0.0, maxMetric = 0.0
        for i in samples.indices {
            guard let a = reference[i], let b = r[i] else { if (reference[i] == nil) != (r[i] == nil) { maxPiola = .infinity }; continue }
            let same = a.piolaX == b.piolaX && a.piolaY == b.piolaY && a.cauchyZZ.bitPattern == b.cauchyZZ.bitPattern
                && a.equivalentStress.bitPattern == b.equivalentStress.bitPattern && a.elasticEnergy.bitPattern == b.elasticEnergy.bitPattern
                && a.hardeningEnergy.bitPattern == b.hardeningEnergy.bitPattern && a.dissipation.bitPattern == b.dissipation.bitPattern
                && a.history.equivalentStrain.bitPattern == b.history.equivalentStrain.bitPattern && a.history.metric == b.history.metric
                && a.thermal == b.thermal
            if same { identical += 1; continue }
            // Errors are scaled by the shear modulus so noise-level strains in nearly undeformed elements do not
            // look large; a Pa-sized error means nothing next to a yield stress of 1e8.
            let g = models[index[i]].shearModulus
            maxPiola = max(maxPiola, max(abs(a.piolaX.x - b.piolaX.x), abs(a.piolaX.y - b.piolaX.y), abs(a.piolaY.x - b.piolaY.x), abs(a.piolaY.y - b.piolaY.y)) / g)
            maxEnergy = max(maxEnergy, abs(a.elasticEnergy - b.elasticEnergy) / g); maxStress = max(maxStress, abs(a.equivalentStress - b.equivalentStress) / g)
            maxStrain = max(maxStrain, abs(a.history.equivalentStrain - b.history.equivalentStrain))
            let m = a.history.metric - b.history.metric, n = a.history.metric
            maxMetric = max(maxMetric, max(abs(m.x) / abs(n.x), abs(m.y) / abs(n.y), abs(m.z) / abs(n.z)))
        }
        print(String(format: "J2 variant=%@ nsPerCall=%.1f plasticNs=%.1f elasticNs=%.1f identical=%d/%d maxPiolaOverG=%.2e maxElasticOverG=%.2e maxStressOverG=%.2e maxAbsDStrain=%.2e maxRelMetric=%.2e",
                     label, ns, nsP, nsE, identical, samples.count, maxPiola, maxEnergy, maxStress, maxStrain, maxMetric))
    }
}
