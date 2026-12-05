import ImpactPhysics

/// Short, quiet wording for the Heat softening switch.
enum HeatSofteningNote {
    /// Names of parts whose material the switch affects (every metal that bends).
    static func affected(_ scene: AssemblyScene) -> [String] {
        scene.parts.filter { $0.plasticity.response == .elastoplastic && HeatSoftening.law(for: $0.material) != nil }.map(\.name)
    }

    static func editorNote(scene: AssemblyScene) -> String {
        affected(scene).isEmpty
            ? "No metal that bends in this scene, so no effect yet. Glass, ceramics, plastics, rubber, wood and fibre only spring back here."
            : "Metals warm where they bend and get weaker; fast hits make them stronger. Only copper, A36 steel and a few others use constants from a published fit; the rest use a typical metal value. Heat stays where it is made. A guess-based estimate, not a prediction."
    }

    static func status(scene: AssemblyScene, pastMelting: Bool) -> String {
        if affected(scene).isEmpty { return "no effect yet" }
        return pastMelting ? "past melting in places" : "on"
    }
}
