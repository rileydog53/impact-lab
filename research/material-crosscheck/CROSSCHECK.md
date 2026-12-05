# Material snapshot crosscheck

Compares `data/material-sheet/material-sheet-snapshot-2026-12-05.csv` (main at 16d6ec9) against the cited Materials Lab Data Catalogue. Written 2026-12-05. Docs only: the snapshot, the Swift code and the Google Sheet were not changed.

## Short answer

- **Matched materials:** 1 of 22. Only Tempered Soda-Lime Glass has values in the catalogue.
- **Values compared:** 9 snapshot values against 18 catalogue records.
- **Over 15%:** none.
- **Unit mismatches:** 1, inside the catalogue's own source (National Glass Association prints specific heat in J/(kg·K) where kJ/(kg·K) is meant). The catalogue's SI layer already corrects it, and the snapshot value is right.
- **Unmatched:** 21 materials, listed below. The catalogue has no recorded values for them, so nothing was guessed.

## Which catalogue copy was used

- Drive: My Drive > 02_Code_and_Simulations > Materials Lab Data Catalogue (linked from Impact Lab > Research > Week 1 > Week 1 Research Index, section 5), file `files/records/normalized_values.csv`.
- Project shared folder: `materials-catalogue/records/normalized_values.csv`.
- The two files are byte-identical (25,540 bytes, same MD5). `sources.csv`, `original_values.csv` and `conflicts/conflicts.csv` also match in size. The Sheet's Property_Records tab holds the same 134 records (O0001 to O0134).
- Comparison used the SI layer (`normalized_values.csv`), with `original_values.csv` checked for printed units.

## Scope notes

- The snapshot holds only the 22 rows newly loaded on 2026-12-05 (16 solids, 6 energetics). Its header says liquid rows, Oak and the 22 existing materials were left out, so those were not compared here.
- No liquid rows were in the snapshot, so none had to be skipped.
- Tempering changes glass strength, not its density, stiffness or thermal properties, so the catalogue's float-glass values are a fair match for those. For strength, the snapshot was compared with the catalogue's **fully tempered** rows only.

## Flagged values (over 15% or unit mismatch)

| Material | Property | Snapshot value and source | Catalogue value and source | Difference | Which to trust, and why |
|---|---|---|---|---|---|
| Tempered Soda-Lime Glass | Specific heat | 840 J/(kg·K); thermophysical source Industrial Engineering Studio Glass (aggregator) | Printed as 0.84 to 0.88 **J/(kg·K)** (record O0013; National Glass Association FM05-12, 2023). Catalogue SI layer corrects it to 840 to 880 J/(kg·K) (N0013, conflict C12) | Unit mismatch, factor 1000 as printed. 0% after the catalogue's correction | Snapshot value. NGA's own Btu figure (0.20 to 0.21 Btu/(lb·°F) = 837 to 879 J/(kg·K)) and Pilkington ATS-129 (0.88 kJ/(kg·K) at 75 °F) both show the printed J unit is a typo for kJ. Anyone reading `original_values.csv` directly should use the SI layer, not the printed number. |

## Everything compared (all within 15%)

Kept so the check can be seen, not just its result.

| Property | Snapshot | Catalogue (record, source) | Difference | Note |
|---|---|---|---|---|
| Density | 2500 kg/m³ | 2500 (N0005 NGA; N0022 Pilkington) | 0% | |
| Young's modulus | 70 GPa | 71.7 (N0001 NGA); 72 (N0018 Pilkington) | −2.4%; −2.8% | Both sources print 10.4 × 10⁶ psi (conflict C01). |
| Poisson's ratio | 0.22 | 0.22 (N0003; N0021) | 0% | |
| Ultimate strength | 160 MPa | Fully tempered modulus of rupture 166 (N0010 NGA); 165 (N0027 Pilkington) | −3.6%; −3.0% | Not the same test: the catalogue values are bending strength, surface not edge, load under 1 minute, typical (mean) value. Design values (77 MPa) were not compared because they are deliberately low allowables. |
| Specific heat | 840 J/(kg·K) | 840 to 880 (N0013 NGA, corrected); 880 at 297 K (N0031 Pilkington) | in range; −4.5% | See the flagged row for the NGA unit. |
| Thermal conductivity | 1.0 W/(m·K) | 0.9 to 1.0 (N0014 NGA, temperature not stated); 0.937 at 297 K (N0030 Pilkington) | in range; +6.7% | |
| Linear CTE | 8.5 × 10⁻⁶ /K (20 to 300 °C) | 8.3 × 10⁻⁶ (N0004 NGA, range not stated; N0029 Pilkington, mean over 24 to 302 °C) | +2.4% | Same temperature range as Pilkington. |
| Softening temperature | 1000 K | 988 to 1002 K (N0015 NGA); 988 K (N0032 Pilkington, ASTM C338) | in range; +1.2% | Catalogue prints °C; converted to K. |
| Glass transition Tg | 846 K | No Tg recorded. Nearest: annealing point 817 to 821 K (N0016 NGA); 821 K (N0033 Pilkington, ASTM C336) | +3.0% against annealing point | Related property, not the same one. Tg is often placed near the annealing point, so this is a rough sense check only. |

Snapshot values for this glass with no catalogue counterpart: elongation at break (0.0023), crack toughness (0.75 MPa·m^0.5), volumetric CTE (2.55 × 10⁻⁵ /K, derived as 3α).

Trust in general: the catalogue's two glass sources are a trade association paper and a manufacturer bulletin, each read in full on 2026-11-25. The snapshot's glass row cites "ASTM C1048 / engineering handbook typical" with no direct page, and an aggregator for thermal values. Where the two ever disagree, the catalogue rows are the better-documented ones. Here they agree.

## Unmatched snapshot materials

The catalogue has no property values for these, so none were compared. Where a catalogue dataset could supply values later, it is named, but no number was taken from it.

| Snapshot material | Closest thing in the catalogue | Why not compared |
|---|---|---|
| RHA Steel (MIL-DTL-12560) | "unnamed steel (worked example)", illustrative values only | Not a real material record |
| Armox 500T (MIL-DTL-46100 HHS) | none | |
| 5083 Aluminum | 6061 and 2024 value records; dataset D012 (NIST cryogenic fits) lists 5083 | Different alloy; no 5083 value recorded |
| Tungsten Heavy Alloy (WHA) | none | |
| Lead (Pb) | none | |
| Magnesium (AZ31) | dataset D010 (MIL-HDBK-5J) covers magnesium alloys | No value recorded |
| Inconel 718 | datasets D002, D021 (tensile data), D012 | No value recorded; D002 and D021 are additively made or solution-treated, not wrought |
| Boron Carbide (B4C, Hot-Pressed) | none | |
| Single-Crystal Alumina / Sapphire | fused silica values (different material); dataset D012 lists sapphire | Different material; no sapphire value recorded |
| Concrete | dataset D003 (Yeh concrete compressive strength, 1030 mixes) | No value recorded; strength there depends on mix and age |
| UHMWPE (Dyneema) | none | |
| Fiberglass (G10 / E-Glass Epoxy) | dataset D012 lists G-10 | No value recorded |
| HDPE | none | |
| Acrylic (PMMA) | none (catalogue audit says PMMA is not covered) | |
| Kevlar (Aramid) | none | |
| TNT | none | |
| C-4 | none | |
| Composition B (Comp B) | none | |
| Smokeless Propellant (Nitrocellulose) | none | |
| Thermite (Al + Fe2O3) | none | |
| Li-Ion Battery Pack | none | |

## How this was checked

- Numbers were read straight from the two CSV files and compared by hand, using the catalogue's SI units (Pa, K, J/(kg·K)) against the snapshot's units (GPa, MPa, K, J/(kg·K)).
- Percent difference = (snapshot − catalogue) / catalogue.
- Nothing was averaged. Where a catalogue range exists, the snapshot is reported as in or out of range.
- No new web sources were read for this check. Whether either side is right in the real world was not tested beyond what the catalogue's own sources say.
