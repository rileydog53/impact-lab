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
/// Honest limits (also shown in the app): the criterion is local, so where and when a tear starts depends on the mesh
/// size; the constants are published fits for other tempers or borrowed from a related metal; and the final opening
/// of a torn face uses a small guessed tearing energy (see `tearOpening`).
package struct DuctileDamage: Equatable, Sendable {
    package let d1, d2, d3, d4, d5: Double
    /// Where the constants came from, in plain words, and whether they are borrowed.
    package let source: String
    package let isBorrowed: Bool

    /// Smallest failure strain allowed (guess). Keeps a wild fit from failing an element on its first plastic step.
    package static let minimumFailureStrain = 0.02
    /// Triaxiality cutoff: below it (strong compression) a metal does not tear.
    package static let triaxialityCutoff = -1.0 / 3.0
    /// Final opening of a torn face, m (GUESS, 0.05 mm). The tearing energy of a face is ½ × traction at tearing × this.
    /// Almost all of the energy a tear takes is the plastic work before it, already booked as heat and stored work.
    package static let tearOpening = 5e-5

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
        source: "OFHC copper, Johnson and Cook 1985 (D1-D3 via Thissell et al. 2002; D4, D5 unchecked)", isBorrowed: false)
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
        source: "7075-T6, Brar, Joshi and Harris 2009 abstract (D1-D3 order inferred)", isBorrowed: false)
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
