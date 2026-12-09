import Foundation
import simd

/// Realism audit (research/realism-audit/AUDIT_PLAN.md), checks 1 and 4: the parts that need the solver's own
/// insides (one body stepped with the app's integrator and element law; the app's gas grid on its own). Read-only
/// for the solver: nothing here changes how a scene runs. `ImpactCheck --realism-audit` prints and judges the numbers.
package enum RealismAuditKernels {
    package enum WaveKind: String, Sendable { case longitudinal, transverse }

    package struct WaveRun: Sendable {
        package var expectedSpeed = 0.0
        package var measuredSpeed = 0.0
        /// Largest |E - E0| / E0 over the whole run, E = kinetic + elastic.
        package var worstEnergyDrift = 0.0
        /// Signed (E_end - E0) / E0.
        package var finalEnergyDrift = 0.0
        package var traversals = 0.0
        package var steps = 0
        package var dt = 0.0
        package var cellSize = 0.0
        package var startEnergy = 0.0
        package var failure: String?
    }

    /// Check 1: a smooth pulse sent down an undamped elastic strip (unit depth), both ends free (they reflect it).
    /// Every node is held to the pulse's own direction of motion (longitudinal: no sideways motion; transverse: no
    /// lengthwise motion), which is the plane-wave state a strip with periodic sides would keep. The element law and
    /// the time step are the app's own (`BodyStep`, `Simulation.squaredFrequency`, step factor 0.8). The pulse is
    /// timed between two probe columns before it reaches the far end; energy is tracked for `traversals` strip lengths.
    package static func elasticWave(kind: WaveKind, columns: Int, rows: Int, young: Double = 200e9, poisson: Double = 0.3,
                                    density: Double = 7850, length: Double = 1, traversals: Double = 5,
                                    peakStrain: Double = 5e-4) -> WaveRun {
        var run = WaveRun()
        let cell = length / Double(columns)
        let height = cell * Double(rows)
        run.cellSize = cell
        let material = Material(young: young, density: density, poisson: poisson)
        let mu = young / (2 * (1 + poisson))
        let lambda = young * poisson / ((1 + poisson) * (1 - 2 * poisson))
        let speed = kind == .longitudinal ? ((lambda + 2 * mu) / density).squareRoot() : (mu / density).squareRoot()
        run.expectedSpeed = speed
        let mesh = Mesh.rectangle(columns: columns, rows: rows) { u, v in Point(length * u, height * v) }

        // Raised-cosine pulse of full width 0.1 L, centred at 0.2 L, moving towards +x: u(x - c t).
        let width = 0.1 * length, start = 0.2 * length
        let amplitude = peakStrain * width / Double.pi
        func shape(_ s: Double) -> Double { abs(s) >= width / 2 ? 0 : 0.5 * (1 + cos(2 * Double.pi * s / width)) }
        func slope(_ s: Double) -> Double { abs(s) >= width / 2 ? 0 : -Double.pi / width * sin(2 * Double.pi * s / width) }
        var positions: [Point] = []
        var velocities: [Point] = []
        for p in mesh.reference {
            let d = amplitude * shape(p.x - start)
            let v = -speed * amplitude * slope(p.x - start)
            positions.append(kind == .longitudinal ? p + Point(d, 0) : p + Point(0, d))
            velocities.append(kind == .longitudinal ? Point(v, 0) : Point(0, v))
        }
        let body = Body(mesh: mesh, material: material, position: positions, velocity: .zero,
                        velocityPerturbation: velocities)
        var step = BodyStep(body)
        let omegaSquared = Simulation.squaredFrequency(of: body, contact: nil, allowance: 0, springs: [])
        let dt = 0.8 / omegaSquared.squareRoot()
        run.dt = dt

        // Forces at the displaced start, so the first drift uses them.
        step.nextPosition = step.body.position
        guard let first = step.assemble() else { run.failure = "the first force calculation failed"; return run }
        swap(&step.internalForce, &step.nextInternal)
        swap(&step.strain, &step.nextStrain)

        func kinetic(_ b: Body) -> Double {
            var k = 0.0
            for i in b.mass.indices { k += 0.5 * b.mass[i] * simd_length_squared(b.velocity[i]) }
            return k
        }
        let e0 = kinetic(step.body) + first.elastic
        run.startEnergy = e0
        guard e0 > 0 else { run.failure = "the pulse carries no energy"; return run }

        // Probe columns at 0.35 L and 0.65 L: mean displacement of the column's nodes along the pulse direction.
        let probeColumns = [Int((0.35 * Double(columns)).rounded()), Int((0.65 * Double(columns)).rounded())]
        let probeX = probeColumns.map { length * Double($0) / Double(columns) }
        let probeNodes = probeColumns.map { c in (0...rows).map { $0 * (columns + 1) + c } }
        func reading(_ b: Body, _ nodes: [Int]) -> Double {
            var sum = 0.0
            for i in nodes {
                let d = b.position[i] - mesh.reference[i]
                sum += kind == .longitudinal ? d.x : d.y
            }
            return sum / Double(nodes.count)
        }
        // Time the pulse only until its centre is 90% of the way to the far end (no reflection mixed in).
        let window = 0.9 * (length - start) / speed
        var samples: [[(t: Double, u: Double)]] = [[(0, reading(step.body, probeNodes[0]))], [(0, reading(step.body, probeNodes[1]))]]

        let duration = traversals * length / speed
        let total = Int((duration / dt).rounded(.up))
        var time = 0.0
        for _ in 0..<total {
            guard step.drift(dt) else { run.failure = "a position became non-finite at t = \(time) s"; return run }
            for i in step.nextPosition.indices {
                if kind == .longitudinal { step.nextPosition[i].y = mesh.reference[i].y } else { step.nextPosition[i].x = mesh.reference[i].x }
            }
            guard let energy = step.assemble() else { run.failure = "an element inverted at t = \(time) s"; return run }
            guard step.kick(dt) else { run.failure = "a velocity became non-finite at t = \(time) s"; return run }
            for i in step.nextVelocity.indices {
                if kind == .longitudinal { step.nextVelocity[i].y = 0 } else { step.nextVelocity[i].x = 0 }
            }
            step.accept()
            time += dt
            run.steps += 1
            let e = kinetic(step.body) + energy.elastic
            guard e.isFinite else { run.failure = "energy became non-finite at t = \(time) s"; return run }
            run.worstEnergyDrift = max(run.worstEnergyDrift, abs(e - e0) / e0)
            run.finalEnergyDrift = (e - e0) / e0
            if time <= window {
                samples[0].append((time, reading(step.body, probeNodes[0])))
                samples[1].append((time, reading(step.body, probeNodes[1])))
            }
        }
        run.traversals = time * speed / length

        // Peak arrival at each probe, refined by a parabola through the largest sample and its neighbours.
        func peakTime(_ s: [(t: Double, u: Double)]) -> Double? {
            guard s.count >= 3 else { return nil }
            var best = 1
            for i in 1..<(s.count - 1) where s[i].u > s[best].u { best = i }
            guard best > 0 && best < s.count - 1 else { return nil }
            let a = s[best - 1].u, b = s[best].u, c = s[best + 1].u
            let curvature = a - 2 * b + c
            let shift = curvature < 0 ? 0.5 * (a - c) / curvature : 0
            return s[best].t + shift * (s[best + 1].t - s[best].t)
        }
        guard let t1 = peakTime(samples[0]), let t2 = peakTime(samples[1]), t2 > t1 else {
            run.failure = "the pulse peak was not found at both probes"
            return run
        }
        run.measuredSpeed = (probeX[1] - probeX[0]) / (t2 - t1)
        return run
    }

    package struct SodRun: Sendable {
        package var cells = 0
        package var plateauPressure = 0.0, plateauVelocity = 0.0
        package var shockX = 0.0, contactX = 0.0
        package var exactPressure = 0.0, exactVelocity = 0.0, exactShockX = 0.0, exactContactX = 0.0
        package var minDensity = 0.0, minPressure = 0.0
        package var floorClamps = 0, steps = 0
        package var massChange = 0.0
        package var failure: String?
    }

    /// Exact Sod star state (Toro ch. 4), found by bisection: p*, u*, density left and right of the contact, shock speed.
    package static func sodExact(gamma g: Double = 1.4) -> (p: Double, u: Double, rhoL: Double, rhoR: Double, shock: Double) {
        let (rL, pL, rR, pR) = (1.0, 1.0, 0.125, 0.1)
        func f(_ p: Double, _ r: Double, _ pk: Double) -> Double {
            if p > pk {
                let a = 2 / ((g + 1) * r), b = (g - 1) / (g + 1) * pk
                return (p - pk) * (a / (p + b)).squareRoot()
            }
            let c = (g * pk / r).squareRoot()
            return 2 * c / (g - 1) * (pow(p / pk, (g - 1) / (2 * g)) - 1)
        }
        var lo = 1e-8, hi = 10.0
        for _ in 0..<200 {
            let mid = 0.5 * (lo + hi)
            if f(mid, rL, pL) + f(mid, rR, pR) > 0 { hi = mid } else { lo = mid }
        }
        let p = 0.5 * (lo + hi)
        let u = 0.5 * (f(p, rR, pR) - f(p, rL, pL))
        let rhoL = rL * pow(p / pL, 1 / g)
        let ratio = p / pR, k = (g - 1) / (g + 1)
        let rhoR = rR * (ratio + k) / (k * ratio + 1)
        let cR = (g * pR / rR).squareRoot()
        let shock = cR * ((g + 1) / (2 * g) * ratio + (g - 1) / (2 * g)).squareRoot()
        return (p, u, rhoL, rhoR, shock)
    }

    /// Check 4: Sod's shock tube on the app's gas grid (`GasFlowGrid`, the second gas model), unit length, `cells` cells
    /// along it and `rows` rows across (outer edges zero-gradient, so the rows stay alike), diaphragm at 0.5, run to t = 0.2.
    package static func sod(cells: Int, rows: Int = 4) -> SodRun {
        var run = SodRun()
        run.cells = cells
        let g = 1.4, h = 1.0 / Double(cells)
        var grid = GasFlowGrid(nx: cells, ny: rows, h: h, origin: .zero, gamma: g)
        for k in 0..<(cells * rows) {
            let left = grid.centre(k).x < 0.5
            grid.rho[k] = left ? 1 : 0.125
            grid.mx[k] = 0; grid.my[k] = 0; grid.tr[k] = 0
            grid.en[k] = (left ? 1 : 0.1) / (g - 1)
        }
        let massStart = grid.totals().mass
        var t = 0.0
        while t < 0.2 - 1e-14 {
            let dt = min(grid.maxStableDt(), 0.2 - t)
            grid.fluxStep(dt)
            grid.finish()
            t += dt
            run.steps += 1
            if grid.hasNaN() { run.failure = "the gas state became non-finite at t = \(t)"; return run }
            if run.steps > 1_000_000 { run.failure = "too many steps"; return run }
        }
        run.floorClamps = grid.floorClamps
        run.massChange = (grid.totals().mass - massStart) / massStart

        let exact = sodExact(gamma: g)
        run.exactPressure = exact.p
        run.exactVelocity = exact.u
        run.exactShockX = 0.5 + exact.shock * 0.2
        run.exactContactX = 0.5 + exact.u * 0.2

        // One row from the middle (all rows match; the outer edges pass nothing sideways).
        let row = rows / 2
        var x: [Double] = [], rho: [Double] = [], u: [Double] = [], p: [Double] = []
        run.minDensity = .infinity; run.minPressure = .infinity
        for k in 0..<(cells * rows) {
            run.minDensity = min(run.minDensity, grid.rho[k])
            run.minPressure = min(run.minPressure, grid.pressure(k))
        }
        for i in 0..<cells {
            let k = i + cells * row
            x.append(grid.centre(k).x); rho.append(grid.rho[k]); u.append(grid.mx[k] / grid.rho[k]); p.append(grid.pressure(k))
        }
        // Plateau (pressure and velocity are the same on both sides of the contact): 0.52 to 0.83, clear of the
        // rarefaction tail (0.486) and the shock (0.850).
        var sp = 0.0, su = 0.0, n = 0.0
        for i in 0..<cells where x[i] > 0.52 && x[i] < 0.83 { sp += p[i]; su += u[i]; n += 1 }
        run.plateauPressure = n > 0 ? sp / n : 0
        run.plateauVelocity = n > 0 ? su / n : 0

        func crossing(_ level: Double, from: Int, to: Int, step: Int) -> Double? {
            var i = from
            while i != to && i + step >= 0 && i + step < cells {
                let a = rho[i] - level, b = rho[i + step] - level
                if a == 0 { return x[i] }
                if (a < 0) != (b < 0) { return x[i] + (x[i + step] - x[i]) * a / (a - b) }
                i += step
            }
            return nil
        }
        // Shock: from the right end inwards, where density first rises past halfway between the two sides of the shock.
        run.shockX = crossing(0.5 * (exact.rhoR + 0.125), from: cells - 1, to: 0, step: -1) ?? .nan
        // Contact: from just past the rarefaction tail rightwards, where density first falls past halfway across it.
        let startIndex = Int(0.55 * Double(cells))
        run.contactX = crossing(0.5 * (exact.rhoL + exact.rhoR), from: startIndex, to: cells - 1, step: 1) ?? .nan
        return run
    }
}
