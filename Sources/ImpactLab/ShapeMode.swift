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
            if part.support != first.support || Set(part.clampEdges) != Set(first.clampEdges) || part.grip != first.grip {
                return "\(first.name) and \(part.name) are held differently (support or grip). Make them the same first."
            }
        }
        return nil
    }

    /// One body that stops the merge, and each reason in plain words (IL-01).
    struct MergeBlocker: Identifiable {
        var id: UUID
        var name: String
        var reasons: [String]
        /// Part of the reason is a different material, which the dialog can fix by making the material the same.
        var materialDiffers: Bool
    }

    /// Every body that blocks the merge, compared with the first (primary) body. Empty when the picks are compatible.
    /// The compatibility rule itself is the same as `mergeProblem`; this only lists who and why.
    func mergeBlockers(_ parts: [AssemblyPart]) -> [MergeBlocker] {
        guard let first = parts.first, parts.count >= 2 else { return [] }
        var found: [MergeBlocker] = []
        for (index, part) in parts.enumerated() {
            var reasons: [String] = []
            var material = false
            if part.bondedLayer != nil { reasons.append("it has glued layers inside it") }
            if part.gasPocket != nil { reasons.append("it holds a gas pocket") }
            if index > 0 {
                if part.material != first.material || part.plasticity != first.plasticity {
                    reasons.append("its material is \(Self.materialName(part)), not \(Self.materialName(first))")
                    material = true
                }
                if part.velocity != first.velocity { reasons.append("it starts at a different speed") }
                if part.support != first.support || Set(part.clampEdges) != Set(first.clampEdges) || part.grip != first.grip {
                    reasons.append("it is held differently (support or grip)")
                }
            }
            if !reasons.isEmpty { found.append(MergeBlocker(id: part.id, name: part.name, reasons: reasons, materialDiffers: material)) }
        }
        return found
    }

    /// Takes the named bodies out of the picked set. The first remaining body becomes the primary one.
    func excludeFromMerge(_ ids: Set<UUID>) {
        let keep = selectedParts.subtracting(ids)
        let primary = selectedPart.flatMap { keep.contains($0) ? $0 : nil }
            ?? scene.parts.first { keep.contains($0.id) }?.id
        selectParts(keep, primary: primary)
    }

    /// Gives every picked body the material (and how it behaves) of `source`. Bodies keep their size, speed and name
    /// apart from the material word in the name. One undo step.
    func makePickedBodiesMatch(_ source: AssemblyPart) {
        let ids = selectedParts
        edit("Make Same Material") { scene in
            for index in scene.parts.indices where ids.contains(scene.parts[index].id) && scene.parts[index].id != source.id {
                var part = scene.parts[index]
                part.name = MaterialNaming.renamed(part.name, from: part.material.provenance, to: source.material.provenance)
                part.material = source.material
                part.plasticity = part.support == .fixed ? ImpactPlasticity(response: .elastic) : source.plasticity
                part.alignLayerFracture()
                scene.parts[index] = part
            }
        }
    }

    /// Gives every picked body one material from the Library. One undo step.
    func makePickedBodiesMatch(_ profile: MaterialProfile) {
        guard profile.isValid else { return }
        let ids = selectedParts
        edit("Make Same Material") { scene in
            for index in scene.parts.indices where ids.contains(scene.parts[index].id) {
                MaterialTarget.body.apply(profile, to: &scene.parts[index], elasticOnly: false)
            }
        }
    }

    /// What a merge of the picked bodies would make: the merged outline in the first body's frame and the notes
    /// to show before merging, or why it cannot be done. Changes nothing, so the Shape mode strip can show it live.
    struct MergePlan {
        var region: PolygonRegion
        var notes: [String]
    }

    func planMerge(_ parts: [AssemblyPart]) -> Result<MergePlan, MergeRefusal> {
        if let problem = mergeProblem(parts) { return .failure(MergeRefusal(problem)) }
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
                return .failure(MergeRefusal(String(format: "%@ is %.2f mm away from the rest, so they cannot become one piece. Move it until they touch or overlap.", part.name, gap.distance * 1000)))
            }
            var placed = region
            if gap.distance > 0 {
                placed = Self.shifted(region, by: gap.closingShift)
                notes.append(String(format: "closes a %.2f mm gap to %@", gap.distance * 1000, part.name))
            }
            let pieces = PolygonBoolean.join(merged, placed)
            guard pieces.count == 1 else {
                return .failure(MergeRefusal("\(part.name) only touches the rest at a corner, so they cannot become one piece. Slide it so a side touches or overlaps."))
            }
            merged = pieces[0]
        }
        if let issue = merged.validationIssues().first {
            return .failure(MergeRefusal("The merged shape could not be used: \(issue)"))
        }
        if parts.dropFirst().contains(where: { $0.fracture != first.fracture || $0.friction != first.friction }) {
            notes.append("keeps the cracking and friction settings of \(first.name)")
        }
        let removed = Set(parts.dropFirst().map(\.id))
        let lostLinks = scene.connections.filter { removed.contains($0.first) || removed.contains($0.second) }.count
        if lostLinks > 0 { notes.append("removes \(lostLinks) spring or link\(lostLinks == 1 ? "" : "s") attached to the merged pieces") }
        return .success(MergePlan(region: merged, notes: notes))
    }

    /// Merges the picked bodies into the primary one. Bodies a hair apart are slid into contact first (the Shape
    /// mode strip says so before the button is pressed). Undo restores every body. No pop-up on success.
    func mergeSelection() {
        let parts = mergeCandidates
        let plan: MergePlan
        switch planMerge(parts) {
        case .failure(let refusal):
            // A blocked merge explains itself in a small dialog with ways out; other refusals (a gap, a corner touch) stay messages.
            if !mergeBlockers(parts).isEmpty { showMergeBlocked = true } else { error = refusal.message }
            return
        case .success(let made): plan = made
        }
        let first = parts[0]
        let removed = parts.dropFirst().map(\.id)
        edit("Merge \(parts.count) Bodies") { scene in
            for id in removed { scene.removePart(id) }
            guard let current = scene.parts.first(where: { $0.id == first.id }) else { return }
            let reshaped = current.reshaped(to: plan.region)
            scene.replace(current, with: reshaped)
            let outline = reshaped.outline!.region
            scene.gauges?.removeAll { gauge in
                gauge.body == first.id && !outline.contains(gauge.materialLocation(in: reshaped))
            }
            if scene.gauges?.isEmpty == true { scene.gauges = nil }
        }
        selectParts([first.id], primary: first.id)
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
            .toggleStyle(.button).controlSize(.small).fixedSize()
            .disabled(!experiment.canEdit)
            .hoverHelp("Shape mode: click bodies of the same material to pick them, then merge them into one body. Drag a picked body to move the whole set. Shift-click a picked body to drop it.")
    }
}

/// What Shape mode has picked, what a merge would do, and the Merge button.
struct ShapeModeBar: View {
    let experiment: AssemblyExperiment

    var body: some View {
        let parts = experiment.mergeCandidates
        let plan: Result<AssemblyExperiment.MergePlan, MergeRefusal>? = parts.count < 2 ? nil : experiment.planMerge(parts)
        let problem: String? = if case .failure(let refusal) = plan { refusal.message } else { nil }
        let notes: [String] = if case .success(let made) = plan { made.notes } else { [] }
        VStack(alignment: .leading, spacing: 4) {
            Text(parts.count < 2 ? "Click the bodies you want to merge into one."
                 : "\(parts.count) bodies picked. The merged body keeps the name and settings of \(parts[0].name).")
                .font(.caption).fixedSize(horizontal: false, vertical: true)
            if let problem {
                Label(problem, systemImage: "info.circle").font(.caption).foregroundStyle(assemblyAmber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !notes.isEmpty {
                Text("Merging " + notes.joined(separator: "; ") + ".")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if problem != nil, !experiment.mergeBlockers(parts).isEmpty {
                Button("Fix what blocks the merge…", systemImage: "wrench.and.screwdriver") { experiment.showMergeBlocked = true }
                    .disabled(!experiment.canEdit)
                    .hoverHelp("Shows which bodies block the merge and why, and lets you leave them out or make the materials the same.")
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

struct MergeRefusal: Error {
    let message: String
    init(_ message: String) { self.message = message }
}


/// The dialog shown when a merge is blocked (IL-01, Joseph 2026-12-09): which bodies block it and why, then three ways
/// out. The compatibility rule itself is unchanged; this only makes it easy to meet. It re-reads the picks live, so it
/// updates (or closes) as the choices take effect.
struct MergeBlockedSheet: View {
    let experiment: AssemblyExperiment
    @Environment(\.dismiss) private var dismiss
    @State private var chosenSource: UUID?

    var body: some View {
        let parts = experiment.mergeCandidates
        let blockers = experiment.mergeBlockers(parts)
        let materialBlocked = blockers.contains { $0.materialDiffers }
        VStack(alignment: .leading, spacing: 10) {
            Text(blockers.isEmpty ? "Nothing blocks the merge now" : "These bodies block the merge").font(.headline)
            if blockers.isEmpty {
                Text("Close this and press Merge into one body.").font(.callout)
            } else {
                Text("Only bodies of the same material, starting speed and support merge into one piece.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ForEach(blockers) { blocker in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(blocker.name).font(.callout.weight(.semibold))
                        Text("Blocked because " + blocker.reasons.joined(separator: "; and ") + ".")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Divider()
                Button("A. Leave these bodies out of the merge", systemImage: "minus.circle") {
                    experiment.excludeFromMerge(Set(blockers.map(\.id)))
                    dismiss()
                }
                .disabled(parts.count - blockers.count < 2)
                .hoverHelp("Takes them out of the picked set. They stay in the scene where they are, so move them clear before you run.")
                if materialBlocked {
                    HStack {
                        Button("B. Make them all the material of", systemImage: "equal.circle") {
                            if let source = parts.first(where: { $0.id == (chosenSource ?? parts[0].id) }) {
                                experiment.makePickedBodiesMatch(source)
                            }
                        }
                        Picker("", selection: Binding(get: { chosenSource ?? parts[0].id }, set: { chosenSource = $0 })) {
                            ForEach(distinctMaterials(parts), id: \.id) { part in
                                Text(AssemblyExperiment.materialName(part)).tag(part.id)
                            }
                        }
                        .labelsHidden().fixedSize()
                    }
                    .hoverHelp("Copies one of the materials already in your picks onto all the picked bodies. Undo brings the old ones back.")
                    Menu("C. Make them all a material from the full list", systemImage: "list.bullet") {
                        ForEach(MaterialProfile.Group.allCases, id: \.self) { group in
                            Section(group.rawValue) {
                                ForEach(MaterialProfile.library.filter { $0.group == group }.sorted { $0.plainName < $1.plainName }) { profile in
                                    Button(profile.plainName) { experiment.makePickedBodiesMatch(profile) }
                                }
                            }
                        }
                    }
                    .fixedSize()
                    .hoverHelp("Pick any Library material for all the picked bodies. Undo brings the old ones back.")
                } else {
                    Text("Materials already match, so the other differences (speed, support, glued layers, gas pocket) need the bodies left out, or fixing in the body's own settings.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack { Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(16).frame(width: 440)
        .onChange(of: blockers.isEmpty) { _, empty in if empty { dismiss() } }
    }

    private func distinctMaterials(_ parts: [AssemblyPart]) -> [AssemblyPart] {
        var seen = Set<String>()
        return parts.filter { seen.insert(AssemblyExperiment.materialName($0)).inserted }
    }
}
