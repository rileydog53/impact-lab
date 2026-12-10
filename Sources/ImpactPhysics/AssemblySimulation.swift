import Dispatch
import Foundation
import simd

private struct MaterialAnchor: Sendable {
    let element: Int
    let weights: SIMD3<Double>

    static func locate(_ point: Point, mesh: Mesh) -> Self? {
        for (i, triangle) in mesh.elements.enumerated() {
            let offset = point - mesh.reference[triangle.a]
            let b = simd_dot(offset, triangle.g1), c = simd_dot(offset, triangle.g2)
            if min(b, c, 1 - b - c) >= -1e-10 {
                return Self(element: i, weights: SIMD3(1 - b - c, b, c))
            }
        }
        return nil
    }

    private init(element: Int, weights: SIMD3<Double>) {
        self.element = element
        self.weights = weights
    }

    init(_ point: Point, mesh: Mesh) {
        let reference = mesh.reference
        if let located = Self.locate(point, mesh: mesh) {
            self = located
            return
        }
        var nearest = mesh.boundary[0]
        var distance = Double.infinity
        var weight = 0.0
        // Points in a cavity snap to the closest material boundary.
        for edge in mesh.boundary {
            let a = reference[edge.a], delta = reference[edge.b] - a
            let fraction = min(1, max(0, simd_dot(point - a, delta) / simd_length_squared(delta)))
            let separation = simd_length_squared(point - a - fraction * delta)
            if separation < distance {
                nearest = edge
                distance = separation
                weight = fraction
            }
        }
        element = mesh.elements.firstIndex { triangle in
            let nodes = triangle.nodes
            return (0..<3).contains { nodes[$0] == nearest.a && nodes[($0 + 1) % 3] == nearest.b }
        }!
        let nodes = mesh.elements[element].nodes
        var weights = SIMD3<Double>.zero
        for i in 0..<3 {
            if nodes[i] == nearest.a { weights[i] = 1 - weight }
            if nodes[i] == nearest.b { weights[i] = weight }
        }
        self.weights = weights
    }

    func point(in positions: [Point], mesh: Mesh) -> Point {
        let nodes = mesh.elements[element].nodes
        return weights.x * positions[nodes.x] + weights.y * positions[nodes.y] + weights.z * positions[nodes.z]
    }

    func apply(_ force: Point, mesh: Mesh, to forces: inout [Point]) {
        let nodes = mesh.elements[element].nodes
        for i in 0..<3 { forces[nodes[i]] += weights[i] * force }
    }

    func budget(_ stiffness: Double, mesh: Mesh, into springs: inout [(Int, Double)]) {
        let nodes = mesh.elements[element].nodes
        for i in 0..<3 where weights[i] > 0 {
            springs.append((nodes[i], stiffness * weights[i]))
        }
    }
}

// An independently specified elastic pad between the facing surfaces of
// parts 0 and 1. The reference footprint is integrated in material coordinates.
package struct StrikerPad: Sendable {
    package let thickness, modulus: Double
    package let samples: Int

    package init(thickness: Double, modulus: Double, samples: Int) {
        precondition(thickness.isFinite && thickness > 0 && modulus.isFinite && modulus > 0 && samples > 0)
        self.thickness = thickness
        self.modulus = modulus
        self.samples = samples
    }

    package func response(length: Double, stiffness: Double) -> (load: Double, energy: Double) {
        let compression = max(0, thickness - length)
        return (stiffness * compression, 0.5 * stiffness * compression * compression)
    }
}

private struct PadSpring: Sendable {
    let specimen, striker: MaterialAnchor
    let stiffness: Double
}

private struct AssemblyLink: Sendable {
    let connection: Int
    let firstBody, secondBody: Int
    let first, second: MaterialAnchor
    let restLength, stiffness: Double
    let law: CohesiveLaw?

    func sample(extension opening: Double, previous: Double) -> (force: Double, stored: Double, loss: Double, damage: Double, maximum: Double) {
        if let law {
            let value = law.evaluate(opening: max(0, opening), previousMaximum: previous, canSeparate: true)
            return (value.traction, value.bondEnergy, value.dissipated, law.damage(at: value.maximumOpening), value.maximumOpening)
        }
        let force = stiffness * opening
        return (force, 0.5 * force * opening, 0, 0, 0)
    }
}

public struct AssemblyLinkReading: Sendable {
    public let connection: Int
    public let start, end: Point
    public let extensionLength, force, damage: Double
    public let storedEnergy, fractureDissipation: Double
}

public struct AssemblyEnergy: Sendable {
    public internal(set) var kinetic, elastic, contact, connection, hardening, plastic, fracture: Double
    public internal(set) var cohesive = 0.0
    /// Gravitational potential energy relative to the starting positions (J per metre of depth).
    public internal(set) var gravitational = 0.0
    /// Work done against artificial bulk viscosity so far (J per metre of depth): numerical dissipation, not a
    /// material property. Always 0 when the scene leaves bulk viscosity off.
    public internal(set) var viscous = 0.0
    /// Work done on the bodies by moving grips so far (J per metre of depth). The ledger total subtracts it, so the
    /// total stays at the starting energy. Always 0 in a scene without grips.
    public internal(set) var gripWork = 0.0
    /// Gas pockets: gas internal energy plus work against the outside air, U + p_out·V (J per metre of depth).
    public internal(set) var pocketGas = 0.0
    /// Gas pockets: released energy booked as heat passed to the surrounding material (J per metre of depth).
    /// Bookkeeping only for now; it does not yet raise the material's temperature.
    public internal(set) var pocketHeat = 0.0
    /// Gas pockets: total stored energy released so far (J per metre of depth). An energy source, so the
    /// ledger total subtracts it, like grip work. All three are 0 in a scene without pockets.
    public internal(set) var pocketReleased = 0.0
    /// Gas pockets: gas energy carried out through a breach in the wall (J per metre of depth). 0 while sealed.
    public internal(set) var pocketVented = 0.0
    /// Work lost at contacts so far to sliding friction and the approach damper (J per metre of depth). It heats the
    /// touching faces of metals that track temperature; for other materials it is booked here only.
    public internal(set) var contactLoss = 0.0
    public var total: Double { kinetic + elastic + contact + connection + hardening + plastic + fracture + cohesive + gravitational + viscous - gripWork + pocketGas + pocketHeat - pocketReleased + pocketVented + contactLoss }
}

public struct FragmentContactReading: Sendable {
    public let parts, pieces: SIMD2<Int>
    public let time: Double
    public internal(set) var lastTime: Double
    public internal(set) var firstExposedTime: Double?
    public var onExposedFace: Bool { firstExposedTime != nil }
    public internal(set) var normalImpulse: Double
}

private struct FragmentPair: Hashable, Sendable {
    let parts, pieces: SIMD2<Int>
}

private struct FragmentLoad {
    let load: Double
    let onExposedFace: Bool
}

public struct AssemblySimulation: Sendable {
    private struct Pair: Sendable {
        let a, b: Int
        let contact: BoundaryContact
    }

    private struct ContactDomain {
        let part: Int
        let proxy: FractureSurface?
        let surface: ContactSurface
        let position: [Point]
        let bounds: ContactBounds
        var force: [Point]

        init(part: Int, proxy: FractureSurface?, surface: ContactSurface, position: [Point]) {
            self.part = part
            self.proxy = proxy
            self.surface = surface
            self.position = position
            bounds = ContactBounds(surface: surface, position: position)
            force = Array(repeating: .zero, count: position.count)
        }
    }

    public let scene: AssemblyScene
    public let dt: Double
    /// What sets `dt`, for the run-cost display. Has no effect on the calculation.
    public let timestep: TimestepDiagnosis
    public let initialIssue: String?
    public private(set) var time = 0.0
    public private(set) var failure: String?
    /// Largest gravitational work released so far on accepted steps (J/m): how far the potential
    /// energy has dropped below its starting value. Part of the energy scale in `EnergyAcceptance`.
    public private(set) var peakGravitationalRelease = 0.0
    /// Largest work grips have done on the bodies so far (J/m); 0 without grips.
    public private(set) var peakGripWork = 0.0
    /// Largest fraction of critical damping that artificial bulk viscosity reached in any element on an accepted step.
    public private(set) var peakViscousDamping = 0.0
    package private(set) var rejectedEnergy: AssemblyEnergy?
    package private(set) var rejectedPenetration: Double?
    package private(set) var rejectedContactDomains: SIMD4<Int>?
    package private(set) var peakContactDomains: SIMD4<Int>?
    package private(set) var rejectedContactEnergy: Double?
    package var probeDetachment = false
    package private(set) var detachmentProbes: [DetachmentContactProbe] = []
    package private(set) var maxInsertionContactJump = 0.0
    package private(set) var maxInterbodyTopologyJump = 0.0

    package func contactTrack(_ corners: SIMD3<Int>, part: Int) -> ContactFeatureTrack? {
        fractures[part]?.contactTrack(corners, at: steps[part].body.position)
    }
    public private(set) var peakRelativePenetration = 0.0
    /// Thinnest section of each body on its real mesh (nil for a fixture or a body that is not slender), measured
    /// once at setup. Reporting only; see ThinLayers.swift.
    public private(set) var thinSections: [ThinSection?] = []
    /// Set once, the first time a contact overlap goes deeper than `ThinSection.squeezeWarningShare` of a thin
    /// layer's thickness: a warning in plain words. The 10%-of-an-edge stop is unchanged; this only speaks earlier.
    public private(set) var squeezeWarning: String?
    /// When a run stops on overlap, energy books or an inverted element: what the solver saw at the first bad step
    /// (which bodies, overlap on each side of the thinner one, smallest element, time-step limit, energy shares).
    /// Diagnostics for checking, not a cause; the stop message itself is unchanged.
    public private(set) var stopReport: String?
    private var squeezeCheckedDepth = 0.0
    /// Deepest absolute contact overlap (m) on any accepted step. Reporting only.
    public private(set) var peakPenetrationDepth = 0.0
    public private(set) var firstContactTimes: [SIMD2<Int>: Double] = [:]
    public private(set) var activeContacts: [SIMD2<Int>] = []
    public private(set) var linkReadings: [AssemblyLinkReading] = []
    public private(set) var fragmentContacts: [FragmentContactReading] = []
    package var work: AssemblyWork?
    /// FNV-1a over every body's positions, velocities and forces, the energies, the active contact list in order, the
    /// contact loads and the crack counts, for comparing two settings step by step. Never part of a timed run.
    package var contactStateHash: UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        func mix(_ value: Double) { hash = (hash ^ value.bitPattern) &* 0x100000001b3 }
        for step in steps {
            for list in [step.body.position, step.body.velocity, step.internalForce, step.appliedForce] {
                for p in list { mix(p.x); mix(p.y) }
            }
        }
        let e = energy
        for v in [e.kinetic, e.elastic, e.contact, e.contactLoss, e.cohesive, e.fracture, e.plastic] { mix(v) }
        mix(peakRelativePenetration); mix(peakPenetrationDepth)
        for pair in activeContacts { mix(Double(pair.x)); mix(Double(pair.y)) }
        for key in normalLoads.keys.sorted(by: { ($0.x, $0.y) < ($1.x, $1.y) }) { mix(Double(key.x)); mix(Double(key.y)); mix(normalLoads[key]!) }
        for fracture in fractures { mix(Double(fracture?.reading.insertedEdges ?? 0)); mix(Double(fracture?.reading.pieces ?? 0)) }
        mix(Double(fragmentContacts.count))
        for c in fragmentContacts {
            for v in [c.parts.x, c.parts.y, c.pieces.x, c.pieces.y] { mix(Double(v)) }
            for v in [c.time, c.lastTime, c.firstExposedTime ?? -1, c.normalImpulse] { mix(v) }
        }
        return hash
    }
    package var gasSubsteps: Int { flows.reduce(0) { $0 + $1.substeps } }
    /// Grid size of each flowing gas pocket, for the speed profile.
    package var gasGridSizes: [SIMD2<Int>] { flows.map { SIMD2($0.grid.nx, $0.grid.ny) } }
    /// FNV-1a over the bit patterns of every gas grid array, its books, its next stable step and the run's time step.
    /// Used to compare two builds step by step; never part of a timed run.
    package var gasStateHash: UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        func mix(_ value: Double) { hash = (hash ^ value.bitPattern) &* 0x100000001b3 }
        mix(dt); mix(time)
        for flow in flows {
            let g = flow.grid
            for array in [g.rho, g.mx, g.my, g.en, g.tr, g.watchedFlow] { for v in array { mix(v) } }
            mix(g.outMass); mix(g.outEnergy); mix(g.outTracer); mix(g.maxStableDt()); mix(flow.storedEnergy)
            mix(Double(g.slopeFallbacks)); mix(Double(g.floorClamps)); mix(Double(flow.substeps))
            mix(flow.breachTime ?? -1); mix(flow.wallTornTime ?? -1)
        }
        return hash
    }
    package var sampleKernels = false
    private var preparationLanes: [[Int]] = []
    private var preparationEnergies: [ElementEnergy?] = []

    /// Element-weight on each of the two CPU lanes the run would use. Parallel FEM
    /// is used only when the lighter lane carries at least `parallelThreshold`.
    public var laneLoads: (heavier: Int, lighter: Int) {
        let weights = steps.map { $0.fixture ? 0 : $0.strain.count * ($0.history == nil ? 1 : 2) }
        var loads = [0, 0]
        for i in steps.indices.sorted(by: { (weights[$0], -$0) > (weights[$1], -$1) }) {
            loads[loads[0] <= loads[1] ? 0 : 1] += weights[i]
        }
        return (loads.max()!, loads.min()!)
    }
    public static let parallelThreshold = 5_000
    /// Element-weight updated every step: elements, doubled for plastic bodies, fixtures excluded.
    public var elementWeight: Int { laneLoads.heavier + laneLoads.lighter }

    package mutating func configureParallelFEM(_ enabled: Bool) {
        preparationLanes = []
        preparationEnergies = []
        guard enabled, ProcessInfo.processInfo.activeProcessorCount > 1, steps.count > 1 else { return }
        let weights = steps.map { $0.fixture ? 0 : $0.strain.count * ($0.history == nil ? 1 : 2) }
        var lanes: [[Int]] = [[], []]
        var loads = [0, 0]
        for i in steps.indices.sorted(by: { (weights[$0], -$0) > (weights[$1], -$1) }) {
            let lane = loads[0] <= loads[1] ? 0 : 1
            lanes[lane].append(i)
            loads[lane] += weights[i]
        }
        // Dispatch has a cost at every timestep. Require work on both lanes
        // in the range tested by the fine metal and multi-body benchmarks.
        guard loads.min()! >= Self.parallelThreshold else { return }
        preparationLanes = lanes
        preparationEnergies = Array(repeating: nil, count: steps.count)
    }

    package var statePayload: AssemblyStatePayload {
        steps.reduce(into: AssemblyStatePayload()) { total, step in
            let payload = step.statePayload
            total.bytes += payload.bytes
            total.elasticElements += payload.elasticElements
            total.plasticElements += payload.plasticElements
            total.tractionElements += payload.tractionElements
        }
    }

    private var steps: [BodyStep]
    private var fractures: [MaterialFracture?]
    private var contactWorkspaces: [TriangleContact.Workspace]
    /// Elements around each node, for putting contact heat into a body; rebuilt when the mesh changes.
    private var contactHeatAdjacency: [(nodes: Int, elements: Int, version: Int, around: [[Int]])?] = []
    private var meshVersion: [Int] = []
    /// Shear flow strength of each body for the friction limit (Pa): flow stress at a worked-surface strain of 0.5,
    /// over √3. Infinite for a body that never bends for good.
    private var shearStrength: [Double] = []
    /// Friction forces on each body's nodes in the last accepted step and in the step being tried. Friction work is
    /// booked from them by the trapezoid rule, ½(F_old + F_new)·(how far the node moved), the same rule as the grips,
    /// so the energy ledger matches what the time stepping actually did (the per-contact estimate over-counted on
    /// resting contacts that jiggle).
    private var frictionForce: [[Point]] = []
    /// Contact heat of this step (where it goes, by weight); turned into temperature once the step's booked friction
    /// loss is known, so the heat put into the bodies is exactly the work friction took out (see depositStepHeat).
    private var stepHeat: [(part: Int, node: Int, energy: Double)] = []
    /// The last step's heat weights, used when booked work arrives on a step with no touching nodes (the trailing
    /// half step after faces separate).
    private var lastStepHeat: [(part: Int, node: Int, energy: Double)] = []
    /// Booked friction work not yet turned into heat (J per metre of depth).
    private var contactHeatOwed = 0.0
    private var nextFrictionForce: [[Point]] = []
    /// Overlap a node was already inside another body by when it first became a contact node: a crack face that has
    /// just finished opening, with soft material (rubber) already squeezed into the gap (Joseph's 40-plate stack,
    /// 2026-12-08: the new face found rubber 1.1 mm deep and its contact spring put 18,000 J/m into one step). Only
    /// overlap beyond this pushes; it shrinks as the node comes out and is forgotten once the node is clear. Keyed by
    /// (pressing body, its node, the body pressed into). Empty, and every scene bit-identical, unless that happens.
    private var bornOverlap: [SIMD3<Int>: Double] = [:]
    /// Each cracked body's contact nodes after its last surface change, and the change it belongs to (failed faces,
    /// pieces), so the nodes that become contact nodes are known.
    private var contactNodes: [Int: (signature: SIMD2<Int>, nodes: Set<Int>)] = [:]
    private var nextBornOverlap: [SIMD3<Int>: Double] = [:]
    /// Verification: born overlaps held after the last accepted step (pressing body, node, body pressed into, depth m).
    package var bornOverlaps: [(part: Int, node: Int, other: Int, depth: Double)] {
        bornOverlap.map { ($0.key.x, $0.key.y, $0.key.z, $0.value) }.sorted { $0.depth > $1.depth }
    }
    private var nextContactNodes: [Int: (signature: SIMD2<Int>, nodes: Set<Int>)] = [:]
    private let hasFracture: Bool
    private let hasGrips: Bool
    private let interbodyStiffnessScale: Double
    /// Multiplier on the contact stiffness between bodies for this run (1 plain, 2 with cracking, more for fast hits).
    package var contactStiffnessScale: Double { interbodyStiffnessScale }
    private let insertionEnabled: Bool
    private let surfaces: [ContactSurface]
    private let pairs: [Pair]
    private let links: [AssemblyLink]
    private let gaugeAnchors: [(part: Int, anchor: MaterialAnchor)]
    private let strikerPad: StrikerPad?
    private let padSprings: [PadSpring]
    package private(set) var padPeakCompression = 0.0
    private var maxima: [Double]
    private var openFragmentContacts: [FragmentPair: (event: Int, load: Double)] = [:]
    private var normalLoads: [SIMD2<Int>: Double] = [:]
    private var energy: AssemblyEnergy
    private var pockets: [GasPocketState] = []
    /// Gas pockets solved with the experimental 2D gas flow model (`GasPocket.flow`); empty unless a scene asks for it.
    private var flows: [GasFlowState] = []
    /// Charge bodies and the open gas they burn into (nil unless the scene has a charge body: then nothing below runs).
    private var chargeGas: ChargeGasField?
    public let initialEnergy: Double
    /// Downward acceleration (m/s²) applied to every free body, or 0.
    public let gravity: Double
    /// Σ m·y of each body at the start, the zero of gravitational potential.
    private var initialHeightMoments: [Double]

    var recordedNormalLoads: [SIMD2<Int>: Double] { normalLoads }
    var recordedContactPositions: [SIMD2<Int>: ContactLocation] = [:]

    package func replayBody(_ index: Int) -> AssemblyReplayBody {
        let step = steps[index]
        return AssemblyReplayBody(body: step.body, strain: step.strain,
            plasticStrain: plasticStrain(index), plasticWork: plasticWorkDensity(index),
            dissipation: dissipationDensity(index), damage: materialDamage(index),
            stress: step.body.mesh.elements.indices.map(step.replayStress),
            cracks: crackFaces(index), fracture: fractureReading(index), pieces: materialPieces(index),
            temperature: steps[index].history?.temperatures ?? [],
            pocketHeat: pocketHeatDensity(index), elementPieces: elementPieces(index),
            chargeRemaining: chargeFraction(index) ?? [])
    }

    /// The gas pocket in body `part`, or nil if it has none.
    public func gasPocketReading(_ part: Int) -> GasPocketReading? {
        pockets.first { $0.part == part }?.reading(time: time) ?? flows.first { $0.part == part }?.reading(time: time)
    }
    /// The flowing gas of every pocket that uses the 2D gas model, coarsened for the replay (empty otherwise). Display only.
    public func gasFieldSnapshots() -> [GasFieldSnapshot] {
        guard let charge = chargeGasSnapshot() else { return flows.map { $0.fieldSnapshot() } }
        return flows.map { $0.fieldSnapshot() } + [charge]
    }
    /// Gas flow model diagnostics for body `part` (grid, steps, bridged cracks, clamps), or nil.
    package func gasFlowDiagnostics(_ part: Int) -> String? { flows.first { $0.part == part }?.diagnostics }
    /// Pocket heat per reference volume for each element of body `index` (empty without a pocket).
    public func pocketHeatDensity(_ index: Int) -> [Double] {
        let found: (wall: [Int], heat: Double)? = pockets.first(where: { $0.part == index }).map { ($0.wallElements, $0.released - $0.releasedToGas) }
            ?? flows.first(where: { $0.part == index }).map { ($0.wallElements, $0.released - $0.releasedToGas) }
        guard let pocket = found else { return [] }
        let elements = steps[index].body.mesh.elements
        let area = pocket.wall.reduce(0) { $0 + elements[$1].area }
        var density = [Double](repeating: 0, count: elements.count)
        let heat = pocket.heat
        guard area > 0, heat > 0 else { return density }
        for e in pocket.wall { density[e] = heat / area }
        return density
    }
    public var gasPocketReadings: [GasPocketReading] {
        flows.isEmpty ? pockets.map { $0.reading(time: time) } : pockets.map { $0.reading(time: time) } + flows.map { $0.reading(time: time) }
    }

    /// Middle of a pocket's wall in the current positions (average of the wall elements' corners), or nil without a wall.
    private func wallCenter(_ part: Int, _ wall: [Int]) -> Point? {
        guard !wall.isEmpty else { return nil }
        let body = steps[part].body
        var sum = Point(0, 0)
        for e in wall {
            let el = body.mesh.elements[e]
            sum += body.position[el.a] + body.position[el.b] + body.position[el.c]
        }
        return sum / Double(3 * wall.count)
    }

    /// When a release should start now, or nil: time, wall stress, gas or wall temperature, wall pressure, or a nearby charge.
    private func triggerStart(_ release: GasPocket.Release, part: Int, wallElements: [Int], gasTemperature: Double,
                              started: [(center: Point, start: Double)]) -> Double? {
        switch release.trigger {
        case .time:
            return time + dt > release.triggerValue || release.triggerValue <= 0 ? max(time, release.triggerValue) : nil
        case .wallStress:
            let step = steps[part]
            return wallElements.contains(where: { step.cauchyFields($0, includePressure: false).equivalent >= release.triggerValue }) ? time : nil
        case .shock:
            let step = steps[part]
            return wallElements.contains(where: { step.cauchyFields($0, includePressure: true, includeEquivalent: false).pressure >= release.triggerValue }) ? time : nil
        case .temperature:
            if gasTemperature.isFinite, gasTemperature >= release.triggerValue { return time }
            let walls = steps[part].history?.temperatures ?? []
            return wallElements.contains(where: { $0 < walls.count && walls[$0] >= release.triggerValue }) ? time : nil
        case .neighbor:
            guard let own = wallCenter(part, wallElements) else { return nil }
            for other in started {
                let d = simd_distance(own, other.center)
                if d <= release.triggerValue, time >= other.start + d / GasPocket.Release.neighborSignalSpeed { return time }
            }
            return nil
        }
    }

    /// Start any release whose trigger has been reached, using the state just accepted.
    private mutating func checkPocketTriggers() {
        // Charges that have already gone off, for "a nearby charge" triggers (only built when one is waiting).
        var started: [(center: Point, start: Double)] = []
        let waiting = pockets.contains { $0.settings.release?.trigger == .neighbor && $0.releaseStart == nil }
            || flows.contains { $0.settings.release?.trigger == .neighbor && $0.base.releaseStart == nil }
        if waiting {
            for k in pockets.indices { if let t = pockets[k].releaseStart, let c = wallCenter(pockets[k].part, pockets[k].wallElements) { started.append((c, t)) } }
            for k in flows.indices { if let t = flows[k].base.releaseStart, let c = wallCenter(flows[k].part, flows[k].wallElements) { started.append((c, t)) } }
        }
        for k in pockets.indices {
            guard let release = pockets[k].settings.release, pockets[k].releaseStart == nil else { continue }
            let gasT = release.trigger == .temperature ? pockets[k].reading(time: time).temperature : 0
            if let start = triggerStart(release, part: pockets[k].part, wallElements: pockets[k].wallElements, gasTemperature: gasT, started: started) {
                pockets[k].releaseStart = start
            }
        }
        for k in flows.indices {
            guard let release = flows[k].settings.release, flows[k].base.releaseStart == nil else { continue }
            let gasT = release.trigger == .temperature ? flows[k].reading(time: time).temperature : 0
            if let start = triggerStart(release, part: flows[k].part, wallElements: flows[k].wallElements, gasTemperature: gasT, started: started) {
                flows[k].base.releaseStart = start
            }
        }
    }

    public var bodyCount: Int { steps.count }
    /// Temperature (K) of each element of body `index` when heat softening is on, else empty.
    public func temperatureField(_ index: Int) -> [Double] { steps[index].history?.temperatures ?? [] }
    /// Work of tearing in body `index` (J per metre of depth): plastic work done after damage onset plus the elastic
    /// energy released as torn metal softens. The bulk share of the tearing energy; the crack faces book the rest.
    public func bulkTearingWork(_ index: Int) -> Double {
        guard let density = steps[index].history?.tearWorkDensity, !density.isEmpty else { return 0 }
        let elements = steps[index].body.mesh.elements
        return zip(elements, density).reduce(0) { $0 + $1.0.area * $1.1 }
    }
    /// Check-only (heat audit): each element's temperature state of body `index` (empty when it does not track
    /// temperature) and the heat law of one element. Read-only; the time step never calls them.
    package func thermalPoints(_ index: Int) -> [ThermalPoint] { steps[index].history?.thermal ?? [] }
    package func heatLaw(_ index: Int, element: Int) -> HeatSoftening? { steps[index].history?.model(for: element)?.softening }
    /// Hottest patch: the highest area-averaged temperature (K) over a disk of fixed physical `diameter` (m), centred on
    /// each element of a body that tracks temperature in turn, counting the elements of that body (same material
    /// region) whose reference centres lie inside it. Unlike the single hottest element, this does not climb just
    /// because the mesh got finer. nil when no body tracks temperature. Read-only.
    /// Disk size the app shows the hottest patch over (m). Chosen from the copper tear mesh trend (ImpactCheck
    /// --heat-audit trend, research/heat-audit/HEAT_AUDIT.md).
    public static let hotPatchDiameter = 0.002
    public func hottestPatch(diameter: Double) -> Double? {
        var best: Double?
        for index in steps.indices {
            guard let history = steps[index].history, !history.thermal.isEmpty else { continue }
            let field = history.thermal.map(\.temperature)
            let mesh = steps[index].body.mesh
            best = [best, Self.patchPeak(mesh: mesh, temperature: field, diameter: diameter,
                                         region: { history.elementModel?[$0] ?? 0 })].compactMap { $0 }.max()
        }
        return best
    }

    /// Highest disk average of a per-element field (see `hottestPatch`). Elements are binned on a grid of the disk's
    /// size so each disk looks only at nearby elements.
    package static func patchPeak(mesh: Mesh, temperature: [Double], diameter: Double, region: (Int) -> Int32) -> Double? {
        let elements = mesh.elements
        guard !elements.isEmpty, temperature.count == elements.count, diameter > 0 else { return nil }
        let centre = elements.map { (mesh.reference[$0.a] + mesh.reference[$0.b] + mesh.reference[$0.c]) / 3 }
        let radius = diameter / 2, r2 = radius * radius
        var grid: [SIMD2<Int>: [Int]] = [:]
        func cell(_ p: Point) -> SIMD2<Int> { SIMD2(Int((p.x / diameter).rounded(.down)), Int((p.y / diameter).rounded(.down))) }
        for i in elements.indices { grid[cell(centre[i]), default: []].append(i) }
        var best = -Double.infinity
        for i in elements.indices {
            let c = cell(centre[i]), mine = region(i)
            var heat = 0.0, area = 0.0
            for dx in -1...1 { for dy in -1...1 {
                for j in grid[c &+ SIMD2(dx, dy)] ?? [] where region(j) == mine && simd_length_squared(centre[j] - centre[i]) <= r2 {
                    heat += elements[j].area * temperature[j]; area += elements[j].area
                }
            } }
            if area > 0 { best = max(best, heat / area) }
        }
        return best.isFinite ? best : nil
    }

    /// Hottest element (K) over all bodies, nil when heat softening is off or no body can heat.
    public var peakTemperature: Double? {
        steps.compactMap { $0.history?.temperatures.max() }.max()
    }
    /// True when some element is at or past where the Library says melting starts.
    public var anyPastMelting: Bool {
        for step in steps {
            guard let history = step.history, !history.thermal.isEmpty else { continue }
            for (i, point) in history.thermal.enumerated() {
                if let law = history.model(for: i)?.softening, law.isPastMelting(point.temperature) { return true }
            }
        }
        return false
    }
    public func body(_ index: Int) -> Body { steps[index].body }
    /// Check-only: the first uniform gas pocket's wall load for 1 Pa of gauge pressure (see `GasPocketState.loadAudit`).
    package func pocketLoadAudit() -> (nodes: Int, perimeter: Double, area: Double, forceSum: Double, net: Double)? {
        pockets.first.map { $0.loadAudit(position: steps[$0.part].body.position) }
    }
    public func strain(_ index: Int) -> [Double] { steps[index].strain }
    public func plasticStrain(_ index: Int) -> [Double] {
        steps[index].history?.current.map(\.equivalentStrain) ?? []
    }
    /// Accumulated plastic work per reference volume (J/m³, the same as J per m² of section per metre of
    /// depth) for each element of body `index`: initial yield × plastic strain plus stored hardening energy.
    /// Empty for an elastic body. Its area-weighted sum equals the plastic + hardening energy ledger entries.
    public func plasticWorkDensity(_ index: Int) -> [Double] { steps[index].history?.plasticWorkDensity ?? [] }
    /// Modelled plastic dissipation per reference volume (J/m³) of each element of body `index` (initial yield ×
    /// plastic strain); empty for an elastic body. Its area integral is the ledger's plastic dissipation.
    public func dissipationDensity(_ index: Int) -> [Double] { steps[index].history?.dissipationDensity ?? [] }
    /// Area integral of `plasticWorkDensity` over every body (J per metre of depth). A consistency check for
    /// the plastic-work map against the energy ledger; not used by the time step.
    public var plasticWorkIntegral: Double {
        steps.indices.reduce(0) { total, index in
            zip(steps[index].body.mesh.elements, plasticWorkDensity(index)).reduce(total) { $0 + $1.0.area * $1.1 }
        }
    }
    public func stress(_ index: Int) -> [Double] { steps[index].equivalentCauchyStress() }
    /// A connection's length at time zero and the length at which it carries no force, in metres. Start minus
    /// rest is the preload stretch. nil for an unknown connection. For a band of links this is the centre link.
    public func linkLengths(_ connection: Int) -> (start: Double, rest: Double)? {
        let mine = links.filter { $0.connection == connection }
        guard let link = mine.isEmpty ? nil : mine[mine.count / 2],
              scene.connections.indices.contains(connection) else { return nil }
        return (link.restLength + (scene.connections[connection].preload ?? 0), link.restLength)
    }

    public func fractureReading(_ index: Int) -> MaterialFractureReading? { fractures[index]?.reading }
    /// Averaging length l_c (m) of averaged-stress cracking for body `index`, nil when the default rule is used.
    package func averagingLength(_ index: Int) -> Double? { fractures[index]?.averagingLength }
    public func crackFaces(_ index: Int) -> [CrackFace] {
        fractures[index]?.crackFaces(position: steps[index].body.position) ?? []
    }
    public func materialDamage(_ index: Int) -> [Double] { fractures[index]?.elementDamage() ?? [] }
    public func materialPieces(_ index: Int) -> [MaterialPiece] {
        fractures[index]?.pieceMotion(body(index), temperatures: steps[index].history?.temperatures ?? []) ?? []
    }
    /// Which piece each triangle belongs to, only for a body that has broken into more than one piece (else empty).
    public func elementPieces(_ index: Int) -> [Int] {
        guard let fracture = fractures[index], fracture.reading.pieces > 1 else { return [] }
        return fracture.elementPieces
    }

    package func normalLoad(_ a: Int, _ b: Int) -> Double { normalLoads[SIMD2(min(a, b), max(a, b)), default: 0] }

    public func gaugeReading(_ index: Int) -> AssemblyGaugeReading {
        let (part, anchor) = gaugeAnchors[index]
        let step = steps[part]
        let body = step.body
        let field = step.cauchyFields(anchor.element)
        return AssemblyGaugeReading(position: anchor.point(in: body.position, mesh: body.mesh),
                                    velocity: anchor.point(in: body.velocity, mesh: body.mesh),
                                    strain: step.strain[anchor.element], pressure: field.pressure,
                                    equivalentStress: field.equivalent,
                                    plasticStrain: step.history?.current[anchor.element].equivalentStrain ?? 0,
                                    damage: fractures[part]?.elementDamage(anchor.element) ?? 0)
    }

    public func gaugePosition(_ index: Int) -> Point {
        let (part, anchor) = gaugeAnchors[index]
        let body = steps[part].body
        return anchor.point(in: body.position, mesh: body.mesh)
    }

    public func pressure(_ index: Int) -> [Double] {
        steps[index].body.mesh.elements.indices.map { steps[index].cauchyFields($0, includeEquivalent: false).pressure }
    }

    package func fragmentClearances(_ part: Int, to target: Int) -> [(piece: Int, distance: Double)] {
        guard let fracture = fractures[part] else { return [] }
        let targets = fractures[target]?.surfaces.map { ($0.surface, $0.positions(steps[target].body.position)) }
            ?? [(surfaces[target], steps[target].body.position)]
        return fracture.surfaces.map { proxy in
            let position = proxy.positions(steps[part].body.position)
            let distance = targets.map {
                BoundaryContact.clearance(proxy.surface.edges, at: position, to: $0.0.edges, at: $0.1)
            }.min() ?? .infinity
            return (proxy.id, distance)
        }
    }

    public func kineticEnergy(_ index: Int) -> Double { Self.kinetic(body(index)) }
    public var energies: AssemblyEnergy {
        var current = energy
        current.kinetic = steps.indices.reduce(0) { $0 + kineticEnergy($1) }
        return current
    }

    public var momentum: Point {
        steps.reduce(.zero) { sum, item in sum + item.body.totalMass * item.body.centerVelocity }
    }

    public var angularMomentum: Double {
        steps.reduce(0) { sum, item in
            let body = item.body
            return body.mass.indices.reduce(sum) { $0 + cross2D(body.position[$1], body.mass[$1] * body.velocity[$1]) }
        }
    }

    public init(_ scene: AssemblyScene) throws {
        try self.init(scene, refinement: scene.resolution.rawValue, stepLimit: .infinity)
    }

    package init(_ scene: AssemblyScene, refinement: Int, stepLimit: Double,
                 notchDepth: Double = 0, stepScale: Double = 1, interbodyStiffnessScale: Double? = nil,
                 insertionEnabled: Bool = true, strikerPad: StrikerPad? = nil,
                 perElementPlasticity: Bool = false,
                 initialVelocity: ((_ part: Int, _ reference: Point) -> Point)? = nil) throws {
        try scene.validate()
        precondition(refinement > 0 && stepLimit > 0 && stepScale > 0 && notchDepth >= 0)
        self.scene = scene
        let made = try scene.parts.enumerated().map { i, part in
            try part.makeLayeredBody(refinement: part.refinement?.rawValue ?? refinement, notchDepth: i == 0 ? notchDepth : 0)
        }
        var bodies = made.map(\.body)
        // Verification only: a prescribed starting velocity field in each body's reference frame
        // (for example a uniform stretch that pulls a bar apart). Scenes never set this.
        if let initialVelocity {
            for i in bodies.indices {
                bodies[i].velocity = bodies[i].mesh.reference.map { initialVelocity(i, $0) }
            }
        }
        // Ductile tearing (new experiments only): a uniform metal body that bends for good may also open where its
        // damage reaches 1. Off, this is exactly the old construction.
        let tearing = scene.ductileTearingOn
        DuctileDamage.softeningOff = !scene.damageSofteningOn
        DuctileDamage.shearTearing = scene.shearTearingOn
        // Shear tearing: friction between the faces of a sliding crack in a torn metal (the app's typical sliding
        // coefficient for the material against itself, ContactFriction); nil keeps compressed faces shut, as before.
        func slidingFriction(_ part: AssemblyPart) -> Double? {
            scene.shearTearingOn ? ContactFriction.coefficient(part.material, part.material) : nil
        }
        AveragedCracking.on = scene.averagedCrackingOn
        func tears(_ part: AssemblyPart) -> Bool {
            tearing && part.charge == nil && part.plasticity.response == .elastoplastic && part.bondedLayer == nil && part.shape != .round
                && DuctileDamage.law(for: part.material) != nil && HeatSoftening.law(for: part.material) != nil
        }
        let fractures = zip(made, scene.parts).map { made, part -> MaterialFracture? in
            // A charge body burns into gas instead of cracking.
            if part.charge != nil { return nil }
            if let settings = part.fracture {
                return MaterialFracture(body: made.body, settings: settings, layers: part.fractureLayers(layers: made.layers),
                                        tears: tears(part), tearEnergy: DuctileDamage.law(for: part.material)?.resolvedTearEnergy,
                                        slidingFriction: slidingFriction(part))
            }
            return tears(part) ? MaterialFracture(tearingBody: made.body, tearEnergy: DuctileDamage.law(for: part.material)?.resolvedTearEnergy,
                                                              slidingFriction: slidingFriction(part)) : nil
        }
        self.fractures = fractures
        contactWorkspaces = Array(repeating: TriangleContact.Workspace(), count: bodies.count)
        contactHeatAdjacency = Array(repeating: nil, count: bodies.count)
        frictionForce = bodies.map { Array(repeating: .zero, count: $0.position.count) }
        meshVersion = Array(repeating: 0, count: bodies.count)
        hasFracture = fractures.contains { $0 != nil }
        let baseScale = hasFracture ? 2.0 : 1.0
        self.interbodyStiffnessScale = interbodyStiffnessScale
            ?? max(baseScale, Self.fastHitStiffnessScale(bodies: bodies, fixed: scene.parts.map { $0.support?.isFixture == true }))
        self.insertionEnabled = insertionEnabled
        self.strikerPad = strikerPad
        let surfaces = bodies.map(ContactSurface.init)
        self.surfaces = surfaces
        steps = zip(zip(bodies, made), scene.parts).map { pair, part in
            let (body, made) = pair
            let heat = scene.heatSofteningOn
            func model(_ material: Material) -> J2Model {
                let plain = part.plasticity.model(for: material)
                return heat ? plain.softened(HeatSoftening.law(for: material)?.tearing(tears(part) ? DuctileDamage.law(for: material) : nil)) : plain
            }
            var elementJ2 = part.elementPlasticity(layers: made.layers)
            if heat, let layered = elementJ2 {
                elementJ2 = layered.enumerated().map { i, base in
                    base?.softened(HeatSoftening.law(for: body.elementMaterials?[i] ?? body.material))
                }
            }
            elementJ2 = elementJ2 ?? (perElementPlasticity && part.plasticity.response == .elastoplastic
                    ? Array(repeating: model(body.material), count: body.mesh.elements.count) : nil)
            // A charge body stays elastic (its stiffness is a guess; it burns rather than bends).
            if part.charge != nil { elementJ2 = nil }
            var step = BodyStep(body, j2: elementJ2 == nil && part.plasticity.response == .elastoplastic && part.charge == nil
                                    ? model(body.material) : nil,
                                recordsTraction: part.charge == nil && (part.fracture != nil || tears(part)), elementJ2: elementJ2)
            if let support = part.support {
                step.fixture = support.isFixture
                if !support.isFixture { step.clamped = part.clampedNodes(body, edges: part.clampEdges) }
            }
            if let grip = part.grip {
                let nodes = part.clampedNodes(body, grip.edge.support)
                step.grip = GripState(nodes: nodes, start: nodes.map { body.position[$0] })
            }
            return step
        }
        shearStrength = steps.map { step in
            guard let model = step.history?.model else { return .infinity }
            return model.flowStress(at: 0.5) / 3.0.squareRoot()
        }
        hasGrips = scene.parts.contains { $0.grip != nil }
        for (part, step) in zip(scene.parts, steps) where (step.grip?.nodes.count ?? 2) < 2 {
            throw AssemblyError.clampTooFew(part.name)
        }
        for (part, step) in zip(scene.parts, steps) where part.shape == .outline {
            if let support = part.support, !support.isFixture, step.clamped.count < 2 { throw AssemblyError.clampTooFew(part.name) }
        }
        gravity = scene.gravity ?? 0
        initialHeightMoments = bodies.map { body in body.mass.indices.reduce(0) { $0 + body.mass[$1] * body.position[$1].y } }

        var pairs: [Pair] = []
        var allowance = Array(repeating: 0.0, count: bodies.count)
        let bounds = zip(surfaces, bodies).map { ContactBounds(surface: $0, position: $1.position) }
        var issue: AssemblyError?
        for a in bodies.indices {
            for b in (a + 1)..<bodies.count {
                if strikerPad != nil && a == 0 && b == 1 { continue }
                let contact = BoundaryContact(left: surfaces[a], right: surfaces[b], stiffnessScale: self.interbodyStiffnessScale)
                pairs.append(Pair(a: a, b: b, contact: contact))
                allowance[a] += 8 * contact.maximumStiffness
                allowance[b] += 8 * contact.maximumStiffness
                if issue == nil, bounds[a].intersects(bounds[b]) {
                    let pa = bodies[a].position, pb = bodies[b].position
                    let inside = surfaces[a].nodes.contains {
                        bounds[b].contains(pa[$0]) && BoundaryContact.contains(pa[$0], within: surfaces[b], position: pb)
                    } || surfaces[b].nodes.contains {
                        bounds[a].contains(pb[$0]) && BoundaryContact.contains(pb[$0], within: surfaces[a], position: pa)
                    }
                    if inside || bodies[a].boundaryClearance(to: bodies[b]) < 1e-8 {
                        issue = .overlap(scene.parts[a].name, scene.parts[b].name)
                    }
                }
            }
        }
        self.pairs = pairs

        let indices = Dictionary(uniqueKeysWithValues: scene.parts.enumerated().map { ($0.element.id, $0.offset) })
        gaugeAnchors = try (scene.gauges ?? []).map { gauge in
            let part = indices[gauge.body]!
            let location = gauge.materialLocation(in: scene.parts[part])
            guard let anchor = MaterialAnchor.locate(location, mesh: bodies[part].mesh) else {
                throw AssemblyError.gaugeOutsideMaterial(gauge.name)
            }
            return (part, anchor)
        }
        var links: [AssemblyLink] = []
        var springs = Array(repeating: [(Int, Double)](), count: bodies.count)
        if let pad = strikerPad {
            precondition(scene.parts.count >= 2)
            let specimen = scene.parts[0], striker = scene.parts[1]
            precondition(specimen.shape == .block && striker.shape == .block && specimen.angle == 0 && striker.angle == 0)
            let width = striker.size.x
            precondition(abs(striker.center.x - specimen.center.x) + width / 2 <= specimen.size.x / 2)
            precondition(striker.center.y - specimen.center.y - (striker.size.y + specimen.size.y) / 2 >= pad.thickness)
            let stiffness = pad.modulus * width / pad.thickness / Double(pad.samples)
            padSprings = (0..<pad.samples).map { sample in
                let x = width * ((Double(sample) + 0.5) / Double(pad.samples) - 0.5)
                let a = MaterialAnchor(Point(x + striker.center.x - specimen.center.x, specimen.size.y / 2), mesh: bodies[0].mesh)
                let b = MaterialAnchor(Point(x, -striker.size.y / 2), mesh: bodies[1].mesh)
                a.budget(2 * stiffness, mesh: bodies[0].mesh, into: &springs[0])
                b.budget(2 * stiffness, mesh: bodies[1].mesh, into: &springs[1])
                return PadSpring(specimen: a, striker: b, stiffness: stiffness)
            }
        } else {
            padSprings = []
        }
        for (index, connection) in scene.connections.enumerated() {
            let a = indices[connection.first]!, b = indices[connection.second]!
            let count = connection.span > 0 ? 5 : 1
            for k in 0..<count {
                let fraction = count == 1 ? 0 : Double(k) / Double(count - 1) - 0.5
                let offset = Point(0, fraction * connection.span)
                let left = MaterialAnchor(0.5 * (connection.firstAnchor + offset) * scene.parts[a].size, mesh: bodies[a].mesh)
                let right = MaterialAnchor(0.5 * (connection.secondAnchor + offset) * scene.parts[b].size, mesh: bodies[b].mesh)
                let start = left.point(in: bodies[a].position, mesh: bodies[a].mesh)
                let end = right.point(in: bodies[b].position, mesh: bodies[b].mesh)
                let length = simd_distance(start, end)
                if length < 0.0005 && issue == nil { issue = .coincidentAnchors(index) }
                let preload = connection.preload ?? 0
                if length - preload < 0.0005 && issue == nil { issue = .preloadTooLarge(index) }
                let stiffness = connection.stiffness / Double(count)
                let law = connection.kind == .cohesive ? CohesiveLaw(
                    strength: stiffness * 0.25 * connection.criticalExtension, finalOpening: connection.criticalExtension) : nil
                left.budget(2 * stiffness, mesh: bodies[a].mesh, into: &springs[a])
                right.budget(2 * stiffness, mesh: bodies[b].mesh, into: &springs[b])
                links.append(AssemblyLink(connection: index, firstBody: a, secondBody: b, first: left, second: right,
                                          restLength: preload == 0 ? length : length - preload, stiffness: stiffness, law: law))
                linkReadings.append(AssemblyLinkReading(connection: index, start: start, end: end,
                                                         extensionLength: preload, force: stiffness * preload, damage: 0,
                                                         storedEnergy: 0.5 * stiffness * preload * preload, fractureDissipation: 0))
            }
        }
        self.links = links
        frictionTable = scene.parts.flatMap { a in scene.parts.map { b in ContactFriction.coefficient(a, b) } }
        maxima = Array(repeating: 0, count: links.count)
        initialIssue = issue?.localizedDescription
        let squared = bodies.indices.map { i in
            // A fixture is never integrated, so it places no limit on the timestep.
            if scene.parts[i].support?.isFixture == true { return 0.0 }
            if let fracture = fractures[i] {
                let ownContact = CrackFaceStiffness.ownContactReserve(surfaceStiffness: surfaces[i].stiffness.max() ?? 0,
                    contactYoung: fracture.contactYoung, penalty: Self.trianglePenalty)
                return fracture.squaredFrequencyBound(body: bodies[i], contactAllowance: allowance[i] + ownContact,
                                                      springs: springs[i])
            }
            return Simulation.squaredFrequency(of: bodies[i], contact: surfaces[i], allowance: allowance[i], springs: springs[i])
        }
        let frequency = squared.max() ?? 1e8
        // Artificial bulk viscosity damps the highest mode, which shortens the stable step by √(1 + ξ²) − ξ;
        // the linear part of ξ is known now, the quadratic part is checked on every step.
        dt = min(stepLimit, stepScale * 0.8 / frequency.squareRoot() * (scene.bulkViscosity?.startingStepFactor ?? 1))
        if scene.heatSofteningOn {
            for i in steps.indices { steps[i].history?.stepTime = dt }
        }
        if let model = scene.bulkViscosity {
            for i in steps.indices where !steps[i].fixture {
                steps[i].viscous = ViscousState(model: model, dt: dt, elements: steps[i].strain.count)
            }
        }
        // Reporting only: which stiffness sets the step. The stages repeat the bound
        // with terms added one at a time; dt itself comes from the line above.
        timestep = TimestepDiagnosis(scene: scene, bodies: bodies, squared: squared, dt: dt, stepScale: stepScale,
            fractured: fractures.map { $0 != nil },
            stages: bodies.indices.map { i in
                guard scene.parts[i].support?.isFixture != true else { return (0, 0, 0) }
                let material = Simulation.squaredFrequency(of: bodies[i], contact: nil, allowance: 0, springs: [])
                let ownContact = fractures[i].map { CrackFaceStiffness.ownContactReserve(
                    surfaceStiffness: surfaces[i].stiffness.max() ?? 0, contactYoung: $0.contactYoung, penalty: Self.trianglePenalty) } ?? 0
                let contact = Simulation.squaredFrequency(of: bodies[i], contact: surfaces[i], allowance: allowance[i] + ownContact, springs: [])
                let linked = Simulation.squaredFrequency(of: bodies[i], contact: surfaces[i], allowance: allowance[i] + ownContact, springs: springs[i])
                return (material, contact, linked)
            })
        let kinetic = bodies.reduce(0) { $0 + Self.kinetic($1) }
        let stored = linkReadings.reduce(0) { $0 + $1.storedEnergy }
        for (i, part) in scene.parts.enumerated() {
            guard let pocket = part.gasPocket, pocket.enabled, let outline = part.outline else { continue }
            let hole = outline.fitted(to: part.size).holes[pocket.hole]
            if pocket.flow != nil {
                let others: [GasFlowState.Neighbour] = pocket.flow?.allBodies == true
                    ? bodies.indices.filter { $0 != i }.map { j in
                        GasFlowState.Neighbour(part: j, position: bodies[j].position, velocity: bodies[j].velocity, mesh: bodies[j].mesh, meshVersion: 0)
                    } : []
                flows.append(try GasFlowState(part: i, settings: pocket, mesh: bodies[i].mesh, hole: hole, position: bodies[i].position,
                                              velocity: bodies[i].velocity, seams: fractures[i]?.crackSeams ?? [], meshVersion: 0,
                                              neighbours: others))
                continue
            }
            pockets.append(try GasPocketState(part: i, settings: pocket, mesh: bodies[i].mesh, reference: hole,
                                              position: bodies[i].position))
        }
        chargeGas = ChargeGasField(scene: scene, bodies: bodies)
        let pocketStored = flows.isEmpty ? pockets.reduce(0) { $0 + $1.storedEnergy }
            : pockets.reduce(0) { $0 + $1.storedEnergy } + flows.reduce(0) { $0 + $1.storedEnergy }
        initialEnergy = pockets.isEmpty && flows.isEmpty ? kinetic + stored : kinetic + stored + pocketStored
        energy = AssemblyEnergy(kinetic: kinetic, elastic: 0, contact: 0, connection: stored, hardening: 0, plastic: 0, fracture: 0)
        energy.pocketGas = pocketStored
        thinSections = steps.map { $0.fixture ? nil : $0.body.mesh.thinnestSection() }
        if !pockets.isEmpty || !flows.isEmpty { checkPocketTriggers() }
        if chargeGas != nil { checkChargeTriggers() }
        // Start the velocity-Verlet sequence with the loads already present at t = 0
        // (gravity and spring preload), so the first half kick is not missing them.
        if gravity > 0 || stored > 0 || !pockets.isEmpty || !flows.isEmpty || chargeGas != nil {
            for i in steps.indices where !steps[i].fixture {
                steps[i].appliedForce = gravityForces(i)
            }
            for pocket in pockets {
                pocket.applyForces(position: bodies[pocket.part].position, to: &steps[pocket.part].appliedForce)
            }
            for flow in flows {
                flow.applyForces(to: &steps[flow.part].appliedForce)
                for (r, part) in flow.neighbourParts.enumerated() { flow.applyForces(toNeighbour: r, &steps[part].appliedForce) }
            }
            if let gas = chargeGas {
                for (i, force) in gas.held.enumerated() where !steps[i].fixture {
                    for k in force.indices { steps[i].appliedForce[k] += force[k] }
                }
            }
            for link in links {
                let a = link.firstBody, b = link.secondBody
                let start = link.first.point(in: bodies[a].position, mesh: bodies[a].mesh)
                let end = link.second.point(in: bodies[b].position, mesh: bodies[b].mesh)
                let length = simd_distance(start, end)
                let sample = link.sample(extension: length - link.restLength, previous: 0)
                guard sample.force != 0, length > 1e-10 else { continue }
                let force = sample.force / length * (end - start)
                link.first.apply(force, mesh: bodies[a].mesh, to: &steps[a].appliedForce)
                link.second.apply(-force, mesh: bodies[b].mesh, to: &steps[b].appliedForce)
            }
        }
    }

    private func gravityForces(_ i: Int) -> [Point] {
        let mass = steps[i].body.mass
        guard gravity > 0, !steps[i].fixture else { return Array(repeating: .zero, count: mass.count) }
        return mass.map { Point(0, -$0 * gravity) }
    }

    /// Force each support exerts on its body, N per metre of depth; zero for free bodies.
    public func supportReaction(_ index: Int) -> Point { steps[index].supportReaction }
    /// Force a moving grip exerts on body `index` (N per metre of depth), zero for a body without a grip.
    public func gripReaction(_ index: Int) -> Point { steps[index].gripReaction }
    /// How far the grip on body `index` has moved from its start (m), zero for a body without a grip.
    public func gripDisplacement(_ index: Int) -> Point { scene.parts[index].grip?.motion(at: time).displacement ?? .zero }
    package func internalForce(_ index: Int) -> [Point] { steps[index].internalForce }
    public func isSupported(_ index: Int) -> Bool { steps[index].fixture || !steps[index].clamped.isEmpty }

    private static func kinetic(_ body: Body) -> Double {
        body.mass.indices.reduce(0) { $0 + 0.5 * body.mass[$1] * simd_length_squared(body.velocity[$1]) }
    }

    /// The spring between touching pieces (× contact Young's modulus); 120 unless the check-only switch sets it.
    private static var trianglePenalty: Double { CrackFaceStiffness.selfContactPenalty ?? CrackFaceStiffness.standardSelfContactPenalty }

    /// Fast hits (2026-12-06): how much stiffer the contact between bodies must be so that a hit at the starting
    /// closing speed overlaps by at most `fastHitOverlapTarget` of an edge. Slow scenes get 1 or less, so the old
    /// stiffness (1, or 2 with cracking) stands and nothing changes for them.
    ///
    /// The contact pressure of a hit is about the impact pressure p = v·Z₁Z₂/(Z₁+Z₂), with Z = ρc the materials'
    /// wave impedances. The penalty holds it at an overlap d with p ≈ 2500·E·s·d (ContactSurface: node stiffness
    /// 1250·E per metre of tributary edge in each of the two passes), so d/h = p / (2500·E·s·h) for the softer
    /// body's E and the shorter typical surface edge h. `fastHitCalibration` matches this to the measured overlap of
    /// "Steel ball tears a copper plate" (5.8% at 500 m/s with s = 2). Capped at `fastHitScaleCap`.
    package static func fastHitStiffnessScale(bodies: [Body], fixed: [Bool]) -> Double {
        var scale = 0.0
        for a in bodies.indices {
            for b in bodies.indices where b > a {
                let va = fixed[a] ? Point.zero : bodies[a].centerVelocity
                let vb = fixed[b] ? Point.zero : bodies[b].centerVelocity
                let speed = simd_length(va - vb)
                guard speed > 0 else { continue }
                scale = max(scale, predictedOverlap(bodies[a], bodies[b], speed: speed, scale: 1) / fastHitOverlapTarget)
            }
        }
        return min(scale, fastHitScaleCap)
    }

    /// Predicted peak contact overlap (share of an edge) for two bodies meeting at `speed` with contact scale `scale`.
    package static func predictedOverlap(_ a: Body, _ b: Body, speed: Double, scale: Double) -> Double {
        let za = a.material.density * a.material.waveSpeed, zb = b.material.density * b.material.waveSpeed
        let pressure = speed * za * zb / (za + zb)
        let soft = min(a.material.young, b.material.young)
        let edge = min(typicalSurfaceEdge(a), typicalSurfaceEdge(b))
        guard soft > 0, edge > 0 else { return 0 }
        return fastHitCalibration * pressure / (2500 * soft * scale * edge)
    }

    private static func typicalSurfaceEdge(_ body: Body) -> Double {
        let lengths = body.mesh.boundary.map { simd_distance(body.mesh.reference[$0.a], body.mesh.reference[$0.b]) }.sorted()
        return lengths.isEmpty ? 0 : lengths[lengths.count / 2]
    }

    package static let fastHitOverlapTarget = 0.015
    package static let fastHitCalibration = 1.0
    package static let fastHitScaleCap = 16.0

    private func interbodyPotential(part i: Int, fracture: MaterialFracture, position: [Point]) -> Double {
        var energy = 0.0
        for left in fracture.surfaces {
            let p = left.positions(position), first = left.surface
            let lb = ContactBounds(surface: first, position: p)
            for j in steps.indices where j != i {
                if strikerPad != nil && min(i, j) == 0 && max(i, j) == 1 { continue }
                let q = steps[j].nextPosition
                let others = fractures[j]?.surfaces.map { ($0.surface, $0.positions(q)) } ?? [(surfaces[j], q)]
                for (second, positions) in others {
                    let rb = ContactBounds(surface: second, position: positions)
                    if !lb.intersects(rb) { continue }
                    var lf = Array(repeating: Point.zero, count: p.count)
                    var rf = Array(repeating: Point.zero, count: positions.count)
                    let penalty = BoundaryContact(left: first, right: second, stiffnessScale: interbodyStiffnessScale)
                    energy += penalty.accumulate(left: p, right: positions, leftBounds: lb, rightBounds: rb,
                                                 leftForce: &lf, rightForce: &rf).energy
                }
            }
        }
        return energy
    }

    private mutating func selfContact(fractures: [MaterialFracture?], energy: inout AssemblyEnergy,
                                          penetration: inout Double, depth: inout Double, active: inout [SIMD2<Int>],
                                          loads: inout [FragmentPair: FragmentLoad], normal: inout [SIMD2<Int>: Double],
                                          deepest: inout SIMD4<Int>?) {
        for i in steps.indices {
            guard let fracture = fractures[i] else { continue }
            let tree = fracture.contactTree
            let body = steps[i].body
            let state = tree.state(mesh: body.mesh, position: steps[i].nextPosition)
            let parts = SIMD2(repeating: i)
            var force = steps[i].nextApplied
            tree.visit(state, stiffness: Self.trianglePenalty * fracture.contactYoung, workspace: &contactWorkspaces[i]) { hit in
                let left = state.elements[hit.elements.x].nodes, right = state.elements[hit.elements.y].nodes
                for j in 0..<3 {
                    force[left[j]] += hit.force[j]
                    force[right[j]] += hit.force[j + 3]
                }
                energy.contact += hit.energy
                let a = fracture.piece(for: hit.elements.x), b = fracture.piece(for: hit.elements.y)
                let pieces = SIMD2(min(a, b), max(a, b))
                if hit.relativePenetration > penetration {
                    penetration = hit.relativePenetration
                    deepest = SIMD4(i, pieces.x, i, pieces.y)
                }
                depth = max(depth, hit.penetrationDepth)
                guard a != b else { return }
                if !active.contains(parts) { active.append(parts) }
                normal[parts, default: 0] += hit.normalLoad
                let exposed = hit.face < 3
                    ? fracture.isExposed(corner: hit.elements.x * 3 + hit.face)
                    : fracture.isExposed(corner: hit.elements.y * 3 + hit.face - 3)
                let key = FragmentPair(parts: parts, pieces: pieces)
                let previous = loads[key]
                loads[key] = FragmentLoad(load: hit.normalLoad + (previous?.load ?? 0),
                                          onExposedFace: exposed || (previous?.onExposedFace ?? false))
            }
            steps[i].nextApplied = force
        }
    }

    private mutating func fractureContact(fractures: [MaterialFracture?], energy: inout AssemblyEnergy,
                                          penetration: inout Double, depth: inout Double, active: inout [SIMD2<Int>],
                                          loads: inout [FragmentPair: FragmentLoad], normal: inout [SIMD2<Int>: Double],
                                          deepest: inout SIMD4<Int>?, locations: inout [SIMD2<Int>: ContactLocation]) {
        // Keep the existing boundary penetration measurement as an independent
        // check against deep crossings spanning more than one target triangle.
        var domains: [ContactDomain] = []
        var motions: [Int: ContactMotion] = [:]
        startFrictionStep()
        var heat: [(part: Int, node: Int, energy: Double)] = []
        var frictionHits: [(part: Int, node: Int, force: Point)] = []
        // Nodes that became contact nodes this step (a crack face just failed): they start with whatever overlap they
        // are born with, instead of pushing it out in one step.
        var fresh: [Int: Set<Int>] = [:]
        nextContactNodes = contactNodes
        nextBornOverlap = [:]
        let bornParts = Set(bornOverlap.keys.map(\.x))
        for i in steps.indices {
            guard let fracture = fractures[i] else { continue }
            let signature = SIMD2(fracture.reading.failedEdges, fracture.surfaces.count)
            if let known = contactNodes[i], known.signature == signature { continue }
            var nodes = Set<Int>()
            for proxy in fracture.surfaces {
                for (k, local) in proxy.surface.nodes.enumerated() where proxy.surface.stiffness[k] > 0 { nodes.insert(proxy.nodes[local]) }
            }
            if let known = contactNodes[i] {
                let added = nodes.subtracting(known.nodes)
                if !added.isEmpty { fresh[i] = added }
            }
            nextContactNodes[i] = (signature, nodes)
        }
        let off = chargeGas?.burningParts ?? []
        for i in steps.indices where !off.contains(i) {
            let position = steps[i].nextPosition
            if let fracture = fractures[i] {
                for proxy in fracture.surfaces {
                    domains.append(ContactDomain(part: i, proxy: proxy, surface: proxy.surface, position: proxy.positions(position)))
                }
            } else {
                domains.append(ContactDomain(part: i, proxy: nil, surface: surfaces[i], position: position))
            }
        }
        for a in domains.indices {
            for b in (a + 1)..<domains.count {
                let leftBounds = domains[a].bounds, rightBounds = domains[b].bounds
                guard leftBounds.intersects(rightBounds) else { continue }
                let partPair = SIMD2(domains[a].part, domains[b].part)
                if strikerPad != nil && partPair == SIMD2(0, 1) { continue }
                let pieces = SIMD2(domains[a].proxy?.id ?? 0, domains[b].proxy?.id ?? 0)
                if partPair.x == partPair.y {
                    let left = domains[a], right = domains[b]
                    let depth = BoundaryContact.relativePenetration(left.surface, at: left.position, bounds: left.bounds,
                                                                    right.surface, at: right.position, bounds: right.bounds)
                    if depth > penetration {
                        penetration = depth
                        deepest = SIMD4(partPair.x, pieces.x, partPair.y, pieces.y)
                    }
                    continue
                }
                let contact = BoundaryContact(left: domains[a].surface, right: domains[b].surface,
                                              stiffnessScale: interbodyStiffnessScale)
                var losses: ContactDissipation?
                if dissipates(partPair.x, partPair.y) {
                    for i in [partPair.x, partPair.y] where motions[i] == nil { motions[i] = contactMotion(i) }
                    func side(_ domain: ContactDomain) -> ContactMotion {
                        let whole = motions[domain.part]!
                        guard let proxy = domain.proxy else { return whole }
                        return ContactMotion(velocity: proxy.positions(whole.velocity), mass: proxy.nodes.map { whole.mass[$0] })
                    }
                    losses = contactDissipation(partPair.x, partPair.y, left: side(domains[a]), right: side(domains[b]))
                }
                // Born overlap for each side, in that side's own node numbering. nil (the usual case) is the old path.
                func born(_ domain: ContactDomain, against other: Int) -> BoundaryContact.BornOverlap? {
                    let newNodes = fresh[domain.part]
                    guard newNodes != nil || bornParts.contains(domain.part) else { return nil }
                    var result = BoundaryContact.BornOverlap()
                    for local in domain.surface.nodes {
                        let material = domain.proxy.map { $0.nodes[local] } ?? local
                        if newNodes?.contains(material) == true { result.fresh.insert(local) }
                        if let depth = bornOverlap[SIMD3(domain.part, material, other)] { result.depth[local] = depth }
                    }
                    return result.fresh.isEmpty && result.depth.isEmpty ? nil : result
                }
                let bornLeft = born(domains[a], against: partPair.y), bornRight = born(domains[b], against: partPair.x)
                let result = domains.withUnsafeMutableBufferPointer { buffer in
                    let left = buffer.baseAddress!.advanced(by: a), right = buffer.baseAddress!.advanced(by: b)
                    return contact.accumulate(left: left.pointee.position, right: right.pointee.position,
                                              leftBounds: leftBounds, rightBounds: rightBounds,
                                              leftForce: &left.pointee.force, rightForce: &right.pointee.force,
                                              leftExposed: left.pointee.proxy?.exposedEdges ?? [],
                                              rightExposed: right.pointee.proxy?.exposedEdges ?? [],
                                              dissipation: losses, leftBorn: bornLeft, rightBorn: bornRight)
                }
                for item in result.bornOverlap {
                    let domain = domains[item.leftSide ? a : b]
                    let material = domain.proxy.map { $0.nodes[item.node] } ?? item.node
                    let key = SIMD3(domain.part, material, item.leftSide ? partPair.y : partPair.x)
                    nextBornOverlap[key] = max(nextBornOverlap[key] ?? 0, item.depth)
                }
                energy.contact += result.energy
                for item in result.heat {
                    let domain = domains[item.leftSide ? a : b]
                    heat.append((domain.part, domain.proxy.map { $0.nodes[item.node] } ?? item.node, item.energy))
                }
                for item in result.friction {
                    let domain = domains[item.leftSide ? a : b]
                    frictionHits.append((domain.part, domain.proxy.map { $0.nodes[item.node] } ?? item.node, item.force))
                }
                if result.relativePenetration > penetration {
                    penetration = result.relativePenetration
                    deepest = SIMD4(partPair.x, pieces.x, partPair.y, pieces.y)
                }
                depth = max(depth, result.penetration)
                if result.penetration > 0 {
                    if !active.contains(partPair) { active.append(partPair) }
                    normal[partPair, default: 0] += result.normalLoad
                    if let hit = result.location, hit.load > (locations[partPair]?.load ?? 0) { locations[partPair] = hit }
                    if domains[a].proxy != nil || domains[b].proxy != nil {
                        let key = FragmentPair(parts: partPair, pieces: pieces)
                        loads[key] = FragmentLoad(load: result.normalLoad, onExposedFace: result.exposedFaceContact)
                    }
                }
            }
        }
        for domain in domains {
            if let proxy = domain.proxy {
                proxy.apply(domain.force, to: &steps[domain.part].nextApplied)
            } else {
                steps[domain.part].nextApplied = domain.force
            }
        }
        stepHeat = heat
        for hit in frictionHits { nextFrictionForce[hit.part][hit.node] += hit.force }

    }

    private mutating func recordFragmentLoads(_ loads: [FragmentPair: FragmentLoad]) {
        for (key, previous) in openFragmentContacts {
            fragmentContacts[previous.event].normalImpulse += 0.5 * dt * (previous.load + (loads[key]?.load ?? 0))
            if let current = loads[key] {
                fragmentContacts[previous.event].lastTime = time
                if current.onExposedFace && fragmentContacts[previous.event].firstExposedTime == nil {
                    fragmentContacts[previous.event].firstExposedTime = time
                }
                openFragmentContacts[key] = (previous.event, current.load)
            } else {
                openFragmentContacts.removeValue(forKey: key)
            }
        }
        let starting = loads.keys.filter { openFragmentContacts[$0] == nil }.sorted {
            ($0.parts.x, $0.parts.y, $0.pieces.x, $0.pieces.y) < ($1.parts.x, $1.parts.y, $1.pieces.x, $1.pieces.y)
        }
        for key in starting {
            let current = loads[key]!
            openFragmentContacts[key] = (fragmentContacts.count, current.load)
            fragmentContacts.append(FragmentContactReading(parts: key.parts, pieces: key.pieces, time: time, lastTime: time,
                                                            firstExposedTime: current.onExposedFace ? time : nil,
                                                            normalImpulse: 0.5 * dt * current.load))
        }
    }

    /// The plain-words stop message for a contact overlap, naming the two bodies. Reporting only: it is built
    /// after the step has already been refused and changes nothing in the calculation.
    private func overlapFailure(deepest: SIMD4<Int>?) -> String {
        var pair: (Int, Int)?
        if let deepest { pair = (deepest.x, deepest.z) }
        if pair == nil {
            var worst = 0.0
            for candidate in pairs {
                let pa = steps[candidate.a].nextPosition, pb = steps[candidate.b].nextPosition
                let value = BoundaryContact.relativePenetration(
                    surfaces[candidate.a], at: pa, bounds: ContactBounds(surface: surfaces[candidate.a], position: pa),
                    surfaces[candidate.b], at: pb, bounds: ContactBounds(surface: surfaces[candidate.b], position: pb))
                if value > worst { worst = value; pair = (candidate.a, candidate.b) }
            }
        }
        let names = pair.map { a, b in
            a == b ? "Two pieces of \(scene.parts[a].name)" : "\(scene.parts[a].name) and \(scene.parts[b].name)"
        } ?? "Two bodies"
        return "Stopped: \(names) pushed into each other deeper than the app can trust (more than 10% of a triangle edge, contact overlap). This usually happens when one body is far softer or far more coarsely meshed than the one it hits. Try a real material for both, a finer mesh, or a slower speed."
    }

    /// Friction coefficient between two bodies (typical dry sliding values, ContactFriction.swift) and the approach
    /// damper share. Both are zero for a pair that should stay frictionless, and then the contact is exactly the old one.
    private func dissipates(_ a: Int, _ b: Int) -> Bool { contactFriction(a, b) > 0 || Self.approachDamping > 0 }

    private func contactFriction(_ a: Int, _ b: Int) -> Double {
        Self.frictionOverride ?? frictionTable[a * scene.parts.count + b]
    }

    /// ContactFriction.coefficient for every pair of parts, worked out once: the scene never changes during a run, and
    /// the lookup (Library search plus text matching on material families) was about a fifth of each step's time on
    /// small meshes. Same function, same inputs, so every value is identical to calling it each step.
    private let frictionTable: [Double]

    package nonisolated(unsafe) static var frictionOverride: Double?
    package nonisolated(unsafe) static var approachDamping = 0.0
    package nonisolated(unsafe) static var contactHeatOn = true

    /// Clears this step's friction forces (sized to the bodies as they are now, after any crack insertion).
    private mutating func startFrictionStep() {
        let any = pairs.contains { dissipates($0.a, $0.b) }
        nextFrictionForce = any ? steps.map { Array(repeating: .zero, count: $0.nextPosition.count) } : []
    }

    /// Work lost to friction over this step by the trapezoid rule (J per metre of depth). On a body where a crack
    /// opened this step, `remapped` carries last step's forces moved onto the new nodes exactly as the integrator
    /// moved them (BodyStep.splitNodes), so the first half of the step is still booked.
    private func frictionStepLoss(remapped: [Int: [Point]] = [:]) -> Double {
        guard !nextFrictionForce.isEmpty else { return 0 }
        var work = 0.0
        for i in steps.indices {
            let start = steps[i].body.position, end = steps[i].nextPosition, now = nextFrictionForce[i]
            guard start.count == end.count, now.count == end.count else { continue }
            let previous = remapped[i] ?? (frictionForce.indices.contains(i) ? frictionForce[i] : [])
            let old = previous.count == now.count ? previous : nil
            for k in now.indices {
                let force = old.map { 0.5 * ($0[k] + now[k]) } ?? 0.5 * now[k]
                work += simd_dot(force, end[k] - start[k])
            }
        }
        return -work
    }

    private func contactDissipation(_ a: Int, _ b: Int, left: ContactMotion, right: ContactMotion) -> ContactDissipation {
        ContactDissipation(dt: dt, friction: contactFriction(a, b), damping: Self.approachDamping, left: left, right: right,
                           shearLimit: min(shearStrength[a], shearStrength[b]))
    }

    /// Half-step velocities (the drift of this step over dt) and lumped masses of body `i`. A fixture never moves and
    /// acts as infinitely heavy.
    private func contactMotion(_ i: Int) -> ContactMotion {
        let step = steps[i], start = step.body.position, end = step.nextPosition
        guard start.count == end.count else {
            return ContactMotion(velocity: Array(repeating: .zero, count: end.count), mass: Array(repeating: 1e30, count: end.count))
        }
        let rate = 1 / dt
        let velocity = zip(start, end).map { rate * ($1 - $0) }
        // Held and gripped nodes follow a prescribed motion, so they act as infinitely heavy too.
        let held = Set(step.clamped + (step.grip?.nodes ?? []))
        let mass = step.fixture || !held.isEmpty
            ? step.body.mass.indices.map { step.fixture || held.contains($0) ? 1e30 : step.body.mass[$0] }
            : step.body.mass
        return ContactMotion(velocity: velocity, mass: mass)
    }

    /// Puts contact heat (J per metre of depth) into the elements around a surface node, shared by heat capacity so they
    /// all warm by the same amount, when the body tracks temperature. Bodies without temperature only book the work
    /// (AssemblyEnergy.contactLoss).
    private mutating func depositContactHeat(part: Int, node: Int, energy: Double) {
        guard Self.contactHeatOn, energy > 0, steps[part].history?.thermalNext.isEmpty == false else { return }
        let mesh = steps[part].body.mesh
        if contactHeatAdjacency[part]?.nodes != mesh.reference.count || contactHeatAdjacency[part]?.elements != mesh.elements.count
            || contactHeatAdjacency[part]?.version != meshVersion[part] {
            var around = Array(repeating: [Int](), count: mesh.reference.count)
            for (e, element) in mesh.elements.enumerated() {
                around[element.a].append(e); around[element.b].append(e); around[element.c].append(e)
            }
            contactHeatAdjacency[part] = (mesh.reference.count, mesh.elements.count, meshVersion[part], around)
        }
        // Read the laws first so no copy of the history is alive while its temperatures are written.
        let heated: [(element: Int, capacity: Double)] = contactHeatAdjacency[part]!.around[node].compactMap { e in
            guard let law = steps[part].history?.model(for: e)?.softening, mesh.elements[e].area > 0 else { return nil }
            return (e, law.density * law.specificHeat * mesh.elements[e].area)
        }
        let capacity = heated.reduce(0) { $0 + $1.capacity }
        guard capacity > 0 else { return }
        let rise = energy / capacity
        for (e, _) in heated { steps[part].history!.thermalNext[e].temperature += rise }
    }

    /// Turns this step's booked friction (and damper) work into heat, spread over the touching nodes in proportion to
    /// each one's share of the sliding work. Booked work that arrives with no touching nodes, or a step where friction
    /// handed energy back, is carried to the next step, so over a run the heat matches the booked loss.
    private mutating func depositStepHeat(booked: Double) -> Double {
        var owed = contactHeatOwed + booked
        let items = stepHeat.isEmpty ? lastStepHeat : stepHeat
        let weight = items.reduce(0) { $0 + $1.energy }
        if owed > 0, weight > 0 {
            let scale = owed / weight
            for item in items { depositContactHeat(part: item.part, node: item.node, energy: scale * item.energy) }
            owed = 0
        }
        return owed
    }

    private mutating func intactContact(energy: inout AssemblyEnergy, penetration: inout Double, depth: inout Double,
                                        active: inout [SIMD2<Int>], normal: inout [SIMD2<Int>: Double], locations: inout [SIMD2<Int>: ContactLocation]) {
        let bounds = steps.indices.map { ContactBounds(surface: surfaces[$0], position: steps[$0].nextPosition) }
        let off = chargeGas?.burningParts ?? []
        let contacts = off.isEmpty ? pairs : pairs.filter { !off.contains($0.a) && !off.contains($0.b) }
        var motions: [Int: ContactMotion] = [:]
        for pair in contacts where bounds[pair.a].intersects(bounds[pair.b]) && dissipates(pair.a, pair.b) {
            for i in [pair.a, pair.b] where motions[i] == nil { motions[i] = contactMotion(i) }
        }
        startFrictionStep()
        var heat: [(part: Int, item: ContactHeat)] = []
        var frictionHits: [(part: Int, node: Int, force: Point)] = []
        var dissipation: [SIMD2<Int>: ContactDissipation] = [:]
        for pair in contacts {
            if let left = motions[pair.a], let right = motions[pair.b] {
                dissipation[SIMD2(pair.a, pair.b)] = contactDissipation(pair.a, pair.b, left: left, right: right)
            }
        }
        steps.withUnsafeMutableBufferPointer { buffer in
            for pair in contacts where bounds[pair.a].intersects(bounds[pair.b]) {
                // The two indices always differ, so the force buffers are disjoint.
                let a = buffer.baseAddress!.advanced(by: pair.a)
                let b = buffer.baseAddress!.advanced(by: pair.b)
                let losses = dissipation[SIMD2(pair.a, pair.b)]
                let result = pair.contact.accumulate(left: a.pointee.nextPosition, right: b.pointee.nextPosition,
                                                     leftBounds: bounds[pair.a], rightBounds: bounds[pair.b],
                                                     leftForce: &a.pointee.nextApplied, rightForce: &b.pointee.nextApplied,
                                                     dissipation: losses)
                energy.contact += result.energy
                for item in result.heat { heat.append((item.leftSide ? pair.a : pair.b, item)) }
                for item in result.friction { frictionHits.append((item.leftSide ? pair.a : pair.b, item.node, item.force)) }
                penetration = max(penetration, result.relativePenetration)
                depth = max(depth, result.penetration)
                if result.penetration > 0 {
                    let key = SIMD2(pair.a, pair.b)
                    active.append(key)
                    normal[key] = result.normalLoad
                    if let hit = result.location, hit.load > (locations[key]?.load ?? 0) { locations[key] = hit }
                }
            }
        }
        stepHeat = heat.map { ($0.part, $0.item.node, $0.item.energy) }
        for hit in frictionHits { nextFrictionForce[hit.part][hit.node] += hit.force }
    }

    // The pointers are valid for the synchronous dispatch and each iteration
    // owns disjoint BodyStep and result slots. The caller reduces in body order.
    private struct ParallelPreparation: @unchecked Sendable {
        let steps: UnsafeMutableBufferPointer<BodyStep>
        let energies: UnsafeMutableBufferPointer<ElementEnergy?>
        let dt: Double
        let lanes: [[Int]]

        func prepare(_ lane: Int) {
            for index in lanes[lane] {
                energies[index] = steps[index].drift(dt) ? steps[index].assemble() : nil
            }
        }
    }

    @discardableResult public mutating func step() -> Bool {
        guard initialIssue == nil, failure == nil, !steps.isEmpty, time < scene.duration else { return false }
        var locations: [SIMD2<Int>: ContactLocation] = [:]
        var trial = AssemblyEnergy(kinetic: 0, elastic: 0, contact: 0, connection: 0, hardening: 0, plastic: 0, fracture: 0)
        trial.contactLoss = energy.contactLoss  // cumulative, like the viscous work; contacts add this step's loss
        work?.start()
        if work != nil {
            ElementReductionClock.enabled = preparationLanes.isEmpty
            for step in steps where !step.fixture { work!.triangleSteps += step.strain.count }
        }
        if hasGrips {
            for (i, part) in scene.parts.enumerated() {
                guard let grip = part.grip else { continue }
                steps[i].grip!.before = grip.motion(at: time)
                steps[i].grip!.after = grip.motion(at: time + dt)
            }
        }
        if !preparationLanes.isEmpty {
            let stepSize = dt
            let lanes = preparationLanes
            steps.withUnsafeMutableBufferPointer { bodies in
                preparationEnergies.withUnsafeMutableBufferPointer { results in
                    let batch = ParallelPreparation(steps: bodies, energies: results, dt: stepSize, lanes: lanes)
                    DispatchQueue.concurrentPerform(iterations: lanes.count, execute: batch.prepare)
                }
            }
            for (i, element) in preparationEnergies.enumerated() {
                guard let element else {
                    failure = "An element inverted or became non-finite in \(scene.parts[i].name)."
                    recordStopReport("inverted element", trial: nil, fractures: fractures, deepest: nil)
                    return false
                }
                trial.elastic += element.elastic
                trial.hardening += element.hardening
                trial.plastic += element.dissipation
            }
            work?.parallelSteps += 1
            work?.end(\.parallelPreparation)
        } else {
            var timing = sampleKernels && (work?.steps ?? 0).isMultiple(of: 128) ? ElementKernelTiming() : nil
            for i in steps.indices {
                let drifted = steps[i].drift(dt)
                work?.end(\.drift)
                guard drifted, let element = steps[i].assemble(timing: &timing) else {
                    failure = "An element inverted or became non-finite in \(scene.parts[i].name)."
                    recordStopReport("inverted element", trial: nil, fractures: fractures, deepest: nil)
                    return false
                }
                trial.elastic += element.elastic
                trial.hardening += element.hardening
                trial.plastic += element.dissipation
                work?.end(\.fem)
                if work != nil {
                    let joined = ElementReductionClock.take()
                    work!.fem -= min(joined, work!.fem)
                    work!.reduction += joined
                }
            }
            if let timing {
                work?.kernel.kinematics += timing.kinematics
                work?.kernel.constitutive += timing.constitutive
                work?.kernel.scatter += timing.scatter
                work?.kernel.elements += timing.elements
            }
        }
        var trialViscousDamping = 0.0
        if let model = scene.bulkViscosity {
            var work = 0.0
            for step in steps {
                guard let viscous = step.viscous else { continue }
                work += viscous.trialWork
                trialViscousDamping = max(trialViscousDamping, viscous.trialDamping)
            }
            trial.viscous = energy.viscous + work
            guard BulkViscosity.stepFactor(damping: trialViscousDamping)
                    >= BulkViscosity.allowedStepShrink * model.startingStepFactor else {
                failure = "Artificial bulk viscosity needs a shorter step here. Lower its quadratic coefficient, or slow the impact."
                return false
            }
        }
        var active: [SIMD2<Int>] = []
        var nextNormal: [SIMD2<Int>: Double] = [:]
        var penetration = 0.0, penetrationDepth = 0.0
        var deepest: SIMD4<Int>?
        var nextFractures = fractures
        var fragmentLoads: [FragmentPair: FragmentLoad] = [:]
        var nextMaxima = maxima
        var beforeSplit: [(Int, BodyStep)] = []
        var remappedFriction: [Int: [Point]] = [:]
        var splitSources: [Int: [Int]] = [:]
        var accepted = false
        defer {
            if !accepted {
                for (i, original) in beforeSplit { steps[i] = original }
            }
        }
        for i in steps.indices {
            for j in steps[i].nextApplied.indices { steps[i].nextApplied[j] = .zero }
        }
        work?.end(\.integration)
        if hasFracture {
            for i in steps.indices where nextFractures[i] != nil {
                let position = steps[i].nextPosition
                let mesh = steps[i].body.mesh
                let split = insertionEnabled
                    ? nextFractures[i]!.insert(position: position, piola: steps[i].trialPiola, mesh: mesh,
                                               damage: nextFractures[i]!.tears ? steps[i].history?.thermalNext.map(\.tearMeasure) : nil,
                                               time: time + dt) : nil
                work?.end(\.fracture)
                if let split {
                    work?.splitSteps += 1
                    meshVersion[i] += 1
                    beforeSplit.append((i, steps[i]))
                    contactWorkspaces[i].origin.removeAll()
                    let balance = steps[i].splitNodes(mesh: split.mesh, sources: split.sources, dt: dt)
                    if !flows.isEmpty || chargeGas != nil { splitSources[i] = split.sources }
                    nextFractures[i]!.record(balance)
                    if frictionForce.indices.contains(i), !frictionForce[i].isEmpty {
                        // Same move as the integrator's applied force, so the friction work stays booked.
                        let old = frictionForce[i], former = beforeSplit.last!.1.body.mass, mass = steps[i].body.mass
                        remappedFriction[i] = split.sources.enumerated().map { k, source in
                            source < old.count ? old[source] * (mass[k] / former[source]) : .zero
                        }
                    }
                    work?.end(\.rebuild)
                }
                let newPosition = steps[i].nextPosition
                let reference = steps[i].body.mesh.reference
                guard nextFractures[i]!.accumulate(position: newPosition, reference: reference,
                                                   force: &steps[i].nextApplied, pairedClosure: false) != nil else {
                    failure = "A cohesive face collapsed in \(scene.parts[i].name)."
                    return false
                }
                trial.cohesive += nextFractures[i]!.reading.storedEnergy
                trial.fracture += nextFractures[i]!.reading.dissipation
                if probeDetachment && i == 0 {
                    let old = fractures[i]!, new = nextFractures[i]!
                    let detached = old.surfaces.count != new.surfaces.count
                    if split != nil || detached {
                        let tree = old.contactTree
                        let oldState = tree.state(mesh: mesh, position: position)
                        let newState = tree.state(mesh: steps[i].body.mesh, position: newPosition)
                        let stiffness = Self.trianglePenalty * old.contactYoung
                        var oldContact = 0.0, newContact = 0.0
                        tree.visit(oldState, stiffness: stiffness) { oldContact += $0.energy }
                        tree.visit(newState, stiffness: stiffness) { newContact += $0.energy }
                        let before = interbodyPotential(part: i, fracture: old, position: position)
                        let after = interbodyPotential(part: i, fracture: new, position: newPosition)
                        maxInterbodyTopologyJump = max(maxInterbodyTopologyJump, abs(after - before))
                        if split != nil { maxInsertionContactJump = max(maxInsertionContactJump, abs(newContact - oldContact)) }
                        if detached {
                            detachmentProbes.append(DetachmentContactProbe(time: time + dt,
                                oldTopology: old.probeContact(at: position),
                                newTopologyAtOldPositions: new.probeContact(at: steps[i].body.position),
                                newTopology: new.probeContact(at: newPosition),
                                oldContact: oldContact, newContact: newContact))
                        }
                    }
                }
            }
            work?.end(\.fracture)
            selfContact(fractures: nextFractures, energy: &trial, penetration: &penetration, depth: &penetrationDepth,
                        active: &active, loads: &fragmentLoads, normal: &nextNormal, deepest: &deepest)
            work?.end(\.selfContact)
            if nextFractures.contains(where: { ($0?.reading.insertedEdges ?? 0) > 0 }) {
                fractureContact(fractures: nextFractures, energy: &trial, penetration: &penetration, depth: &penetrationDepth,
                                active: &active, loads: &fragmentLoads, normal: &nextNormal, deepest: &deepest, locations: &locations)
            } else {
                intactContact(energy: &trial, penetration: &penetration, depth: &penetrationDepth, active: &active, normal: &nextNormal, locations: &locations)
            }
            guard penetration <= 0.10 else {
                rejectedPenetration = penetration
                rejectedContactDomains = deepest
                rejectedContactEnergy = trial.contact
                failure = overlapFailure(deepest: deepest)
                recordStopReport("overlap", trial: nil, fractures: nextFractures, deepest: deepest,
                                 overlap: (penetration, penetrationDepth))
                return false
            }
        } else {
            intactContact(energy: &trial, penetration: &penetration, depth: &penetrationDepth, active: &active, normal: &nextNormal, locations: &locations)
        }

        work?.end(\.contact)
        trial.contactLoss = energy.contactLoss + frictionStepLoss(remapped: remappedFriction)
        let nextHeatOwed = Self.contactHeatOn ? depositStepHeat(booked: trial.contactLoss - energy.contactLoss) : 0
        work?.end(\.heat)
        var nextPadCompression = padPeakCompression
        if let pad = strikerPad {
            let meshA = steps[0].body.mesh, meshB = steps[1].body.mesh
            let positionsA = steps[0].nextPosition, positionsB = steps[1].nextPosition
            var load = 0.0
            for spring in padSprings {
                let delta = spring.striker.point(in: positionsB, mesh: meshB)
                    - spring.specimen.point(in: positionsA, mesh: meshA)
                let length = simd_length(delta)
                guard delta.y > 0, length > 1e-10 else {
                    failure = "The specified striker pad collapsed."
                    return false
                }
                let response = pad.response(length: length, stiffness: spring.stiffness)
                if response.load == 0 { continue }
                let force = response.load / length * delta
                spring.specimen.apply(-force, mesh: meshA, to: &steps[0].nextApplied)
                spring.striker.apply(force, mesh: meshB, to: &steps[1].nextApplied)
                trial.contact += response.energy
                load += response.load
                nextPadCompression = max(nextPadCompression, pad.thickness - length)
            }
            if load > 0 {
                active.append(SIMD2(0, 1))
                nextNormal[SIMD2(0, 1)] = load
            }
        }

        if gravity > 0 {
            for i in steps.indices where !steps[i].fixture {
                let mass = steps[i].body.mass
                var moment = 0.0
                for j in mass.indices {
                    steps[i].nextApplied[j].y -= mass[j] * gravity
                    moment += mass[j] * steps[i].nextPosition[j].y
                }
                trial.gravitational += gravity * (moment - initialHeightMoments[i])
            }
        }

        work?.end(\.integration)
        var nextPockets = pockets
        if !pockets.isEmpty {
            trial.pocketReleased = energy.pocketReleased
            for k in nextPockets.indices {
                let i = nextPockets[k].part
                let before = nextPockets[k].released
                let open = nextFractures[i]?.openFaces ?? []
                if nextPockets[k].breachTime == nil, !open.isEmpty {
                    _ = nextPockets[k].checkBreach(failedFaces: open.map(\.corners), time: time + dt)
                }
                if nextPockets[k].settings.ventModel == .opening {
                    let pocket = nextPockets[k]
                    do {
                        try nextPockets[k].boundary?.resolve(mesh: steps[i].body.mesh, pieces: nextFractures[i]?.elementPieces,
                            count: nextFractures[i]?.reading.pieces ?? 1, previous: steps[i].body.position,
                            position: steps[i].nextPosition, breached: pocket.breachTime != nil,
                            permitsPort: pocket.settings.release == nil && !pocket.settings.crackLoading)
                    } catch {
                        failure = "Experimental gas boundary in \(scene.parts[i].name): \(error)."
                        return false
                    }
                }
                guard nextPockets[k].advance(position: steps[i].nextPosition, openFaces: open, time: time, dt: dt,
                                             force: &steps[i].nextApplied) else {
                    failure = nextPockets[k].boundaryFailure ?? "The gas pocket in \(scene.parts[i].name) collapsed or became non-finite."
                    return false
                }
                trial.pocketGas += nextPockets[k].storedEnergy
                trial.pocketHeat += nextPockets[k].released - nextPockets[k].releasedToGas
                trial.pocketReleased += nextPockets[k].released - before
                trial.pocketVented += nextPockets[k].vented
            }
        }
        var nextFlows = flows
        if !flows.isEmpty {
            if pockets.isEmpty { trial.pocketReleased = energy.pocketReleased }
            for k in nextFlows.indices {
                let i = nextFlows[k].part
                let before = nextFlows[k].released
                let seen: [GasFlowState.Neighbour] = nextFlows[k].neighbourParts.map { j in
                    GasFlowState.Neighbour(part: j, position: steps[j].nextPosition, mesh: steps[j].body.mesh,
                                           meshVersion: meshVersion[j], sources: splitSources[j])
                }
                guard nextFlows[k].advance(position: steps[i].nextPosition, mesh: steps[i].body.mesh, meshVersion: meshVersion[i],
                                           seams: nextFractures[i]?.crackSeams ?? [], sources: splitSources[i], neighbours: seen,
                                           time: time, dt: dt, force: &steps[i].nextApplied) else {
                    failure = "The gas flow around \(scene.parts[i].name) became non-finite or needed too many gas steps."
                    return false
                }
                for (r, j) in nextFlows[k].neighbourParts.enumerated() { nextFlows[k].applyForces(toNeighbour: r, &steps[j].nextApplied) }
                trial.pocketGas += nextFlows[k].storedEnergy
                trial.pocketHeat += nextFlows[k].released - nextFlows[k].releasedToGas
                trial.pocketReleased += nextFlows[k].released - before
                trial.pocketVented += nextFlows[k].vented
            }
        }

        var nextCharge = chargeGas
        var chargeForces: [[Point]] = []
        if nextCharge != nil {
            if pockets.isEmpty && flows.isEmpty { trial.pocketReleased = energy.pocketReleased }
            let forces = nextCharge!.heldForces(masses: steps.map(\.body.mass), sources: splitSources)
            chargeForces = forces
            for i in steps.indices where !steps[i].fixture {
                for k in forces[i].indices { steps[i].nextApplied[k] += forces[i][k] }
            }
            guard nextCharge!.advance(x0: steps.map(\.body.position), x1: steps.map(\.nextPosition),
                                      forces: steps.indices.map { steps[$0].fixture ? [] : forces[$0] }, sources: splitSources, dt: dt) else {
                failure = "The gas from a burning charge became non-finite or needed too many gas steps (\(nextCharge!.failure))."
                return false
            }
            trial.pocketGas += nextCharge!.storedEnergy
            trial.pocketReleased += nextCharge!.released - nextCharge!.releasedBooked
            nextCharge!.releasedBooked = nextCharge!.released
            trial.pocketVented += nextCharge!.vented
        }

        work?.end(\.gas)
        var readings: [AssemblyLinkReading] = []
        for (i, link) in links.enumerated() {
            let a = link.firstBody, b = link.secondBody
            let meshA = steps[a].body.mesh, meshB = steps[b].body.mesh
            let start = link.first.point(in: steps[a].nextPosition, mesh: meshA)
            let end = link.second.point(in: steps[b].nextPosition, mesh: meshB)
            let length = simd_distance(start, end)
            let opening = length - link.restLength
            let sample = link.sample(extension: opening, previous: maxima[i])
            if sample.force != 0 {
                guard length > 1e-10 else {
                    failure = "A loaded connection collapsed to zero length."
                    return false
                }
                let force = sample.force / length * (end - start)
                link.first.apply(force, mesh: meshA, to: &steps[a].nextApplied)
                link.second.apply(-force, mesh: meshB, to: &steps[b].nextApplied)
            }
            nextMaxima[i] = sample.maximum
            trial.connection += sample.stored
            trial.fracture += sample.loss
            readings.append(AssemblyLinkReading(connection: link.connection, start: start, end: end,
                                                extensionLength: opening, force: sample.force, damage: sample.damage,
                                                storedEnergy: sample.stored, fractureDissipation: sample.loss))
        }
        guard trial.total.isFinite else {
            failure = "The energy calculation became non-finite."
            return false
        }
        for i in steps.indices {
            guard steps[i].kick(dt) else {
                failure = "Velocity became non-finite in \(scene.parts[i].name)."
                return false
            }
        }
        if hasGrips { trial.gripWork = steps.reduce(energy.gripWork) { $0 + ($1.grip?.stepWork ?? 0) } }
        work?.end(\.integration)
        if hasFracture {
            for step in steps {
                for i in step.body.mass.indices {
                    trial.kinetic += 0.5 * step.body.mass[i] * simd_length_squared(step.nextVelocity[i])
                }
            }
            guard EnergyAcceptance.accepts(residual: trial.total - initialEnergy, initialEnergy: initialEnergy,
                                           gravitationalRelease: peakGravitationalRelease,
                                           // Energy released into a gas pocket is an energy source like grip work, so it
                                           // belongs in the scale (0 without pockets: unchanged for every other scene).
                                           gripWork: max(peakGripWork, trial.gripWork) + trial.pocketReleased) else {
                rejectedEnergy = trial
                rejectedPenetration = penetration
                rejectedContactDomains = deepest
                rejectedContactEnergy = trial.contact
                failure = "Stopped: the energy books stopped adding up (off by more than 2%, energy imbalance), so the results after this point could not be trusted. Try a finer mesh or a slower speed."
                recordStopReport("energy books", trial: trial, fractures: nextFractures, deepest: deepest)
                return false
            }
        }
        work?.end(\.energy)
        if penetrationDepth > 0, squeezeWarning == nil { checkSqueeze(active: active, depth: penetrationDepth, fractures: nextFractures) }
        for i in steps.indices { steps[i].accept() }
        frictionForce = nextFrictionForce
        if !nextContactNodes.isEmpty || !bornOverlap.isEmpty || !nextBornOverlap.isEmpty {
            contactNodes = nextContactNodes
            bornOverlap = nextBornOverlap
        }
        contactHeatOwed = nextHeatOwed
        if !stepHeat.isEmpty { lastStepHeat = stepHeat }
        if !pockets.isEmpty { pockets = nextPockets }
        if !flows.isEmpty { flows = nextFlows }
        if chargeGas != nil { chargeGas = nextCharge }
        fractures = nextFractures
        maxima = nextMaxima
        peakGravitationalRelease = max(peakGravitationalRelease, -trial.gravitational)
        peakGripWork = max(peakGripWork, trial.gripWork)
        peakViscousDamping = max(peakViscousDamping, trialViscousDamping)
        time += dt
        if !fragmentLoads.isEmpty || !openFragmentContacts.isEmpty { recordFragmentLoads(fragmentLoads) }
        energy = trial
        linkReadings = readings
        for pair in active where firstContactTimes[pair] == nil { firstContactTimes[pair] = time }
        activeContacts = active
        normalLoads = nextNormal
        recordedContactPositions = locations
        padPeakCompression = nextPadCompression
        if penetration > peakRelativePenetration {
            peakRelativePenetration = penetration
            peakContactDomains = deepest
        }
        peakPenetrationDepth = max(peakPenetrationDepth, penetrationDepth)
        accepted = true
        if !pockets.isEmpty || !flows.isEmpty { checkPocketTriggers() }
        if chargeGas != nil { burnCharges(used: chargeForces) }
        work?.end(\.commit)
        work?.noteStep(at: time)
        work?.steps += 1
        return true
    }
}

// MARK: - Thin layers and stop diagnostics (Astra review of the 40-plate stack, 2026-12-09). Reporting only: nothing
// below changes a force, a step or a stop threshold.
extension AssemblySimulation {
    /// The pair of bodies with the deepest overlap at the trial step: the fracture contact's deepest hit when there is
    /// one, otherwise the pair with the largest overlap as a share of an edge (the same choice as the stop message).
    private func offendingPair(deepest: SIMD4<Int>?) -> (Int, Int)? {
        if let deepest { return (deepest.x, deepest.z) }
        var worst = 0.0, pair: (Int, Int)?
        for candidate in pairs {
            let pa = steps[candidate.a].nextPosition, pb = steps[candidate.b].nextPosition
            let value = BoundaryContact.relativePenetration(
                surfaces[candidate.a], at: pa, bounds: ContactBounds(surface: surfaces[candidate.a], position: pa),
                surfaces[candidate.b], at: pb, bounds: ContactBounds(surface: surfaces[candidate.b], position: pb))
            if value > worst { worst = value; pair = (candidate.a, candidate.b) }
        }
        return pair
    }

    /// Deepest overlap (m) between bodies `a` and `b` at the trial positions, through their crack surfaces when they
    /// have cracked. Measured with a throwaway force buffer; the step's forces are untouched.
    private func overlapDepth(_ a: Int, _ b: Int, fractures: [MaterialFracture?]) -> Double {
        let pa = steps[a].nextPosition, pb = steps[b].nextPosition
        guard pa.count == steps[a].body.mesh.reference.count, pb.count == steps[b].body.mesh.reference.count else { return 0 }
        let left = fractures[a]?.surfaces.map { ($0.surface, $0.positions(pa)) } ?? [(surfaces[a], pa)]
        let right = fractures[b]?.surfaces.map { ($0.surface, $0.positions(pb)) } ?? [(surfaces[b], pb)]
        var deepest = 0.0
        for (first, p) in left {
            let lb = ContactBounds(surface: first, position: p)
            for (second, q) in right {
                let rb = ContactBounds(surface: second, position: q)
                guard lb.intersects(rb) else { continue }
                var lf = Array(repeating: Point.zero, count: p.count), rf = Array(repeating: Point.zero, count: q.count)
                let result = BoundaryContact(left: first, right: second)
                    .accumulate(left: p, right: q, leftBounds: lb, rightBounds: rb, leftForce: &lf, rightForce: &rf)
                deepest = max(deepest, result.penetration)
            }
        }
        return deepest
    }

    /// Bodies whose outer boxes overlap body `i`'s at the trial positions (its possible neighbours).
    private func neighbours(of i: Int) -> [Int] {
        let box = ContactBounds(surface: surfaces[i], position: steps[i].nextPosition)
        return steps.indices.filter { j in
            j != i && box.intersects(ContactBounds(surface: surfaces[j], position: steps[j].nextPosition))
        }
    }

    /// Called on an accepted step before it is committed. Sets `squeezeWarning` the first time a thin layer is
    /// pressed into by more than `ThinSection.squeezeWarningShare` of its thickness.
    mutating func checkSqueeze(active: [SIMD2<Int>], depth: Double, fractures: [MaterialFracture?]) {
        guard squeezeWarning == nil, depth > squeezeCheckedDepth * 1.1, !thinSections.isEmpty else { return }
        var thinnest = Double.infinity
        for pair in active where pair.x != pair.y {
            for k in [pair.x, pair.y] { if let t = thinSections[k]?.thickness { thinnest = min(thinnest, t) } }
        }
        guard depth > ThinSection.squeezeWarningShare * thinnest else { return }
        squeezeCheckedDepth = depth
        for pair in active where pair.x != pair.y {
            for (layer, other) in [(pair.x, pair.y), (pair.y, pair.x)] {
                guard let section = thinSections[layer] else { continue }
                let overlap = overlapDepth(layer, other, fractures: fractures)
                guard overlap > ThinSection.squeezeWarningShare * section.thickness else { continue }
                squeezeWarning = String(format: "Squeeze warning at %.1f µs: %@ has sunk %.2f mm into %@, %.0f%% of %@'s %.3g mm thickness. The run continues (its overlap stop is set by triangle edge length), but from here on the squeeze across this thin layer is held mainly by the contact springs, not the material. A finer mesh tells you whether it matters.",
                                        (time + dt) * 1e6, scene.parts[other].name, overlap * 1000, scene.parts[layer].name,
                                        100 * overlap / section.thickness, scene.parts[layer].name, section.thickness * 1000)
                return
            }
        }
    }

    /// The stop report: see `stopReport`. `trial` is the energy of the rejected step when it was complete (energy
    /// stop); otherwise the last accepted step's energy is shown.
    mutating func recordStopReport(_ kind: String, trial: AssemblyEnergy?, fractures: [MaterialFracture?], deepest: SIMD4<Int>?,
                                   overlap: (relative: Double, depth: Double)? = nil) {
        var lines = [String(format: "What the solver saw at the first bad step (%.3f µs, %@ stop). For checking; it shows where things went wrong, not why:",
                            (time + dt) * 1e6, kind)]
        if let overlap {
            // The stop compares each overlap with the edge it presses into; on a crack face that edge can be short.
            lines.append(String(format: "• The stop's own reading: largest overlap %.0f%% of the edge it presses into (stop above 10%%); deepest overlap anywhere %.3f mm.",
                                100 * overlap.relative, overlap.depth * 1000))
        }
        func name(_ i: Int) -> String { scene.parts[i].name }
        if let (a, b) = offendingPair(deepest: deepest) {
            if a == b {
                lines.append("• Deepest overlap: between two pieces of \(name(a)).")
            } else {
                let depth = overlapDepth(a, b, fractures: fractures)
                lines.append(String(format: "• Deepest overlap: %@ and %@, %.3f mm.", name(a), name(b), depth * 1000))
                let layer = [a, b].min { (thinSections[$0]?.thickness ?? .infinity) < (thinSections[$1]?.thickness ?? .infinity) }!
                if let section = thinSections[layer] {
                    let sides = neighbours(of: layer).map { j in (j, overlapDepth(layer, j, fractures: fractures)) }
                        .sorted { $0.1 > $1.1 }.prefix(4)
                    let text = sides.map { j, d in
                        d > 0 ? String(format: "%@ %.3f mm (%.0f%%)", name(j), d * 1000, 100 * d / section.thickness)
                              : "\(name(j)) not pressing"
                    }.joined(separator: "; ")
                    lines.append(String(format: "• Both sides of the thinner body, %@ (%.3g mm thick, %.1f rows of triangles measured): %@.",
                                        name(layer), section.thickness * 1000, section.rows, text))
                }
            }
        }
        var smallest = (ratio: Double.infinity, body: -1)
        for (i, step) in steps.enumerated() where !step.fixture {
            let x = step.nextPosition
            guard x.count == step.body.mesh.reference.count else { continue }
            for t in step.body.mesh.elements where t.area > 0 {
                let ratio = 0.5 * cross2D(x[t.b] - x[t.a], x[t.c] - x[t.a]) / t.area
                if ratio < smallest.ratio { smallest = (ratio, i) }
            }
        }
        if smallest.body >= 0 {
            lines.append(String(format: "• Most squashed triangle: in %@, at %.0f%% of its starting area%@.", name(smallest.body),
                                100 * smallest.ratio, smallest.ratio <= 0 ? " (turned inside out)" : ""))
        }
        lines.append(String(format: "• Time step: %@, set by %@ in %@ (materials alone would allow %@). The step is fixed for the whole run.",
                            TimestepDiagnosis.format(dt), timestep.cause.rawValue, timestep.bodyName, TimestepDiagnosis.format(timestep.materialStep)))
        let e = trial ?? energy
        let input = initialEnergy + e.gripWork + e.pocketReleased + max(0, -e.gravitational)
        let stored = e.elastic + e.hardening + e.connection + e.cohesive
        let lost = e.plastic + e.fracture + e.contactLoss + e.viscous + e.pocketHeat
        let gas = e.pocketGas + e.pocketVented
        let residual = e.total - initialEnergy
        func share(_ v: Double) -> String { input > 0 ? String(format: "%.1f%%", 100 * v / input) : "—" }
        lines.append(String(format: "• Energy%@ (J/m): put in %.4g (start %.4g + outside work %.4g); moving %.4g (%@); stored in the material %.4g (%@); held in contact springs %.4g (%@); lost to bending for good, cracking, friction and damping %.4g (%@)%@; unaccounted %.4g (%@).",
                            trial == nil ? " at the last good step" : " at the rejected step",
                            input, initialEnergy, input - initialEnergy, e.kinetic, share(e.kinetic), stored, share(stored),
                            e.contact, share(e.contact), lost, share(lost),
                            gas != 0 ? String(format: "; gas %.4g (%@)", gas, share(gas)) : "", residual, share(residual)))
        stopReport = lines.joined(separator: "\n")
    }
}

// MARK: - Charge bodies burning in the run (2026-12-10). Nothing here runs unless the scene has a charge body.
extension AssemblySimulation {
    /// One line per charge body: what it is, whether it has gone off, how much has burnt and the energy let out.
    public struct ChargeReading: Sendable {
        public let part: Int
        public let name: String
        /// Time it was set off (s), nil while waiting.
        public let start: Double?
        /// Share of the charge's mass turned into gas so far (0 to 1).
        public let burnt: Double
        /// Chemical energy let out into the gas so far (J per metre of depth).
        public let released: Double
        /// How much faster than its open-air speed the front ran on the last step (1 = open air; slow fills only).
        public let pressureFactor: Double
    }

    public var chargeReadings: [ChargeReading] {
        chargeGas?.charges.map { c in
            ChargeReading(part: c.part, name: scene.parts[c.part].name, start: c.start,
                          burnt: c.originalMass > 0 ? c.burntMass / c.originalMass : 0, released: c.released,
                          pressureFactor: c.pressureFactor)
        } ?? []
    }

    /// Remaining share of each triangle of a charge body (1 whole, 0.001 burnt ash), nil for any other body.
    public func chargeFraction(_ index: Int) -> [Double]? { chargeGas?.charge(part: index)?.fraction }

    /// The charge gas around every body, for the gas view; nil without a charge body.
    public func chargeGasSnapshot() -> GasFieldSnapshot? {
        guard let gas = chargeGas, let part = gas.chargeParts.first else { return nil }
        return gas.fieldSnapshot(part: part)
    }

    /// Mass books of the charge gas (kg per metre of depth): in the grid, out of the grid, waiting, lost by cell
    /// bookkeeping. For the checks.
    package var chargeGasMass: (inGrid: Double, out: Double, pending: Double, lost: Double)? { chargeGas?.gasMassBooks }
    package var chargeGasSubsteps: Int { chargeGas?.substeps ?? 0 }

    /// Sets off any waiting charge whose trigger has been reached, using the state just accepted.
    mutating func checkChargeTriggers() {
        guard var gas = chargeGas else { return }
        // Charges and cavity fills that have gone off, for "a nearby charge" triggers.
        var started: [(center: Point, start: Double)] = []
        if gas.charges.contains(where: { $0.trigger == .neighbor && $0.start == nil }) {
            for c in gas.charges { if let t = c.start { started.append((centroid(c.part), t)) } }
            for k in pockets.indices { if let t = pockets[k].releaseStart, let c = wallCenter(pockets[k].part, pockets[k].wallElements) { started.append((c, t)) } }
            for k in flows.indices { if let t = flows[k].base.releaseStart, let c = wallCenter(flows[k].part, flows[k].wallElements) { started.append((c, t)) } }
        }
        for k in gas.charges.indices where gas.charges[k].start == nil {
            let c = gas.charges[k]
            let step = steps[c.part]
            var go: Double?
            switch c.trigger {
            case .time:
                if time + dt > c.triggerValue || c.triggerValue <= 0 { go = max(time, c.triggerValue) }
            case .shock:
                if step.body.mesh.elements.indices.contains(where: { step.cauchyFields($0, includePressure: true, includeEquivalent: false).pressure >= c.triggerValue }) { go = time }
            case .temperature:
                // Hot gas touching the charge (from another charge or a cavity fill). Heat from rubbing or from a hot
                // neighbouring body is not passed into a charge yet.
                if gas.gasTemperatureAround(k) >= c.triggerValue { go = time }
            case .neighbor:
                let own = centroid(c.part)
                for other in started {
                    let d = simd_distance(own, other.center)
                    if d <= c.triggerValue, time >= other.start + d / GasPocket.Release.neighborSignalSpeed { go = time; break }
                }
            case .wallStress:
                break
            }
            if let go { gas.setOff(k, at: go) }
        }
        chargeGas = gas
    }

    private func centroid(_ part: Int) -> Point {
        let b = steps[part].body
        return zip(b.mass, b.position).reduce(Point.zero) { $0 + $1.0 * $1.1 } / max(b.totalMass, .leastNonzeroMagnitude)
    }

    /// After an accepted step: set off charges, burn what the front has passed, put it into the gas, and work out the
    /// gas push for the next step. The burnt share of each triangle leaves the solid (its mass and stiffness scale
    /// together, so the stable step does not change), carrying its momentum, kinetic and elastic energy and the chemical
    /// energy its gas share releases into the gas next to it.
    /// `used`: the gas push each body's nodes got over the step just accepted (now in their applied force).
    mutating func burnCharges(used: [[Point]]) {
        checkChargeTriggers()
        guard var gas = chargeGas else { return }
        var removedAll: [(charge: Int, removed: RemovedMaterial, site: Point)] = []
        for k in gas.charges.indices {
            let part = gas.charges[k].part
            let mesh = steps[part].body.mesh
            guard let next = gas.burnFractions(k, mesh: mesh, time: time, dt: dt) else { continue }
            let previous = gas.charges[k].fraction
            guard next != previous else { continue }
            let old = steps[part].body
            let base = old.material
            let materials = next.map { f -> Material in
                var m = base
                m.young = base.young * f
                m.density = base.density * f
                return m
            }
            let new = Body(mesh: mesh, material: base, position: old.position, velocity: .zero,
                           elementMaterials: materials, velocityPerturbation: old.velocity)
            var strain = steps[part].strain, history: ElementHistory? = nil
            var before = [Point](repeating: .zero, count: old.position.count), after = before
            var scratch = strain
            let e0 = Simulation.assemble(body: old, position: old.position, forces: &before, strain: &scratch, history: &history)?.elastic ?? 0
            let e1 = Simulation.assemble(body: new, position: new.position, forces: &after, strain: &strain, history: &history)?.elastic ?? 0
            var removedMass = 0.0
            var moment = 0.0
            for e in mesh.elements.indices where previous[e] != next[e] {
                let el = mesh.elements[e]
                let dm = base.density * el.area * (previous[e] - next[e])
                removedMass += dm
                moment += dm / 3 * (old.position[el.a].y + old.position[el.b].y + old.position[el.c].y)
            }
            let fill = gas.charges[k].consumed.fill
            let chemical = (fill.energyPerKilogram ?? 0) * fill.gasShare
            let elasticPerMass = removedMass > 0 ? max(0, e0 - e1) / removedMass : 0
            var released = 0.0
            var site: Point?
            for e in mesh.elements.indices where previous[e] != next[e] {
                let el = mesh.elements[e]
                let share = base.density * el.area * (previous[e] - next[e]) / 3
                let v = old.velocity
                let removed = RemovedMaterial(nodeMass: [share, share, share], nodeVelocity: [v[el.a], v[el.b], v[el.c]],
                                              internalEnergyPerMass: elasticPerMass, releasedChemicalEnergy: 3 * share * chemical)
                released += 3 * share * chemical
                let p = (old.position[el.a] + old.position[el.b] + old.position[el.c]) / 3
                site = p
                removedAll.append((k, removed, p))
            }
            // The rest of the applied push (gravity, gas) keeps its acceleration on the lighter nodes; the gas part is
            // replaced below anyway.
            let heldNow = used[part]
            for n in new.mass.indices {
                let gasPart = heldNow.indices.contains(n) ? heldNow[n] : .zero
                steps[part].appliedForce[n] = (steps[part].appliedForce[n] - gasPart) * (new.mass[n] / old.mass[n]) + gasPart
            }
            steps[part].body = new
            steps[part].internalForce = after
            steps[part].strain = strain
            steps[part].nextPosition = new.position
            steps[part].nextVelocity = new.velocity
            if gravity > 0 { initialHeightMoments[part] -= moment }
            gas.commitBurn(k, fraction: next, released: released, burntMass: removedMass, pendingSite: site)
        }
        let meshes = steps.map(\.body.mesh)
        gas.rebuildGeometry(positions: steps.map(\.body.position), meshes: meshes, versions: meshVersion, remap: true)
        if !removedAll.isEmpty || gas.charges.contains(where: { $0.pendingMass > 0 }) { gas.place(removedAll) }
        let old = used
        gas.computeForces(positions: steps.map(\.body.position), velocities: steps.map(\.body.velocity), masses: steps.map(\.body.mass))
        // The push used over the next step replaces the one used over this step (each step holds one push throughout).
        for i in steps.indices where !steps[i].fixture {
            for n in steps[i].appliedForce.indices { steps[i].appliedForce[n] += gas.held[i][n] - (old[i].isEmpty ? .zero : old[i][n]) }
        }
        if gas.grid.hasNaN() { failure = "The gas from a burning charge became non-finite." }
        chargeGas = gas
    }
}
