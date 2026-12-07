import simd

/// An original wall side belongs to a triangle, not to the node IDs it used at birth.
struct PocketBoundary: Sendable {
    private struct Side: Sendable {
        let element, a, b: Int  // element ID and its two oriented local corner indices
    }
    struct Invalid: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }
    private let sides: [Side]
    private var ownerElement = 0
    private var componentCount = 0
    private var portIndex: Int?
    private var fixedPort: (Point, Point)?
    private(set) var nodes: [Int]
    private(set) var materialSides: [Edge]
    private(set) var outlet: Edge?
    private let orientation: Double

    init(loop: [Int], mesh: Mesh, orientation: Double) throws {
        self.orientation = orientation
        nodes = loop
        materialSides = loop.indices.map { Edge(loop[$0], loop[($0 + 1) % loop.count]) }
        var next = [Int: Int]()
        for i in loop.indices { next[loop[i]] = loop[(i + 1) % loop.count] }
        var byStart = [Int: Side]()
        for (e, triangle) in mesh.elements.enumerated() {
            for a in 0..<3 {
                let b = (a + 1) % 3
                if next[triangle.nodes[a]] == triangle.nodes[b] {
                    byStart[triangle.nodes[a]] = Side(element: e, a: a, b: b)
                }
            }
        }
        sides = loop.compactMap { byStart[$0] }
        guard sides.count == loop.count else { throw Invalid("could not bind each oriented hole side to a triangle") }
    }

    /// A strict majority of original material area defines the surviving body.
    /// Failure can only partition components, so a later majority must descend from the earlier one.
    private mutating func owner(_ mesh: Mesh, pieces: [Int], count: Int) throws -> Int {
        if componentCount != count {
            var areas = [Int: Double]()
            var total = 0.0
            for (e, piece) in pieces.enumerated() {
                let area = mesh.elements[e].area
                areas[piece, default: 0] += area
                total += area
            }
            guard let majority = areas.first(where: { $0.value > total * 0.5 }),
                  let seed = pieces.firstIndex(of: majority.key) else {
                throw Invalid("no connected component owns a majority of the original body area")
            }
            ownerElement = seed
            componentCount = count
        }
        return pieces[ownerElement]
    }

    /// One supported open volume: a single straight removable side, its two endpoints fixed.
    /// Its replacement is a stationary outlet section, which contributes area but no wall traction.
    mutating func resolve(mesh: Mesh, pieces: [Int]?, count: Int, previous: [Point], position: [Point],
                          breached: Bool, permitsPort: Bool) throws {
        let label = try pieces.map { try owner(mesh, pieces: $0, count: count) }
        var ring = [Int]()
        var ends = [Int]()
        var missing: Int?
        for (i, side) in sides.enumerated() {
            if let pieces, pieces[side.element] != label {
                guard missing == nil else { throw Invalid("multiple removed wall sides have no defined outlet section") }
                missing = i
            }
            let corners = mesh.elements[side.element].nodes
            ring.append(corners[side.a])
            ends.append(corners[side.b])
        }
        if let i = missing {
            guard count == 2, breached, permitsPort, portIndex == nil || portIndex == i else {
                throw Invalid("a detached wall has no supported stationary outlet")
            }
            let left = ends[(i + ring.count - 1) % ring.count], right = ring[(i + 1) % ring.count]
            let port = fixedPort ?? (previous[ring[i]], previous[ends[i]])
            guard previous[left] == port.0, previous[right] == port.1,
                  position[left] == port.0, position[right] == port.1 else {
                throw Invalid("the outlet endpoints moved; its swept volume is undefined")
            }
            // A prescribed slide-out wall may uncover this section. Do not assume a
            // separated cover hovering over the mouth leaves the full section open.
            let axis = port.1 - port.0
            let length2 = simd_length_squared(axis)
            var low = Double.infinity, high = -Double.infinity
            guard let pieces else { throw Invalid("the outlet has no component labels") }
            for (e, piece) in pieces.enumerated() where piece != label {
                for node in [mesh.elements[e].a, mesh.elements[e].b, mesh.elements[e].c] {
                    let projection = simd_dot(position[node] - port.0, axis)
                    low = min(low, projection)
                    high = max(high, projection)
                    if orientation * cross2D(axis, position[node] - port.0) > 0 {
                        throw Invalid("the removed wall is on the cavity side of the outlet plane")
                    }
                }
            }
            guard high <= 0 || low >= length2 else { throw Invalid("the removed wall still overlaps the outlet") }
            portIndex = i
            fixedPort = port
            ring[i] = left
            ends[i] = right
            outlet = Edge(left, right)
        } else if breached {
            throw Invalid("the through-crack has no defined outlet section")
        }
        // Cohesive insertion can give one material point two IDs at identical
        // coordinates. Each side keeps its own force endpoint even on that step.
        for i in ring.indices where position[ends[i]] != position[ring[(i + 1) % ring.count]] {
            throw Invalid("wall sides no longer meet at material corner \(i)")
        }
        try validate(ring, position: position)
        materialSides = ring.indices.compactMap { $0 == missing ? nil : Edge(ring[$0], ends[$0]) }
        nodes = ring
    }

    /// The original wall sides on the current mesh, each as (start, end) node IDs resolved through its owning triangle,
    /// in loop order. Used by the gas flow model, which needs no outlet: it only asks whether the ring still closes.
    func currentSides(_ mesh: Mesh) -> [(start: Int, end: Int)] {
        sides.map { side in
            let corners = mesh.elements[side.element].nodes
            return (corners[side.a], corners[side.b])
        }
    }

    /// Whether consecutive original wall sides still meet (same node or same place). False once a crack has opened
    /// the wall at one of its corners, whether or not that crack reaches the outside.
    static func ringCloses(_ sides: [(start: Int, end: Int)], position: [Point]) -> Bool {
        for i in sides.indices {
            let a = sides[i].end, b = sides[(i + 1) % sides.count].start
            if a != b && position[a] != position[b] { return false }
        }
        return true
    }

    static func signedArea(_ ring: [Int], _ x: [Point]) -> Double {
        let origin = x[ring[0]]
        return 0.5 * ring.indices.reduce(0.0) { sum, i in
            sum + cross2D(x[ring[i]] - origin, x[ring[(i + 1) % ring.count]] - origin)
        }
    }

    func validate(_ ring: [Int], position x: [Point]) throws {
        guard Set(ring).count == ring.count else { throw Invalid("the wall revisits a node") }
        for i in ring.indices {
            let a = x[ring[i]], b = x[ring[(i + 1) % ring.count]], c = x[ring[(i + 2) % ring.count]]
            guard a.x.isFinite, a.y.isFinite, a != b else { throw Invalid("a wall side collapsed or became non-finite") }
            if Self.side(a, b, c) == 0, simd_dot(b - a, c - b) < 0 { throw Invalid("adjacent wall sides overlap") }
            for j in ring.indices where j > i + 1 && (i != 0 || j != ring.count - 1) {
                let u = x[ring[j]], v = x[ring[(j + 1) % ring.count]]
                if max(a.x, b.x) < min(u.x, v.x) || max(u.x, v.x) < min(a.x, b.x)
                    || max(a.y, b.y) < min(u.y, v.y) || max(u.y, v.y) < min(a.y, b.y) { continue }
                if Self.side(a, b, u) * Self.side(a, b, v) <= 0 && Self.side(u, v, a) * Self.side(u, v, b) <= 0 {
                    throw Invalid("nonadjacent wall sides \(i) and \(j) intersect or touch")
                }
            }
        }
        let area = Self.signedArea(ring, x)
        guard area.isFinite, orientation * area > 0 else { throw Invalid("the wall lost its oriented area") }
    }

    /// Treat an uncertain determinant sign as contact when segment bounds overlap.
    private static func side(_ a: Point, _ b: Point, _ c: Point) -> Int {
        let u = b - a, v = c - a
        let p = u.x * v.y, q = u.y * v.x
        if abs(p - q) <= 8 * Double.ulpOfOne * (abs(p) + abs(q)) { return 0 }
        return p > q ? 1 : -1
    }
}
