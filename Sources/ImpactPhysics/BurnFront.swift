import Foundation
import simd

/// Tracks a burn or reaction front across a 2D triangle mesh in material (undeformed) coordinates.
///
/// The unburned share of each triangle is computed by exact Sutherland-Hodgman clipping of the
/// material-space triangle against the front half-planes.
public struct BurnFront: Sendable {
    /// Propagation model for the burn front.
    public enum Mode: Sendable, Equatable {
        /// Front advances inward from each exposed edge at `speed` (m/s), perpendicular to the edge.
        case regression(speed: Double)
        /// Straight line starting at `origin` at `t = 0`, sweeping in `direction` at `speed` (m/s).
        case sweep(origin: SIMD2<Double>, direction: SIMD2<Double>, speed: Double)
    }

    private struct Triangle: Sendable {
        let a: SIMD2<Double>
        let b: SIMD2<Double>
        let c: SIMD2<Double>
        let area: Double
        let centroid: SIMD2<Double>
    }

    private struct ExposedEdge: Sendable {
        let point: SIMD2<Double>
        let inwardNormal: SIMD2<Double>
        let startTime: Double
    }

    private let triangles: [Triangle]
    private let mode: Mode
    private let sweepDirection: SIMD2<Double>
    private var exposed: [ExposedEdge] = []

    /// Creates a burn front over a 2D triangle mesh in material coordinates.
    ///
    /// - Parameters:
    ///   - triangles: Triangle corner coordinates (`[[SIMD2<Double>]]`, 3 points each).
    ///   - exposedEdges: Initial pairs of points on the mesh boundary exposed at `t = 0`.
    ///   - mode: Front propagation mode (`.regression` or `.sweep`).
    public init(
        triangles: [[SIMD2<Double>]],
        exposedEdges: [(SIMD2<Double>, SIMD2<Double>)] = [],
        mode: Mode
    ) {
        self.triangles = triangles.map { corners in
            precondition(corners.count == 3, "Each triangle must have exactly 3 corners")
            let a = corners[0]
            let b = corners[1]
            let c = corners[2]
            let area = 0.5 * abs((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x))
            let centroid = (a + b + c) / 3.0
            return Triangle(a: a, b: b, c: c, area: area, centroid: centroid)
        }
        self.mode = mode
        switch mode {
        case .regression:
            self.sweepDirection = .zero
        case .sweep(_, let direction, _):
            let len = simd_length(direction)
            self.sweepDirection = len > 0 ? direction / len : SIMD2<Double>(1, 0)
        }

        for edge in exposedEdges {
            expose(edge: edge, at: 0.0)
        }
    }

    /// Number of triangles in the mesh.
    public var triangleCount: Int { triangles.count }

    /// Original material-space area of `triangle`.
    public func originalArea(triangle index: Int) -> Double {
        triangles[index].area
    }

    /// Exposes a boundary edge to gas at `time`, starting its inward regression clock.
    public mutating func expose(edge: (SIMD2<Double>, SIMD2<Double>), at time: Double) {
        guard let normal = inwardNormal(for: edge) else { return }
        exposed.append(ExposedEdge(point: edge.0, inwardNormal: normal, startTime: time))
    }

    /// Share of `triangle`'s original area in `[0, 1]` not yet crossed by the front at `time`.
    public func remainingFraction(triangle index: Int, at time: Double) -> Double {
        let tri = triangles[index]
        guard tri.area > 0 else { return 0.0 }

        var polygon: [SIMD2<Double>] = [tri.a, tri.b, tri.c]

        switch mode {
        case .sweep(let origin, _, let speed):
            let threshold = simd_dot(origin, sweepDirection) + speed * time
            polygon = clip(polygon, normal: sweepDirection, threshold: threshold)
            if polygon.count < 3 { return 0.0 }

        case .regression(let speed):
            let effectiveSpeed = max(0.0, speed)
            for edge in exposed {
                guard time > edge.startTime else { continue }
                let distance = effectiveSpeed * (time - edge.startTime)
                let threshold = simd_dot(edge.point, edge.inwardNormal) + distance
                polygon = clip(polygon, normal: edge.inwardNormal, threshold: threshold)
                if polygon.count < 3 { return 0.0 }
            }
        }

        let remainingArea = polygonArea(polygon)
        let fraction = remainingArea / tri.area
        return min(1.0, max(0.0, fraction))
    }

    /// Determines the unit normal perpendicular to `edge` pointing into the mesh interior.
    private func inwardNormal(for edge: (SIMD2<Double>, SIMD2<Double>)) -> SIMD2<Double>? {
        let span = edge.1 - edge.0
        let length = simd_length(span)
        guard length > 0 else { return nil }
        let tangent = span / length
        let candidate = SIMD2<Double>(-tangent.y, tangent.x)
        let tolSq = (1e-10 * length) * (1e-10 * length)

        // First check if any triangle directly contains both endpoints of the edge.
        var directScore = 0.0
        var foundDirect = false
        for tri in triangles {
            let verts = (tri.a, tri.b, tri.c)
            let matchesA = simd_length_squared(verts.0 - edge.0) <= tolSq
                || simd_length_squared(verts.1 - edge.0) <= tolSq
                || simd_length_squared(verts.2 - edge.0) <= tolSq
            let matchesB = simd_length_squared(verts.0 - edge.1) <= tolSq
                || simd_length_squared(verts.1 - edge.1) <= tolSq
                || simd_length_squared(verts.2 - edge.1) <= tolSq
            if matchesA && matchesB {
                foundDirect = true
                directScore += tri.area * simd_dot(tri.centroid - edge.0, candidate)
            }
        }
        if foundDirect && directScore != 0 {
            return directScore > 0 ? candidate : -candidate
        }

        // Fallback for edges spanning multiple triangle edges: use the closest triangle
        // whose centroid projects onto the edge segment.
        var bestDist = Double.infinity
        var bestSignedOffset = 0.0
        for tri in triangles {
            let rel = tri.centroid - edge.0
            let proj = simd_dot(rel, tangent)
            if proj >= -1e-9 * length && proj <= length * (1.0 + 1e-9) {
                let signedOffset = simd_dot(rel, candidate)
                let dist = abs(signedOffset)
                if dist > 1e-12 * length && dist < bestDist {
                    bestDist = dist
                    bestSignedOffset = signedOffset
                }
            }
        }
        if bestDist.isFinite && bestSignedOffset != 0 {
            return bestSignedOffset > 0 ? candidate : -candidate
        }

        // Final fallback: area-weighted side of all triangles.
        var totalScore = 0.0
        for tri in triangles {
            totalScore += tri.area * simd_dot(tri.centroid - edge.0, candidate)
        }
        return totalScore >= 0 ? candidate : -candidate
    }

    /// Sutherland-Hodgman clip of a convex polygon against the half-plane `dot(p, normal) >= threshold`.
    private func clip(
        _ polygon: [SIMD2<Double>],
        normal: SIMD2<Double>,
        threshold: Double
    ) -> [SIMD2<Double>] {
        let count = polygon.count
        guard count >= 3 else { return [] }

        var distances = [Double]()
        distances.reserveCapacity(count)
        var allInside = true
        var anyStrictlyInside = false

        for p in polygon {
            let d = simd_dot(p, normal) - threshold
            distances.append(d)
            if d < 0 { allInside = false }
            if d > 0 { anyStrictlyInside = true }
        }

        if allInside { return polygon }
        if !anyStrictlyInside { return [] }

        var output = [SIMD2<Double>]()
        output.reserveCapacity(count + 1)

        var prev = polygon[count - 1]
        var prevD = distances[count - 1]

        for i in 0..<count {
            let curr = polygon[i]
            let currD = distances[i]
            let prevIn = prevD >= 0
            let currIn = currD >= 0

            if currIn {
                if !prevIn {
                    output.append(intersect(prev, curr, prevD, currD))
                }
                output.append(curr)
            } else if prevIn {
                output.append(intersect(prev, curr, prevD, currD))
            }

            prev = curr
            prevD = currD
        }

        return output
    }

    private func intersect(
        _ a: SIMD2<Double>,
        _ b: SIMD2<Double>,
        _ da: Double,
        _ db: Double
    ) -> SIMD2<Double> {
        let denom = da - db
        guard denom != 0 else { return a }
        let t = min(1.0, max(0.0, da / denom))
        return a + t * (b - a)
    }

    private func polygonArea(_ polygon: [SIMD2<Double>]) -> Double {
        let count = polygon.count
        guard count >= 3 else { return 0.0 }
        let origin = polygon[0]
        var twiceArea = 0.0
        for i in 1..<(count - 1) {
            let p1 = polygon[i] - origin
            let p2 = polygon[i + 1] - origin
            twiceArea += p1.x * p2.y - p1.y * p2.x
        }
        return 0.5 * abs(twiceArea)
    }
}
