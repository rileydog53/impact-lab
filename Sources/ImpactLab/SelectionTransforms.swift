import Foundation
import ImpactGeometry
import ImpactPhysics
import SwiftUI

private struct FocusedAssemblyExperimentKey: FocusedValueKey {
    typealias Value = AssemblyExperiment
}

private struct FocusedShowAddByNumbersKey: FocusedValueKey {
    typealias Value = Binding<Bool>
}

extension FocusedValues {
    var assemblyExperiment: AssemblyExperiment? {
        get { self[FocusedAssemblyExperimentKey.self] }
        set { self[FocusedAssemblyExperimentKey.self] = newValue }
    }

    var showAddByNumbers: Binding<Bool>? {
        get { self[FocusedShowAddByNumbersKey.self] }
        set { self[FocusedShowAddByNumbersKey.self] = newValue }
    }
}

@MainActor extension AssemblyExperiment {
    /// Moves every selected body by `offset` (metres) as one undo step.
    func nudgeSelection(by offset: Point) {
        guard canEdit, !selectedParts.isEmpty else { return }
        let selected = selectedParts
        let action = selected.count == 1 ? "Nudge Body" : "Nudge Bodies"
        edit(action) { scene in
            for index in scene.parts.indices where selected.contains(scene.parts[index].id) {
                scene.parts[index].center += offset
            }
        }
    }

    /// Rotates every selected body by `degrees` about the selection's centre as one undo step.
    func rotateSelection(degrees: Double) {
        let selected = selectedBodyList
        guard canEdit, !selected.isEmpty, degrees != 0 else { return }
        let centre = selectionCenter(of: selected)
        let radians = degrees * .pi / 180
        let c = cos(radians)
        let s = sin(radians)
        let ids = selectedParts
        let action = selected.count == 1 ? "Rotate Body" : "Rotate Bodies"
        edit(action) { scene in
            for index in scene.parts.indices where ids.contains(scene.parts[index].id) {
                let offset = scene.parts[index].center - centre
                let rotatedOffset = Point(c * offset.x - s * offset.y, s * offset.x + c * offset.y)
                scene.parts[index].center = centre + rotatedOffset
                scene.parts[index].angle = (scene.parts[index].angle + degrees).remainder(dividingBy: 360)
            }
        }
    }

    /// Mirrors outline bodies (keeping holes valid) and mirrors structured-shape positions and angles about the selection centre.
    func flipSelection(horizontal: Bool) {
        let selected = selectedBodyList
        guard canEdit, !selected.isEmpty else { return }
        let centre = selectionCenter(of: selected)
        var replacements: [(old: AssemblyPart, new: AssemblyPart)] = []
        for part in selected where part.shape == .outline {
            guard let next = flippedOutline(part, across: centre, horizontal: horizontal) else { return }
            replacements.append((part, next))
        }
        let ids = selectedParts
        let direction = horizontal ? "Horizontally" : "Vertically"
        let action = selected.count == 1 ? "Flip Body \(direction)" : "Flip Bodies \(direction)"
        edit(action) { scene in
            for (old, new) in replacements {
                scene.replace(old, with: new)
            }
            for index in scene.parts.indices where ids.contains(scene.parts[index].id) && scene.parts[index].shape != .outline {
                scene.parts[index].angle = -scene.parts[index].angle
                scene.parts[index].center = mirrored(scene.parts[index].center, across: centre, horizontal: horizontal)
            }
        }
    }

    private func selectionCenter(of parts: [AssemblyPart]) -> Point {
        var low = Point(repeating: .infinity)
        var high = Point(repeating: -.infinity)
        for part in parts {
            low = Point(min(low.x, part.center.x), min(low.y, part.center.y))
            high = Point(max(high.x, part.center.x), max(high.y, part.center.y))
        }
        return 0.5 * (low + high)
    }

    private func mirrored(_ point: Point, across centre: Point, horizontal: Bool) -> Point {
        horizontal
            ? Point(2 * centre.x - point.x, point.y)
            : Point(point.x, 2 * centre.y - point.y)
    }

    private func flippedOutline(_ part: AssemblyPart, across centre: Point, horizontal: Bool) -> AssemblyPart? {
        let source = part.region()
        let map = { (point: Point) -> Point in
            let worldPoint = self.world(point, in: part)
            let reflected = self.mirrored(worldPoint, across: centre, horizontal: horizontal)
            return self.local(reflected, in: part)
        }
        let region = PolygonRegion(
            outer: source.outer.map(map),
            holes: source.holes.map { $0.map(map) },
            interiorLines: source.interiorLines.map { $0.map(map) }
        ).normalized()
        let issues = region.validationIssues()
        guard issues.isEmpty else {
            error = "That flip would make an invalid outline: " + issues.joined(separator: " ")
            return nil
        }
        return part.reshaped(to: region)
    }
}
