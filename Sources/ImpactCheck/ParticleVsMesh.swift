import Foundation
import ImpactPhysics
import simd

// Particle (MPM prototype) versus mesh (FEM) on one scene: a 20 mm steel disc striking a free
// 6 × 60 mm copper plate head-on. Time-boxed experiment (2026-12-04), see research/particle-vs-mesh.
// Plane strain, per metre of depth. Heat = modelled plastic dissipation / (density × specific heat),
// the same illustrative rule as IllustrativeHeating; nothing feeds back into the physics.

private let ballDiameter = 0.020
private let plateSize = Point(0.006, 0.060)
private let gap = 0.0005

private func profiles() -> (ball: MaterialProfile, plate: MaterialProfile) { (.structuralSteel, .copperC110) }

private func rise(_ dissipation: Double, _ material: Material) -> Double {
    guard let cp = IllustrativeHeating.specificHeat(material), cp > 0 else { return 0 }
    return dissipation / (material.density * cp)
}

private struct Row {
    var method = "", resolution = "", units = 0, steps = 0
    var simulated = 0.0, wall = 0.0, drift = 0.0, plastic = 0.0, initial = 0.0
    var ballVelocity = 0.0, plateVelocity = 0.0, peakRise = 0.0, peakStrain = 0.0, bulge = 0.0
    var cracks = 0, failure: String?
}

private func line(_ r: Row) -> String {
    String(format: "%@,%@,%d,%d,%.2f,%.3f,%.4f,%.1f,%.4f,%.1f,%.1f,%.2f,%.2f,%.1f,%.1f,%.2f,%d,%@",
           r.method, r.resolution, r.units, r.steps, r.simulated * 1e6, r.wall, r.wall / (r.simulated * 1e6),
           r.wall / r.simulated, 100 * r.drift, r.initial, r.plastic, r.ballVelocity, r.plateVelocity,
           r.peakRise, 100 * r.peakStrain, r.bulge * 1e3, r.cracks, (r.failure ?? "").replacingOccurrences(of: ",", with: ";"))
}

private func write(_ text: String, _ url: URL) { try! text.write(to: url, atomically: true, encoding: .utf8) }

private func runFEM(speed: Double, duration: Double, resolution: AssemblyScene.Resolution, out: URL?) -> Row {
    var row = Row(method: "FEM", resolution: resolution.label)
    let (steel, copper) = profiles()
    var scene = AssemblyScene()
    var ball = AssemblyPart("Steel ball", shape: .round, center: Point(-gap - ballDiameter / 2, 0), size: Point(ballDiameter, ballDiameter))
    steel.apply(to: &ball)
    ball.velocity = Point(speed, 0)
    var plate = AssemblyPart("Copper plate", center: Point(plateSize.x / 2, 0), size: plateSize)
    copper.apply(to: &plate)
    // Copper has no sourced toughness in the Library, and the workshop refuses the fraction-of-E model on a
    // metal profile, so the plate cannot crack in the app today. Left off here to match the app.
    scene.parts = [ball, plate]
    scene.duration = duration
    scene.meshResolution = resolution
    let started = ProcessInfo.processInfo.systemUptime
    do {
        var run = try AssemblyRun(scene)
        run.measureWork(parallelFEM: true)
        var replay = AssemblyReplay(run)
        while run.step(recording: &replay) { row.steps += 1 }
        replay.finish(run)
        row.wall = ProcessInfo.processInfo.systemUptime - started
        row.failure = run.simulation.failure
        let frames = replay.frames
        let first = frames[0], last = frames.last!
        row.simulated = last.time
        row.units = first.bodies.map { $0.body.mesh.elements.count }.reduce(0, +)
        row.initial = first.energies.total
        row.drift = frames.map { abs($0.energies.total - first.energies.total) / first.energies.total }.max()!
        row.plastic = last.energies.plastic
        func meanVX(_ b: Body) -> Double { b.velocity.map(\.x).reduce(0, +) / Double(b.velocity.count) }
        row.ballVelocity = meanVX(last.bodies[0].body)
        row.plateVelocity = meanVX(last.bodies[1].body)
        row.bulge = (last.bodies[1].body.position.map(\.x).max() ?? 0) - plateSize.x
        row.cracks = last.bodies[1].cracks.filter(\.failed).count
        for (k, item) in last.bodies.enumerated() {
            let m = k == 0 ? steel.material : copper.material
            row.peakRise = max(row.peakRise, item.dissipation.map { rise($0, m) }.max() ?? 0)
            row.peakStrain = max(row.peakStrain, item.plasticStrain.max() ?? 0)
        }
        if let out {
            try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            var tri = "body,a,b,c\n"
            for (k, item) in first.bodies.enumerated() { for e in item.body.mesh.elements { tri += "\(k),\(e.a),\(e.b),\(e.c)\n" } }
            write(tri, out.appendingPathComponent("triangles.csv"))
            for (f, frame) in frames.enumerated() {
                var nodes = "body,x,y\n", heat = "body,element,rise_K,plastic_strain\n", cracks = "body,x1,y1,x2,y2,failed\n"
                for (k, item) in frame.bodies.enumerated() {
                    let m = k == 0 ? steel.material : copper.material
                    for p in item.body.position { nodes += String(format: "%d,%.7g,%.7g\n", k, p.x, p.y) }
                    for (i, _) in item.body.mesh.elements.enumerated() {
                        let d = i < item.dissipation.count ? item.dissipation[i] : 0
                        let s = i < item.plasticStrain.count ? item.plasticStrain[i] : 0
                        heat += String(format: "%d,%d,%.4g,%.4g\n", k, i, rise(d, m), s)
                    }
                    for c in item.cracks where c.damage > 0 {
                        let a = item.body.position[c.first.a], b = item.body.position[c.first.b]
                        cracks += String(format: "%d,%.7g,%.7g,%.7g,%.7g,%d\n", k, a.x, a.y, b.x, b.y, c.failed ? 1 : 0)
                    }
                }
                let stem = String(format: "frame%03d_t%.2fus", f, frame.time * 1e6)
                write(nodes, out.appendingPathComponent(stem + "_nodes.csv"))
                write(heat, out.appendingPathComponent(stem + "_heat.csv"))
                write(cracks, out.appendingPathComponent(stem + "_cracks.csv"))
            }
        }
    } catch { row.failure = error.localizedDescription + " " + scene.issues().joined(separator: " ") }
    return row
}

private func runMPM(speed: Double, duration: Double, spacing: Double, parallel: Bool, out: URL?) -> Row {
    var row = Row(method: parallel ? "MPM-threads" : "MPM", resolution: String(format: "dx %.2g mm", spacing * 1e3))
    let (steel, copper) = profiles()
    var mpm = MPMSimulation(spacing: spacing, domainMin: Point(-0.035, -0.075), domainMax: Point(0.07, 0.075))
    mpm.parallelGridToParticle = parallel
    // MPM bodies on one grid interact as soon as they share grid cells, so start them a cell and a half apart.
    let start = -1.5 * spacing - ballDiameter / 2
    mpm.addDisc(center: Point(start, 0), diameter: ballDiameter, velocity: Point(speed, 0), material: steel.material, table: steel.hardening)
    mpm.addBlock(center: Point(plateSize.x / 2, 0), size: plateSize, velocity: .zero, material: copper.material, table: copper.hardening)
    row.units = mpm.particles.count
    row.initial = mpm.ledger().total
    let frameEvery = duration / 80
    var nextFrame = 0.0, frame = 0
    let mats = [steel.material, copper.material]
    if let out { try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true) }
    func dump() {
        guard let out else { return }
        var text = "body,x,y,vx,vy,rise_K,plastic_strain,stretch,dir_x,dir_y\n"
        for p in mpm.particles {
            let F = p.deformationGradient
            let C = F.transpose * F
            // Largest eigenvalue of the symmetric 2×2 C and its eigenvector.
            let a = C.columns.0.x, b = C.columns.1.x, d = C.columns.1.y
            let mean = (a + d) / 2, r = (((a - d) / 2) * ((a - d) / 2) + b * b).squareRoot()
            let lambda = mean + r
            var v = abs(b) > 1e-14 ? Point(b, lambda - a) : (a >= d ? Point(1, 0) : Point(0, 1))
            v = F * simd_normalize(v)   // stretched direction in the current configuration
            let n = simd_length(v) > 0 ? simd_normalize(v) : Point(1, 0)
            text += String(format: "%d,%.7g,%.7g,%.4g,%.4g,%.4g,%.4g,%.4g,%.4g,%.4g\n", p.body, p.position.x, p.position.y,
                           p.velocity.x, p.velocity.y, rise(p.plasticDissipation, mats[p.body]), p.equivalentPlasticStrain,
                           lambda.squareRoot(), n.x, n.y)
        }
        write(text, out.appendingPathComponent(String(format: "frame%03d_t%.2fus_particles.csv", frame, mpm.time * 1e6)))
        frame += 1
    }
    let started = ProcessInfo.processInfo.systemUptime
    var dumpSeconds = 0.0
    var dt = mpm.stableStep
    while mpm.time < duration {
        if mpm.time >= nextFrame - 1e-12 {
            let t0 = ProcessInfo.processInfo.systemUptime
            dump(); nextFrame += frameEvery
            dumpSeconds += ProcessInfo.processInfo.systemUptime - t0
        }
        if mpm.steps % 20 == 0 { dt = mpm.stableStep }
        guard mpm.step(min(dt, duration - mpm.time)) else { break }
        if mpm.steps % 100 == 0 { row.drift = max(row.drift, abs(mpm.ledger().total - row.initial) / row.initial) }
    }
    dump()
    row.wall = ProcessInfo.processInfo.systemUptime - started - dumpSeconds
    row.failure = mpm.failure
    row.steps = mpm.steps
    row.simulated = mpm.time
    let l = mpm.ledger()
    row.drift = max(row.drift, abs(l.total - row.initial) / row.initial)
    row.plastic = l.plastic
    row.ballVelocity = mpm.centerVelocity(body: 0).x
    row.plateVelocity = mpm.centerVelocity(body: 1).x
    row.bulge = mpm.extent(body: 1).max.x - plateSize.x
    for p in mpm.particles {
        row.peakRise = max(row.peakRise, rise(p.plasticDissipation, mats[p.body]))
        row.peakStrain = max(row.peakStrain, p.equivalentPlasticStrain)
    }
    return row
}

/// Usage: --particle-vs-mesh SPEED DURATION_US fem|mpm|mpmpar LEVEL_OR_MM [OUTPUT_DIR]
/// One run per call, so each heavy run can be bounded by `timeout` on its own.
func particleVsMesh(_ args: [String]) {
    let speed = Double(args[0])!, duration = Double(args[1])! / 1e6
    let out = args.count > 4 ? URL(fileURLWithPath: args[4]) : nil
    let row: Row
    switch args[2] {
    case "fem": row = runFEM(speed: speed, duration: duration, resolution: AssemblyScene.Resolution(rawValue: Int(args[3])!)!, out: out)
    default: row = runMPM(speed: speed, duration: duration, spacing: Double(args[3])! / 1e3, parallel: args[2] == "mpmpar", out: out)
    }
    print("method,resolution,units,steps,sim_us,wall_s,wall_s_per_sim_us,slowmo_factor,energy_err_pct,initial_J_per_m,plastic_J_per_m,ball_vx,plate_vx,peak_rise_K,peak_plastic_strain_pct,plate_bulge_mm,failed_crack_faces,failure")
    print(String(format: "%.0f,", speed) + line(row))
}
