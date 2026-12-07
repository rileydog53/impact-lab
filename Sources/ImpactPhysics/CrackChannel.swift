import Foundation
import simd

/// Gas inside thin cracks ("crack channels"). EXPERIMENTAL, off by default (`GasFlow.crackChannels`).
///
/// A crack narrower than six gas cells is bridged on the gas grid (its gap counts as solid; see GasFlowState). Without
/// this switch gas only jumps such a crack from mouth to mouth by the orifice formula, and no gas pressure acts on its
/// faces. With it, each bridged crack becomes a one-line gas model, one piece of gas per fully broken face:
/// - Along the crack, gas moves by the lubrication (cubic) law, mass flow per metre of depth
///   rho * w^3 / (12 mu) * dp/ds (Garagash and Detournay 2000, eq. 2, written for a liquid; for a gas the mass flow is
///   rho q, and with the mean density of two neighbours this is the exact isothermal slot result). No link passes more
///   than the orifice formula through its narrower gap would (the inertial limit), with the papers' discharge
///   coefficient (GasFlow.dischargeCoefficient).
/// - The gas front cannot run ahead of u + 2c/(gamma - 1), the speed of gas expanding into vacuum (Puscas et al. 2015,
///   section 3.2, eq. 15): a face beyond the front holds no gas and feels no gas pressure (the dry tip of Garagash and
///   Detournay 2000). Gas only enters fully broken faces (no cohesive bond left), and none enters a face narrower than
///   `shutWidth` (an app guess: below 0.1 µm even 60 MPa fills a 1 mm face at well under 1 m/s by the cubic law).
/// - Each face's gas pushes its two crack faces apart (GasFlowState holds that force on the face's four nodes, as it
///   does for grid wall pieces), and loses exactly the work that force does.
/// - At its mouths a crack swaps gas with the grid next to it: the same cubic law over the half face, held to the
///   orifice formula.
/// Viscosity: `viscosity(_:)`, nitrogen as a stand-in for the pocket gas (the app treats pocket gas and outside air as
/// one kind of gas).
///
/// Each step is implicit in pressure (backward Euler, one small sparse solve per crack), so thin hot gaps do not force
/// tiny time steps; mass is moved exactly, and energy rides with the mass as the donor's enthalpy, so the books close.
package struct CrackChannel {
    /// One piece of crack gas: one fully broken face.
    package struct Face: Sendable {
        /// Face length and normal opening (m).
        package var length: Double
        package var width: Double
        /// Gas mass, internal energy and pocket-gas (tracer) mass, per metre of depth.
        package var mass = 0.0
        package var energy = 0.0
        package var tracer = 0.0
        /// Share of the face length the gas front has crossed (0...1).
        package var wet = 0.0
        /// Front speed this face's gas came in with: u + 2c/(gamma - 1) of the grid gas at the mouth it came from (m/s).
        /// Passed on from face to face, so gas that warmed while filling a gap does not run ahead of its source.
        package var frontSpeed = 0.0
        package init(length: Double, width: Double) { self.length = length; self.width = width }
        package var shut: Bool { !(width >= CrackChannel.shutWidth) || !(length > 0) }
        package var volume: Double { width * length * wet }
    }

    /// Two faces that share a node, and the distance between their middles.
    package struct Link: Sendable {
        package let a: Int, b: Int
        package let distance: Double
        package init(a: Int, b: Int, distance: Double) { self.a = a; self.b = b; self.distance = distance }
    }

    /// The grid's gas next to a mouth: pressure, density, speed, stagnation enthalpy per kg, and how much gas the
    /// cells there hold (kg/m).
    package struct MouthGas {
        package var pressure: Double
        package var density: Double
        package var speed: Double
        package var enthalpy: Double
        package var mass: Double
        package init(pressure: Double, density: Double, speed: Double, enthalpy: Double, mass: Double) {
            self.pressure = pressure; self.density = density; self.speed = speed; self.enthalpy = enthalpy; self.mass = mass
        }
    }

    /// Faces narrower than this take no gas and pass none (m). App guess, see above.
    package static let shutWidth = 1e-7

    // MARK: viscosity

    /// Dilute-gas viscosity of nitrogen (Pa s), used for the pocket gas.
    /// - 70 to 3,000 K: Xiao et al., as given in Huber, Perkins and Lemmon 2024 (Int. J. Thermophys. 45:146, Eq. 3 and
    ///   Table 3; 0.4% at k = 2). 17.83 µPa s at 300 K, 65.7 at 2,000 K, 86.2 at 3,000 K.
    /// - 3,000 to 5,000 K: Svehla 1995 (NASA TM-4647, Table III, N2, 1,000 to 5,000 K interval; 87.3 µPa s at
    ///   3,000 K, 1.3% above Xiao there). Held at the end values outside 70 to 5,000 K.
    /// The burnt-powder mix is not sourced; its likely range is about 62 to 98 µPa s at 2,000 to 3,000 K (Svehla 1962
    /// and 1995 for CO, CO2, H2O, N2), which `GasFlow.crackViscosity` can set for a bracket run.
    package static func viscosity(_ temperature: Double) -> Double {
        let t = min(max(temperature.isFinite ? temperature : 293.15, 70), 5000)
        if t <= 3000 {
            let a = [0.7734578, -0.09310761, 0.02716958, 0.006175553, -0.007201594, 0.002094372, 0.0001922676,
                     -0.0003454323, 0.0001051771, -0.00001126739]
            let x = log(t / 298.15)
            var s = 0.0, xi = 1.0
            for c in a { xi *= x; s += c * xi }
            return 17.7494e-6 * exp(s)
        }
        let lnEta = 0.87395209 * log(t) + 561.52222 / t - 173948.09 / (t * t) - 0.39335958
        return 1e-7 * exp(lnEta)   // Svehla gives micropoise
    }

    // MARK: slot (orifice) flow

    /// Orifice formula through a plane slot of the given width (kg/(m s)), from gas at rest at (p, rho) to `downPressure`,
    /// with the papers' discharge coefficient. 0 when there is no flow that way.
    package static func slotFlow(width: Double, upPressure p0: Double, upDensity rho0: Double, downPressure: Double, gamma g: Double) -> Double {
        guard width > 0, p0 > 0, rho0 > 0, downPressure < p0 else { return 0 }
        let ratio = max(downPressure, 0) / p0
        let critical = pow(2 / (g + 1), g / (g - 1))
        let psi = ratio <= critical
            ? (g * pow(2 / (g + 1), (g + 1) / (g - 1))).squareRoot()
            : (2 * g / (g - 1) * (pow(ratio, 2 / g) - pow(ratio, (g + 1) / g))).squareRoot()
        return GasFlow.dischargeCoefficient(pressureRatio: ratio, gamma: g) * width * (p0 * rho0).squareRoot() * psi
    }

    // MARK: the step

    /// What one advance did, for the books and the diagnostics.
    package struct Stats {
        package var substeps = 0
        package var halvings = 0
        /// Energy added to keep a face's energy from going below zero (J/m); booked by the caller.
        package var clampEnergy = 0.0
        package var massIn = 0.0, massOut = 0.0
    }

    /// Advance the gas in one crack over `time`. `mouths` lists the face of each mouth. `gas(k)` reads the grid's gas
    /// at mouth k now (nil: no gas there); `take(k, m)` removes up to m kg/m from the grid there and returns the mass,
    /// energy and tracer taken; `give(k, m, e, tr)` adds gas to the grid there. Sub-steps are halved while any face would
    /// give away more than half its gas, or a mouth would draw more than a fifth of the gas next to it, in one go.
    package static func advance(_ faces: inout [Face], links: [Link], mouths: [Int], time: Double, gamma g: Double, gasR: Double,
                        viscosity mu: (Double) -> Double,
                        gas: (Int) -> MouthGas?,
                        take: (Int, Double) -> (mass: Double, energy: Double, tracer: Double),
                        give: (Int, Double, Double, Double) -> Void) -> Stats {
        var stats = Stats()
        guard time > 0, !faces.isEmpty else { return stats }
        var neighbours = [[(other: Int, link: Int)]](repeating: [], count: faces.count)
        for (l, k) in links.enumerated() { neighbours[k.a].append((k.b, l)); neighbours[k.b].append((k.a, l)) }
        var t = 0.0, dt = time
        let smallest = time / 4096
        while t < time * (1 - 1e-12) {
            dt = min(dt, time - t)
            let outside = mouths.indices.map { gas($0) }
            let force = dt <= smallest
            guard var trial = subStep(faces, links: links, neighbours: neighbours, mouths: mouths, outside: outside, dt: dt,
                                      gamma: g, gasR: gasR, mu: mu, accept: force) else {
                dt *= 0.5; stats.halvings += 1; continue
            }
            // Swap gas with the grid at the mouths.
            for (k, f) in mouths.enumerated() {
                let want = trial.mouthMass[k]
                if want > 0 {
                    let got = take(k, want)
                    trial.faces[f].mass -= want - got.mass
                    trial.faces[f].energy += got.energy - want * (outside[k]?.enthalpy ?? 0)
                    trial.faces[f].tracer += got.tracer
                    stats.massIn += got.mass
                } else if want < 0 {
                    give(k, -want, -trial.mouthEnergy[k], -trial.mouthTracer[k])
                    stats.massOut -= want
                }
            }
            for i in trial.faces.indices {
                if trial.faces[i].mass < 0 { trial.faces[i].mass = 0 }
                if trial.faces[i].energy < 0 { stats.clampEnergy -= trial.faces[i].energy; trial.faces[i].energy = 0 }
                if trial.faces[i].tracer < 0 { trial.faces[i].tracer = 0 }
                if trial.faces[i].tracer > trial.faces[i].mass { trial.faces[i].tracer = trial.faces[i].mass }
            }
            faces = trial.faces
            stats.substeps += 1
            t += dt
            dt *= 2
        }
        return stats
    }

    private struct Trial {
        var faces: [Face]
        var mouthMass: [Double]     // into the crack positive
        var mouthEnergy: [Double]   // energy that left the crack at each mouth (negative), for give
        var mouthTracer: [Double]
    }

    /// One implicit sub-step. Returns nil if the step is too long (see `advance`), unless `accept`.
    private static func subStep(_ start: [Face], links: [Link], neighbours: [[(other: Int, link: Int)]], mouths: [Int],
                                outside: [MouthGas?], dt: Double, gamma g: Double, gasR: Double, mu: (Double) -> Double,
                                accept: Bool) -> Trial? {
        var faces = start
        let n = faces.count
        let cp = g / (g - 1) * gasR
        func temperature(_ f: Face) -> Double { f.mass > 0 ? (g - 1) * f.energy / (f.mass * gasR) : 0 }
        func pressure(_ f: Face) -> Double { f.mass > 0 && f.volume > 0 ? (g - 1) * f.energy / f.volume : 0 }
        func sound(p: Double, rho: Double) -> Double { rho > 0 && p > 0 ? (g * p / rho).squareRoot() : 0 }
        let full = faces.map { !$0.shut && $0.wet >= 1 && $0.mass > 0 }
        // 1. Gas fronts. A face is fed by a neighbour full of gas or by gas at its mouth; the front moves at
        //    u + 2c/(gamma - 1) of the gas at the mouth it came from (u: that gas's speed), and what is left of this
        //    sub-step's run carries on into the next face, so the front's speed does not depend on the face size.
        var feedT = [Double](repeating: 0, count: n), feedRho = feedT
        var budget = [Double](repeating: -1, count: n)
        var queue: [Int] = []
        func reach(_ i: Int, _ run: Double, _ speed: Double, _ t: Double, _ r: Double) {
            guard !faces[i].shut, run >= 0 else { return }
            faces[i].frontSpeed = max(faces[i].frontSpeed, speed)
            feedT[i] = max(feedT[i], t); feedRho[i] = max(feedRho[i], r)
            var left = run
            if faces[i].wet < 1 {
                let travel = min(run, (1 - faces[i].wet) * faces[i].length)
                faces[i].wet = travel >= (1 - faces[i].wet) * faces[i].length ? 1 : faces[i].wet + travel / faces[i].length
                left = faces[i].wet >= 1 ? run - travel : -1
            }
            if left > budget[i] * (1 + 1e-12) + 1e-15 { budget[i] = left; queue.append(i) }
        }
        for i in 0..<n where full[i] {
            reach(i, start[i].frontSpeed * dt, start[i].frontSpeed, temperature(start[i]), start[i].mass / start[i].volume)
        }
        for (k, f) in mouths.enumerated() {
            guard let o = outside[k], o.pressure > GasFlowGrid.pFloor, o.density > 0 else { continue }
            reach(f, (o.speed + 2 * sound(p: o.pressure, rho: o.density) / (g - 1)) * dt,
                  o.speed + 2 * sound(p: o.pressure, rho: o.density) / (g - 1), o.pressure / (o.density * gasR), o.density)
        }
        var head = 0
        while head < queue.count {
            let i = queue[head]; head += 1
            for (j, _) in neighbours[i] { reach(j, budget[i], faces[i].frontSpeed, feedT[i], feedRho[i]) }
        }
        // 2. Active faces and their storage D = V / (R T) (mass per pressure).
        var index = [Int](repeating: -1, count: n), active: [Int] = []
        for i in 0..<n where !faces[i].shut && faces[i].wet > 0 && (faces[i].mass > 0 || feedT[i] > 0) {
            index[i] = active.count; active.append(i)
        }
        let m = active.count
        var trial = Trial(faces: faces, mouthMass: Array(repeating: 0, count: mouths.count),
                          mouthEnergy: Array(repeating: 0, count: mouths.count), mouthTracer: Array(repeating: 0, count: mouths.count))
        guard m > 0 else { return trial }
        var temp = [Double](repeating: 0, count: m), store = temp, p0 = temp, rho = temp
        for (r, i) in active.enumerated() {
            let f = faces[i]
            temp[r] = f.mass > 0 ? temperature(f) : feedT[i]
            store[r] = f.volume / (gasR * temp[r])
            p0[r] = f.mass / store[r]
            rho[r] = f.mass > 0 ? f.mass / f.volume : feedRho[i]   // an empty face: its feeder's density, for the flow law
        }
        // 3. Conductances (mass flow per pressure difference): cubic law, held to the orifice formula.
        var rows = [[Int: Double]](repeating: [:], count: m)
        var rhs = [Double](repeating: 0, count: m)
        for r in 0..<m { rows[r][r] = store[r]; rhs[r] = store[r] * p0[r] }
        var linkK = [Double](repeating: 0, count: links.count)
        for (l, k) in links.enumerated() {
            let ra = index[k.a], rb = index[k.b]
            guard ra >= 0, rb >= 0, faces[k.a].wet >= 1 || faces[k.b].wet >= 1 else { continue }
            let mean = 0.5 * (rho[ra] + rho[rb])
            guard mean > 0, k.distance > 0 else { continue }
            let wa = faces[k.a].width, wb = faces[k.b].width
            var c = mean / (12 * mu(0.5 * (temp[ra] + temp[rb]))) / (0.5 * k.distance / (wa * wa * wa) + 0.5 * k.distance / (wb * wb * wb))
            let dp = abs(p0[ra] - p0[rb])
            if dp > 0 {
                let (u, d) = p0[ra] > p0[rb] ? (ra, rb) : (rb, ra)
                c = min(c, slotFlow(width: min(wa, wb), upPressure: p0[u], upDensity: rho[u], downPressure: p0[d], gamma: g) / dp)
            }
            guard c > 0, c.isFinite else { continue }
            linkK[l] = c
            rows[ra][ra]! += dt * c; rows[rb][rb]! += dt * c
            rows[ra][rb, default: 0] -= dt * c; rows[rb][ra, default: 0] -= dt * c
        }
        var mouthK = [Double](repeating: 0, count: mouths.count)
        for (k, f) in mouths.enumerated() {
            let r = index[f]
            guard r >= 0, let o = outside[k], o.density > 0, o.pressure > 0 else { continue }
            let mean = 0.5 * (o.density + rho[r])
            let w = faces[f].width, s = 0.5 * faces[f].wet * faces[f].length
            guard s > 0 else { continue }
            var c = mean * w * w * w / (12 * mu(0.5 * (o.pressure / (o.density * gasR) + temp[r])) * s)
            let dp = abs(o.pressure - p0[r])
            if dp > 0 {
                let q = o.pressure > p0[r]
                    ? slotFlow(width: w, upPressure: o.pressure, upDensity: o.density, downPressure: p0[r], gamma: g)
                    : slotFlow(width: w, upPressure: p0[r], upDensity: rho[r], downPressure: o.pressure, gamma: g)
                c = min(c, q / dp)
            }
            guard c > 0, c.isFinite else { continue }
            mouthK[k] = c
            rows[r][r]! += dt * c
            rhs[r] += dt * c * o.pressure
        }
        // 4. Solve for the new pressures.
        guard let p1 = solve(rows, rhs) else { return accept ? trial : nil }
        // 5. Move the gas: link flows carry the donor's enthalpy and tracer share.
        var dm = [Double](repeating: 0, count: n), de = dm, dtr = dm, out = dm, gain = dm
        for (l, k) in links.enumerated() where linkK[l] > 0 {
            let ra = index[k.a], rb = index[k.b]
            let flow = dt * linkK[l] * (p1[ra] - p1[rb])   // a to b
            let (from, to, q) = flow >= 0 ? (k.a, k.b, flow) : (k.b, k.a, -flow)
            let src = faces[from]
            let h = src.mass > 0 ? cp * temperature(src) : cp * feedT[from]
            let share = src.mass > 0 ? src.tracer / src.mass : 0
            dm[from] -= q; dm[to] += q
            de[from] -= q * h; de[to] += q * h
            dtr[from] -= q * share; dtr[to] += q * share
            out[from] += q; gain[to] += q
        }
        for (k, f) in mouths.enumerated() where mouthK[k] > 0 {
            let r = index[f]
            let q = dt * mouthK[k] * (outside[k]!.pressure - p1[r])
            trial.mouthMass[k] = q
            if q >= 0 {
                dm[f] += q; de[f] += q * outside[k]!.enthalpy; gain[f] += q
                if q > 0.2 * outside[k]!.mass && !accept { return nil }
            } else {
                let src = faces[f]
                let h = src.mass > 0 ? cp * temperature(src) : 0
                let share = src.mass > 0 ? src.tracer / src.mass : 0
                dm[f] += q; de[f] += q * h; dtr[f] += q * share; out[f] -= q
                trial.mouthEnergy[k] = q * h
                trial.mouthTracer[k] = q * share
            }
        }
        if !accept {
            for i in 0..<n where out[i] > 0.5 * (start[i].mass + gain[i]) + 1e-300 { return nil }
        }
        for i in 0..<n {
            faces[i].mass += dm[i]
            faces[i].energy += de[i]
            faces[i].tracer += dtr[i]
        }
        trial.faces = faces
        return trial
    }

    /// Solve a small symmetric, diagonally dominant sparse system by Gaussian elimination, least-connected unknown first
    /// (no fill on a tree-shaped crack). nil if a pivot is not positive.
    package static func solve(_ input: [[Int: Double]], _ b0: [Double]) -> [Double]? {
        var rows = input, b = b0
        let n = rows.count
        var done = [Bool](repeating: false, count: n)
        var order: [Int] = [], saved: [[Int: Double]] = []
        saved.reserveCapacity(n)
        for _ in 0..<n {
            var k = -1, best = Int.max
            for i in 0..<n where !done[i] && rows[i].count < best { best = rows[i].count; k = i }
            let pivot = rows[k][k] ?? 0
            guard pivot > 0, pivot.isFinite else { return nil }
            done[k] = true
            order.append(k)
            saved.append(rows[k])
            for (i, aik) in rows[k] where i != k {
                let f = aik / pivot
                for (j, akj) in rows[k] where j != k { rows[i][j, default: 0] -= f * akj }
                rows[i][k] = nil
                b[i] -= f * b[k]
            }
        }
        var x = [Double](repeating: 0, count: n)
        for s in stride(from: n - 1, through: 0, by: -1) {
            let k = order[s], row = saved[s]
            var v = b[k]
            for (j, a) in row where j != k { v -= a * x[j] }
            x[k] = v / row[k]!
        }
        return x.allSatisfy(\.isFinite) ? x : nil
    }
}
