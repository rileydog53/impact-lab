import Foundation
import ImpactPhysics
import simd

/// `--crack-gas [quick] [runs]`: checks of the gas-in-thin-cracks switch (`GasFlow.crackChannels`, off by default).
/// 1. Slot flow by hand: steady gas through a straight 30 mm slot, 5 and 10 µm wide, from 1.0 to 0.2 MPa air at 300 K,
///    against the isothermal cubic law m = w^3 (p1^2 - p2^2) / (24 mu R T L) (Garagash and Detournay 2000, eq. 2, for a
///    gas at one temperature), within 1%.
/// 2. Gas front lag: a 20 mm blind slot opened at once next to still air at 10 MPa. The gas front never runs ahead of
///    2c/(gamma - 1) (Puscas et al. 2015, eq. 15), and the far end holds no gas until the front gets there.
/// 3. Books: mass and energy of crack gas plus what crossed the mouths are kept exactly; a closed crack keeps its gas.
/// 4. The viscosity used (nitrogen) against the values it was taken from.
/// Numerical checks only.
func crackGasCheck(arguments: [String]) throws {
    setvbuf(stdout, nil, _IOLBF, 0)
    let g = 1.4, R = 8.314462618 / 0.029
    let cp = g / (g - 1) * R

    // 4. Viscosity spot values (µPa s): Xiao (Huber 2024) 17.83 at 300 K, 65.7 / 76.2 / 86.2 at 2000 / 2500 / 3000 K;
    //    Svehla 1995 87.3 at 3000 K (used above 3000 K).
    let spots: [(Double, Double)] = [(300, 17.83), (2000, 65.7), (2500, 76.2), (3000, 86.2), (3000.001, 87.3)]
    var worst = 0.0
    for (t, v) in spots { worst = max(worst, abs(1e6 * CrackChannel.viscosity(t) / v - 1)) }
    let at4000 = 1e6 * CrackChannel.viscosity(4000)
    print(String(format: "4. Viscosity (nitrogen): %.2f µPa s at 300 K, %.1f / %.1f / %.1f at 2000 / 2500 / 3000 K, %.1f just above 3000 K (Svehla 1995), %.1f at 4000 K; worst %.2f%% from the sources' values",
                 1e6 * CrackChannel.viscosity(300), 1e6 * CrackChannel.viscosity(2000), 1e6 * CrackChannel.viscosity(2500),
                 1e6 * CrackChannel.viscosity(3000), 1e6 * CrackChannel.viscosity(3000.001), at4000, 100 * worst))
    require(worst < 0.002, "crack gas viscosity off its sources by \(100 * worst)%")

    // A straight slot of n faces, each `step` long, mouths at face 0 and (optionally) face n - 1.
    func slot(_ n: Int, step: Double, width: Double) -> ([CrackChannel.Face], [CrackChannel.Link]) {
        let faces = (0..<n).map { _ in CrackChannel.Face(length: step, width: width) }
        let links = (0..<(n - 1)).map { CrackChannel.Link(a: $0, b: $0 + 1, distance: step) }
        return (faces, links)
    }
    func reservoir(_ p: Double, _ t: Double) -> CrackChannel.MouthGas {
        CrackChannel.MouthGas(pressure: p, density: p / (R * t), speed: 0, enthalpy: cp * t, mass: 1e9)
    }

    // 1. Slot flow.
    var line1: [String] = []
    for width in [5e-6, 10e-6] {
        let length = 0.03, n = 30, t0 = 300.0, p1 = 1.0e6, p2 = 0.2e6
        var (faces, links) = slot(n, step: length / Double(n), width: width)
        // Start full of gas at the low pressure (the far mouth's gas), front through.
        for i in faces.indices {
            faces[i].wet = 1; faces[i].mass = p2 / (R * t0) * faces[i].volume
            faces[i].energy = faces[i].mass * R * t0 / (g - 1); faces[i].tracer = 0; faces[i].frontSpeed = 1
        }
        let mouths = [0, n - 1]
        let gas = [reservoir(p1, t0), reservoir(p2, t0)]
        let mu = CrackChannel.viscosity(t0)
        let expected = width * width * width * (p1 * p1 - p2 * p2) / (24 * mu * R * t0 * length)
        var outflow = 0.0, last = 0.0
        let dt = 2e-4
        var steady = false
        for k in 0..<4000 {
            outflow = 0
            _ = CrackChannel.advance(&faces, links: links, mouths: mouths, time: dt, gamma: g, gasR: R, viscosity: CrackChannel.viscosity,
                                     gas: { gas[$0] },
                                     take: { _, m in (m, m * cp * t0, m) },
                                     give: { k, m, _, _ in if k == 1 { outflow += m } })
            let rate = outflow / dt
            if k > 50, abs(rate / last - 1) < 1e-7 { steady = true; last = rate; break }
            last = rate
        }
        let error = last / expected - 1
        line1.append(String(format: "%.0f µm: %.4g kg/(m s) against %.4g by hand (%+.3f%%)%@", 1e6 * width, last, expected, 100 * error, steady ? "" : ", NOT steady"))
        require(steady && abs(error) < 0.01, "crack gas slot flow \(1e6 * width) µm off by \(100 * error)%")
    }
    print("1. Slot flow (30 mm slot, 1.0 to 0.2 MPa air at 300 K, steady): " + line1.joined(separator: "; "))

    // 2. Front lag.
    var line2: [String] = []
    for width in [50e-6, 400e-6] {
        let n = 40, step = 0.5e-3, t0 = 300.0, p0 = 10e6
        var (faces, links) = slot(n, step: step, width: width)
        let gas = reservoir(p0, t0)
        let vmax = 2 * (g * R * t0).squareRoot() / (g - 1)
        var farEmptyUntil = 0.0, frontAtFar = Double.infinity, worstLead = -Double.infinity
        var time = 0.0
        let dt = 0.25e-6
        var earlyGas = false
        while time < 30e-6 {
            _ = CrackChannel.advance(&faces, links: links, mouths: [0], time: dt, gamma: g, gasR: R, viscosity: CrackChannel.viscosity,
                                     gas: { _ in gas }, take: { _, m in (m, m * cp * t0, m) }, give: { _, _, _, _ in })
            time += dt
            let front = faces.reduce(0.0) { $0 + $1.wet * $1.length }
            worstLead = max(worstLead, front - vmax * time)
            if faces[n - 1].wet == 0 { farEmptyUntil = time; if faces[n - 1].mass > 0 { earlyGas = true } }
            else if frontAtFar.isInfinite { frontAtFar = time }
        }
        let filled = faces.reduce(0.0) { $0 + $1.mass } / (p0 / (R * t0) * Double(n) * step * width)
        line2.append(String(format: "%.0f µm: front at most %.3f mm ahead of 2c/(γ-1) = %.0f m/s (one face is %.1f mm); far end dry until %.1f µs (front limit allows %.1f µs at the earliest)%@; %.0f%% of the slot's 10 MPa fill by 30 µs",
                            1e6 * width, 1e3 * max(worstLead, 0), vmax, 1e3 * step, 1e6 * farEmptyUntil, 1e6 * (Double(n - 1) * step) / vmax,
                            earlyGas ? ", BUT it held gas before" : "", 100 * filled))
        require(worstLead <= 1e-9 && !earlyGas && farEmptyUntil >= Double(n - 1) * step / vmax - dt,
                "crack gas front ran ahead (\(worstLead) m) or the far end held gas early")
    }
    print("2. Gas front lag (20 mm blind slot, 10 MPa still air at the mouth): " + line2.joined(separator: "; "))

    // 3. Books.
    do {
        // A blind slot fed from a reservoir: what the faces hold equals what crossed the mouth, mass and energy.
        var (faces, links) = slot(25, step: 1e-3, width: 30e-6)
        var tookMass = 0.0, tookEnergy = 0.0
        let gas = reservoir(5e6, 1500)
        var clamp = 0.0
        for _ in 0..<40 {
            let s = CrackChannel.advance(&faces, links: links, mouths: [0], time: 1e-6, gamma: g, gasR: R, viscosity: CrackChannel.viscosity,
                                         gas: { _ in gas }, take: { _, m in tookMass += m; tookEnergy += m * cp * 1500; return (m, m * cp * 1500, m) },
                                         give: { _, _, _, _ in })
            clamp += s.clampEnergy
        }
        let mass = faces.reduce(0.0) { $0 + $1.mass }, energy = faces.reduce(0.0) { $0 + $1.energy }
        let em = abs(mass / tookMass - 1), ee = abs((energy - clamp) / tookEnergy - 1)
        // A closed crack (no mouths) with gas in half its faces: it spreads and keeps every bit.
        var (closed, cl) = slot(25, step: 1e-3, width: 30e-6)
        for i in 0..<12 { closed[i].wet = 1; closed[i].mass = 1e-6; closed[i].energy = 1e-6 * R * 2000 / (g - 1); closed[i].tracer = 1e-6; closed[i].frontSpeed = 2 * (g * R * 2000).squareRoot() / (g - 1) }
        let m0 = closed.reduce(0.0) { $0 + $1.mass }, e0 = closed.reduce(0.0) { $0 + $1.energy }
        var c2 = 0.0
        for _ in 0..<40 {
            c2 += CrackChannel.advance(&closed, links: cl, mouths: [], time: 1e-6, gamma: g, gasR: R, viscosity: CrackChannel.viscosity,
                                       gas: { _ in nil }, take: { _, _ in (0, 0, 0) }, give: { _, _, _, _ in }).clampEnergy
        }
        let cm = abs(closed.reduce(0.0) { $0 + $1.mass } / m0 - 1), ce = abs((closed.reduce(0.0) { $0 + $1.energy } - c2) / e0 - 1)
        let spread = closed.filter { $0.mass > 0 }.count
        print(String(format: "3. Books: fed slot keeps mass to %.1e and energy to %.1e of what crossed its mouth (energy added by the floor %.2e J/m); closed slot keeps mass to %.1e and energy to %.1e, gas spread from 12 to %d faces",
                     em, ee, clamp, cm, ce, spread))
        require(em < 1e-10 && ee < 1e-10 && cm < 1e-12 && ce < 1e-12 && spread > 12, "crack gas books do not close")
    }
    print("Crack gas checks passed (numerical checks only).")
}
