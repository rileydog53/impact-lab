#!/usr/bin/env python3
"""Turn a saved snapshot of Joseph's materials sheet into Sources/ImpactPhysics/MaterialSheetLibrary.swift.

Re-run when the sheet changes: save a fresh CSV snapshot into data/material-sheet/ (never write to the sheet itself),
then   python3 -I scripts/load_material_sheet.py data/material-sheet/<snapshot>.csv
Rules (Joseph): values load as given; a blank cell never blocks a row (a labelled typical value or "no effect yet");
columns the solver does not use yet are stored and ignored; energetics rows load as data only.
The existing 22 Library materials are never touched by this loader.
"""
import csv, re, sys, os, datetime

# sheet name -> app label. Neutral wording, no product names, no weapon or target framing.
SPEC = {
 "RHA Steel (MIL-DTL-12560)": ("steel-4340-hardened", "Steel, high-strength (4340)", "High-strength alloy steel (shafts, gears, heavy plate)", "Quenched and tempered, room temperature", "metal", "Two grades combined in one row; strength varies strongly with tempering and plate thickness."),
 "Armox 500T (MIL-DTL-46100 HHS)": ("steel-very-hard-500", "Steel, very hard (wear plate)", "Abrasion-resistant steel plate (about 500 Brinell)", "Heat-treated plate, room temperature", "metal", "Two grades combined in one row; values vary with plate thickness and heat treatment."),
 "5083 Aluminum": ("aluminum-5083-h131", "Aluminium (marine, 5083)", "Aluminium-magnesium alloy (ship hulls, tanks)", "H131 temper assumed, room temperature", "metal", "Marine tempers differ slightly."),
 "Tungsten Heavy Alloy (WHA)": ("tungsten-heavy-alloy-93", "Tungsten alloy (heavy)", "Tungsten-nickel-iron sintered alloy (93% tungsten)", "Sintered, room temperature", "metal", "Two-phase composite: the melting value is the binder's; tungsten itself melts near 3695 K."),
 "Lead (Pb)": ("lead-pure", "Lead", "Pure lead", "Room temperature", "metal", "Very soft, creeps and is rate-sensitive at room temperature."),
 "Magnesium (AZ31)": ("magnesium-az31b-h24", "Magnesium (AZ31)", "Magnesium alloy sheet", "H24 temper, room temperature", "metal", "Real magnesium yields differently in pull and push; treated the same here."),
 "Inconel 718": ("nickel-superalloy-718", "Nickel superalloy (718)", "Precipitation-hardened nickel alloy (hot engine parts)", "Solution treated and aged, room temperature", "metal", "Toughness is a representative value."),
 "Boron Carbide (B4C, Hot-Pressed)": ("boron-carbide-hot-pressed", "Ceramic, boron carbide", "Boron carbide technical ceramic", "Hot-pressed, room temperature", "brittle", "Hot-pressed grade. The strength listed is flexural (bending) strength, not direct tensile; direct tensile is lower. Conductivity is the manufacturer value, 90 W/m·K."),
 "Single-Crystal Alumina / Sapphire (alpha-Al2O3)": ("sapphire-alumina-crystal", "Sapphire (crystal alumina)", "Single-crystal aluminium oxide", "Room temperature", "brittle", "Stiffness depends on crystal direction (345-470 GPa); one average value is used."),
 "Tempered Soda-Lime Glass": ("soda-lime-glass-tempered", "Window glass, tempered", "Heat-strengthened soda-lime glass", "Tempered, room temperature", "brittle", "Strength includes the built-in surface squeeze; real tempered glass breaks into small pieces, which this model does not show."),
 "Concrete": ("concrete-normal", "Concrete", "Normal-weight concrete (about 35 MPa when squeezed)", "Cured, room temperature", "brittle", "Strength listed is tensile (pulling apart); concrete is much stronger when squeezed."),
 "UHMWPE (Dyneema)": ("polyethylene-fibre-uhmwpe", "Polyethylene fibre (ultra-high strength)", "Gel-spun ultra-high-molecular-weight polyethylene fibre", "Along the fibre, room temperature", "soft", "Fibre direction only; a real sheet or block is far weaker."),
 "Fiberglass (G10 / E-Glass Epoxy)": ("fibreglass-g10", "Fibreglass (G10, epoxy)", "Glass-fibre/epoxy laminate", "Woven laminate, room temperature", "soft", "Layered material treated as the same in every direction."),
 "HDPE": ("hdpe", "Plastic, HDPE", "High-density polyethylene", "Unfilled, room temperature", "soft", "Real HDPE bends for good past about 26 MPa; here it springs back."),
 "Acrylic (PMMA)": ("acrylic-pmma", "Acrylic (PMMA)", "Cast acrylic sheet", "Room temperature", "soft", "Brittle at room temperature."),
 "Kevlar (Aramid)": ("aramid-fibre", "Aramid fibre", "Aromatic polyamide (aramid) fibre", "Along the fibre, room temperature", "soft", "Fibre direction only; a real fabric is far weaker."),
}
ENERGETICS = {
 "TNT": "tnt", "C-4": "c4", "Composition B (Comp B)": "comp-b", "Smokeless Propellant (Nitrocellulose)": "nitrocellulose-propellant",
 "Thermite (Al + Fe2O3)": "thermite", "Li-Ion Battery Pack": "li-ion-pack",
}
# columns whose blanks we report (the ones the app uses or a person would expect)
KEY = ["Density (kg/m^3)", "Young's Modulus (GPa)", "Poisson's Ratio", "Yield Strength (MPa)", "Ultimate Strength (MPa)",
       "Crack Toughness (MPa*m^0.5)", "Specific Heat (J/kg*K)", "Thermal Conductivity (W/m·K)"]

def sw(s): return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'
def num(row, col):
    v = row.get(col, "").strip()
    return float(v) if v else None
def first_url(s):
    m = re.search(r"https://[^\s)\];|]+", s)
    return m.group(0).rstrip(".,") if m else "https://docs.google.com/spreadsheets/d/1kYvnvNu73BTLeLwQdY-_aqXoetJpHVjCFcrdFqDAtqQ"

def main(path, out):
    text = open(path, encoding="utf-8").read().splitlines()
    note = text[0].lstrip("# ") if text and text[0].startswith("#") else ""
    m = re.search(r"\d{4}-\d{2}-\d{2}", os.path.basename(path)); snap = m.group(0) if m else "unknown"
    rows = list(csv.DictReader(l for l in text if not l.startswith("#")))
    metals, brittle, soft, records, heats, energy = [], [], [], [], [], []
    report = []
    for r in rows:
        name = r["Material"]
        if r["Category"] == "Liquids" or name.startswith("Oak"): continue
        blanks = [c for c in KEY if not r[c].strip()]
        if name in ENERGETICS:
            en = num(r, "Energy Released (MJ/kg)"); d = num(r, "Density (kg/m^3)")
            o = lambda c: (str(num(r, c)) if num(r, c) is not None else "nil")
            energy.append(f'        EnergeticRecord(id: {sw(ENERGETICS[name])}, name: {sw(name)}, density: {d if d is not None else "nil"}, '
                          f'energyReleased: {en if en is not None else "nil"}, specificHeat: {o("Specific Heat (J/kg*K)")}, '
                          f'meltingPoint: {o("Melting Point (K)")}, decompositionTemp: {o("Decomposition Temp (K)")}, '
                          f'thermalConductivity: {o("Thermal Conductivity (W/m·K)")}, status: {sw(r["Provenance Classification"])}, '
                          f'sourceNote: {sw(r["Primary Source & Direct URL"])}),')
            report.append((name, [c for c in ("Density (kg/m^3)", "Energy Released (MJ/kg)", "Specific Heat (J/kg*K)", "Thermal Conductivity (W/m·K)") if not r[c].strip()], "data only"))
            continue
        if name not in SPEC:
            report.append((name, ["NOT LOADED: no app label mapped for this new row"], "skipped")); continue
        pid, plain, family, cond, kind, caveat = SPEC[name]
        E, d, nu = num(r, "Young's Modulus (GPa)"), num(r, "Density (kg/m^3)"), num(r, "Poisson's Ratio")
        Y, U = num(r, "Yield Strength (MPa)"), num(r, "Ultimate Strength (MPa)")
        if None in (E, d, nu) or (U is None and Y is None):
            report.append((name, ["NOT LOADED: stiffness, weight, squish or strength still empty"], "skipped")); continue
        U = U if U is not None else Y
        cls = r["Provenance Classification"]
        url = first_url(r["Primary Source & Direct URL"])
        evidence = (f"Loaded as given from Joseph's materials sheet (snapshot {snap}; {cls}). {caveat}"
                    + (" Hardening between yield and tensile strength is illustrative." if kind == "metal" else ""))
        src = f"Materials sheet, snapshot {snap} ({cls})"[:120]
        args = f'{sw(pid)}, {sw(plain)}, family: {sw(family)}, condition: {sw(cond)}, young: {E}, density: {d}, poisson: {nu}'
        if kind == "metal":
            Y = Y if Y is not None else U
            flow = [(s, Y + f * (U - Y)) for s, f in [(0, 0), (0.005, 0.15), (0.02, 0.4), (0.06, 0.75), (0.12, 1)]]
            flowtxt = "[" + ", ".join(f"({s}, {round(v, 3)})" for s, v in flow) + "]"
            metals.append(f'    public static let {pid.replace("-", "_")} = metal({args},\n        source: {sw(src)}, url: {sw(url)},\n        evidence: {sw(evidence)},\n        flow: {flowtxt})')
            cp = num(r, "Specific Heat (J/kg*K)")
            melt = next((num(r, c) for c in ("Melting Point (K)", "Solidus (K)", "Liquidus (K)") if num(r, c) is not None), None)
            if cp is not None and melt is not None:
                heats.append(f'        {sw(pid)}: MaterialHeat(specificHeat: .init({cp}, "typical value"), melting: .init({melt}, "typical value"),\n'
                             f'            softeningExponent: .init(nil, "not yet sourced"), rateConstant: .init(nil, "not yet sourced"),\n'
                             f'            heatFraction: MaterialHeat.assumedHeatFraction, softening: nil, sourceName: {sw(src)}, source: URL(string: {sw(url)})!,\n'
                             f'            note: "Specific heat and the low end of the melting range, as given in the materials sheet. No softening constants yet, so heating shows but nothing softens."),')
            else:
                report.append((name, ["heat data not loaded: specific heat or melting empty"], ""))
        else:
            (brittle if kind == "brittle" else soft).append(
                f'    public static let {pid.replace("-", "_")} = elastic({args}, strength: {U},\n        source: {sw(src)}, url: {sw(url)},\n        evidence: {sw(evidence)})')
        rec = {c: v.strip() for c, v in r.items() if v and v.strip() and c not in ("Material",)}
        records.append(f'        {sw(pid)}: [\n' + "".join(f'            {sw(c)}: {sw(v)},\n' for c, v in rec.items()) + '        ],')
        report.append((name, blanks, kind))
    ids = lambda lst: ", ".join(re.search(r"static let (\w+)", x).group(1) for x in lst)
    code = f'''// GENERATED by scripts/load_material_sheet.py from {os.path.basename(path)}. Do not edit by hand; re-run the script.
// Snapshot {snap} of Joseph's materials sheet (read-only copy; the live sheet is never written to).
// Values load as given. Blank cells never block a row. Columns the solver does not use yet (conductivity,
// expansion, glass transition, decomposition, ...) are kept in `sheetRecords` and ignored by every run.
import Foundation

public struct EnergeticRecord: Equatable, Sendable {{
    public let id: String
    public let name: String
    public let density: Double?
    /// MJ/kg, as given in the sheet. Data only: the gas pocket is the only intended consumer.
    public let energyReleased: Double?
    /// Unreacted constants, as given: J/(kg·K), K, K, W/(m·K). Blank in the sheet means nil, never 0.
    public let specificHeat: Double?
    public let meltingPoint: Double?
    public let decompositionTemp: Double?
    public let thermalConductivity: Double?
    public let status: String
    public let sourceNote: String
}}

extension MaterialProfile {{
    public static let sheetSnapshotDate = {sw(snap)}

    public static let addedMetals: [MaterialProfile] = [{ids(metals)}]
    public static let addedBrittle: [MaterialProfile] = [{ids(brittle)}]
    public static let addedSoft: [MaterialProfile] = [{ids(soft)}]
    public static let addedFromSheet: [MaterialProfile] = addedMetals + addedBrittle + addedSoft

{chr(10).join(metals)}

{chr(10).join(brittle)}

{chr(10).join(soft)}

    static let sheetHeat: [String: MaterialHeat] = [
{chr(10).join(heats)}
    ]

    /// Every sheet column that had a value, by Library id, exactly as in the snapshot (text).
    public static let sheetRecords: [String: [String: String]] = [
{chr(10).join(records)}
    ]

    /// Energetic materials: data only, not in the Library list and not used by any run.
    public static let energeticData: [EnergeticRecord] = [
{chr(10).join(energy)}
    ]
}}
'''
    open(out, "w", encoding="utf-8").write(code)
    rep = [f"Sheet snapshot {snap}. Rows with empty cells at snapshot time (key columns only):"]
    rep += [f"- {n} [{k}]: " + (", ".join(b) if b else "none") for n, b, k in report]
    open(out.replace(".swift", "-blanks.txt") if False else "data/material-sheet/blank-cells-report.txt", "w").write("\n".join(rep) + "\n")
    print("\n".join(rep))

if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else "Sources/ImpactPhysics/MaterialSheetLibrary.swift")
