import Foundation

/// Heat data for a Library metal (heating plan stage H1). Specific heat and melting feed the illustrative
/// Warming view (`IllustrativeHeating`, stage H2); nothing here changes a run. Each number and where it came from is in
/// docs/library-materials.md, section 17.
///
/// Status words, shown next to each value in the Library:
/// - "sourced": a value for this alloy, agreeing within about 5% with a second source.
/// - "typical value": a value for the material family (for example "aluminium alloys"), or for this alloy from
///   one source only.
/// - "estimated": borrowed from a close relative (for example the 1006 steel constants for A36).
/// - "not yet sourced": no value; the stage that needs it stays off for this material.
public struct MaterialHeat: Equatable, Sendable {
    public struct Value: Equatable, Sendable {
        public let number: Double?
        public let status: String
        init(_ number: Double?, _ status: String) { self.number = number; self.status = status }
    }

    /// Specific heat, J/(kg·K). Shown as "Heats up by".
    public let specificHeat: Value
    /// Temperature where it starts to melt, kelvin. For alloys that melt over a range, the low end. Shown as "Starts to melt at".
    public let melting: Value
    /// Johnson-Cook thermal softening exponent m (flow stress × (1 − T*^m)), for stage H3. Shown as "Softens when hot".
    public let softeningExponent: Value
    /// Johnson-Cook strain-rate constant C, for a later stage.
    public let rateConstant: Value
    /// Taylor-Quinney fraction: the share of bending work that turns into heat, for stage H2.
    public let heatFraction: Value
    /// Johnson-Cook softening fit, with the reference and melting temperatures THAT fit used. These can differ from
    /// the Library's "starts to melt" value (copper: the fit used 1356 K, the Library says 1065 °C = 1338 K).
    public let softening: Softening?
    public let sourceName: String
    public let source: URL
    public let note: String

    /// Class-typical Johnson-Cook constants for a metal with no constants of its own: m = 1.0 and C = 0.02 sit in the
    /// middle of the published range for steels, copper and nickel alloys (Johnson and Cook 1983: m 0.8 to 1.1, C 0.01
    /// to 0.03). The fit melting point is the Library's "starts to melt". Always labelled "estimated"; a placeholder so
    /// no bending metal is left out, not a fit to this alloy.
    public static let classTypicalExponent = 1.0
    public static let classTypicalRate = 0.02

    func withClassTypicalSoftening() -> MaterialHeat {
        guard let melting = melting.number, specificHeat.number != nil else { return self }
        return MaterialHeat(specificHeat: specificHeat, melting: self.melting,
                            softeningExponent: .init(Self.classTypicalExponent, "estimated"),
                            rateConstant: .init(Self.classTypicalRate, "estimated"), heatFraction: heatFraction,
                            softening: .init(exponent: Self.classTypicalExponent, rateConstant: Self.classTypicalRate,
                                             referenceTemperature: Self.referenceTemperature, meltingTemperature: melting, isEnabled: true),
                            sourceName: sourceName, source: source,
                            note: note + " Softening constants are a class-typical placeholder for metals (m 1.0, C 0.02, from the range Johnson and Cook 1983 report for steels, copper and nickel alloys), not a fit to this alloy.")
    }

    public struct Softening: Equatable, Sendable {
        public let exponent: Double
        public let rateConstant: Double
        /// T0 of the fit, kelvin.
        public let referenceTemperature: Double
        /// Tm of the fit, kelvin.
        public let meltingTemperature: Double
        /// Whether the "Heat softening" switch does anything for this material yet. Every metal that bends (own constants where found, else the class-typical placeholder).
        public let isEnabled: Bool
        /// Strain rate (1/s) the rate constant C was fitted at, when the source gives one; nil means the usual 1/s.
        public var referenceRate: Double? = nil
    }

    /// Room temperature the Library values describe, kelvin (Banerjee 2005 uses T0 = 294 K).
    public static let referenceTemperature = 294.0
    /// The share of bending work assumed to become heat. Banerjee 2005 assumes 0.9; not a universal constant.
    public static let assumedHeatFraction = Value(0.9, "estimated")

    public static let statuses: Set<String> = ["sourced", "typical value", "estimated", "not yet sourced"]

    package var isValid: Bool {
        let values = [specificHeat, melting, softeningExponent, rateConstant, heatFraction]
        return values.allSatisfy { Self.statuses.contains($0.status) && (($0.number == nil) == ($0.status == "not yet sourced")) }
            && (100...2000).contains(specificHeat.number ?? 0) && (500...4000).contains(melting.number ?? 0)
            && (softeningExponent.number.map { (0.1...3).contains($0) } ?? true)
            && (rateConstant.number.map { (0...0.2).contains($0) } ?? true)
            && (heatFraction.number.map { (0...1).contains($0) } ?? true)
            && source.scheme == "https" && !sourceName.isEmpty && !note.isEmpty
    }
}

extension MaterialProfile {
    /// Heat data for this material, or nil for glass, ceramics, plastics, rubber, wood and fibre, which do not
    /// bend for good and so would not warm up from bending in this app. A user's copy shows the original's data.
    public var heat: MaterialHeat? {
        guard !springsBackOnly else { return nil }
        let key = provenance.referenceID ?? id
        guard let data = Self.heatData[key] ?? Self.sheetHeat[key].map({ $0.withSheetSoftening(id: key) }) else { return nil }
        return data.softening == nil ? data.withClassTypicalSoftening() : data
    }

    private static func celsius(_ value: Double) -> Double { value + 273.15 }

    private static func heat(cp: Double, _ cpStatus: String, meltsC: Double, _ meltStatus: String,
                             m: Double? = nil, c: Double? = nil, _ jcStatus: String = "not yet sourced",
                             fitMeltingK: Double? = nil, enabled: Bool = false, referenceRate: Double? = nil,
                             heatFraction: MaterialHeat.Value = MaterialHeat.assumedHeatFraction,
                             source: String, url: String, note: String) -> MaterialHeat {
        MaterialHeat(specificHeat: .init(cp, cpStatus), melting: .init(celsius(meltsC), meltStatus),
                     softeningExponent: .init(m, m == nil ? "not yet sourced" : jcStatus),
                     rateConstant: .init(c, c == nil ? "not yet sourced" : jcStatus),
                     heatFraction: heatFraction,
                     softening: (m != nil && c != nil && fitMeltingK != nil)
                         ? .init(exponent: m!, rateConstant: c!, referenceTemperature: MaterialHeat.referenceTemperature,
                                 meltingTemperature: fitMeltingK!, isEnabled: enabled, referenceRate: referenceRate) : nil,
                     sourceName: source, source: URL(string: url)!, note: note)
    }

    /// Copper's share of bending work that becomes heat at impact rates (Dec 2026): 0.6, one checked source (Rittel et
    /// al. 2012, polycrystal 0.5-0.7 in the dynamic regime), so "typical value". Every other metal keeps the assumed 0.9.
    static let copperHeatShare = MaterialHeat.Value(0.6, "typical value")

    private static let toolbox = "Engineering ToolBox; MISUMI melting points"
    private static let toolboxURL = "https://www.engineeringtoolbox.com/specific-heat-metals-d_152.html"
    private static let steelNote = "Carbon-steel family values: specific heat 478 J/kg·K is the average of Engineering ToolBox (490) and Wikipedia (466); starts to melt at 1425 °C (Engineering ToolBox 1425-1540 °C, MISUMI 1425 °C)."

    static let heatData: [String: MaterialHeat] = [
        "structural-steel-a36": heat(cp: 478, "typical value", meltsC: 1425, "typical value",
            m: 0.917, c: 0.017, "sourced", fitMeltingK: 1773, enabled: true, referenceRate: 1.0, source: toolbox, url: toolboxURL,
            note: steelNote + " Softening constants from research/jc-constants/JC_CONSTANTS.csv (loaded 2026-12-06): A36 hot rolled, Schwer 2007 (secondary), reference rate 1/s."),
        "steel-1045-hot-rolled": heat(cp: 478, "typical value", meltsC: 1425, "typical value",
            m: 1.0, c: 0.0134, "typical value", fitMeltingK: 1763.15, enabled: true, source: toolbox, url: toolboxURL,
            note: steelNote + " Softening constants from research/jc-constants/JC_CONSTANTS.csv (loaded 2026-12-06): AISI 1045, Jaspers and Dautzenberg 2002 as quoted by Burns et al. 2012; the source gives no reference rate, so 1/s is assumed."),
        "stainless-304-annealed": heat(cp: 500, "typical value", meltsC: 1400, "typical value",
            m: 1.0, c: 0.0799, "typical value", fitMeltingK: 1673.15, enabled: true,
            source: "Wikipedia SAE 304 stainless steel", url: "https://en.wikipedia.org/wiki/SAE_304_stainless_steel",
            note: "Specific heat 500 J/kg·K and melting 1400-1450 °C from one source; Engineering ToolBox and MISUMI list generic stainless at 1510 °C. Softening constants from research/jc-constants/JC_CONSTANTS.csv (loaded 2026-12-06): AISI 304, Tatarintsev et al. as quoted by Pavlovic et al. 2026 (middle of six published sets); the source gives no reference rate or melting temperature, so 1/s and the Library melting start are used."),
        "aluminum-6061-t6": heat(cp: 897, "sourced", meltsC: 585, "typical value",
            m: 1.34, c: 0.002, "estimated", fitMeltingK: 925, enabled: true,
            source: "Wikipedia 6061 aluminium alloy; Engineering ToolBox", url: "https://en.wikipedia.org/wiki/6061_aluminium_alloy",
            note: "Specific heat 897 J/kg·K (Wikipedia 6061; general aluminium 897-910 elsewhere). Starts to melt at 585 °C from one source; MISUMI lists aluminium alloys at 640 °C. Softening constants (m 1.34, C 0.002, fit melting 925 K) are the widely repeated Lesuer fit for 6061-T6, read from secondary sources only (two agreed on m and C; fit melting temperature quoted as 925 K in one and 582 °C in another), so treated as estimated. Aluminium is only mildly rate sensitive, so C is small."),
        "aluminum-7075-t6": heat(cp: 900, "typical value", meltsC: 477, "typical value",
            m: 1.56, c: 0.059, "typical value", fitMeltingK: 750.15, enabled: true,
            source: "Wikipedia 7075 aluminium alloy; Engineering ToolBox; HyperPhysics", url: "https://en.wikipedia.org/wiki/7075_aluminium_alloy",
            note: "Specific heat is the general aluminium value (Engineering ToolBox 910, Wikipedia 897, HyperPhysics 900); Wikipedia's 7075 page gives 715, which disagrees with all three. Starts to melt at 477 °C (Wikipedia 7075), inside Engineering ToolBox's 463-671 °C range for aluminium alloys. Softening constants from research/jc-constants/JC_CONSTANTS.csv (loaded 2026-12-06): 7075-T6, Brar, Joshi and Harris 2009 (abstract); no reference rate or melting temperature given, so 1/s and the Library melting start are used."),
        "aluminum-5052-h32": heat(cp: 880, "sourced", meltsC: 607, "typical value",
            m: 1.0, c: 0.005761, "typical value", fitMeltingK: 880.15, enabled: true, referenceRate: 0.001,
            source: "Wikipedia 5052 aluminium alloy; Engineering ToolBox", url: "https://en.wikipedia.org/wiki/5052_aluminium_alloy",
            note: "Specific heat 880 J/kg·K (Wikipedia 5052; general aluminium 897-910). Starts to melt at 607 °C from one source; MISUMI lists aluminium alloys at 640 °C. Softening constants from research/jc-constants/JC_CONSTANTS.csv (loaded 2026-12-06): 5052-H34, Al-Khafaji, Davoodi and Niknam 2024, reference rate 0.001/s; m = 1 is assumed by the source; melting temperature is the Library melting start."),
        "copper-c11000-annealed": heat(cp: 385, "sourced", meltsC: 1065, "sourced",
            m: 1.09, c: 0.025, "sourced", fitMeltingK: 1356, enabled: true,
            heatFraction: copperHeatShare, source: "Copper Development Association C11000; Johnson and Cook 1983",
            url: "https://alloys.copper.org/alloy/C11000",
            note: "Specific heat 0.092 Btu/lb·°F = 385 J/kg·K (CDA; Wikipedia 385, HyperPhysics 386). Starts to melt at 1065 °C, fully at 1083 °C (CDA; pure copper 1084-1085 °C elsewhere). Softening constants for OFHC copper from Johnson and Cook 1983, repeated by Banerjee 2005. Heat share 0.6 (not the usual 0.9): the middle of 0.5-0.7 measured for polycrystalline copper at high strain rate by Rittel et al., Acta Mater. 60 (2012) 3719 (checked in the paper 2026-12-06); other high-rate copper tests give 0.3-0.85, slow twisting tests about 0.9. See research/fragment-heat/FRAGMENT_HEAT.md."),
        "brass-c26000-annealed": heat(cp: 377, "sourced", meltsC: 916, "sourced",
            m: 1.68, c: 0.009, "estimated", fitMeltingK: 1189, enabled: true, source: "Copper Development Association C26000; Johnson and Cook 1983",
            url: "https://alloys.copper.org/alloy/C26000",
            note: "Specific heat 0.09 Btu/lb·°F = 377 J/kg·K (CDA; Engineering ToolBox 377, HyperPhysics 380). Starts to melt at 916 °C, fully at 954 °C (CDA; yellow brass 905-932 °C elsewhere). Softening constants for cartridge brass from Johnson and Cook 1983, one paper, not cross-checked."),
        "ductile-iron-65-45-12": heat(cp: 460, "typical value", meltsC: 1150, "sourced",
            m: 0.55, c: 0.060, "estimated", fitMeltingK: 1811, enabled: true, source: toolbox, url: "https://www.engineeringtoolbox.com/melting-temperature-metals-d_860.html",
            note: "Specific heat is Engineering ToolBox's general cast-iron value. Starts to melt at 1150 °C (Engineering ToolBox 1149, MISUMI 1150). Softening constants borrowed from Armco iron (Johnson and Cook 1983)."),
        "titanium-ti6al4v-annealed": heat(cp: 531, "typical value", meltsC: 1668, "typical value",
            m: 1.1, c: 0.014, "sourced", fitMeltingK: 1878, enabled: true, referenceRate: 1.0,
            source: toolbox, url: toolboxURL,
            note: "Pure-titanium values: specific heat 531 J/kg·K is the average of Engineering ToolBox (540) and Wikipedia (523); melting 1668 °C (MISUMI; Engineering ToolBox 1670). No Ti-6Al-4V-specific value found yet; the alloy starts to melt somewhat lower. Softening constants from research/jc-constants/JC_CONSTANTS.csv (loaded 2026-12-06): Ti-6Al-4V annealed, Lesuer 2000 (LLNL/FAA), cross-checked against Kay 2003."),
        "titanium-grade2-annealed": heat(cp: 531, "sourced", meltsC: 1668, "sourced",
            source: toolbox, url: toolboxURL,
            note: "Grade 2 is nearly pure titanium. Specific heat 531 J/kg·K: average of Engineering ToolBox (540) and Wikipedia (523). Starts to melt at 1668 °C (MISUMI; Engineering ToolBox 1670). No softening constants found yet."),
    ]
}
