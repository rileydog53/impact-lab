import simd

struct ContactLocation: Sendable {
    let position: Point
    let load: Double
}

struct ContactResult {
    var location: ContactLocation?
    var energy = 0.0
    var penetration = 0.0
    var relativePenetration = 0.0
    var exposedFaceContact = false
    var normalLoad = 0.0
    var wallImpulse = 0.0
    var wallAngularImpulse = 0.0
    var samples: [ContactSample] = []
    /// Work turned into heat this step by friction and the approach damper (J per metre of depth), and where it went:
    /// half at the pressing node, half shared by the two ends of the edge it presses on.
    var dissipated = 0.0
    var heat: [ContactHeat] = []
    /// Every friction force put on a node this step (sliding force, its reaction and the balancing couple), so the
    /// simulation can book the friction work exactly from how far each node actually moves.
    var friction: [ContactHeat.Force] = []
    /// Born overlap still held by each pressing node after this step (see `BoundaryContact.BornOverlap`).
    var bornOverlap: [(leftSide: Bool, node: Int, depth: Double)] = []

    mutating func add(_ other: Self) {
        energy += other.energy
        penetration = max(penetration, other.penetration)
        relativePenetration = max(relativePenetration, other.relativePenetration)
        exposedFaceContact = exposedFaceContact || other.exposedFaceContact
        normalLoad += other.normalLoad
        wallImpulse += other.wallImpulse
        wallAngularImpulse += other.wallAngularImpulse
    }
}

struct ContactHeat {
    let leftSide: Bool
    let node: Int
    let energy: Double

    struct Force {
        let leftSide: Bool
        let node: Int
        let force: Point
    }
}

/// Half-step nodal velocities and lumped masses for one side of a contact, aligned with its position array.
struct ContactMotion {
    let velocity: [Point]
    let mass: [Double]
}

/// Friction and approach damping for one contact pair (2026-12-06).
/// - friction: Coulomb coefficient. The sliding force is μ times the normal push, but never more than a quarter of what
///   would stop the sliding in this one step (the explicit "stick" limit), so it cannot reverse the slip or destabilise
///   the step. Below that limit the faces creep slowly instead of sticking perfectly: a regularised Coulomb law.
/// - damping: share of critical damping on the approach only. It acts while a node is still moving into the other
///   body and never pulls the bodies together. It is capped the same way. Off (0) in the app: it barely lowered the
///   overlap of fast hits (5.8% to 5.3%) and unsettled the energy books; kept for experiments only.
///   Numerical: it takes the bounce out of the first-touch spike of a fast hit so the overlap stays small.
struct ContactDissipation {
    let dt: Double
    let friction: Double
    let damping: Double
    let left: ContactMotion
    let right: ContactMotion
    /// Highest sliding stress the softer body can carry (Pa): its shear flow strength. Past it the surface layer
    /// shears instead of sliding, so friction stress never exceeds it (the "sticking friction" limit). Infinite when
    /// neither body bends for good.
    var shearLimit = Double.infinity
}

struct ContactSample {
    let leftToRight: Bool
    let node, edgeIndex: Int
    let relativePenetration, fraction, load, energy: Double
    let normal: Point
    let closureSeam: Int?
}

// Matching contacts are keyed by material node IDs, so the same rule
// applies after a fracture surface has been compacted for collision.
struct MatchingContact {
    let leftNodes, rightNodes: [Int]
    let seams: [SIMD3<Int>: Int]
}

struct ContactSurface: Sendable {
    let edges: [Edge]
    let nodes: [Int]
    let stiffness: [Double]
    /// Length of surface each node stands for (half of each edge beside it), m.
    let tributary: [Double]

    init(body: Body) {
        if let materials = body.elementMaterials {
            let boundary = Set(body.mesh.boundary.map { SIMD2($0.a, $0.b) })
            var boundaryModuli: [SIMD2<Int>: Double] = [:]
            for (element, material) in zip(body.mesh.elements, materials) {
                for i in 0..<3 {
                    let nodes = element.nodes
                    let edge = SIMD2(nodes[i], nodes[(i + 1) % 3])
                    if boundary.contains(edge) { boundaryModuli[edge] = material.young }
                }
            }
            self.init(edges: body.mesh.boundary, reference: body.mesh.reference, young: body.material.young,
                      boundaryModuli: boundaryModuli)
        } else {
            self.init(edges: body.mesh.boundary, reference: body.mesh.reference, young: body.material.young)
        }
    }

    init(edges: [Edge], reference: [Point], young: Double, sourceEdges: [Edge]? = nil,
         boundaryModuli: [SIMD2<Int>: Double]? = nil) {
        self.edges = edges
        let nodes = Set(edges.flatMap { [$0.a, $0.b] }).sorted()
        var lengths: [Int: Double] = [:], plain: [Int: Double] = [:]
        for edge in sourceEdges ?? edges {
            var halfLength = 0.5 * simd_distance(reference[edge.a], reference[edge.b])
            plain[edge.a, default: 0] += halfLength
            plain[edge.b, default: 0] += halfLength
            if let boundaryModuli { halfLength *= boundaryModuli[SIMD2(edge.a, edge.b)] ?? young }
            lengths[edge.a, default: 0] += halfLength
            lengths[edge.b, default: 0] += halfLength
        }
        self.nodes = nodes
        tributary = nodes.map { plain[$0, default: 0] }
        // The two passes each carry half the tributary-length quadrature.
        stiffness = nodes.map { 0.5 * lengths[$0, default: 0] * (boundaryModuli == nil ? young : 1) * 2500 }
    }
}

struct ContactBounds {
    var lower = Point(repeating: .infinity)
    var upper = Point(repeating: -.infinity)

    init(surface: ContactSurface, position: [Point]) {
        for i in surface.nodes {
            lower = simd_min(lower, position[i])
            upper = simd_max(upper, position[i])
        }
    }

    func intersects(_ other: Self) -> Bool {
        lower.x <= other.upper.x && upper.x >= other.lower.x
            && lower.y <= other.upper.y && upper.y >= other.lower.y
    }

    func contains(_ point: Point) -> Bool {
        point.x >= lower.x && point.x <= upper.x && point.y >= lower.y && point.y <= upper.y
    }
}

@inline(__always) private func planarCross(_ a: Point, _ b: Point) -> Double { a.x * b.y - a.y * b.x }

struct BoundaryContact: Sendable {
    private struct Hit {
        let edge: Edge
        let edgeIndex: Int
        let fraction: Double
        let normal: Point
        let distance: Double
        let length: Double
    }

    let left: ContactSurface
    let right: ContactSurface
    let stiffnessScale: Double

    /// Overlap a pressing node already had when it became a contact node (a crack face that just finished opening onto
    /// material already squeezed into the gap). `fresh` nodes record their overlap this step and do not push; a node in
    /// `depth` pushes only with the overlap beyond its recorded depth, and the record shrinks as the node comes out, so
    /// the contact spring never stores energy it did not take from the motion. Keyed by the side's own node numbers.
    struct BornOverlap {
        var fresh: Set<Int> = []
        var depth: [Int: Double] = [:]
    }

    init(left: ContactSurface, right: ContactSurface, stiffnessScale: Double = 1) {
        self.left = left
        self.right = right
        self.stiffnessScale = stiffnessScale
    }

    var maximumStiffness: Double {
        stiffnessScale * max(left.stiffness.max() ?? 0, right.stiffness.max() ?? 0)
    }

    func assemble(left leftPosition: [Point], right rightPosition: [Point],
                  leftForce: inout [Point], rightForce: inout [Point], accumulating: Bool = false) -> ContactResult {
        if !accumulating {
            for i in left.nodes { leftForce[i] = .zero }
            for i in right.nodes { rightForce[i] = .zero }
        }
        let leftBounds = ContactBounds(surface: left, position: leftPosition)
        let rightBounds = ContactBounds(surface: right, position: rightPosition)
        return accumulate(left: leftPosition, right: rightPosition, leftBounds: leftBounds, rightBounds: rightBounds,
                          leftForce: &leftForce, rightForce: &rightForce)
    }

    func accumulate(left leftPosition: [Point], right rightPosition: [Point],
                    leftBounds: ContactBounds, rightBounds: ContactBounds,
                    leftForce: inout [Point], rightForce: inout [Point],
                    leftExposed: Set<SIMD2<Int>> = [], rightExposed: Set<SIMD2<Int>> = [],
                    matching: MatchingContact? = nil, sample: Bool = false,
                    dissipation: ContactDissipation? = nil,
                    leftBorn: BornOverlap? = nil, rightBorn: BornOverlap? = nil) -> ContactResult {
        var result = ContactResult()
        guard leftBounds.intersects(rightBounds) else { return result }
        Self.apply(from: left, at: leftPosition, to: right, at: rightPosition, bounds: rightBounds,
                   sourceForce: &leftForce, targetForce: &rightForce, exposed: rightExposed, result: &result,
                   matching: matching, leftToRight: true, sample: sample, stiffnessScale: stiffnessScale,
                   motion: dissipation.map { ($0, $0.left, $0.right) }, born: leftBorn)
        Self.apply(from: right, at: rightPosition, to: left, at: leftPosition, bounds: leftBounds,
                   sourceForce: &rightForce, targetForce: &leftForce, exposed: leftExposed, result: &result,
                   matching: matching, leftToRight: false, sample: sample, stiffnessScale: stiffnessScale,
                   motion: dissipation.map { ($0, $0.right, $0.left) }, born: rightBorn)
        return result
    }

    /// The sliding force (and the damper) may at most remove this share of the relative sliding (approach) speed in one
    /// step. A quarter per pass: both passes (node-on-edge each way) can act on the same touching faces, and the force
    /// is applied a half step late, so a larger share makes the faces chatter and pump energy in (seen at 1.0).
    static let stickShare = 0.25

    /// Reduced mass at or above which both touching sides are held in place (AssemblySimulation.contactMotion uses 1e30).
    static let heldMass = 1e29

    private static func apply(from source: ContactSurface, at sourcePosition: [Point],
                              to target: ContactSurface, at targetPosition: [Point], bounds: ContactBounds,
                              sourceForce: inout [Point], targetForce: inout [Point],
                              exposed: Set<SIMD2<Int>>, result: inout ContactResult,
                              matching: MatchingContact?, leftToRight: Bool, sample: Bool, stiffnessScale: Double,
                              motion: (settings: ContactDissipation, source: ContactMotion, target: ContactMotion)? = nil,
                              born: BornOverlap? = nil) {
        var hits: [(node: Int, stiffness: Double, length: Double, hit: Hit)] = []
        for (k, (i, stiffness)) in zip(source.nodes, source.stiffness).enumerated() where stiffness > 0 {
            let node = sourcePosition[i]
            guard bounds.contains(node), let hit = boundaryHit(node, target: target, position: targetPosition) else {
                continue
            }
            hits.append((i, stiffness, source.tributary[k], hit))
        }
        // How many pressing nodes share each target node: the sliding cap below divides that node's mass among them,
        // so several fine nodes on one coarse edge cannot together over-stop it.
        var sharing: [Int: Int] = [:]
        if motion != nil {
            for item in hits { sharing[item.hit.edge.a, default: 0] += 1; sharing[item.hit.edge.b, default: 0] += 1 }
        }
        for (i, stiffness, length, rawHit) in hits {
            let node = sourcePosition[i]
            let relative = rawHit.distance / rawHit.length
            result.relativePenetration = max(result.relativePenetration, relative)
            // The overlap readings above and below stay the true overlap; only the push uses the part beyond the born
            // overlap. Without `born` this is the old code exactly.
            var hit = rawHit
            if let born {
                if born.fresh.contains(i) {
                    result.bornOverlap.append((leftToRight, i, rawHit.distance))
                    result.penetration = max(result.penetration, rawHit.distance)
                    continue
                }
                if let held = born.depth[i] {
                    let kept = min(held, rawHit.distance)
                    result.bornOverlap.append((leftToRight, i, kept))
                    guard rawHit.distance > kept else {
                        result.penetration = max(result.penetration, rawHit.distance)
                        continue
                    }
                    hit = Hit(edge: rawHit.edge, edgeIndex: rawHit.edgeIndex, fraction: rawHit.fraction, normal: rawHit.normal,
                              distance: rawHit.distance - kept, length: rawHit.length)
                }
            }
            var closure: Int?
            if let matching {
                let sourceNodes = leftToRight ? matching.leftNodes : matching.rightNodes
                let targetNodes = leftToRight ? matching.rightNodes : matching.leftNodes
                closure = matching.seams[SIMD3(sourceNodes[i], targetNodes[hit.edge.a], targetNodes[hit.edge.b])]
            }
            let load = closure == nil ? stiffnessScale * stiffness * hit.distance : 0
            let energy = 0.5 * load * hit.distance
            if sample {
                result.samples.append(ContactSample(leftToRight: leftToRight, node: i, edgeIndex: hit.edgeIndex,
                                                    relativePenetration: relative,
                                                    fraction: hit.fraction, load: load, energy: energy,
                                                    normal: hit.normal, closureSeam: closure))
            }
            if closure != nil { continue } // Omitted only by the legacy probe.
            if load > (result.location?.load ?? 0) {
                result.location = ContactLocation(position: node + rawHit.distance * hit.normal, load: load)
            }
            var push = load, force = load * hit.normal
            if let motion, load > 0 {
                let settings = motion.settings, a = hit.edge.a, b = hit.edge.b, f = hit.fraction
                let relative = motion.source.velocity[i] - ((1 - f) * motion.target.velocity[a] + f * motion.target.velocity[b])
                let sourceMass = motion.source.mass[i]
                // Effective mass of the edge point the reaction acts on: the reaction is split (1 − f, f) between the
                // edge's ends, so the point's velocity changes by ((1 − f)²/m_a + f²/m_b) per unit impulse. (An
                // average of the two masses let a held end make a free neighbour look as heavy as the held one.)
                let compliance = (1 - f) * (1 - f) * Double(sharing[a] ?? 1) / motion.target.mass[a]
                    + f * f * Double(sharing[b] ?? 1) / motion.target.mass[b]
                let targetMass = compliance > 0 ? 1 / compliance : .infinity
                let reduced = targetMass.isInfinite ? sourceMass : sourceMass * targetMass / (sourceMass + targetMass)
                let approach = -simd_dot(relative, hit.normal)   // > 0 while the node is still moving in
                var lost = 0.0
                // Held, gripped and fixed nodes count as 1e30 kg. When both sides are held, the damper has nothing to
                // act on (it would otherwise push with ~1e15 N/m), so it stays out; friction stays Coulomb- and shear-bound.
                if settings.damping > 0, approach > 0, reduced < Self.heldMass {
                    let critical = 2 * (stiffnessScale * stiffness * reduced).squareRoot()
                    let damper = min(settings.damping * critical * approach, Self.stickShare * reduced * approach / settings.dt)
                    push += damper
                    lost += damper * approach * settings.dt
                    // Booked with the sliding forces (AssemblySimulation.frictionStepLoss), so its work is counted.
                    let normalDamper = damper * hit.normal
                    result.friction.append(.init(leftSide: leftToRight, node: i, force: normalDamper))
                    result.friction.append(.init(leftSide: !leftToRight, node: a, force: -(1 - f) * normalDamper))
                    result.friction.append(.init(leftSide: !leftToRight, node: b, force: -f * normalDamper))
                }
                force = push * hit.normal
                if settings.friction > 0 {
                    let sliding = relative + approach * hit.normal
                    let speed = simd_length(sliding)
                    if speed > 0 {
                        let drag = min(ContactFriction.atSpeed(settings.friction, speed) * push,
                                       Self.stickShare * reduced * speed / settings.dt,
                                       0.5 * settings.shearLimit * length)
                        let tangential = -(drag / speed) * sliding
                        force += tangential
                        lost += drag * speed * settings.dt
                        result.friction.append(.init(leftSide: leftToRight, node: i, force: tangential))
                        result.friction.append(.init(leftSide: !leftToRight, node: a, force: -(1 - f) * tangential))
                        result.friction.append(.init(leftSide: !leftToRight, node: b, force: -f * tangential))
                        // The pressing node sits a depth d inside the other body, so the sliding force and its reaction
                        // on the edge are offset by d and would make a small spurious turning moment. A balancing couple
                        // of equal and opposite forces on the edge's two ends removes it, so angular momentum is kept.
                        let pa = targetPosition[a], pb = targetPosition[b], edge = pb - pa
                        let across = Point(-edge.y, edge.x)
                        let moment = planarCross(node - ((1 - f) * pa + f * pb), tangential)
                        let lever = planarCross(pa - pb, across)
                        if lever != 0 {
                            let couple = (-moment / lever) * across
                            targetForce[a] += couple
                            targetForce[b] -= couple
                            result.friction.append(.init(leftSide: !leftToRight, node: a, force: couple))
                            result.friction.append(.init(leftSide: !leftToRight, node: b, force: -couple))
                        }
                    }
                }
                if lost > 0 {
                    result.dissipated += lost
                    result.heat.append(ContactHeat(leftSide: leftToRight, node: i, energy: 0.5 * lost))
                    result.heat.append(ContactHeat(leftSide: !leftToRight, node: a, energy: 0.5 * (1 - f) * lost))
                    result.heat.append(ContactHeat(leftSide: !leftToRight, node: b, energy: 0.5 * f * lost))
                }
            }
            result.normalLoad += push
            sourceForce[i] += force
            targetForce[hit.edge.a] -= (1 - hit.fraction) * force
            targetForce[hit.edge.b] -= hit.fraction * force
            result.energy += energy
            result.penetration = max(result.penetration, rawHit.distance)
            if !exposed.isEmpty, exposed.contains(SIMD2(hit.edge.a, hit.edge.b)) {
                result.exposedFaceContact = true
            }
        }
    }

    static func contains(_ node: Point, within surface: ContactSurface, position: [Point]) -> Bool {
        var inside = false
        for edge in surface.edges {
            let a = position[edge.a], b = position[edge.b]
            if (a.y > node.y) != (b.y > node.y),
               node.x < a.x + (node.y - a.y) * (b.x - a.x) / (b.y - a.y) {
                inside.toggle()
            }
        }
        return inside
    }

    static func relativePenetration(_ left: ContactSurface, at lp: [Point], bounds lb: ContactBounds,
                                    _ right: ContactSurface, at rp: [Point], bounds rb: ContactBounds) -> Double {
        var maximum = 0.0
        for (source, positions, target, opposite, bounds) in [(left, lp, right, rp, rb), (right, rp, left, lp, lb)] {
            for (node, stiffness) in zip(source.nodes, source.stiffness) where stiffness > 0 && bounds.contains(positions[node]) {
                if let hit = boundaryHit(positions[node], target: target, position: opposite) {
                    maximum = max(maximum, hit.distance / hit.length)
                }
            }
        }
        return maximum
    }

    private static func boundaryHit(_ node: Point, target: ContactSurface, position: [Point]) -> Hit? {
        guard contains(node, within: target, position: position) else { return nil }
        var nearest: (edge: Edge, index: Int, fraction: Double, offset: Point, distanceSquared: Double, lengthSquared: Double)?
        for (index, edge) in target.edges.enumerated() {
            let a = position[edge.a]
            let b = position[edge.b]
            let tangent = b - a
            let delta = node - a
            let lengthSquared = simd_length_squared(tangent)
            let fraction = min(1, max(0, simd_dot(delta, tangent) / lengthSquared))
            let offset = delta - fraction * tangent
            let distanceSquared = simd_length_squared(offset)
            if distanceSquared < (nearest?.distanceSquared ?? .infinity) {
                nearest = (edge, index, fraction, offset, distanceSquared, lengthSquared)
            }
        }
        // One closest location per interior node. At an endpoint the force
        // acts along the node-to-vertex normal, and the full reaction goes there.
        guard let nearest, nearest.distanceSquared > 0 else { return nil }
        let distance = nearest.distanceSquared.squareRoot()
        return Hit(edge: nearest.edge, edgeIndex: nearest.index, fraction: nearest.fraction, normal: -nearest.offset / distance,
                   distance: distance, length: nearest.lengthSquared.squareRoot())
    }
}

extension BoundaryContact {
    static func clearance(_ edges: [Edge], at position: [Point], to otherEdges: [Edge], at otherPosition: [Point]) -> Double {
        func distanceSquared(_ point: Point, from origin: Point, along tangent: Point) -> Double {
            let delta = point - origin
            let fraction = min(1, max(0, simd_dot(delta, tangent) / simd_length_squared(tangent)))
            return simd_length_squared(delta - fraction * tangent)
        }

        var nearest = Double.infinity
        for first in edges {
            let a = position[first.a], b = position[first.b]
            let ab = b - a
            for second in otherEdges {
                let c = otherPosition[second.a], d = otherPosition[second.b]
                let cd = d - c
                let det = cross2D(ab, cd)
                if det != 0 {
                    let t = cross2D(c - a, cd) / det
                    let u = cross2D(c - a, ab) / det
                    if t >= 0 && t <= 1 && u >= 0 && u <= 1 { return 0 }
                }
                nearest = min(nearest, distanceSquared(a, from: c, along: cd), distanceSquared(b, from: c, along: cd),
                              distanceSquared(c, from: a, along: ab), distanceSquared(d, from: a, along: ab))
            }
        }
        return nearest.squareRoot()
    }
}

extension Body {
    package func boundaryClearance(to other: Body) -> Double {
        BoundaryContact.clearance(mesh.boundary, at: position, to: other.mesh.boundary, at: other.position)
    }
}
