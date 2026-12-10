import Foundation
import simd

// A charge body burning in the app's own run (2026-12-10, thread "Hook the consumed charge into the app").
//
// J6/J7 built the consumed charge in a separate open-gas engine (`OpenGasScene`) whose bodies are elastic, never crack and
// never touch. This file is the same gas half, rewritten to work on `AssemblySimulation`'s bodies, so a charge set off in
// an ordinary run burns away into flowing gas and the gas pushes every body, while those bodies still crack, bend for good
// and touch each other as usual. `OpenGasScene` stays as it was (it is the checked reference for the burn and deposit rules).
//
// What the solver computes here: the burn front (`BurnFront`), the solid share that leaves the charge each step, the
// mass, momentum and energy that go into the gas (`deposit`, `PendingInventory`), the gas flow (`GasFlowGrid`, the same
// cut-cell solver as the cavity gas) and the gas push on every body. Typical, unchecked: the category numbers
// (`PocketFill`), the charge's own stiffness, the burn-rate pressure exponent below.
//
// Approximations (labelled, not hidden):
// - Plane strain: the gas cannot leave through the front and back faces of the slice, so a buried charge keeps its
//   pressure longer than a real one would. No out-of-plane vent term is added (it would be a pure guess here).
// - Ideal gas: at the charge's own density real products are stiffer than an ideal gas (a covolume equation of state
//   would raise the early pressure). Not added: it changes the gas solver's wave speeds, shared with every gas scene.
// - Burning-rate pressure exponent (slow categories only): the front runs faster in confined, high-pressure gas,
//   speed = base speed x (p / 1 atm)^n, never below the base speed and capped at 10x. n is typical (0.25 for the
//   sustained gas push, from the outside-model table, unchecked); the cap is a guess to keep the sped-up base speeds sane.
// - The gas pushes the charge as a whole (net push shared over its nodes by mass); once set off the charge drops out of
//   contact (it is turning into gas; its near-massless burning edge would otherwise need a far shorter step).
// - Burnt triangles keep 0.1% of their mass and stiffness as a hidden ash skeleton (so no node is left massless); that
//   mass stays in the solid books.
package struct ChargeGasField: Sendable {
    /// Share of a triangle left as hidden ash once the front has passed.
    package static let ash = 1e-3
    /// Burning-rate pressure factor cap (guess) and reference pressure (the base speed is the open-air speed).
    package static let pressureFactorCap = 10.0
    package static let referencePressure = 101_325.0
    /// Burning-rate pressure exponent by category (typical, unchecked; 0 = no pressure dependence modelled).
    package static func pressureExponent(_ fill: PocketFill) -> Double {
        switch fill.record.id {
        case "slow-propellant", "nitrocellulose-propellant": return 0.25
        default: return 0
        }
    }

    package struct Charge: Sendable {
        package let part: Int
        package var consumed: ConsumedCharge
        package let trigger: GasPocket.Trigger
        package let triggerValue: Double
        /// Time it was set off, nil while waiting.
        package var start: Double?
        /// Burn clock (s): time since it was set off, run faster by the pressure factor for slow categories.
        package var clock = 0.0
        package var front: BurnFront?
        /// Remaining share of each triangle (1 = whole, `ash` = burnt).
        package var fraction: [Double]
        let loop: [Point]
        var pending = PendingInventory()
        var pendingSite = Point.zero
        package let exponent: Double
        /// Chemical energy let out into the gas so far (J per metre of depth).
        package var released = 0.0
        /// Last burning-rate pressure factor used.
        package var pressureFactor = 1.0
        /// Original mass (kg per metre of depth) and mass turned into gas so far.
        package let originalMass: Double
        package var burntMass = 0.0
        var pendingMass: Double { pending.mass }
    }

    package private(set) var charges: [Charge]
    private let chargeOf: [Int?]
    var grid: GasFlowGrid
    let outside: Double
    let gasR: Double
    private var pieces: [GasWallPiece] = []
    private var pieceForce: [Double] = []
    private var ranges: [(base: Int, count: Int)] = []
    private var anchors: [[(element: Int, w: SIMD3<Double>)]?]
    /// Gauge gas force on each body's nodes, held over the next step, and the nodal masses it was made for.
    private(set) var held: [[Point]]
    private var heldMass: [[Double]]
    private var ledgerOffset = 0.0
    private var swept = 0.0
    private var lostMass = 0.0, lostEnergy = 0.0, addedMass = 0.0, addedEnergy = 0.0
    private var repairMass = 0.0, repairEnergy = 0.0
    package private(set) var substeps = 0, retries = 0
    package private(set) var deposited = (mass: 0.0, energy: 0.0)
    package private(set) var failure = ""
    /// Released energy already booked in the last accepted step's ledger.
    var releasedBooked = 0.0

    /// Builds the open gas around every body (still outside air) for the scene's charge bodies. Nil when it has none.
    init?(scene: AssemblyScene, bodies: [Body]) {
        var charges: [Charge] = []
        var chargeOf = [Int?](repeating: nil, count: bodies.count)
        for (i, part) in scene.parts.enumerated() {
            guard let c = part.charge, let fill = c.pocketFill else { continue }
            var consumed = ConsumedCharge(fill: fill)
            consumed.frontSpeed = c.frontSpeed
            if let d = c.sweepDirection { consumed.sweepDirection = d }  // body frame = material coordinates here
            consumed.young = part.material.young
            consumed.poisson = part.material.poisson
            let mesh = bodies[i].mesh
            chargeOf[i] = charges.count
            charges.append(Charge(part: i, consumed: consumed, trigger: c.trigger, triggerValue: c.triggerValue,
                                  fraction: Array(repeating: 1, count: mesh.elements.count), loop: OpenGasScene.loop(mesh),
                                  exponent: fill.sweepsAcross ? 0 : Self.pressureExponent(fill), originalMass: bodies[i].totalMass))
        }
        guard !charges.isEmpty else { return nil }
        self.charges = charges
        self.chargeOf = chargeOf
        outside = 101_325
        gasR = GasPocket.gasConstant / 0.029
        // Cell size: a sixth of the smallest charge's short side, coarsened if the grid would pass about 250,000 cells.
        let all = bodies.flatMap(\.position)
        let lo = all.reduce(Point(repeating: .infinity)) { simd_min($0, $1) }
        let hi = all.reduce(Point(repeating: -.infinity)) { simd_max($0, $1) }
        var h = Double.infinity
        for c in charges {
            let p = bodies[c.part].position
            let a = p.reduce(Point(repeating: .infinity)) { simd_min($0, $1) }, b = p.reduce(Point(repeating: -.infinity)) { simd_max($0, $1) }
            h = min(h, min(b.x - a.x, b.y - a.y) / 6)
        }
        let size = hi - lo
        func cells(_ h: Double) -> Double { (size.x / h + 12) * (size.y / h + 12) * 1.44 }
        while cells(h) > 250_000 { h *= 1.25 }
        let margin = simd_max(0.2 * size, Point(repeating: 6 * h))
        let origin = lo - margin - h * Point(0.318_309_886, 0.271_828_183)
        let nx = Int(((size.x + 2 * margin.x) / h).rounded(.up)) + 1
        let ny = Int(((size.y + 2 * margin.y) / h).rounded(.up)) + 1
        grid = GasFlowGrid(nx: nx, ny: ny, h: h, origin: origin, gamma: 1.4)
        anchors = Array(repeating: nil, count: bodies.count)
        held = bodies.map { Array(repeating: .zero, count: $0.position.count) }
        heldMass = bodies.map(\.mass)
        let airRho = outside / (gasR * 293.15), airE = outside / 0.4
        grid.ambientRho = airRho
        grid.ambientEnergy = airE
        rebuildGeometry(positions: bodies.map(\.position), meshes: bodies.map(\.mesh), remap: false)
        for k in 0..<(nx * ny) where grid.kappa[k] > 0 {
            grid.rho[k] = airRho; grid.mx[k] = 0; grid.my[k] = 0; grid.en[k] = airE; grid.tr[k] = 0
        }
        grid.equalizeGroups()
        ledgerOffset = grid.totals().energy
        computeForces(positions: bodies.map(\.position), velocities: bodies.map(\.velocity), masses: bodies.map(\.mass))
    }

    package func charge(part: Int) -> Charge? { chargeOf.indices.contains(part) ? chargeOf[part].map { charges[$0] } : nil }
    package var chargeParts: [Int] { charges.map(\.part) }
    /// Parts that are burning (set off): they no longer take part in contact.
    var burningParts: Set<Int> { Set(charges.filter { $0.start != nil }.map(\.part)) }

    // MARK: books

    /// Gas energy now (internal plus kinetic) plus the work it did against the even outside air, less the still air it
    /// started with, plus gas waiting to be placed (J per metre of depth).
    package var storedEnergy: Double {
        grid.totals().energy + outside * swept - ledgerOffset + charges.reduce(0) { $0 + $1.pending.totalEnergy }
    }
    /// Gas energy carried out of the grid, or lost or added by cell bookkeeping (J per metre of depth).
    package var vented: Double { grid.outEnergy + lostEnergy - addedEnergy - repairEnergy }
    package var released: Double { charges.reduce(0) { $0 + $1.released } }
    /// Burnt gas mass in the grid above the still air it started with, out of the grid, and waiting (kg per metre).
    package var gasMassBooks: (inGrid: Double, out: Double, pending: Double, lost: Double) {
        let area = grid.h * grid.h
        var m = 0.0
        for k in 0..<(grid.nx * grid.ny) where grid.kappa[k] > 0 { m += grid.kappa[k] * area * grid.rho[k] }
        // The still air the grid started with is the ambient density over the open area at the start; the grid's
        // own books of what left and what was added make the difference.
        return (m, grid.outMass, charges.reduce(0) { $0 + $1.pending.mass }, lostMass - addedMass - repairMass)
    }
    package func fieldSnapshot(part: Int) -> GasFieldSnapshot {
        GasFieldSnapshot(part: part, grid: grid, gasConstant: gasR, ambientPressure: outside, ambientTemperature: 293.15,
                         ambientDensity: outside / (gasR * 293.15))
    }

    // MARK: triggers and burning

    mutating func setOff(_ k: Int, at time: Double) { if charges[k].start == nil { charges[k].start = time } }

    /// Highest gas temperature (K) in the cells the charge's outline touches.
    func gasTemperatureAround(_ k: Int) -> Double {
        let part = charges[k].part
        guard ranges.indices.contains(part) else { return 0 }
        let r = ranges[part]
        var t = 0.0
        for p in pieces where p.a >= r.base && p.a < r.base + r.count && !grid.sliver[p.cell] {
            let rho = grid.rho[p.cell]
            guard rho > 0 else { continue }
            t = max(t, grid.pressure(p.cell) / (rho * gasR))
        }
        return t
    }

    /// Length-weighted gas pressure on what is left of charge k's outline (Pa), or the outside pressure.
    func pressureAround(_ k: Int) -> Double {
        let part = charges[k].part
        guard ranges.indices.contains(part) else { return outside }
        let r = ranges[part]
        var sum = 0.0, len = 0.0
        for p in pieces where p.a >= r.base && p.a < r.base + r.count && !grid.sliver[p.cell] {
            sum += max(grid.pressure(p.cell), 0) * p.len; len += p.len
        }
        return len > 0 ? sum / len : outside
    }

    /// Advances charge k's burn clock over a step and returns the new remaining share of every triangle.
    mutating func burnFractions(_ k: Int, mesh: Mesh, time: Double, dt: Double) -> [Double]? {
        guard let start = charges[k].start, time > start else { return nil }
        var c = charges[k]
        if c.front == nil {
            let tris = mesh.elements.map { [mesh.reference[$0.a], mesh.reference[$0.b], mesh.reference[$0.c]] }
            let edges = mesh.boundary.map { (mesh.reference[$0.a], mesh.reference[$0.b]) }
            c.front = BurnFront(triangles: tris, exposedEdges: edges, mode: c.consumed.burnMode(reference: mesh.reference))
        }
        var factor = 1.0
        if c.exponent > 0 {
            factor = min(Self.pressureFactorCap, max(1, pow(pressureAround(k) / Self.referencePressure, c.exponent)))
        }
        c.pressureFactor = factor
        c.clock += min(dt, time - start) * factor
        var next = c.fraction
        for e in mesh.elements.indices where c.fraction[e] > Self.ash {
            let f = min(c.fraction[e], c.front!.remainingFraction(triangle: e, at: c.clock))
            next[e] = f < Self.ash ? Self.ash : f
        }
        charges[k] = c
        return next
    }

    mutating func commitBurn(_ k: Int, fraction: [Double], released: Double, burntMass: Double, pendingSite: Point?) {
        charges[k].fraction = fraction
        charges[k].released += released
        charges[k].burntMass += burntMass
        if let pendingSite { charges[k].pendingSite = pendingSite }
    }

    // MARK: geometry

    /// What is left of charge k (material coordinates) at its burn clock.
    private func remainingOutline(_ k: Int, mesh: Mesh) -> [Point] {
        let c = charges[k]
        var poly = c.loop
        guard c.start != nil, c.clock > 0 else { return poly }
        if !c.fraction.contains(where: { $0 > Self.ash }) { return [] }
        let t = c.clock
        switch c.consumed.burnMode(reference: mesh.reference) {
        case .sweep(let origin, let direction, let speed):
            let d = simd_normalize(direction)
            poly = OpenGasScene.clip(poly, normal: d, threshold: simd_dot(origin, d) + speed * t)
        case .regression(let speed):
            for e in mesh.boundary {
                let a = mesh.reference[e.a], b = mesh.reference[e.b]
                let n = simd_normalize(Point(-(b.y - a.y), b.x - a.x))
                poly = OpenGasScene.clip(poly, normal: n, threshold: simd_dot(a, n) + speed * t)
                if poly.count < 3 { return [] }
            }
        }
        var clean: [Point] = []
        let tiny = 1e-9 * grid.h
        for p in poly where clean.last.map({ simd_distance($0, p) > tiny }) ?? true { clean.append(p) }
        while clean.count > 1, simd_distance(clean[0], clean[clean.count - 1]) <= tiny { clean.removeLast() }
        return clean.count >= 3 ? clean : []
    }

    /// Ties a material point to a live triangle of charge k (the one containing it, else the nearest by its weights).
    private func anchor(_ p: Point, charge k: Int, mesh: Mesh) -> (element: Int, w: SIMD3<Double>) {
        var best = (element: -1, w: SIMD3<Double>.zero), worst = -Double.infinity
        let f = charges[k].fraction
        for (t, e) in mesh.elements.enumerated() where f[t] > Self.ash {
            let off = p - mesh.reference[e.a]
            let b = simd_dot(off, e.g1), c = simd_dot(off, e.g2)
            let w = SIMD3(1 - b - c, b, c)
            let m = w.min()
            if m >= -1e-10 { return (t, simd_max(w, .zero) / simd_max(w, .zero).sum()) }
            if m > worst { worst = m; best = (t, w) }
        }
        if best.element < 0 { best = (0, SIMD3(1, 0, 0)) }
        let w = simd_max(best.w, .zero)
        return (best.element, w / w.sum())
    }

    /// Gas-side node values: real nodes for ordinary bodies, the anchored outline corners for charges.
    private func gasNodes(_ values: [[Point]], meshes: [Mesh]) -> [Point] {
        var out: [Point] = []
        for i in values.indices {
            if let a = anchors[i] {
                for (k, w) in a { let e = meshes[i].elements[k]; out.append(w.x * values[i][e.a] + w.y * values[i][e.b] + w.z * values[i][e.c]) }
            } else {
                out += values[i]
            }
        }
        return out
    }

    private func bodyOf(_ node: Int) -> (body: Int, node: Int) {
        var lo = 0, hi = ranges.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if ranges[mid].base <= node { lo = mid } else { hi = mid - 1 }
        }
        // Empty ranges share a base with the next body: step forward to the body that holds the node.
        while ranges[lo].count == 0 || node >= ranges[lo].base + ranges[lo].count { lo += 1 }
        return (lo, node - ranges[lo].base)
    }

    /// Rebuilds the cut cells from every body's current outline (crack faces included: an open crack is a slit the gas
    /// can enter, as for the cavity gas's other bodies) and moves the gas onto the new cells.
    mutating func rebuildGeometry(positions: [[Point]], meshes: [Mesh], versions: [Int] = [], remap: Bool) {
        var edges: [Edge] = []
        var r: [(base: Int, count: Int)] = []
        var base = 0
        for i in positions.indices {
            if let k = chargeOf[i] {
                let outline = remainingOutline(k, mesh: meshes[i])
                anchors[i] = outline.map { anchor($0, charge: k, mesh: meshes[i]) }
                for n in outline.indices { edges.append(Edge(base + n, base + (n + 1) % outline.count)) }
                r.append((base, outline.count))
                base += outline.count
                continue
            }
            anchors[i] = nil
            r.append((base, positions[i].count))
            let version = versions.indices.contains(i) ? versions[i] : 0
            if edgeCache[i]?.version != version || edgeCache[i]?.count != positions[i].count {
                edgeCache[i] = (version, positions[i].count, GasFlowState.boundaryEdges(meshes[i]))
            }
            for e in edgeCache[i]!.edges { edges.append(Edge(e.a + base, e.b + base)) }
            base += positions[i].count
        }
        ranges = r
        anchorMeshes = meshes
        let position = gasNodes(positions, meshes: meshes)
        let n = grid.nx * grid.ny
        let oldK = grid.kappa, oldAx = grid.ax, oldAy = grid.ay
        pieces = grid.buildGeometry(edges: edges, position: position)
        guard remap else { grid.forced.removeAll(); grid.buildGroups(); return }
        let area = grid.h * grid.h
        var amt = [SIMD8<Double>](repeating: .zero, count: n)
        for k in 0..<n where oldK[k] > 0 {
            let w = oldK[k]
            amt[k] = SIMD8(w * grid.rho[k], w * grid.mx[k], w * grid.my[k], w * grid.en[k], w * grid.tr[k], 0, 0, 0)
        }
        grid.forced.removeAll()
        for k in 0..<n where oldK[k] > 0 && grid.kappa[k] == 0 {
            var frontier = [k], seen: Set<Int> = [k], best = -1
            for _ in 0..<3 where best < 0 {
                var next: [Int] = []
                var bk = 0.0
                for cell in frontier {
                    for m in grid.connectedNeighbours(cell, ax: oldAx, ay: oldAy, kappa: oldK) where !seen.contains(m) {
                        seen.insert(m); next.append(m)
                        if grid.kappa[m] > bk { bk = grid.kappa[m]; best = m }
                    }
                }
                frontier = next
            }
            if best >= 0 { amt[best] += amt[k] } else { lostMass += amt[k][0] * area; lostEnergy += amt[k][3] * area }
            amt[k] = .zero
        }
        for k in 0..<n where grid.kappa[k] > 0 {
            let w = grid.kappa[k]
            if oldK[k] == 0 { grid.forced.insert(k) }
            let a = amt[k]
            grid.rho[k] = a[0] / w; grid.mx[k] = a[1] / w; grid.my[k] = a[2] / w; grid.en[k] = a[3] / w; grid.tr[k] = a[4] / w
        }
        grid.buildGroups()
        grid.equalizeGroups()
        grid.forced.removeAll()
        for k in 0..<n where grid.kappa[k] > 0 && !(grid.rho[k] > GasFlowGrid.rhoFloor) {
            let w = grid.kappa[k] * area
            addedMass += w * (grid.ambientRho - (grid.rho[k].isFinite ? grid.rho[k] : 0))
            addedEnergy += w * (grid.ambientEnergy - (grid.en[k].isFinite ? grid.en[k] : 0))
            grid.rho[k] = grid.ambientRho; grid.mx[k] = 0; grid.my[k] = 0; grid.en[k] = grid.ambientEnergy; grid.tr[k] = 0
        }
    }

    // MARK: deposit

    private func recipients(near site: Point, regions: [Int], allowed: Set<Int>?) -> (cells: [Int], volumes: [Double], weights: [Double]) {
        let h = grid.h
        for radius in [2.0, 3.0] {
            var cells: [Int] = [], vols: [Double] = [], ws: [Double] = []
            let i0 = Int(floor((site.x - grid.origin.x) / h - radius)), i1 = Int(floor((site.x - grid.origin.x) / h + radius))
            let j0 = Int(floor((site.y - grid.origin.y) / h - radius)), j1 = Int(floor((site.y - grid.origin.y) / h + radius))
            for j in stride(from: max(0, j0), through: min(grid.ny - 1, j1), by: 1) { for i in stride(from: max(0, i0), through: min(grid.nx - 1, i1), by: 1) {
                let k = i + grid.nx * j
                guard grid.kappa[k] > 0, allowed.map({ $0.contains(regions[k]) }) ?? true else { continue }
                let d = simd_distance(grid.centre(k), site)
                guard d <= radius * h else { continue }
                cells.append(k); vols.append(grid.kappa[k] * h * h); ws.append(grid.kappa[k] / (d + 0.5 * h))
            } }
            if !cells.isEmpty { return (cells, vols, ws) }
        }
        return ([], [], [])
    }

    private mutating func add(_ d: Deposit, cells: [Int]) {
        let vol = grid.h * grid.h
        for (k, inc) in zip(cells, d.increments) where inc.mass != 0 || inc.totalEnergy != 0 || inc.momentum != .zero {
            let w = grid.kappa[k] * vol
            grid.rho[k] += inc.mass / w; grid.mx[k] += inc.momentum.x / w; grid.my[k] += inc.momentum.y / w
            grid.en[k] += inc.totalEnergy / w; grid.tr[k] += inc.mass / w
            deposited.mass += inc.mass; deposited.energy += inc.totalEnergy
        }
    }

    /// Places burnt material in the gas next to where it burnt (only gas joined to the charge's own outline), or keeps it
    /// waiting until such gas exists. Waiting gas goes first.
    mutating func place(_ removed: [(charge: Int, removed: RemovedMaterial, site: Point)]) {
        let regions = GasFlowState.regions(grid)
        func chargeRegions(_ k: Int) -> Set<Int> {
            let r = ranges[charges[k].part]
            var out = Set<Int>()
            for p in pieces where p.a >= r.base && p.a < r.base + r.count { out.insert(regions[p.cell]) }
            return out
        }
        var touched = false
        for k in charges.indices where charges[k].pending.mass > 0 {
            var allowed: Set<Int>? = chargeRegions(k)
            if allowed!.isEmpty { allowed = nil }   // nothing left to touch: the space it burnt out of is gas now
            let r = recipients(near: charges[k].pendingSite, regions: regions, allowed: allowed)
            let probe = RemovedMaterial(nodeMass: [0], nodeVelocity: [.zero], internalEnergyPerMass: 0, releasedChemicalEnergy: 0)
            guard let weights = ImpactPhysics.deposit(probe, recipientVolumes: r.volumes, weights: r.weights) else { continue }
            let d = charges[k].pending.release(into: weights)
            add(d, cells: r.cells)
            touched = true
        }
        for item in removed {
            let allowed = chargeRegions(item.charge)
            let r = recipients(near: item.site, regions: regions, allowed: allowed)
            if let d = OpenGasScene.depositOrStore(item.removed, volumes: r.volumes, weights: r.weights, pending: &charges[item.charge].pending) {
                add(d, cells: r.cells)
                touched = true
            } else {
                charges[item.charge].pendingSite = item.site
            }
        }
        if touched { grid.equalizeGroups() }
    }

    // MARK: forces

    /// Gas push on every body's nodes for the next step (gauge pressure; charges pushed as a whole), held in `held`.
    mutating func computeForces(positions: [[Point]], velocities: [[Point]], masses: [[Double]]) {
        let n = grid.nx * grid.ny
        var nsum = [Point](repeating: .zero, count: n)
        var wvn = [Double](repeating: 0, count: n), ln = wvn
        let vel = gasVelocities(velocities)
        for p in pieces {
            let v = (1 - p.tMid) * vel[p.a] + p.tMid * vel[p.b]
            nsum[p.cell] += p.len * p.normal
            wvn[p.cell] += simd_dot(v, p.normal) * p.len
            ln[p.cell] += p.len
        }
        var cellP = [Double](repeating: 0, count: n)
        for k in 0..<n where ln[k] > 0 {
            if grid.sliver[k] { cellP[k] = outside; continue }
            let r = grid.rho[k], u = Point(grid.mx[k], grid.my[k]) / r
            let pr = max(grid.pressure(k), GasFlowGrid.pFloor)
            let nl = simd_length(nsum[k])
            if nl < 1e-9 * ln[k] { cellP[k] = pr; continue }
            cellP[k] = GasFlowGrid.pistonPressure(rho: r, u: simd_dot(u, nsum[k] / nl), p: pr, wallU: wvn[k] / ln[k], gamma: grid.gamma)
        }
        pieceForce = pieces.map { grid.sliver[$0.cell] ? 0 : cellP[$0.cell] * $0.len }
        held = positions.map { Array(repeating: .zero, count: $0.count) }
        var nets = [Point](repeating: .zero, count: positions.count)
        for p in pieces where !grid.sliver[p.cell] {
            let f = (cellP[p.cell] - outside) * p.len * p.normal
            let a = bodyOf(p.a), b = bodyOf(p.b)
            if anchors[a.body] != nil { nets[a.body] += f; continue }
            held[a.body][a.node] += (1 - p.tMid) * f
            held[b.body][b.node] += p.tMid * f
        }
        for c in charges {
            let i = c.part
            let total = masses[i].reduce(0, +)
            held[i] = masses[i].map { total > 0 ? nets[i] * ($0 / total) : .zero }
        }
        heldMass = masses
    }

    /// The anchors need the meshes; keep the last ones used for geometry.
    private var anchorMeshes: [Mesh] = []
    /// Each body's outline edges, rebuilt only when its mesh changes (a crack opened).
    private var edgeCache: [Int: (version: Int, count: Int, edges: [Edge])] = [:]
    private func gasVelocities(_ velocities: [[Point]]) -> [Point] { gasNodes(velocities, meshes: anchorMeshes) }


    /// The held push in each body's current numbering: a body whose nodes split this step shares its parent's push by mass.
    func heldForces(masses: [[Double]], sources: [Int: [Int]]) -> [[Point]] {
        held.indices.map { i in
            guard let src = sources[i] else { return held[i] }
            return src.enumerated().map { k, s in held[i][s] * (masses[i][k] / heldMass[i][s]) }
        }
    }

    // MARK: gas step

    /// Moves the gas over one solid step while the walls move from x0 to x1 (current numbering; `sources` maps split
    /// nodes to the node they came from). The gas pays exactly the work the bodies receive from the held push, plus
    /// the work against the even outside air.
    mutating func advance(x0: [[Point]], x1: [[Point]], forces: [[Point]], sources: [Int: [Int]], dt T: Double) -> Bool {
        let area = grid.h * grid.h
        // Per-node displacement in the numbering the pieces were built with (first daughter of each split node).
        var disp0: [[Point]] = x0.indices.map { i in zip(x1[i], x0[i]).map { $0 - $1 } }
        for (i, src) in sources {
            var first = [Int](repeating: -1, count: held[i].count)
            for (k, s) in src.enumerated() where first[s] < 0 { first[s] = k }
            disp0[i] = first.map { $0 >= 0 ? disp0[i][$0] : .zero }
        }
        let moved = gasNodes(disp0, meshes: anchorMeshes)
        let disp: [Point] = pieces.map { p in (1 - p.tMid) * moved[p.a] + p.tMid * moved[p.b] }
        // Work the bodies receive (gauge push held over the step) and what the pieces would charge at gauge pressure.
        var got = 0.0
        for i in forces.indices { for (k, f) in forces[i].enumerated() { got += simd_dot(f, x1[i][k] - x0[i][k]) } }
        var local = 0.0, len = 0.0
        for (q, p) in pieces.enumerated() where !grid.sliver[p.cell] {
            local += (pieceForce[q] - outside * p.len) * simd_dot(p.normal, disp[q]); len += p.len
        }
        let shift: [Double] = pieces.map { p in grid.sliver[p.cell] || len == 0 ? 0 : (got - local) * p.len / len }
        var e = 0.0
        var count = 0
        while e < T * (1 - 1e-12) {
            var d = min(grid.maxStableDt(), T - e)
            guard d.isFinite, d > 0, count < 5000 else { failure = "gas step \(d) after \(count) substeps"; return false }
            let saved = grid
            var ok = false
            for attempt in 0..<4 {
                let clamps = grid.floorClamps
                grid.fluxStep(d)
                let share = d / T
                for (q, p) in pieces.enumerated() {
                    let f = pieceForce[q]
                    grid.xm[p.cell] -= f * p.normal.x * d / area
                    grid.xn[p.cell] -= f * p.normal.y * d / area
                    grid.xe[p.cell] -= (f * simd_dot(p.normal, disp[q]) + shift[q]) * share / area
                }
                var pre = SIMD4<Double>.zero
                for k in 0..<(grid.nx * grid.ny) where grid.kappa[k] > 0 { pre += SIMD4(grid.xr[k], grid.xm[k], grid.xn[k], grid.xe[k]) }
                let out0 = SIMD2(grid.outMass, grid.outEnergy)
                grid.finish()
                if grid.floorClamps == clamps && !grid.hasNaN() { ok = true; break }
                if attempt == 3 && !grid.hasNaN() {
                    var post = SIMD4<Double>.zero
                    for k in 0..<(grid.nx * grid.ny) where grid.kappa[k] > 0 {
                        post += grid.kappa[k] * SIMD4(grid.rho[k], grid.mx[k], grid.my[k], grid.en[k])
                    }
                    let dOut = SIMD2(grid.outMass, grid.outEnergy) - out0
                    let change = (post - pre) * area + SIMD4(dOut.x, 0, 0, dOut.y)
                    repairMass += change[0]; repairEnergy += change[3]
                    ok = true
                    break
                }
                grid = saved
                d *= 0.5
                retries += 1
            }
            guard ok else { failure = "gas NaN after 3 halvings"; return false }
            e += d
            count += 1
        }
        substeps += count
        for (q, p) in pieces.enumerated() where !grid.sliver[p.cell] { swept += p.len * simd_dot(p.normal, disp[q]) }
        return true
    }
}
