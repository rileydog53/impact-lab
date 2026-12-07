import Foundation

/// Cited Johnson-Cook heat-softening constants for the metals added from the materials sheet (phase 2, 2026-12-07).
/// Taken from research/jc-constants/JC_CONSTANTS.csv (read 2026-12-05, not re-checked here). They replace the
/// class-typical placeholder (m 1.0, C 0.02) for these metals only. Only m, C, the reference rate and the fit's own
/// temperatures are used; the stress-strain curve still comes from the Library row. Each fit is only trusted inside the
/// range it was made in; lead and AZ31B keep the placeholder (lead has no readable fit; the AZ31B fit is warm and slow only,
/// with its C and m not checked against the paper's table).
extension MaterialHeat {
    struct SheetSoftening {
        let exponent: Double, rate: Double, referenceRate: Double, roomK: Double, meltK: Double
        let status: String, citation: String
    }

    static let sheetSoftening: [String: SheetSoftening] = [
        "steel-4340-hardened": .init(exponent: 1.03, rate: 0.014, referenceRate: 1.0, roomK: 294.0, meltK: 1793, status: "sourced",
            citation: "Johnson and Cook 1983 (Rockwell C 30 temper), cross-checked against Bertarelli 2016 and Banerjee 2005. Harder tempers need their own fits; above about 1040 K a phase change changes m."),
        "steel-very-hard-500": .init(exponent: 1.0, rate: 0.001, referenceRate: 2e-4, roomK: 294.0, meltK: 1700, status: "typical value",
            citation: "Tria and Trebinski 2015 (ARMSTAL 500, one paper). m = 1 is an assumed linear softening, not measured; melting taken from the sheet."),
        "aluminum-5083-h131": .init(exponent: 0.859, rate: 0.001, referenceRate: 5e-4, roomK: 296.0, meltK: 900, status: "typical value",
            citation: "Clausen et al. 2004 as quoted by Rusinek and Rodriguez-Martinez 2009 (secondary). Rate term is the modified form (negligible difference at C = 0.001); fit range about 300 to 1500 per second."),
        "tungsten-heavy-alloy-93": .init(exponent: 1.0, rate: 0.016, referenceRate: 1.0, roomK: 294.0, meltK: 1723, status: "sourced",
            citation: "Johnson and Cook 1983 (90W-7Ni-3Fe; the Library alloy is 93% W). Torsion tests only, m = 1 assumed, not measured."),
        "nickel-superalloy-718": .init(exponent: 1.29, rate: 0.0045, referenceRate: 1.0, roomK: 294.15, meltK: 1533.15, status: "typical value",
            citation: "Iturbe et al. 2017 (one paper, Gleeble compression 21 to 1050 C, 1 to 100 per second). Melting taken from the sheet because the paper gives none."),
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
