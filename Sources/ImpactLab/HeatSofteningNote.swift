import ImpactPhysics

/// Short, quiet wording for the Heat softening switch.
enum HeatSofteningNote {
    /// Names of parts whose material the switch affects (copper only for now).
    static func affected(_ scene: AssemblyScene) -> [String] {
        scene.parts.filter { $0.plasticity.response == .elastoplastic && HeatSoftening.law(for: $0.material) != nil }.map(\.name)
    }

    static func editorNote(scene: AssemblyScene) -> String {
        affected(scene).isEmpty
            ? "No copper that bends in this scene, so no effect yet. Other metals are not included yet."
            : "Copper warms where it bends and gets weaker; fast hits make it stronger. Heat stays where it is made. A guess-based estimate, not a prediction."
    }

    static func status(scene: AssemblyScene, pastMelting: Bool) -> String {
        if affected(scene).isEmpty { return "no effect yet" }
        return pastMelting ? "past melting in places" : "on (copper)"
    }
}
