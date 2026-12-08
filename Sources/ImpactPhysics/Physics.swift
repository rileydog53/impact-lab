import Foundation
import simd

public typealias Point = SIMD2<Double>

public struct Material: Codable, Equatable, Sendable {
    public var young: Double
    public var density: Double
    public var poisson: Double
    public var provenance: MaterialProvenance?

    public init(young: Double = 1e6, density: Double = 1000, poisson: Double = 0) {
        self.young = young
        self.density = density
        self.poisson = poisson
    }

    public static let assemblyYoungRange = 0.5e6...1_200e9
    public static let assemblyDensityRange = 100...25_000.0
    public static let assemblyPoissonRange = -0.9...0.48

    public var isValidForAssembly: Bool {
        Self.assemblyYoungRange.contains(young) && Self.assemblyDensityRange.contains(density)
            && Self.assemblyPoissonRange.contains(poisson) && (provenance?.isValid ?? true)
    }

    var shear: Double { Self.shear(young: young, poisson: poisson) }
    var lambda: Double { Self.lambda(young: young, poisson: poisson) }
    @inline(__always) static func shear(young: Double, poisson: Double) -> Double { young / (2 * (1 + poisson)) }
    @inline(__always) static func lambda(young: Double, poisson: Double) -> Double {
        young * poisson / ((1 + poisson) * (1 - 2 * poisson))
    }
    public var waveSpeed: Double { sqrt((lambda + 2 * shear) / density) }
}

public struct Triangle: Sendable {
    public let a, b, c: Int
    let g0, g1, g2: Point
    package let area: Double

    init(_ a: Int, _ b: Int, _ c: Int, _ reference: [Point]) {
        let u = reference[b] - reference[a]
        let v = reference[c] - reference[a]
        let twiceArea = cross2D(u, v)
        precondition(twiceArea > 0)
        self.a = a
        self.b = b
        self.c = c
        g1 = Point(v.y, -v.x) / twiceArea
        g2 = Point(-u.y, u.x) / twiceArea
        g0 = -g1 - g2
        area = twiceArea / 2
    }

    var nodes: SIMD3<Int> { SIMD3(a, b, c) }
}

public struct Edge: Sendable {
    public let a, b: Int
    public init(_ a: Int, _ b: Int) { self.a = a; self.b = b }
}

public struct Mesh: Sendable {
    public let reference: [Point]
    public let elements: [Triangle]
    public let boundary: [Edge]
    public let probe: [Int]
    public let interfaceLines: [[Int]]
    public var interfaceNodes: [Int] { interfaceLines.first ?? [] }
    /// For each node, the lowest and highest index of an element that uses it (-1, -1 for an unused node).
    /// Read only by the threaded force loop (faster-runs step 3) to tell which nodes one chunk of elements owns.
    let nodeElementSpan: [SIMD2<Int32>]

    package init(reference: [Point], triangles: [(Int, Int, Int)], boundary: [Edge],
         probe: [Int] = [], interfaceLines: [[Int]] = []) {
        self.reference = reference
        elements = triangles.map { Triangle($0.0, $0.1, $0.2, reference) }
        var span = [SIMD2<Int32>](repeating: SIMD2(-1, -1), count: reference.count)
        for (i, t) in triangles.enumerated() {
            let index = Int32(i)
            if span[t.0].x < 0 { span[t.0].x = index }
            if span[t.1].x < 0 { span[t.1].x = index }
            if span[t.2].x < 0 { span[t.2].x = index }
            span[t.0].y = index
            span[t.1].y = index
            span[t.2].y = index
        }
        nodeElementSpan = span
        self.boundary = boundary
        self.probe = probe
        self.interfaceLines = interfaceLines
    }

    public static func bar(columns: Int = 120, rows: Int = 6, width: Double = 1, height: Double = 0.1) -> Mesh {
        rectangle(columns: columns, rows: rows, probeColumn: columns / 2) { u, v in
            Point(width * (u - 1), height * (v - 0.5))
        }
    }

    static func rectangle(columns: Int, rows: Int, probeColumn: Int? = nil, interfaceColumn: Int? = nil,
                          additionalInterfaceColumn: Int? = nil,
                          staggerDiagonals: Bool = false,
                          position: (Double, Double) -> Point) -> Mesh {
        precondition(columns >= 2 && rows >= 1)
        var nodes: [Point] = []
        var triangles: [(Int, Int, Int)] = []
        var edges: [Edge] = []
        var probe: [Int] = []
        func node(_ i: Int, _ j: Int) -> Int { j * (columns + 1) + i }
        for j in 0...rows {
            for i in 0...columns {
                nodes.append(position(Double(i) / Double(columns), Double(j) / Double(rows)))
            }
        }
        for j in 0..<rows {
            for i in 0..<columns {
                let a = node(i, j), b = node(i + 1, j)
                let c = node(i + 1, j + 1), d = node(i, j + 1)
                if let probeColumn, i == probeColumn - 1 || i == probeColumn {
                    probe.append(contentsOf: [triangles.count, triangles.count + 1])
                }
                let forward = staggerDiagonals
                    ? simd_length_squared(nodes[a] - nodes[c]) < simd_length_squared(nodes[b] - nodes[d])
                    : (i + j).isMultiple(of: 2)
                if forward {
                    triangles.append(contentsOf: [(a, b, c), (a, c, d)])
                } else {
                    triangles.append(contentsOf: [(a, b, d), (b, c, d)])
                }
                if j == 0 { edges.append(Edge(a, b)) }
                if i == columns - 1 { edges.append(Edge(b, c)) }
                if j == rows - 1 { edges.append(Edge(c, d)) }
                if i == 0 { edges.append(Edge(d, a)) }
            }
        }
        let interfaces = [interfaceColumn, additionalInterfaceColumn].compactMap { $0 }
            .map { column in (0...rows).map { node(column, $0) } }
        return Mesh(reference: nodes, triangles: triangles, boundary: edges, probe: probe, interfaceLines: interfaces)
    }
}

@inline(__always) func cross2D(_ a: Point, _ b: Point) -> Double {
    a.x * b.y - a.y * b.x
}

public struct Body: Sendable {
    public let mesh: Mesh
    public let material: Material
    public internal(set) var position: [Point]
    public internal(set) var velocity: [Point]
    let mass: [Double]
    public let totalMass: Double
    let referenceCenter: Point
    let boundaryNodes: [Int]
    let wallStiffness: [Double]
    let hasWall: Bool
    let measuresVerticalStrain: Bool
    let elementMaterials: [Material]?

    init(mesh: Mesh, material: Material, velocity: Point, gap: Double, penalty: Double, tilt: Double,
         centerY: Double = 0) {
        let c = cos(tilt), s = sin(tilt)
        let rotated = mesh.reference.map { Point(c * $0.x - s * $0.y, s * $0.x + c * $0.y) }
        let offset = Point(rotated.map(\.x).max()! + gap, -centerY)
        self.init(mesh: mesh, material: material, position: rotated.map { $0 - offset },
                  velocity: velocity, wallPenalty: penalty)
    }

    package init(mesh: Mesh, material: Material, position: [Point], velocity: Point,
         wallPenalty: Double = 0, measuresVerticalStrain: Bool = false,
         elementMaterials: [Material]? = nil, velocityPerturbation: [Point]? = nil) {
        self.mesh = mesh
        self.material = material
        self.position = position
        hasWall = wallPenalty > 0
        self.measuresVerticalStrain = measuresVerticalStrain
        self.elementMaterials = elementMaterials
        self.velocity = velocityPerturbation?.map { velocity + $0 }
            ?? Array(repeating: velocity, count: position.count)
        var nodalMass = Array(repeating: 0.0, count: position.count)
        for (i, e) in mesh.elements.enumerated() {
            let share = (elementMaterials?[i].density ?? material.density) * e.area / 3
            nodalMass[e.a] += share
            nodalMass[e.b] += share
            nodalMass[e.c] += share
        }
        mass = nodalMass
        totalMass = nodalMass.reduce(0, +)
        referenceCenter = zip(nodalMass, mesh.reference).reduce(.zero) { $0 + $1.0 * $1.1 } / totalMass
        var tributaryLength = Array(repeating: 0.0, count: position.count)
        for edge in mesh.boundary {
            let halfLength = simd_length(mesh.reference[edge.a] - mesh.reference[edge.b]) / 2
            tributaryLength[edge.a] += halfLength
            tributaryLength[edge.b] += halfLength
        }
        boundaryNodes = tributaryLength.indices.filter { tributaryLength[$0] > 0 }
        wallStiffness = tributaryLength.map { $0 * material.young * wallPenalty }
    }

    public var centerVelocity: Point {
        zip(mass, velocity).reduce(.zero) { $0 + $1.0 * $1.1 } / totalMass
    }
}

public struct Diagnostics: Sendable {
    public let kinetic, elastic, contact: Double
    public let hardening, plasticDissipation, appliedWork, peakOutOfPlaneStress: Double
    public let bondEnergy, fractureDissipation: Double
    public let relativeEnergyError: Double
    public let momentum: Point
    public let angularMomentum: Double
}

struct ElementHistory: Sendable {
    let model: J2Model
    /// Per-element constitutive choice inside one body (bonded layers): an index into
    /// `regionModels`, or -1 for an element that stays elastic. nil means every element
    /// uses `model`, exactly as before per-element plasticity existed.
    let elementModel: [Int32]?
    let regionModels: [J2Model]
    var current: [J2History]
    var next: [J2History]
    /// Temperature state per element and the step length it uses. Both stay empty / zero unless some model has heat
    /// softening on, so with the switch off nothing below runs and results are bit-identical.
    var thermal: [ThermalPoint] = []
    var thermalNext: [ThermalPoint] = []
    var stepTime = 0.0
    /// Neighbour lists for nonlocal damage, built on first use and rebuilt after a crack cuts the mesh. nil while
    /// nonlocal damage is off (`DuctileDamage.nonlocalRadius` = 0).
    var nonlocal: NonlocalDamage?

    init(model: J2Model, count: Int) {
        self.model = model
        elementModel = nil
        regionModels = []
        current = Array(repeating: J2History(), count: count)
        next = current
        startThermal(count: count)
    }

    private mutating func startThermal(count: Int) {
        guard regionModels.contains(where: { $0.softening != nil }) || (elementModel == nil && model.softening != nil) else { return }
        thermal = Array(repeating: ThermalPoint(temperature: MaterialHeat.referenceTemperature), count: count)
        thermalNext = thermal
    }

    /// One optional J2 model per element. Elements with nil use the body's elastic law.
    init?(elementModels: [J2Model?]) {
        var regions: [J2Model] = []
        var indices: [Int32] = []
        indices.reserveCapacity(elementModels.count)
        // One shared model per distinct region (a body has at most three).
        for model in elementModels {
            guard let model else { indices.append(-1); continue }
            if let found = regions.firstIndex(where: { $0.sameParameters(as: model) }) {
                indices.append(Int32(found))
            } else {
                regions.append(model)
                indices.append(Int32(regions.count - 1))
            }
        }
        guard let first = regions.first else { return nil }
        model = first
        elementModel = indices
        regionModels = regions
        current = Array(repeating: J2History(), count: elementModels.count)
        next = current
        startThermal(count: elementModels.count)
    }

    /// The J2 model of element `i`, or nil when that element is elastic.
    @inline(__always) func model(for i: Int) -> J2Model? {
        guard let elementModel else { return model }
        let index = elementModel[i]
        return index < 0 ? nil : regionModels[Int(index)]
    }

    /// Number of elements that carry plastic history.
    var plasticCount: Int { elementModel.map { $0.reduce(0) { $0 + ($1 < 0 ? 0 : 1) } } ?? current.count }

    mutating func accept() {
        swap(&current, &next)
        if !thermal.isEmpty { swap(&thermal, &thermalNext) }
    }

    func thermalInput(_ i: Int) -> ThermalPoint? { thermal.isEmpty ? nil : thermal[i] }

    /// Work of tearing per reference volume (J/m³) of each element: plastic work after damage onset plus the elastic
    /// energy released by damage softening. Empty when heat softening is off.
    var tearWorkDensity: [Double] { thermal.map(\.tearWork) }

    /// Temperature (K) of each element, or empty when heat softening is off.
    var temperatures: [Double] { thermal.map(\.temperature) }

    /// Accumulated plastic work per reference volume (J/m³) of each element; 0 for elastic elements.
    var plasticWorkDensity: [Double] {
        if !thermal.isEmpty { return thermal.map { $0.storedWork + $0.heatWork } }
        return current.indices.map { i in model(for: i)?.plasticWork(at: current[i].equivalentStrain) ?? 0 }
    }

    /// The modelled plastic dissipation per reference volume (J/m³) of each element: initial yield × plastic
    /// strain, the same number the energy ledger books as dissipated. Display only (illustrative heating).
    var dissipationDensity: [Double] {
        if !thermal.isEmpty { return thermal.map(\.heatWork) }
        return current.indices.map { i in model(for: i)?.dissipation(at: current[i].equivalentStrain) ?? 0 }
    }
}

struct ElementEnergy: Sendable {
    var elastic = 0.0
    var hardening = 0.0
    var dissipation = 0.0
    var peakOutOfPlaneStress = 0.0
    var meanPlasticStrain = 0.0
    var peakPlasticStrain = 0.0
    var total: Double { elastic + hardening + dissipation }
}

// First Piola stress columns. Traction and cohesive quadrature both use
// reference edge length, so there is no conversion to current-area stress.
package struct ElementPiola: Sendable {
    package let x, y: Point
    package init(_ x: Point, _ y: Point) { self.x = x; self.y = y }
    func traction(_ normal: Point) -> Point { normal.x * x + normal.y * y }

    func accumulate(_ e: Triangle, into force: inout [Point]) {
        let px = -e.area * x, py = -e.area * y
        force[e.a] += px * e.g0.x + py * e.g0.y
        force[e.b] += px * e.g1.x + py * e.g1.y
        force[e.c] += px * e.g2.x + py * e.g2.y
    }
}

/// A grip's nodes, where each started, and the prescribed motion at the start and end of the current step.
struct GripState: Sendable {
    typealias Motion = (displacement: Point, velocity: Point, acceleration: Point)
    var nodes: [Int]
    var start: [Point]
    var before: Motion = (.zero, .zero, .zero)
    var after: Motion = (.zero, .zero, .zero)
    /// Work the grip did on the body during the last trial step (J per metre of depth).
    var stepWork = 0.0
}

struct BodyStep: Sendable {
    var body: Body
    var strain: [Double]
    var internalForce: [Point]
    var appliedForce: [Point]
    var nextInternal: [Point]
    var nextApplied: [Point]
    var nextPosition: [Point]
    var nextVelocity: [Point]
    var nextStrain: [Double]
    var history: ElementHistory?
    var trialPiola: [ElementPiola] = []
    /// A rigid, immovable body: no element calculation, positions and velocities never change.
    var fixture = false
    /// Nodes held at their reference position (a clamped edge). Empty for a free body.
    var clamped: [Int] = []
    /// Artificial bulk viscosity state, nil when the scene leaves it off (then no viscous arithmetic runs).
    var viscous: ViscousState?
    /// A moving grip on one edge, nil for every body without one (then none of the grip lines run).
    var grip: GripState?

    init(_ body: Body, j2: J2Model? = nil, recordsTraction: Bool = false, elementJ2: [J2Model?]? = nil) {
        self.body = body
        strain = Array(repeating: 0, count: body.mesh.elements.count)
        nextStrain = strain
        internalForce = Array(repeating: .zero, count: body.mass.count)
        appliedForce = internalForce
        nextInternal = internalForce
        nextApplied = internalForce
        nextPosition = body.position
        nextVelocity = body.velocity
        if let elementJ2 {
            precondition(elementJ2.count == body.mesh.elements.count)
            history = ElementHistory(elementModels: elementJ2)
        } else {
            history = j2.map { ElementHistory(model: $0, count: body.mesh.elements.count) }
        }
        if recordsTraction { trialPiola = Array(repeating: ElementPiola(.zero, .zero), count: strain.count) }
    }

    mutating func drift(_ dt: Double) -> Bool {
        if fixture { return true }
        defer {
            for i in clamped { nextPosition[i] = body.position[i] }
            if let grip { for (k, i) in grip.nodes.enumerated() { nextPosition[i] = grip.start[k] + grip.after.displacement } }
        }
        for i in body.mass.indices {
            let acceleration = (internalForce[i] + appliedForce[i]) / body.mass[i]
            let position = body.position[i] + dt * (body.velocity[i] + 0.5 * dt * acceleration)
            guard position.x.isFinite && position.y.isFinite else { return false }
            nextPosition[i] = position
        }
        return true
    }

    mutating func assemble(timing: inout ElementKernelTiming?) -> ElementEnergy? {
        // The fixture never deforms, so its internal force and strain stay zero. Its temperatures carry over unchanged
        // (contact heat is added to the next list, which is swapped in on accept).
        if fixture {
            if let thermal = history?.thermal, !thermal.isEmpty { history!.thermalNext = thermal }
            return ElementEnergy()
        }
        let energy = Simulation.assemble(body: body, position: nextPosition, forces: &nextInternal, strain: &nextStrain,
                            history: &history, piola: &trialPiola, timing: &timing, viscous: &viscous)
        // Nonlocal damage (off unless `DuctileDamage.nonlocalRadius` > 0): average this step's damage increments once
        // every element is updated, before cracks are inserted from them.
        if energy != nil && DuctileDamage.nonlocalRadius > 0 { history?.averageDamage(mesh: body.mesh) }
        return energy
    }

    mutating func assemble() -> ElementEnergy? {
        var timing: ElementKernelTiming?
        return assemble(timing: &timing)
    }

    // Drift already used the parent's acceleration. Redistribute the old
    // force by new lumped mass so every daughter receives the same first
    // half kick. The second half kick uses forces on the new connectivity.
    mutating func splitNodes(mesh: Mesh, sources: [Int], dt: Double) -> InsertionBalance {
        func balance(_ body: Body, _ positions: [Point], _ internalForce: [Point], _ appliedForce: [Point])
            -> (momentum: Point, angular: Double, kinetic: Double) {
            var result = (Point.zero, 0.0, 0.0)
            for i in body.mass.indices {
                let mass = body.mass[i]
                let velocity = body.velocity[i] + (0.5 * dt / mass) * (internalForce[i] + appliedForce[i])
                let momentum = mass * velocity
                result.0 += momentum
                result.1 += cross2D(positions[i], momentum)
                result.2 += 0.5 * mass * simd_length_squared(velocity)
            }
            return result
        }
        let before = balance(body, nextPosition, internalForce, appliedForce)
        let former = body
        body = Body(mesh: mesh, material: former.material, position: sources.map { former.position[$0] },
                    velocity: .zero, measuresVerticalStrain: former.measuresVerticalStrain,
                    elementMaterials: former.elementMaterials, velocityPerturbation: sources.map { former.velocity[$0] })
        nextPosition = sources.map { nextPosition[$0] }
        // A held node that splits stays held on both sides of the new crack (layered plan step 8).
        if !clamped.isEmpty {
            let held = Set(clamped)
            clamped = sources.indices.filter { held.contains(sources[$0]) }
        }
        if let old = grip {
            let slot = Dictionary(uniqueKeysWithValues: old.nodes.enumerated().map { ($1, $0) })
            grip!.nodes = sources.indices.filter { slot[sources[$0]] != nil }
            grip!.start = grip!.nodes.map { old.start[slot[sources[$0]]!] }
        }
        internalForce = sources.enumerated().map { i, old in internalForce[old] * (body.mass[i] / former.mass[old]) }
        appliedForce = sources.enumerated().map { i, old in appliedForce[old] * (body.mass[i] / former.mass[old]) }
        let after = balance(body, nextPosition, internalForce, appliedForce)
        nextVelocity = body.velocity
        nextApplied = Array(repeating: .zero, count: sources.count)
        nextInternal = nextApplied
        for (i, e) in mesh.elements.enumerated() { trialPiola[i].accumulate(e, into: &nextInternal) }
        return InsertionBalance(mass: abs(former.totalMass - body.totalMass),
                                momentum: simd_distance(before.momentum, after.momentum),
                                angularMomentum: abs(before.angular - after.angular),
                                kinetic: abs(before.kinetic - after.kinetic))
    }

    mutating func kick(_ dt: Double) -> Bool {
        if fixture { return true }
        for i in body.mass.indices {
            let force = internalForce[i] + appliedForce[i] + nextInternal[i] + nextApplied[i]
            let velocity = body.velocity[i] + (0.5 * dt / body.mass[i]) * force
            guard velocity.x.isFinite && velocity.y.isFinite else { return false }
            nextVelocity[i] = velocity
        }
        for i in clamped { nextVelocity[i] = .zero }
        if let grip {
            // The reaction includes the inertia of the gripped nodes, as in `guideVelocitiesAndWork`.
            var work = 0.0
            for i in grip.nodes {
                nextVelocity[i] = grip.after.velocity
                let oldReaction = body.mass[i] * grip.before.acceleration - (internalForce[i] + appliedForce[i])
                let newReaction = body.mass[i] * grip.after.acceleration - (nextInternal[i] + nextApplied[i])
                work += 0.5 * simd_dot(oldReaction + newReaction, nextPosition[i] - body.position[i])
            }
            self.grip!.stepWork = work
        }
        return true
    }

    /// Force the grip exerts on the body (N per metre of depth), including the inertia of the gripped nodes.
    var gripReaction: Point {
        guard let grip else { return .zero }
        return grip.nodes.reduce(.zero) { $0 + body.mass[$1] * grip.after.acceleration - internalForce[$1] - appliedForce[$1] }
    }

    /// Force the support exerts on the body (N per metre of depth): it balances every other force on the held nodes.
    var supportReaction: Point {
        let held = fixture ? Array(body.mass.indices) : clamped
        return held.reduce(.zero) { $0 - internalForce[$1] - appliedForce[$1] }
    }

    mutating func guideTransversePositions() {
        for i in nextPosition.indices { nextPosition[i].y = body.position[i].y }
    }

    mutating func guidePositions(grip: CohesiveSeam.Grip, motion: CohesiveSeam.Motion) {
        // The seam experiment uses lateral guides for pure normal opening.
        guideTransversePositions()
        let position = grip.initialX + grip.direction * motion.displacement
        for i in grip.nodes { nextPosition[i].x = position }
    }

    mutating func guideTransverseVelocities() {
        for i in nextVelocity.indices { nextVelocity[i].y = 0 }
    }

    mutating func guideVelocitiesAndWork(grip: CohesiveSeam.Grip, before: CohesiveSeam.Motion,
                                         after: CohesiveSeam.Motion) -> Double {
        guideTransverseVelocities()
        var work = 0.0
        for i in grip.nodes {
            nextVelocity[i].x = grip.direction * after.velocity
            // Prescribed grip reactions include inertia. The transverse guides do no work.
            let oldReaction = body.mass[i] * grip.direction * before.acceleration
                - (internalForce[i].x + appliedForce[i].x)
            let newReaction = body.mass[i] * grip.direction * after.acceleration
                - (nextInternal[i].x + nextApplied[i].x)
            work += 0.5 * (oldReaction + newReaction) * (nextPosition[i].x - body.position[i].x)
        }
        return work
    }

    mutating func wallContact(at planeX: Double, dt: Double) -> ContactResult {
        var result = ContactResult()
        for i in body.boundaryNodes {
            let overlap = max(0, nextPosition[i].x - planeX)
            let reaction = body.wallStiffness[i] * overlap
            let previousReaction = -body.wallStiffness[i] * max(0, body.position[i].x - planeX)
            nextApplied[i] = Point(-reaction, 0)
            result.penetration = max(result.penetration, overlap)
            result.energy += 0.5 * reaction * overlap
            // Trapezoidal wall kicks match the velocity updates. Torque is
            // evaluated about the wall origin at each kick's own position.
            result.wallImpulse += 0.5 * dt * (reaction - previousReaction)
            result.wallAngularImpulse += 0.5 * dt * (nextPosition[i].y * reaction
                                                    - body.position[i].y * previousReaction)
        }
        return result
    }

    mutating func contact(with other: inout Self, using pair: BoundaryContact) -> ContactResult {
        pair.assemble(left: nextPosition, right: other.nextPosition,
                      leftForce: &nextApplied, rightForce: &other.nextApplied, accumulating: true)
    }

    mutating func accept() {
        swap(&body.velocity, &nextVelocity)
        swap(&body.position, &nextPosition)
        swap(&internalForce, &nextInternal)
        swap(&appliedForce, &nextApplied)
        swap(&strain, &nextStrain)
        history?.accept()
        viscous?.accept()
    }
}

public struct Simulation: Sendable {
    public let dt: Double
    public let gap: Double
    public var body: Body { primary.body }
    public var strain: [Double] { primary.strain }
    public var secondBody: Body? { secondary?.body }
    public var secondStrain: [Double]? { secondary?.strain }
    public var thirdBody: Body? { tertiary?.body }
    public var thirdStrain: [Double]? { tertiary?.strain }
    public var receiverBody: Body? { receiver?.body }
    public var receiverStrain: [Double]? { receiver?.strain }
    public private(set) var receiverInContact = false
    public var secondPlasticStrain: [Double] { secondary?.history?.current.map(\.equivalentStrain) ?? [] }
    public var plasticDissipation: Double { primaryEnergy.dissipation + secondaryEnergy.dissipation }
    public var facingMeanPlasticStrain: Double { secondaryEnergy.meanPlasticStrain }
    public var plasticStrain: [Double] { primary.history?.current.map(\.equivalentStrain) ?? [] }
    public var meanPlasticStrain: Double { primaryEnergy.meanPlasticStrain }
    public var peakPlasticStrain: Double { max(primaryEnergy.peakPlasticStrain, secondaryEnergy.peakPlasticStrain) }
    public var gaugeLength: Double? { tension?.length(of: body.position) }
    public var appliedTraction: Double { tension?.traction(at: time) ?? 0 }
    public var loadReleaseTime: Double? { tension?.releaseTime }
    public var seamFirstOpeningTime: Double? { seam?.grips == nil ? nil : seam?.phaseDuration }
    public private(set) var seamReadings: SeamReadings?
    public private(set) var impactEvents: LayeredImpactEvents?
    public private(set) var strikerInContact = false
    public private(set) var seamInCompression = false
    public private(set) var backstopInContact = false

    public var seamDamage: [Double] {
        guard let seam else { return [] }
        return seamMaxima.map { seam.law.damage(at: $0) }
    }

    private var leftSeamBody: Body { tertiary == nil ? body : secondary!.body }
    private var rightSeamBody: Body? { thirdBody ?? secondBody }

    public var seamFaces: (left: [Point], right: [Point])? {
        guard let seam, let right = rightSeamBody else { return nil }
        return (seam.pairs.map { leftSeamBody.position[$0.left] }, seam.pairs.map { right.position[$0.right] })
    }
    package var seamLinkReadings: [(opening: Double, force: Double)] {
        guard let seam, let right = rightSeamBody else { return [] }
        return zip(seam.pairs, seamMaxima).map { pair, maximum in
            let opening = seam.opening(for: right.position[pair.right] - leftSeamBody.position[pair.left])
            return (opening, pair.weight * seam.law.evaluate(opening: opening, previousMaximum: maximum,
                                                              canSeparate: seam.canSeparate).traction)
        }
    }
    public private(set) var time = 0.0
    public private(set) var failure: String?
    public private(set) var wallImpulse = 0.0
    public private(set) var wallAngularImpulse = 0.0
    public private(set) var peakPenetration = 0.0
    public private(set) var peakRelativePenetration = 0.0
    private let initialKinetic: Double
    private var primaryEnergy = ElementEnergy()
    private var secondaryEnergy = ElementEnergy()
    private var tertiaryEnergy = ElementEnergy()
    private var receiverEnergy = ElementEnergy()
    private var contactEnergy = 0.0
    public private(set) var lastWallContactTime: Double?
    private var bondEnergy = 0.0
    private var appliedWork = 0.0
    private var primary: BodyStep
    private var secondary: BodyStep?
    private var tertiary: BodyStep?
    private var receiver: BodyStep?
    private let freeContacts: FreeImpactContacts?
    private let rearStopX: Double?
    private let pairContact: BoundaryContact?
    private let tension: TensionLoad?
    private let seam: CohesiveSeam?
    private var seamMaxima: [Double]

    public init(mesh: Mesh = .bar(), material: Material = Material(), speed: Double = 0.4,
                gap: Double = 0.0005, penalty: Double = 2500, stepScale: Double = 1, tilt: Double = 0) {
        precondition(gap >= 0 && penalty > 0)
        let body = Body(mesh: mesh, material: material, velocity: Point(speed, 0), gap: gap, penalty: penalty, tilt: tilt)
        self.init(primary: body, gap: gap, stepScale: stepScale)
    }

    init(primary: Body, secondary: Body? = nil, pairContact: BoundaryContact? = nil,
         gap: Double, stepScale: Double, tension: TensionLoad? = nil, j2: J2Model? = nil,
         seam: CohesiveSeam? = nil, tertiary: Body? = nil, secondaryJ2: J2Model? = nil,
         rearStopX: Double? = nil, receiver: Body? = nil) {
        let material = primary.material
        precondition(material.young > 0 && material.density > 0 && abs(material.poisson) < 0.5)
        precondition(stepScale > 0 && stepScale <= 1)
        precondition((secondary == nil) == (pairContact == nil && seam == nil))
        precondition((tertiary != nil) == (pairContact != nil && seam != nil))
        self.primary = BodyStep(primary, j2: j2)
        self.secondary = secondary.map { BodyStep($0, j2: secondaryJ2) }
        self.tertiary = tertiary.map { BodyStep($0) }
        self.receiver = receiver.map { BodyStep($0) }
        let freeContacts = receiver.map { FreeImpactContacts(striker: pairContact!.left, facing: pairContact!.right, backing: tertiary!, receiver: $0) }
        self.freeContacts = freeContacts
        impactEvents = tertiary.map { _ in LayeredImpactEvents() }
        self.pairContact = pairContact
        self.rearStopX = rearStopX
        self.gap = gap
        self.tension = tension
        self.seam = seam
        seamMaxima = Array(repeating: 0, count: seam?.pairs.count ?? 0)
        seamReadings = seam?.initialReadings
        func kineticEnergy(_ body: Body) -> Double {
            zip(body.mass, body.velocity).reduce(0) { $0 + 0.5 * $1.0 * simd_length_squared($1.1) }
        }
        initialKinetic = kineticEnergy(primary) + (secondary.map(kineticEnergy) ?? 0)
            + (tertiary.map(kineticEnergy) ?? 0) + (receiver.map(kineticEnergy) ?? 0)
        // Budget both the node's own contact spring and reactions to opposing springs.
        let allowance = 8 * (pairContact?.maximumStiffness ?? 0)
        let seamStiffness = 2 * ((freeContacts == nil ? seam?.law.contactStiffness : seam?.law.stiffness) ?? 0)
        let layersAllowance = 8 * (freeContacts?.layerContact.maximumStiffness ?? 0)
        let backingReceiver = 8 * (freeContacts?.receiverContact.maximumStiffness ?? 0)
        let strikerBacking = 8 * (freeContacts?.strikerBacking.maximumStiffness ?? 0)
        let strikerReceiver = 8 * (freeContacts?.strikerReceiver.maximumStiffness ?? 0)
        let facingReceiver = 8 * (freeContacts?.facingReceiver.maximumStiffness ?? 0)
        let firstSprings = seam?.pairs.map { ($0.left, seamStiffness * $0.weight) } ?? []
        let secondSprings = seam?.pairs.map { ($0.right, seamStiffness * $0.weight) } ?? []
        let firstOmega = Self.squaredFrequency(of: primary, contact: pairContact?.left,
                                               allowance: allowance + strikerBacking + strikerReceiver,
                                               springs: tertiary == nil ? firstSprings : [])
        let secondOmega = secondary.map {
            Self.squaredFrequency(of: $0, contact: pairContact?.right,
                                  allowance: allowance + layersAllowance + facingReceiver,
                                  springs: tertiary == nil ? secondSprings : firstSprings)
        } ?? 0
        let thirdOmega = tertiary.map {
            Self.squaredFrequency(of: $0, contact: freeContacts?.layerContact.right,
                                  allowance: layersAllowance + backingReceiver + strikerBacking, springs: secondSprings)
        } ?? 0
        // Central difference is linearly stable for dt * omega < 2.
        // The margin also accommodates changes in the tangent during impact.
        let receiverOmega = receiver.map {
            Self.squaredFrequency(of: $0, contact: freeContacts?.receiverContact.right,
                                  allowance: backingReceiver + strikerReceiver + facingReceiver, springs: [])
        } ?? 0
        dt = stepScale * 0.8 / sqrt(max(firstOmega, secondOmega, thirdOmega, receiverOmega))
    }

    static func squaredFrequency(of body: Body, contact: ContactSurface?, allowance: Double,
                                         springs: [(Int, Double)]) -> Double {
        let uniformWaveSpeedSquared = pow(body.material.waveSpeed, 2)
        var stiffness = Array(repeating: 0.0, count: body.mass.count)
        for (i, e) in body.mesh.elements.enumerated() {
            // A lumped-mass bound on the initial elastic spectral radius.
            let gradientSum = simd_length(e.g0) + simd_length(e.g1) + simd_length(e.g2)
            let material = body.elementMaterials?[i]
            let density = material?.density ?? body.material.density
            let waveSpeedSquared = material.map { pow($0.waveSpeed, 2) } ?? uniformWaveSpeedSquared
            let scale = e.area * density * waveSpeedSquared * gradientSum
            stiffness[e.a] += scale * simd_length(e.g0)
            stiffness[e.b] += scale * simd_length(e.g1)
            stiffness[e.c] += scale * simd_length(e.g2)
        }
        if let contact {
            for i in contact.nodes { stiffness[i] += allowance }
        }
        for (node, spring) in springs { stiffness[node] += spring }
        return body.mass.indices.reduce(0) { max($0, (stiffness[$1] + body.wallStiffness[$1]) / body.mass[$1]) }
    }

    public var probeStrain: Double {
        body.mesh.probe.reduce(0) { $0 + strain[$1] } / Double(max(1, body.mesh.probe.count))
    }

    public var diagnostics: Diagnostics {
        var kinetic = 0.0
        var momentum = Point.zero
        var angularMomentum = 0.0
        func accumulate(_ body: Body) {
            for i in body.mass.indices {
                let nodalMomentum = body.mass[i] * body.velocity[i]
                momentum += nodalMomentum
                angularMomentum += cross2D(body.position[i], nodalMomentum)
                kinetic += 0.5 * body.mass[i] * simd_length_squared(body.velocity[i])
            }
        }
        accumulate(body)
        if let secondBody { accumulate(secondBody) }
        if let thirdBody { accumulate(thirdBody) }
        if let receiverBody { accumulate(receiverBody) }
        let fracture = seamReadings?.dissipated ?? 0
        let energy = kinetic + primaryEnergy.total + secondaryEnergy.total + tertiaryEnergy.total + receiverEnergy.total + contactEnergy + bondEnergy + fracture
        let seamScale = seam?.grips == nil ? nil : seam.map { $0.height * $0.law.fractureEnergy }
        let relativeError = (energy - initialKinetic - appliedWork)
            / max(seamScale ?? tension?.referenceEnergy ?? initialKinetic, Double.leastNormalMagnitude)
        return Diagnostics(kinetic: kinetic, elastic: primaryEnergy.elastic + secondaryEnergy.elastic + tertiaryEnergy.elastic + receiverEnergy.elastic, contact: contactEnergy,
                           hardening: primaryEnergy.hardening + secondaryEnergy.hardening,
                           plasticDissipation: plasticDissipation,
                           appliedWork: appliedWork,
                           peakOutOfPlaneStress: max(primaryEnergy.peakOutOfPlaneStress, secondaryEnergy.peakOutOfPlaneStress),
                           bondEnergy: bondEnergy, fractureDissipation: fracture,
                           relativeEnergyError: relativeError, momentum: momentum,
                           angularMomentum: angularMomentum)
    }

    package func internalForces(at position: [Point]) -> [Point]? {
        var forces = primary.internalForce
        var strain = strain
        var history = primary.history
        guard Self.assemble(body: body, position: position, forces: &forces, strain: &strain, history: &history) != nil
        else { return nil }
        return forces
    }

    package var nodalMass: [Double] { body.mass }

    @discardableResult public mutating func step() -> Bool {
        guard failure == nil else { return false }
        let step = dt
        guard primary.drift(step), secondary?.drift(step) ?? true, tertiary?.drift(step) ?? true, receiver?.drift(step) ?? true else {
            failure = "Position became non-finite."
            return false
        }
        let grips = seam?.grips
        let motion = grips.map { _ in seam!.motion(at: time + dt) }
        if let grips, let motion {
            primary.guidePositions(grip: grips.left, motion: motion)
            secondary!.guidePositions(grip: grips.right, motion: motion)
        } else if tertiary != nil && freeContacts == nil {
            primary.guideTransversePositions()
            secondary!.guideTransversePositions()
            tertiary!.guideTransversePositions()
        }
        guard let firstEnergy = primary.assemble(),
              let secondEnergy = secondary == nil ? ElementEnergy() : secondary?.assemble(),
              let thirdEnergy = tertiary == nil ? ElementEnergy() : tertiary?.assemble(),
              let fourthEnergy = receiver == nil ? ElementEnergy() : receiver?.assemble() else {
            failure = "An element inverted or its stress became non-finite."
            return false
        }
        var contact = ContactResult()
        var work = 0.0
        var seamTrial: CohesiveSeam.Trial?
        var impactContact = ContactResult()
        var stopContact = ContactResult()
        var receiverContact = ContactResult()
        var layerContact = ContactResult()
        if let pairContact {
            impactContact = pairContact.assemble(left: primary.nextPosition, right: secondary!.nextPosition,
                                                 leftForce: &primary.nextApplied, rightForce: &secondary!.nextApplied)
            contact = impactContact
        }
        if let seam {
            let trial: CohesiveSeam.Trial
            if tertiary != nil {
                if let rearStopX {
                    stopContact = tertiary!.wallContact(at: rearStopX, dt: dt)
                } else if freeContacts != nil {
                    for i in tertiary!.body.boundaryNodes { tertiary!.nextApplied[i] = .zero }
                } else {
                    for pair in seam.pairs { tertiary!.nextApplied[pair.right] = .zero }
                }
                trial = seam.assemble(left: secondary!.nextPosition, right: tertiary!.nextPosition,
                                      maxima: seamMaxima, leftForce: &secondary!.nextApplied,
                                      rightForce: &tertiary!.nextApplied)
            } else {
                for pair in seam.pairs {
                    primary.nextApplied[pair.left] = .zero
                    secondary!.nextApplied[pair.right] = .zero
                }
                trial = seam.assemble(left: primary.nextPosition, right: secondary!.nextPosition,
                                      maxima: seamMaxima, leftForce: &primary.nextApplied,
                                      rightForce: &secondary!.nextApplied)
            }
            contact.add(trial.contact)
            contact.add(stopContact)
            seamTrial = trial
        } else if primary.body.hasWall {
            contact = primary.wallContact(at: 0, dt: dt)
        } else if let tension {
            work = tension.apply(from: primary.body.position, to: primary.nextPosition, time: time,
                                 dt: dt, forces: &primary.nextApplied)
        }
        if let freeContacts {
            for i in receiver!.body.boundaryNodes { receiver!.nextApplied[i] = .zero }
            layerContact = secondary!.contact(with: &tertiary!, using: freeContacts.layerContact)
            receiverContact = tertiary!.contact(with: &receiver!, using: freeContacts.receiverContact)
            contact.add(layerContact)
            contact.add(receiverContact)
            contact.add(primary.contact(with: &tertiary!, using: freeContacts.strikerBacking))
            contact.add(primary.contact(with: &receiver!, using: freeContacts.strikerReceiver))
            contact.add(secondary!.contact(with: &receiver!, using: freeContacts.facingReceiver))
        }
        let seamEnergy = (seamTrial?.bondEnergy ?? 0) + (seamTrial?.readings.dissipated ?? 0)
        guard (contact.energy + firstEnergy.total + secondEnergy.total + thirdEnergy.total + fourthEnergy.total + seamEnergy).isFinite,
              (wallImpulse + contact.wallImpulse).isFinite,
              (wallAngularImpulse + contact.wallAngularImpulse).isFinite else {
            failure = "Contact energy or impulse became non-finite."
            return false
        }
        guard primary.kick(step), secondary?.kick(step) ?? true, tertiary?.kick(step) ?? true, receiver?.kick(step) ?? true else {
            failure = "Velocity became non-finite."
            return false
        }
        if let seam, let grips, let motion {
            let before = seam.motion(at: time)
            work = primary.guideVelocitiesAndWork(grip: grips.left, before: before, after: motion)
            work += secondary!.guideVelocitiesAndWork(grip: grips.right, before: before, after: motion)
        } else if tertiary != nil && freeContacts == nil {
            primary.guideTransverseVelocities()
            secondary!.guideTransverseVelocities()
            tertiary!.guideTransverseVelocities()
        }
        guard (appliedWork + work).isFinite else {
            failure = "Applied work became non-finite."
            return false
        }
        primary.accept()
        secondary?.accept()
        tertiary?.accept()
        receiver?.accept()
        time += dt
        primaryEnergy = firstEnergy
        secondaryEnergy = secondEnergy
        tertiaryEnergy = thirdEnergy
        receiverEnergy = fourthEnergy
        receiverInContact = receiverContact.penetration > 0
        strikerInContact = impactContact.penetration > 0
        backstopInContact = stopContact.penetration > 0
        seamInCompression = layerContact.penetration > 0 || (seamTrial?.contact.penetration ?? 0) > 0
        contactEnergy = contact.energy
        if primary.body.hasWall && contact.penetration > 0 { lastWallContactTime = time }
        if let trial = seamTrial {
            seamReadings = trial.readings
            seamMaxima = trial.maxima
            bondEnergy = trial.bondEnergy
        }
        if var events = impactEvents {
            if strikerInContact && events.strike == nil { events.strike = time }
            if backstopInContact && events.backstop == nil { events.backstop = time }
            if receiverInContact && events.receiver == nil { events.receiver = time }
            if events.failure != nil && seamInCompression && events.reclosure == nil { events.reclosure = time }
            if (seamReadings?.separatedFraction ?? 0) > 1 - 1e-12 && events.failure == nil {
                events.failure = time
            }
            impactEvents = events
        }
        appliedWork += work
        wallImpulse += contact.wallImpulse
        wallAngularImpulse += contact.wallAngularImpulse
        peakPenetration = max(peakPenetration, contact.penetration)
        peakRelativePenetration = max(peakRelativePenetration, contact.relativePenetration)
        return true
    }

    static func assemble(body: Body, position: [Point], forces: inout [Point],
                                     strain: inout [Double], history: inout ElementHistory?) -> ElementEnergy? {
        var piola: [ElementPiola] = []
        return assemble(body: body, position: position, forces: &forces, strain: &strain, history: &history, piola: &piola)
    }

    static func assemble(body: Body, position: [Point], forces: inout [Point], strain: inout [Double],
                         history: inout ElementHistory?, piola: inout [ElementPiola]) -> ElementEnergy? {
        var timing: ElementKernelTiming?
        var viscous: ViscousState?
        return assemble(body: body, position: position, forces: &forces, strain: &strain, history: &history,
                        piola: &piola, timing: &timing, viscous: &viscous)
    }

    static func assemble(body: Body, position: [Point], forces: inout [Point], strain: inout [Double],
                         history: inout ElementHistory?, piola: inout [ElementPiola],
                         timing: inout ElementKernelTiming?, viscous: inout ViscousState?) -> ElementEnergy? {
        if var measured = timing {
            let energy = assembleElements(body: body, position: position, forces: &forces, strain: &strain,
                                          history: &history, piola: &piola, timing: &measured, viscous: &viscous)
            timing = measured
            return energy
        }
        var unmeasured = UnmeasuredElementKernel()
        return assembleElements(body: body, position: position, forces: &forces, strain: &strain,
                                history: &history, piola: &piola, timing: &unmeasured, viscous: &viscous)
    }

    private static func assembleElements<Timing: ElementKernelClock>(
        body: Body, position: [Point], forces: inout [Point], strain: inout [Double],
        history: inout ElementHistory?, piola: inout [ElementPiola], timing: inout Timing,
        viscous: inout ViscousState?
    ) -> ElementEnergy? {
        // Faster-runs step 1 (research/faster-runs/BENCHMARKS.md): the same arithmetic in the same order as
        // before, so results are bit-identical; only how memory is reached changed. The optional per-element
        // state is moved out of its Optional for the loop (restored on every exit, including a failed element),
        // so the loop holds each buffer uniquely and never copies an ElementHistory or a J2Model (no reference
        // counting per element). The hot arrays are read and written through unsafe buffers whose sizes are
        // checked once here instead of per element.
        // Work, not triangle count, decides: a plastic triangle costs about four elastic ones (BENCHMARKS.md).
        if Timing.self == UnmeasuredElementKernel.self, Simulation.elementThreads > 1,
           body.mesh.elements.count * (history == nil ? 1 : 4) >= Simulation.elementThreadMinimum {
            return assembleElementsThreaded(body: body, position: position, forces: &forces, strain: &strain,
                                            history: &history, piola: &piola, viscous: &viscous,
                                            threads: Simulation.elementThreads)
        }
        if viscous != nil {
            viscous!.trialWork = 0
            viscous!.trialDamping = 0
        }
        var plastic = history
        history = nil
        var damping = viscous
        viscous = nil
        defer {
            history = plastic
            viscous = damping
        }
        let elements = body.mesh.elements
        let count = elements.count
        precondition(strain.count == count && (piola.isEmpty || piola.count == count))
        precondition(position.count == forces.count && (damping == nil || body.position.count == forces.count))
        precondition(plastic.map { $0.current.count == count && $0.next.count == count } ?? true)
        precondition(damping.map { $0.q.count == count && $0.next.count == count } ?? true)
        for i in forces.indices { forces[i] = .zero }
        let uniformMu = body.material.shear
        let uniformLambda = body.material.lambda
        let uniformDensity = body.material.density
        let measuresVertical = body.measuresVerticalStrain
        var energy = ElementEnergy()
        var plasticArea = 0.0
        let recordsTraction = !piola.isEmpty
        // Read only the needed fields per element. Copying a whole `Material`
        // (its optional provenance holds a URL) in this loop dominated the step time.
        let materials = body.elementMaterials
        // One model list for the whole loop: the body's model when there is no per-element choice, else its
        // regions. `regionIndex` is the old `ElementHistory.model(for:)` without copying the model out.
        let models = plastic.map { $0.elementModel == nil ? [$0.model] : $0.regionModels } ?? []
        let regionIndex = plastic?.elementModel
        let heated = plastic.map { !$0.thermal.isEmpty } ?? false
        let stepTime = plastic?.stepTime ?? 0
        let reference = body.position
        var failed = false
        elements.withUnsafeBufferPointer { elements in
        position.withUnsafeBufferPointer { position in
        reference.withUnsafeBufferPointer { reference in
        models.withUnsafeBufferPointer { models in
        forces.withUnsafeMutableBufferPointer { forces in
        strain.withUnsafeMutableBufferPointer { strain in
            for i in 0..<count {
                let e = elements[i]
                let started = timing.mark()
                let mu, lambda: Double
                if let materials {
                    let young = materials[i].young, poisson = materials[i].poisson
                    mu = Material.shear(young: young, poisson: poisson)
                    lambda = Material.lambda(young: young, poisson: poisson)
                } else {
                    mu = uniformMu
                    lambda = uniformLambda
                }
                let pa = position[e.a]
                let u = position[e.b] - pa
                let v = position[e.c] - pa
                let fx = u * e.g1.x + v * e.g2.x
                let fy = u * e.g1.y + v * e.g2.y
                let j = cross2D(fx, fy)
                guard j > 0, j.isFinite else { failed = true; return }
                let xx = simd_length_squared(fx)
                let yy = simd_length_squared(fy)
                strain[i] = 0.5 * ((measuresVertical ? yy : xx) - 1)
                let kinematicsEnd = timing.mark()
                var stress: ElementPiola
                let region: Int
                if models.isEmpty {
                    region = -1
                } else if let regionIndex {
                    region = Int(regionIndex[i])
                } else {
                    region = 0
                }
                if region >= 0 {
                    let response: J2Response
                    if models[region].softening != nil, heated {
                        guard let softened = models[region].update(x: fx, y: fy, from: plastic!.current[i],
                                                                   thermal: plastic!.thermal[i], dt: stepTime,
                                                                   size: (2 * e.area).squareRoot()) else {
                            failed = true; return
                        }
                        response = softened
                        plastic!.thermalNext[i] = softened.thermal!
                    } else {
                        guard let plain = models[region].update(x: fx, y: fy, from: plastic!.current[i]) else {
                            failed = true; return
                        }
                        response = plain
                        if heated { plastic!.thermalNext[i] = plastic!.thermal[i] }
                    }
                    plastic!.next[i] = response.history
                    stress = ElementPiola(response.piolaX, response.piolaY)
                    let alpha = response.history.equivalentStrain
                    plasticArea += e.area
                    energy.meanPlasticStrain += e.area * alpha
                    energy.peakPlasticStrain = max(energy.peakPlasticStrain, alpha)
                    energy.peakOutOfPlaneStress = max(energy.peakOutOfPlaneStress, abs(response.cauchyZZ))
                    energy.elastic += e.area * response.elasticEnergy
                    energy.hardening += e.area * response.hardeningEnergy
                    energy.dissipation += e.area * response.dissipation
                } else {
                    // P = mu F + (lambda ln J - mu) F^(-T), with Fzz = 1.
                    let logJ = log(j)
                    let pressure = (lambda * logJ - mu) / j
                    stress = ElementPiola(mu * fx + pressure * Point(fy.y, -fy.x),
                                          mu * fy + pressure * Point(-fx.y, fx.x))
                    energy.elastic += e.area * (0.5 * mu * (xx + yy - 2 - 2 * logJ) + 0.5 * lambda * logJ * logJ)
                }
                if damping != nil {
                    // Artificial bulk viscosity (BulkViscosity.swift). The rate comes from positions only:
                    // ln(J_{n+1} / J_n) / dt, where (x_{n+1} − x_n) / dt is the half-step velocity of velocity Verlet.
                    let old0 = reference[e.b] - reference[e.a]
                    let old1 = reference[e.c] - reference[e.a]
                    let jOld = cross2D(old0 * e.g1.x + old1 * e.g2.x, old0 * e.g1.y + old1 * e.g2.y)
                    guard jOld > 0 else { failed = true; return }
                    let model = damping!.model
                    let rate = log(j / jOld) / damping!.dt
                    var q = 0.0
                    if rate < 0 {
                        // Same numbers as `Material.waveSpeed` and `.density` of this element's material.
                        let density = materials?[i].density ?? uniformDensity
                        let length = (e.area * j).squareRoot()
                        let waveSpeed = ((lambda + 2 * mu) / density).squareRoot()
                        // Current density ρ0 / J.
                        q = density / j * length
                            * (model.linear * waveSpeed * -rate + model.quadratic * model.quadratic * length * rate * rate)
                        // P_q = −q J F^(−T) = −q cofactor(F); the cofactor columns match the pressure term above.
                        stress = ElementPiola(stress.x - q * Point(fy.y, -fy.x), stress.y - q * Point(-fx.y, fx.x))
                        damping!.trialDamping = max(damping!.trialDamping,
                                                    model.damping(length: length, waveSpeed: waveSpeed, rate: rate))
                    }
                    // Work done against q over the step, trapezoid rule per reference area: A · q̄ · (J_n − J_{n+1}).
                    damping!.trialWork += e.area * 0.5 * (damping!.q[i] + q) * (jOld - j)
                    damping!.next[i] = q
                }
                guard stress.x.x.isFinite && stress.x.y.isFinite && stress.y.x.isFinite && stress.y.y.isFinite else {
                    failed = true; return
                }
                let constitutiveEnd = timing.mark()
                if recordsTraction { piola[i] = stress }
                // ElementPiola.accumulate, written against the buffer.
                let px = -e.area * stress.x, py = -e.area * stress.y
                forces[e.a] += px * e.g0.x + py * e.g0.y
                forces[e.b] += px * e.g1.x + py * e.g1.y
                forces[e.c] += px * e.g2.x + py * e.g2.y
                timing.record(started: started, kinematicsEnd: kinematicsEnd, constitutiveEnd: constitutiveEnd)
            }
        }
        }
        }
        }
        }
        }
        if failed { return nil }
        if plasticArea > 0 { energy.meanPlasticStrain /= plasticArea }
        return energy.total.isFinite ? energy : nil
    }

    /// Faster-runs step 3 prototype (research/faster-runs/BENCHMARKS.md). Off unless `elementThreads` > 1.
    /// Same element arithmetic as the serial loop above (copied, so the two must change together).
    ///
    /// The elements are cut into `threads` contiguous chunks that run at once. A node used only by elements of
    /// one chunk gets its force added straight into `forces` by that chunk, in element order, as the serial loop
    /// would. A node shared with another chunk gets nothing during the parallel part: its contributions are kept
    /// in the chunk's log and added afterwards by one thread, chunk by chunk, so again in element order. The energy
    /// terms are kept per element and summed in element order. So every number is bit-identical to the serial
    /// loop for any thread count. A failed element stops the step as before, but other chunks may already have
    /// written their (discarded) trial history.
    /// On by default since the Mac check (M4 Air, 2026-12-06): 2.4x on a 3,870-triangle plastic plate at 4 threads,
    /// identical hashes at 1 and 4 threads. Four threads matches the M4's performance cores.
    nonisolated(unsafe) package static var elementThreads = min(4, ProcessInfo.processInfo.activeProcessorCount)
    /// Bodies below this much work (triangles, x4 for plastic ones) stay serial: dispatch costs a few microseconds
    /// per step. A 3,330-triangle elastic bar gained nothing on the Mac; a 3,870-triangle plastic plate gained 2.4x.
    nonisolated(unsafe) package static var elementThreadMinimum = 8_000

    private struct PlasticTerms {
        var plastic = false
        var plasticStrain = 0.0, alpha = 0.0, outOfPlane = 0.0, hardening = 0.0, dissipation = 0.0
    }

    private struct ViscousTerms {
        var compressing = false
        var work = 0.0, damping = 0.0
    }

    private struct SharedForce {
        let node: Int
        let force: Point
    }

    private struct ThreadedKernel: @unchecked Sendable {
        let elements: UnsafeBufferPointer<Triangle>
        let span: UnsafeBufferPointer<SIMD2<Int32>>
        let position: UnsafeBufferPointer<Point>
        let reference: UnsafeBufferPointer<Point>
        let models: UnsafeBufferPointer<J2Model>
        let regionIndex: UnsafeBufferPointer<Int32>?
        let materials: UnsafeBufferPointer<Material>?
        let current: UnsafeBufferPointer<J2History>
        let next: UnsafeMutableBufferPointer<J2History>
        let thermal: UnsafeBufferPointer<ThermalPoint>
        let thermalNext: UnsafeMutableBufferPointer<ThermalPoint>
        let q: UnsafeBufferPointer<Double>
        let qNext: UnsafeMutableBufferPointer<Double>
        let viscousModel: BulkViscosity?
        let viscousDt: Double
        let strain: UnsafeMutableBufferPointer<Double>
        let piola: UnsafeMutableBufferPointer<ElementPiola>
        let forces: UnsafeMutableBufferPointer<Point>
        let elastic: UnsafeMutableBufferPointer<Double>
        let plasticTerms: UnsafeMutableBufferPointer<PlasticTerms>
        let viscousTerms: UnsafeMutableBufferPointer<ViscousTerms>
        let logs: UnsafeMutableBufferPointer<[SharedForce]>
        let failedChunks: UnsafeMutableBufferPointer<Bool>
        let uniformMu, uniformLambda, uniformDensity, stepTime: Double
        let measuresVertical, heated, recordsTraction: Bool
        let chunks: Int

        func run(_ chunk: Int) {
            let count = elements.count
            let lower = count * chunk / chunks, upper = count * (chunk + 1) / chunks
            var shared: [SharedForce] = []
            // Each chunk uses its own copy of the models: no reference count shared between threads.
            let local = models.map { $0.threadPrivateCopy() }
            local.withUnsafeBufferPointer { local in
            for i in lower..<upper {
                guard element(i, models: local, lower: Int32(lower), upper: Int32(upper), shared: &shared) else {
                    failedChunks[chunk] = true
                    break
                }
            }
            }
            logs[chunk] = shared
        }

        @inline(__always) func add(_ node: Int, _ force: Point, lower: Int32, upper: Int32, shared: inout [SharedForce]) {
            let used = span[node]
            if used.x >= lower && used.y < upper {
                forces[node] += force
            } else {
                shared.append(SharedForce(node: node, force: force))
            }
        }

        @inline(__always) func element(_ i: Int, models: UnsafeBufferPointer<J2Model>, lower: Int32, upper: Int32,
                                       shared: inout [SharedForce]) -> Bool {
            let e = elements[i]
            let mu, lambda: Double
            if let materials {
                let young = materials[i].young, poisson = materials[i].poisson
                mu = Material.shear(young: young, poisson: poisson)
                lambda = Material.lambda(young: young, poisson: poisson)
            } else {
                mu = uniformMu
                lambda = uniformLambda
            }
            let pa = position[e.a]
            let u = position[e.b] - pa
            let v = position[e.c] - pa
            let fx = u * e.g1.x + v * e.g2.x
            let fy = u * e.g1.y + v * e.g2.y
            let j = cross2D(fx, fy)
            guard j > 0, j.isFinite else { return false }
            let xx = simd_length_squared(fx)
            let yy = simd_length_squared(fy)
            strain[i] = 0.5 * ((measuresVertical ? yy : xx) - 1)
            var stress: ElementPiola
            let region: Int
            if models.isEmpty {
                region = -1
            } else if let regionIndex {
                region = Int(regionIndex[i])
            } else {
                region = 0
            }
            if region >= 0 {
                let response: J2Response
                if models[region].softening != nil, heated {
                    guard let softened = models[region].update(x: fx, y: fy, from: current[i], thermal: thermal[i],
                                                               dt: stepTime, size: (2 * e.area).squareRoot()) else { return false }
                    response = softened
                    thermalNext[i] = softened.thermal!
                } else {
                    guard let plain = models[region].update(x: fx, y: fy, from: current[i]) else { return false }
                    response = plain
                    if heated { thermalNext[i] = thermal[i] }
                }
                next[i] = response.history
                stress = ElementPiola(response.piolaX, response.piolaY)
                let alpha = response.history.equivalentStrain
                plasticTerms[i] = PlasticTerms(plastic: true, plasticStrain: e.area * alpha, alpha: alpha,
                                               outOfPlane: abs(response.cauchyZZ),
                                               hardening: e.area * response.hardeningEnergy,
                                               dissipation: e.area * response.dissipation)
                elastic[i] = e.area * response.elasticEnergy
            } else {
                if !models.isEmpty { plasticTerms[i].plastic = false }
                let logJ = log(j)
                let pressure = (lambda * logJ - mu) / j
                stress = ElementPiola(mu * fx + pressure * Point(fy.y, -fy.x),
                                      mu * fy + pressure * Point(-fx.y, fx.x))
                elastic[i] = e.area * (0.5 * mu * (xx + yy - 2 - 2 * logJ) + 0.5 * lambda * logJ * logJ)
            }
            if let model = viscousModel {
                let old0 = reference[e.b] - reference[e.a]
                let old1 = reference[e.c] - reference[e.a]
                let jOld = cross2D(old0 * e.g1.x + old1 * e.g2.x, old0 * e.g1.y + old1 * e.g2.y)
                guard jOld > 0 else { return false }
                let rate = log(j / jOld) / viscousDt
                var q = 0.0
                var terms = ViscousTerms()
                if rate < 0 {
                    let density = materials?[i].density ?? uniformDensity
                    let length = (e.area * j).squareRoot()
                    let waveSpeed = ((lambda + 2 * mu) / density).squareRoot()
                    q = density / j * length
                        * (model.linear * waveSpeed * -rate + model.quadratic * model.quadratic * length * rate * rate)
                    stress = ElementPiola(stress.x - q * Point(fy.y, -fy.x), stress.y - q * Point(-fx.y, fx.x))
                    terms.compressing = true
                    terms.damping = model.damping(length: length, waveSpeed: waveSpeed, rate: rate)
                }
                terms.work = e.area * 0.5 * (self.q[i] + q) * (jOld - j)
                viscousTerms[i] = terms
                qNext[i] = q
            }
            guard stress.x.x.isFinite && stress.x.y.isFinite && stress.y.x.isFinite && stress.y.y.isFinite else {
                return false
            }
            if recordsTraction { piola[i] = stress }
            let px = -e.area * stress.x, py = -e.area * stress.y
            add(e.a, px * e.g0.x + py * e.g0.y, lower: lower, upper: upper, shared: &shared)
            add(e.b, px * e.g1.x + py * e.g1.y, lower: lower, upper: upper, shared: &shared)
            add(e.c, px * e.g2.x + py * e.g2.y, lower: lower, upper: upper, shared: &shared)
            return true
        }
    }

    /// Reusable per-element energy scratch; a lock because two bodies can assemble at once on the two-lane path.
    private final class TermScratch: @unchecked Sendable {
        private let lock = NSLock()
        private var free: [([Double], [PlasticTerms], [ViscousTerms])] = []
        func take(_ count: Int, plastic: Bool, viscous: Bool) -> ([Double], [PlasticTerms], [ViscousTerms]) {
            lock.lock()
            var arrays = free.popLast() ?? ([], [], [])
            lock.unlock()
            if arrays.0.count < count { arrays.0 = [Double](repeating: 0, count: count) }
            if plastic && arrays.1.count < count { arrays.1 = [PlasticTerms](repeating: PlasticTerms(), count: count) }
            if viscous && arrays.2.count < count { arrays.2 = [ViscousTerms](repeating: ViscousTerms(), count: count) }
            return arrays
        }
        func put(_ arrays: ([Double], [PlasticTerms], [ViscousTerms])) {
            lock.lock()
            if free.count < 4 { free.append(arrays) }
            lock.unlock()
        }
    }
    private static let termScratch = TermScratch()

    private static func assembleElementsThreaded(
        body: Body, position: [Point], forces: inout [Point], strain: inout [Double],
        history: inout ElementHistory?, piola: inout [ElementPiola], viscous: inout ViscousState?, threads: Int
    ) -> ElementEnergy? {
        if viscous != nil {
            viscous!.trialWork = 0
            viscous!.trialDamping = 0
        }
        var plastic = history
        history = nil
        var damping = viscous
        viscous = nil
        defer {
            history = plastic
            viscous = damping
        }
        let elements = body.mesh.elements
        let span = body.mesh.nodeElementSpan
        let count = elements.count
        precondition(strain.count == count && (piola.isEmpty || piola.count == count))
        precondition(position.count == forces.count && span.count == forces.count
                     && (damping == nil || body.position.count == forces.count))
        precondition(plastic.map { $0.current.count == count && $0.next.count == count } ?? true)
        precondition(plastic.map { $0.thermal.isEmpty || ($0.thermal.count == count && $0.thermalNext.count == count) } ?? true)
        precondition(damping.map { $0.q.count == count && $0.next.count == count } ?? true)
        for i in forces.indices { forces[i] = .zero }
        let models = plastic.map { $0.elementModel == nil ? [$0.model] : $0.regionModels } ?? []
        let regionIndex = plastic?.elementModel
        let materials = body.elementMaterials
        let reference = body.position
        let heated = plastic.map { !$0.thermal.isEmpty } ?? false
        let current = plastic?.current ?? []
        var next = plastic?.next ?? []
        let thermal = plastic?.thermal ?? []
        var thermalNext = plastic?.thermalNext ?? []
        let q = damping?.q ?? []
        var qNext = damping?.next ?? []
        let recordsTraction = !piola.isEmpty
        let uniformMu = body.material.shear, uniformLambda = body.material.lambda
        let uniformDensity = body.material.density, measuresVertical = body.measuresVerticalStrain
        let stepTime = plastic?.stepTime ?? 0, viscousModel = damping?.model, viscousDt = damping?.dt ?? 0
        // Take the per-element arrays out of their holders so the threads write uniquely held buffers.
        plastic?.next = []
        plastic?.thermalNext = []
        damping?.next = []
        var (elastic, plasticTerms, viscousTerms) = termScratch.take(count, plastic: !models.isEmpty,
                                                                     viscous: viscousModel != nil)
        var logs = [[SharedForce]](repeating: [], count: threads)
        var failedChunks = [Bool](repeating: false, count: threads)
        elements.withUnsafeBufferPointer { elements in
        span.withUnsafeBufferPointer { span in
        position.withUnsafeBufferPointer { position in
        reference.withUnsafeBufferPointer { reference in
        models.withUnsafeBufferPointer { models in
        current.withUnsafeBufferPointer { current in
        next.withUnsafeMutableBufferPointer { next in
        thermal.withUnsafeBufferPointer { thermal in
        thermalNext.withUnsafeMutableBufferPointer { thermalNext in
        q.withUnsafeBufferPointer { q in
        qNext.withUnsafeMutableBufferPointer { qNext in
        strain.withUnsafeMutableBufferPointer { strain in
        piola.withUnsafeMutableBufferPointer { piola in
        forces.withUnsafeMutableBufferPointer { forces in
        elastic.withUnsafeMutableBufferPointer { elastic in
        plasticTerms.withUnsafeMutableBufferPointer { plasticTerms in
        viscousTerms.withUnsafeMutableBufferPointer { viscousTerms in
        logs.withUnsafeMutableBufferPointer { logs in
        failedChunks.withUnsafeMutableBufferPointer { failedChunks in
            func run(_ regionIndex: UnsafeBufferPointer<Int32>?, _ materials: UnsafeBufferPointer<Material>?) {
                let kernel = ThreadedKernel(
                    elements: elements, span: span, position: position, reference: reference, models: models,
                    regionIndex: regionIndex, materials: materials, current: current, next: next,
                    thermal: thermal, thermalNext: thermalNext, q: q, qNext: qNext,
                    viscousModel: viscousModel, viscousDt: viscousDt, strain: strain, piola: piola, forces: forces,
                    elastic: elastic, plasticTerms: plasticTerms, viscousTerms: viscousTerms, logs: logs,
                    failedChunks: failedChunks, uniformMu: uniformMu, uniformLambda: uniformLambda,
                    uniformDensity: uniformDensity, stepTime: stepTime, measuresVertical: measuresVertical,
                    heated: heated, recordsTraction: recordsTraction, chunks: threads)
                DispatchQueue.concurrentPerform(iterations: threads, execute: kernel.run)
            }
            switch (regionIndex, materials) {
            case let (r?, m?): r.withUnsafeBufferPointer { r in m.withUnsafeBufferPointer { m in run(r, m) } }
            case let (r?, nil): r.withUnsafeBufferPointer { r in run(r, nil) }
            case let (nil, m?): m.withUnsafeBufferPointer { m in run(nil, m) }
            case (nil, nil): run(nil, nil)
            }
        }
        }
        }
        }
        }
        }
        }
        }
        }
        }
        }
        }
        }
        }
        }
        }
        }
        }
        }
        plastic?.next = next
        plastic?.thermalNext = thermalNext
        damping?.next = qNext
        defer { termScratch.put((elastic, plasticTerms, viscousTerms)) }
        if failedChunks.contains(true) { return nil }
        let joinStarted = ElementReductionClock.enabled ? AssemblyWork.now : 0
        defer { if joinStarted != 0 { ElementReductionClock.nanoseconds += AssemblyWork.now - joinStarted } }
        // Shared nodes, chunk by chunk: element order. Each started at zero, as in the serial loop.
        forces.withUnsafeMutableBufferPointer { forces in
            for chunkLog in logs { for entry in chunkLog { forces[entry.node] += entry.force } }
        }
        // Energy terms in element order: the same additions, in the same order, as the serial loop.
        var energy = ElementEnergy()
        var plasticArea = 0.0
        var trialWork = 0.0, trialDamping = 0.0
        elements.withUnsafeBufferPointer { elements in
        elastic.withUnsafeBufferPointer { elastic in
        plasticTerms.withUnsafeBufferPointer { plasticTerms in
        viscousTerms.withUnsafeBufferPointer { viscousTerms in
            let hasPlastic = !models.isEmpty, hasViscous = viscousModel != nil
            for i in 0..<count {
                if hasPlastic && plasticTerms[i].plastic {
                    let t = plasticTerms[i]
                    plasticArea += elements[i].area
                    energy.meanPlasticStrain += t.plasticStrain
                    energy.peakPlasticStrain = max(energy.peakPlasticStrain, t.alpha)
                    energy.peakOutOfPlaneStress = max(energy.peakOutOfPlaneStress, t.outOfPlane)
                    energy.elastic += elastic[i]
                    energy.hardening += t.hardening
                    energy.dissipation += t.dissipation
                } else {
                    energy.elastic += elastic[i]
                }
                if hasViscous {
                    if viscousTerms[i].compressing { trialDamping = max(trialDamping, viscousTerms[i].damping) }
                    trialWork += viscousTerms[i].work
                }
            }
        }
        }
        }
        }
        if damping != nil {
            damping!.trialWork = trialWork
            damping!.trialDamping = trialDamping
        }
        if plasticArea > 0 { energy.meanPlasticStrain /= plasticArea }
        return energy.total.isFinite ? energy : nil
    }
}

extension BodyStep {
    func replayStress(_ index: Int) -> AssemblyStress {
        let e = body.mesh.elements[index]
        let u = body.position[e.b] - body.position[e.a]
        let v = body.position[e.c] - body.position[e.a]
        let x = u * e.g1.x + v * e.g2.x
        let y = u * e.g1.y + v * e.g2.y
        let j = cross2D(x, y)
        let xx, yy, xy, zz: Double
        if let history, let model = history.model(for: index), let response = model.update(x: x, y: y, from: history.current[index], thermal: history.thermalInput(index), dt: history.stepTime) {
            // Cauchy stress is P Fᵀ / J. Average the two shear components
            // to remove floating-point asymmetry.
            let px = response.piolaX, py = response.piolaY
            xx = (px.x * x.x + py.x * y.x) / j
            yy = (px.y * x.y + py.y * y.y) / j
            xy = (px.x * x.y + py.x * y.y + px.y * x.x + py.y * y.x) / (2 * j)
            zz = response.cauchyZZ
        } else {
            let material = body.elementMaterials?[index] ?? body.material
            let mu = material.shear
            let volumetric = material.lambda * log(j)
            xx = (mu * (x.x * x.x + y.x * y.x - 1) + volumetric) / j
            yy = (mu * (x.y * x.y + y.y * y.y - 1) + volumetric) / j
            xy = mu * (x.x * x.y + y.x * y.y) / j
            zz = volumetric / j
        }
        let center = (xx + yy) / 2
        let radius = hypot((xx - yy) / 2, xy)
        let q = ((xx - yy) * (xx - yy) + (xx - zz) * (xx - zz) + (yy - zz) * (yy - zz)) / 2 + 3 * xy * xy
        return AssemblyStress(equivalent: q.squareRoot(), pressure: -(xx + yy + zz) / 3,
                              maximumPrincipal: max(center + radius, zz), minimumPrincipal: min(center - radius, zz))
    }

    func equivalentCauchyStress() -> [Double] {
        body.mesh.elements.indices.map { cauchyFields($0, includePressure: false).equivalent }
    }

    func cauchyFields(_ index: Int, includePressure: Bool = true, includeEquivalent: Bool = true)
        -> (pressure: Double, equivalent: Double) {
        let e = body.mesh.elements[index]
        let u = body.position[e.b] - body.position[e.a]
        let v = body.position[e.c] - body.position[e.a]
        let x = u * e.g1.x + v * e.g2.x
        let y = u * e.g1.y + v * e.g2.y
        let jacobian = cross2D(x, y)
        if let history, let model = history.model(for: index) {
            let pressure = includePressure ? -model.bulk * log(jacobian) / jacobian : 0
            let equivalent = includeEquivalent
                ? (model.update(x: x, y: y, from: history.current[index], thermal: history.thermalInput(index), dt: history.stepTime)?.equivalentStress ?? 0) / jacobian : 0
            return (pressure, equivalent)
        }
        let material = body.elementMaterials?[index] ?? body.material
        // Plane strain has Fzz = 1. Pressure is positive in compression.
        let xx = x.x * x.x + y.x * y.x
        let yy = x.y * x.y + y.y * y.y
        let pressure = includePressure
            ? -(material.shear * (xx + yy - 2) / 3 + material.lambda * log(jacobian)) / jacobian : 0
        guard includeEquivalent else { return (pressure, 0) }
        let xy = x.x * x.y + y.x * y.y
        let norm = ((xx - yy) * (xx - yy) + (xx - 1) * (xx - 1) + (yy - 1) * (yy - 1)) / 2 + 3 * xy * xy
        return (pressure, material.shear / jacobian * norm.squareRoot())
    }
}
