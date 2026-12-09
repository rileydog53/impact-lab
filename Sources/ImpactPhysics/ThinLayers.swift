import Foundation
import simd

/// The thinnest section of a body, measured on its real mesh (Astra review of the 40-plate stack, 2026-12-09).
///
/// A nominal edge length can misjudge a thin body: a 9 mm edge may belong to a triangle that is only 0.7 mm tall
/// across a 2 mm plate. So this looks at the mesh itself. From the middle of every boundary edge it measures straight
/// into the body, along the inward normal, to the facing surface (the local thickness), and counts how many element
/// rows the mesh has along that line: the thickness divided by the length-weighted average height of the triangles
/// the line crosses, height measured along the same line. One row of triangles spanning the plate gives 1; a
/// structured mesh with n rows gives n.
///
/// Reporting only. Nothing here changes a calculation.
public struct ThinSection: Sendable, Equatable {
    /// Local thickness across the thinnest part, m.
    public let thickness: Double
    /// Element rows through that thickness, measured along the line across it.
    public let rows: Double
    /// Length of the surface edge the line starts from, m. The contact overlap stop compares overlap with the edge
    /// length of the surface being pressed into, so this is what sets how deep an overlap can go here before the stop.
    public let faceEdge: Double
    /// Largest outer dimension of the body, m.
    public let extent: Double
    /// Where the line across the thinnest part starts, reference coordinates.
    public let at: Point

    /// The overlap the "more than 10% of a triangle edge" stop allows on this face, as a share of the thickness.
    public var stopOverlapShare: Double { 0.10 * faceEdge / thickness }

    /// The starting sandbox rule from the review: at least three rows wherever bending or uneven squeeze matters.
    /// A starting point, not an accuracy guarantee (the bend check in `ImpactCheck --thin-layers` shows the error).
    public static let minimumRows = 3.0
    /// A body counts as thin, so bending or squeeze across it matters, when it is at least this many times longer
    /// than it is thick.
    public static let slenderness = 4.0
    /// Overlap deeper than this share of a thin layer's thickness gets a warning (never a stop).
    public static let squeezeWarningShare = 0.10
}

extension Mesh {
    /// The thinnest section of a slender body (thickness at most 1/`ThinSection.slenderness` of its outer size),
    /// measured at `position` (default: the reference shape). Nil when the body is not slender anywhere.
    public func thinnestSection(position: [Point]? = nil) -> ThinSection? {
        let p = position ?? reference
        guard !boundary.isEmpty, p.count == reference.count else { return nil }
        var lower = Point(repeating: .infinity), upper = Point(repeating: -.infinity)
        for edge in boundary { lower = simd_min(lower, simd_min(p[edge.a], p[edge.b])); upper = simd_max(upper, simd_max(p[edge.a], p[edge.b])) }
        let extent = max(upper.x - lower.x, upper.y - lower.y)
        guard extent > 0 else { return nil }
        let reach = extent / ThinSection.slenderness

        // Each boundary edge's direction as it runs in its own triangle (counter-clockwise), so the material is on the
        // left and the inward normal is the edge turned a quarter left.
        var directed: [SIMD2<Int>: SIMD2<Int>] = [:]
        directed.reserveCapacity(elements.count * 3)
        for t in elements {
            for (u, v) in [(t.a, t.b), (t.b, t.c), (t.c, t.a)] { directed[SIMD2(min(u, v), max(u, v))] = SIMD2(u, v) }
        }
        var best: (thickness: Double, start: Point, normal: Point, edge: Double)?
        for edge in boundary {
            guard let run = directed[SIMD2(min(edge.a, edge.b), max(edge.a, edge.b))] else { continue }
            let a = p[run.x], b = p[run.y], along = b - a
            let length = simd_length(along)
            guard length > 0 else { continue }
            let normal = Point(-along.y, along.x) / length
            let start = 0.5 * (a + b)
            let far = start + reach * normal
            let boxLow = simd_min(start, far), boxHigh = simd_max(start, far)
            var nearest = Double.infinity
            for other in boundary {
                let c = p[other.a], d = p[other.b]
                if max(c.x, d.x) < boxLow.x || min(c.x, d.x) > boxHigh.x || max(c.y, d.y) < boxLow.y || min(c.y, d.y) > boxHigh.y { continue }
                if other.a == edge.a && other.b == edge.b || other.a == edge.b && other.b == edge.a { continue }
                // The facing surface: its outward side looks back at us (skips the edges beside a corner).
                let side = d - c
                guard simd_length(side) > 0 else { continue }
                let facing = simd_dot(Point(side.y, -side.x) / simd_length(side), normal)
                guard abs(facing) > 0.5 else { continue }
                // start + s·normal = c + u·side
                let det = normal.x * (-side.y) - normal.y * (-side.x)
                guard abs(det) > 1e-14 else { continue }
                let r = c - start
                let s = (r.x * (-side.y) - r.y * (-side.x)) / det
                let u = (normal.x * r.y - normal.y * r.x) / det
                if s > 1e-9 * extent, u >= -1e-9, u <= 1 + 1e-9 { nearest = min(nearest, s) }
            }
            guard nearest <= reach else { continue }
            if best == nil || nearest < best!.thickness { best = (nearest, start, normal, length) }
        }
        guard let best else { return nil }

        // Rows along the line across: Σℓ / Σ(ℓ / height) would weight thin triangles more; the length-weighted mean
        // height is what a row count means for a stack of rows (each row's triangles span it).
        var weighted = 0.0, total = 0.0
        let end = best.start + best.thickness * best.normal
        for t in elements {
            let v = [p[t.a], p[t.b], p[t.c]]
            guard let (enter, leave) = Self.clip(from: best.start, to: end, triangle: v) else { continue }
            let piece = (leave - enter) * best.thickness
            guard piece > 1e-12 * best.thickness else { continue }
            let heights = v.map { simd_dot($0, best.normal) }
            weighted += piece * (heights.max()! - heights.min()!)
            total += piece
        }
        guard total > 0, weighted > 0 else { return nil }
        let rows = best.thickness / (weighted / total)
        return ThinSection(thickness: best.thickness, rows: rows, faceEdge: best.edge, extent: extent, at: best.start)
    }

    /// The part of the segment from `a` to `b` inside a counter-clockwise triangle, as parameters 0...1.
    private static func clip(from a: Point, to b: Point, triangle v: [Point]) -> (Double, Double)? {
        var low = 0.0, high = 1.0
        let d = b - a
        for k in 0..<3 {
            let p = v[k], q = v[(k + 1) % 3], e = q - p
            // Inside: cross(e, x − p) ≥ 0.
            let start = e.x * (a.y - p.y) - e.y * (a.x - p.x)
            let rate = e.x * d.y - e.y * d.x
            if abs(rate) < 1e-300 {
                if start < 0 { return nil }
                continue
            }
            let s = -start / rate
            if rate > 0 { low = max(low, s) } else { high = min(high, s) }
            if low >= high { return nil }
        }
        return (low, high)
    }
}

extension AssemblySimulation {
    /// Plain-words warning, before a run, about thin bodies whose mesh is too coarse through the thickness, or whose
    /// overlap stop would only trip once a face had sunk a large share of the way through. Nil when nothing applies.
    /// Never blocks a run.
    public var thinLayerWarning: String? {
        var few: [(name: String, section: ThinSection)] = []
        var late: [(name: String, section: ThinSection)] = []
        for (i, section) in thinSections.enumerated() {
            guard let section else { continue }
            if section.rows < ThinSection.minimumRows - 0.25 { few.append((scene.parts[i].name, section)) }
            else if section.stopOverlapShare > 0.25 { late.append((scene.parts[i].name, section)) }
        }
        guard !few.isEmpty || !late.isEmpty else { return nil }
        func names(_ list: [(name: String, section: ThinSection)]) -> String {
            list.count <= 3 ? list.map(\.name).joined(separator: ", ") : "\(list[0].name) and \(list.count - 1) more"
        }
        var text = "Thin layers: "
        if let first = few.first {
            let rows = first.section.rows < 0.95 ? "less than one row" : String(format: "only about %.1f rows", first.section.rows)
            text += String(format: "%@ %@ %@ of triangles through %.3g mm (measured on the mesh). Too few rows make bending and uneven squeezing come out too stiff and smooth. ",
                           names(few), few.count == 1 ? "has" : "have", rows, first.section.thickness * 1000)
        }
        if let first = late.first {
            text += String(format: "%@: each face triangle is %.3g mm long across a %.3g mm layer, so a contact can sink %.0f%% of the way through before the overlap stop trips. Watch for squeeze warnings. ",
                           names(late), first.section.faceEdge * 1000, first.section.thickness * 1000, 100 * first.section.stopOverlapShare)
        }
        // Numbers from `ImpactCheck --thin-layers bend` (fixed-guided beam, plane-strain theory, 2026-12-09).
        return text + "In the project's bend check, a strip with 1 row came out about 3× too stiff, 3 rows about 40%, 6 rows about 10%, 12 rows about 3%. Not a limit: a finer mesh helps both."
    }
}
