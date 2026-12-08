import Foundation
import ImpactPhysics

func repeatBodiesCheck() throws {
    var scene = AssemblyScene()
    var original = AssemblyPart("Plate", size: Point(0.02, 0.01))
    original.friction = 0.2
    var other = AssemblyPart("Other")
    other.material = Material(young: 2e6, density: 2000)
    other.plasticity = ImpactPlasticity(response: .elastoplastic)
    other.fracture = MaterialFractureSettings()
    other.friction = 0.7
    scene.parts = [original, other]
    let before = scene
    let right = try scene.repeating(original.id, count: 5, direction: .right, spacing: .gap(0.002), alternateWith: other.id).get()
    let copies = Array(right.scene.parts.suffix(4))
    require(Set(right.scene.parts.map(\.id)).count == right.scene.parts.count, "Unique IDs")
    for (index, part) in copies.enumerated() {
        require(abs(part.center.x - Double(index + 1) * 0.022) < 1e-12, "Gap spacing")
        require(part.name == "Plate \(index + 2)", "Numbered name")
        let source = index % 2 == 0 ? other : original
        require(part.material == source.material && part.plasticity == source.plasticity && part.fracture == source.fracture && part.friction == source.friction, "Alternating material")
    }
    let up = try scene.repeating(original.id, count: 3, direction: .up, spacing: .centreToCentre(0.03)).get()
    require(abs(up.scene.parts[2].center.y - 0.03) < 1e-12 && abs(up.scene.parts[3].center.y - 0.06) < 1e-12, "Centre spacing")
    scene.parts[0].angle = 45
    let rotated = try scene.repeating(original.id, count: 2, direction: .right, spacing: .gap(0)).get()
    let extent = (0.02 + 0.01) / sqrt(2.0)
    require(rotated.scene.parts.last!.center.x >= extent - 1e-12, "Rotated bounds")
    scene = before
    if case .failure(.tooManyBodies) = scene.repeating(original.id, count: 64, direction: .right, spacing: .gap(0)) {} else { require(false, "Body limit") }
    require(scene == before, "Limit must not change scene")
    if case .failure(.outsideRange) = scene.repeating(original.id, count: 2, direction: .right, spacing: .centreToCentre(11)) {} else { require(false, "Position limit") }
    require(scene == before, "Position refusal must not change scene")
    if case .failure(.missingBody) = scene.repeating(UUID(), count: 2, direction: .right, spacing: .gap(0)) {} else { require(false, "Unknown ID") }
    require(scene == before, "Unknown ID must not change scene")
    let decoded = try JSONDecoder().decode(AssemblyScene.self, from: JSONEncoder().encode(right.scene))
    require(decoded == right.scene, "Scene round trip")
    print("repeat-bodies: OK")
}
