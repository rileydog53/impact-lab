import Foundation
import ImpactPhysics
import simd

/// `--averaged-cracking [example=block|can|tank|plate] [mesh=2.8,2,1.4] [gas=uniform,flow,channels] [mu=µPa s] [rule=face,averaged] [until=80] [lc=1] [spacing=1] [every=10] [timeout=s]`:
/// does the piece count stop following the mesh when cracks open on stress averaged over a fixed distance
/// (`AveragedCracking`, Giry, Dufour and Mazars 2011) instead of the stress at each face alone?
///
/// Runs the granite block with a buried charge (`VesselExample.blockSplit`, or another vessel example: the metal ones
/// crack only by tearing, so for them the switch should change nothing) for each mesh size (mm), gas model and
/// rule, up to `until` µs, and prints pieces (all, and large ones: ≥ 1% of the block), total crack length, kinetic
/// energy, the energy-book error and the run time, every `every` µs. `lc` multiplies the averaging length (sensitivity
/// only). Numbers are reported, not asserted: a settled trend means the numbers stop depending on the mesh, not that
/// they match real granite.
func averagedCrackingCheck(arguments: [String]) throws {
    func list(_ key: String, _ fallback: [String]) -> [String] {
        arguments.first { $0.hasPrefix(key + "=") }.map { $0.dropFirst(key.count + 1).split(separator: ",").map(String.init) } ?? fallback
    }
    func value(_ key: String, _ fallback: Double) -> Double { list(key, []).first.flatMap(Double.init) ?? fallback }
    let examples: [String: VesselExample] = ["block": .blockSplit, "can": .canBurst, "tank": .tankBurst, "plate": .platePunch]
    let exampleName = list("example", ["block"]).first ?? "block"
    guard let example = examples[exampleName] else { throw ExampleError(message: "example must be one of \(examples.keys.sorted())") }
    let meshes = list("mesh", ["2.8", "2", "1.4"]).compactMap(Double.init)
    let gases = list("gas", ["uniform", "flow"])
    let rules = list("rule", ["face", "averaged"])
    let until = 1e-6 * value("until", 80)
    let every = 1e-6 * value("every", 10)
    let timeout = value("timeout", 7200)
    AveragedCracking.lengthFactor = value("lc", 1)
    AveragedCracking.spacing = value("spacing", 1)
    setvbuf(stdout, nil, _IOLBF, 0)
    print("Averaged-stress cracking check: \(example.rawValue), meshes \(meshes) mm, gas \(gases), rules \(rules), to \(1e6 * until) µs")
    for mesh in meshes {
        for gas in gases {
            for rule in rules {
                var scene = try example.scene(uniformGas: gas == "uniform")
                scene.parts[0].outline!.meshSize = 1e-3 * mesh
                if gas == "flow" || gas == "channels", scene.parts[0].gasPocket != nil {
                    var flow = GasFlow()
                    // "channels": flowing gas with gas in thin cracks (CrackChannel); `mu` fixes its viscosity (bracket runs).
                    if gas == "channels" { flow.crackChannels = true; flow.crackViscosity = list("mu", []).first.flatMap(Double.init).map { 1e-6 * $0 } }
                    scene.parts[0].gasPocket!.flow = flow
                }
                scene.averagedCracking = rule == "averaged" ? true : nil
                scene.duration = max(scene.duration, until)
                let clock = Date()
                var s = try AssemblySimulation(scene, refinement: scene.resolution.rawValue, stepLimit: .infinity)
                let label = String(format: "%.1f mm, %@ gas, %@", mesh, gas, rule == "averaged" ? "averaged stress" : "stress at the face")
                let triangles = s.body(0).mesh.elements.count
                var extra = ""
                if rule == "averaged", let length = s.averagingLength(0) {
                    extra = String(format: ", l_c %.2f mm", 1e3 * length)
                }
                print("\(label): \(triangles) triangles\(extra)")
                var books = 0.0
                var next = every
                func line() {
                    let pieces = s.materialPieces(0)
                    let total = pieces.reduce(0) { $0 + $1.mass }
                    let large = pieces.filter { $0.mass >= 0.01 * total }.count
                    let reading = s.fractureReading(0)
                    let e = s.energies
                    let pocket = s.gasPocketReadings.first
                    print(String(format: "  %6.1f µs: %4d pieces (%2d large), cracks %7.1f mm, kinetic %7.1f J/m, fracture %6.2f J/m, pocket %5.1f MPa, books %.1e, %6.0f s",
                                 1e6 * s.time, pieces.count, large, 1e3 * (reading?.crackLength ?? 0), e.kinetic, e.fracture,
                                 (pocket?.pressure ?? 0) / 1e6, books, Date().timeIntervalSince(clock)))
                }
                var stopped: String?
                while s.step() {
                    let e = s.energies
                    books = max(books, abs(e.total - s.initialEnergy) / (s.initialEnergy + e.pocketReleased))
                    if s.time >= next - 1e-12 { line(); next += every }
                    if s.time >= until - 1e-12 { break }
                    if Date().timeIntervalSince(clock) > timeout { stopped = String(format: "time limit at %.1f µs", 1e6 * s.time); break }
                }
                if let failure = s.failure { stopped = "STOPPED: \(failure)" }
                if s.time < next - every + 1e-12 { line() }
                if let breach = s.gasPocketReadings.first?.breachTime { print(String(format: "  wall torn at %.1f µs", 1e6 * breach)) }
                if let stopped { print("  " + stopped) }
                if gas != "uniform", let d = s.gasFlowDiagnostics(0) { print("  " + d) }
                print(String(format: "RESULT %@ pieces %d time %.1f s", label, s.materialPieces(0).count, Date().timeIntervalSince(clock)))
            }
        }
    }
}

private struct ExampleError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
