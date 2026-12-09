import Foundation
import ImpactPhysics
import simd

/// `--breakup-audit part=weights|load|trace|seam|count|replay [example=block|ice] [mesh=2.8,2,1.4] [rule=averaged|face]
/// [until=µs] [every=µs] [dt=1] [cutoff=mm] [ref=2.8] [timeout=s]`
///
/// Why does the number of pieces in a brittle breakup still follow the mesh? Astra's audit (2026-12-08) asked for cheap
/// checks before any change to how breakup looks. Each `part` is one of them. Numbers are reported, not asserted.
/// - weights: the averaging weights on each mesh (normalised, same physical reach, edges) and how long l_c is in triangles.
/// - load: the pocket wall load for 1 Pa on each mesh (pressure × wall length, net zero), so refining cannot add force.
/// - trace: the first faces that open: did the averaged stress open them, and how did the stress at the face compare?
/// - seam: a notched granite bar pulled slowly apart: is the energy used by the crack its fracture energy × its length,
///   counted once, on every mesh?
/// - count: Astra's stopping test: raw pieces, pieces at least `cutoff` mm across, mass in smaller pieces and the
///   mass-weighted median piece size, at the same physical times on each mesh. `dt` scales the time step.
/// - replay: record the pocket pressure over time on the `ref` mesh, then force that same pressure on every mesh, so a
///   change in breakup between meshes cannot come from the gas.
func breakupAuditCheck(arguments: [String]) throws {
    func list(_ key: String, _ fallback: [String]) -> [String] {
        arguments.first { $0.hasPrefix(key + "=") }.map { $0.dropFirst(key.count + 1).split(separator: ",").map(String.init) } ?? fallback
    }
    func value(_ key: String, _ fallback: Double) -> Double { list(key, []).first.flatMap(Double.init) ?? fallback }
    let part = list("part", ["weights"]).first ?? "weights"
    let example = list("example", ["block"]).first ?? "block"
    let meshes = list("mesh", example == "ice" ? ["2", "1.4"] : ["2.8", "2", "1.4"]).compactMap(Double.init)
    let rules = list("rule", ["averaged"])
    let until = 1e-6 * value("until", 300)
    let every = 1e-6 * value("every", 25)
    let stepScale = value("dt", 1)
    let timeout = value("timeout", 20_000)
    setvbuf(stdout, nil, _IOLBF, 0)
    // speed=off: no crack speed limit (the rule as it was before 2026-12-08), for before/after rows.
    AveragedCracking.speedLimit = (list("speed", ["on"]).first ?? "on") != "off"
    // Flaw prototype (off unless flaws= is given): flaws per m², seed, threshold spread.
    AveragedCracking.flawDensity = value("flaws", 0)
    AveragedCracking.flawSeed = UInt64(value("seed", 1))
    AveragedCracking.flawSpread = value("spread", 1)

    /// The cracking body's scene at one mesh size, with the rule chosen.
    func makeScene(mesh: Double, rule: String) throws -> (scene: AssemblyScene, part: Int) {
        var scene: AssemblyScene
        switch example {
        case "ice": scene = try JobExample.iceBreakup.scene()
        case "block": scene = try VesselExample.blockSplit.scene(uniformGas: true)
        default: throw AuditError(message: "example must be block or ice")
        }
        let index = scene.parts.firstIndex { $0.gasPocket != nil } ?? 0
        scene.parts[index].outline!.meshSize = 1e-3 * mesh
        scene.averagedCracking = rule == "averaged" ? true : nil
        scene.duration = max(scene.duration, until)
        return (scene, index)
    }

    /// Piece statistics for Astra's stopping test. Piece area = mass / density (per metre of depth); size = diameter of
    /// the circle with that area.
    func pieceLine(_ s: AssemblySimulation, part: Int, density: Double, cutoff: Double) -> String {
        let pieces = s.materialPieces(part)
        let sizes = pieces.map { (mass: $0.mass, size: (4 * $0.mass / density / Double.pi).squareRoot()) }.sorted { $0.size < $1.size }
        let total = sizes.reduce(0) { $0 + $1.mass }
        let visible = sizes.filter { $0.size >= cutoff }
        let fines = sizes.filter { $0.size < cutoff }.reduce(0) { $0 + $1.mass } / max(total, 1e-30)
        var cumulative = 0.0, median = 0.0
        for p in sizes { cumulative += p.mass; if cumulative >= 0.5 * total { median = p.size; break } }
        let reading = s.fractureReading(part)
        return String(format: "%5d pieces, %4d at least %.0f mm across, %5.2f%% of the mass in smaller ones, mass-median size %5.1f mm, cracks %7.1f mm",
                      pieces.count, visible.count, 1e3 * cutoff, 100 * fines, 1e3 * median, 1e3 * (reading?.crackLength ?? 0))
    }

    /// Astra's size test: for material that started near the pocket (centre within `near` mm of it) and far from it,
    /// the area fraction sitting in pieces smaller than d/D, D = the whole body's equivalent diameter. Pieces are judged by
    /// where their material was before anything moved (reference positions), so flying debris does not blur near and far.
    func sizeCurves(_ s: AssemblySimulation, part: Int) -> String {
        let mesh = s.body(part).mesh
        let pieceOf = s.elementPieces(part)
        let pocket = Point(0, value("pocketY", example == "ice" ? 0 : 8) * 1e-3)
        let nearRadius = value("near", 20) * 1e-3
        var pieceArea: [Int: Double] = [:]
        var total = 0.0
        for (i, e) in mesh.elements.enumerated() {
            let p = pieceOf.isEmpty ? 0 : pieceOf[i]
            pieceArea[p, default: 0] += e.area; total += e.area
        }
        let D = 2 * (total / Double.pi).squareRoot()
        let cuts = [1.0 / 25, 1.0 / 10, 1.0 / 4, 1.0 / 2]
        var near = [Double](repeating: 0, count: cuts.count), far = near
        var nearTotal = 0.0, farTotal = 0.0
        for (i, e) in mesh.elements.enumerated() {
            let c = (mesh.reference[e.a] + mesh.reference[e.b] + mesh.reference[e.c]) / 3
            let d = 2 * (pieceArea[pieceOf.isEmpty ? 0 : pieceOf[i]]! / Double.pi).squareRoot()
            let isNear = simd_distance(c, pocket) <= nearRadius
            if isNear { nearTotal += e.area } else { farTotal += e.area }
            for (k, x) in cuts.enumerated() where d <= x * D {
                if isNear { near[k] += e.area } else { far[k] += e.area }
            }
        }
        func row(_ v: [Double], _ t: Double) -> String { v.map { String(format: "%5.1f%%", 100 * $0 / max(t, 1e-30)) }.joined(separator: " ") }
        return String(format: "SIZES (area finer than D/25, D/10, D/4, D/2; D = %.1f mm) near the pocket (within %.0f mm): %@ | far: %@",
                      1e3 * D, 1e3 * nearRadius, row(near, nearTotal), row(far, farTotal))
    }

    /// Run one configuration and print the stopping-test line every `every`. Returns the recorded pocket pressure.
    @discardableResult
    func run(_ label: String, mesh: Double, rule: String, record: Bool = false) throws -> [(Double, Double)] {
        let (scene, index) = try makeScene(mesh: mesh, rule: rule)
        let density = scene.parts[index].material.density
        let clock = Date()
        var s = try AssemblySimulation(scene, refinement: scene.resolution.rawValue, stepLimit: .infinity, stepScale: stepScale)
        let length = s.averagingLength(index)
        let cutoff = value("cutoff", 1e3 * (length ?? 0.008)) * 1e-3
        var note = rule == "averaged" && !AveragedCracking.speedLimit ? " (no crack speed limit)" : ""
        if AveragedCracking.flawDensity > 0 {
            note += String(format: " (flaws %.0f per m², seed %d, spread %.1f)", AveragedCracking.flawDensity,
                           Int(AveragedCracking.flawSeed), AveragedCracking.flawSpread)
        }
        print(String(format: "%@: %.2f mm mesh, %d triangles, rule %@%@%@, time step × %.2f, visible = at least %.1f mm across",
                     label, mesh, s.body(index).mesh.elements.count, rule, note,
                     length.map { String(format: ", l_c %.2f mm (%.1f triangle edges)", 1e3 * $0, $0 / (1e-3 * mesh)) } ?? "",
                     stepScale, 1e3 * cutoff))
        var books = 0.0, next = every
        var pressures: [(Double, Double)] = []
        var stopped: String?
        while s.step() {
            let e = s.energies
            books = max(books, abs(e.total - s.initialEnergy) / (s.initialEnergy + e.pocketReleased))
            if record { pressures.append((s.time, s.gasPocketReadings.first?.pressure ?? 0)) }
            if s.time >= next - 1e-12 {
                let pocket = s.gasPocketReadings.first
                print(String(format: "  %6.1f µs: %@, pocket %5.1f MPa, books %.1e, %5.0f s", 1e6 * s.time,
                             pieceLine(s, part: index, density: density, cutoff: cutoff), (pocket?.pressure ?? 0) / 1e6, books,
                             Date().timeIntervalSince(clock)))
                next += every
            }
            if s.time >= until - 1e-12 { break }
            if Date().timeIntervalSince(clock) > timeout { stopped = String(format: "time limit at %.1f µs", 1e6 * s.time); break }
        }
        if let failure = s.failure { stopped = "STOPPED: \(failure)" }
        if let breach = s.gasPocketReadings.first?.breachTime { print(String(format: "  wall through at %.1f µs", 1e6 * breach)) }
        if let stopped { print("  " + stopped) }
        print("  " + sizeCurves(s, part: index))
        print(String(format: "RESULT %@ %.2f mm: %@ at %.1f µs, %.0f s", label, mesh, pieceLine(s, part: index, density: density, cutoff: cutoff),
                     1e6 * s.time, Date().timeIntervalSince(clock)))
        // Full digits, so two builds can be compared bit for bit (a speedup must not move these).
        let final = s.energies
        print(String(format: "EXACT %.2f mm: kinetic %.17g, elastic %.17g, fracture %.17g, crack length %.17g, faces %d, steps %.0f",
                     mesh, final.kinetic, final.elastic, final.fracture, s.fractureReading(index)?.crackLength ?? 0,
                     s.crackFaces(index).count, (s.time / s.dt).rounded()))
        return pressures
    }

    switch part {
    case "weights", "load":
        for mesh in meshes {
            let (scene, index) = try makeScene(mesh: mesh, rule: "averaged")
            let s = try AssemblySimulation(scene, refinement: scene.resolution.rawValue, stepLimit: .infinity)
            let strength = scene.parts[index].fracture?.strength ?? 0
            if part == "weights", let length = s.averagingLength(index) {
                print(String(format: "%.2f mm mesh, l_c %.2f mm: ", mesh, 1e3 * length)
                      + AveragedCracking.audit(mesh: s.body(index).mesh, length: length, strength: strength))
            }
            if part == "load", let load = s.pocketLoadAudit() {
                print(String(format: "%.2f mm mesh: pocket wall %d nodes, wall length %.4f mm, area %.5f mm², Σ|F| / wall length %.6f, |ΣF| / wall length %.1e (1 Pa gauge)",
                             mesh, load.nodes, 1e3 * load.perimeter, 1e6 * load.area, load.forceSum / load.perimeter, load.net / load.perimeter))
            }
        }
    case "trace":
        for mesh in meshes {
            AveragedCracking.trace = []
            AveragedCracking.tally = (0, 0, 0)
            try run("trace", mesh: mesh, rule: "averaged")
            for line in AveragedCracking.trace ?? [] { print("  " + line) }
            let t = AveragedCracking.tally
            print(String(format: "TRACE %.2f mm: %d faces opened by the averaged stress, %d opened another way; %d face-steps where a face's own stress reached the strength but the averaged rule kept it shut",
                         mesh, t.averaged, t.other, t.heldShut))
            AveragedCracking.trace = nil
        }
    case "seam":
        try seamPull(meshes: list("mesh", ["1", "0.7", "0.5"]).compactMap(Double.init), rules: list("rule", ["face", "averaged"]))
    case "count":
        for mesh in meshes { for rule in rules { try run("count", mesh: mesh, rule: rule) } }
    case "replay":
        let reference = value("ref", 2.8)
        let recorded = try run("free gas (reference)", mesh: reference, rule: rules[0], record: true)
        guard recorded.count > 1 else { throw AuditError(message: "no pressure recorded") }
        GasPocket.prescribedPressure = { t in
            if t <= recorded[0].0 { return recorded[0].1 }
            if t >= recorded[recorded.count - 1].0 { return recorded[recorded.count - 1].1 }
            var low = 0, high = recorded.count - 1
            while high - low > 1 { let mid = (low + high) / 2; if recorded[mid].0 <= t { low = mid } else { high = mid } }
            let (t0, p0) = recorded[low], (t1, p1) = recorded[high]
            return p0 + (p1 - p0) * (t - t0) / max(t1 - t0, 1e-30)
        }
        print(String(format: "Replaying the %.2f mm pocket pressure (%d samples, peak %.1f MPa) on every mesh", reference, recorded.count,
                     (recorded.map(\.1).max() ?? 0) / 1e6))
        for mesh in meshes { try run("fixed pressure", mesh: mesh, rule: rules[0]) }
        GasPocket.prescribedPressure = nil
    default:
        throw AuditError(message: "part must be weights, load, trace, seam, count or replay")
    }
}

/// Astra's third check: pull a notched granite bar slowly apart until the crack has crossed it. The crack's energy
/// (fracture dissipation) should be the granite's fracture energy G × the length of fully opened crack, counted once
/// per crack (not once per side), on every mesh. Crack length over the ligament shows how much longer than a straight
/// line the mesh makes the path.
private func seamPull(meshes: [Double], rules: [String]) throws {
    let strength = 8.6e6, energy = 35.0
    // 40 × 10 mm bar, V-notch 2 mm deep at the middle of the top edge: ligament 8 mm.
    let outer: [[Double]] = [[-0.02, -0.005], [0.02, -0.005], [0.02, 0.005], [0.0005, 0.005], [0, 0.003], [-0.0005, 0.005], [-0.02, 0.005]]
    let ligament = 0.008
    for mesh in meshes {
        for rule in rules {
            let document: [String: Any] = [
                "duration": 0.0006, "meshResolution": "x4", "monitor": "Granite bar",
                "parts": [["name": "Granite bar", "shape": "outline", "center": [0, 0], "support": "clampLeft",
                           "outline": ["outer": outer, "meshSize": 1e-3 * mesh],
                           "material": ["young": 5.0e10, "density": 2630, "poisson": 0.25],
                           "fracture": ["strength": strength, "energy": energy],
                           "grip": ["edge": "right", "velocity": [0.2, 0], "ramp": 2e-5]]]
            ]
            var scene = try AssemblyScene.document(try JSONSerialization.data(withJSONObject: document))
            scene.averagedCracking = rule == "averaged" ? true : nil
            let clock = Date()
            var s = try AssemblySimulation(scene, refinement: scene.resolution.rawValue, stepLimit: .infinity)
            var separatedAt: Double?
            while s.step() {
                if separatedAt == nil, s.materialPieces(0).count >= 2 { separatedAt = s.time }
                // Run 100 µs past separation so every face on the crack has fully opened.
                if let t = separatedAt, s.time >= t + 1e-4 { break }
                if s.time >= scene.duration - 1e-12 || Date().timeIntervalSince(clock) > 3600 { break }
            }
            let reading = s.fractureReading(0)
            let crack = reading?.crackLength ?? 0
            let dissipated = s.energies.fracture
            print(String(format: "SEAM %.2f mm, %@: %d triangles, %@, %d pieces; crack %.2f mm (%.2f × the 8 mm ligament), %d faces fully open of %d opened; crack energy %.4f J/m = %.3f × G × crack length, %.3f × G × ligament%@",
                         mesh, rule, s.body(0).mesh.elements.count,
                         separatedAt.map { String(format: "split at %.1f µs", 1e6 * $0) } ?? "not split", s.materialPieces(0).count,
                         1e3 * crack, crack / ligament, reading?.failedEdges ?? 0, reading?.insertedEdges ?? 0,
                         dissipated, dissipated / (energy * max(crack, 1e-12)), dissipated / (energy * ligament),
                         s.failure.map { ", STOPPED: " + $0 } ?? ""))
        }
    }
}

private struct AuditError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
