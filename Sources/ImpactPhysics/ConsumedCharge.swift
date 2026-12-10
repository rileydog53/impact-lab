import Foundation
import simd

// Consumed free-standing charge (J6).
//
// Design (smallest change, nothing existing is edited): a scene-level "open gas" grid with no host cavity. Every body's
// outline goes into one `GasFlowGrid` that starts as still outside air everywhere. A charge body is an ordinary
// triangle mesh made of one energetic category (`PocketFill`). Once triggered, `BurnFront` gives each triangle's
// remaining share f; each solid step the burnt share leaves the solid (element mass and stiffness both scale by f, so the
// solid's stable step does not change), and its mass, momentum (from nodal velocities), kinetic, elastic and chemical
// energy go into the open gas cells next to it through `deposit(...)`, or into a `PendingInventory` when no open cell
// joined to the charge's own gas is near. Triangles under 1e-3 retire whole. The gas then pushes every body.
//
// Kept apart: the solver computes the gas flow, the burn front and the pushes; the front speeds are the category's
// typical front speed (`PocketFill.frontSpeed`). The fast one (4,000 m/s) is checked against a source for a LARGE charge
// (Bohanek et al., Energies 16 (2023) 1744, cited there); real small charges run slower. The slow ones are UNCHECKED and
// sped up on purpose, see there.
// The charge's own stiffness is a guess too. Nothing here is checked against experiments.
//
// Simplifications (labelled, not hidden):
// - The gas pushes the charge as a whole: the net gas force on the charge is shared over its nodes by mass, so a burning
//   surface with almost no mass left is not crushed by its own gas. The gas is charged exactly the work those forces do.
// - The burnt gas and the outside air are one kind of gas (as in the existing flowing-gas model).
// - Bodies do not touch each other here (no contact): scenes keep gaps.
// - This engine is not yet wired into `AssemblySimulation`, scene files or the app; it runs headless from ImpactCheck.

/// Scene-file settings of a body that is a charge (J7): the body is made of an energetic fill and burns away into gas.
/// Saved as the part's `charge` field; nil on every body saved before J7.
public struct ChargeBody: Codable, Equatable, Sendable {
    /// Category id (`PocketFill.categoryIDs`, e.g. "fast-charge").
    public var fill: String
    /// What sets it off: a timer (`time`, seconds), an impact (`shock`, pascals), heat (`temperature`, kelvin) or a
    /// nearby charge (`neighbor`, metres). Same words and units as a cavity fill's release.
    public var trigger: GasPocket.Trigger
    public var triggerValue: Double
    /// How fast the burning front moves (m/s); nil uses the category's typical value.
    public var frontSpeed: Double?
    /// Fast categories only: which way the front sweeps (body frame); nil runs it along +x from the lowest-x point.
    public var sweepDirection: Point?

    public init(fill: String = "fast-charge", trigger: GasPocket.Trigger = .time, triggerValue: Double? = nil,
                frontSpeed: Double? = nil) {
        self.fill = fill
        self.trigger = trigger
        self.triggerValue = triggerValue ?? GasPocket.Release.typicalTriggerValue(trigger, fill: fill) ?? 0
        self.frontSpeed = frontSpeed
    }

    private enum CodingKeys: String, CodingKey { case fill, trigger, triggerValue, frontSpeed, sweepDirection }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fill = try c.decodeIfPresent(String.self, forKey: .fill) ?? "fast-charge"
        guard PocketFill(id: fill) != nil else {
            throw DecodingError.dataCorruptedError(forKey: .fill, in: c, debugDescription:
                "unknown charge fill \"\(fill)\"; use one of \(PocketFill.categoryIDs.joined(separator: ", "))")
        }
        trigger = try c.decodeIfPresent(GasPocket.Trigger.self, forKey: .trigger) ?? .time
        guard trigger != .wallStress else {
            throw DecodingError.dataCorruptedError(forKey: .trigger, in: c, debugDescription:
                "a charge body is set off by time, shock, temperature or neighbor (wallStress is for cavity fills)")
        }
        triggerValue = try c.decodeIfPresent(Double.self, forKey: .triggerValue)
            ?? GasPocket.Release.typicalTriggerValue(trigger, fill: fill) ?? 0
        frontSpeed = try c.decodeIfPresent(Double.self, forKey: .frontSpeed)
        if let v = frontSpeed, !(v > 0 && v.isFinite) {
            throw DecodingError.dataCorruptedError(forKey: .frontSpeed, in: c, debugDescription: "frontSpeed must be a positive speed in m/s")
        }
        sweepDirection = try c.decodeIfPresent(Point.self, forKey: .sweepDirection)
        if let d = sweepDirection, !(simd_length(d) > 0) {
            throw DecodingError.dataCorruptedError(forKey: .sweepDirection, in: c, debugDescription: "sweepDirection must not be [0, 0]")
        }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(fill, forKey: .fill)
        try c.encode(trigger, forKey: .trigger)
        try c.encode(triggerValue, forKey: .triggerValue)
        try c.encodeIfPresent(frontSpeed, forKey: .frontSpeed)
        try c.encodeIfPresent(sweepDirection, forKey: .sweepDirection)
    }

    /// The category this charge is made of.
    public var pocketFill: PocketFill? { PocketFill(id: fill) }
    /// The front speed it burns at (m/s).
    public var speed: Double? { frontSpeed ?? pocketFill?.typicalFrontSpeed }

    /// Plain-words note shown with a charge body. The app's own runs do not burn charges yet (J7): the body runs as a
    /// plain solid there, so this says so rather than let the numbers pass as a charge's.
    public static let appRunNote = "Note: this body is set as a charge. In this version the app's own runs still treat it as a plain solid: it does not burn, make gas or push anything yet. The burning charge runs in the headless check (ImpactCheck --charge-scene). Its numbers in an app run are not a charge's."
}

/// A charge body: which energetic category it is made of and when it starts burning.
package struct ConsumedCharge: Sendable {
    package var fill: PocketFill
    /// Time (s) the burn starts (the time trigger; heat, shock and neighbour triggers are not wired here yet).
    package var triggerTime: Double
    /// For a fast category, where the front starts (material coordinates) and which way it runs. Nil: from the charge's
    /// lowest-x point, running +x.
    package var sweepOrigin: Point?
    package var sweepDirection = Point(1, 0)
    /// The charge's own stiffness: a GUESS (a stiff polymer-bound solid), not from any sheet.
    package var young = 5e9
    package var poisson = 0.3

    package init(fill: PocketFill, triggerTime: Double = 0) {
        self.fill = fill
        self.triggerTime = triggerTime
    }

    /// Front speed (m/s) set on this charge; nil uses the fill's typical value (`PocketFill.typicalFrontSpeed`).
    package var frontSpeed: Double?
    /// The front speed this charge burns at (m/s). J7: its own setting, independent of the burn time and the charge's size.
    package var speed: Double { frontSpeed ?? fill.typicalFrontSpeed }

    /// Fast categories ("fast high-pressure pulse", `PocketFill.sweepsAcross`) sweep a straight front across the charge;
    /// the rest burn inward from every exposed edge. Both move at `speed`, whatever the charge's size. (Before J7 the speed
    /// was the burn time spread over the charge's size, so a 6 mm fast charge swept at only 300 m/s.)
    package func burnMode(reference: [Point]) -> BurnFront.Mode {
        if fill.sweepsAcross {
            let d = simd_normalize(sweepDirection)
            let origin = sweepOrigin ?? reference.min { simd_dot($0, d) < simd_dot($1, d) }!
            return .sweep(origin: origin, direction: d, speed: speed)
        }
        return .regression(speed: speed)
    }
}

/// One body in an open-gas scene.
package struct OpenGasBody: Sendable {
    /// Stable key: bodies are always processed in this order, so the order they are given in does not matter.
    package let key: Int
    package let full: Mesh
    package let material: Material
    package let fixed: Bool
    package var position: [Point]
    package var velocity: [Point]
    package var charge: ConsumedCharge?

    package init(key: Int, mesh: Mesh, material: Material, fixed: Bool = false, velocity: Point = .zero, charge: ConsumedCharge? = nil) {
        self.key = key
        full = mesh
        self.material = material
        self.fixed = fixed
        position = mesh.reference
        self.velocity = Array(repeating: velocity, count: mesh.reference.count)
        self.charge = charge
    }

    /// A body made of whole squares of a lattice (cell size `size`, lower-left corner `origin`): `cells` are (column, row).
    /// Corners shared by squares are one node, so frames and blocks come out as one connected mesh.
    package static func latticeMesh(_ cells: [(Int, Int)], size: Double, origin: Point = .zero) -> Mesh {
        var index: [SIMD2<Int>: Int] = [:]
        var reference: [Point] = []
        func node(_ i: Int, _ j: Int) -> Int {
            let key = SIMD2(i, j)
            if let k = index[key] { return k }
            index[key] = reference.count
            reference.append(origin + size * Point(Double(i), Double(j)))
            return reference.count - 1
        }
        var triangles: [(Int, Int, Int)] = []
        for (i, j) in cells.sorted(by: { ($0.1, $0.0) < ($1.1, $1.0) }) {
            let a = node(i, j), b = node(i + 1, j), c = node(i + 1, j + 1), d = node(i, j + 1)
            if (i + j) % 2 == 0 { triangles += [(a, b, c), (a, c, d)] } else { triangles += [(a, b, d), (b, c, d)] }
        }
        return Mesh(reference: reference, triangles: triangles, boundary: outline(triangles))
    }

    static func outline(_ triangles: [(Int, Int, Int)]) -> [Edge] {
        var half = Set<SIMD2<Int>>()
        for t in triangles { half.insert(SIMD2(t.0, t.1)); half.insert(SIMD2(t.1, t.2)); half.insert(SIMD2(t.2, t.0)) }
        var out: [Edge] = []
        for t in triangles {
            for (a, b) in [(t.0, t.1), (t.1, t.2), (t.2, t.0)] where !half.contains(SIMD2(b, a)) { out.append(Edge(a, b)) }
        }
        return out
    }
}

/// Settings for the open gas.
package struct OpenGasSettings: Sendable {
    package var cellSize: Double
    /// Cells of still air around the bodies on each side.
    package var marginCells = 6
    package var outsidePressure = 101_325.0
    package var molarMass = 0.029
    package var gamma = 1.4
    /// Solid step as a share of the smallest element's wave-crossing time.
    package var solidCourant = 0.3
    /// Where the grid sits, as a share of a cell (default: the pocket grid's irrational shift, so straight edges do not
    /// lie on grid lines). A check may centre a mirror-symmetric scene on the grid instead.
    package var gridShift = Point(0.318_309_886, 0.271_828_183)
    /// Test knob: when false the gas does not push the charge (the uniform-velocity strip check).
    package var gasPushesCharge = true
    package init(cellSize: Double) { self.cellSize = cellSize }
}

/// Books of an open-gas run (per metre of depth).
package struct OpenGasBooks: Sendable {
    package var solidMass = 0.0, gasMass = 0.0, ventedMass = 0.0, lostMass = 0.0, addedMass = 0.0, pendingMass = 0.0
    package var solidMomentum = Point.zero, gasMomentum = Point.zero, fixedImpulse = Point.zero, pendingMomentum = Point.zero
    /// Push of the even outside air on outlines (summed over time); zero up to roundoff on closed outlines.
    package var outsideImpulse = Point.zero
    package var kinetic = 0.0, elastic = 0.0, gasStored = 0.0, vented = 0.0, lostEnergy = 0.0, addedEnergy = 0.0
    package var pendingEnergy = 0.0
    package var released = 0.0
    package var chargeArea = 0.0
    package var stableStep = 0.0
    package init() {}

    package var totalMass: Double { solidMass + gasMass + ventedMass + lostMass - addedMass + pendingMass }
    package var totalMomentum: Point { solidMomentum + gasMomentum + fixedImpulse + pendingMomentum + outsideImpulse }
    /// Energy now minus chemical energy let out: constant if the books close.
    package var balance: Double { kinetic + elastic + gasStored + vented + lostEnergy - addedEnergy + pendingEnergy - released }
}

private struct ChargeBurn {
    var front: BurnFront?
    var fraction: [Double]
    var pending = PendingInventory()
    var pendingSite = Point.zero
    var flushes = 0
    var stores = 0
}

/// Bodies and the open gas around them, stepped together.
package struct OpenGasScene {
    package private(set) var bodies: [OpenGasBody]
    package let settings: OpenGasSettings
    package private(set) var time = 0.0
    package private(set) var dt = 0.0
    package private(set) var steps = 0
    package private(set) var gasSubsteps = 0, retries = 0, retiredElements = 0
    /// Why the last failed step failed.
    package private(set) var failure = ""
    /// Everything deposited so far (from `deposit` and pending flushes), for the checks.
    package private(set) var deposited = (mass: 0.0, momentum: Point.zero, energy: 0.0)
    package var pendingStores: Int { burns.compactMap { $0 }.reduce(0) { $0 + $1.stores } }
    package var pendingFlushes: Int { burns.compactMap { $0 }.reduce(0) { $0 + $1.flushes } }

    var grid: GasFlowGrid
    private var burns: [ChargeBurn?]
    private var live: [[Bool]]                 // per body, per full-mesh triangle
    private var liveBody: [Body?]              // compacted live body, nil if none left
    private var liveNodes: [[Int]]             // compacted index -> full node index
    private var internalForce: [[Point]]       // full numbering
    private var gasForce: [[Point]]            // full numbering
    private var elasticEnergy: [Double]
    private var pieces: [GasWallPiece] = []
    private var pieceForce: [Double] = []
    private var pieceShift: [Double] = []      // energy correction per piece (charge pieces: gas pays the shared force's work)
    private var ranges: [(base: Int, count: Int)] = []
    /// For a charge, the gas sees what is left of it: its outline clipped by the burn front's half-planes, each corner
    /// tied to a live triangle (barycentric weights), so it moves with the solid during a step.
    private var anchors: [[(element: Int, w: SIMD3<Double>)]?] = []
    private var chargeLoops: [[Point]?] = []
    private let gasR: Double
    private var ledgerOffset = 0.0
    private var swept = 0.0
    private var lostMass = 0.0, lostEnergy = 0.0, addedMass = 0.0, addedEnergy = 0.0
    private var outsideImpulse = Point.zero, fixedImpulse = Point.zero
    private var released = 0.0
    package private(set) var repairMass = 0.0, repairEnergy = 0.0, repairMomentum = Point.zero, acceptedClamps = 0
    /// Built from a saved scene: what was changed to fit this engine (J7).
    package var sceneNotes: [String] = []

    package init(bodies given: [OpenGasBody], settings: OpenGasSettings) {
        let bodies = given.sorted { $0.key < $1.key }
        self.bodies = bodies
        self.settings = settings
        gasR = GasPocket.gasConstant / settings.molarMass
        let h = settings.cellSize
        let all = bodies.flatMap(\.position)
        let lo = all.reduce(Point(repeating: .infinity)) { simd_min($0, $1) }
        let hi = all.reduce(Point(repeating: -.infinity)) { simd_max($0, $1) }
        let margin = Double(settings.marginCells) * h
        let origin = lo - Point(repeating: margin) - h * settings.gridShift
        let nx = Int(((hi.x - lo.x + 2 * margin) / h).rounded(.up)) + 1
        let ny = Int(((hi.y - lo.y + 2 * margin) / h).rounded(.up)) + 1
        grid = GasFlowGrid(nx: nx, ny: ny, h: h, origin: origin, gamma: settings.gamma)
        burns = bodies.map { b in b.charge.map { _ in ChargeBurn(fraction: Array(repeating: 1, count: b.full.elements.count)) } }
        live = bodies.map { Array(repeating: true, count: $0.full.elements.count) }
        liveBody = Array(repeating: nil, count: bodies.count)
        liveNodes = Array(repeating: [], count: bodies.count)
        internalForce = bodies.map { Array(repeating: .zero, count: $0.position.count) }
        gasForce = internalForce
        elasticEnergy = Array(repeating: 0, count: bodies.count)
        for i in bodies.indices { rebuildBody(i) }
        chargeLoops = bodies.map { $0.charge == nil ? nil : Self.loop($0.full) }
        anchors = Array(repeating: nil, count: bodies.count)
        let airRho = settings.outsidePressure / (gasR * 293.15)
        let airE = settings.outsidePressure / (settings.gamma - 1)
        grid.ambientRho = airRho
        grid.ambientEnergy = airE
        rebuildGeometry(remap: false)
        for k in 0..<(nx * ny) where grid.kappa[k] > 0 {
            grid.rho[k] = airRho; grid.mx[k] = 0; grid.my[k] = 0; grid.en[k] = airE; grid.tr[k] = 0
        }
        grid.equalizeGroups()
        ledgerOffset = grid.totals().energy
        dt = stableSolidStep()
        for i in bodies.indices { _ = computeInternal(i) }
        computeGasForces()
    }

    // MARK: bodies

    private func materials(_ i: Int, fractions: [Double]?) -> [Material] {
        let b = bodies[i]
        if let c = b.charge {
            let rho = c.fill.density ?? b.material.density
            return fractions!.map { f in var m = Material(young: c.young * f, density: rho * f, poisson: c.poisson); m.provenance = nil; return m }
        }
        return Array(repeating: b.material, count: b.full.elements.count)
    }

    private mutating func rebuildBody(_ i: Int) {
        let b = bodies[i]
        let tris = b.full.elements.indices.filter { live[i][$0] }
        guard !tris.isEmpty else { liveBody[i] = nil; liveNodes[i] = []; return }
        var map: [Int: Int] = [:]
        var nodes: [Int] = []
        func local(_ n: Int) -> Int { if let k = map[n] { return k }; map[n] = nodes.count; nodes.append(n); return nodes.count - 1 }
        var triangles: [(Int, Int, Int)] = []
        for t in tris { let e = b.full.elements[t]; triangles.append((local(e.a), local(e.b), local(e.c))) }
        let mesh = Mesh(reference: nodes.map { b.full.reference[$0] }, triangles: triangles, boundary: OpenGasBody.outline(triangles))
        let mats = materials(i, fractions: burns[i]?.fraction)
        let body = Body(mesh: mesh, material: b.material, position: nodes.map { b.position[$0] }, velocity: .zero,
                        elementMaterials: tris.map { mats[$0] }, velocityPerturbation: nodes.map { b.velocity[$0] })
        liveBody[i] = body
        liveNodes[i] = nodes
    }

    /// Elastic forces at the current positions (full numbering); returns the elastic energy.
    @discardableResult private mutating func computeInternal(_ i: Int) -> Double {
        internalForce[i] = Array(repeating: .zero, count: bodies[i].position.count)
        guard let body = liveBody[i], !bodies[i].fixed else { elasticEnergy[i] = 0; return 0 }
        let w = elastic(i, body)
        elasticEnergy[i] = w.energy
        for (k, n) in liveNodes[i].enumerated() { internalForce[i][n] = w.force[k] }
        return w.energy
    }

    private func elastic(_ i: Int, _ body: Body) -> (force: [Point], energy: Double) {
        var f = [Point](repeating: .zero, count: body.position.count)
        var strain = [Double](repeating: 0, count: body.mesh.elements.count)
        var history: ElementHistory? = nil
        let pos = liveNodes[i].map { bodies[i].position[$0] }
        let e = Simulation.assemble(body: body, position: pos, forces: &f, strain: &strain, history: &history)
        return (f, e?.elastic ?? .nan)
    }

    /// Largest stable solid step: wave crossing of the smallest element. Mass and stiffness scale together as a charge
    /// burns, so this does not shrink (retired elements only drop out).
    package func stableSolidStep() -> Double {
        var best = Double.infinity
        for (i, b) in bodies.enumerated() where !b.fixed {
            let mats = materials(i, fractions: burns[i]?.fraction)
            for (t, e) in b.full.elements.enumerated() where live[i][t] {
                let r = b.full.reference
                let longest = max(simd_distance(r[e.a], r[e.b]), simd_distance(r[e.b], r[e.c]), simd_distance(r[e.c], r[e.a]))
                best = min(best, (2 * e.area / longest) / mats[t].waveSpeed)
            }
        }
        return settings.solidCourant * best
    }

    private func nodeMass(_ i: Int) -> [Double] {
        var m = [Double](repeating: 0, count: bodies[i].position.count)
        if let body = liveBody[i] { for (k, n) in liveNodes[i].enumerated() { m[n] = body.mass[k] } }
        return m
    }

    // MARK: step

    /// One solid step (gas subcycled inside it). Returns false if the gas or the solid failed.
    package mutating func step() -> Bool {
        let h = dt
        let x0 = bodies.map(\.position)
        let masses = bodies.indices.map(nodeMass)
        // Drift.
        for i in bodies.indices where !bodies[i].fixed {
            for n in liveNodes[i] {
                let a = (internalForce[i][n] + gasForce[i][n]) / masses[i][n]
                bodies[i].position[n] += h * (bodies[i].velocity[n] + 0.5 * h * a)
                guard bodies[i].position[n].x.isFinite, bodies[i].position[n].y.isFinite else { failure = "solid position not finite"; return false }
            }
        }
        // Gas over the step, walls where they started, held pushes; the gas pays the work the solid receives.
        guard advanceGas(h, x0: x0) else { return false }
        // Kick.
        let oldInternal = internalForce
        for i in bodies.indices where !bodies[i].fixed { _ = computeInternal(i) }
        for i in bodies.indices where !bodies[i].fixed {
            for n in liveNodes[i] {
                bodies[i].velocity[n] += (0.5 * h / masses[i][n]) * (oldInternal[i][n] + internalForce[i][n]) + (h / masses[i][n]) * gasForce[i][n]
            }
        }
        // Impulse on fixed bodies (rigid, immovable): kept so the momentum books close.
        for i in bodies.indices where bodies[i].fixed { for f in gasForce[i] { fixedImpulse += h * f } }
        time += h
        steps += 1
        // Burn, then the new outline, the deposit and the next pushes.
        var removedAll: [(body: Int, removed: RemovedMaterial, site: Point)] = []
        for i in bodies.indices where burns[i] != nil { removedAll += burn(i) }
        rebuildGeometry(remap: true)
        depositAll(removedAll)
        computeGasForces()
        if grid.hasNaN() { failure = "gas NaN after deposit" }
        return !grid.hasNaN()
    }

    private mutating func burn(_ i: Int) -> [(body: Int, removed: RemovedMaterial, site: Point)] {
        guard var b = burns[i], let charge = bodies[i].charge, time > charge.triggerTime else { return [] }
        let full = bodies[i].full
        if b.front == nil {
            let tris = full.elements.map { [full.reference[$0.a], full.reference[$0.b], full.reference[$0.c]] }
            let edges = full.boundary.map { (full.reference[$0.a], full.reference[$0.b]) }
            b.front = BurnFront(triangles: tris, exposedEdges: edges, mode: charge.burnMode(reference: full.reference))
        }
        let t = time - charge.triggerTime
        let rho = charge.fill.density ?? bodies[i].material.density
        let chemical = (charge.fill.energyPerKilogram ?? 0) * charge.fill.gasShare
        var next = b.fraction
        var changed = false
        var retire = false
        for e in full.elements.indices where live[i][e] {
            var f = b.front!.remainingFraction(triangle: e, at: t)
            f = min(f, b.fraction[e])
            if f < 1e-3 { f = 0; retire = true }
            if f != b.fraction[e] { next[e] = f; changed = true }
        }
        guard changed else { burns[i] = b; return [] }
        // Elastic energy the burnt share held (same positions, before and after the scaling).
        let before = elasticEnergy[i]
        let previous = b.fraction
        b.fraction = next
        burns[i] = b
        if retire { for e in full.elements.indices where live[i][e] && next[e] == 0 { live[i][e] = false; retiredElements += 1 } }
        rebuildBody(i)
        let after = computeInternal(i)
        var out: [(body: Int, removed: RemovedMaterial, site: Point)] = []
        var removedMass = 0.0
        for e in full.elements.indices where previous[e] != next[e] { removedMass += rho * full.elements[e].area * (previous[e] - next[e]) }
        let elasticPerMass = removedMass > 0 ? max(0, before - after) / removedMass : 0
        for e in full.elements.indices where previous[e] != next[e] {
            let el = full.elements[e]
            let share = rho * el.area * (previous[e] - next[e]) / 3
            let v = bodies[i].velocity
            let removed = RemovedMaterial(nodeMass: [share, share, share], nodeVelocity: [v[el.a], v[el.b], v[el.c]],
                                          internalEnergyPerMass: elasticPerMass, releasedChemicalEnergy: 3 * share * chemical)
            released += 3 * share * chemical
            let site = (bodies[i].position[el.a] + bodies[i].position[el.b] + bodies[i].position[el.c]) / 3
            out.append((i, removed, site))
        }
        return out
    }

    // MARK: gas

    /// The outline of a one-piece mesh as a closed loop of material points (solid on the left).
    static func loop(_ mesh: Mesh) -> [Point] {
        var next: [Int: Int] = [:]
        for e in mesh.boundary { next[e.a] = e.b }
        let start = mesh.boundary.map(\.a).min()!
        var out = [mesh.reference[start]]
        var k = next[start]!
        while k != start, out.count <= mesh.boundary.count { out.append(mesh.reference[k]); k = next[k]! }
        return out
    }

    /// Sutherland-Hodgman clip of a loop against dot(p, n) >= c.
    static func clip(_ poly: [Point], normal n: Point, threshold c: Double) -> [Point] {
        guard poly.count >= 3 else { return [] }
        var out: [Point] = []
        var prev = poly[poly.count - 1], pd = simd_dot(prev, n) - c
        for cur in poly {
            let cd = simd_dot(cur, n) - c
            if cd >= 0 {
                if pd < 0 { out.append(prev + (pd / (pd - cd)) * (cur - prev)) }
                out.append(cur)
            } else if pd >= 0 {
                out.append(prev + (pd / (pd - cd)) * (cur - prev))
            }
            prev = cur; pd = cd
        }
        return out
    }

    /// What is left of charge `i` (material coordinates) at the current time.
    private func remainingOutline(_ i: Int) -> [Point] {
        guard var poly = chargeLoops[i] ?? nil, let charge = bodies[i].charge else { return [] }
        let t = time - charge.triggerTime
        guard t > 0 else { return poly }
        let full = bodies[i].full
        switch charge.burnMode(reference: full.reference) {
        case .sweep(let origin, let direction, let speed):
            let d = simd_normalize(direction)
            poly = Self.clip(poly, normal: d, threshold: simd_dot(origin, d) + speed * t)
        case .regression(let speed):
            for e in full.boundary {
                let a = full.reference[e.a], b = full.reference[e.b]
                let n = simd_normalize(Point(-(b.y - a.y), b.x - a.x))
                poly = Self.clip(poly, normal: n, threshold: simd_dot(a, n) + speed * t)
                if poly.count < 3 { return [] }
            }
        }
        // Drop repeated corners.
        var clean: [Point] = []
        let tiny = 1e-9 * settings.cellSize
        for p in poly where clean.last.map({ simd_distance($0, p) > tiny }) ?? true { clean.append(p) }
        while clean.count > 1, simd_distance(clean[0], clean[clean.count - 1]) <= tiny { clean.removeLast() }
        return clean.count >= 3 ? clean : []
    }

    /// Ties a material point to a live triangle of body `i` (the one containing it, else the nearest by its weights).
    private func anchor(_ p: Point, body i: Int) -> (element: Int, w: SIMD3<Double>) {
        let full = bodies[i].full
        var best = (element: -1, w: SIMD3<Double>.zero), worst = -Double.infinity
        for (k, e) in full.elements.enumerated() where live[i][k] {
            let off = p - full.reference[e.a]
            let b = simd_dot(off, e.g1), c = simd_dot(off, e.g2)
            let w = SIMD3(1 - b - c, b, c)
            let m = w.min()
            if m >= -1e-10 { return (k, simd_max(w, .zero) / simd_max(w, .zero).sum()) }
            if m > worst { worst = m; best = (k, w) }
        }
        let w = simd_max(best.w, .zero)
        return (best.element, w / w.sum())
    }

    /// Gas-side node positions (or velocities) for given per-body node values: real nodes for ordinary bodies, the
    /// anchored outline corners for charges.
    private func gasNodes(_ values: [[Point]]) -> [Point] {
        var out: [Point] = []
        for i in bodies.indices {
            if let a = anchors[i] {
                let full = bodies[i].full
                for (k, w) in a { let e = full.elements[k]; out.append(w.x * values[i][e.a] + w.y * values[i][e.b] + w.z * values[i][e.c]) }
            } else {
                out += values[i]
            }
        }
        return out
    }

    private mutating func combinedEdges() -> (edges: [Edge], position: [Point], ranges: [(base: Int, count: Int)]) {
        var edges: [Edge] = []
        var r: [(base: Int, count: Int)] = []
        var base = 0
        for i in bodies.indices {
            if bodies[i].charge != nil {
                let outline = liveBody[i] == nil ? [] : remainingOutline(i)
                anchors[i] = outline.map { anchor($0, body: i) }
                for k in outline.indices { edges.append(Edge(base + k, base + (k + 1) % outline.count)) }
                r.append((base, outline.count))
                base += outline.count
                continue
            }
            anchors[i] = nil
            r.append((base, bodies[i].position.count))
            if let body = liveBody[i] {
                for e in body.mesh.boundary { edges.append(Edge(liveNodes[i][e.a] + base, liveNodes[i][e.b] + base)) }
            }
            base += bodies[i].position.count
        }
        return (edges, gasNodes(bodies.map(\.position)), r)
    }

    private func bodyOf(_ node: Int) -> (body: Int, node: Int) {
        for (i, r) in ranges.enumerated() where node >= r.base && node < r.base + r.count { return (i, node - r.base) }
        fatalError("node outside every body")
    }

    private mutating func rebuildGeometry(remap: Bool) {
        let c = combinedEdges()
        ranges = c.ranges
        let n = grid.nx * grid.ny
        let oldK = grid.kappa, oldAx = grid.ax, oldAy = grid.ay
        pieces = grid.buildGeometry(edges: c.edges, position: c.position)
        guard remap else { grid.forced.removeAll(); grid.buildGroups(); return }
        let h = grid.h, area = h * h
        var amt = [SIMD8<Double>](repeating: .zero, count: n)
        for k in 0..<n where oldK[k] > 0 {
            let w = oldK[k]
            amt[k] = SIMD8(w * grid.rho[k], w * grid.mx[k], w * grid.my[k], w * grid.en[k], w * grid.tr[k], 0, 0, 0)
        }
        grid.forced.removeAll()
        // Swallowed cells hand their gas to the fullest open cell joined to them (as the pocket grid does), else it is lost.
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
            if best >= 0 { amt[best] += amt[k] } else {
                lostMass += amt[k][0] * area; lostEnergy += amt[k][3] * area
                outsideImpulse += Point(amt[k][1], amt[k][2]) * area
            }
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
        // A cell opened with no gas joined to it starts as still outside air; booked as added.
        for k in 0..<n where grid.kappa[k] > 0 && !(grid.rho[k] > GasFlowGrid.rhoFloor) {
            let w = grid.kappa[k] * area
            addedMass += w * (grid.ambientRho - (grid.rho[k].isFinite ? grid.rho[k] : 0))
            addedEnergy += w * (grid.ambientEnergy - (grid.en[k].isFinite ? grid.en[k] : 0))
            outsideImpulse += w * Point(grid.mx[k].isFinite ? grid.mx[k] : 0, grid.my[k].isFinite ? grid.my[k] : 0)
            grid.rho[k] = grid.ambientRho; grid.mx[k] = 0; grid.my[k] = 0; grid.en[k] = grid.ambientEnergy; grid.tr[k] = 0
        }
    }

    /// Open cells that may take a charge's gas: those joined (by open faces) to a cell its own outline touches.
    private func chargeRegions(_ i: Int, regions: [Int]) -> Set<Int> {
        var out = Set<Int>()
        let r = ranges[i]
        for p in pieces where p.a >= r.base && p.a < r.base + r.count { out.insert(regions[p.cell]) }
        return out
    }

    private func recipients(near site: Point, regions: [Int], allowed: Set<Int>) -> (cells: [Int], volumes: [Double], weights: [Double]) {
        let h = grid.h
        for radius in [2.0, 3.0] {
            var cells: [Int] = [], vols: [Double] = [], ws: [Double] = []
            let i0 = Int(floor((site.x - grid.origin.x) / h - radius)), i1 = Int(floor((site.x - grid.origin.x) / h + radius))
            let j0 = Int(floor((site.y - grid.origin.y) / h - radius)), j1 = Int(floor((site.y - grid.origin.y) / h + radius))
            for j in stride(from: max(0, j0), through: min(grid.ny - 1, j1), by: 1) { for i in stride(from: max(0, i0), through: min(grid.nx - 1, i1), by: 1) {
                let k = i + grid.nx * j
                guard grid.kappa[k] > 0, allowed.contains(regions[k]) else { continue }
                let d = simd_distance(grid.centre(k), site)
                guard d <= radius * h else { continue }
                cells.append(k); vols.append(grid.kappa[k] * h * h); ws.append(grid.kappa[k] / (d + 0.5 * h))
            } }
            if !cells.isEmpty { return (cells, vols, ws) }
        }
        return ([], [], [])
    }

    /// Deposit test hook: the same rule, with given recipient volumes (zero volume = covered cell).
    package static func depositOrStore(_ removed: RemovedMaterial, volumes: [Double], weights: [Double],
                                       pending: inout PendingInventory) -> Deposit? {
        if let d = deposit(removed, recipientVolumes: volumes, weights: weights) { return d }
        pending.store(removed)
        return nil
    }

    private mutating func add(_ d: Deposit, cells: [Int]) {
        let vol = grid.h * grid.h
        for (k, inc) in zip(cells, d.increments) where inc.mass != 0 || inc.totalEnergy != 0 || inc.momentum != .zero {
            let w = grid.kappa[k] * vol
            grid.rho[k] += inc.mass / w; grid.mx[k] += inc.momentum.x / w; grid.my[k] += inc.momentum.y / w
            grid.en[k] += inc.totalEnergy / w; grid.tr[k] += inc.mass / w
            deposited.mass += inc.mass; deposited.momentum += inc.momentum; deposited.energy += inc.totalEnergy
        }
    }

    private mutating func depositAll(_ removed: [(body: Int, removed: RemovedMaterial, site: Point)]) {
        guard burns.contains(where: { $0 != nil }) else { return }
        let regions = GasFlowState.regions(grid)
        var touched = Set<Int>()
        // Pending gas first (it waited longest), at the last place it could not go.
        for i in bodies.indices where burns[i] != nil && burns[i]!.pending.mass > 0 {
            var allowed = chargeRegions(i, regions: regions)
            if allowed.isEmpty {
                // Nothing of the charge is left to touch the gas: the space it burnt out of is gas now, so the gas
                // around its last site may take what waited.
                allowed = Set(recipients(near: burns[i]!.pendingSite, regions: regions, allowed: Set(regions)).cells.map { regions[$0] })
            }
            let r = recipients(near: burns[i]!.pendingSite, regions: regions, allowed: allowed)
            let probe = RemovedMaterial(nodeMass: [0], nodeVelocity: [.zero], internalEnergyPerMass: 0, releasedChemicalEnergy: 0)
            guard let weights = deposit(probe, recipientVolumes: r.volumes, weights: r.weights) else { continue }
            let d = burns[i]!.pending.release(into: weights)
            burns[i]!.flushes += 1
            add(d, cells: r.cells)
            touched.formUnion(r.cells)
        }
        for item in removed {
            let i = item.body
            let allowed = chargeRegions(i, regions: regions)
            let r = recipients(near: item.site, regions: regions, allowed: allowed)
            if let d = Self.depositOrStore(item.removed, volumes: r.volumes, weights: r.weights, pending: &burns[i]!.pending) {
                add(d, cells: r.cells)
                touched.formUnion(r.cells)
            } else {
                burns[i]!.pendingSite = item.site
                burns[i]!.stores += 1
            }
        }
        // Merge groups share one state: spread what landed in a group over it (amounts conserved).
        if !touched.isEmpty { grid.equalizeGroups() }
    }

    private mutating func computeGasForces() {
        let n = grid.nx * grid.ny
        let outside = settings.outsidePressure
        var nsum = [Point](repeating: .zero, count: n)
        var wvn = [Double](repeating: 0, count: n), ln = wvn
        let vel = gasNodes(bodies.map(\.velocity))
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
        for i in bodies.indices { gasForce[i] = Array(repeating: .zero, count: bodies[i].position.count) }
        var nets = [Point](repeating: .zero, count: bodies.count)
        for p in pieces where !grid.sliver[p.cell] {
            let f = (cellP[p.cell] - outside) * p.len * p.normal
            let a = bodyOf(p.a), b = bodyOf(p.b)
            if anchors[a.body] != nil { nets[a.body] += f; continue }
            gasForce[a.body][a.node] += (1 - p.tMid) * f
            gasForce[b.body][b.node] += p.tMid * f
        }
        // A charge is pushed as a whole: the net push on what is left of it, shared over its nodes by mass.
        for i in bodies.indices where bodies[i].charge != nil {
            let net = nets[i]
            let m = nodeMass(i)
            let total = m.reduce(0, +)
            gasForce[i] = m.map { settings.gasPushesCharge && total > 0 ? net * ($0 / total) : .zero }
        }
    }

    private mutating func advanceGas(_ T: Double, x0: [[Point]]) -> Bool {
        let area = grid.h * grid.h
        let outside = settings.outsidePressure
        let pos = gasNodes(bodies.map(\.position)), start = gasNodes(x0)
        let disp: [Point] = pieces.map { p in (1 - p.tMid) * (pos[p.a] - start[p.a]) + p.tMid * (pos[p.b] - start[p.b]) }
        // Work the solid receives from the gas this step (gauge forces); per piece, the gas pays its full-pressure share,
        // corrected so the total matches exactly (charges: the shared force's work).
        var shift = [Double](repeating: 0, count: pieces.count)
        for i in bodies.indices where bodies[i].charge != nil {
            let r = ranges[i]
            let idx = pieces.indices.filter { pieces[$0].a >= r.base && pieces[$0].a < r.base + r.count && !grid.sliver[pieces[$0].cell] }
            guard !idx.isEmpty else { continue }
            var got = 0.0
            for (n, f) in gasForce[i].enumerated() { got += simd_dot(f, bodies[i].position[n] - x0[i][n]) }
            var local = 0.0, len = 0.0
            for q in idx { local += (pieceForce[q] - outside * pieces[q].len) * simd_dot(pieces[q].normal, disp[q]); len += pieces[q].len }
            for q in idx { shift[q] = (got - local) * pieces[q].len / len }
        }
        pieceShift = shift
        // Momentum: the gas gets minus the full-pressure push; the solid got the gauge push. The even outside air's
        // share is booked separately (zero on a closed outline, up to roundoff); charges' redistribution conserves the sum.
        for p in pieces where !grid.sliver[p.cell] { outsideImpulse += T * outside * p.len * p.normal }
        var e = 0.0
        var count = 0
        while e < T * (1 - 1e-12) {
            var d = min(grid.maxStableDt(), T - e)
            guard d.isFinite, d > 0, count < 5000 else { failure = "gas step \(d) after \(count) substeps; \(gasDiagnosis())"; return false }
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
                    grid.xe[p.cell] -= (f * simd_dot(p.normal, disp[q]) + pieceShift[q]) * share / area
                }
                var pre = SIMD4<Double>.zero
                for k in 0..<(grid.nx * grid.ny) where grid.kappa[k] > 0 { pre += SIMD4(grid.xr[k], grid.xm[k], grid.xn[k], grid.xe[k]) }
                let out0 = SIMD2(grid.outMass, grid.outEnergy)
                grid.finish()
                if grid.floorClamps == clamps && !grid.hasNaN() { ok = true; break }
                if attempt == 3 && !grid.hasNaN() {
                    // Still not positive after three halvings: keep the step and book the repair's change (reported).
                    var post = SIMD4<Double>.zero
                    for k in 0..<(grid.nx * grid.ny) where grid.kappa[k] > 0 {
                        let w = grid.kappa[k]
                        post += w * SIMD4(grid.rho[k], grid.mx[k], grid.my[k], grid.en[k])
                    }
                    let dOut = SIMD2(grid.outMass, grid.outEnergy) - out0
                    let change = (post - pre) * area + SIMD4(dOut.x, 0, 0, dOut.y)
                    repairMass += change[0]; repairEnergy += change[3]; repairMomentum += Point(change[1], change[2])
                    acceptedClamps += grid.floorClamps - clamps
                    ok = true
                    break
                }
                // Not positive: go back and take a shorter step.
                grid = saved
                d *= 0.5
                retries += 1
            }
            guard ok else { failure = "gas NaN after 3 halvings"; return false }
            e += d
            count += 1
        }
        gasSubsteps += count
        for (q, p) in pieces.enumerated() where !grid.sliver[p.cell] { swept += p.len * simd_dot(p.normal, disp[q]) }
        return true
    }

    private func gasDiagnosis() -> String {
        var worst = 0.0, at = -1
        for k in 0..<(grid.nx * grid.ny) where grid.kappa[k] > 0 {
            let r = grid.rho[k], u = Point(grid.mx[k], grid.my[k]) / r
            let c = (grid.gamma * max(grid.pressure(k), GasFlowGrid.pFloor) / r).squareRoot()
            if simd_length(u) + c > worst { worst = simd_length(u) + c; at = k }
        }
        guard at >= 0 else { return "no gas" }
        return "geomFactor \(grid.geomFactor), fastest cell \(at) kappa \(grid.kappa[at]) rho \(grid.rho[at]) speed \(worst), sliver \(grid.sliver[at])"
    }

    // MARK: books

    package func books() -> OpenGasBooks {
        var b = OpenGasBooks()
        let area = grid.h * grid.h
        for (i, body) in bodies.enumerated() where !body.fixed {
            let m = nodeMass(i)
            for n in body.position.indices where m[n] > 0 {
                b.solidMass += m[n]
                b.solidMomentum += m[n] * body.velocity[n]
                b.kinetic += 0.5 * m[n] * simd_length_squared(body.velocity[n])
            }
            b.elastic += elasticEnergy[i]
        }
        for (i, body) in bodies.enumerated() where body.fixed { b.solidMass += nodeMass(i).reduce(0, +) }
        for k in 0..<(grid.nx * grid.ny) where grid.kappa[k] > 0 {
            let w = grid.kappa[k] * area
            b.gasMass += w * grid.rho[k]
            b.gasMomentum += w * Point(grid.mx[k], grid.my[k])
        }
        let t = grid.totals()
        b.gasStored = t.energy + settings.outsidePressure * swept - ledgerOffset
        b.ventedMass = grid.outMass
        b.vented = grid.outEnergy
        b.lostMass = lostMass; b.lostEnergy = lostEnergy
        b.addedMass = addedMass + repairMass; b.addedEnergy = addedEnergy + repairEnergy
        b.outsideImpulse = outsideImpulse - repairMomentum
        for burn in burns.compactMap({ $0 }) {
            b.pendingMass += burn.pending.mass; b.pendingMomentum += burn.pending.momentum; b.pendingEnergy += burn.pending.totalEnergy
        }
        b.fixedImpulse = fixedImpulse
        b.released = released
        for (i, body) in bodies.enumerated() where body.charge != nil {
            for (e, el) in body.full.elements.enumerated() where live[i][e] { b.chargeArea += el.area * burns[i]!.fraction[e] }
        }
        b.stableStep = stableSolidStep()
        return b
    }

    /// Kinetic energy (J/m) of every free non-charge body, in key order.
    package func bodyKinetic() -> [(key: Int, kinetic: Double)] {
        bodies.indices.filter { !bodies[$0].fixed && bodies[$0].charge == nil }.map { i in
            let m = nodeMass(i)
            return (bodies[i].key, zip(m, bodies[i].velocity).reduce(0.0) { $0 + 0.5 * $1.0 * simd_length_squared($1.1) })
        }
    }

    /// Momentum of every free non-charge body, in key order.
    package func bodyMomenta() -> [(key: Int, momentum: Point)] {
        bodies.indices.filter { !bodies[$0].fixed && bodies[$0].charge == nil }.map { i in
            let m = nodeMass(i)
            return (bodies[i].key, zip(m, bodies[i].velocity).reduce(Point.zero) { $0 + $1.0 * $1.1 })
        }
    }
}

// MARK: J7: a saved scene run in the open-gas engine

extension OpenGasScene {
    /// What a saved scene's run in this engine leaves out, in plain words (printed with every run).
    package static let sceneRunLimits = "Open-gas run of a scene: every body is elastic here (no cracking, bending for good or contact between bodies), only fixed supports hold a body (clamps, grips, links and gravity are not used), and charges set off by impact, heat or a nearby charge are set off at the start instead (only the timer trigger is in this engine)."

    /// Builds an open-gas run from a saved scene (J7). Each body uses the mesh the app would make for it. Charges
    /// (`AssemblyPart.charge`) burn; the gas sees and pushes every body. Notes lists what was changed to fit this engine.
    package init(scene: AssemblyScene, cellSize: Double, marginCells: Int = 20, gridShift: Point? = nil) throws {
        var bodies: [OpenGasBody] = []
        var notes: [String] = []
        for (i, part) in scene.parts.enumerated() {
            let made = try part.makeBody(refinement: part.refinement?.rawValue ?? scene.resolution.rawValue)
            var charge: ConsumedCharge?
            if let c = part.charge, let fill = c.pocketFill {
                var cc = ConsumedCharge(fill: fill, triggerTime: c.trigger == .time ? max(0, c.triggerValue) : 0)
                if c.trigger != .time { notes.append("\(part.name): set off at the start (its \(c.trigger.rawValue) trigger is not in this engine)") }
                cc.frontSpeed = c.frontSpeed
                // The front runs in material coordinates, which are the body frame: no rotation (the J7 version
                // rotated it by the part's angle read as radians, though the angle is in degrees).
                if let d = c.sweepDirection { cc.sweepDirection = d }
                charge = cc
            }
            var body = OpenGasBody(key: i, mesh: made.mesh, material: part.material, fixed: part.support?.isFixture == true,
                                   velocity: part.velocity, charge: charge)
            body.position = made.position
            bodies.append(body)
        }
        var settings = OpenGasSettings(cellSize: cellSize)
        settings.marginCells = marginCells
        if let gridShift { settings.gridShift = gridShift }
        self.init(bodies: bodies, settings: settings)
        sceneNotes = notes
    }
}
