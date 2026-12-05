import Foundation

/// Heating plan stage H2: an illustrative temperature view. Read-only: it is computed from the recorded
/// replay after the solver has run, and nothing in the time step reads it, so every result is unchanged.
///
/// Assumption, in plain words: all of the energy the solver books as "modelled plastic dissipation"
/// (initial yield × plastic strain) becomes heat, and the heat stays in the triangle that made it (no
/// spreading, no cooling). Warming = dissipation / (density × specific heat). No extra heat fraction is
/// applied. The stored hardening energy is treated as kept in the metal, not heat. Hot metal does not get
/// softer here: temperature never feeds back into stress.
public enum IllustrativeHeating {
    public static let assumption = "Illustrative, not fed back into the physics: the energy the solver books as spent bending for good (initial yield × plastic strain) is all counted as heat, kept in the triangle that made it, with no spreading or cooling. Hot metal does not get softer here (copper with Heat softening on is the one exception: there the warming does weaken it)."

    /// Room temperature the warming is added to, kelvin (the Library's reference temperature).
    public static let roomTemperature = MaterialHeat.referenceTemperature

    /// Specific heat (J/kg·K) of a material, from the Library heat data, or nil when it is not available.
    public static func specificHeat(_ material: Material) -> Double? {
        MaterialProfile.libraryProfile(for: material.provenance)?.heat?.specificHeat.number
    }

    /// The material of triangle `element` of a body (layered bodies carry one per triangle).
    public static func material(of body: Body, element: Int) -> Material {
        body.elementMaterials?[element] ?? body.material
    }

    /// Total heat in a body (J per metre of depth): the area integral of its dissipation map, which equals that
    /// body's share of the ledger's modelled plastic dissipation.
    public static func heat(_ item: AssemblyReplayBody) -> Double {
        zip(item.body.mesh.elements, item.dissipation).reduce(0) { $0 + $1.0.area * $1.1 }
            + zip(item.body.mesh.elements, item.pocketHeat).reduce(0) { $0 + $1.0.area * $1.1 }
    }

    /// Lowest "starts to melt" temperature (K) among the materials of a body, or nil when none is known.
    public static func melting(_ body: Body) -> Double? {
        (body.elementMaterials ?? [body.material]).compactMap {
            MaterialProfile.libraryProfile(for: $0.provenance)?.heat?.melting.number
        }.min()
    }

    /// Warming above room temperature (K) of each triangle. Empty for an elastic body, and empty when a
    /// triangle that bent for good has no specific heat in the Library (the view then says so, rather than
    /// guessing a value).
    public static func temperatureRise(_ item: AssemblyReplayBody) -> [Double] {
        let body = item.body
        var source = item.dissipation
        if item.pocketHeat.count == body.mesh.elements.count {
            source = source.count == item.pocketHeat.count ? zip(source, item.pocketHeat).map(+) : item.pocketHeat
        }
        guard source.count == body.mesh.elements.count else { return [] }
        var rise = [Double](repeating: 0, count: source.count)
        for (i, heat) in source.enumerated() where heat > 0 {
            let material = Self.material(of: body, element: i)
            guard let cp = specificHeat(material), cp > 0, material.density > 0 else { return [] }
            rise[i] = heat / (material.density * cp)
        }
        return rise
    }
}
