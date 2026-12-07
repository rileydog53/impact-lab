import Foundation
import simd

/// Averaged-stress cracking (experimental, off by default; scene switch `AssemblyScene.averagedCracking`).
///
/// The default rule opens a crack face when the stress at that face alone reaches the strength, so a smaller triangle
/// sees a sharper stress peak and cracks sooner and more often: the piece count follows the mesh. With this switch on,
/// a face opens when the stress *averaged over a fixed physical distance* reaches the strength. The averaging is the
/// stress-based nonlocal method of Giry, Dufour and Mazars (2011, Int. J. Solids Struct. 48:3431, eqs. 7, 9-12 and
/// section 2.4.3; supplied PDF):
///
///     σ̄(x) = Σ_s φ(x, s) A_s σ(s) / Σ_s φ(x, s) A_s,       φ = exp(−(2‖x − s‖ / (l_c ρ))²)
///
/// where ρ is the radius, in the direction x − s, of an ellipse at s whose semi-axes along s's principal stress
/// directions are |σ_i(s)| / f_t, capped at 1 (eq. 10) and floored at √A_s / l_c (section 2.4.3). A point under no
/// stress (a crack flank, a free edge in the normal direction) therefore passes almost nothing to its neighbours. With
/// semi-axes a_i this is φ = exp(−4 (c₁²/a₁² + c₂²/a₂²) / l_c²), with c_i the components of x − s along s's principal
/// directions.
///
/// Differences from the paper, said plainly:
/// - Giry et al. average the equivalent strain of a continuum damage model. Impact Lab cracks by inserting cohesive faces,
///   so here the stress tensor itself is averaged and the averaged traction on a face is compared with the strength.
/// - The weights use the stress of the current step, not the previous converged step (explicit dynamics, tiny steps).
/// - Neighbours are only those reached from the element through faces that are still joined, staying within
///   1.5 l_c (the paper's 1% cut-off, section 2.4.1), so nothing is averaged across a crack or into a loose piece.
/// - Two rules of this app's own, not in the paper, because a cohesive model opens whole faces rather than letting damage
///   grow smoothly: in one step no two faces closer than `spacing` × l_c open together (the harder-pulled one wins), and a
///   face may open only where one of its ends is on the outer edge or on an existing crack (an isolated interior face
///   cannot separate anything in this mesh). Without them a whole l_c-wide patch reached the strength at once and shattered.
/// - The paper's l_c is a material length "correlated with aggregate size" and has no granite value. Here l_c is set to
///   the critical distance of the Theory of Critical Distances, L = (1/π)(K_IC/σ_t)² (D. Taylor 2007, *The Theory of
///   Critical Distances*, Elsevier; Taylor 2008, Eng. Fract. Mech. 75:1696), computed from the body's own crack
///   strength σ_t and fracture energy G through K_IC² = E G / (1 − ν²) (plane strain, the same conversion the examples
///   use to get G from K_IC). Matching the paper's l_c to Taylor's L is this app's choice, not a published result.
package enum AveragedCracking {
    /// Set by `AssemblySimulation` from the scene, like `DuctileDamage.softeningOff`.
    package nonisolated(unsafe) static var on = false
    /// Check-only multiplier on the length, for sensitivity rows. Always 1 in the app.
    package nonisolated(unsafe) static var lengthFactor = 1.0
    /// Fewest l_c between two faces that open in the same step (see `MaterialFracture.insert`). Check-only to change.
    package nonisolated(unsafe) static var spacing = 1.0

    /// l_c (m): Taylor's critical distance from strength (Pa), fracture energy (J/m²), Young's modulus (Pa), Poisson's ratio.
    package static func length(strength: Double, energy: Double, young: Double, poisson: Double) -> Double {
        lengthFactor * young * energy / ((1 - poisson * poisson) * Double.pi * strength * strength)
    }
}

/// Neighbour lists for averaged-stress cracking, built from the mesh's current connectivity (rebuilt after every split).
struct StressAveraging: Sendable {
    let length: Double
    let nodeCount: Int
    /// Row start per element (count + 1 entries) into `neighbours` and `offsets`.
    private let start: [Int32]
    private let neighbours: [Int32]
    /// Reference-shape offset x − s from neighbour s to the row's element x.
    private let offsets: [Point]
    /// Transpose: for element s, the elements whose rows contain s.
    private let reverseStart: [Int32]
    private let reverse: [Int32]
    private let area: [Double]
    /// Floor on a semi-axis: √A / l_c (Giry et al. section 2.4.3).
    private let floor: [Double]

    init(mesh: Mesh, length: Double) {
        self.length = length
        nodeCount = mesh.reference.count
        let elements = mesh.elements
        let count = elements.count
        let centres = elements.map { (mesh.reference[$0.a] + mesh.reference[$0.b] + mesh.reference[$0.c]) / 3 }
        var byEdge: [SIMD2<Int>: Int32] = [:]
        byEdge.reserveCapacity(2 * count)
        var adjacent = [[Int32]](repeating: [], count: count)
        for (i, e) in elements.enumerated() {
            for (p, q) in [(e.a, e.b), (e.b, e.c), (e.c, e.a)] {
                let key = SIMD2(min(p, q), max(p, q))
                if let other = byEdge.removeValue(forKey: key) {
                    adjacent[i].append(other); adjacent[Int(other)].append(Int32(i))
                } else {
                    byEdge[key] = Int32(i)
                }
            }
        }
        let radiusSquared = 2.25 * length * length
        var start: [Int32] = [0], neighbours: [Int32] = [], offsets: [Point] = []
        neighbours.reserveCapacity(count * 64); offsets.reserveCapacity(count * 64)
        var stamp = [Int32](repeating: -1, count: count)
        var queue: [Int32] = []
        var incoming = [Int32](repeating: 0, count: count)
        for i in 0..<count {
            queue.removeAll(keepingCapacity: true)
            queue.append(Int32(i)); stamp[i] = Int32(i)
            var head = 0
            while head < queue.count {
                let k = Int(queue[head]); head += 1
                neighbours.append(Int32(k)); offsets.append(centres[i] - centres[k]); incoming[k] += 1
                for m in adjacent[k] where stamp[Int(m)] != Int32(i) {
                    stamp[Int(m)] = Int32(i)
                    if simd_distance_squared(centres[i], centres[Int(m)]) < radiusSquared { queue.append(m) }
                }
            }
            start.append(Int32(neighbours.count))
        }
        var reverseStart = [Int32](repeating: 0, count: count + 1)
        for k in 0..<count { reverseStart[k + 1] = reverseStart[k] + incoming[k] }
        var fill = Array(reverseStart.dropLast())
        var reverse = [Int32](repeating: 0, count: neighbours.count)
        for i in 0..<count {
            for n in Int(start[i])..<Int(start[i + 1]) {
                let s = Int(neighbours[n])
                reverse[Int(fill[s])] = Int32(i); fill[s] += 1
            }
        }
        self.start = start
        self.neighbours = neighbours
        self.offsets = offsets
        self.reverseStart = reverseStart
        self.reverse = reverse
        area = elements.map(\.area)
        floor = elements.map { min(1, $0.area.squareRoot() / length) }
    }

    /// The principal frame and ellipse of every element for one step: k_i = 4 / (a_i l_c)².
    struct Frame {
        let axis: [Point]
        let k1, k2: [Double]
        /// Elements whose average can reach the strength: those with a neighbour that reaches it on its own (an average
        /// never exceeds the largest value it averages, in the Frobenius norm that bounds every traction).
        let candidate: [Bool]
    }

    /// nil when no element reaches the strength on its own, so no average can.
    func frame(_ piola: [ElementPiola], strength: Double) -> Frame? {
        let count = piola.count
        let strengthSquared = strength * strength
        var candidate = [Bool](repeating: false, count: count)
        var any = false
        for s in 0..<count where simd_length_squared(piola[s].x) + simd_length_squared(piola[s].y) >= strengthSquared * (1 - 1e-12) {
            any = true
            for n in Int(reverseStart[s])..<Int(reverseStart[s + 1]) { candidate[Int(reverse[n])] = true }
        }
        guard any else { return nil }
        var axis = [Point](repeating: Point(1, 0), count: count)
        var k1 = [Double](repeating: 0, count: count), k2 = [Double](repeating: 0, count: count)
        let scale = 4 / (length * length)
        for s in 0..<count {
            let p = piola[s]
            let sxx = p.x.x, syy = p.y.y, sxy = 0.5 * (p.x.y + p.y.x)
            let mean = 0.5 * (sxx + syy), half = 0.5 * (sxx - syy)
            let radius = (half * half + sxy * sxy).squareRoot()
            let angle = 0.5 * atan2(2 * sxy, sxx - syy)
            axis[s] = Point(cos(angle), sin(angle))
            let a1 = min(1, max(floor[s], abs(mean + radius) / strength))
            let a2 = min(1, max(floor[s], abs(mean - radius) / strength))
            k1[s] = scale / (a1 * a1); k2[s] = scale / (a2 * a2)
        }
        return Frame(axis: axis, k1: k1, k2: k2, candidate: candidate)
    }

    /// Averaged first Piola stress of element x.
    func average(_ x: Int, _ piola: [ElementPiola], _ frame: Frame) -> ElementPiola {
        var sx = Point.zero, sy = Point.zero, total = 0.0
        for n in Int(start[x])..<Int(start[x + 1]) {
            let s = Int(neighbours[n])
            let d = offsets[n]
            let u = frame.axis[s]
            let c1 = d.x * u.x + d.y * u.y, c2 = d.y * u.x - d.x * u.y
            let exponent = frame.k1[s] * c1 * c1 + frame.k2[s] * c2 * c2
            guard exponent < 30 else { continue }
            let w = exp(-exponent) * area[s]
            sx += w * piola[s].x; sy += w * piola[s].y; total += w
        }
        return ElementPiola(sx / total, sy / total)
    }

    /// Mean number of neighbours per element (for reports).
    var meanNeighbours: Double { Double(neighbours.count) / Double(max(1, start.count - 1)) }
}
