import Foundation
import simd

/// Nonlocal damage averaging (Dec 2026, research/mesh-regularization/REPORT.md step 3.2; switch and radius in
/// `DuctileDamage.nonlocalRadius`). Each element's damage increment for a step is replaced by the weighted mean of
/// the increments of its neighbours within a fixed radius ℓ:
///
///     ΔD̄_i = Σ_j w_ij A_j ΔD_j / Σ_j w_ij A_j,      w_ij = (1 − r_ij² / ℓ²)²  for r_ij < ℓ
///
/// (the "bell" weight of Bažant and Jirásek 2002, J. Eng. Mech. 128(11):1119, averaging the damage driver as in
/// Pijaudier-Cabot and Bažant 1987, J. Eng. Mech. 113(10):1512). r is measured between triangle centres in the
/// unstrained shape. Neighbours are the elements of the same material that can be reached from element i through
/// faces that are still joined, without leaving the radius: once a crack face is inserted the two sides no longer
/// share nodes, so damage does not leak across a crack or into a loose piece. Increments are never negative, so damage
/// never goes down; a field that is the same everywhere is left unchanged.
package struct NonlocalDamage: Sendable {
    package let radius: Double
    let nodeCount: Int
    /// Row start per element (count + 1 entries) into `neighbours` and `weights`.
    let start: [Int32]
    let neighbours: [Int32]
    /// Normalized weights: each row sums to 1.
    let weights: [Double]
    /// Elements that take part (those whose material can tear), in order.
    package let members: [Int32]

    /// `region[i]` groups elements that average together (same material); a negative value leaves element i out.
    package init(mesh: Mesh, radius: Double, region: (Int) -> Int) {
        self.radius = radius
        nodeCount = mesh.reference.count
        let elements = mesh.elements
        let count = elements.count
        let centres = elements.map { (mesh.reference[$0.a] + mesh.reference[$0.b] + mesh.reference[$0.c]) / 3 }
        // Elements sharing a face (both of its nodes) in the current connectivity.
        var byEdge: [SIMD2<Int>: [Int32]] = [:]
        byEdge.reserveCapacity(2 * count)
        for (i, e) in elements.enumerated() {
            for (p, q) in [(e.a, e.b), (e.b, e.c), (e.c, e.a)] {
                byEdge[SIMD2(min(p, q), max(p, q)), default: []].append(Int32(i))
            }
        }
        var adjacent = [[Int32]](repeating: [], count: count)
        for (_, list) in byEdge where list.count > 1 {
            for a in list { for b in list where b != a { adjacent[Int(a)].append(b) } }
        }
        for i in adjacent.indices { adjacent[i].sort() }
        let groups = (0..<count).map(region)
        var start: [Int32] = [0], neighbours: [Int32] = [], weights: [Double] = []
        var stamp = [Int32](repeating: -1, count: count)
        var queue: [Int32] = []
        let squared = radius * radius
        for i in 0..<count {
            defer { start.append(Int32(neighbours.count)) }
            guard groups[i] >= 0 else { continue }
            queue.removeAll(keepingCapacity: true)
            queue.append(Int32(i)); stamp[i] = Int32(i)
            var head = 0
            let rowStart = neighbours.count
            var total = 0.0
            while head < queue.count {
                let k = Int(queue[head]); head += 1
                let r2 = simd_distance_squared(centres[i], centres[k])
                let s = 1 - r2 / squared
                let w = s * s * elements[k].area
                neighbours.append(Int32(k)); weights.append(w); total += w
                for m in adjacent[k] where stamp[Int(m)] != Int32(i) && groups[Int(m)] == groups[i] {
                    stamp[Int(m)] = Int32(i)
                    if simd_distance_squared(centres[i], centres[Int(m)]) < squared { queue.append(m) }
                }
            }
            for n in rowStart..<weights.count { weights[n] /= total }
        }
        self.start = start
        self.neighbours = neighbours
        self.weights = weights
        members = (0..<count).filter { groups[$0] >= 0 }.map { Int32($0) }
    }

    /// Averaged value for element i (the element's own value when it is left out).
    @inline(__always) package func average(_ i: Int, _ values: [Double]) -> Double {
        let a = Int(start[i]), b = Int(start[i + 1])
        guard b > a else { return values[i] }
        var sum = 0.0
        for n in a..<b { sum += weights[n] * values[Int(neighbours[n])] }
        return sum
    }
}

extension ElementHistory {
    /// Replace this step's local damage increments by their nonlocal average (`NonlocalDamage`). Runs after every
    /// element of the body has been updated. Does nothing when the radius is 0 or no element of the body can tear,
    /// so results are then unchanged to the bit.
    mutating func averageDamage(mesh: Mesh) {
        let radius = DuctileDamage.nonlocalRadius
        guard radius > 0, !thermal.isEmpty, thermal.count == mesh.elements.count else { return }
        // Only elements whose material can tear ever change their damage, so a plain comparison finds a step with none.
        var any = false
        for i in thermal.indices where thermalNext[i].damage != thermal[i].damage { any = true; break }
        guard any else { return }
        if nonlocal == nil || nonlocal!.nodeCount != mesh.reference.count || nonlocal!.radius != radius
            || nonlocal!.start.count != mesh.elements.count + 1 {
            let tears = (0..<thermal.count).map { self.model(for: $0)?.softening?.ductile != nil }
            let elementModel = self.elementModel
            nonlocal = NonlocalDamage(mesh: mesh, radius: radius) { i in
                guard tears[i] else { return -1 }
                return elementModel.map { Int($0[i]) } ?? 0
            }
        }
        let averaging = nonlocal!
        var increments = [Double](repeating: 0, count: thermal.count)
        for k in averaging.members { let i = Int(k); increments[i] = thermalNext[i].damage - thermal[i].damage }
        for k in averaging.members {
            let i = Int(k)
            let old = thermal[i].damage
            // Check-only gates (tried 2026-12-06, see the trial note): 1, an element gains damage only in a step in which
            // its own Johnson-Cook increment is positive; 2, only while its own stress is not strong compression.
            switch DuctileDamage.nonlocalGate {
            case 1: if !(increments[i] > 0) { thermalNext[i].damage = old; continue }
            case 2: if !(thermalNext[i].triaxiality > DuctileDamage.triaxialityCutoff) { thermalNext[i].damage = old; continue }
            default: break
            }
            let new = old + max(0, averaging.average(i, increments))
            // Onset for damage softening: the stress the element carried when the averaged damage first reached 1.
            if old < 1 && new >= 1 && !DuctileDamage.softeningOff { thermalNext[i].onsetStress = thermalNext[i].stress }
            thermalNext[i].damage = new
        }
    }
}
