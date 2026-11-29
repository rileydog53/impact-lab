import Foundation

// Literature values for the materials added to the Library on 2026-11-25. Each number and its arithmetic
// (average of two sources that agree, or of the two closest of three) is in docs/library-materials.md.
// Units: GPa, kg/m³, MPa. Toughness values are experimental. Post-yield hardening of the new metals is
// illustrative: a straight line from yield to the tensile strength at 12% plastic strain, because no source
// gave a measured flow curve (the same convention as the existing metals' "illustrative" hardening).

enum TitaniumValues {
    static let young = 111.0, density = 4450.0, poisson = 0.341
    static let flow: [(Double, Double)] = [(0, 890), (0.12, 938)]
    static let sourceName = "Wikipedia Ti-6Al-4V; AeroSpace Metals Grade 5 annealed datasheet"
    static let url = "https://en.wikipedia.org/wiki/Ti-6Al-4V"
    static let evidence = "Weight, stiffness, squish and 890 MPa yield: average of Wikipedia and the AeroSpace Metals datasheet, which agree. Tensile strength 938 MPa. Hardening between them is illustrative."
}

enum BrassValues {
    static let young = 110.0, density = 8555.0, poisson = 0.31
    static let flow: [(Double, Double)] = [(0, 107), (0.12, 327)]
    static let sourceName = "Copper Development Association C26000; MakeItFrom C26000 OS050"
    static let url = "https://alloys.copper.org/alloy/C26000"
    static let evidence = "Annealed (OS050) yield 107 MPa and tensile strength 327 MPa from MakeItFrom and the CDA, which agree. Weight: average of the CDA 8530 and Wikipedia 8580 (MakeItFrom 8200 dropped). Squish sideways from one source. Hardening between yield and tensile strength is illustrative."
}

enum EpoxyValues {
    static let young = 2.86, density = 1300.0, poisson = 0.35, strength = 63.5
    static let sourceName = "MakeItFrom Epoxy; Princeton MAE 324 epoxy notes; PMC polymer tables"
    static let url = "https://www.makeitfrom.com/material-properties/Epoxy"
    static let evidence = "Unfilled cured resin. Stiffness: average of the two closest of five values (2.79 and 2.93 GPa). Breaking strength: average of 60 and 67 MPa (30 MPa outlier dropped). Varies a lot with hardener and cure. Brittle: no permanent bending."
    static let crackEnergy = 150.0
    static let crackURL = "https://spiral.imperial.ac.uk/bitstream/10044/1/32174/2/AJK.ECF.DC.pdf"
    static let crackCitation = "Bulk epoxy G_IC about 150 J/m²: average of 173 J/m² measured (Imperial College) and 130 J/m² from K_IC 0.65 MPa√m (one source). Strength 63.5 MPa as listed. See docs/library-materials.md."
}

enum PolycarbonateValues {
    static let young = 2.4, density = 1205.0, poisson = 0.37, strength = 65.0
    static let sourceName = "Covestro Makrolon 2405 datasheet; Wikipedia Polycarbonate"
    static let url = "https://en.wikipedia.org/wiki/Polycarbonate"
    static let evidence = "Weight, stiffness and 65 MPa strength agree between the Makrolon datasheet and Wikipedia. Squish sideways from one source. Real polycarbonate also bends for good past 65 MPa; here it springs back."
}

enum RubberValues {
    static let young = 0.003, density = 930.0, poisson = 0.48, strength = 20.0
    static let sourceName = "TSE Industries natural rubber properties; Wikipedia Young's modulus"
    static let url = "https://www.tse-industries.com/wp-content/uploads/Rubber-Material-Properties-Natural-Rubber.pdf"
    static let evidence = "Stiffness about 3 MPa, the middle of one source's 1-5 MPa; Wikipedia gives 10-100 MPa and no third source was found, so this is low confidence. Real rubber gets stiffer the more it is stretched. Squish sideways is really 0.4999; lowered to the app's limit 0.48."
}

enum OakValues {
    static let young = 12.2, density = 756.0, poisson = 0.369, strength = 51.0
    static let sourceName = "The Wood Database, White Oak; Carmona et al., BioResources 15 (2020)"
    static let url = "https://www.wood-database.com/white-oak/"
    static let evidence = "White oak at 12% moisture, along the grain. Stiffness from bending tests. Strength is the crushing strength along the grain (51 MPa); pulling strength along the grain was not found. Wood is much weaker and softer across the grain, which this app cannot show (its materials are the same in all directions)."
}

// Everyday engineering materials added 2026-11-29 (Joseph: steel, aluminium, iron, titanium, glass and
// representative ceramics). Same rule and conventions as above; numbers and arithmetic in
// docs/library-materials.md, sections 7-16. Metals harden in a straight line from yield to the tensile
// strength at 12% plastic strain (illustrative). Brittle materials spring back and break at the listed
// tensile strength when cracking is on.

enum Steel1045Values {
    static let young = 190.0, density = 7800.0, poisson = 0.29
    static let flow: [(Double, Double)] = [(0, 320), (0.12, 593)]
    static let sourceName = "MakeItFrom hot-rolled 1045; Alro 1045 hot rolled; Atlas Steels 1045"
    static let url = "https://www.makeitfrom.com/compare/Hot-Rolled-1045-Carbon-Steel/SAE-AISI-1015-G10150-Carbon-Steel"
    static let evidence = "Yield 320 MPa and tensile strength 593 MPa: averages of MakeItFrom (330, 620) and Alro (310, 565); Atlas Steels' minimums (300, 600) agree. Stiffness, weight and squish from MakeItFrom only. Hardening between yield and tensile strength is illustrative."
}

enum Aluminium7075Values {
    static let young = 71.0, density = 2810.0, poisson = 0.325
    static let flow: [(Double, Double)] = [(0, 491), (0.12, 566)]
    static let sourceName = "ASM/MatWeb 7075-T6 datasheet; MakeItFrom 7075-T6; Wikipedia 7075"
    static let url = "https://quickparts.com/wp-content/uploads/2024/05/Aluminum-7075.pdf"
    static let evidence = "Weight 2810 kg/m³ (MatWeb and Wikipedia agree). Stiffness 71 GPa, squish 0.325, yield 491 MPa and tensile strength 566 MPa: averages of MatWeb (71.7, 0.33, 503, 572) and MakeItFrom (70, 0.32, 480, 560). Hardening between them is illustrative."
    static let toughness = 25.0
}

enum Aluminium5052Values {
    static let young = 69.7, density = 2680.0, poisson = 0.33
    static let flow: [(Double, Double)] = [(0, 187), (0.12, 229)]
    static let sourceName = "MakeItFrom 5052-H32; Wikipedia 5052; Aalco 5052-H32 datasheet"
    static let url = "https://makeitfrom.com/material-properties/5052-H32-Aluminum"
    static let evidence = "Half-hard sheet. Weight 2680 kg/m³ (Wikipedia and Aalco agree). Stiffness 69.7 GPa: the two closest of 68, 69.3 and 70. Yield 187 MPa and tensile strength 229 MPa: averages of MakeItFrom (180, 230) and Wikipedia (193, 228). Hardening between them is illustrative."
}

enum DuctileIronValues {
    static let young = 170.0, density = 7100.0, poisson = 0.29
    static let flow: [(Double, Double)] = [(0, 340), (0.12, 490)]
    static let sourceName = "MakeItFrom ASTM 65-45-12; Alro 65-45-12 as cast"
    static let url = "https://makeitfrom.com/compare/ASTM-Grade-65-45-12-SAE-D4512-ISO-450-10-Ductile-Cast-Iron/Ductile-Nodular-Spheroidal-Cast-Iron"
    static let evidence = "Typical yield 340 MPa and tensile strength 490 MPa from MakeItFrom; Alro's minimums (310, 448) agree. Stiffness, weight and squish from MakeItFrom only. Cast iron with round graphite, so it bends before breaking, unlike grey iron. Hardening is illustrative."
    static let toughness = 23.0
}

enum TitaniumGrade2Values {
    static let young = 103.0, density = 4510.0, poisson = 0.32
    static let flow: [(Double, Double)] = [(0, 400), (0.12, 489)]
    static let sourceName = "MakeItFrom Grade 2 titanium; Upmet CP Grade 2; Carpenter CP Grade 2"
    static let url = "https://makeitfrom.com/material-properties/Grade-2-3.7035-R50400-Titanium"
    static let evidence = "Pure (commercially pure) titanium, annealed. Weight 4510 kg/m³ (Upmet and Carpenter agree). Stiffness 103 GPa (Upmet and Carpenter agree; MakeItFrom 110). Yield 400 MPa and tensile strength 489 MPa: averages of MakeItFrom (360, 420) and the middle of Upmet's typical ranges (440, 558); spread is wide. Squish from one source. Hardening is illustrative."
}

enum GreyIronValues {
    static let young = 98.5, density = 7150.0, poisson = 0.27, strength = 231.0, toughness = 15.0
    static let sourceName = "MakeItFrom ASTM 30 grey iron; Matmatch EN-GJL-200; Wikipedia Gray iron; MES gray iron data"
    static let url = "https://www.makeitfrom.com/material-properties/ASTM-Grade-30-or-200-ISO-200-EN-JL-1030-F12101-Grey-Cast-Iron"
    static let evidence = "Class 30 grey iron, as cast. Breaks at 231 MPa in tension (two closest of 240, 232, 230 and the 214 minimum). Stiffness 98.5 GPa: the two closest of 96.5, 100.5 and 117 (MakeItFrom's 180 dropped). Weight from Matmatch (MakeItFrom says 7500). Real grey iron is far stronger in compression than in tension and is not a straight spring; here it springs back and cracks."
}

enum BorosilicateValues {
    static let young = 64.0, density = 2230.0, poisson = 0.195, strength = 51.5, toughness = 0.785
    static let sourceName = "Schott Borofloat 33; Corning Pyrex 3.3; NIST glass data (Corning 7740); MakeItFrom"
    static let url = "https://www.schott.com/en-us/products/borofloat/technical-details"
    static let evidence = "Lab and oven glass. Weight 2230 kg/m³ and squish 0.195 (Schott and Corning agree). Stiffness 64 GPa (Schott and NIST agree). Breaking strength about 51.5 MPa, the middle of MakeItFrom's 34-69 MPa bending strength (one source). Like window glass, real strength depends on surface scratches."
}

enum AluminaValues {
    static let young = 370.0, density = 3940.0, poisson = 0.22, strength = 264.5, toughness = 4.5
    static let sourceName = "CoorsTek ceramic properties (99.5% alumina); NIST sintered alumina; MakeItFrom 99% alumina"
    static let url = "https://coorstek.com/media/4244/ceramic-material-properties.pdf"
    static let evidence = "99.5% alumina, a common technical ceramic. Stiffness 370 GPa and squish 0.22 (CoorsTek and MakeItFrom agree). Weight 3940 kg/m³: average of CoorsTek 3900 and NIST 3984, both 99.5%. Breaks at 264.5 MPa in tension (CoorsTek 262, NIST 267). Very stiff, so runs take more, smaller time steps."
}

enum SiliconCarbideValues {
    static let young = 418.0, density = 3100.0, poisson = 0.175, strength = 230.0, toughness = 4.25
    static let sourceName = "Saint-Gobain Hexoloy SA; NIST sintered SiC; MakeItFrom sintered SiC; CoorsTek"
    static let url = "https://www.ceramicsrefractories.saint-gobain.com/fr/files/3526/view"
    static let evidence = "Sintered silicon carbide, used in armour tiles and seals. Weight 3100 kg/m³ (Saint-Gobain and MakeItFrom agree). Stiffness 418 GPa: the two closest of 410-430. Squish 0.175: the mean of four values (0.14-0.21) that split evenly. Breaks at 230 MPa in tension (MakeItFrom 210, NIST 250). Very stiff and light, so runs take more, smaller time steps."
}

enum ZirconiaValues {
    static let young = 210.0, density = 6020.0, poisson = 0.28, strength = 450.0, toughness = 12.0
    static let sourceName = "CoorsTek zirconia materials (YTZP); MakeItFrom Y-TZP"
    static let url = "https://www.coorstek.com/media/4256/zirconia-materials.pdf"
    static let evidence = "Yttria-stabilised zirconia (3Y-TZP), the toughest common ceramic (knife blades, dental crowns). Weight 6020 kg/m³ and stiffness 210 GPa (CoorsTek; MakeItFrom agrees). Squish 0.28: average of 0.25 and 0.30. Breaks at 450 MPa in tension (MakeItFrom only; bending strength is 970-1240 MPa)."
}
