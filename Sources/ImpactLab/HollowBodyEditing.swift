import Foundation
import ImpactGeometry
import ImpactPhysics
import SwiftUI
import simd

// Hollow-body editing (IL-07, Joseph 2026-12-09). A hollow body is an outline with one hole. Instead of moving every
// outline point by hand, the inside and outside sizes and the wall thickness can be typed, and a body with too many
// points can be thinned out. Every change is an ordinary undoable outline edit and has to stay a valid shape.

/// Pure geometry for hollow outlines, kept apart from the app so it can be checked headlessly.
enum HollowGeometry {
    static let minimumInside = 0.001

    static func bounds(_ ring: [GeoPoint]) -> (low: GeoPoint, high: GeoPoint) {
        var low = ring[0], high = ring[0]
        for p in ring { low = pointwiseMin(low, p); high = pointwiseMax(high, p) }
        return (low, high)
    }

    static func size(_ ring: [GeoPoint]) -> GeoPoint {
        let (low, high) = bounds(ring)
        return high - low
    }

    static func centre(_ ring: [GeoPoint]) -> GeoPoint {
        let (low, high) = bounds(ring)
        return (low + high) / 2
    }

    private static func scaled(_ p: GeoPoint, about pivot: GeoPoint, _ fx: Double, _ fy: Double) -> GeoPoint {
        let x: Double = pivot.x + (p.x - pivot.x) * fx
        let y: Double = pivot.y + (p.y - pivot.y) * fy
        return GeoPoint(x, y)
    }

    /// `ring` stretched about `pivot` so its box is `newSize` wide and high (nil keeps that direction).
    static func resized(_ ring: [GeoPoint], to newSize: GeoPoint, about pivot: GeoPoint) -> [GeoPoint] {
        let old = size(ring)
        let fx = old.x > 0 ? newSize.x / old.x : 1
        let fy = old.y > 0 ? newSize.y / old.y : 1
        return ring.map { scaled($0, about: pivot, fx, fy) }
    }

    /// The smallest gap, along either axis, between the inside box and the outside box: the thinnest wall in a box-like part.
    static func thinnestWall(_ region: PolygonRegion) -> Double? {
        guard region.holes.count == 1 else { return nil }
        let o = bounds(region.outer), h = bounds(region.holes[0])
        return min(h.low.x - o.low.x, o.high.x - h.high.x, h.low.y - o.low.y, o.high.y - h.high.y)
    }

    /// New outside size. With `keepWall` the inside grows or shrinks by the same amount, so the walls stay as thick as they were;
    /// otherwise the inside scales with the outside.
    static func resizedOutside(_ region: PolygonRegion, to newSize: GeoPoint, keepWall: Bool) -> PolygonRegion {
        let pivot = centre(region.outer)
        let oldOuter = size(region.outer)
        var result = region
        result.outer = resized(region.outer, to: newSize, about: pivot)
        result.holes = region.holes.map { hole in
            if keepWall {
                let inside = size(hole)
                let grown = GeoPoint(max(minimumInside, inside.x + newSize.x - oldOuter.x),
                                     max(minimumInside, inside.y + newSize.y - oldOuter.y))
                return resized(hole, to: grown, about: centre(hole))
            }
            let fx = oldOuter.x > 0 ? newSize.x / oldOuter.x : 1
            let fy = oldOuter.y > 0 ? newSize.y / oldOuter.y : 1
            return hole.map { scaled($0, about: pivot, fx, fy) }
        }
        return result
    }

    /// Inside box resized about its own centre. `hole` picks the hole.
    static func resizedInside(_ region: PolygonRegion, hole: Int, to newSize: GeoPoint) -> PolygonRegion {
        var result = region
        result.holes[hole] = resized(region.holes[hole], to: newSize, about: centre(region.holes[hole]))
        return result
    }

    /// Walls of one thickness all round: the inside box is the outside box shrunk by `wall` on every side, centred in it.
    static func withWall(_ region: PolygonRegion, wall: Double) -> PolygonRegion {
        let outer = size(region.outer)
        let inside = GeoPoint(max(minimumInside, outer.x - 2 * wall), max(minimumInside, outer.y - 2 * wall))
        var result = resizedInside(region, hole: 0, to: inside)
        let shift = centre(region.outer) - centre(result.holes[0])
        result.holes[0] = result.holes[0].map { $0 + shift }
        return result
    }

    // MARK: Simplify

    private static func distance(_ p: GeoPoint, from a: GeoPoint, to b: GeoPoint) -> Double {
        let ab = b - a
        let length2 = simd_dot(ab, ab)
        if length2 == 0 { return simd_distance(p, a) }
        let t = max(0, min(1, simd_dot(p - a, ab) / length2))
        return simd_distance(p, a + ab * t)
    }

    /// Douglas–Peucker on an open polyline: keeps both ends, drops points closer than `tolerance` to the line between kept ones.
    private static func thin(_ points: [GeoPoint], tolerance: Double) -> [GeoPoint] {
        guard points.count > 2 else { return points }
        var far = 0
        var worst = -1.0
        for i in 1..<(points.count - 1) {
            let d = distance(points[i], from: points[0], to: points[points.count - 1])
            if d > worst { worst = d; far = i }
        }
        guard worst > tolerance else { return [points[0], points[points.count - 1]] }
        let left = thin(Array(points[0...far]), tolerance: tolerance)
        let right = thin(Array(points[far...]), tolerance: tolerance)
        return Array(left.dropLast()) + right
    }

    /// A closed ring with fewer points. No kept point moves, and no dropped point was more than `tolerance` from the new edge.
    /// Never fewer than three points.
    static func simplified(_ ring: [GeoPoint], tolerance: Double) -> [GeoPoint] {
        guard ring.count > 3, tolerance > 0 else { return ring }
        var far = 1
        var best = -1.0
        for i in 1..<ring.count {
            let d = simd_distance(ring[i], ring[0])
            if d > best { best = d; far = i }
        }
        let first = thin(Array(ring[0...far]), tolerance: tolerance)
        let second = thin(Array(ring[far...]) + [ring[0]], tolerance: tolerance)
        let result = Array(first.dropLast()) + Array(second.dropLast())
        return result.count >= 3 ? result : ring
    }

    static func simplified(_ region: PolygonRegion, tolerance: Double) -> PolygonRegion {
        var result = region
        result.outer = simplified(region.outer, tolerance: tolerance)
        result.holes = region.holes.map { simplified($0, tolerance: tolerance) }
        return result
    }

    static func pointCount(_ region: PolygonRegion) -> Int { region.rings.reduce(0) { $0 + $1.count } }
}

@MainActor extension AssemblyExperiment {
    private func outlineRegion(_ id: UUID) -> (AssemblyPart, PolygonRegion)? {
        guard canEdit, let part = scene.parts.first(where: { $0.id == id }), part.shape == .outline,
              let region = part.outline?.region else { return nil }
        return (part, region)
    }

    func setInsideSize(_ id: UUID, width: Double? = nil, height: Double? = nil, hole: Int = 0) {
        guard let (_, region) = outlineRegion(id), region.holes.indices.contains(hole) else { return }
        let old = HollowGeometry.size(region.holes[hole])
        let new = GeoPoint(width ?? old.x, height ?? old.y)
        guard new.x >= HollowGeometry.minimumInside, new.y >= HollowGeometry.minimumInside else {
            error = "The inside has to be at least 1 mm across."
            return
        }
        reshape(id, to: HollowGeometry.resizedInside(region, hole: hole, to: new), action: "Resize Inside")
    }

    func setOutsideSize(_ id: UUID, width: Double? = nil, height: Double? = nil, keepWall: Bool) {
        guard let (_, region) = outlineRegion(id) else { return }
        let old = HollowGeometry.size(region.outer)
        let new = GeoPoint(width ?? old.x, height ?? old.y)
        reshape(id, to: HollowGeometry.resizedOutside(region, to: new, keepWall: keepWall), action: "Resize Outside")
    }

    func setWallThickness(_ id: UUID, wall: Double) {
        guard let (_, region) = outlineRegion(id), region.holes.count == 1 else { return }
        let outer = HollowGeometry.size(region.outer)
        guard wall > 0, 2 * wall <= min(outer.x, outer.y) - HollowGeometry.minimumInside else {
            error = "That wall is too thick: the inside would be smaller than 1 mm. The thickest wall that fits is \(String(format: "%.3g", (min(outer.x, outer.y) - HollowGeometry.minimumInside) / 2 * 1000)) mm."
            return
        }
        reshape(id, to: HollowGeometry.withWall(region, wall: wall), action: "Set Wall Thickness")
    }

    /// Points before and after thinning the outline by `tolerance`, without changing anything.
    func simplificationPreview(_ id: UUID, tolerance: Double) -> (before: Int, after: Int)? {
        guard let part = scene.parts.first(where: { $0.id == id }), part.shape == .outline,
              let region = part.outline?.region else { return nil }
        return (HollowGeometry.pointCount(region), HollowGeometry.pointCount(HollowGeometry.simplified(region, tolerance: tolerance)))
    }

    func simplifyOutline(_ id: UUID, tolerance: Double) {
        guard let (_, region) = outlineRegion(id) else { return }
        let thinner = HollowGeometry.simplified(region, tolerance: tolerance)
        guard HollowGeometry.pointCount(thinner) < HollowGeometry.pointCount(region) else {
            error = "There are no points to remove at that tolerance. Try a larger distance."
            return
        }
        reshape(id, to: thinner, action: "Simplify Outline")
    }
}

/// The inspector block for a body with a hole in it. Plain words; the technical names sit in the tooltips.
struct HollowBodyControls: View {
    let experiment: AssemblyExperiment
    let part: AssemblyPart
    @State private var keepWall = true
    @State private var tolerance = 0.0005

    var body: some View {
        if let outline = part.outline {
            let region = outline.region
            VStack(alignment: .leading, spacing: 7) {
                if region.holes.count == 1 {
                    let outside = HollowGeometry.size(region.outer)
                    let inside = HollowGeometry.size(region.holes[0])
                    Text("Hollow body: outside and inside sizes").font(.subheadline.weight(.semibold))
                    HStack(alignment: .top, spacing: 8) {
                        AssemblyNumberField(label: "Outside width (mm)", value: outside.x, range: 0.004...2, scale: 1000, enabled: experiment.canEdit) {
                            experiment.setOutsideSize(part.id, width: $0, keepWall: keepWall)
                        }
                        AssemblyNumberField(label: "Outside height (mm)", value: outside.y, range: 0.004...2, scale: 1000, enabled: experiment.canEdit) {
                            experiment.setOutsideSize(part.id, height: $0, keepWall: keepWall)
                        }
                    }
                    Toggle("Keep the walls as thick when resizing the outside", isOn: $keepWall).toggleStyle(.checkbox)
                        .hoverHelp("On: making the outside bigger makes the inside bigger by the same amount. Off: the inside is stretched by the same proportion as the outside.")
                    HStack(alignment: .top, spacing: 8) {
                        AssemblyNumberField(label: "Inside width (mm)", value: inside.x, range: 0.001...2, scale: 1000, enabled: experiment.canEdit) {
                            experiment.setInsideSize(part.id, width: $0)
                        }
                        AssemblyNumberField(label: "Inside height (mm)", value: inside.y, range: 0.001...2, scale: 1000, enabled: experiment.canEdit) {
                            experiment.setInsideSize(part.id, height: $0)
                        }
                    }
                    if let wall = HollowGeometry.thinnestWall(region) {
                        AssemblyNumberField(label: "Wall thickness (mm, all round)", value: max(0.0005, wall), range: 0.0005...1, scale: 1000, enabled: experiment.canEdit) {
                            experiment.setWallThickness(part.id, wall: $0)
                        }
                        if wall <= 0 {
                            Label("The inside touches or crosses the outside. Make the inside smaller.", systemImage: "exclamationmark.triangle")
                                .font(.caption).foregroundStyle(assemblyAmber)
                        }
                    }
                    Text("The inside box is resized about its own centre; the walls can end up uneven if the hole was off-centre. Setting the wall thickness centres the hole. For odd shapes the boxes are the shape's bounding boxes.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                let count = HollowGeometry.pointCount(region)
                let preview = experiment.simplificationPreview(part.id, tolerance: tolerance)
                HStack(alignment: .top, spacing: 8) {
                    AssemblyNumberField(label: "Smooth away detail smaller than (mm)", value: tolerance, range: 0.0001...0.01, scale: 1000, enabled: experiment.canEdit) { tolerance = $0 }
                    Button("Use fewer points") { experiment.simplifyOutline(part.id, tolerance: tolerance) }
                        .controlSize(.small).disabled(!experiment.canEdit || (preview?.after ?? count) >= count)
                }
                Text("Now \(count) points. At this setting: \(preview?.after ?? count). No point is moved; points that sit within that distance of a straight line between their neighbours are dropped, and the change is refused if it would make the outline cross itself. Undo restores them.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 4)
        }
    }
}
