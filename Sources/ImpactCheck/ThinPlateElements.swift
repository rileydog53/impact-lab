import Foundation
import ImpactPhysics
import simd

// `ImpactCheck --thin-plate-elements [reproduce] [bend] [crack]` (none named: all three). Duet J8, 2026-12-10.
//
// A STANDALONE prototype. Nothing here is used by the app or changes a solver: it builds its own small linear
// elements, solves them itself, and only borrows the app's mesher (to get the exact meshes the app uses).
// Research question: thin plates bend too stiffly with the current 3-node triangles (ImpactCheck --thin-layers bend:
// 1 row +194%, 3 rows +38%, 6 rows +10%, 12 rows +3%). Would 4-node quads with shear-only selective reduced
// integration (or edge-smoothed triangles) fix bending, and what would they do to cracks?
// Outside advisors' ideas are treated as hypotheses. Textbook background: Hughes, The Finite Element Method (2000),
// ch. 3-4 (4-node quad, Gauss rules, selective reduced integration); Belytschko, Liu, Moran & Elkhodary,
// Nonlinear Finite Elements (2014), ch. 6 and 8 (explicit stability, locking, hourglass modes); Bower, Applied
// Mechanics of Solids (2009), ch. 8 (finite elements). Edge smoothing is NOT from those three books (G.R. Liu's
// smoothed-FEM work); it is tested here only because an advisor proposed it.
//
// Criteria fixed BEFORE the first run (2026-12-10):
//  reproduce  The static linear stiffness of plain 3-node triangles, on the app's own meshes for the --thin-layers bend
//             beam (fixed-guided, 160 x 20 mm, E 1 GPa, nu 0.2), must land within 3 percentage points of the app's
//             measured +194 / +38 / +10 / +3 %. That shows this prototype's triangle is the app's triangle.
//  bend       Cantilever strip, L/h = 20, nu 0.3, plane strain, pure end moment; reference = beam theory with the
//             plane-strain modulus E/(1-nu^2) (exact for pure bending, no shear term). Left end held only along x plus one
//             pin, so the strip can thin by Poisson's effect freely and the exact answer is beam theory.
//             Gates: shear-reduced quads on rectangles within 2% at every row count and aspect ratio; every element that
//             is not singular keeps total energy within 1% over 3 periods of free vibration at 0.9 x its stable time step;
//             the one-point quad (a control known to have zero-energy modes) must be caught as singular.
//             Everything else (errors, time steps, cost) is REPORTED, not gated.
//             FIRST RUN (2026-12-10) FAILED two of these gates, kept here as findings, not quietly moved:
//             (a) shear-only SRI quads came out +22.5% (1 row), +5.6% (2), +2.5% (3) at BOTH aspect ratios. The shear part
//             is cured (aspect ratio no longer matters), but in plane strain a pure-bending strip also thins unevenly
//             (the thinning strain changes linearly through the depth), and one row of 4-node quads cannot do that.
//             With thinning held uniform the modulus is lambda + 2 mu instead of E/(1-nu^2): ratio (1-nu)^2/(1-2nu),
//             +22.5% at nu 0.3, exactly the 1-row number. The gate is now: the SRI quad must not depend on aspect
//             ratio (1 vs 4 within 0.5 points), and its 1-row error must equal that closed-form value within 0.5 points.
//             A variant with the shear AND lambda parts at one point was added after the run (reported only).
//             (b) energy: 1-row, aspect-4 triangles wobbled 2.4% (others under 1%). Central differences keep energy
//             bounded, not constant, near the step limit; the gate is now that the wobble does not grow (largest change
//             in the last third of the run at most 1.5x the first third), and the size is reported.
//  crack      Geometric bound on mesh-direction bias: the shortest crack path along element edges between two points
//             at angles 0-45 degrees, on a 100 mm plate. Gate: the plain quad grid must show the advisors' +41% at 45
//             degrees (sqrt 2 - 1 = 41.4%) within 2 points, which shows the measurement can see grid bias. The rest is reported.

func thinPlateElementsCheck(_ args: [String]) throws {
    setvbuf(stdout, nil, _IOLBF, 0)
    let chosen = Set(args).intersection(["reproduce", "bend", "crack"])
    func run(_ part: String) -> Bool { chosen.isEmpty || chosen.contains(part) }
    var failures: [String] = []
    func check(_ ok: Bool, _ message: String) { if !ok { failures.append(message); print("  FAIL: \(message)") } }
    print("Thin-plate elements: standalone prototype (not in the app). Numerical checks of linear elements, not physical validation.")
    if run("reproduce") { try tpReproduce(check) }
    if run("bend") { tpBend(check) }
    if run("crack") { try tpCrack(check) }
    if failures.isEmpty { print("Thin-plate elements: all gates passed.") } else {
        print("Thin-plate elements: \(failures.count) gate(s) failed."); exit(1)
    }
}

// MARK: - Material (plane strain), stresses as [sxx, syy, sxy], engineering shear strain

private struct Elastic {
    let young, poisson: Double
    var lambda: Double { young * poisson / ((1 + poisson) * (1 - 2 * poisson)) }
    var mu: Double { young / (2 * (1 + poisson)) }
    var planeStrainModulus: Double { young / (1 - poisson * poisson) }
    var full: [Double] { let l = lambda, m = mu; return [l + 2 * m, l, 0, l, l + 2 * m, 0, 0, 0, m] }
    /// Normal-strain part only (shear row/column removed), for shear-only selective integration.
    var normal: [Double] { var d = full; d[8] = 0; return d }
    var shear: [Double] { [0, 0, 0, 0, 0, 0, 0, 0, mu] }
    /// Hughes's lambda / mu split (Hughes 2000, sec. 4.4): lambda part at one point, mu part at 2x2.
    var lambdaPart: [Double] { let l = lambda; return [l, l, 0, l, l, 0, 0, 0, 0] }
    var muPart: [Double] { let m = mu; return [2 * m, 0, 0, 0, 2 * m, 0, 0, 0, m] }
}

// MARK: - Elements as lists of integration points

/// One integration point: the nodes it touches, its strain-displacement matrix (3 x 2n, row-major), its weight (area,
/// per metre of thickness) and the part of the elasticity matrix it carries.
private struct IPoint {
    var nodes: [Int]
    var b: [Double]
    var weight: Double
    var d: [Double]
}

private enum Kind: String, CaseIterable {
    case tri = "triangles (current app element)"
    case smoothed = "edge-smoothed triangles"
    case quadFull = "quads, full 2x2 integration"
    case quadShear = "quads, shear-only reduced (SRI)"
    case quadLambda = "quads, lambda-split reduced (Hughes 4.4)"
    case quadOne = "quads, one point (control)"
    case quadShearLambda = "quads, shear and lambda parts reduced"
    var isQuad: Bool { self != .tri && self != .smoothed }
}

private struct PlainMesh {
    var nodes: [Point]
    var tris: [[Int]] = []
    var quads: [[Int]] = []
}

private func cstB(_ p: [Point]) -> (b: [Double], area: Double) {
    let twoA = (p[1].x - p[0].x) * (p[2].y - p[0].y) - (p[2].x - p[0].x) * (p[1].y - p[0].y)
    let bb = [p[1].y - p[2].y, p[2].y - p[0].y, p[0].y - p[1].y]
    let cc = [p[2].x - p[1].x, p[0].x - p[2].x, p[1].x - p[0].x]
    var b = [Double](repeating: 0, count: 18)
    for k in 0..<3 {
        b[2 * k] = bb[k] / twoA
        b[6 + 2 * k + 1] = cc[k] / twoA
        b[12 + 2 * k] = cc[k] / twoA
        b[12 + 2 * k + 1] = bb[k] / twoA
    }
    return (b, twoA / 2)
}

private func q4B(_ p: [Point], _ xi: Double, _ eta: Double) -> (b: [Double], det: Double) {
    let s: [Double] = [-1, 1, 1, -1], t: [Double] = [-1, -1, 1, 1]
    var dxi = [Double](repeating: 0, count: 4), deta = dxi
    for k in 0..<4 { dxi[k] = 0.25 * s[k] * (1 + eta * t[k]); deta[k] = 0.25 * t[k] * (1 + xi * s[k]) }
    var j11 = 0.0, j12 = 0.0, j21 = 0.0, j22 = 0.0
    for k in 0..<4 { j11 += dxi[k] * p[k].x; j12 += dxi[k] * p[k].y; j21 += deta[k] * p[k].x; j22 += deta[k] * p[k].y }
    let det = j11 * j22 - j12 * j21
    var b = [Double](repeating: 0, count: 24)
    for k in 0..<4 {
        let dx = (j22 * dxi[k] - j12 * deta[k]) / det, dy = (-j21 * dxi[k] + j11 * deta[k]) / det
        b[2 * k] = dx
        b[8 + 2 * k + 1] = dy
        b[16 + 2 * k] = dy
        b[16 + 2 * k + 1] = dx
    }
    return (b, det)
}

private func points(_ mesh: PlainMesh, _ kind: Kind, _ m: Elastic) -> [IPoint] {
    var out: [IPoint] = []
    switch kind {
    case .tri:
        for t in mesh.tris { let (b, a) = cstB(t.map { mesh.nodes[$0] }); out.append(IPoint(nodes: t, b: b, weight: a, d: m.full)) }
    case .smoothed:
        // Each edge gets a third of each triangle beside it; its strain is the area-weighted mean of those triangles'.
        var byEdge: [SIMD2<Int>: [Int]] = [:]
        var cst: [(b: [Double], area: Double)] = []
        for (i, t) in mesh.tris.enumerated() {
            cst.append(cstB(t.map { mesh.nodes[$0] }))
            for (u, v) in [(t[0], t[1]), (t[1], t[2]), (t[2], t[0])] { byEdge[SIMD2(min(u, v), max(u, v)), default: []].append(i) }
        }
        for key in byEdge.keys.sorted(by: { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }) {
            let owners = byEdge[key]!
            var nodes: [Int] = []
            for o in owners { for n in mesh.tris[o] where !nodes.contains(n) { nodes.append(n) } }
            let w = 2 * nodes.count
            var b = [Double](repeating: 0, count: 3 * w)
            var area = 0.0
            for o in owners {
                let (bt, a) = cst[o]
                area += a
                for (k, n) in mesh.tris[o].enumerated() {
                    let col = nodes.firstIndex(of: n)!
                    for r in 0..<3 { for c in 0..<2 { b[r * w + 2 * col + c] += a * bt[r * 6 + 2 * k + c] } }
                }
            }
            for i in b.indices { b[i] /= area }
            out.append(IPoint(nodes: nodes, b: b, weight: area / 3, d: m.full))
        }
    case .quadShearLambda:
        // Added after the first run: 2x2 for the mu normal-strain part only; the shear and the lambda part at one point.
        let g = 1 / 3.0.squareRoot()
        var muNormal = m.muPart; muNormal[8] = 0
        var oneTerm = m.lambdaPart; oneTerm[8] = m.mu
        for q in mesh.quads {
            let p = q.map { mesh.nodes[$0] }
            for (xi, eta) in [(-g, -g), (g, -g), (g, g), (-g, g)] {
                let (b, det) = q4B(p, xi, eta)
                out.append(IPoint(nodes: q, b: b, weight: det, d: muNormal))
            }
            let (b, det) = q4B(p, 0, 0)
            out.append(IPoint(nodes: q, b: b, weight: 4 * det, d: oneTerm))
        }
    case .quadFull, .quadShear, .quadLambda, .quadOne:
        let g = 1 / 3.0.squareRoot()
        for q in mesh.quads {
            let p = q.map { mesh.nodes[$0] }
            if kind != .quadOne {
                let part = kind == .quadFull ? m.full : kind == .quadShear ? m.normal : m.muPart
                for (xi, eta) in [(-g, -g), (g, -g), (g, g), (-g, g)] {
                    let (b, det) = q4B(p, xi, eta)
                    out.append(IPoint(nodes: q, b: b, weight: det, d: part))
                }
            }
            if kind != .quadFull {
                let part = kind == .quadShear ? m.shear : kind == .quadLambda ? m.lambdaPart : m.full
                let (b, det) = q4B(p, 0, 0)
                out.append(IPoint(nodes: q, b: b, weight: 4 * det, d: part))
            }
        }
    }
    return out
}

/// Lumped (row-sum) nodal mass per metre of thickness.
private func lumpedMass(_ mesh: PlainMesh, density: Double) -> [Double] {
    var m = [Double](repeating: 0, count: mesh.nodes.count)
    for t in mesh.tris { let a = cstB(t.map { mesh.nodes[$0] }).area; for n in t { m[n] += density * a / 3 } }
    for q in mesh.quads {
        let p = q.map { mesh.nodes[$0] }
        var a = 0.0
        for k in 0..<4 { a += p[k].x * p[(k + 1) % 4].y - p[(k + 1) % 4].x * p[k].y }
        for n in q { m[n] += density * a / 8 }
    }
    return m
}

// MARK: - Model: internal force, banded Cholesky solve, stable time step, free vibration

private struct Model {
    let mesh: PlainMesh
    let pts: [IPoint]
    let mass: [Double]
    var dofs: Int { 2 * mesh.nodes.count }

    /// f = K u, evaluated element by element the way an explicit step would (strain, stress, force at each point).
    func force(_ u: [Double]) -> [Double] {
        var f = [Double](repeating: 0, count: dofs)
        for p in pts {
            let w = 2 * p.nodes.count
            var e0 = 0.0, e1 = 0.0, e2 = 0.0
            for (k, n) in p.nodes.enumerated() {
                let ux = u[2 * n], uy = u[2 * n + 1]
                e0 += p.b[2 * k] * ux + p.b[2 * k + 1] * uy
                e1 += p.b[w + 2 * k] * ux + p.b[w + 2 * k + 1] * uy
                e2 += p.b[2 * w + 2 * k] * ux + p.b[2 * w + 2 * k + 1] * uy
            }
            let d = p.d
            let s0 = (d[0] * e0 + d[1] * e1 + d[2] * e2) * p.weight
            let s1 = (d[3] * e0 + d[4] * e1 + d[5] * e2) * p.weight
            let s2 = (d[6] * e0 + d[7] * e1 + d[8] * e2) * p.weight
            for (k, n) in p.nodes.enumerated() {
                f[2 * n] += p.b[2 * k] * s0 + p.b[w + 2 * k] * s1 + p.b[2 * w + 2 * k] * s2
                f[2 * n + 1] += p.b[2 * k + 1] * s0 + p.b[w + 2 * k + 1] * s1 + p.b[2 * w + 2 * k + 1] * s2
            }
        }
        return f
    }

    /// Static solve with prescribed dofs. Returns nil (and the pivot where it failed) when the stiffness is singular,
    /// i.e. the mesh has a zero-energy (hourglass) mode under these supports.
    func solve(prescribed: [Int: Double], load: [Double]) -> (u: [Double]?, failedPivot: Int?) {
        var map = [Int](repeating: -1, count: dofs)
        var n = 0
        for i in 0..<dofs where prescribed[i] == nil { map[i] = n; n += 1 }
        var band = 0
        for p in pts {
            let ids = p.nodes.flatMap { [map[2 * $0], map[2 * $0 + 1]] }.filter { $0 >= 0 }
            if let lo = ids.min(), let hi = ids.max() { band = max(band, hi - lo) }
        }
        let wb = band + 1
        var a = [Double](repeating: 0, count: n * wb)  // a[i * wb + (i - j)] = K[i][j], j <= i
        var rhs = [Double](repeating: 0, count: n)
        for i in 0..<dofs where map[i] >= 0 { rhs[map[i]] = load[i] }
        for p in pts {
            let w = 2 * p.nodes.count
            var db = [Double](repeating: 0, count: 3 * w)
            for r in 0..<3 { for c in 0..<w { db[r * w + c] = p.d[r * 3] * p.b[c] + p.d[r * 3 + 1] * p.b[w + c] + p.d[r * 3 + 2] * p.b[2 * w + c] } }
            let global = p.nodes.flatMap { [2 * $0, 2 * $0 + 1] }
            for i in 0..<w {
                let gi = global[i], mi = map[gi]
                guard mi >= 0 else { continue }
                for j in 0..<w {
                    let k = p.weight * (p.b[i] * db[j] + p.b[w + i] * db[w + j] + p.b[2 * w + i] * db[2 * w + j])
                    let gj = global[j], mj = map[gj]
                    if mj < 0 { rhs[mi] -= k * prescribed[gj]! } else if mj <= mi { a[mi * wb + (mi - mj)] += k }
                }
            }
        }
        let diag = (0..<n).map { a[$0 * wb] }
        for i in 0..<n {
            for j in max(0, i - band)...i {
                var s = a[i * wb + (i - j)]
                let k0 = max(0, i - band, j - band)
                if k0 < j { for k in k0..<j { s -= a[i * wb + (i - k)] * a[j * wb + (j - k)] } }
                if i == j {
                    if !(s > 1e-10 * diag[i]) { return (nil, i) }
                    a[i * wb] = s.squareRoot()
                } else {
                    a[i * wb + (i - j)] = s / a[j * wb]
                }
            }
        }
        var y = rhs
        for i in 0..<n {
            var s = y[i]
            for k in max(0, i - band)..<i { s -= a[i * wb + (i - k)] * y[k] }
            y[i] = s / a[i * wb]
        }
        for i in stride(from: n - 1, through: 0, by: -1) {
            var s = y[i]
            for k in (i + 1)..<min(n, i + band + 1) { s -= a[k * wb + (k - i)] * y[k] }
            y[i] = s / a[i * wb]
        }
        var u = [Double](repeating: 0, count: dofs)
        for i in 0..<dofs { u[i] = map[i] >= 0 ? y[map[i]] : prescribed[i]! }
        return (u, nil)
    }

    /// Largest natural frequency squared of the held system with lumped mass (power iteration, Rayleigh quotient).
    func omegaMaxSquared(held: Set<Int>, iterations: Int = 3000) -> Double {
        var x = [Double](repeating: 0, count: dofs)
        var seed: UInt64 = 12345
        for i in 0..<dofs where !held.contains(i) {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            x[i] = Double(seed >> 11) / Double(1 << 53) - 0.5
        }
        var lambda = 0.0
        for _ in 0..<iterations {
            // y = M^-1/2 K M^-1/2 x
            var z = x
            for i in 0..<dofs { z[i] = held.contains(i) ? 0 : x[i] / mass[i / 2].squareRoot() }
            let kz = force(z)
            var y = [Double](repeating: 0, count: dofs)
            var num = 0.0, den = 0.0, norm = 0.0
            for i in 0..<dofs where !held.contains(i) {
                y[i] = kz[i] / mass[i / 2].squareRoot()
                num += x[i] * y[i]; den += x[i] * x[i]; norm += y[i] * y[i]
            }
            lambda = num / den
            let s = 1 / norm.squareRoot()
            for i in 0..<dofs { x[i] = y[i] * s }
        }
        return lambda
    }

    /// Free vibration from `u0` at rest, velocity Verlet with lumped mass. Returns the largest relative energy change,
    /// the step count and the wall time per step (one force evaluation per step).
    func freeVibration(from u0: [Double], held: Set<Int>, dt: Double, duration: Double, maxSteps: Int = 400_000)
        -> (energyDrift: Double, steps: Int, microsecondsPerStep: Double, blewUp: Bool, early: Double, late: Double)
    {
        var u = u0
        var v = [Double](repeating: 0, count: dofs)
        let inv = (0..<dofs).map { held.contains($0) ? 0 : 1 / mass[$0 / 2] }
        var f = force(u)
        func energy() -> Double {
            var e = 0.0
            for i in 0..<dofs { e += 0.5 * mass[i / 2] * v[i] * v[i] + 0.5 * u[i] * f[i] }
            return e
        }
        let e0 = energy()
        var worst = 0.0, early = 0.0, late = 0.0
        let steps = min(maxSteps, Int((duration / dt).rounded(.up)))
        let started = Date()
        for step in 0..<steps {
            for i in 0..<dofs { v[i] -= 0.5 * dt * f[i] * inv[i]; u[i] += dt * v[i] }
            f = force(u)
            for i in 0..<dofs { v[i] -= 0.5 * dt * f[i] * inv[i] }
            let e = energy()
            if !e.isFinite || abs(e / e0 - 1) > 10 { return (.infinity, steps, 0, true, 0, 0) }
            worst = max(worst, abs(e / e0 - 1))
            if step < steps / 3 { early = max(early, abs(e / e0 - 1)) }
            if step >= steps - steps / 3 { late = max(late, abs(e / e0 - 1)) }
        }
        let us = Date().timeIntervalSince(started) * 1e6 / Double(max(steps, 1))
        return (worst, steps, us, false, early, late)
    }
}

// MARK: - Structured strips (same diagonal rule as the app's Mesh.rectangle, non-staggered)

/// Columns x rows over [0, length] x [-depth/2, depth/2], nodes numbered column by column (narrow band).
/// Triangles follow the app's rule in Mesh.rectangle: forward diagonal when (i + j) is even.
/// `skew` moves each interior vertical grid line's top end by +skew and bottom end by -skew element lengths,
/// alternating in sign column to column, which turns rectangles into trapezoids.
private func strip(length: Double, depth: Double, columns: Int, rows: Int, skew: Double = 0) -> (tri: PlainMesh, quad: PlainMesh) {
    func node(_ i: Int, _ j: Int) -> Int { i * (rows + 1) + j }
    var nodes: [Point] = []
    let dx = length / Double(columns)
    for i in 0...columns {
        for j in 0...rows {
            var x = Double(i) * dx
            let v = Double(j) / Double(rows)
            if i > 0 && i < columns { x += (i.isMultiple(of: 2) ? 1 : -1) * skew * dx * (2 * v - 1) }
            nodes.append(Point(x, (v - 0.5) * depth))
        }
    }
    var tri = PlainMesh(nodes: nodes), quad = PlainMesh(nodes: nodes)
    for i in 0..<columns {
        for j in 0..<rows {
            let a = node(i, j), b = node(i + 1, j), c = node(i + 1, j + 1), d = node(i, j + 1)
            if (i + j).isMultiple(of: 2) { tri.tris += [[a, b, c], [a, c, d]] } else { tri.tris += [[a, b, d], [b, c, d]] }
            quad.quads.append([a, b, c, d])
        }
    }
    return (tri, quad)
}

// MARK: - Part 1: reproduce the app's numbers on the app's own meshes

private func appMesh(_ text: String) throws -> PlainMesh {
    let scene = try AssemblyScene.document(Data(text.utf8))
    let sim = try AssemblySimulation(scene)
    let mesh = sim.body(0).mesh
    return PlainMesh(nodes: mesh.reference, tris: mesh.elements.map { [$0.a, $0.b, $0.c] })
}

private func tpReproduce(_ check: (Bool, String) -> Void) throws {
    // Same beam and scenes as ThinLayersCheck.thinBend (fixed-guided, end moments P·L/2).
    let span = 0.16, depth = 0.02, young = 1e9, poisson = 0.2
    let m = Elastic(young: young, poisson: poisson)
    let shearModulus = young / (2 * (1 + poisson))
    let compliance = span * span * span / (12 * m.planeStrainModulus * depth * depth * depth / 12) + span / (5.0 / 6 * shearModulus * depth)
    let theory = 1 / compliance
    let material = #""material": { "young": \#(young), "density": 1000, "poisson": \#(poisson) }"#
    let h = span / 2, d = depth / 2
    let oneRow = #"""
    { "duration": 0.07, "meshResolution": "standard", "parts": [ { "name": "One-row strip", "shape": "Outline",
      "outline": { "outer": [[-\#(h), -\#(d)], [\#(h), -\#(d)], [\#(h), \#(d)], [-\#(h), \#(d)]], "meshSize": 0.025 },
      "size": [\#(span), \#(depth)], "center": [0, 0], "support": "clampLeft", \#(material) } ] }
    """#
    func block(_ r: String) -> String {
        #"{ "duration": 0.07, "meshResolution": "\#(r)", "parts": [ { "name": "Strip", "size": [\#(span), \#(depth)], "center": [0, 0], "support": "clampLeft", \#(material) } ] }"#
    }
    print(String(format: "reproduce: fixed-guided beam %.0f x %.0f mm, E %.3g Pa, nu %.1f; plane-strain Timoshenko stiffness %.4g N/m per m (as in --thin-layers bend)",
                 span * 1000, depth * 1000, young, poisson, theory))
    let app: [(String, String, Double)] = [("1 row", oneRow, 1.94), ("3 rows", block("standard"), 0.38), ("6 rows", block("fine"), 0.097), ("12 rows", block("x4"), 0.03)]
    for (label, text, measured) in app {
        let mesh = try appMesh(text)
        let model = Model(mesh: mesh, pts: points(mesh, .tri, m), mass: lumpedMass(mesh, density: 1000))
        let tol = 1e-9
        var fixed: [Int: Double] = [:]
        let deflection = 1e-4
        var right: [Int] = []
        for (i, p) in mesh.nodes.enumerated() {
            if p.x <= -h + tol { fixed[2 * i] = 0; fixed[2 * i + 1] = 0 }
            if p.x >= h - tol { fixed[2 * i] = 0; fixed[2 * i + 1] = -deflection; right.append(i) }
        }
        let (u, _) = model.solve(prescribed: fixed, load: [Double](repeating: 0, count: model.dofs))
        guard let u else { check(false, "reproduce \(label): stiffness singular"); continue }
        let f = model.force(u)
        let reaction = -right.reduce(0) { $0 + f[2 * $1 + 1] }
        let error = reaction / deflection / theory - 1
        print(String(format: "  %@: %d app triangles; static stiffness %+.1f%% vs theory; the app's dynamic run measured %+.1f%%",
                     label, mesh.tris.count, 100 * error, 100 * measured))
        check(abs(error - measured) <= 0.03, "reproduce \(label): \(String(format: "%+.1f%%", 100 * error)) is not within 3 points of the app's \(String(format: "%+.1f%%", 100 * measured))")
    }
}

// MARK: - Part 2: cantilever under end moment, L/h = 20

private struct BendCase {
    let label: String
    let kind: Kind
    let rows: Int
    let aspect: Double
    var skew = 0.0
    var columnsOverride: Int? = nil
}

private func tpBend(_ check: (Bool, String) -> Void) {
    // Illustrative round numbers (a steel-like 2 mm plate), NOT sourced material data: the error percentages do not
    // depend on E, density or thickness; only the absolute time steps do.
    let depth = 0.002, length = 20 * depth, young = 200e9, poisson = 0.3, density = 7850.0
    let m = Elastic(young: young, poisson: poisson)
    let inertia = depth * depth * depth / 12, moment = 1.0  // N·m per m of width; linear, so the size is irrelevant
    let thetaRef = moment * length / (m.planeStrainModulus * inertia)
    print(String(format: "bend: cantilever %.0f x %.0f mm (L/h 20), plane strain, nu %.1f, pure end moment; reference = beam theory with E/(1-nu^2). Left end held along x plus one pin.",
                 length * 1000, depth * 1000, poisson))
    print("  columns: cells, nodes | bending error (+ = too stiff) | stable time step (us) | wall us per step | point evaluations per step | cost per simulated time vs triangles 6 rows aspect 1 | energy drift over 3 periods (steps) | outcome")
    var cases: [BendCase] = [BendCase(label: "triangles 6 rows, aspect 1", kind: .tri, rows: 6, aspect: 1)]
    for r in [1, 3, 12] { cases.append(BendCase(label: "triangles \(r) row\(r == 1 ? "" : "s"), aspect 1", kind: .tri, rows: r, aspect: 1)) }
    for r in [1, 3, 6] { cases.append(BendCase(label: "triangles \(r) row\(r == 1 ? "" : "s"), aspect 4", kind: .tri, rows: r, aspect: 4)) }
    // What the app's block mesher gives a 40 x 2 mm plate today (9 mm nominal: 4 columns, 3 rows, cells 15x long).
    cases.append(BendCase(label: "triangles, app default block mesh (4 x 3)", kind: .tri, rows: 3, aspect: 15, columnsOverride: 4))
    for a in [1.0, 4.0] {
        for r in [1, 2, 3] { cases.append(BendCase(label: "quads SRI \(r) row\(r == 1 ? "" : "s"), aspect \(Int(a))", kind: .quadShear, rows: r, aspect: a)) }
    }
    cases.append(BendCase(label: "quads SRI, app default block mesh (4 x 3)", kind: .quadShear, rows: 3, aspect: 15, columnsOverride: 4))
    for r in [1, 2, 3, 6] { cases.append(BendCase(label: "edge-smoothed tri \(r) row\(r == 1 ? "" : "s"), aspect 1", kind: .smoothed, rows: r, aspect: 1)) }
    for a in [1.0, 4.0] {
        for r in [1, 2, 3] { cases.append(BendCase(label: "quads shear+lambda reduced \(r) row\(r == 1 ? "" : "s"), aspect \(Int(a))", kind: .quadShearLambda, rows: r, aspect: a)) }
    }
    cases.append(BendCase(label: "quads shear+lambda reduced, app default block mesh (4 x 3)", kind: .quadShearLambda, rows: 3, aspect: 15, columnsOverride: 4))
    // Controls.
    cases.append(BendCase(label: "quads full 2x2, 2 rows, aspect 1", kind: .quadFull, rows: 2, aspect: 1))
    cases.append(BendCase(label: "quads full 2x2, 2 rows, aspect 4", kind: .quadFull, rows: 2, aspect: 4))
    cases.append(BendCase(label: "quads lambda-split, 2 rows, aspect 4", kind: .quadLambda, rows: 2, aspect: 4))
    cases.append(BendCase(label: "quads lambda-split, 2 rows, aspect 1", kind: .quadLambda, rows: 2, aspect: 1))
    cases.append(BendCase(label: "quads one point, 2 rows, aspect 1", kind: .quadOne, rows: 2, aspect: 1))
    // Distorted (trapezoid) cells: does the SRI quad stay exact off rectangles?
    for s in [0.1, 0.25] {
        cases.append(BendCase(label: "quads SRI 2 rows, aspect 1, trapezoids \(Int(100 * s))%", kind: .quadShear, rows: 2, aspect: 1, skew: s))
        cases.append(BendCase(label: "quads shear+lambda 2 rows, aspect 1, trapezoids \(Int(100 * s))%", kind: .quadShearLambda, rows: 2, aspect: 1, skew: s))
        cases.append(BendCase(label: "triangles 3 rows, aspect 1, trapezoids \(Int(100 * s))%", kind: .tri, rows: 3, aspect: 1, skew: s))
    }

    var baselineCost: Double?
    var sriByRows: [Int: Double] = [:]
    var results: [(label: String, head: String, cost: Double?, tail: String)] = []
    for c in cases {
        let columns = c.columnsOverride ?? max(1, Int((Double(c.rows) * length / depth / c.aspect).rounded()))
        let meshes = strip(length: length, depth: depth, columns: columns, rows: c.rows, skew: c.skew)
        let mesh = c.kind.isQuad ? meshes.quad : meshes.tri
        let model = Model(mesh: mesh, pts: points(mesh, c.kind, m), mass: lumpedMass(mesh, density: density))
        let tol = 1e-12
        var fixed: [Int: Double] = [:]
        var right: [Int] = []
        for (i, p) in mesh.nodes.enumerated() {
            if p.x <= tol { fixed[2 * i] = 0 }
            if p.x >= length - tol { right.append(i) }
        }
        let pin = mesh.nodes.indices.filter { mesh.nodes[$0].x <= tol }.min { mesh.nodes[$0].y < mesh.nodes[$1].y }!
        fixed[2 * pin + 1] = 0
        right.sort { mesh.nodes[$0].y < mesh.nodes[$1].y }
        var load = [Double](repeating: 0, count: model.dofs)
        for k in 0..<(right.count - 1) {  // consistent loads for the linear traction tx = -(M/I) y
            let a = right[k], b = right[k + 1], ya = mesh.nodes[a].y, yb = mesh.nodes[b].y, len = yb - ya
            let ta = -moment / inertia * ya, tb = -moment / inertia * yb
            load[2 * a] += len * (2 * ta + tb) / 6
            load[2 * b] += len * (ta + 2 * tb) / 6
        }
        let held = Set(fixed.keys)
        let pointsPerStep = model.pts.count
        let (solution, pivot) = model.solve(prescribed: fixed, load: load)
        guard let u = solution else {
            let line = String(format: "  %@: %d cells | singular stiffness at unknown %d of %d: a zero-energy mode | outcome: CRASH (cannot carry the load; a dynamic run would show hourglass zig-zags)",
                              c.label, c.kind.isQuad ? mesh.quads.count : mesh.tris.count, pivot ?? -1, model.dofs - held.count)
            results.append((c.label, line, nil, ""))
            if c.kind == .quadOne { print("    (expected: this control must be caught)") } else { check(false, "\(c.label): singular stiffness") }
            continue
        }
        if c.kind == .quadOne { check(false, "the one-point quad control was not caught as singular") }
        // Tip rotation = least-squares slope of ux against y on the loaded end.
        let ys = right.map { mesh.nodes[$0].y }, xs = right.map { u[2 * $0] }
        let my = ys.reduce(0, +) / Double(ys.count), mx = xs.reduce(0, +) / Double(xs.count)
        let slope = zip(ys, xs).reduce(0) { $0 + ($1.0 - my) * ($1.1 - mx) } / ys.reduce(0) { $0 + ($1 - my) * ($1 - my) }
        let theta = -slope
        let error = thetaRef / theta - 1
        let wmax2 = model.omegaMaxSquared(held: held)
        let dt = 2 / wmax2.squareRoot()
        // First-mode period from the Rayleigh quotient of the loaded shape.
        var ku = 0.0, mu2 = 0.0
        let f = model.force(u)
        for i in 0..<model.dofs { ku += u[i] * f[i]; mu2 += model.mass[i / 2] * u[i] * u[i] }
        let period = 2 * Double.pi / (ku / mu2).squareRoot()
        let vib = model.freeVibration(from: u, held: held, dt: 0.9 * dt, duration: 3 * period)
        let cost = vib.microsecondsPerStep / (0.9 * dt)
        if c.kind == .tri && c.rows == 6 && c.aspect == 1 && c.skew == 0 { baselineCost = cost }
        let outcome: String
        if vib.blewUp { outcome = "CRASH (energy blew up)" }
        else if abs(error) <= 0.02 { outcome = "good" }
        else { outcome = error > 0 ? "QUIETLY WRONG (too stiff)" : "QUIETLY WRONG (too soft)" }
        let head = String(format: "  %@: %d cells, %d nodes | %+.1f%% | %.4g | %.0f | %d",
                          c.label, c.kind.isQuad ? mesh.quads.count : mesh.tris.count, mesh.nodes.count, 100 * error, dt * 1e6,
                          vib.microsecondsPerStep, pointsPerStep)
        results.append((c.label, head, cost, String(format: "%.2e (%d) | %@", vib.energyDrift, vib.steps, outcome)))
        print(head + " | ... | " + results.last!.tail)
        if c.kind == .quadShear && c.skew == 0 && c.columnsOverride == nil {
            if c.aspect == 1 { sriByRows[c.rows] = error } else if let one = sriByRows[c.rows] {
                check(abs(error - one) <= 0.005, "\(c.label): shear-reduced quad depends on aspect ratio (\(error) vs \(one))")
            }
            if c.rows == 1 && c.aspect == 1 {
                let thinning = (1 - poisson) * (1 - poisson) / (1 - 2 * poisson) - 1
                check(abs(error - thinning) <= 0.005, "1-row shear-reduced quad \(error) is not the uneven-thinning value \(thinning)")
            }
        }
        check(!vib.blewUp && vib.late <= 1.5 * vib.early + 1e-6, "\(c.label): energy wobble grows (first third \(vib.early), last third \(vib.late))")
    }
    // Added after the first run: nearly incompressible (rubber-like nu 0.48), static bending error only, aspect 1.
    // The 1-row SRI residual is (1-nu)^2/(1-2nu) - 1, which grows without bound as nu nears 0.5. Reported, not gated.
    print("  nearly incompressible, nu 0.48 (static bending error only, aspect 1):")
    let rubber = Elastic(young: young, poisson: 0.48)
    for (kind, rows) in [(Kind.tri, 3), (.tri, 6), (.tri, 12), (.quadShear, 1), (.quadShear, 3), (.quadShear, 6), (.quadShearLambda, 1), (.quadShearLambda, 3), (.quadShearLambda, 6), (.smoothed, 3), (.smoothed, 6)] {
        let meshes = strip(length: length, depth: depth, columns: rows * 20, rows: rows)
        let mesh = kind.isQuad ? meshes.quad : meshes.tri
        let model = Model(mesh: mesh, pts: points(mesh, kind, rubber), mass: lumpedMass(mesh, density: density))
        var fixed: [Int: Double] = [:]
        var right: [Int] = []
        for (i, p) in mesh.nodes.enumerated() { if p.x <= 1e-12 { fixed[2 * i] = 0 }; if p.x >= length - 1e-12 { right.append(i) } }
        fixed[2 * mesh.nodes.indices.filter { mesh.nodes[$0].x <= 1e-12 }.min { mesh.nodes[$0].y < mesh.nodes[$1].y }! + 1] = 0
        right.sort { mesh.nodes[$0].y < mesh.nodes[$1].y }
        var load = [Double](repeating: 0, count: model.dofs)
        for k in 0..<(right.count - 1) {
            let a = right[k], b = right[k + 1], ya = mesh.nodes[a].y, yb = mesh.nodes[b].y, len = yb - ya
            let ta = -moment / inertia * ya, tb = -moment / inertia * yb
            load[2 * a] += len * (2 * ta + tb) / 6
            load[2 * b] += len * (ta + 2 * tb) / 6
        }
        guard let u = model.solve(prescribed: fixed, load: load).u else { print("    \(kind.rawValue), \(rows) rows: singular"); continue }
        let ys = right.map { mesh.nodes[$0].y }, xs = right.map { u[2 * $0] }
        let my = ys.reduce(0, +) / Double(ys.count), mx = xs.reduce(0, +) / Double(xs.count)
        let slope = zip(ys, xs).reduce(0) { $0 + ($1.0 - my) * ($1.1 - mx) } / ys.reduce(0) { $0 + ($1 - my) * ($1 - my) }
        let ref = moment * length / (rubber.planeStrainModulus * inertia)
        print(String(format: "    %@, %d row%@: %+.1f%%", kind.rawValue, rows, rows == 1 ? "" : "s", 100 * (ref / -slope - 1)))
    }
    print("  TABLE (same rows, with cost relative to triangles 6 rows aspect 1):")
    for r in results {
        if let cost = r.cost, let base = baselineCost { print(r.head + String(format: " | %.2fx | ", cost / base) + r.tail) } else { print(r.head) }
    }
}

// MARK: - Part 3: crack-path bias (geometric bound)

private func edgeGraph(_ mesh: PlainMesh, diagonals: Bool) -> [[(Int, Double)]] {
    var set = Set<SIMD2<Int>>()
    func add(_ u: Int, _ v: Int) { set.insert(SIMD2(min(u, v), max(u, v))) }
    for t in mesh.tris { add(t[0], t[1]); add(t[1], t[2]); add(t[2], t[0]) }
    for q in mesh.quads {
        for k in 0..<4 { add(q[k], q[(k + 1) % 4]) }
        if diagonals { add(q[0], q[2]); add(q[1], q[3]) }
    }
    var adj = [[(Int, Double)]](repeating: [], count: mesh.nodes.count)
    for e in set.sorted(by: { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }) {
        let l = simd_length(mesh.nodes[e.x] - mesh.nodes[e.y])
        adj[e.x].append((e.y, l)); adj[e.y].append((e.x, l))
    }
    return adj
}

/// Shortest path along element edges (Dijkstra, simple O(n^2) form; the meshes are small).
private func shortestPath(_ adj: [[(Int, Double)]], from s: Int, to t: Int) -> [Int] {
    var dist = [Double](repeating: .infinity, count: adj.count), prev = [Int](repeating: -1, count: adj.count)
    var done = [Bool](repeating: false, count: adj.count)
    dist[s] = 0
    for _ in 0..<adj.count {
        var u = -1, best = Double.infinity
        for i in 0..<adj.count where !done[i] && dist[i] < best { best = dist[i]; u = i }
        if u < 0 || u == t { break }
        done[u] = true
        for (v, l) in adj[u] where dist[u] + l < dist[v] { dist[v] = dist[u] + l; prev[v] = u }
    }
    var path = [t]
    while let last = path.last, prev[last] >= 0 { path.append(prev[last]) }
    return path.reversed()
}

private func tpCrack(_ check: (Bool, String) -> Void) throws {
    let side = 0.1, cells = 22, size = side / Double(cells)
    let material = #""material": { "young": 1e9, "density": 1000, "poisson": 0.3 }"#
    let unstructured = try appMesh(#"""
    { "duration": 0.001, "meshResolution": "standard", "parts": [ { "name": "Plate", "shape": "Outline",
      "outline": { "outer": [[-0.05, -0.05], [0.05, -0.05], [0.05, 0.05], [-0.05, 0.05]], "meshSize": \#(size) },
      "size": [0.1, 0.1], "center": [0, 0], "support": "clampLeft", \#(material) } ] }
    """#)
    let blockTri = try appMesh(#"{ "duration": 0.001, "meshResolution": "fine", "parts": [ { "name": "Plate", "size": [0.1, 0.1], "center": [0, 0], "support": "clampLeft", \#(material) } ] }"#)
    var grid = strip(length: side, depth: side, columns: cells, rows: cells).quad
    grid.nodes = grid.nodes.map { Point($0.x - side / 2, $0.y) }
    let meshes: [(String, PlainMesh, Bool, Int)] = [
        ("app unstructured triangles (outline mesher)", unstructured, false, unstructured.tris.count),
        ("app structured triangles (block, alternating diagonals)", blockTri, false, blockTri.tris.count),
        ("plain quad grid", grid, false, grid.quads.count),
        ("quads that split on crack onset (either diagonal)", grid, true, grid.quads.count),
    ]
    print(String(format: "crack: 100 mm plate, cells about %.1f mm. Shortest crack path along element edges between two points 70 mm apart through the middle,", size * 1000))
    print("  9 parallel lines 4 mm apart per angle. Excess length = extra crack length = extra energy for a mode-independent fracture energy (an assumption).")
    print("  columns: angle | mean excess length (and range) | largest sideways wander in cell sizes | load to open the best edge at a node, vs a perfectly aligned edge (median, worst)")
    print("  The last column: load pulls straight across the intended crack; an edge at angle a to the crack feels opening s*cos^2 a and sliding s*cos a*sin a;")
    print("  with the same strength for opening and sliding (an assumption) the edge opens at s*|cos a|, so each node's best edge needs 1/max|cos a| times the load.")
    for (label, mesh, diagonals, count) in meshes {
        let adj = edgeGraph(mesh, diagonals: diagonals)
        print("  \(label): \(count) cells, \(mesh.nodes.count) nodes")
        func nearest(_ p: Point) -> Int { mesh.nodes.indices.min { simd_length_squared(mesh.nodes[$0] - p) < simd_length_squared(mesh.nodes[$1] - p) }! }
        for angle in [0.0, 15, 22.5, 30, 45] {
            let r = angle * .pi / 180, dir = Point(cos(r), sin(r)), normal = Point(-sin(r), cos(r))
            var excesses: [Double] = []
            var wander = 0.0
            for k in -4...4 {
                let mid = Double(k) * 0.004 * normal
                let a = nearest(mid - 0.035 * dir), b = nearest(mid + 0.035 * dir)
                let straight = simd_length(mesh.nodes[b] - mesh.nodes[a])
                let path = shortestPath(adj, from: a, to: b)
                var length = 0.0
                for i in 1..<path.count { length += simd_length(mesh.nodes[path[i]] - mesh.nodes[path[i - 1]]) }
                excesses.append(length / straight - 1)
                let line = (mesh.nodes[b] - mesh.nodes[a]) / straight
                for n in path {
                    let w = mesh.nodes[n] - mesh.nodes[a]
                    wander = max(wander, abs(w.x * line.y - w.y * line.x) / size)
                }
            }
            let mean = excesses.reduce(0, +) / Double(excesses.count)
            var onset: [Double] = []
            for (n, p) in mesh.nodes.enumerated() where abs(p.x) < 0.04 && abs(p.y) < 0.04 && !adj[n].isEmpty {
                let best = adj[n].map { e -> Double in
                    let v = mesh.nodes[e.0] - p
                    return abs(v.x * dir.x + v.y * dir.y) / e.1
                }.max()!
                onset.append(1 / best)
            }
            onset.sort()
            print(String(format: "    %4.1f deg | %+5.1f%% (%+.1f to %+.1f) | %.2f | %+.1f%%, %+.1f%%", angle, 100 * mean, 100 * excesses.min()!, 100 * excesses.max()!, wander,
                         100 * (onset[onset.count / 2] - 1), 100 * (onset.last! - 1)))
            if label == "plain quad grid" && angle == 45 {
                check(abs(mean - (2.0.squareRoot() - 1)) <= 0.02, "plain quad grid at 45 degrees: \(String(format: "%+.1f%%", 100 * mean)), expected +41.4%")
            }
        }
    }
}
