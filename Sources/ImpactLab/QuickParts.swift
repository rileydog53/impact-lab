import Foundation
import ImpactPhysics
import SwiftUI

struct QuickPart: Identifiable, Hashable {
    let id: String
    let name: String
    let detail: String
    let geometry: WorkshopGeometry
    let size: Point?
    let materialID: String

    var icon: String { geometry.icon }

    static let all: [QuickPart] = [
        QuickPart(id: "steel-plate", name: "Steel plate",
                  detail: "100 × 10 mm, structural steel", geometry: .plate,
                  size: Point(0.100, 0.010), materialID: "structural-steel-a36"),
        QuickPart(id: "thick-steel-block", name: "Thick steel block",
                  detail: "60 × 50 mm, structural steel", geometry: .block,
                  size: Point(0.060, 0.050), materialID: "structural-steel-a36"),
        QuickPart(id: "steel-ball", name: "Steel ball",
                  detail: "10 mm across, structural steel", geometry: .round,
                  size: Point(0.010, 0.010), materialID: "structural-steel-a36"),
        QuickPart(id: "copper-sheet", name: "Copper sheet",
                  detail: "100 × 3 mm, soft copper", geometry: .plate,
                  size: Point(0.100, 0.003), materialID: "copper-c11000-annealed"),
        QuickPart(id: "aluminium-plate", name: "Aluminium plate",
                  detail: "100 × 6 mm, 6061-T6 aluminium", geometry: .plate,
                  size: Point(0.100, 0.006), materialID: "aluminum-6061-t6"),
        QuickPart(id: "glass-pane", name: "Glass pane",
                  detail: "100 × 5 mm, window glass", geometry: .plate,
                  size: Point(0.100, 0.005), materialID: "soda-lime-glass"),
        QuickPart(id: "concrete-block", name: "Concrete block",
                  detail: "100 × 60 mm, concrete", geometry: .block,
                  size: Point(0.100, 0.060), materialID: "concrete-normal"),
        QuickPart(id: "rubber-pad", name: "Rubber pad",
                  detail: "60 × 10 mm, natural rubber", geometry: .plate,
                  size: Point(0.060, 0.010), materialID: "natural-rubber"),
        QuickPart(id: "lab-bench", name: "Lab bench",
                  detail: "400 × 30 mm, fixed steel support", geometry: .bench,
                  size: nil, materialID: "structural-steel-a36"),
        QuickPart(id: "titanium-ball", name: "Titanium ball",
                  detail: "10 mm across, Ti-6Al-4V titanium", geometry: .round,
                  size: Point(0.010, 0.010), materialID: "titanium-ti6al4v-annealed")
    ]

    func makePart(number: Int) -> AssemblyPart {
        var part = geometry.makePart(number: number)
        part.name = "\(name) \(number)"
        if let size { part.size = size }
        return part
    }
}

@MainActor extension AssemblyExperiment {
    @discardableResult func insertQuickPart(_ quick: QuickPart, at world: Point? = nil) -> UUID? {
        guard canEdit, scene.parts.count < AssemblyScene.maximumParts,
              let profile = MaterialProfile.library.first(where: { $0.id == quick.materialID }),
              profile.isValid else { return nil }

        let usedNames = Set(scene.parts.map(\.name))
        var number = 1
        while usedNames.contains("\(quick.name) \(number)") {
            number += 1
        }

        var part = quick.makePart(number: number)
        if let world {
            part.center = snapped(world)
        } else if quick.geometry == .bench {
            part.center = benchPoint(for: part.size)
        } else {
            part.center = insertionPoint(for: part.size)
        }

        let elasticOnly = MaterialTarget.body.requiresElastic(in: part)
        // The material is applied before the body is added, so the insert is one undo step.
        profile.apply(to: &part, elasticOnly: elasticOnly)
        part.fracture = nil  // the workshop's default aluminium start, replaced by this material's own
        RealMaterialDefaults.startCracking(&part, profile: profile)
        let id = part.id
        edit("Add Body") { $0.parts.append(part) }
        guard scene.parts.contains(where: { $0.id == id }) else { return nil }

        select(id)
        return id
    }
}

struct QuickPartsMenu: View {
    let experiment: AssemblyExperiment

    var body: some View {
        Menu("Quick parts") {
            ForEach(QuickPart.all) { quick in
                Button {
                    experiment.insertQuickPart(quick)
                } label: {
                    Label(quick.name, systemImage: quick.icon)
                }
                .help(quick.detail)
            }
        }
        .disabled(!experiment.canEdit || experiment.scene.parts.count >= AssemblyScene.maximumParts)
    }
}
