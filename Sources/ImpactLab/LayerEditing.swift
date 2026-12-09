import Foundation
import ImpactGeometry
import ImpactPhysics
import SwiftUI

// Layered-body editing (IL-11, Joseph 2026-12-09). A block with glued layers is stored as a first material plus up to two
// more with the "glue line" positions between them. That is awkward to edit, so this file reads it as an ordered list of
// layers (thickness, material, bending and crack settings) and offers add, delete, reorder and resize on that list. The
// stored form does not change, so every saved scene still loads and runs the same. The limit of three layers is the
// solver's existing limit, not new.

struct LayerSlice {
    /// Share of the block's width, 0 to 1. The shares add up to 1.
    var thickness: Double
    var material: ImpactPhysics.Material
    var plasticity: ImpactPlasticity
    var fracture: MaterialFractureSettings?

    var name: String { material.provenance?.name ?? "typed-in numbers" }
}

enum LayerStack {
    static let minimum = AssemblyPart.BondedLayer.minimumFraction
    static let maximumLayers = 3

    /// The layers left to right. A body without glued layers is one layer.
    static func slices(_ part: AssemblyPart) -> [LayerSlice] {
        guard let layer = part.bondedLayer else {
            return [LayerSlice(thickness: 1, material: part.material, plasticity: part.plasticity, fracture: part.fracture)]
        }
        var result = [
            LayerSlice(thickness: layer.interfaceFraction, material: part.material, plasticity: part.plasticity, fracture: part.fracture),
            LayerSlice(thickness: (layer.third?.interfaceFraction ?? 1) - layer.interfaceFraction, material: layer.material,
                       plasticity: layer.plasticity ?? ImpactPlasticity(response: .elastic), fracture: layer.fracture),
        ]
        if let third = layer.third {
            result.append(LayerSlice(thickness: 1 - third.interfaceFraction, material: third.material,
                                     plasticity: third.plasticity ?? ImpactPlasticity(response: .elastic), fracture: third.fracture))
        }
        return result
    }

    /// `part` with its layers replaced by `slices`. Glue-line settings stay with their position (first line, second line); a
    /// new line gets the usual starting numbers when the body can crack. One layer left means no glued layers.
    static func applying(_ slices: [LayerSlice], to part: AssemblyPart) -> AssemblyPart {
        guard let first = slices.first else { return part }
        var result = part
        let oldBonds: [MaterialFractureSettings?] = part.bondedLayer.map { [$0.bond] + ($0.third.map { [$0.bond] } ?? []) } ?? []
        let cracks = part.fracture != nil
        let pattern = part.fracture?.meshPattern
        result.material = first.material
        result.plasticity = first.plasticity
        if cracks {
            var settings = first.fracture ?? AssemblyPart.defaultLayerFracture(for: first.material) ?? part.fracture
            settings?.meshPattern = pattern
            result.fracture = settings
        }
        guard slices.count > 1 else {
            result.bondedLayer = nil
            return result
        }
        func elasticOrNil(_ p: ImpactPlasticity) -> ImpactPlasticity? { p.response == .elastoplastic ? p : nil }
        var layer = AssemblyPart.BondedLayer()
        layer.interfaceFraction = slices[0].thickness
        layer.material = slices[1].material
        layer.plasticity = elasticOrNil(slices[1].plasticity)
        layer.fracture = slices[1].fracture
        layer.bond = oldBonds.indices.contains(0) ? oldBonds[0] : nil
        if slices.count > 2 {
            var third = AssemblyPart.BondedLayer.ThirdLayer(interfaceFraction: slices[0].thickness + slices[1].thickness,
                                                            material: slices[2].material)
            third.plasticity = elasticOrNil(slices[2].plasticity)
            third.fracture = slices[2].fracture
            third.bond = oldBonds.indices.contains(1) ? oldBonds[1] : nil
            layer.third = third
        }
        result.bondedLayer = layer
        result.alignLayerFracture(fillMissing: cracks)
        return result
    }

    /// Swaps layer `index` with its neighbour; thickness and settings travel with the layer.
    static func moved(_ slices: [LayerSlice], _ index: Int, by step: Int) -> [LayerSlice]? {
        let other = index + step
        guard slices.indices.contains(index), slices.indices.contains(other) else { return nil }
        var result = slices
        result.swapAt(index, other)
        return result
    }

    /// Removes a layer; its thickness goes to the layer beside it. Nil when it is the only layer.
    static func deleted(_ slices: [LayerSlice], _ index: Int) -> [LayerSlice]? {
        guard slices.count > 1, slices.indices.contains(index) else { return nil }
        var result = slices
        let gone = result.remove(at: index)
        result[max(0, index - 1)].thickness += gone.thickness
        return result
    }

    /// A new layer right of `index`, taking half of that layer's thickness. Nil when there are already three layers or the layer
    /// is too thin to split.
    static func inserted(_ slices: [LayerSlice], after index: Int, material: ImpactPhysics.Material,
                         plasticity: ImpactPlasticity?) -> [LayerSlice]? {
        guard slices.count < maximumLayers, slices.indices.contains(index), slices[index].thickness >= 2 * minimum - 1e-12 else { return nil }
        var result = slices
        let half = slices[index].thickness / 2
        result[index].thickness = half
        result.insert(LayerSlice(thickness: half, material: material, plasticity: plasticity ?? ImpactPlasticity(response: .elastic), fracture: nil),
                      at: index + 1)
        return result
    }

    /// Layer `index` made `thickness` thick (clamped so every layer keeps at least the minimum). The difference comes from, or goes to,
    /// the layer on its right first, then the others.
    static func resized(_ slices: [LayerSlice], _ index: Int, to thickness: Double) -> [LayerSlice]? {
        guard slices.count > 1, slices.indices.contains(index) else { return nil }
        var result = slices
        let order = Array((index + 1)..<slices.count) + Array((0..<index).reversed())
        let room = order.reduce(0.0) { $0 + max(0, slices[$1].thickness - minimum) }
        let target = max(minimum, min(slices[index].thickness + room, thickness))
        var change = target - slices[index].thickness
        result[index].thickness = target
        for j in order where abs(change) > 1e-12 {
            let take = change > 0 ? min(change, max(0, result[j].thickness - minimum)) : change
            result[j].thickness -= take
            change -= take
        }
        return result
    }
}

@MainActor extension AssemblyExperiment {
    private func layeredBlock(_ id: UUID) -> AssemblyPart? {
        guard canEdit, let part = scene.parts.first(where: { $0.id == id }) else { return nil }
        guard part.shape == .block, part.notch == nil else {
            error = "Glued layers are for plain blocks. \(part.name) is \(part.shape == .block ? "notched" : "not a block"): remove the notch, or use a block."
            return nil
        }
        return part
    }

    private func changeLayers(_ id: UUID, _ action: String, failure: String, _ change: ([LayerSlice]) -> [LayerSlice]?) {
        guard let part = layeredBlock(id) else { return }
        guard let slices = change(LayerStack.slices(part)) else { error = failure; return }
        updatePart(id, action: action) { $0 = LayerStack.applying(slices, to: $0) }
    }

    func moveLayer(_ id: UUID, _ index: Int, by step: Int) {
        changeLayers(id, "Move Layer", failure: "That layer is already at the end.") { LayerStack.moved($0, index, by: step) }
    }

    func deleteLayer(_ id: UUID, _ index: Int) {
        changeLayers(id, "Delete Layer", failure: "A block needs at least one layer. Delete the block instead.") { LayerStack.deleted($0, index) }
    }

    func addLayer(_ id: UUID, after index: Int) {
        let count = layeredBlock(id).map { LayerStack.slices($0).count } ?? 0
        let profile = count < 2 ? RealMaterialDefaults.secondLayer : RealMaterialDefaults.thirdLayer
        changeLayers(id, "Add Layer",
                     failure: count >= LayerStack.maximumLayers
                        ? "A block holds up to three layers at the moment (a limit of the calculation, not of the editor)."
                        : "That layer is too thin to split. Make it at least 20% of the width first.") {
            LayerStack.inserted($0, after: index, material: profile.material, plasticity: RealMaterialDefaults.plasticity(of: profile))
        }
    }

    func resizeLayer(_ id: UUID, _ index: Int, to thickness: Double) {
        changeLayers(id, "Resize Layer", failure: "There is only one layer; its thickness is the whole block.") { LayerStack.resized($0, index, to: thickness) }
    }

    /// Turns a glued-layer block into one editable outline body per layer, each keeping its material, bending and crack settings,
    /// the block's speed, support and position. The first layer keeps the block's name and identity. The glue between layers is
    /// NOT carried over: the pieces touch and can slide or separate, so link them (or use Shape mode) before relying on them.
    func convertLayersToOutlines(_ id: UUID) {
        guard canEdit, let part = scene.parts.first(where: { $0.id == id }), part.bondedLayer != nil else { return }
        let slices = LayerStack.slices(part)
        guard scene.parts.count - 1 + slices.count <= AssemblyScene.maximumParts else {
            error = "That would exceed \(AssemblyScene.maximumParts) bodies."
            return
        }
        var pieces: [AssemblyPart] = []
        var left = -part.size.x / 2
        for (k, slice) in slices.enumerated() {
            let width = slice.thickness * part.size.x
            let region = PolygonRegion(outer: Shapes.rectangle(width: width, height: part.size.y, center: GeoPoint(left + width / 2, 0)))
            left += width
            var piece = part.reshaped(to: region)
            piece.id = k == 0 ? part.id : UUID()
            piece.name = "\(part.name) layer \(k + 1)"
            piece.material = slice.material
            piece.plasticity = slice.plasticity
            if part.fracture != nil {
                var settings = slice.fracture ?? AssemblyPart.defaultLayerFracture(for: slice.material) ?? part.fracture
                settings?.meshPattern = nil
                piece.fracture = settings
            } else {
                piece.fracture = nil
            }
            pieces.append(piece)
        }
        edit("Convert Layers to Outline Bodies") { scene in
            guard let current = scene.parts.first(where: { $0.id == part.id }) else { return }
            scene.replace(current, with: pieces[0])
            let region = pieces[0].outline!.region
            scene.gauges?.removeAll { $0.body == part.id && !region.contains($0.materialLocation(in: pieces[0])) }
            if scene.gauges?.isEmpty == true { scene.gauges = nil }
            scene.parts.append(contentsOf: pieces.dropFirst())
        }
        selectParts(Set(pieces.map(\.id)), primary: part.id)
        error = "\(part.name) is now \(pieces.count) outline bodies, one per layer, each keeping its material. The glue between them is not carried over: they touch but are not stuck together."
    }
}

/// The layer list shown above the glued-layer settings.
struct LayerListControls: View {
    let experiment: AssemblyExperiment
    let part: AssemblyPart

    var body: some View {
        let slices = LayerStack.slices(part)
        let editable = experiment.canEdit && part.shape == .block && part.notch == nil
        VStack(alignment: .leading, spacing: 5) {
            Text("Layers, left to right").font(.subheadline.weight(.semibold))
            ForEach(Array(slices.enumerated()), id: \.offset) { index, slice in
                HStack(spacing: 5) {
                    Text("\(index + 1)").font(.caption.monospacedDigit()).frame(width: 14)
                    Text(slice.name).font(.caption).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 2)
                    if slices.count > 1 {
                        AssemblyNumberField(label: "Layer \(index + 1) thickness (% of width)", value: slice.thickness,
                                            range: LayerStack.minimum...(1 - LayerStack.minimum), scale: 100, enabled: editable) {
                            experiment.resizeLayer(part.id, index, to: $0)
                        }.frame(width: 120)
                    }
                    Button("Move left", systemImage: "arrow.left") { experiment.moveLayer(part.id, index, by: -1) }
                        .disabled(!editable || index == 0).hoverHelp("Move this layer one place to the left; its thickness and settings go with it.")
                    Button("Move right", systemImage: "arrow.right") { experiment.moveLayer(part.id, index, by: 1) }
                        .disabled(!editable || index == slices.count - 1).hoverHelp("Move this layer one place to the right.")
                    Button("Add a layer to the right", systemImage: "plus.square") { experiment.addLayer(part.id, after: index) }
                        .disabled(!editable || slices.count >= LayerStack.maximumLayers).hoverHelp("Split this layer in two and put a new layer in the right half. Up to three layers fit in a block at the moment.")
                    Button("Delete layer", systemImage: "trash") { experiment.deleteLayer(part.id, index) }
                        .disabled(!editable || slices.count < 2).hoverHelp("Remove this layer; its width goes to the layer beside it.")
                }
                .labelStyle(.iconOnly).buttonStyle(.borderless).controlSize(.small)
            }
            if part.bondedLayer != nil {
                Button("Turn each layer into its own outline body", systemImage: "pentagon") { experiment.convertLayersToOutlines(part.id) }
                    .controlSize(.small).disabled(!editable)
                    .hoverHelp("Makes one editable outline body per layer, each keeping its material and settings. The glue between layers is not carried over, so the pieces only touch.")
            }
            Text("Each glue line keeps its crack settings when layers move. The materials and crack numbers of each layer are set below.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 4)
    }
}
