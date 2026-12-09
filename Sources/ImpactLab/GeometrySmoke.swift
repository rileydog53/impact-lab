import Foundation
import ImpactGeometry
import ImpactPhysics
import simd

/// App-model checks and screenshot poses for the geometry editor (`--geometry-smoke REPORT`,
/// `--geometry-pose NAME`). They drive the same AssemblyExperiment methods the buttons and canvas call.
@MainActor enum GeometrySmoke {
    static func run(_ experiment: AssemblyExperiment) -> [String] {
        var checks: [String] = []
        func check(_ name: String, _ ok: Bool) { checks.append("\(name)=\(ok)") }
        experiment.error = nil
        try? experiment.load(AssemblyScene(), title: "Geometry smoke")
        let dropPoint = Point(0.217, 0.143)
        for outline in [true, false] {
            let id = outline ? experiment.insertOutline(.plate, at: dropPoint) : experiment.insert(.block, at: dropPoint)
            experiment.undo()
            let removed = experiment.scene.parts.isEmpty
            experiment.redo()
            let restored = experiment.scene.parts.first
            check("drop undo and redo (outline=\(outline))", id != nil && removed &&
                  restored?.id == id && restored?.center == experiment.snapped(dropPoint))
            experiment.undo()
        }
        let first = AssemblyPart("Tilted", center: Point(0.1, 0.2))
        var tilted = first
        tilted.angle = 30
        let second = AssemblyPart("Other", center: Point(0.3, 0.4))
        experiment.edit("Add Bodies") { $0.parts.append(contentsOf: [tilted, second]) }
        experiment.selectParts([first.id, second.id], primary: first.id)
        for horizontal in [true, false] {
            experiment.flipSelection(horizontal: horizontal)
            let mirrored = experiment.scene.parts[0]
            let expected = horizontal ? Point(second.center.x, first.center.y) : Point(first.center.x, second.center.y)
            experiment.flipSelection(horizontal: horizontal)
            let restored = experiment.scene.parts[0]
            check("flip rotated block (horizontal=\(horizontal))", mirrored.angle == -30 &&
                  simd_distance(mirrored.center, expected) < 1e-12 && restored.angle == 30 &&
                  simd_distance(restored.center, first.center) < 1e-12)
        }
        try? experiment.load(AssemblyScene(), title: "Geometry smoke")
        // 1. Every outline primitive inserts, meshes and can run.
        for primitive in OutlinePrimitive.allCases { experiment.insertOutline(primitive) }
        check("primitives inserted", experiment.scene.parts.count == OutlinePrimitive.allCases.count && experiment.error == nil)
        check("primitives meshed", (0..<experiment.simulation.bodyCount).allSatisfy { experiment.simulation.body($0).mesh.elements.count > 10 })
        check("no structural overlap", experiment.simulation.initialIssue == nil)
        // 2. Draw an outline by clicking points; closing it creates a body.
        experiment.beginOutlineDrawing()
        for p in [Point(-0.05, 0.20), Point(0.05, 0.20), Point(0.07, 0.26), Point(-0.03, 0.27)] { experiment.addDraftPoint(p) }
        check("draft closable", experiment.draftIssues.isEmpty)
        experiment.finishOutlineDrawing()
        let drawn = experiment.scene.parts.last!
        check("drawn body created", drawn.shape == .outline && experiment.outlineDraft == nil && abs(drawn.outline!.region.area - 0.0066) < 1e-6)
        // 3. A bow-tie is refused with a reason and creates nothing.
        let before = experiment.scene.parts.count
        experiment.beginOutlineDrawing()
        for p in [Point(0.2, 0.2), Point(0.3, 0.3), Point(0.3, 0.2), Point(0.2, 0.3)] { experiment.addDraftPoint(p) }
        check("bow-tie explained", experiment.draftIssues.contains { $0.contains("crosses") })
        checks.append("  (bow-tie reason: \(experiment.draftIssues.joined(separator: " ")))")
        experiment.finishOutlineDrawing()
        experiment.cancelOutlineDrawing()
        check("bow-tie not added", experiment.scene.parts.count == before)
        // 4. Moving one point keeps every other point where it was in the world.
        let world = drawn.outline!.outer.map { experiment.world($0, in: drawn) }
        var region = drawn.outline!.region
        region.outer[2] = experiment.local(Point(0.09, 0.29), in: drawn)
        experiment.reshape(drawn.id, to: region, action: "Move Outline Point")
        let moved = experiment.scene.parts.first { $0.id == drawn.id }!
        let after = moved.outline!.outer.map { experiment.world($0, in: moved) }
        check("point move keeps others", zip(world, after).enumerated().allSatisfy { i, pair in
            i == 2 ? simd_distance(pair.1, Point(0.09, 0.29)) < 1e-12 : simd_distance(pair.0, pair.1) < 1e-12 })
        // 5. Cut a round hole and a notch out of a plate; join a tab onto it.
        try? experiment.load(AssemblyScene(), title: "Geometry smoke")
        let plate = experiment.insertOutline(.plate)!
        var hole = AssemblyPart("Cutter", shape: .round, center: Point(0.01, 0.0), size: Point(0.012, 0.012))
        hole.center = experiment.scene.parts[0].center + Point(0.01, 0)
        experiment.edit("Add Cutter") { $0.parts.append(hole) }
        experiment.selectParts([plate, hole.id], primary: plate)
        check("pair recognised", experiment.booleanPair?.target.id == plate && experiment.booleanPair?.tool.id == hole.id)
        experiment.cut(target: plate, tool: hole.id)
        var cutPlate = experiment.scene.parts.first { $0.id == plate }!
        check("cut makes a hole", experiment.scene.parts.count == 1 && cutPlate.outline?.holes.count == 1)
        let expected = 0.100 * 0.030 - (48 / 2 * sin(2 * .pi / 48)) * 0.006 * 0.006
        check("cut area exact", abs(cutPlate.outline!.region.area - expected) < 2e-9)
        var notch = AssemblyPart("Notch tool", shape: .outline, size: Point(0.01, 0.01))
        notch = notch.reshaped(to: PolygonRegion(outer: [Point(-0.006, -0.02), Point(0.006, -0.02), Point(0, -0.007)]))
        notch.center += cutPlate.center + Point(-0.025, 0)
        experiment.edit("Add Notch Tool") { $0.parts.append(notch) }
        experiment.cut(target: plate, tool: notch.id)
        cutPlate = experiment.scene.parts.first { $0.id == plate }!
        check("notch cut", cutPlate.outline!.outer.count == 7 && experiment.scene.parts.count == 1)
        var tab = AssemblyPart("Tab", size: Point(0.02, 0.03))
        tab.center = cutPlate.center + Point(0.03, 0.025)
        // Join merges same-material bodies only (Shape mode rule, 2026-12-07), so the tab is made of the plate's material.
        tab.material = cutPlate.material
        tab.plasticity = cutPlate.plasticity
        experiment.edit("Add Tab") { $0.parts.append(tab) }
        experiment.join(target: plate, with: tab.id)
        cutPlate = experiment.scene.parts.first { $0.id == plate }!
        check("join merges", experiment.scene.parts.count == 1 && cutPlate.outline!.region.area > 0.0031)
        // 6. Separate bodies are not joined; a cut through the middle gives two pieces.
        var far = AssemblyPart("Far", size: Point(0.02, 0.02))
        far.center = cutPlate.center + Point(0, 0.2)
        far.material = cutPlate.material
        far.plasticity = cutPlate.plasticity
        experiment.edit("Add Far") { $0.parts.append(far) }
        experiment.error = nil
        experiment.join(target: plate, with: far.id)
        check("separate bodies refused", experiment.scene.parts.count == 2 && (experiment.error ?? "").contains("do not overlap"))
        experiment.edit("Remove Far") { $0.removePart(far.id) }
        var bar = AssemblyPart("Splitter", size: Point(0.004, 0.08))
        bar.center = cutPlate.center + Point(-0.005, 0)
        experiment.edit("Add Splitter") { $0.parts.append(bar) }
        experiment.cut(target: plate, tool: bar.id)
        check("split gives two bodies", experiment.scene.parts.count == 2 && experiment.scene.parts.allSatisfy { $0.shape == .outline })
        // 7. Convert legacy shapes; fracture is switched off; undo restores the structured body.
        try? experiment.load(AssemblyScene.bendingFractureExample(), title: "Convert")
        let beam = experiment.scene.parts.first { $0.fracture != nil }!
        experiment.convertToOutline(beam.id)
        let converted = experiment.scene.parts.first { $0.id == beam.id }!
        check("convert", converted.shape == .outline && converted.fracture?.meshPattern == nil && converted.notch == nil)
        experiment.undo()
        check("undo convert", experiment.scene.parts.first { $0.id == beam.id } == beam)
        // 8. Mesh size changes the mesh; a huge request is refused with a clear reason.
        try? experiment.load(AssemblyScene(), title: "Mesh size")
        let id = experiment.insertOutline(.holedPlate)!
        let coarse = experiment.simulation.body(0).mesh.elements.count
        experiment.setMeshSize(id, 0.004)
        let fine = experiment.simulation.body(0).mesh.elements.count
        check("mesh size refines", fine > 3 * coarse)
        experiment.error = nil
        experiment.setMeshSize(id, 0.00005)
        check("huge mesh refused", experiment.scene.parts[0].outline?.meshSize == 0.004 && (experiment.error ?? "").contains("triangles"))
        check("advisories present", !experiment.scene.advisories(for: experiment.scene.parts[0]).isEmpty)
        // 9. More than the earlier 8 bodies is accepted, with an advisory note.
        for _ in 0..<9 { experiment.insertOutline(.disc) }
        check("ten bodies accepted", experiment.scene.parts.count == 10 && !experiment.scene.sceneAdvisories.isEmpty)
        // 10. Shape mode: three same-material blocks, one a hair apart, merge into one L-shaped body.
        try? experiment.load(AssemblyScene(), title: "Shape mode")
        let upright = AssemblyPart("Upright", center: Point(0, 0), size: Point(0.02, 0.08))
        // Arm's left edge sits 0.3 mm right of the upright's right edge (x = 0.01): hand-placement slack.
        let arm = AssemblyPart("Arm", center: Point(0.0403, 0.03), size: Point(0.06, 0.02))
        let foot = AssemblyPart("Foot", center: Point(-0.015, -0.035), size: Point(0.03, 0.01))
        experiment.edit("Add Pieces") { $0.parts += [upright, arm, foot] }
        experiment.shapeMode = true
        experiment.selectParts([upright.id, arm.id, foot.id], primary: upright.id)
        check("merge allowed", experiment.mergeProblem(experiment.mergeCandidates) == nil)
        let planNotes = (try? experiment.planMerge(experiment.mergeCandidates).get())?.notes ?? []
        check("merge says gap closed", planNotes.contains { $0.contains("closes a 0.30 mm gap") })
        experiment.error = nil
        experiment.mergeSelection()
        check("merge needs no pop-up", experiment.error == nil)
        let merged = experiment.scene.parts.first { $0.id == upright.id }
        // Upright 0.02 x 0.08, arm 0.06 x 0.02, foot 0.03 x 0.01 overlapping the upright by 0.01 x 0.01.
        let mergedArea = 0.0016 + 0.0012 + 0.0003 - 0.0001
        check("merge makes one body", experiment.scene.parts.count == 1 && merged?.shape == .outline)
        check("merge area", abs((merged?.outline?.region.area ?? 0) - mergedArea) < 1e-9)
        check("merged body meshes", experiment.simulation.bodyCount == 1 && experiment.simulation.initialIssue == nil)
        let nodes = experiment.simulation.body(0).mesh.reference
        var seamDuplicates = 0
        for i in nodes.indices { for j in nodes.indices where j > i && simd_distance(nodes[i], nodes[j]) < 1e-9 { seamDuplicates += 1 } }
        check("merged mesh has no doubled seam nodes", seamDuplicates == 0)
        experiment.undo()
        check("undo merge", experiment.scene.parts.count == 3)
        // Different materials are refused and nothing changes.
        experiment.updatePart(arm.id) { $0.material.density *= 2; $0.center = Point(0.04, 0.03) }
        experiment.selectParts([upright.id, arm.id], primary: upright.id)
        experiment.error = nil
        experiment.mergeSelection()
        // The refusal opens the blocked-merge dialog (IL-01, PR 211) instead of the old "same material" message; the rule is unchanged.
        check("different materials refused", experiment.scene.parts.count == 3 && experiment.showMergeBlocked && experiment.error == nil)
        // The dialog names who blocks and why.
        experiment.error = nil
        experiment.showMergeBlocked = false
        experiment.mergeSelection()
        let blockers = experiment.mergeBlockers(experiment.mergeCandidates)
        check("blocked merge lists the blocker", blockers.count == 1 && blockers[0].id == arm.id && blockers[0].materialDiffers)
        check("blocked merge opens the dialog", experiment.showMergeBlocked && experiment.error == nil)
        experiment.showMergeBlocked = false
        experiment.makePickedBodiesMatch(upright)
        check("make same material clears the block", experiment.mergeProblem(experiment.mergeCandidates) == nil)
        experiment.undo()
        experiment.excludeFromMerge([arm.id])
        check("exclude leaves the compatible pick", experiment.selectedParts == [upright.id])
        experiment.selectParts([upright.id, arm.id], primary: upright.id)
        // New bodies start with cracking on; the body setting still turns it off (IL-08).
        let fresh = experiment.insertOutline(.plate)!
        check("new body cracks by default", experiment.scene.parts.first { $0.id == fresh }?.fracture != nil)
        experiment.edit("Remove Fresh") { $0.removePart(fresh) }
        // Inserting selected the new body and removing it cleared the selection, so pick the bodies again explicitly.
        experiment.selectParts([upright.id, arm.id], primary: upright.id)
        // A real gap is refused with its size.
        experiment.updatePart(arm.id) { $0.material = upright.material; $0.center = Point(0.05, 0.03) }
        experiment.error = nil
        if case .failure(let refusal) = experiment.planMerge(experiment.mergeCandidates) {
            check("wide gap shown before pressing", refusal.message.contains("10.00 mm away"))
        } else { check("wide gap shown before pressing", false) }
        experiment.mergeSelection()
        check("wide gap refused", experiment.scene.parts.count == 3 && (experiment.error ?? "").contains("10.00 mm away"))
        experiment.shapeMode = false
        experiment.error = nil
        checks.append(contentsOf: hollowAndLayerChecks(experiment))
        return checks
    }

    /// Hollow-body sizes, outline thinning and layer editing (IL-07, IL-11).
    static func hollowAndLayerChecks(_ experiment: AssemblyExperiment) -> [String] {
        var checks: [String] = []
        func check(_ name: String, _ ok: Bool) { checks.append("\(name)=\(ok)") }
        func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }
        try? experiment.load(AssemblyScene(), title: "Hollow and layer smoke")
        experiment.error = nil
        let box = experiment.insertOutline(.holedPlate)!
        func region() -> PolygonRegion { experiment.scene.parts.first { $0.id == box }!.outline!.region }
        experiment.setWallThickness(box, wall: 0.010)
        var r = region()
        check("wall sets the inside", near(HollowGeometry.size(r.holes[0]).x, 0.100) && near(HollowGeometry.size(r.holes[0]).y, 0.040))
        check("wall measured", near(HollowGeometry.thinnestWall(r) ?? 0, 0.010))
        experiment.setOutsideSize(box, width: 0.140, keepWall: true)
        r = region()
        check("outside resize keeps the wall", near(HollowGeometry.size(r.outer).x, 0.140) && near(HollowGeometry.size(r.holes[0]).x, 0.120)
              && near(HollowGeometry.thinnestWall(r) ?? 0, 0.010))
        experiment.setInsideSize(box, height: 0.020)
        check("inside height", near(HollowGeometry.size(region().holes[0]).y, 0.020))
        experiment.error = nil
        experiment.setWallThickness(box, wall: 0.040)
        check("too-thick wall refused and nothing changes", experiment.error != nil && near(HollowGeometry.size(region().holes[0]).x, 0.120))
        experiment.error = nil
        experiment.undo()
        check("undo inside resize", near(HollowGeometry.size(region().holes[0]).y, 0.040))
        let disc = experiment.insertOutline(.disc)!
        let before = experiment.scene.parts.first { $0.id == disc }!.outline!.region
        experiment.simplifyOutline(disc, tolerance: 0.0005)
        let after = experiment.scene.parts.first { $0.id == disc }!.outline!.region
        check("simplify drops points", after.outer.count >= 3 && after.outer.count < before.outer.count && experiment.error == nil)
        check("simplify keeps the area", abs(after.area - before.area) / before.area < 0.05)
        checks.append("  (disc points \(before.outer.count) -> \(after.outer.count))")
        experiment.undo()
        check("undo simplify", experiment.scene.parts.first { $0.id == disc }!.outline!.region.outer.count == before.outer.count)
        // Layers.
        try? experiment.load(AssemblyScene(), title: "Layer smoke")
        experiment.error = nil
        let block = experiment.insert(.block, at: Point(0, 0.1))!
        func part() -> AssemblyPart { experiment.scene.parts.first { $0.id == block }! }
        func total(_ s: [LayerSlice]) -> Double { s.reduce(0) { $0 + $1.thickness } }
        experiment.addLayer(block, after: 0)
        var slices = LayerStack.slices(part())
        check("layer added", slices.count == 2 && near(slices[0].thickness, 0.5) && part().bondedLayer != nil)
        experiment.addLayer(block, after: 1)
        slices = LayerStack.slices(part())
        check("third layer added", slices.count == 3 && near(slices[1].thickness, 0.25) && near(total(slices), 1))
        experiment.error = nil
        experiment.addLayer(block, after: 2)
        check("fourth layer refused", LayerStack.slices(part()).count == 3 && experiment.error != nil)
        experiment.error = nil
        let second = slices[1].material
        experiment.moveLayer(block, 1, by: 1)
        slices = LayerStack.slices(part())
        check("layer moves with its settings", slices[2].material == second && near(total(slices), 1))
        experiment.resizeLayer(block, 0, to: 0.3)
        slices = LayerStack.slices(part())
        check("layer resized", near(slices[0].thickness, 0.3) && near(total(slices), 1) && slices.allSatisfy { $0.thickness >= LayerStack.minimum - 1e-9 })
        experiment.resizeLayer(block, 0, to: 0.95)
        slices = LayerStack.slices(part())
        check("resize keeps every layer thick enough", slices.allSatisfy { $0.thickness >= LayerStack.minimum - 1e-9 } && near(total(slices), 1))
        experiment.deleteLayer(block, 1)
        slices = LayerStack.slices(part())
        check("layer deleted", slices.count == 2 && near(total(slices), 1))
        let materials = slices.map(\.material)
        experiment.convertLayersToOutlines(block)
        let pieces = experiment.scene.parts
        check("layers become outline bodies with their materials", pieces.count == 2 && pieces.allSatisfy { $0.shape == .outline && $0.bondedLayer == nil }
              && pieces[0].material == materials[0] && pieces[1].material == materials[1])
        check("layer bodies meshed", experiment.simulation.bodyCount == 2)
        experiment.undo()
        check("undo conversion", experiment.scene.parts.count == 1 && part().bondedLayer != nil)
        experiment.error = nil
        return checks
    }

    /// Scenes and states for window screenshots of the editor.
    static func pose(_ name: String, _ experiment: AssemblyExperiment) {
        var scene = AssemblyScene()
        scene.gravity = AssemblyScene.standardGravity
        scene.duration = 0.05
        try? experiment.load(scene, title: "Geometry editor")
        let bracket = experiment.insertOutline(.bracket)!
        experiment.updatePart(bracket) { $0.center = Point(-0.13, -0.02) }
        let plate = experiment.insertOutline(.holedPlate)!
        experiment.updatePart(plate) { $0.center = Point(0.03, -0.034) }
        // A V-notch cut out of the plate's top edge with a drawn triangle.
        var tool = AssemblyPart("Tool", shape: .outline, size: Point(0.01, 0.01))
        tool = tool.reshaped(to: PolygonRegion(outer: [Point(0.012, -0.002), Point(0.028, -0.002), Point(0.02, -0.018)]))
        tool.center += Point(0.03, 0.0)
        experiment.edit("Add Tool") { $0.parts.append(tool) }
        experiment.cut(target: plate, tool: tool.id)
        let wedge = experiment.insertOutline(.wedge)!
        experiment.updatePart(wedge) { $0.center = Point(0.15, -0.045) }
        let hexagon = experiment.insertOutline(.hexagon)!
        experiment.updatePart(hexagon) { $0.center = Point(0.03, 0.05); $0.velocity = Point(0, -2) }
        var bench = AssemblyPart("Bench", center: Point(0, -0.075), size: Point(0.42, 0.02))
        bench.support = .fixed
        AssemblyMaterialProfile.stiff.apply(to: &bench)
        experiment.edit("Add Bench") { $0.parts.append(bench) }
        experiment.error = nil
        switch name {
        case "points":
            experiment.beginPointEditing(bracket)
        case "draw":
            experiment.beginOutlineDrawing()
            for p in [Point(0.10, 0.03), Point(0.17, 0.02), Point(0.19, 0.08), Point(0.13, 0.10)] { experiment.addDraftPoint(p) }
        case "inspector":
            experiment.select(plate)
        default:
            experiment.select(plate)
        }
    }
}
