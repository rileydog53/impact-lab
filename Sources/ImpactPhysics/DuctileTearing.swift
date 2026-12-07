import Foundation

/// "Ductile tearing": a FAILURE CRITERION for metals that bend for good, not a new material law. Each element adds up
/// damage from its plastic strain increments,
///
///     dD = dε_p / ε_f      ε_f = (D1 + D2 exp(D3 η)) (1 + D4 ln(rate / referenceRate)) (1 + D5 T*)
///
/// (Johnson and Cook 1985, Eng. Fract. Mech. 21:31), with η the stress triaxiality (mean stress / equivalent stress)
/// and T* the same homologous temperature the heat-softening law uses. Below η = −1/3 (strong compression) no damage
/// is added, the usual cutoff. When D reaches 1 the element's faces are opened through the existing crack machinery
/// (`MaterialFracture`), so torn pieces move on as real parts of the body with their own mass, momentum and heat.
///
/// Mesh regularization (Dec 2026, research/mesh-regularization/REPORT.md, step 3.1): a torn face costs a fixed tearing
/// energy per square metre of new crack, `tearEnergy` (G_f, the Hillerborg 1976 cohesive idea), instead of ½ × traction
/// × a guessed opening, so the cost of a tear no longer depends on the traction a triangle happened to carry. Every
/// non-compressed face of a failed element still opens: the report's one-face rule was tried and stopped the copper
/// plate from perforating and crashed the finest mesh, because a failed triangle left attached keeps its full strength
/// (damage does not soften the metal). See research/mesh-regularization/TRIAL.md.
///
/// Honest limits (also shown in the app): onset is still local, so the first-tear time moves with mesh size and the
/// number of one-triangle slivers grows on finer meshes;
/// the constants are published fits for other tempers or borrowed from a related metal; and the tearing energy is a
/// placeholder inside a sourced bracket (see `typicalTearEnergy`), not a measured value for most metals.
package struct DuctileDamage: Equatable, Sendable {
    package let d1, d2, d3, d4, d5: Double
    /// Where the constants came from, in plain words, and whether they are borrowed.
    package let source: String
    package let isBorrowed: Bool
    /// Energy a torn face gives up per square metre as it opens, J/m² (G_f). Set per metal below.
    package var tearEnergy = DuctileDamage.typicalTearEnergy
    package var tearEnergySource = "placeholder (guess): 10 kJ/m², above the old guessed-opening value (about 7.5 kJ/m² at 300 MPa) and below the metal's fracture toughness"

    /// Smallest failure strain allowed (guess). Keeps a wild fit from failing an element on its first plastic step.
    package static let minimumFailureStrain = 0.02
    /// Triaxiality cutoff: below it (strong compression) a metal does not tear.
    package static let triaxialityCutoff = -1.0 / 3.0
    /// Final opening of a torn face, m (GUESS, 0.05 mm). The tearing energy of a face is ½ × traction at tearing × this.
    /// Almost all of the energy a tear takes is the plastic work before it, already booked as heat and stored work.
    package static let tearOpening = 5e-5
    /// Tearing energy G_f used where a metal has no sourced bracket (GUESS, 10 kJ/m²). The report's bracket: at least
    /// the old guessed value (½ × 300 MPa × 0.05 mm = 7.5 kJ/m²), at most the fracture toughness converted to energy
    /// (J = K_Ic² (1 − ν²) / E), which also counts crack-tip plasticity the elements already dissipate.
    package static let typicalTearEnergy = 10_000.0
    /// A/B switch for `ImpactCheck --tearing-mesh-trend` only: the pre-Dec-2026 tearing energy from the guessed opening.
    /// Never set by the app.
    package nonisolated(unsafe) static var legacyTearEnergy = false
    /// Check-only override of every metal's tearing energy (J/m²), for the sensitivity rows. Never set by the app.
    package nonisolated(unsafe) static var tearEnergyOverride: Double? = nil
    /// Damage softening (Dec 2026 TRIAL, OFF in the app; research/mesh-regularization/SOFTENING_TRIAL.md). Once damage
    /// reaches 1 the metal does not fail at once. It loses shear strength and strength in tension over a crack band one
    /// element wide: the plastic stretch after onset (counted only under tension), times the element size, is an
    /// opening u, and the stiffness loss is w = u / u_f with u_f = 2 G_f / σ_onset (linear softening, Bažant and Oh
    /// 1983 crack band; the Abaqus "ductile damage evolution" form). When w reaches `maximumSoftening` the faces open and
    /// carry what the softened triangle carried, giving up the rest of G_f, G_f (1 − w)². Squeezed shut, a torn band
    /// regains its shear strength (crack closure) and its pressure in compression is never reduced, so torn metal is
    /// not crushed or pushed through itself. Energy closes: the elastic energy a rise in w releases is booked as heat.
    /// Left off because the copper mesh trend did not improve (see the trial note); the code stays for the next step.
    /// Stiffness loss at which a torn triangle's faces open (numerical choice; 0.5 tried best, higher values crushed
    /// softened triangles on the finest copper mesh). Check-only setting.
    package nonisolated(unsafe) static var maximumSoftening = 0.5
    /// Volume strain (log J) over which a squeezed torn band regains its shear strength (GUESS, numerical, 1%).
    package static let closureStrain = 0.01
    /// Switch for checks only: true (the default, what the app runs) means no damage softening, faces open at D = 1
    /// with G_f on the face (the PR 95 rules).
    package nonisolated(unsafe) static var softeningOff = true
    /// Shear tearing (Dec 2026, OFF by default; the scene's `shearTearing`, set by AssemblySimulation when a run starts).
    /// With it on, the crack band's opening after onset also counts plastic flow under shear and mild squeeze
    /// (triaxiality above `triaxialityCutoff`, not only above 0), as the Abaqus ductile damage evolution counts the
    /// equivalent plastic displacement whatever the stress state. Off, only stretching under tension counts (as before).
    package nonisolated(unsafe) static var shearTearing = false
    /// Triaxiality above which plastic flow after onset opens the crack band.
    package static var bandTriaxiality: Double { shearTearing ? triaxialityCutoff : 0 }
    /// Check-only: open one face per torn triangle (the face with the largest opening traction) instead of every
    /// face that is not squeezed (research/mesh-regularization REPORT.md step 3.0). Never set by the app.
    package nonisolated(unsafe) static var oneFacePerTear = false
    /// Nonlocal damage (Dec 2026, research/mesh-regularization/REPORT.md step 3.2): radius ℓ (m) of the neighbourhood
    /// over which each element's damage increment is averaged, 0 = off (each element counts its own damage, as before).
    /// The weight is the bell w(r) = (1 − r²/ℓ²)² times element area, over elements of the same material reached
    /// through faces that are still joined (so damage does not leak across a crack or into a loose piece), with r the
    /// distance between triangle centres in the unstrained shape. ℓ is a fixed length in millimetres, the same on every
    /// mesh, so where a tear starts no longer follows the size of single triangles (Pijaudier-Cabot and Bažant 1987;
    /// Bažant and Jirásek 2002). It is a numerical setting, not a measured property of the metal. With softening on,
    /// onset (D = 1) is read from the averaged damage at the start of a step. OFF in the app: the gates failed on
    /// 2026-12-06 (research/mesh-regularization/NONLOCAL_TRIAL.md). Check-only (`--tearing-mesh-trend ... nonlocal`).
    package nonisolated(unsafe) static var nonlocalRadius = 0.0
    /// Check-only: with nonlocal damage, 0 = every element takes the averaged increment; 1 = only in a step in which its
    /// own increment is positive; 2 = only while its own triaxiality is above the compression cutoff. Never set by the app.
    package nonisolated(unsafe) static var nonlocalGate = 0
    /// The tearing energy a run uses for this law (the check override when set).
    package var resolvedTearEnergy: Double { Self.tearEnergyOverride ?? tearEnergy }

    package func failureStrain(triaxiality: Double, rate: Double, referenceRate: Double, homologous: Double) -> Double {
        let stress = d1 + d2 * exp(d3 * triaxiality)
        let rateTerm = rate > referenceRate ? 1 + d4 * log(rate / referenceRate) : 1
        let thermal = 1 + d5 * min(1, max(0, homologous))
        return max(Self.minimumFailureStrain, stress * max(0.1, rateTerm) * thermal)
    }

    /// Damage added by a plastic increment, or 0 below the compression cutoff.
    package func increment(_ plastic: Double, triaxiality: Double, rate: Double, referenceRate: Double, homologous: Double) -> Double {
        guard plastic > 0, triaxiality > Self.triaxialityCutoff else { return 0 }
        return plastic / failureStrain(triaxiality: triaxiality, rate: rate, referenceRate: referenceRate, homologous: homologous)
    }

    // Sources and caveats for every set: research/jc-damage/JC_DAMAGE.csv (Dec 2026 pass). "Unchecked" means read from a
    // quoting paper, not the original.
    package static let ofhcCopper = DuctileDamage(d1: 0.54, d2: 4.89, d3: -3.03, d4: 0.014, d5: 1.12,
        source: "OFHC copper, Johnson and Cook 1985 (D1-D5 checked against the original paper, 2026-12-06; D1-D3 also via Thissell et al. 2002)", isBorrowed: false)
    package static let armcoIron = DuctileDamage(d1: -2.20, d2: 5.43, d3: -0.47, d4: 0.016, d5: 0.63,
        source: "Armco iron, Johnson and Cook 1985 (unchecked), borrowed for A36: no A36 set found", isBorrowed: true)
    package static let steel4340 = DuctileDamage(d1: 0.05, d2: 3.44, d3: -2.12, d4: 0.002, d5: 0.61,
        source: "4340 steel at Rockwell C 30, Johnson and Cook 1985 via Wuertemberger and Palazotto 2016; harder tempers tear sooner", isBorrowed: true)
    package static let steel1045 = DuctileDamage(d1: 0.06, d2: 3.31, d3: -1.96, d4: 0.002, d5: 0.58,
        source: "1045 steel, Duan et al. 2009 via Wuertemberger and Palazotto 2016 (may be adapted from the 4340 set)", isBorrowed: false)
    package static let steelVeryHard = DuctileDamage(d1: 0.1088, d2: 2.281, d3: -3.649, d4: -0.0012, d5: 0,
        source: "ARMSTAL 500 plate, Tria and Trebinski 2015 (no heat term fitted)", isBorrowed: false)
    /// Numbers repeated online for 6061-T6; the usual Lesuer 2000 credit is wrong (that report has no 6061). Origin untraced.
    package static let aluminium6061 = DuctileDamage(d1: -0.77, d2: 1.45, d3: -0.47, d4: 0, d5: 1.6,
        source: "6061-T6, commonly repeated set of untraced origin (Lesuer 2000 credit is wrong)", isBorrowed: true)
    package static let aluminium7075 = DuctileDamage(d1: -0.068, d2: 0.451, d3: -0.952, d4: 0.036, d5: 0.697,
        source: "7075-T6, Brar, Joshi and Harris 2009 abstract (D1-D3 order inferred)", isBorrowed: false,
        tearEnergy: 7_800,
        tearEnergySource: "7.8 kJ/m², the upper bound from K_Ic 25 MPa·m½ (T-L), E 71.7 GPa, ν 0.33 (MatWeb/ASM 7075-T6, one source, read 2026-12-06); capped there because the placeholder would exceed it")
    package static let aluminium5083 = DuctileDamage(d1: 0.178, d2: 0.389, d3: -2.25, d4: 0.147, d5: 0,
        source: "5083-H116, Grytten et al. 2006 from Clausen et al. 2004, borrowed for H131", isBorrowed: true)
    package static let titanium64 = DuctileDamage(d1: -0.09, d2: 0.25, d3: -0.5, d4: 0.014, d5: 3.87,
        source: "Ti-6Al-4V, Lesuer 2000 Table 8 (authors say it fits measured failure poorly)", isBorrowed: false)
    /// Class-typical placeholder for any other metal that bends: the copper shape scaled down (a GUESS).
    package static let typicalMetal = DuctileDamage(d1: 0.3, d2: 2.5, d3: -2.0, d4: 0.01, d5: 0.8,
        source: "typical metal placeholder (guess, no sourced constants yet)", isBorrowed: true)

    /// Constants for a Library material, keyed by its Library id; every other metal that bends gets the placeholder.
    package static func law(for material: Material) -> DuctileDamage? {
        guard let profile = MaterialProfile.libraryProfile(for: material.provenance), profile.heat != nil else { return nil }
        switch profile.provenance.referenceID ?? profile.id {
        case "copper-c11000-annealed": return ofhcCopper
        case "structural-steel-a36": return armcoIron
        case "steel-1045-hot-rolled": return steel1045
        case "steel-4340-hardened": return steel4340
        case "steel-very-hard-500": return steelVeryHard
        case "aluminum-6061-t6": return aluminium6061
        case "aluminum-7075-t6": return aluminium7075
        case "aluminum-5083-h131": return aluminium5083
        case "titanium-ti6al4v-annealed": return titanium64
        default: return typicalMetal
        }
    }
}

extension AssemblyScene {
    /// "Steel ball tears a copper plate": an 8 mm x 60 mm copper plate struck through its thickness by a 10 mm elastic
    /// steel ball. Heat softening and tearing on, shock smoothing off (crushing a torn sliver trips its step guard).
    public static func copperTearExample(speed: Double = 500, resolution: Int = 7) -> AssemblyScene {
        var scene = AssemblyScene()
        var plate = AssemblyPart("Copper plate", size: Point(0.008, 0.06)); plate.center = Point(0.004, 0)
        MaterialProfile.copperC110.apply(to: &plate)
        var ball = AssemblyPart("Steel ball", size: Point(0.01, 0.01)); ball.shape = .round
        ball.center = Point(-0.0051, 0); ball.velocity = Point(speed, 0)
        MaterialProfile.structuralSteel.apply(to: &ball, elasticOnly: true)
        scene.parts = [plate, ball]
        scene.duration = 0.0001
        scene.meshResolution = AssemblyScene.Resolution(rawValue: resolution)
        scene.heatSoftening = true
        scene.ductileTearing = true
        scene.monitor = plate.id
        return scene
    }
}
