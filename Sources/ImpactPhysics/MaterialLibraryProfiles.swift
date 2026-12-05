import Foundation

/// The Material Library as the app shows it: the four reference metals (unchanged, so every check and scenario
/// that iterates `references` keeps its old meaning) plus more literature-sourced materials. Values follow the
/// project rule: literature first, two sources that agree, or the average of the two closest of three.
/// Sources and arithmetic: docs/laminate-material-profiles.md and docs/library-materials.md.
extension MaterialProfile {
    /// Everything the Library offers, in display order.
    public static let library: [MaterialProfile] = references + [titanium64, brassC260] + everydayMetals + nonMetals + addedFromSheet

    /// Everyday engineering metals added 2026-11-29: they bend for good.
    public static let everydayMetals: [MaterialProfile] = [steel1045, aluminium7075, aluminium5052, ductileIron,
                                                           titaniumGrade2]

    /// Materials that spring back and break rather than bend: glass, ceramics and grey cast iron.
    public static let brittle: [MaterialProfile] = [sodaLimeGlass, borosilicateGlass, greyIron, alumina,
                                                    siliconCarbide, zirconia]

    /// Softer materials that spring back: plastics, rubber, wood and fibre.
    public static let soft: [MaterialProfile] = [carbonFabric, structuralEpoxy, polycarbonate, pvbInterlayer,
                                                 naturalRubber, oakAlongGrain]

    public static let nonMetals: [MaterialProfile] = brittle + soft

    /// A Library profile by its own id or, for a user's edited copy, by the id it was copied from.
    public static func libraryProfile(for provenance: MaterialProvenance?) -> MaterialProfile? {
        guard let provenance else { return nil }
        let key = provenance.referenceID ?? provenance.id
        return library.first { $0.id == key }
    }

    /// Materials with no permanent bending in this app: they spring back fully (and crack, if cracking is on).
    public var springsBackOnly: Bool { Self.springsBackIDs.contains(provenance.referenceID ?? id) }

    /// The kind of material, used to group the Library and the material menus.
    public enum Group: String, CaseIterable, Sendable {
        case metals = "Metals: bend for good"
        case brittle = "Glass, ceramics, grey iron: crack, don't bend"
        case soft = "Plastics, rubber, wood, fibre: spring back"

        /// A short heading for narrow lists.
        public var shortTitle: String {
            switch self {
            case .metals: "Metals"
            case .brittle: "Glass, ceramics, grey iron"
            case .soft: "Plastics, rubber, wood, fibre"
            }
        }
    }

    public var group: Group {
        let key = provenance.referenceID ?? id
        if Self.brittle.contains(where: { $0.id == key }) || Self.addedBrittle.contains(where: { $0.id == key }) { return .brittle }
        if Self.soft.contains(where: { $0.id == key }) || Self.addedSoft.contains(where: { $0.id == key }) { return .soft }
        return .metals
    }

    /// The everyday name shown first in the app; the technical grade stays in the source details.
    public var plainName: String {
        if provenance.isCustom { return name }
        return Self.plainNames[id] ?? name
    }

    /// How this material behaves, in plain words, with the technical name in brackets.
    public var behaviourSummary: String {
        springsBackOnly ? "Springs back to its shape (elastic)" : "Metal: bends for good past a point (J2 plasticity)"
    }

    /// The stress the app shows as "Bends for good at" for metals, or the listed breaking strength otherwise.
    public var listedStrength: Double { hardening.points[0].stress }

    private static let plainNames: [String: String] = [
        "structural-steel-a36": "Steel (structural, A36)",
        "stainless-304-annealed": "Stainless steel (304)",
        "aluminum-6061-t6": "Aluminium (6061-T6)",
        "copper-c11000-annealed": "Copper (soft, annealed)",
    ]
    // The materials added on 2026-11-25 and 2026-11-29 already carry everyday names.

    static let springsBackIDs: Set<String> = Set((nonMetals + addedBrittle + addedSoft).map(\.id))

    /// A material that only springs back. Its one-point "hardening table" holds the listed breaking strength for
    /// display; the body is always given an elastic response, so the table is never used by the calculation.
    static func elastic(_ id: String, _ name: String, family: String, condition: String,
                                young: Double, density: Double, poisson: Double, strength: Double,
                                source: String, url: String, evidence: String) -> Self {
        var material = Material(young: young * 1e9, density: density, poisson: poisson)
        material.provenance = MaterialProvenance(id: id, name: name, family: family, condition: condition,
                                                source: URL(string: url)!, sourceName: source, evidence: evidence,
                                                referenceID: nil)
        return Self(material: material, hardening: HardeningTable(points: [
            HardeningPoint(strain: 0, stress: strength * 1e6), HardeningPoint(strain: 0.12, stress: strength * 1e6),
        ]))
    }

    static func metal(_ id: String, _ name: String, family: String, condition: String,
                              young: Double, density: Double, poisson: Double,
                              source: String, url: String, evidence: String, flow: [(Double, Double)]) -> Self {
        var material = Material(young: young * 1e9, density: density, poisson: poisson)
        material.provenance = MaterialProvenance(id: id, name: name, family: family, condition: condition,
                                                source: URL(string: url)!, sourceName: source, evidence: evidence,
                                                referenceID: nil)
        return Self(material: material, hardening: HardeningTable(points: flow.map {
            HardeningPoint(strain: $0.0, stress: $0.1 * 1e6)
        }))
    }

    // MARK: Metals (new). Values: docs/library-materials.md.

    public static let titanium64 = metal("titanium-ti6al4v-annealed", "Titanium (Ti-6Al-4V)",
        family: "Titanium alloy", condition: "Grade 5, annealed, room temperature",
        young: TitaniumValues.young, density: TitaniumValues.density, poisson: TitaniumValues.poisson,
        source: TitaniumValues.sourceName, url: TitaniumValues.url, evidence: TitaniumValues.evidence,
        flow: TitaniumValues.flow)

    public static let brassC260 = metal("brass-c26000-annealed", "Brass (cartridge, C26000)",
        family: "Copper-zinc alloy (70/30)", condition: "Annealed, room temperature",
        young: BrassValues.young, density: BrassValues.density, poisson: BrassValues.poisson,
        source: BrassValues.sourceName, url: BrassValues.url, evidence: BrassValues.evidence,
        flow: BrassValues.flow)

    // MARK: Everyday engineering metals (2026-11-29). Values: docs/library-materials.md, sections 7-11.

    public static let steel1045 = metal("steel-1045-hot-rolled", "Steel (medium carbon, 1045)",
        family: "Medium-carbon steel (machine parts, shafts)", condition: "Hot rolled, room temperature",
        young: Steel1045Values.young, density: Steel1045Values.density, poisson: Steel1045Values.poisson,
        source: Steel1045Values.sourceName, url: Steel1045Values.url, evidence: Steel1045Values.evidence,
        flow: Steel1045Values.flow)

    public static let aluminium7075 = metal("aluminum-7075-t6", "Aluminium (strong, 7075-T6)",
        family: "High-strength aluminium-zinc alloy (aircraft, bike parts)", condition: "T6 heat treated, room temperature",
        young: Aluminium7075Values.young, density: Aluminium7075Values.density, poisson: Aluminium7075Values.poisson,
        source: Aluminium7075Values.sourceName, url: Aluminium7075Values.url, evidence: Aluminium7075Values.evidence,
        flow: Aluminium7075Values.flow)

    public static let aluminium5052 = metal("aluminum-5052-h32", "Aluminium sheet (5052-H32)",
        family: "Aluminium-magnesium sheet alloy (boxes, boat parts)", condition: "H32 half hard, room temperature",
        young: Aluminium5052Values.young, density: Aluminium5052Values.density, poisson: Aluminium5052Values.poisson,
        source: Aluminium5052Values.sourceName, url: Aluminium5052Values.url, evidence: Aluminium5052Values.evidence,
        flow: Aluminium5052Values.flow)

    public static let ductileIron = metal("ductile-iron-65-45-12", "Cast iron, ductile (65-45-12)",
        family: "Ductile (nodular) cast iron (pipes, crankshafts)", condition: "As cast, room temperature",
        young: DuctileIronValues.young, density: DuctileIronValues.density, poisson: DuctileIronValues.poisson,
        source: DuctileIronValues.sourceName, url: DuctileIronValues.url, evidence: DuctileIronValues.evidence,
        flow: DuctileIronValues.flow)

    public static let titaniumGrade2 = metal("titanium-grade2-annealed", "Titanium, pure (Grade 2)",
        family: "Commercially pure titanium", condition: "Annealed, room temperature",
        young: TitaniumGrade2Values.young, density: TitaniumGrade2Values.density, poisson: TitaniumGrade2Values.poisson,
        source: TitaniumGrade2Values.sourceName, url: TitaniumGrade2Values.url, evidence: TitaniumGrade2Values.evidence,
        flow: TitaniumGrade2Values.flow)

    // MARK: Glass, ceramics and grey iron (2026-11-29). Values: docs/library-materials.md, sections 12-16.

    public static let greyIron = elastic("grey-iron-class30", "Cast iron, grey (class 30)",
        family: "Grey cast iron (engine blocks, brake discs, pans)", condition: "As cast, room temperature",
        young: GreyIronValues.young, density: GreyIronValues.density, poisson: GreyIronValues.poisson,
        strength: GreyIronValues.strength,
        source: GreyIronValues.sourceName, url: GreyIronValues.url, evidence: GreyIronValues.evidence)

    public static let borosilicateGlass = elastic("borosilicate-glass", "Lab glass (borosilicate)",
        family: "Borosilicate glass (Borofloat 33, Pyrex 3.3)", condition: "Annealed, room temperature",
        young: BorosilicateValues.young, density: BorosilicateValues.density, poisson: BorosilicateValues.poisson,
        strength: BorosilicateValues.strength,
        source: BorosilicateValues.sourceName, url: BorosilicateValues.url, evidence: BorosilicateValues.evidence)

    public static let alumina = elastic("alumina-995", "Ceramic, alumina (99.5%)",
        family: "Aluminium oxide technical ceramic", condition: "Sintered, room temperature",
        young: AluminaValues.young, density: AluminaValues.density, poisson: AluminaValues.poisson,
        strength: AluminaValues.strength,
        source: AluminaValues.sourceName, url: AluminaValues.url, evidence: AluminaValues.evidence)

    public static let siliconCarbide = elastic("silicon-carbide-sintered", "Ceramic, silicon carbide",
        family: "Pressureless sintered silicon carbide", condition: "Sintered, room temperature",
        young: SiliconCarbideValues.young, density: SiliconCarbideValues.density, poisson: SiliconCarbideValues.poisson,
        strength: SiliconCarbideValues.strength,
        source: SiliconCarbideValues.sourceName, url: SiliconCarbideValues.url, evidence: SiliconCarbideValues.evidence)

    public static let zirconia = elastic("zirconia-3y-tzp", "Ceramic, zirconia (tough)",
        family: "Yttria-stabilised zirconia (3Y-TZP)", condition: "Sintered, room temperature",
        young: ZirconiaValues.young, density: ZirconiaValues.density, poisson: ZirconiaValues.poisson,
        strength: ZirconiaValues.strength,
        source: ZirconiaValues.sourceName, url: ZirconiaValues.url, evidence: ZirconiaValues.evidence)

    // MARK: Non-metals. Glass, PVB and carbon fabric: docs/laminate-material-profiles.md (already used by the presets).

    public static let carbonFabric = elastic("carbon-fibre-epoxy-fabric", "Carbon fibre (woven, epoxy)",
        family: "Carbon-fibre/epoxy 0/90 fabric laminate", condition: "Standard-modulus fabric, 50% fibre, room temperature",
        young: 70, density: 1600, poisson: 0.10, strength: 600,
        source: "ACP Composites property table (2014)",
        url: "https://acpcomposites.com/wp-content/uploads/2024/05/Mechanical-Properties-of-Carbon-Fiber-Composite-Materials.pdf",
        evidence: "Stiffness along either fibre direction, used in every direction here (the app's materials are the same in all directions), so it is too stiff off-axis. Single source. No crack resistance found.")

    public static let sodaLimeGlass = elastic("soda-lime-glass", "Window glass (soda-lime)",
        family: "Soda-lime silica float glass", condition: "Annealed, weathered, room temperature",
        young: 72, density: 2500, poisson: 0.23, strength: 41,
        source: "Pilkington ATS-129 (2013)",
        url: "https://www.pilkington.com/-/media/pilkington/site-content/usa/window-manufacturers/technical-bulletins/ats129propertiesofglass20130114.pdf",
        evidence: "Stiffness 72 GPa (Pilkington 72, Wikipedia 74, MakeItFrom 71), weight 2500 kg/m³, breaking strength 41 MPa mean (60 s load). Brittle: no permanent bending.")

    public static let pvbInterlayer = elastic("pvb-interlayer", "Safety-glass plastic (PVB)",
        family: "Polyvinyl butyral interlayer", condition: "3 s load, 20 °C (shortest sourced load time)",
        young: 0.033, density: 1070, poisson: 0.48, strength: 20,
        source: "AGC Stratobel PVB datasheet (2022)",
        url: "https://www.agc-yourglass.com/sites/default/files/2022-10/Material%20Properties%20of%20PVB%200722_EN_0.pdf",
        evidence: "33 MPa at a 3 s load; during an impact real PVB is far stiffer, so treat this as a soft lower bound. Squish sideways lowered from 0.5 to the app's limit 0.48. Never cracks here.")

    public static let structuralEpoxy = elastic("epoxy-bulk", "Epoxy (hard glue/resin)",
        family: "Cured bisphenol-A epoxy, unfilled", condition: "Room temperature",
        young: EpoxyValues.young, density: EpoxyValues.density, poisson: EpoxyValues.poisson, strength: EpoxyValues.strength,
        source: EpoxyValues.sourceName, url: EpoxyValues.url, evidence: EpoxyValues.evidence)

    public static let polycarbonate = elastic("polycarbonate", "Polycarbonate (clear tough plastic)",
        family: "Polycarbonate, general purpose", condition: "Room temperature",
        young: PolycarbonateValues.young, density: PolycarbonateValues.density, poisson: PolycarbonateValues.poisson,
        strength: PolycarbonateValues.strength,
        source: PolycarbonateValues.sourceName, url: PolycarbonateValues.url, evidence: PolycarbonateValues.evidence)

    public static let naturalRubber = elastic("natural-rubber", "Rubber (natural)",
        family: "Vulcanised natural rubber", condition: "Small stretch, room temperature",
        young: RubberValues.young, density: RubberValues.density, poisson: RubberValues.poisson, strength: RubberValues.strength,
        source: RubberValues.sourceName, url: RubberValues.url, evidence: RubberValues.evidence)

    public static let oakAlongGrain = elastic("oak-along-grain", "Oak wood (along the grain)",
        family: "Hardwood, oak", condition: "About 12% moisture, loaded along the grain",
        young: OakValues.young, density: OakValues.density, poisson: OakValues.poisson, strength: OakValues.strength,
        source: OakValues.sourceName, url: OakValues.url, evidence: OakValues.evidence)
}

extension AssemblyPart {
    /// Typed starting crack resistance for a Library material with no sourced value, in J/m². A starting point
    /// for the user to change, not a material value; the editor says so next to it.
    public static let typedCrackResistanceStart = 1000.0

    /// Crack settings when cracking is switched on for a Library material: its sourced estimate, or, when it has
    /// none, a start for the user to change (its highest listed stress and `typedCrackResistanceStart`), with no
    /// source attached so the editor marks the numbers as typed.
    public static func startingFracture(for profile: MaterialProfile) -> MaterialFractureSettings {
        if let estimate = profile.defaultFracture { return estimate }
        var settings = MaterialFractureSettings()
        settings.strength = profile.hardening.points.last?.stress ?? profile.listedStrength
        settings.energy = typedCrackResistanceStart
        return settings
    }

    /// Crack settings when cracking is switched on for a material with typed numbers: the old default
    /// (crack starts at 3% of the stiffness, 7 J/m²) written as a real strength in pascals, so the crack
    /// resistance box is no longer capped at 50 J/m². Equal to the old fraction-of-stiffness default, which
    /// replays identically (checked by ImpactCheck --materials), up to the 4 GPa strength limit.
    public static func customStartingFracture(young: Double) -> MaterialFractureSettings {
        var settings = MaterialFractureSettings()
        settings.strength = min(MaterialFractureSettings.absoluteStrengthRange.upperBound,
                                max(MaterialFractureSettings.absoluteStrengthRange.lowerBound, young * settings.strengthFraction))
        return settings
    }
}
