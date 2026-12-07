import Foundation
import ImpactGeometry
import ImpactPhysics
import simd
import SwiftUI

// Shape mode (Joseph, 2026-12-07): pick bodies of the same material and merge them into one body, for example a
// vertical steel block and a sideways one into one L-shaped body. The merged outline is meshed as one piece, so it
// behaves as if cut from one block: there is no seam. Different materials stay separate bodies (glue, bonded
// layers and breakable links are the tools for those). Built on the Join tool (Clipper2 union, OutlineEditing).

@MainActor extension AssemblyExperiment {
    /// The bodies picked for a merge: the primary selection first (it keeps its name and settings), then the rest
    /// in drawing order.
    var mergeCandidates: [AssemblyPart] {
        guard let primary = selectedPart, let first = scene.parts.first(where: { $0.id == primary }) else { return [] }
        let others = scene.parts.filter { $0.id != primary && selectedParts.contains($0.id) }
        return [first] + others
    }

    /// Gaps up to this size (metres) between picked bodies are closed by sliding a body into contact: a quarter
    /// of the body's mesh edge, at most 2 mm. A gap that small is hand-placement slack, not a design choice.
    func mergeGapTolerance(for part: AssemblyPart) -> Double {
        let resolution = part.refinement ?? scene.resolution
        let edge = part.outline?.edgeLength(resolution: resolution)
            ?? BodyOutline.standardEdge / Double(resolution.rawValue)
        return min(0.25 * edge, 0.002)
    }

    static func materialName(_ part: AssemblyPart) -> String {
        part.material.provenance?.name ?? "typed-in numbers"
    }

    /// Why the picked bodies cannot be merged, in plain words, or nil when they can.
    func mergeProblem(_ parts: [AssemblyPart]) -> String? {
        guard let first = parts.first, parts.count >= 2 else { return "Pick at least two bodies to merge." }
        for part in parts where part.bondedLayer != nil {
            return "\(part.name) has glued layers inside it, so it cannot be merged yet. Remove the layers first."
        }
        for part in parts where part.gasPocket != nil {
            return "\(part.name) holds a gas pocket, which would lose its hole in a merge. Remove the pocket first."
        }
        for part in parts.dropFirst() {
            if part.material != first.material || part.plasticity != first.plasticity {
                let a = Self.materialName(first), b = Self.materialName(part)
                let names = a == b ? "\(first.name) and \(part.name) have different material settings" :
                    "\(first.name) is \(a) and \(part.name) is \(b)"
                return "\(names). Only bodies of the same material merge into one piece. To join different materials, glue them (a layered body) or connect them with a breakable link."
            }
            if part.velocity != first.velocity {
                return "\(first.name) and \(part.name) start at different speeds. Give them the same starting speed first."
            }
            if part.support != first.support || part.grip != first.grip {
                return "\(first.name) and \(part.name) are held differently (support or grip). Make them the same first."
            }
        }
        return nil
    }

    /// Merges the picked bodies into the primary one. Bodies a hair apart are slid into contact first, and the
    /// note says by how much. Undo restores every body.
    func mergeSelection() {
        let parts = mergeCandidates
        if let problem = mergeProblem(parts) { error = problem; return }
        let first = parts[0]
        let tolerance = mergeGapTolerance(for: first)
        var merged = first.region()
        var remaining = parts.dropFirst().map { ($0, region(of: $0, inFrameOf: first)) }
        var notes: [String] = []
        while !remaining.isEmpty {
            // Take the nearest remaining body next, so a chain A-B-C merges whatever order it was picked in.
            let gaps = remaining.map { Self.gap(between: $0.1, and: merged) }
            let next = gaps.indices.min { gaps[$0].distance < gaps[$1].distance }!
            let (part, region) = remaining.remove(at: next)
            let gap = gaps[next]
            if gap.distance > tolerance {
                error = String(format: "%@ is %.2f mm away from the rest, so they cannot become one piece. Move it until they touch or overlap, then merge.", part.name, gap.distance * 1000)
                return
            }
            var placed = region
            if gap.distance > 0 {
                placed = Self.shifted(region, by: gap.closingShift)
                notes.append(String(format: "closed a %.2f mm gap to %@", gap.distance * 1000, part.name))
            }
            let pieces = PolygonBoolean.join(merged, placed)
            guard pieces.count == 1 else {
                error = "\(part.name) only touches the rest at a corner, so they cannot become one piece. Slide it so a side touches or overlaps, then merge."
                return
            }
            merged = pieces[0]
        }
        if let issue = merged.validationIssues().first {
            error = "The merged shape could not be used: \(issue)"
            return
        }
        let differs = parts.dropFirst().filter { $0.fracture != first.fracture || $0.friction != first.friction }
        if !differs.isEmpty {
            notes.append("kept the cracking and friction settings of \(first.name)")
        }
        let removed = parts.dropFirst().map(\.id)
        let lostLinks = scene.connections.filter { link in
            removed.contains(link.first) || removed.contains(link.second)
        }.count
        if lostLinks > 0 { notes.append("removed \(lostLinks) spring or link\(lostLinks == 1 ? "" : "s") attached to the merged pieces") }
        edit("Merge \(parts.count) Bodies") { scene in
            for id in removed { scene.removePart(id) }
            guard let current = scene.parts.first(where: { $0.id == first.id }) else { return }
            let reshaped = current.reshaped(to: merged)
            scene.replace(current, with: reshaped)
            let outline = reshaped.outline!.region
            scene.gauges?.removeAll { gauge in
                gauge.body == first.id && !outline.contains(gauge.materialLocation(in: reshaped))
            }
            if scene.gauges?.isEmpty == true { scene.gauges = nil }
        }
        selectParts([first.id], primary: first.id)
        if !notes.isEmpty { error = "Merged into \(first.name); " + notes.joined(separator: "; ") + "." }
    }

    // MARK: Geometry helpers

    struct MergeGap {
        var distance: Double
        /// Moves the body region onto the other: from its closest point to the other's closest point.
        var closingShift: Point
    }

    /// Distance between two regions (0 when they touch or overlap) and the shift that closes it.
    static func gap(between body: PolygonRegion, and other: PolygonRegion) -> MergeGap {
        if PolygonBoolean.join(body, other).count == 1 { return MergeGap(distance: 0, closingShift: .zero) }
        var best = MergeGap(distance: .infinity, closingShift: .zero)
        func scan(_ from: [[Point]], _ to: [[Point]], sign: Double) {
            for ring in from {
                for p in ring {
                    for edges in to {
                        for i in edges.indices {
                            let q = closest(p, edges[i], edges[(i + 1) % edges.count])
                            let d = simd_length(q - p)
                            if d < best.distance { best = MergeGap(distance: d, closingShift: sign * (q - p)) }
                        }
                    }
                }
            }
        }
        scan(body.rings, other.rings, sign: 1)
        scan(other.rings, body.rings, sign: -1)
        return best
    }

    private static func closest(_ p: Point, _ a: Point, _ b: Point) -> Point {
        let ab = b - a
        let length = simd_length_squared(ab)
        guard length > 0 else { return a }
        let t = min(max(simd_dot(p - a, ab) / length, 0), 1)
        return a + t * ab
    }

    static func shifted(_ region: PolygonRegion, by shift: Point) -> PolygonRegion {
        PolygonRegion(outer: region.outer.map { $0 + shift }, holes: region.holes.map { $0.map { $0 + shift } })
    }
}

/// The Shape mode switch in the Components header.
struct ShapeModeToggle: View {
    @Bindable var experiment: AssemblyExperiment

    var body: some View {
        Toggle(isOn: $experiment.shapeMode) { Label("Shape mode", systemImage: "square.on.square.dashed") }
            .toggleStyle(.button).controlSize(.small)
            .disabled(!experiment.canEdit)
            .hoverHelp("Shape mode: click bodies of the same material to pick them, then merge them into one body. Drag a picked body to move the whole set. Shift-click a picked body to drop it.")
    }
}

/// What Shape mode has picked and the Merge button.
struct ShapeModeBar: View {
    let experiment: AssemblyExperiment

    var body: some View {
        let parts = experiment.mergeCandidates
        let problem = parts.count < 2 ? nil : experiment.mergeProblem(parts)
        VStack(alignment: .leading, spacing: 4) {
            Text(parts.count < 2 ? "Click the bodies you want to merge into one."
                 : "\(parts.count) bodies picked. The merged body keeps the name and settings of \(parts[0].name).")
                .font(.caption).fixedSize(horizontal: false, vertical: true)
            if let problem {
                Label(problem, systemImage: "info.circle").font(.caption).foregroundStyle(assemblyAmber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Merge into one body", systemImage: "plus.square.on.square") { experiment.mergeSelection() }
                .disabled(parts.count < 2 || problem != nil || !experiment.canEdit)
                .keyboardShortcut("m", modifiers: [.command, .shift])
                .hoverHelp("Makes one solid body from the picked pieces, as if cut from one block: there is no seam to break. For a weld or glue line that can fail, connect them with a breakable link instead. Pieces a hair apart are slid together first. Undo brings the pieces back.")
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
    }
}
