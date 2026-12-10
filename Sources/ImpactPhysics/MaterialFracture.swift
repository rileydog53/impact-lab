import Foundation
import simd

/// An inserted crack face and whether it has fully opened (read-only view for the gas flow model).
package struct CrackSeam: Sendable {
    package let face: OpenCrackFace
    package let failed: Bool
}

package struct OpenCrackFace: Sendable {
    package let corners: Edge
    package let left, right: Edge
}

public struct CrackFace: Sendable {
    public let first, second: Edge
    public let damage: Double
    public let separation: Double
    public let failed: Bool
    public let seed: Point // Normal and shear traction at insertion.
}

public struct MaterialFractureReading: Sendable {
    public internal(set) var insertedEdges = 0
    public internal(set) var damagedEdges = 0
    public internal(set) var failedEdges = 0
    public internal(set) var pieces = 1
    public internal(set) var crackLength = 0.0
    /// Failed faces, and their length, that lie on a bond between two layers (delamination).
    /// Always zero for a body without bonded layers.
    public internal(set) var failedBondEdges = 0
    public internal(set) var bondCrackLength = 0.0
    public internal(set) var separation = 0.0
    public internal(set) var storedEnergy = 0.0
    public internal(set) var dissipation = 0.0
    public internal(set) var peakSeedTractionError = 0.0
    public internal(set) var peakBulkTractionGap = 0.0
    /// Faces opened by the ductile tearing criterion (element damage reached 1), and the time of the first one.
    public internal(set) var tornEdges = 0
    public internal(set) var firstTear: Double? = nil
    /// Closed faces measured this step in their last good frame because both sides were crushed along their length,
    /// and the most there have been at once in the run.
    public internal(set) var crushedFaces = 0
    public internal(set) var peakCrushedFaces = 0
    package var insertionBalance = InsertionBalance()
}

package struct InsertionBalance: Sendable {
    package var mass = 0.0
    package var momentum = 0.0
    package var angularMomentum = 0.0
    package var kinetic = 0.0

    mutating func accumulate(_ other: Self) {
        mass = max(mass, other.mass)
        momentum = max(momentum, other.momentum)
        angularMomentum = max(angularMomentum, other.angularMomentum)
        kinetic = max(kinetic, other.kinetic)
    }
}

public struct MaterialPiece: Identifiable, Sendable {
    public let id: Int
    public let mass: Double
    public let center, velocity: Point
    /// Mass-weighted mean temperature (K) of the piece's triangles when heat softening is on, else nil.
    public var temperature: Double? = nil
}

private struct Components {
    var parent: [Int]
    init(_ count: Int) { parent = Array(0..<count) }

    mutating func root(_ index: Int) -> Int {
        var i = index
        while parent[i] != i {
            parent[i] = parent[parent[i]]
            i = parent[i]
        }
        return i
    }

    mutating func join(_ a: Int, _ b: Int) {
        let left = root(a), right = root(b)
        parent[max(left, right)] = min(left, right)
    }
}

struct FractureSurface: Sendable {
    let id: Int
    let nodes: [Int]
    let surface: ContactSurface
    let exposedEdges: Set<SIMD2<Int>>
    let edgeCorners: [Edge]

    func positions(_ position: [Point]) -> [Point] { nodes.map { position[$0] } }

    func apply(_ force: [Point], to result: inout [Point]) {
        for i in surface.nodes { result[nodes[i]] += force[i] }
    }
}

// A shifted radial law gives a finite initial traction with zero physical gap.
// Translating by the virtual onset preserves an objective mixed-mode potential.
// On the proportional loading ray the envelope is triangular over the physical
// displacement 2 Gc / peak. Secant unloading keeps the maximum irreversible.
private struct InsertedLaw: Sendable {
    let peak, energy, closureStiffness, onset, finalOpening: Double
    let offset, seed: Point

    init(traction: Point, energy: Double, stiffness: Double) {
        peak = simd_length(traction)
        self.energy = energy
        closureStiffness = 4 * stiffness
        onset = peak / stiffness
        finalOpening = onset + 2 * energy / peak
        offset = traction / stiffness
        seed = traction
    }

    func progress(_ maximum: Double) -> Double {
        min(1, max(0, (maximum - onset) / (finalOpening - onset)))
    }

    func evaluate(gap: Point, previous: Double, closes: Bool)
        -> (traction: Point, maximum: Double, stored: Double, loss: Double, closure: Double) {
        let shifted = gap + offset
        let effective = Point(max(0, shifted.x), shifted.y)
        let radiusSquared = simd_length_squared(effective)
        let maximum = max(previous, radiusSquared.squareRoot())
        let fraction = progress(maximum)
        let secant = peak * (1 - fraction) / maximum
        let compression = closes ? min(0, gap.x) : 0
        // Remove the virtual preload energy in proportion to remaining
        // envelope traction. Only the work available after insertion is Gc.
        let stored = 0.5 * secant * (radiusSquared - onset * maximum)
        return (secant * effective + Point(closureStiffness * compression, 0), maximum, stored,
                energy * fraction, 0.5 * closureStiffness * compression * compression)
    }
}

package struct MaterialFracture: Sendable {
    // Insertion stress measure. Recovered: linear least-squares patch recovery
    // at the face endpoints (default). Element: the
    // mean of the two adjacent constant-strain triangles (legacy 0.8 criterion,
    // retained only for A/B verification via ImpactCheck --legacy-insertion).
    package nonisolated(unsafe) static var recoveredInsertionStress = true
    private struct Face: Sendable {
        let left, right: Edge // Element corner IDs, both in the left triangle's orientation.
        let normal: Point
        let length, stiffness: Double
        /// Cohesive strength (Pa) and fracture energy (J/m²) of this face. For a uniform body every
        /// face carries the body's values; in a layered body each layer and each bond has its own.
        let strength, toughness: Double
        /// False for a face inside a layer, or on a bond, that was given no crack settings.
        let canOpen: Bool
        /// True when the two triangles belong to different layers (a bond face).
        let isBond: Bool
        var a: Int { left.a / 3 }
        var b: Int { right.a / 3 }
    }

    /// Crack laws for a block made of bonded layers (Camacho and Ortiz 1996 extrinsic cohesive
    /// insertion, one law per layer and one per bond between neighbouring layers).
    package struct Layers: Sendable {
        /// Layer of each element: 0 = the body's own material, 1 = second layer, 2 = third.
        package let elementLayer: [Int]
        package let materials: [Material]
        /// Crack settings inside each layer; nil means that layer does not crack.
        package let cracks: [MaterialFractureSettings?]
        /// Bond settings between layer k and k + 1; nil means that bond does not fail.
        package let bonds: [MaterialFractureSettings?]

        package init(elementLayer: [Int], materials: [Material], cracks: [MaterialFractureSettings?],
                     bonds: [MaterialFractureSettings?]) {
            precondition(cracks.count == materials.count && bonds.count == materials.count - 1)
            self.elementLayer = elementLayer
            self.materials = materials
            self.cracks = cracks
            self.bonds = bonds
        }

        /// (strength, toughness) for the face between elements `a` and `b`, or nil if it cannot open.
        /// A bond resolves a fraction-of-E strength against the more compliant side.
        func law(_ a: Int, _ b: Int) -> (strength: Double, toughness: Double, bond: Bool)? {
            let la = elementLayer[a], lb = elementLayer[b]
            if la == lb {
                return cracks[la].map { ($0.resolvedStrength(young: materials[la].young), $0.energy, false) }
            }
            let young = min(materials[la].young, materials[lb].young)
            return bonds[min(la, lb)].map { ($0.resolvedStrength(young: young), $0.energy, true) }
        }
    }

    private struct Interface: Sendable {
        let face: Int
        let law: InsertedLaw
        var left, right: Edge // FEM node IDs.
        var maxima: Point
        /// Direction of the face from the last step its own chord was long enough to measure. Used only by a closed
        /// face that is crushed along its length (see `accumulate`); recording it changes no result.
        var lastTangent: Point? = nil

        var failed: Bool { min(maxima.x, maxima.y) >= law.finalOpening }

        func frame(_ positions: [Point], side: Edge? = nil) -> (tangent: Point, normal: Point, length: Double) {
            let edge = side ?? left
            let chord = positions[edge.b] - positions[edge.a]
            let length = simd_length(chord)
            let t = chord / length
            return (t, Point(t.y, -t.x), length)
        }

        func gap(_ positions: [Point]) -> (Point, Point) {
            (positions[right.a] - positions[left.a], positions[right.b] - positions[left.b])
        }
    }

    private let faces: [Face]
    private let exterior: [Edge] // Element corner IDs.
    private let young, density: Double
    /// Lowest strength of any face that can open: a cheap bound that skips weak waves.
    private let minimumStrength: Double
    /// Per-element material for a layered body, nil for a uniform one.
    private let elementMaterials: [Material]?
    /// Stiffest modulus in the body, used for crack-face self contact.
    package let contactYoung: Double
    private let cornerStiffness: [Double]
    private var slots: [Int]
    private var recovery: [[(element: Int, weight: Double)]]
    private var interfaces: [Interface] = []
    private var exposedCorners: Set<Int> = []
    let contactTree: TriangleContact
    private var pieces: [Int]
    private var cornerNodes: [Int]
    private(set) var surfaces: [FractureSurface] = []
    package private(set) var reading = MaterialFractureReading()
    /// True when faces may also open by ductile damage (see `DuctileDamage`).
    package let tears: Bool
    /// Energy per square metre a torn face gives up as it opens (J/m², the material's tearing energy G_f), or nil for
    /// the old guessed opening (½ × traction × `DuctileDamage.tearOpening`).
    package let tearEnergy: Double?
    /// Shear tearing (off when nil): friction coefficient between the faces of a sliding crack. A torn triangle's face
    /// under compression opens only when the shear on it is at least this times the squeeze (Coulomb's sliding
    /// condition); nil keeps every compressed face shut, as before.
    package let slidingFriction: Double?
    /// Averaged-stress cracking (`AveragedCracking`, off by default): the averaging length l_c (m) for this body, or nil
    /// for the default rule (stress at the face alone). Only for a uniform body that cracks by stress.
    package let averagingLength: Double?
    private var averaging: StressAveraging?
    /// Averaged-stress cracking only: the fastest a crack tip may run (m/s), the Rayleigh wave speed of the body. No
    /// crack can outrun it (L. B. Freund, *Dynamic Fracture Mechanics*, Cambridge 1990, ch. 5; real brittle cracks stay
    /// well below it). Without this, the smooth averaged stress let a crack run through a whole l_c-wide patch at one face
    /// per time step, about 100 km/s on the granite block (`ImpactCheck --breakup-audit part=trace`, 2026-12-08), so the
    /// breakup depended on the time step and so on the mesh. nil when the limit is off (`AveragedCracking.speedLimit`).
    package let crackSpeed: Double?
    /// Flaw prototype (`AveragedCracking.flawDensity`): per face, the averaged traction (Pa) at which a flaw lets it
    /// start a crack away from any surface; nil when there are no flaws.
    private var flawThreshold: [Double]?
    /// When each node first lay on a surface (the outside, the pocket or a crack), s; −∞ for the starting surface.
    private var exposedAt: [Double] = []

    mutating func record(_ balance: InsertionBalance) { reading.insertionBalance.accumulate(balance) }

    func contactCorners(at node: Int) -> [Int] {
        cornerNodes.indices.filter { cornerNodes[$0] == node }
    }

    /// A body that opens only where ductile damage reaches 1: no stress-based cracking, crack faces only as stiff as
    /// the bulk penalty needs.
    package init(tearingBody body: Body, tearEnergy: Double? = nil, slidingFriction: Double? = nil) {
        self.init(body: body, settings: MaterialFractureSettings(), layers: nil, tears: true, ductileOnly: true,
                  tearEnergy: tearEnergy, slidingFriction: slidingFriction)
    }

    package init(body: Body, settings: MaterialFractureSettings, layers: Layers? = nil, tears: Bool = false,
                 ductileOnly: Bool = false, tearEnergy: Double? = nil, slidingFriction: Double? = nil) {
        let mesh = body.mesh
        young = body.material.young
        density = body.material.density
        self.tears = tears
        self.tearEnergy = DuctileDamage.legacyTearEnergy ? nil : tearEnergy
        self.slidingFriction = tears ? slidingFriction : nil
        let strength = ductileOnly ? .infinity : settings.resolvedStrength(young: young)
        let toughness = settings.energy
        averagingLength = AveragedCracking.on && layers == nil && !ductileOnly && strength.isFinite
            ? AveragedCracking.length(strength: strength, energy: toughness, young: young, poisson: body.material.poisson) : nil
        if averagingLength != nil && AveragedCracking.speedLimit {
            let nu = body.material.poisson
            let shear = (young / (2 * (1 + nu) * density)).squareRoot()
            // Rayleigh wave speed, Viktorov's approximation c_R ≈ c_s (0.862 + 1.14 ν) / (1 + ν) (within 0.5% for 0 ≤ ν ≤ 0.5).
            crackSpeed = shear * (0.862 + 1.14 * nu) / (1 + nu)
            // Interior nodes are not exposed yet (+∞); the starting surface (outside and pocket) always was (−∞).
            exposedAt = Array(repeating: .infinity, count: mesh.reference.count)
            for e in mesh.boundary { exposedAt[e.a] = -.infinity; exposedAt[e.b] = -.infinity }
        } else {
            crackSpeed = nil
        }
        elementMaterials = layers == nil ? nil : body.elementMaterials
        contactYoung = elementMaterials?.map(\.young).max() ?? young
        cornerNodes = mesh.elements.flatMap { [$0.a, $0.b, $0.c] }
        var pending: [SIMD2<Int>: Edge] = [:]
        var faces: [Face] = []
        var stiffnesses = Array(repeating: 0.0, count: cornerNodes.count)
        for (i, triangle) in mesh.elements.enumerated() {
            for j in 0..<3 {
                let k = (j + 1) % 3
                let a = triangle.nodes[j], b = triangle.nodes[k]
                let key = SIMD2(min(a, b), max(a, b))
                if let left = pending.removeValue(forKey: key) {
                    let delta = mesh.reference[cornerNodes[left.b]] - mesh.reference[cornerNodes[left.a]]
                    let length = simd_length(delta)
                    let altitude = min(triangle.area, mesh.elements[left.a / 3].area) * 2 / length
                    let right = Edge(3 * i + k, 3 * i + j)
                    let normal = Point(delta.y, -delta.x) / length
                    if let layers {
                        // The stiffer side sets the penalty floor that keeps an uncracked bond stiff.
                        let faceYoung = max(layers.materials[layers.elementLayer[i]].young,
                                            layers.materials[layers.elementLayer[left.a / 3]].young)
                        let law = layers.law(left.a / 3, i)
                        let faceStrength = law?.strength ?? 0, faceToughness = law?.toughness ?? 1
                        let stiffness = max(CrackFaceStiffness.current * faceYoung / altitude, 2 * faceStrength * faceStrength / faceToughness)
                        faces.append(Face(left: left, right: right, normal: normal, length: length, stiffness: stiffness,
                                          strength: faceStrength, toughness: faceToughness, canOpen: law != nil,
                                          isBond: layers.elementLayer[i] != layers.elementLayer[left.a / 3]))
                        // A face that can never open never adds crack stiffness to a node.
                        if law != nil { for corner in [left.a, left.b, right.a, right.b] { stiffnesses[corner] += 4 * length * stiffness } }
                    } else {
                        let factor = CrackFaceStiffness.current
                        let stiffness = ductileOnly ? factor * young / altitude : max(factor * young / altitude, 2 * strength * strength / toughness)
                        faces.append(Face(left: left, right: right, normal: normal, length: length, stiffness: stiffness,
                                          strength: strength, toughness: toughness, canOpen: true, isBond: false))
                        for corner in [left.a, left.b, right.a, right.b] { stiffnesses[corner] += 4 * length * stiffness }
                    }
                } else {
                    pending[key] = Edge(3 * i + j, 3 * i + k)
                }
            }
        }
        self.faces = faces
        flawThreshold = averagingLength != nil && AveragedCracking.flawDensity > 0
            ? Self.placeFlaws(mesh: mesh, faces: faces, strength: strength) : nil
        minimumStrength = layers == nil ? strength : (faces.filter(\.canOpen).map(\.strength).min() ?? .infinity)
        cornerStiffness = stiffnesses
        exterior = pending.sorted { ($0.key.x, $0.key.y) < ($1.key.x, $1.key.y) }.map(\.value)
        contactTree = TriangleContact(mesh: mesh)
        slots = Array(repeating: -1, count: faces.count)
        recovery = Self.recoveryWeights(mesh: mesh)
        pieces = Array(repeating: 0, count: mesh.elements.count)
        rebuildSurfaces(reference: mesh.reference)
    }

    // Bound every possible future vertex sector by its individual corner
    // masses. A sector's stiffness/mass is a weighted average of these
    // bounds, so topology changes do not require a different time grid.
    func squaredFrequencyBound(body: Body, contactAllowance: Double, springs: [(Int, Double)]) -> Double {
        var anchors = Array(repeating: 0.0, count: body.mesh.reference.count)
        for (node, value) in springs { anchors[node] += value }
        let uniformBulk = density * body.material.waveSpeed * body.material.waveSpeed
        var bound = 0.0
        for (i, e) in body.mesh.elements.enumerated() {
            let g = Point(simd_length(e.g0), simd_length(e.g1))
            let third = simd_length(e.g2)
            let material = elementMaterials?[i]
            let bulk = material.map { $0.density * $0.waveSpeed * $0.waveSpeed } ?? uniformBulk
            let scale = bulk * e.area * (g.x + g.y + third)
            let mass = (material?.density ?? density) * e.area / 3
            for (j, gradient) in [g.x, g.y, third].enumerated() {
                let stiffness = scale * gradient + cornerStiffness[3 * i + j] + contactAllowance + anchors[e.nodes[j]]
                bound = max(bound, stiffness / mass)
            }
        }
        return bound
    }

    private func edge(_ corners: Edge) -> Edge { Edge(cornerNodes[corners.a], cornerNodes[corners.b]) }

    private func sectors(excluding cuts: [Bool]) -> Components {
        var fans = Components(cornerNodes.count)
        for (i, face) in faces.enumerated() where slots[i] < 0 && !cuts[i] {
            fans.join(face.left.a, face.right.a)
            fans.join(face.left.b, face.right.b)
        }
        return fans
    }

    /// Check-only (`AveragedCracking.trace`): one line per face opened this step, with the stress at the face alone and
    /// the averaged stress that decided it (both over the strength), and a count of faces whose own stress reached the
    /// strength but stayed shut. Changes nothing in the run.
    private func traceOpenings(_ pending: [(index: Int, traction: Point, bulkGap: Double, torn: Bool)], piola: [ElementPiola],
                               mesh: Mesh, time: Double) {
        var opened = Set<Int>()
        for item in pending {
            opened.insert(item.index)
            let face = faces[item.index]
            let local = 0.5 * (piola[face.a].traction(face.normal) + piola[face.b].traction(face.normal))
            if item.torn { AveragedCracking.tally.other += 1 } else { AveragedCracking.tally.averaged += 1 }
            guard AveragedCracking.trace!.count < AveragedCracking.traceLimit else { continue }
            let m = 0.5 * (mesh.reference[cornerNodes[face.left.a]] + mesh.reference[cornerNodes[face.left.b]])
            AveragedCracking.trace!.append(String(format: "%7.2f µs  face at (%6.1f, %6.1f) mm, %.2f mm long: own stress %.2f, averaged %.2f of the strength, opened by %@",
                                                  1e6 * time, 1e3 * m.x, 1e3 * m.y, 1e3 * face.length,
                                                  simd_length(local) / face.strength, simd_length(item.traction) / face.strength,
                                                  item.torn ? "a torn triangle" : "the averaged stress"))
        }
        for (i, face) in faces.enumerated() where slots[i] < 0 && face.canOpen && !opened.contains(i) {
            let local = 0.5 * (piola[face.a].traction(face.normal) + piola[face.b].traction(face.normal))
            if simd_dot(local, face.normal) >= 0 && simd_length(local) >= face.strength { AveragedCracking.tally.heldShut += 1 }
        }
    }

    /// Flaw prototype: scatter `AveragedCracking.flawDensity` × body area flaws uniformly over the body's bounding box with
    /// a fixed seed (the same points on every mesh), keep those inside the body, and give each the interior face of its
    /// triangle whose midpoint is nearest. Threshold = strength × (1 + spread × E), E exponential with mean 1.
    private static func placeFlaws(mesh: Mesh, faces: [Face], strength: Double) -> [Double] {
        var thresholds = [Double](repeating: .infinity, count: faces.count)
        guard strength.isFinite, let first = mesh.reference.first else { return thresholds }
        var low = first, high = first
        for p in mesh.reference { low = simd_min(low, p); high = simd_max(high, p) }
        let area = mesh.elements.reduce(0) { $0 + $1.area }
        let count = Int((AveragedCracking.flawDensity * area).rounded())
        var faceOf: [SIMD2<Int>: Int] = [:]
        for (i, f) in faces.enumerated() {
            // At creation every element corner is its own node, so the left edge's corners name the face's two nodes.
            let a = mesh.elements[f.left.a / 3].nodes[f.left.a % 3], b = mesh.elements[f.left.b / 3].nodes[f.left.b % 3]
            faceOf[SIMD2(min(a, b), max(a, b))] = i
        }
        var state = AveragedCracking.flawSeed &* 0x9E3779B97F4A7C15 &+ 0x632BE59BD9B4E019
        func next() -> Double {   // SplitMix64, uniform in [0, 1)
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
        }
        var placed = 0, tries = 0
        while placed < count && tries < 100 * max(count, 1) {
            tries += 1
            let p = low + Point(next(), next()) * (high - low)
            let threshold = strength * (1 - AveragedCracking.flawSpread * log(1 - next()))
            guard let e = mesh.elements.firstIndex(where: { t in
                let a = mesh.reference[t.a], b = mesh.reference[t.b], c = mesh.reference[t.c]
                func side(_ u: Point, _ v: Point) -> Double { (v.x - u.x) * (p.y - u.y) - (v.y - u.y) * (p.x - u.x) }
                let s1 = side(a, b), s2 = side(b, c), s3 = side(c, a)
                return (s1 >= 0 && s2 >= 0 && s3 >= 0) || (s1 <= 0 && s2 <= 0 && s3 <= 0)
            }) else { continue }
            placed += 1
            let t = mesh.elements[e]
            var best: (face: Int, distance: Double)?
            for (u, v) in [(t.a, t.b), (t.b, t.c), (t.c, t.a)] {
                guard let f = faceOf[SIMD2(min(u, v), max(u, v))] else { continue }
                let d = simd_distance(p, 0.5 * (mesh.reference[u] + mesh.reference[v]))
                if best == nil || d < best!.distance { best = (f, d) }
            }
            if let best { thresholds[best.face] = min(thresholds[best.face], threshold) }
        }
        return thresholds
    }

    package mutating func insert(position: [Point], piola: [ElementPiola], mesh: Mesh, damage: [Double]? = nil,
                                 time: Double = 0) -> (mesh: Mesh, sources: [Int])? {
        var pending: [(index: Int, traction: Point, bulkGap: Double, torn: Bool)] = []
        let minimumSquared = minimumStrength * minimumStrength
        let torn = tears ? damage.map { $0.map { $0 >= 1 } } : nil
        let anyTorn = torn?.contains(true) ?? false
        // A cheap upper bound avoids projecting every face in weak elastic
        // waves. The remaining candidates are evaluated in fixed mesh order.
        if !anyTorn && !piola.contains(where: { simd_length_squared($0.x) + simd_length_squared($0.y) >= minimumSquared }) {
            return nil
        }
        let patch = MaterialFracture.recoveredInsertionStress && (averagingLength == nil || anyTorn)
            ? Self.recover(piola, weights: recovery) : []
        // Averaged-stress cracking: the stress over a fixed distance decides, not the stress at the face alone.
        var frame: StressAveraging.Frame? = nil
        var averaged: [ElementPiola?] = []
        if let length = averagingLength {
            if averaging == nil || averaging!.nodeCount != mesh.reference.count || averaging!.length != length {
                averaging = StressAveraging(mesh: mesh, length: length)
            }
            frame = averaging!.frame(piola, strength: minimumStrength)
            averaged = Array(repeating: nil, count: piola.count)
        }
        // Crack speed limit on: the selection below drops every stressed face with no ready end (on a surface for at
        // least face length / Rayleigh speed). Dropping those faces here, before their averaged stress is worked out,
        // gives the same faces bit for bit and skips most of the averaging, which was most of a granite run's time
        // (2026-12-09 profile: about 65% in `StressAveraging.average`). Torn faces are not dropped; they skip the rule.
        var surface: [Bool] = []
        if averagingLength != nil, crackSpeed != nil {
            surface = [Bool](repeating: false, count: mesh.reference.count)
            for e in mesh.boundary { surface[e.a] = true; surface[e.b] = true }
            for seam in interfaces { for n in [seam.left.a, seam.left.b, seam.right.a, seam.right.b] { surface[n] = true } }
        }
        for (i, face) in faces.enumerated() where slots[i] < 0 && face.canOpen {
            let strengthSquared = face.strength * face.strength
            let tearing = anyTorn && (torn![face.a] || torn![face.b])
            if !surface.isEmpty && !tearing, let speed = crackSpeed {
                let ends = edge(face.left), wait = face.length / speed
                func ready(_ node: Int) -> Bool { surface[node] && time - exposedAt[node] >= wait }
                if !ready(ends.a) && !ready(ends.b) { continue }
            }
            let left = piola[face.a].traction(face.normal), right = piola[face.b].traction(face.normal)
            var mean = 0.5 * (left + right)
            // Damage softening on: a torn triangle has already lost its strength, so the new face carries only what the
            // torn side carried (not the average with a sound neighbour, which would make the face suddenly stronger).
            let softTear = tearing && !DuctileDamage.softeningOff
            if softTear {
                mean = torn![face.a] && torn![face.b] ? mean : (torn![face.a] ? left : right)
            }
            var averagedFace = false
            if averagingLength != nil && !softTear {
                if let frame, frame.candidate[face.a] || frame.candidate[face.b] {
                    if averaged[face.a] == nil { averaged[face.a] = averaging!.average(face.a, piola, frame) }
                    if averaged[face.b] == nil { averaged[face.b] = averaging!.average(face.b, piola, frame) }
                    mean = 0.5 * (averaged[face.a]!.traction(face.normal) + averaged[face.b]!.traction(face.normal))
                    averagedFace = true
                } else if !tearing {
                    continue // No averaged stress near this face can reach the strength.
                }
            }
            if MaterialFracture.recoveredInsertionStress && !softTear && !averagedFace {
                mean = .zero
                for corner in [face.left.a, face.left.b, face.right.a, face.right.b] {
                    mean += 0.25 * patch[cornerNodes[corner]].traction(face.normal)
                }
            }
            // Relative 1e-12 allowance absorbs roundoff from the recovery average.
            guard tearing || simd_length_squared(mean) >= strengthSquared * (1 - 1e-12) else { continue }
            let direction = edge(face.left)
            let tangent = simd_normalize(position[direction.b] - position[direction.a])
            let normal = Point(tangent.y, -tangent.x)
            var traction = Point(simd_dot(mean, normal), simd_dot(mean, tangent))
            // Opening and shear fracture are supported under noncompressive
            // normal traction. Matching-face closure is separately unilateral.
            if traction.x < 0 {
                // Shear tearing (off unless `slidingFriction` is set): a torn triangle's face that is squeezed may
                // still slide apart when the shear on it beats friction × the squeeze (Coulomb). The new face then
                // carries only the shear it had and gives it up with the tearing energy; the squeeze goes on being
                // carried by contact between the two faces, as for any crack that closes again.
                guard tearing, let friction = slidingFriction, abs(traction.y) >= friction * -traction.x else { continue }
                traction = Point(0, traction.y)
            }
            let stressed = simd_length_squared(mean) >= strengthSquared * (1 - 1e-12)
            pending.append((i, traction, stressed ? simd_distance(left, right) / face.strength : 0, !stressed))
        }
        // (Before the crack speed limit this ran only when two or more faces were candidates, so a lone candidate skipped
        // the surface rule; kept that way when the limit is off, for before/after checks.)
        if let length = averagingLength, crackSpeed != nil ? !pending.isEmpty : pending.count > 1 {
            // Averaged stress is smooth, so on its own a whole patch about l_c wide would reach the strength in the same
            // step and shatter at once. Instead, per step, a face opens only if no face that opens this step and lies
            // within `AveragedCracking.spacing` × l_c pulls harder (largest averaged traction over strength first; ties to
            // the lower face index, so runs repeat to the bit). The next step sees the stress the new face left behind.
            // This spacing rule is the app's, not Giry et al.'s (their damage model softens instead of inserting faces).
            let spacing = AveragedCracking.spacing * length
            let reach = spacing * spacing
            func middle(_ index: Int) -> Point {
                let f = faces[index]
                return 0.5 * (mesh.reference[cornerNodes[f.left.a]] + mesh.reference[cornerNodes[f.left.b]])
            }
            let order = pending.indices.sorted {
                let p = simd_length(pending[$0].traction) / faces[pending[$0].index].strength
                let q = simd_length(pending[$1].traction) / faces[pending[$1].index].strength
                return p != q ? p > q : pending[$0].index < pending[$1].index
            }
            // A single face can open only where one of its ends is already on a surface (the outside, the pocket, or an
            // earlier crack): elsewhere its ends stay joined round the other faces. So the hardest-pulled faces that can
            // actually open are picked: cracks start at surfaces and grow from their tips, at most one face per tip
            // per step.
            var open = [Bool](repeating: false, count: mesh.reference.count)
            for e in mesh.boundary { open[e.a] = true; open[e.b] = true }
            for seam in interfaces { for n in [seam.left.a, seam.left.b, seam.right.a, seam.right.b] { open[n] = true } }
            var kept: [Point] = []
            var keep = [Bool](repeating: false, count: pending.count)
            for k in order {
                if pending[k].torn { keep[k] = true; continue }
                let ends = edge(faces[pending[k].index].left)
                // With the crack speed limit, an end counts only once a crack tip could have reached the face's far end
                // from it: exposed at least (face length / Rayleigh speed) ago. The starting surface is always ready.
                let wait = crackSpeed.map { faces[pending[k].index].length / $0 } ?? 0
                func ready(_ node: Int) -> Bool { open[node] && (crackSpeed == nil || time - exposedAt[node] >= wait) }
                // Flaw prototype: a face with an unused flaw may start a crack anywhere once the averaged pull reaches
                // the flaw's threshold (one chance: an opened face never reopens).
                let flaw = flawThreshold.map { simd_length(pending[k].traction) >= $0[pending[k].index] } ?? false
                guard ready(ends.a) || ready(ends.b) || flaw else { continue }
                let m = middle(pending[k].index)
                if kept.contains(where: { simd_distance_squared($0, m) < reach }) { continue }
                kept.append(m); keep[k] = true
            }
            pending = pending.indices.filter { keep[$0] }.map { pending[$0] }
        }
        if DuctileDamage.oneFacePerTear && anyTorn {
            // Report step 3.0: each torn triangle opens one face, the one its neighbour pulls on hardest (largest
            // opening traction from the sound side; ties to the lower face index, so runs repeat to the bit).
            func pull(_ item: (index: Int, traction: Point, bulkGap: Double, torn: Bool)) -> Double {
                let face = faces[item.index]
                let other = torn![face.a] ? face.b : face.a
                return simd_dot(piola[other].traction(face.normal), face.normal)
            }
            var best: [Int: (pending: Int, pull: Double)] = [:]
            for (k, item) in pending.enumerated() where item.torn {
                let face = faces[item.index]
                let p = pull(item)
                for element in [face.a, face.b] where torn![element] {
                    if let current = best[element], current.pull >= p { continue }
                    best[element] = (k, p)
                }
            }
            let keep = Set(best.values.map(\.pending))
            pending = pending.enumerated().filter { !$0.element.torn || keep.contains($0.offset) }.map(\.element)
        }
        guard !pending.isEmpty else { return nil }
        var cuts = Array(repeating: false, count: faces.count)
        for item in pending { cuts[item.index] = true }
        var fans = sectors(excluding: cuts)
        pending.removeAll { item in
            let face = faces[item.index]
            return fans.root(face.left.a) == fans.root(face.right.a) && fans.root(face.left.b) == fans.root(face.right.b)
        }
        // Reinstating a face whose ends were already joined cannot change
        // the groups. Each retained cut releases at least one endpoint.
        guard !pending.isEmpty else { return nil }
        if averagingLength != nil, AveragedCracking.trace != nil { traceOpenings(pending, piola: piola, mesh: mesh, time: time) }
        var rootForNode = Array(repeating: -1, count: mesh.reference.count)
        var nodeForRoot = Array(repeating: -1, count: cornerNodes.count)
        var sources = Array(mesh.reference.indices)
        for corner in cornerNodes.indices {
            let root = fans.root(corner)
            if nodeForRoot[root] < 0 {
                let parent = cornerNodes[corner]
                if rootForNode[parent] < 0 {
                    rootForNode[parent] = root
                    nodeForRoot[root] = parent
                } else {
                    nodeForRoot[root] = sources.count
                    sources.append(parent)
                }
            }
            cornerNodes[corner] = nodeForRoot[root]
        }
        for i in interfaces.indices {
            let face = faces[interfaces[i].face]
            interfaces[i].left = edge(face.left)
            interfaces[i].right = edge(face.right)
        }
        if crackSpeed != nil {
            // New nodes copy their parent's exposure time; both ends of every face opened now are exposed now.
            exposedAt = sources.map { exposedAt[$0] }
            for item in pending {
                let face = faces[item.index]
                for n in [edge(face.left).a, edge(face.left).b, edge(face.right).a, edge(face.right).b] { exposedAt[n] = min(exposedAt[n], time) }
            }
        }
        for item in pending {
            let face = faces[item.index]
            let law: InsertedLaw
            if item.torn {
                // Ductile tear: the face carries the traction it had when the metal next to it failed (floored so
                // the law is defined) and gives it up linearly. The area under that curve is the material's tearing
                // energy G_f (Hillerborg 1976), the same per square metre of new crack on every mesh. Without a
                // G_f (legacy) it is ½ × traction × a guessed opening (`DuctileDamage.tearOpening`).
                let floor = 1e-5 * young
                let traction = simd_length(item.traction) >= floor ? item.traction : Point(floor, 0)
                // With damage softening on, the tearing energy was already paid in the softening triangle (its crack
                // band), so the face gives up only what is left: ½ × its small traction × the guessed opening.
                let remaining = 1 - DuctileDamage.maximumSoftening
                let energy = DuctileDamage.softeningOff || tearEnergy == nil ? (tearEnergy ?? 0.5 * simd_length(traction) * DuctileDamage.tearOpening)
                    : tearEnergy! * remaining * remaining
                law = InsertedLaw(traction: traction, energy: energy,
                                  stiffness: face.stiffness)
                reading.tornEdges += 1
                if reading.firstTear == nil { reading.firstTear = time }
            } else {
                law = InsertedLaw(traction: item.traction, energy: face.toughness, stiffness: face.stiffness)
                let seed = law.evaluate(gap: .zero, previous: law.onset, closes: true)
                reading.peakSeedTractionError = max(reading.peakSeedTractionError, simd_distance(seed.traction, item.traction) / face.strength)
            }
            reading.peakBulkTractionGap = max(reading.peakBulkTractionGap, item.bulkGap)
            exposedCorners.insert(face.left.a)
            exposedCorners.insert(face.right.b)
            slots[item.index] = interfaces.count
            interfaces.append(Interface(face: item.index, law: law, left: edge(face.left), right: edge(face.right),
                                        maxima: Point(repeating: law.onset)))
        }
        reading.insertedEdges = interfaces.count
        let reference = sources.map { mesh.reference[$0] }
        let triangles = mesh.elements.indices.map { i in
            (cornerNodes[3 * i], cornerNodes[3 * i + 1], cornerNodes[3 * i + 2])
        }
        rebuildSurfaces(reference: reference)
        let remeshed = Mesh(reference: reference, triangles: triangles, boundary: exterior.map(edge), probe: mesh.probe)
        recovery = Self.recoveryWeights(mesh: remeshed)
        return (remeshed, sources)
    }

    // Linear least-squares patch recovery of the first Piola stress at each
    // node, fitted to element-centroid values over the incident elements in
    // the current connectivity, so the fit never spans an open crack. A linear
    // fit reproduces any linear stress field exactly, including at free
    // surfaces where plain nodal averaging underestimates bending stress.
    // The fit is a fixed linear operator of the element stresses, so its
    // weights are rebuilt only when the connectivity changes.
    package static func recoveryWeights(mesh: Mesh) -> [[(element: Int, weight: Double)]] {
        let count = mesh.reference.count
        var incident = Array(repeating: [Int](), count: count)
        for (i, e) in mesh.elements.enumerated() { for n in [e.a, e.b, e.c] { incident[n].append(i) } }
        let centroid = mesh.elements.map { (mesh.reference[$0.a] + mesh.reference[$0.b] + mesh.reference[$0.c]) / 3 }
        var mark = Array(repeating: -1, count: mesh.elements.count)
        return (0..<count).map { n in
            // One ring of incident elements; widen to two rings only where one
            // ring cannot determine a linear field (corners and crack flanks).
            var patch = incident[n]
            if patch.count < 4 {
                for e in incident[n] { mark[e] = n }
                for e in incident[n] {
                    let t = mesh.elements[e]
                    for m in [t.a, t.b, t.c] {
                        for f in incident[m] where mark[f] != n { mark[f] = n; patch.append(f) }
                    }
                }
            }
            let origin = mesh.reference[n]
            let scale = patch.map { simd_length(centroid[$0] - origin) }.max()!
            let basis = patch.map { e -> SIMD3<Double> in
                let d = (centroid[e] - origin) / scale
                return SIMD3(1, d.x, d.y)
            }
            var normal = simd_double3x3(0)
            for v in basis { normal += simd_double3x3(rows: [v * v.x, v * v.y, v * v.z]) }
            // Fall back to the patch mean if the centroids are nearly collinear.
            guard patch.count >= 3, abs(normal.determinant) > 1e-9 * pow(Double(patch.count), 3) else {
                return patch.map { ($0, 1 / Double(patch.count)) }
            }
            // Value at the node = first row of (AᵀA)⁻¹Aᵀ applied to the samples.
            let row = normal.inverse.transpose.columns.0
            return zip(patch, basis).map { ($0, simd_dot(row, $1)) }
        }
    }

    /// Verification access: recovery with the cached weights, and with weights
    /// rebuilt from scratch for a given mesh.
    package func cachedRecovery(_ piola: [ElementPiola]) -> [ElementPiola] { Self.recover(piola, weights: recovery) }
    package static func freshRecovery(_ piola: [ElementPiola], mesh: Mesh) -> [ElementPiola] {
        recover(piola, weights: recoveryWeights(mesh: mesh))
    }

    private static func recover(_ piola: [ElementPiola], weights: [[(element: Int, weight: Double)]]) -> [ElementPiola] {
        weights.map { patch in
            var x = Point.zero, y = Point.zero
            for (e, w) in patch { x += w * piola[e].x; y += w * piola[e].y }
            return ElementPiola(x, y)
        }
    }

    private mutating func rebuildSurfaces(reference: [Point]) {
        var components = Components(cornerNodes.count / 3)
        for (i, face) in faces.enumerated() where slots[i] < 0 || !interfaces[slots[i]].failed {
            components.join(face.a, face.b)
        }
        pieces = pieces.indices.map { components.root($0) }
        var boundaries: [Int: [(corners: Edge, lip: Bool, failed: Bool)]] = [:]
        for exteriorEdge in exterior {
            boundaries[pieces[exteriorEdge.a / 3], default: []].append((exteriorEdge, false, false))
        }
        for seam in interfaces {
            let face = faces[seam.face]
            boundaries[pieces[face.a], default: []].append((face.left, true, seam.failed))
            boundaries[pieces[face.b], default: []].append((Edge(face.right.b, face.right.a), true, seam.failed))
        }
        surfaces = boundaries.keys.sorted().map { id in
            var index: [Int: Int] = [:]
            var nodes: [Int] = []
            func locate(_ node: Int) -> Int {
                if let existing = index[node] { return existing }
                let next = nodes.count
                index[node] = next
                nodes.append(node)
                return next
            }
            var exposed: Set<SIMD2<Int>> = []
            var sourceEdges: [Edge] = []
            var moduli: [SIMD2<Int>: Double]? = elementMaterials == nil ? nil : [:]
            let edges = boundaries[id]!.map { item in
                let materialEdge = edge(item.corners)
                let face = Edge(locate(materialEdge.a), locate(materialEdge.b))
                if item.lip { exposed.insert(SIMD2(face.a, face.b)) }
                if !item.lip || item.failed { sourceEdges.append(face) }
                if let materials = elementMaterials { moduli![SIMD2(face.a, face.b)] = materials[item.corners.a / 3].young }
                return face
            }
            let surface = ContactSurface(edges: edges, reference: nodes.map { reference[$0] }, young: young, sourceEdges: sourceEdges,
                                         boundaryModuli: moduli)
            return FractureSurface(id: id, nodes: nodes, surface: surface, exposedEdges: exposed,
                                   edgeCorners: boundaries[id]!.map(\.corners))
        }
    }

    package mutating func accumulate(position: [Point], reference: [Point], force: inout [Point],
                                     pairedClosure: Bool = true) -> Double? {
        guard !interfaces.isEmpty else { return 0 }
        var values = reading
        values.damagedEdges = 0
        values.failedEdges = 0
        values.crackLength = 0
        values.failedBondEdges = 0
        values.bondCrackLength = 0
        values.separation = 0
        values.storedEnergy = 0
        values.dissipation = 0
        values.crushedFaces = 0
        var contactEnergy = 0.0
        for i in interfaces.indices {
            var seam = interfaces[i]
            let length = faces[seam.face].length
            var frame = seam.frame(position)
            var framedOnRight = false
            if !(frame.length.isFinite && frame.length > 0.15 * length) {
                // The left edge was squashed: measure the face along its other side instead (same direction). Runs
                // that never reach this line are unchanged. The frame then turns with the right edge, so the
                // frame-rotation force goes on the right edge's nodes (fixed 2026-12-06: it went on the left ones,
                // so the force was not the slope of the stored energy).
                frame = seam.frame(position, side: seam.right)
                framedOnRight = true
            }
            let (gapA, gapB) = seam.gap(position)
            var crushed = false
            if frame.length.isFinite && frame.length > 0.15 * length {
                seam.lastTangent = frame.tangent
            } else if seam.failed && !pairedClosure && gapA.x.isFinite && gapA.y.isFinite && gapB.x.isFinite && gapB.y.isFinite {
                // A fully opened face carries no force and no energy when closure is left to body contact
                // (`pairedClosure` false: the law's traction and stored energy are zero past the final opening), so a
                // squashed frame cannot put a wrong force anywhere. Count it as an open crack and move on, instead of
                // stopping the run (2026-12-07: the finest copper mesh with damage softening stopped here on a torn-off
                // sliver crushed under the ball). The squashed triangles themselves are still checked by the element
                // guards. A face that still carries force (not fully open) keeps every condition below.
                values.failedEdges += 1
                values.crackLength += length
                if faces[seam.face].isBond {
                    values.failedBondEdges += 1
                    values.bondCrackLength += length
                }
                values.separation = max(values.separation, simd_length(gapA), simd_length(gapB))
                values.crushedFaces += 1
                interfaces[i] = seam
                continue
            } else {
                // Both sides are crushed lengthwise. Allowed only for a face that never opened (its two sides still
                // touch, within half the final opening) and is shorter than at insertion, with finite positions
                // and a direction: the last good one, or, for a face inserted already crushed, its reference
                // direction turned by the left triangle's rotation (polar decomposition), taken once. The face is
                // then measured in that frame, held fixed: the traction is the exact gradient of the stored energy in
                // that frame (no rotation term), so its energy stays in the ledger. Any other degenerate face still stops the run.
                let closedLimit = 0.5 * seam.law.finalOpening
                if seam.lastTangent == nil { seam.lastTangent = rotatedTangent(seam, position: position, reference: reference) }
                guard !seam.failed, let tangent = seam.lastTangent,
                      gapA.x.isFinite, gapA.y.isFinite, gapB.x.isFinite, gapB.y.isFinite,
                      simd_length(gapA) <= closedLimit, simd_length(gapB) <= closedLimit,
                      !(frame.length > length) else { return nil }
                frame = (tangent, Point(tangent.y, -tangent.x), length)
                crushed = true
                values.crushedFaces += 1
            }
            let weight = 0.5 * length
            for q in 0..<2 {
                let b = q == 0 ? 0.21132486540518713 : 0.7886751345948129
                let a = 1 - b
                let gap = a * gapA + b * gapB
                let local = Point(simd_dot(gap, frame.normal), simd_dot(gap, frame.tangent))
                let sample = seam.law.evaluate(gap: local, previous: seam.maxima[q], closes: pairedClosure)
                seam.maxima[q] = sample.maximum
                let traction = weight * (sample.traction.x * frame.normal + sample.traction.y * frame.tangent)
                // Differentiate the rotating local frame as well as the gap.
                let rotation = crushed ? Point.zero
                    : -weight * (sample.traction.x * local.y - sample.traction.y * local.x) / frame.length * frame.normal
                let leftTurn = framedOnRight ? Point.zero : rotation, rightTurn = framedOnRight ? rotation : Point.zero
                force[seam.left.a] += a * traction + leftTurn
                force[seam.left.b] += b * traction - leftTurn
                force[seam.right.a] += rightTurn - a * traction
                force[seam.right.b] += -rightTurn - b * traction
                values.storedEnergy += weight * sample.stored
                values.dissipation += weight * sample.loss
                contactEnergy += weight * sample.closure
            }
            if max(seam.maxima.x, seam.maxima.y) > seam.law.onset + 1e-14 { values.damagedEdges += 1 }
            if seam.failed {
                values.failedEdges += 1
                values.crackLength += length
                if faces[seam.face].isBond {
                    values.failedBondEdges += 1
                    values.bondCrackLength += length
                }
                values.separation = max(values.separation, simd_length(gapA), simd_length(gapB))
            }
            interfaces[i] = seam
        }
        if values.failedEdges != reading.failedEdges { rebuildSurfaces(reference: reference) }
        values.pieces = surfaces.count
        values.peakCrushedFaces = max(values.peakCrushedFaces, values.crushedFaces)
        reading = values
        return contactEnergy
    }

    /// The face's reference direction turned by the rigid rotation of its left triangle (2D polar decomposition of
    /// that triangle's deformation gradient). Independent of how short the face's own chord has become. Nil if the
    /// triangle is inverted or degenerate.
    private func rotatedTangent(_ seam: Interface, position: [Point], reference: [Point]) -> Point? {
        let element = faces[seam.face].a
        let n = (0..<3).map { cornerNodes[3 * element + $0] }
        let dx = simd_double2x2(position[n[1]] - position[n[0]], position[n[2]] - position[n[0]])
        let dX = simd_double2x2(reference[n[1]] - reference[n[0]], reference[n[2]] - reference[n[0]])
        guard abs(dX.determinant) > 0, dx.determinant * dX.determinant > 0 else { return nil }
        let f = dx * dX.inverse
        let angle = atan2(f[0][1] - f[1][0], f[0][0] + f[1][1])
        let chord = reference[seam.left.b] - reference[seam.left.a]
        guard simd_length(chord) > 0 else { return nil }
        let t = chord / simd_length(chord)
        let turned = Point(cos(angle) * t.x - sin(angle) * t.y, sin(angle) * t.x + cos(angle) * t.y)
        return turned.x.isFinite && turned.y.isFinite ? turned : nil
    }

    func piece(for element: Int) -> Int { pieces[element] }

    func isExposed(corner: Int) -> Bool { exposedCorners.contains(corner) }

    func matchingFeatures() -> [SIMD3<Int>: Int] {
        guard surfaces.count > 1 else { return [:] }
        var features: [SIMD3<Int>: Int] = [:]
        // The legacy boundary probe labels matching hits for comparison
        // with the old paired-closure formulation.
        for (i, seam) in interfaces.enumerated() where seam.failed {
            let face = faces[seam.face]
            guard pieces[face.a] != pieces[face.b] else { continue }
            for node in [seam.left.a, seam.left.b] { features[SIMD3(node, seam.right.b, seam.right.a)] = i }
            for node in [seam.right.a, seam.right.b] { features[SIMD3(node, seam.left.a, seam.left.b)] = i }
        }
        return features
    }

    /// Fully opened faces as element-corner pairs (corner = 3 × element + k), in insertion order.
    package var failedFaceCorners: [Edge] { interfaces.filter(\.failed).map { faces[$0.face].left } }

    /// Fully opened faces: element corners of the left side (to map to starting-mesh nodes) and the current node ids of
    /// both sides (right.a faces left.a). Read-only, for the gas pocket's crack loading and venting.
    package var openFaces: [OpenCrackFace] {
        interfaces.filter(\.failed).map { OpenCrackFace(corners: faces[$0.face].left, left: $0.left, right: $0.right) }
    }

    /// Every inserted crack face, opened fully or still held by its cohesive bond, with the same ids as `openFaces`.
    /// Read-only, for the gas flow model (which bridges narrow gaps and lets gas through only fully opened ones).
    package var crackSeams: [CrackSeam] {
        interfaces.map { CrackSeam(face: OpenCrackFace(corners: faces[$0.face].left, left: $0.left, right: $0.right), failed: $0.failed) }
    }

    func crackFaces(position: [Point]) -> [CrackFace] {
        interfaces.map { seam in
            let damage = 0.5 * (seam.law.progress(seam.maxima.x) + seam.law.progress(seam.maxima.y))
            let (a, b) = seam.gap(position)
            return CrackFace(first: seam.left, second: seam.right, damage: damage,
                             separation: 0.5 * (simd_length(a) + simd_length(b)), failed: seam.failed, seed: seam.law.seed)
        }
    }

    func elementDamage() -> [Double] {
        var result = Array(repeating: 0.0, count: pieces.count)
        for seam in interfaces {
            let face = faces[seam.face]
            let value = seam.law.progress(max(seam.maxima.x, seam.maxima.y))
            result[face.a] = max(result[face.a], value)
            result[face.b] = max(result[face.b], value)
        }
        return result
    }

    func elementDamage(_ element: Int) -> Double {
        interfaces.reduce(0.0) { damage, seam in
            let face = faces[seam.face]
            guard face.a == element || face.b == element else { return damage }
            return max(damage, seam.law.progress(max(seam.maxima.x, seam.maxima.y)))
        }
    }

    func pieceMotion(_ body: Body, temperatures: [Double] = []) -> [MaterialPiece] {
        var totals: [Int: (mass: Double, center: Point, momentum: Point)] = [:]
        var heat: [Int: (mass: Double, kelvin: Double)] = [:]
        for (element, id) in pieces.enumerated() {
            let triangle = body.mesh.elements[element]
            let mass = (elementMaterials?[element].density ?? density) * triangle.area / 3
            var sum = totals[id] ?? (0, .zero, .zero)
            for node in [triangle.a, triangle.b, triangle.c] {
                sum.mass += mass
                sum.center += mass * body.position[node]
                sum.momentum += mass * body.velocity[node]
            }
            totals[id] = sum
            if temperatures.count == pieces.count {
                let share = mass * 3
                let h = heat[id] ?? (0, 0)
                heat[id] = (h.mass + share, h.kelvin + share * temperatures[element])
            }
        }
        return totals.keys.sorted().map { id in
            let total = totals[id]!
            var piece = MaterialPiece(id: id, mass: total.mass, center: total.center / total.mass, velocity: total.momentum / total.mass)
            if let h = heat[id], h.mass > 0 { piece.temperature = h.kelvin / h.mass }
            return piece
        }
    }

    /// The piece each triangle belongs to (root triangle index), for drawing fragments apart.
    var elementPieces: [Int] { pieces }

    package func contactTrack(_ corners: SIMD3<Int>, at positions: [Point]) -> ContactFeatureTrack {
        let node = cornerNodes[corners.x], a = cornerNodes[corners.y], b = cornerNodes[corners.z]
        let chord = positions[b] - positions[a], offset = positions[node] - positions[a]
        let length = simd_length(chord)
        return ContactFeatureTrack(nodes: SIMD3(node, a, b), pieces: SIMD2(pieces[corners.x / 3], pieces[corners.y / 3]),
                                   gap: (chord.y * offset.x - chord.x * offset.y) / length,
                                   fraction: simd_dot(chord, offset) / (length * length))
    }
}
