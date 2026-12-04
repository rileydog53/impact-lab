import Foundation
import ImpactPhysics
import simd

// Checks the everyday lab examples built from Library materials (docs/lab-examples-real): the app's embedded
// copies match the files, each scene round-trips and runs to the end, and the number each description quotes
// is measured here. NUMERICAL VERIFICATION of the solver against closed-form beam theory and energy balances;
// not physical validation of the rubber's real behaviour (the Library marks its stiffness low confidence).

private func trough(_ series: [(t: Double, v: Double)]) -> (mean: Double, end: Double, lo: Double, hi: Double) {
    var last = series.count - 1
    for i in stride(from: series.count - 2, to: 1, by: -1) where series[i].v <= series[i - 1].v && series[i].v < series[i + 1].v { last = i; break }
    var integral = 0.0
    for i in 1...last { integral += 0.5 * (series[i].v + series[i - 1].v) * (series[i].t - series[i - 1].t) }
    let values = series.prefix(last + 1).map(\.v)
    return (integral / series[last].t, series[last].t, values.min()!, values.max()!)
}

func realLabExamplesCheck() throws {
    let directory = "docs/lab-examples-real"
    let g = AssemblyScene.standardGravity
    setvbuf(stdout, nil, _IOLBF, 0)
    let all = try FileManager.default.contentsOfDirectory(atPath: directory).filter { $0.hasSuffix(".json") }.sorted()
    // Optional word after the flag runs only the matching file(s) while developing, e.g. --real-lab-examples strip.
    let only = CommandLine.arguments.drop { $0 != "--real-lab-examples" }.dropFirst().first
    let files = all.filter { only == nil || $0.contains(only!) }
    require(Set(all) == Set(RealLabExample.allCases.map(\.fileName)), "docs/lab-examples-real and RealLabExample list different files")
    for file in files {
        let scene = try AssemblyScene.open(URL(fileURLWithPath: directory + "/" + file))
        let embedded = RealLabExample.allCases.first { $0.fileName == file }!
        require((try String(contentsOfFile: directory + "/" + file, encoding: .utf8)).trimmingCharacters(in: .newlines) == embedded.json,
                "\(file) differs from the copy built into the app (Sources/ImpactPhysics/RealLabExamples.swift)")
        require(try embedded.scene().parts.map(\.name) == scene.parts.map(\.name), "\(file): embedded scene differs")
        require(!embedded.description.isEmpty, "\(file): description missing")
        require(embedded.json.components(separatedBy: "\"profile\"").count - 1 == scene.parts.count, "\(file): every body must name a Library material profile")
        let saved = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("roundtrip-real-" + file)
        try scene.save(to: saved)
        require(try AssemblyScene.open(saved) == scene, "\(file): saved scene does not reopen identically")
        try? FileManager.default.removeItem(at: saved)

        var simulation = try AssemblySimulation(scene)
        require(simulation.initialIssue == nil, "\(file): \(simulation.initialIssue ?? "")")
        let estimate = RunCostEstimate(simulation)
        let start = ProcessInfo.processInfo.systemUptime
        let supported = scene.parts.indices.filter { scene.parts[$0].support != nil }
        let free = scene.parts.indices.filter { scene.parts[$0].support == nil }
        let m0 = free.map { simulation.body($0).totalMass }
        var reactions: [Double] = [], drift = 0.0, steps = 0, peakSpeed = 0.0
        var series: [(t: Double, v: Double)] = []
        var y0 = 0.0, landingKE = 0.0, landingDrop = 0.0, landingY = 0.0, minY = Double.infinity, maxYAfter = -Double.infinity, landed = false
        var tipNodes: [Int] = [], mid: [Int] = [], ends: [Int] = []
        y0 = simulation.body(free.first ?? 0).centerOfMass.y
        let yStart = free.map { simulation.body($0).centerOfMass.y }
        var unloadedY: [(t: Double, v: Double)] = []
        var ballY: [(t: Double, v: Double)] = []
        while simulation.step() {
            steps += 1
            let t = simulation.time
            if steps % 20 == 0 {
                reactions.append(supported.reduce(0) { $0 + simulation.supportReaction($1).y })
                drift = max(drift, abs(simulation.energies.total - simulation.initialEnergy))
            }
            if steps % 10 == 0 {
                let body = simulation.body(0)
                switch file {
                case "rubber-strip-sag.json":
                    if tipNodes.isEmpty {
                        let right = body.mesh.reference.map(\.x).max()!
                        tipNodes = body.mesh.reference.indices.filter { abs(body.mesh.reference[$0].x - right) < 1e-9 }
                    }
                    series.append((t, -tipNodes.reduce(0) { $0 + body.position[$1].y - body.mesh.reference[$1].y } / Double(tipNodes.count)))
                case "rubber-bar-three-point-bend.json":
                    if mid.isEmpty { (mid, ends) = bendNodes(body, span: 0.26, h: 0.025) }
                    series.append((t, lift(body, ends) - lift(body, mid)))
                case "rubber-ball-drop.json":
                    let y = simulation.body(1).centerOfMass.y
                    if !landed && y0 - y > 0.039 && t > 0 { landed = true }
                    if !landed {
                        landingY = y; landingDrop = y0 - y
                        landingKE = simulation.energies.kinetic
                        // kinetic energy of the ball just before it touches (the bench is fixed, so all of it is the ball's)
                    }
                    ballY.append((t, y))
                case "hanging-rubber-blocks.json":
                    unloadedY.append((t, yStart[0] - simulation.body(1).centerOfMass.y))
                    peakSpeed = max(peakSpeed, simd_length(simulation.body(2).centerVelocity))
                default: break
                }
            }
        }
        require(simulation.failure == nil && simulation.time >= scene.duration, "\(file): \(simulation.failure ?? "ended early")")
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        let moving = scene.parts.indices.filter { scene.parts[$0].support?.isFixture != true }
        let weight = moving.reduce(0) { $0 + simulation.body($1).totalMass } * g
        let late = reactions.suffix(reactions.count / 2)
        let mean = late.reduce(0, +) / Double(max(1, late.count))
        print(String(format: "  %@: %d steps in %.1f s (estimated %@); support reaction %.3f N/m (mean of the second half) vs weight %.3f N/m (%+.2f%%); energy drift %.2e J/m",
                     file, steps, elapsed, RunCostEstimate.duration(estimate.seconds), mean, weight, (mean / weight - 1) * 100, drift))
        _ = m0
        switch file {
        case "rubber-strip-sag.json":
            let p = scene.parts[0].material
            let L = 0.15, h = 0.025, E = p.young, nu = p.poisson, rho = p.density
            let Ep = E / (1 - nu * nu), G = E / (2 * (1 + nu)), kappa = 5.0 / 6, w = rho * g * h, I = h * h * h / 12
            let bending = w * pow(L, 4) / (8 * Ep * I), shear = w * L * L / (2 * kappa * G * h)
            let r = trough(series)
            print(String(format: "    tip sag, time average to %.3f s: %.4f mm; Timoshenko plane strain %.4f mm (bending %.4f + shear %.4f); error %+.2f%%; tip swings %.4f to %.4f mm; E %.3g Pa, nu %.2f, rho %.0f",
                         r.end, r.mean * 1000, (bending + shear) * 1000, bending * 1000, shear * 1000, (r.mean / (bending + shear) - 1) * 100, r.lo * 1000, r.hi * 1000, E, nu, rho))
        case "rubber-bar-three-point-bend.json":
            let r = trough(series)
            print(String(format: "    with the weight: midspan sag swings %.4f to %.4f mm over %.2f s (peak %.4f mm)", r.lo * 1000, r.hi * 1000, scene.duration, series.map(\.v).max()! * 1000))
            // Same bar and rollers without the weight, run twice as long as one swing, for the self-weight prediction.
            var alone = scene
            alone.parts.removeAll { $0.name == "Weight" }
            alone.duration = 0.15
            var sim = try AssemblySimulation(alone)
            var s2: [(t: Double, v: Double)] = []
            var n = 0
            var mids: [Int] = [], en: [Int] = []
            while sim.step() {
                n += 1
                if n % 10 == 0 {
                    let b = sim.body(0)
                    if mids.isEmpty { (mids, en) = bendNodes(b, span: 0.26, h: 0.025) }
                    s2.append((sim.time, lift(b, en) - lift(b, mids)))
                }
            }
            let p = scene.parts[0].material
            let span = 0.26, total = 0.30, h = 0.025, a = (total - span) / 2
            let Ep = p.young / (1 - p.poisson * p.poisson), I = h * h * h / 12, w = p.density * g * h
            let analytic = w * span * span * (5 * span * span - 24 * a * a) / (384 * Ep * I)
            let r2 = trough(s2)
            print(String(format: "    bar alone (weight removed, 0.15 s): mean midspan sag to %.3f s %.4f mm vs beam theory (plane strain) %.4f mm, error %+.2f%%",
                         r2.end, r2.mean * 1000, analytic * 1000, (r2.mean / analytic - 1) * 100))
        case "rubber-ball-drop.json":
            let ball = simulation.body(1)
            let m = ball.totalMass
            let ke = landingKE, pe = m * g * landingDrop
            let fallTime = (2 * 0.04 / g).squareRoot()
            let low = ballY.min { $0.v < $1.v }!
            minY = low.v
            maxYAfter = ballY.filter { $0.t > low.t }.map(\.v).max()!
            print(String(format: "    before landing (fallen %.3f mm): kinetic energy %.5f J/m vs m·g·drop %.5f J/m (%+.3f%%); first bounce: lowest centre %.2f mm (rest height 20 mm) at %.1f ms, then rebounds to centre height %.2f mm (released at %.1f mm, so %.0f%% of the drop height recovered)",
                         landingDrop * 1000, ke, pe, (ke / pe - 1) * 100, minY * 1000, low.t * 1000, maxYAfter * 1000, y0 * 1000, (maxYAfter - 0.02) / (y0 - 0.02) * 100))
            print(String(format: "    fall time to first touch about %.1f ms", fallTime * 1000))
            _ = landingY
        case "hanging-rubber-blocks.json":
            let m = simulation.body(1).totalMass
            let k = 2000.0
            let eq = m * g / k
            let r = unloadedY.map(\.v)
            var cross: [Double] = []
            for i in 1..<unloadedY.count where unloadedY[i - 1].v < eq && unloadedY[i].v >= eq {
                let f = (eq - unloadedY[i - 1].v) / (unloadedY[i].v - unloadedY[i - 1].v)
                cross.append(unloadedY[i - 1].t + f * (unloadedY[i].t - unloadedY[i - 1].t))
            }
            let period = cross.count >= 2 ? (cross.last! - cross.first!) / Double(cross.count - 1) : .nan
            print(String(format: "    block mass %.4f kg/m; m·g/k = %.4f mm (preload in file 7.2962 mm); unloaded block drops %.3f to %.3f mm (centre of those %.3f); spring-only period %.1f ms vs 2π√(m/k) %.1f ms; preloaded block peak speed %.2e m/s",
                         m, eq * 1000, (r.min()!) * 1000, r.max()! * 1000, (r.min()! + r.max()!) / 2 * 1000, period * 1000, 2 * Double.pi * (m / k).squareRoot() * 1000, peakSpeed))
            require(peakSpeed < 1e-3, "preloaded hanging block should start in equilibrium")
        default: break
        }
    }
    print("Real-material lab examples match their embedded copies, load, run to completion and report.")
}

private func lift(_ body: Body, _ nodes: [Int]) -> Double {
    nodes.reduce(0) { $0 + body.position[$1].y - body.mesh.reference[$1].y } / Double(nodes.count)
}

private func bendNodes(_ body: Body, span: Double, h: Double) -> (mid: [Int], ends: [Int]) {
    let ref = body.mesh.reference
    let midX = ref.map { abs($0.x) }.min()!
    let mid = ref.indices.filter { abs(abs(ref[$0].x) - midX) < 1e-9 && ref[$0].y < -h / 2 + 1e-9 }
    let near = ref.map { abs(abs($0.x) - span / 2) }.min()!
    let ends = ref.indices.filter { abs(abs(abs(ref[$0].x) - span / 2) - near) < 1e-9 && ref[$0].y < -h / 2 + 1e-9 }
    return (mid, ends)
}
