import Foundation

/// Cited Johnson-Cook heat-softening constants for the metals added from the materials sheet (phase 2, 2026-12-07).
/// Taken from research/jc-constants/JC_CONSTANTS.csv (read 2026-12-05, not re-checked here). They replace the
/// class-typical placeholder (m 1.0, C 0.02) for these metals only. Only m, C, the reference rate and the fit's own
/// temperatures are used; the stress-strain curve still comes from the Library row. Each fit is only trusted inside the
/// range it was made in; lead keeps the placeholder (no verified Johnson-Cook fit near 1000 per second exists in what was read).
extension MaterialHeat {
    struct SheetSoftening {
        let exponent: Double, rate: Double, referenceRate: Double, roomK: Double, meltK: Double
        let status: String, citation: String
    }

    static let sheetSoftening: [String: SheetSoftening] = [
        "steel-4340-hardened": .init(exponent: 1.03, rate: 0.014, referenceRate: 1.0, roomK: 294.0, meltK: 1793, status: "sourced",
            citation: "Johnson and Cook 1983 (room temperature 294 K ASSUMED, the paper does not print it; Rockwell C 30 temper), cross-checked against Bertarelli 2016 and Banerjee 2005. Harder tempers need their own fits; above about 1040 K a phase change changes m."),
        "steel-very-hard-500": .init(exponent: 1.0, rate: 0.001, referenceRate: 2e-4, roomK: 294.0, meltK: 1700, status: "typical value",
            citation: "Tria and Trebinski 2015 (ARMSTAL 500, one paper; room temperature 294 K and melting 1700 K assumed, the paper prints neither). m = 1 is an assumed linear softening, not measured; melting taken from the sheet."),
        "aluminum-5083-h131": .init(exponent: 0.859, rate: 0.001, referenceRate: 5e-4, roomK: 296.0, meltK: 900, status: "typical value",
            citation: "Clausen et al. 2004 as quoted by Rusinek and Rodriguez-Martinez 2009 (secondary). The quoted fit is for the H116 temper, the Library row is H131 (both strain-hardened, close but not identical). Rate term is the modified form (negligible difference at C = 0.001); fit range about 300 to 1500 per second at room temperature and above. The run does not check the range: slower or faster loading extrapolates."),
        "tungsten-heavy-alloy-93": .init(exponent: 1.0, rate: 0.016, referenceRate: 1.0, roomK: 294.0, meltK: 1723, status: "sourced",
            citation: "Johnson and Cook 1983 (room temperature 294 K ASSUMED, not printed; 90W-7Ni-3Fe; the Library alloy is 93% W). Torsion tests only, m = 1 assumed, not measured."),
        "magnesium-az31b-h24": .init(exponent: 1.550, rate: 0.013, referenceRate: 1.0, roomK: 298.0, meltK: 905, status: "typical value",
            citation: "Hasenpouth 2010 (Waterloo MASc thesis, H24 sheet, rolling direction, Table 5.1), values read by Joseph from the thesis and repeated in Sun 2022. Fit range 0.003 to 1500 per second, room temperature up to 300 C; rate sensitivity changes above about 100 per second and the run does not check the range. The thesis does not verify the H24 reference rate (Sun says 0.001 per second): 1 per second is an ASSUMED value, as the annealed sheet's appendix uses; a different choice shifts the rate term by about 9%."),
        "nickel-superalloy-718": .init(exponent: 1.29, rate: 0.0045, referenceRate: 1.0, roomK: 294.15, meltK: 1533.15, status: "typical value",
            citation: "Iturbe et al. 2017 (one paper, Gleeble compression 21 to 1050 C, 1 to 100 per second). Melting taken from the sheet because the paper gives none. Range is not checked at run time: outside 1 to 100 per second or 21 to 1050 C it extrapolates."),
    ]

    /// This heat data with the cited softening constants, or itself unchanged when the material has none.
    func withSheetSoftening(id: String) -> MaterialHeat {
        guard let s = Self.sheetSoftening[id] else { return self }
        return MaterialHeat(specificHeat: specificHeat, melting: melting,
                            softeningExponent: .init(s.exponent, s.status), rateConstant: .init(s.rate, s.status),
                            heatFraction: heatFraction,
                            softening: .init(exponent: s.exponent, rateConstant: s.rate, referenceTemperature: s.roomK,
                                             meltingTemperature: s.meltK, isEnabled: true, referenceRate: s.referenceRate),
                            sourceName: sourceName, source: source,
                            note: "Specific heat and the low end of the melting range, as given in the materials sheet. Softening constants from research/jc-constants/JC_CONSTANTS.csv (loaded 2026-12-07): " + s.citation)
    }
}
