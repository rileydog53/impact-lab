# New materials: room-temperature literature values (research only)

Rule applied: two sources that roughly agree; if they conflict, a third, then average the two closest. Nothing invented; "not found" where nothing turned up. Fracture values marked "experimental". All sources opened 2026-11-25.
Source codes (S1, S2, ...) are listed at the bottom with URLs.

## 1. Titanium alloy Ti-6Al-4V (Grade 5, annealed)

| Property | Value used | Arithmetic / sources |
|---|---|---|
| Density | 4450 kg/m3 | S1 4429-4512 (mid 4470.5); S2 4430. Avg = (4470.5+4430)/2 = 4450 |
| Young's modulus | 111 GPa | S1 104-113 (mid 108.5); S2 113.8. Avg = 111.2 (S3 says 114, consistent) |
| Poisson ratio | 0.341 | S1 0.31-0.37 (mid 0.34); S2 0.342. Avg = 0.341 |
| Yield | 890 MPa | S1 880-920 (mid 900); S2 880. Avg = 890 |
| Tensile (UTS) | 938 MPa | S1 900-950 (mid 925); S2 950. Avg = 937.5 |
| True flow stress vs plastic strain | not found | No source opened gave a curve |
| K_IC (experimental) | about 90 MPa*sqrt(m) | Conflict: S2 75; S4 (NIST, citing Donachie) 91; S4 (citing Salem 2008, mill annealed) 78-101, mid 89.5. Two closest: 91 and 89.5. Avg = 90.3. Literature spread is wide (S4 also lists 43-93 for other plates; S5 gives 84-107) |

Caveat: toughness varies a lot with plate processing and orientation.

## 2. Cartridge brass C26000 (70/30), annealed (OS050 temper, about 0.050 mm grain)

| Property | Value used | Arithmetic / sources |
|---|---|---|
| Density | 8555 kg/m3 | Conflict: S6 8200 (outlier); S7 8530 (specific gravity 8.53); S8 rolled/drawn brass 8430-8730 (mid 8580). Two closest: 8530 and 8580. Avg = 8555 |
| Young's modulus | 110 GPa | S6 110; S7 16,000 ksi = 110.3. Avg = 110.2 |
| Poisson ratio | 0.31 | S6 only (second source not found) |
| Yield | 107 MPa | S6 OS050 110; S7 OS050 flat 15 ksi = 103.4. Avg = 106.7 |
| Tensile (UTS) | 327 MPa | S6 OS050 330; S7 OS050 flat 47 ksi = 324.1. Avg = 327 |
| True flow stress vs plastic strain | not found | |
| K_IC / G_IC | not found | |

Caveat: annealed brass is very soft; the finer OS025 temper is stronger (S6 350 UTS / 140 yield, S7 51 ksi / 19 ksi).

## 3. Bulk cured epoxy (unfilled bisphenol-A, DGEBA)

| Property | Value used | Arithmetic / sources |
|---|---|---|
| Density | 1300 kg/m3 | S9 1300; S10 1.3 Mg/m3 (1300); S11 table 1160 (outlier). Two closest: 1300 and 1300 |
| Young's modulus | 2.86 GPa | Conflict: S9 2.4; S12 2.789; S13 2.93; S10 4; S11 4.1. Two closest: 2.789 and 2.93. Avg = 2.86 |
| Poisson ratio | 0.35 | S11 0.35; S14 "about 0.35 in the glassy state" (from literature) |
| Yield | n/a (brittle) | Imperial paper gives compressive yield 94 MPa only (S13); not used |
| Tensile (UTS) | 63.5 MPa | Conflict: S9 67; S10 60; S12 76.1; S11 30 (outlier). Two closest: 60 and 67. Avg = 63.5 |
| G_IC (experimental) | about 150 J/m2 | S13 173 (measured, diluent-modified DGEBA anhydride cure). S14 cites K_IC 0.6-0.7 (DGEBA + dicyandiamide); at 0.65, G = K^2(1-nu^2)/E = 0.4225e12 x 0.8775 / 2.86e9 = 130 J/m2 (my derived conversion). Avg = (173+130)/2 = 151 |
| K_IC (experimental) | 0.6-0.7 MPa*sqrt(m) | S14 (quoting literature); one source |

Caveat: values depend on hardener and cure; amino-acid cures in S14 span K_IC 0.48-1.34.

## 4. Polycarbonate (general purpose)

| Property | Value used | Arithmetic / sources |
|---|---|---|
| Density | 1205 kg/m3 | S15 (Makrolon 2405) 1200; S16 Wikipedia 1200-1220 (mid 1210); S17 1200-1220. Avg of S15 and S16 = 1205 |
| Young's modulus | 2.4 GPa | S15 2400 (ISO 527); S17 2.2-2.5 (mid 2.35); S16 2.0-2.4 (mid 2.2). Two closest: 2400 and 2350. Avg = 2.375 (round 2.4) |
| Poisson ratio | 0.37 | S16 only (second source not found) |
| Yield | 65 MPa | S15 65.0; S17 61-69 (mid 65). Avg = 65 |
| Tensile (UTS) | 65 MPa | S16 55-75 (mid 65); S17 stress at break 55-77 (mid 66); S15 break 65. Two closest: 65 and 65 |
| K_IC / G_IC | not found | |

Caveat: ductile, so after yield it stretches and necks; strength drops at cold or notched conditions.

## 5. Natural rubber (vulcanised, gum)

| Property | Value used | Arithmetic / sources |
|---|---|---|
| Density | 930 kg/m3 | S18 0.93; S19 0.93; S20 0.91-0.93. Avg of first two = 930 |
| Young's modulus | about 3 MPa (low confidence) | Conflict, no third found: S20 1-5 MPa (mid 3); S21 Wikipedia "rubber, small strain" 10-100 MPa (0.01-0.1 GPa). Used S20 mid; flagged as unresolved |
| Poisson ratio | 0.4999 | S22 Wikipedia (rubber); second source not found |
| Yield | n/a (rubbery) | |
| Tensile (UTS) | about 20 MPa | S18 "of the order of 20 MPa and more" (unfilled); S23 3-29 MPa (mid 16) and S24 4-35 (mid 19.5); S19 4000+ psi = 27.6 (reinforced). Two closest: 20 and 19.5. Avg = 19.8 |
| Elongation at break | 100-1000 % | S23, S24 (wide); S19 500 % |
| K_IC / G_IC | not found | |

Caveat: stiffness depends strongly on strain (not a straight line) and gum rubber stretches several times its length.

## 6. Oak (white oak, Quercus alba), along the grain, 12 % moisture

| Property | Value used | Arithmetic / sources |
|---|---|---|
| Density | 756 kg/m3 | S25 (Wood Database) 755; S26 (BioResources, 12.5 % MC) 756; S27 (AHEC) 769; Wikipedia Wood table 680 (oven-dry basis, outlier). Two closest: 755 and 756. Avg = 755.5 |
| Young's modulus (bending, along grain) | 12.2 GPa | S25 12.15; S28 (Wood Handbook ch. 4 as hosted by CED) 12.3. Avg = 12.2 |
| Poisson ratio (L-R plane) | 0.369 | S28 only (also L-T 0.428); second source not found |
| Yield | n/a; crushing strength along grain 51 MPa | S25 50.8; S28 51.3. Avg = 51.05 |
| Tensile (UTS) along grain | not found | |
| K_IC / G_IC | not found | |

Caveat: wood is much weaker across the grain, and the 12 % figure is the average clear wood; knots and grain slope lower it. Note: S29 (OSU) lists white oak MOE 1,030,000 psi and red oak specific gravity 0.54; these contradict the Wood Handbook and were not used.

## Sources (all opened)

- S1 Wikipedia Ti-6Al-4V: https://en.wikipedia.org/wiki/Ti-6Al-4V
- S2 Aerospace Metals Ti-6Al-4V Grade 5 annealed datasheet: https://www.aerospacemetals.com/wp-content/uploads/2023/07/Titanium-Ti-6Al-4V-Grade-5-Annealed.pdf
- S3 Wikipedia Young's modulus: https://en.wikipedia.org/wiki/Young%27s_modulus
- S4 NIST Technical Note 2065 (Section 7.7.1, Table 10 K_IC literature): https://nvlpubs.nist.gov/nistpubs/TechnicalNotes/NIST.TN.2065.pdf
- S5 Wikipedia Fracture toughness: https://en.wikipedia.org/wiki/Fracture_toughness
- S6 MakeItFrom Annealed OS050 C26000 Brass: https://www.makeitfrom.com/material-properties/Annealed-OS050-C26000-Brass (OS025 page: https://www.makeitfrom.com/material-properties/Annealed-OS025-C26000-Brass)
- S7 Copper Development Association C26000: https://alloys.copper.org/alloy/C26000 (density/modulus also at https://www.concast.com/c26000.php)
- S8 Wikipedia Brass: https://en.wikipedia.org/wiki/Brass
- S9 MakeItFrom Epoxy: https://www.makeitfrom.com/material-properties/Epoxy
- S10 Princeton MAE epoxy glossary: https://swh.princeton.edu/~maelabs/mae324/glos324/epoxy.htm
- S11 Polymers 2021 table (epoxy 1.16 g/cm3, 4.1 GPa, nu 0.35, 30 MPa): https://pmc.ncbi.nlm.nih.gov/articles/PMC8659156/table/polymers-13-04116-t001
- S12 PMC table (epoxy resin tensile 2789 MPa, 76.1 MPa): https://pmc.ncbi.nlm.nih.gov/articles/PMC11461999/table/tbl3
- S13 Imperial College paper (G_IC 173 J/m2, E 2.93 GPa): https://spiral.imperial.ac.uk/bitstream/10044/1/32174/2/AJK.ECF.DC.pdf
- S14 Polymers 2023, 15, 385 (DGEBA with amino acids; K_IC, nu 0.35): https://epub.uni-bayreuth.de/7558/1/polymers-15-00385.pdf
- S15 Covestro Makrolon 2405 datasheet: https://quickparts.com/wp-content/uploads/2024/05/Makrolon-2405PC.pdf
- S16 Wikipedia Polycarbonate: https://en.wikipedia.org/wiki/Polycarbonate
- S17 Omnexus polycarbonate guide: https://omnexus.specialchem.com/selection-guide/polycarbonate
- S18 Techniques de l'Ingenieur natural rubber: https://techniques-ingenieur.fr/en/resources/article/ti100/natural-rubber-am8015/v1/natural-rubber-properties-5
- S19 TSE Industries natural rubber sheet: https://www.tse-industries.com/wp-content/uploads/Rubber-Material-Properties-Natural-Rubber.pdf
- S20 Netzsch NR: https://analyzing-testing.netzsch.com/en/polymers-netzsch-com/elastomers/nr-natural-rubber
- S21 Wikipedia Young's modulus (see S3)
- S22 Wikipedia Poisson's ratio: https://en.wikipedia.org/wiki/Poisson%27s_ratio
- S23 Miki Pulley vulcanized rubber: https://www.mikipulley.co.jp/en/resources/selection-calculation-guide-general-properties-vulcanized-rubber
- S24 Matmatch natural rubber: https://matmatch.com/materials/mbas118-natural-rubber-nr-
- S25 Wood Database white oak: https://www.wood-database.com/white-oak/
- S26 BioResources 15(3) red/white oak: https://bioresources.cnr.ncsu.edu/wp-content/uploads/2020/05/BioRes_15_3_4960_Carmona_SN_Phys_Mechan_Properties_Clear_Wood_Red_Oak_White_Oak_17125_.pdf
- S27 AHEC American white oak: https://americanhardwood.org/hi/node/21 (page layout garbled; labels inferred)
- S28 Wood Handbook ch. 4 (via CED Engineering): https://www.cedengineering.com/userfiles/S04-019 - Wood as An Engineering Material - Mechanical Properties of Wood - US.pdf
- S29 OSU fact sheet (not used, conflicts): https://pods.okstate.edu/fact-sheets/FAPC-162pod.pdf

# Everyday engineering materials (added 2026-11-29)

Joseph's list: standard engineering steel, aluminium, iron, titanium, glass and representative ceramics (composites later, assembled in the app). Same rule as above. All pages opened 2026-11-29. Metals: hardening is a straight line from yield to tensile strength at 12% plastic strain (illustrative). Brittle materials spring back and break at the tensile strength shown when cracking is on; crack resistance G = K_IC² (1 − ν²) / E. Hardened 4140 steel was left out: its numbers depend on the tempering, and the pages read did not agree on one condition.

## 7. Medium-carbon steel AISI 1045, hot rolled

| Property | Value used | Arithmetic / sources |
|---|---|---|
| Density | 7800 kg/m3 | T1 7.8 g/cm3 (one source; A36 uses 7850) |
| Young's modulus | 190 GPa | T1 only |
| Poisson ratio | 0.29 | T1 only |
| Yield | 320 MPa | T1 330; T2 45 ksi = 310. Avg = 320 (T3 minimum 300 agrees) |
| Tensile (UTS) | 593 MPa | T1 620; T2 81.9 ksi = 565. Avg = 592.5 (T3 minimum 600 agrees) |
| K_IC | not found | Typed starting value when cracking is on |

## 8. Aluminium 7075-T6

| Property | Value used | Arithmetic / sources |
|---|---|---|
| Density | 2810 kg/m3 | T4 2.81; T6 Wikipedia 2.81 (T5 rounds to 3.0) |
| Young's modulus | 71 GPa | T4 71.7; T5 70. Avg = 70.85 |
| Poisson ratio | 0.325 | T4 0.33; T5 0.32 |
| Yield | 491 MPa | T4 503; T5 480; T6 T6 430-480. Two closest 503 and 480: avg 491.5 |
| Tensile (UTS) | 566 MPa | T4 572; T5 560. Avg = 566 (T6 510-540; T7 sheet 510-538) |
| K_IC (experimental) | 25 MPa*sqrt(m) | T4: 20 S-L, 25 T-L, 29 L-T. T-L used, as for 6061. One source |

## 9. Aluminium sheet 5052-H32

| Property | Value used | Arithmetic / sources |
|---|---|---|
| Density | 2680 kg/m3 | T9 2.68; T10 2.68 (T8 2.7 rounded) |
| Young's modulus | 69.7 GPa | T8 68; T9 69.3; T10 70. Two closest 69.3 and 70: avg 69.65 |
| Poisson ratio | 0.33 | T8 0.33; T9 0.33 |
| Yield | 187 MPa | T8 180; T9 193. Avg = 186.5 (T10 minimum 130) |
| Tensile (UTS) | 229 MPa | T8 230; T9 228. Avg = 229 (T10 210-260) |
| K_IC | not found | |

## 10. Ductile cast iron ASTM A536 65-45-12

| Property | Value used | Arithmetic / sources |
|---|---|---|
| Density | 7100 kg/m3 | T11 only |
| Young's modulus | 170 GPa | T11 only |
| Poisson ratio | 0.29 | T11 only |
| Yield | 340 MPa | T11 typical 340; T12 minimum 45 ksi = 310 (agrees as a minimum) |
| Tensile (UTS) | 490 MPa | T11 typical 490; T12 minimum 65 ksi = 448 |
| K_IC (experimental) | 23 MPa*sqrt(m) | T11 only |

## 11. Commercially pure titanium Grade 2, annealed

| Property | Value used | Arithmetic / sources |
|---|---|---|
| Density | 4510 kg/m3 | T14 4.512; T15 0.1630 lb/in3 = 4512. T13 4.5 rounded |
| Young's modulus | 103 GPa | T14 10.3e4 MPa; T15 15.0e3 ksi = 103.4. (T13 110 dropped) |
| Poisson ratio | 0.32 | T13 only |
| Yield | 400 MPa | T13 360; T14 typical 335-545 (mid 440). Avg = 400. Minimum 275 (T14, T15) |
| Tensile (UTS) | 489 MPa | T13 420; T14 typical 510-605 (mid 557.5). Avg = 488.75. Minimum 345 (T14) |
| K_IC | not found | |

Caveat: Grade 2 strength varies widely between mills; the typical ranges are wide.

## 12. Grey cast iron, ASTM A48 class 30 (ISO 200, EN-GJL-200)

| Property | Value used | Arithmetic / sources |
|---|---|---|
| Density | 7150 kg/m3 | Conflict, no third found: T17 7.15; T16 7.5. T17 used (it matches the usual grey-iron range); flagged |
| Young's modulus | 98.5 GPa | T16 180 (outlier); T18 Wikipedia 14 Mpsi = 96.5; T19 as cast 117; T17 88-113 (mid 100.5). Two closest 96.5 and 100.5: avg 98.5 |
| Poisson ratio | 0.27 | T16 0.29; T19 tensile 0.19; T17 0.25-0.26 (mid 0.255). Two closest 0.29 and 0.255: avg 0.27 |
| Tensile strength | 231 MPa | T16 240; T19 232; T17 160-300 (mid 230); T18 minimum 31 ksi = 214. Two closest 232 and 230: avg 231 |
| K_IC (experimental) | 15 MPa*sqrt(m) | T16 13; T17 17. Avg = 15 |

Caveat: grey iron is about 3-4 times stronger in compression than in tension and its stiffness falls as it is loaded; here it is a straight spring that cracks in tension.

## 13. Borosilicate glass (Borofloat 33, Pyrex 3.3)

| Property | Value used | Arithmetic / sources |
|---|---|---|
| Density | 2230 kg/m3 | T20 2.23; T21 2.234 |
| Young's modulus | 64 GPa | T20 64; T22 63.7; T21 61.5. Two closest 64 and 63.7 |
| Poisson ratio | 0.195 | T20 0.2; T21 0.19 (T23 0.21) |
| Breaking strength | 51.5 MPa | T23 bending strength 34-69, middle. One source; real strength depends on surface flaws |
| K_IC (experimental) | 0.785 MPa*sqrt(m) | T22 0.77 (Corning 7740, double cantilever beam); T23 0.8. Avg = 0.785 |

## 14. Alumina, 99.5%

| Property | Value used | Arithmetic / sources |
|---|---|---|
| Density | 3940 kg/m3 | T24 3.90; T26 3.984 (both 99.5%). Avg = 3942. T25 4.0 is 99% alumina |
| Young's modulus | 370 GPa | T24 370; T25 370 (T26 416) |
| Poisson ratio | 0.22 | T24 0.22; T25 0.22 (T26 0.231) |
| Tensile strength | 264.5 MPa | T24 262; T26 267; T25 250. Two closest 262 and 267 |
| K_IC (experimental) | 4.5 MPa*sqrt(m) | T24 4-5 (mid 4.5); T25 4.5 (T26 3.5) |

## 15. Sintered silicon carbide (pressureless, e.g. Hexoloy SA)

| Property | Value used | Arithmetic / sources |
|---|---|---|
| Density | 3100 kg/m3 | T27 3.10; T28 3.1 (T29 3.16, T24 3.15) |
| Young's modulus | 418 GPa | T27 430; T28 420; T29 415; T24 410. Two closest 420 and 415: avg 417.5 |
| Poisson ratio | 0.175 | T27 0.14; T29 0.16; T28 0.19; T24 0.21. The pairs tie, so the mean of all four (0.175) |
| Tensile strength | 230 MPa | T28 210; T29 250. Avg = 230 |
| K_IC (experimental) | 4.25 MPa*sqrt(m) | T27 4.6; T28 3.9; T29 3.1. Two closest 4.6 and 3.9: avg 4.25 |

## 16. Zirconia, yttria-stabilised (3Y-TZP)

| Property | Value used | Arithmetic / sources |
|---|---|---|
| Density | 6020 kg/m3 | T30 6.02; T24 6.02 (T31 6.0) |
| Young's modulus | 210 GPa | T30 210; T24 210 (T31 200) |
| Poisson ratio | 0.28 | T31 0.25; T24 0.30. Avg = 0.275 |
| Tensile strength | 450 MPa | T31 only (bending strength 970-1240 MPa, T31 and T30) |
| K_IC (experimental) | 12 MPa*sqrt(m) | T30 13; T31 11. Avg = 12 |

## Sources for sections 7-16 (all opened 2026-11-29)

- T1 MakeItFrom hot-rolled 1045: https://www.makeitfrom.com/compare/Hot-Rolled-1045-Carbon-Steel/SAE-AISI-1015-G10150-Carbon-Steel
- T2 Alro 1045 hot rolled: https://www.myalro.com/gradeinfo/Metals_Gridpt.aspx?gp=0039
- T3 Atlas Steels 1045 data sheet: https://atlassteels.com.au/wp-content/uploads/2021/09/Medium-Tensile-Carbon-Steel-Bar-1045-Grade-Data-Sheet-10-09-21-2.pdf
- T4 ASM/MatWeb 7075-T6 datasheet: https://quickparts.com/wp-content/uploads/2024/05/Aluminum-7075.pdf
- T5 MakeItFrom 7075-T6: https://makeitfrom.com/material-properties/7075-T6-Aluminum
- T6 Wikipedia 7075: https://en.wikipedia.org/wiki/7075_aluminum
- T7 Protolabs 7075 data sheet: https://www.protolabs.com/media/2tyj14s3/2026-026-cnc-material-data-sheet_aluminum-7075-t651_t6.pdf
- T8 MakeItFrom 5052-H32: https://makeitfrom.com/material-properties/5052-H32-Aluminum
- T9 Wikipedia 5052: https://en.wikipedia.org/wiki/5052_aluminium_alloy
- T10 Aalco 5052-H32: https://aalco.co.uk/datasheets/Aluminium-Alloy-5052-H32-Sheet-and-Treadplate_138.ashx
- T11 MakeItFrom 65-45-12: https://makeitfrom.com/compare/ASTM-Grade-65-45-12-SAE-D4512-ISO-450-10-Ductile-Cast-Iron/Ductile-Nodular-Spheroidal-Cast-Iron
- T12 Alro 65-45-12 as cast: https://www.myalro.com/gradeinfo/Metals_Gridpt.aspx?gp=0139
- T13 MakeItFrom Grade 2 titanium: https://makeitfrom.com/material-properties/Grade-2-3.7035-R50400-Titanium
- T14 Upmet CP Grade 2: https://www.upmet.com/sites/default/files/datasheets/cp-grade-2.pdf
- T15 Carpenter CP Grade 2 (hosted by LBL): https://www-eng.lbl.gov/~shuman/NEXT/MATERIALS&COMPONENTS/Pressure_vessels/CP_Titanium_Grade_2.pdf
- T16 MakeItFrom ASTM 30 grey iron: https://www.makeitfrom.com/material-properties/ASTM-Grade-30-or-200-ISO-200-EN-JL-1030-F12101-Grey-Cast-Iron
- T17 Matmatch EN-GJL-200: https://matmatch.com/materials/minfm36366-en-1561-grade-gjl-200-cast-condition
- T18 Wikipedia Gray iron: https://en.wikipedia.org/wiki/Gray_iron
- T19 MES gray iron properties: https://www.mesinc.net/wp-content/uploads/2025/03/Gray-Iron-Mechanical-Properties-and-Property-Comparisons.pdf
- T20 Schott Borofloat 33: https://www.schott.com/en-us/products/borofloat/technical-details
- T21 Corning Pyrex SG 3.3: https://www.corning.com/media/worldwide/csm/documents/PYREX_SG3.3_PI%20Sheet.pdf
- T22 NIST glass data, Corning 7740: https://srdata.nist.gov/CeramicDataPortal/Silicate/Glss82a
- T23 MakeItFrom borosilicate glass: https://www.makeitfrom.com/material-properties/Borosilicate-Glass
- T24 CoorsTek ceramic properties chart: https://coorstek.com/media/4244/ceramic-material-properties.pdf
- T25 MakeItFrom 99% alumina: https://www.makeitfrom.com/material-properties/99-Percent-Purity-Alumina-ASTM-D2442-Type-IV-IEC-60672-Type-C-799
- T26 NIST sintered alumina: https://srdata.nist.gov/CeramicDataPortal/Pds/Scdaos
- T27 Saint-Gobain Hexoloy SA: https://www.ceramicsrefractories.saint-gobain.com/fr/files/3526/view
- T28 MakeItFrom pressureless sintered SiC: https://www.makeitfrom.com/material-properties/Pressureless-Sintered-Silicon-Carbide
- T29 NIST sintered SiC: https://srdata.nist.gov/CeramicDataPortal/Pds/Scdscs
- T30 CoorsTek zirconia materials: https://www.coorstek.com/media/4256/zirconia-materials.pdf
- T31 MakeItFrom Y-TZP: https://makeitfrom.com/material-properties/Yttria-Partially-Stabilized-Zirconia-TZP

Note: the CoorsTek chart is a wide table; its silicon carbide and zirconia Poisson columns were read by position and are less certain.

## 17. Heat data for the metals (heating plan stage H1, added 2026-12-03)

Shown in the Library as "Heats up by" (specific heat), "Starts to melt at" (the low end of the melting range) and "Softens when hot" (Johnson-Cook m), each with a status word. **Display only: no run uses these numbers yet** (`ImpactCheck --materials` section 8 checks they are present, in range and labelled). Code: `Sources/ImpactPhysics/MaterialHeatData.swift`. Glass, ceramics, grey iron, plastics, rubber, wood and fibre list "No heating", because they never bend for good in this app (docs/HEATING_PLAN.md).

Status words: **sourced** (a value for this alloy, within about 5% of a second source), **typical value** (a family value, or one source for this alloy), **estimated** (borrowed from a close relative), **not yet sourced** (no value; the heating stage that needs it stays off for this material). Reference temperature 294 K (Banerjee 2005). Share of bending work turned into heat (Taylor-Quinney): 0.9 for all, **estimated** (Banerjee 2005 assumes it; not a universal constant).

| Library material | Heats up by, J/kg·K | Starts to melt at, °C | Softening m / rate C | Arithmetic and cross-checks |
|---|---|---|---|---|
| Steel (A36) | 478 typical | 1425 typical | 1.00 / 0.022 estimated | cp: average of ET carbon steel 490 and Wikipedia steel 466. Melting: ET 1425-1540, MISUMI 1425. m, C: Johnson-Cook 1983, 1006 steel |
| Steel (1045) | 478 typical | 1425 typical | 1.00 / 0.022 estimated | As A36; 1006 constants are a rough guide for a higher-carbon steel |
| Stainless (304) | 500 typical | 1400 typical | not yet sourced | Wikipedia 304: 0.50 kJ/kg·°C, 1400-1450 °C. ET and MISUMI list generic stainless at 1510 |
| Aluminium 6061-T6 | 897 sourced | 585 typical | not yet sourced | Wikipedia 6061 897; general Al: ET 910, Wikipedia 897, HyperPhysics 900. Melting: Wikipedia 585; MISUMI Al alloys 640, ET 463-671 |
| Aluminium 7075-T6 | 900 typical | 477 typical | not yet sourced | Wikipedia's 7075 page gives 714.8, which disagrees with ET 910, Wikipedia 897, HyperPhysics 900 for aluminium, so the family value 900 is used. Melting: Wikipedia 7075 477, inside ET 463-671 |
| Aluminium 5052-H32 | 880 sourced | 607 typical | not yet sourced | Wikipedia 5052 880 (within 3% of general Al). Melting: Wikipedia 607; MISUMI Al alloys 640 |
| Copper (C11000) | 385 sourced | 1065 sourced | 1.09 / 0.025 sourced | CDA 0.092 Btu/lb·°F = 385; Wikipedia 385, HyperPhysics 386, ET 390. CDA solidus 1949 °F = 1065 °C, liquidus 1981 °F = 1083 °C; ET 1084, MISUMI 1085. m, C: Johnson-Cook 1983 OFHC copper, repeated by Banerjee 2005 Table 4 |
| Brass (C26000) | 377 sourced | 916 sourced | 1.68 / 0.009 estimated | CDA 0.09 Btu/lb·°F = 377; ET brass 377, HyperPhysics 380. CDA solidus 1680 °F = 916 °C, liquidus 1750 °F = 954 °C; ET yellow brass 905-932, MISUMI 905. m, C: Johnson-Cook 1983 cartridge brass, one paper |
| Ductile iron (65-45-12) | 460 typical | 1150 sourced | 0.55 / 0.060 estimated | ET cast iron 460. Melting: ET ductile 1149, MISUMI 1150. m, C: Johnson-Cook 1983 Armco iron |
| Titanium (Ti-6Al-4V) | 531 typical | 1668 typical | not yet sourced | Pure titanium values (the Ti-6Al-4V page lists neither): average of ET 540 and Wikipedia 523; MISUMI 1668, ET 1670. The alloy starts to melt somewhat lower |
| Titanium (Grade 2) | 531 sourced | 1668 sourced | not yet sourced | Nearly pure titanium: same numbers as above |

Sources opened 2026-12-03: Engineering ToolBox specific heat of metals (https://www.engineeringtoolbox.com/specific-heat-metals-d_152.html), alloys (https://engineeringtoolbox.com/specific-heat-metal-alloys-d_153.html) and melting temperatures (https://www.engineeringtoolbox.com/melting-temperature-metals-d_860.html); MISUMI metal melting points (https://blog.misumiusa.com/metal-melting-points/); Wikipedia table of specific heat capacities (the page warns its values are unchecked; used only as a cross-check) and the 304, 6061, 7075 and 5052 alloy pages; HyperPhysics specific heats (https://hyperphysics.gsu.edu/hbase/Tables/sphtt.html); Copper Development Association C11000 and C26000 pages. Johnson-Cook constants: as recorded in docs/HEATING_PLAN.md section 5. MakeItFrom and MatWeb refused automated reading and were not used.

## 18. Materials loaded from Joseph's sheet (2026-12-05)

Sixteen materials and six data-only energetics were loaded from Joseph's materials sheet. The sheet was read-only
for us (someone else was still filling it in), so the loader works from a saved copy:
`data/material-sheet/material-sheet-snapshot-2026-12-05.csv` (loaded rows only, audit-notes column left out).

- Re-run: save a fresh snapshot CSV, then `python3 -I scripts/load_material_sheet.py <snapshot.csv>`. It rewrites
  `Sources/ImpactPhysics/MaterialSheetLibrary.swift` (generated; do not edit by hand) and
  `data/material-sheet/blank-cells-report.txt`.
- Values load as given. The 22 materials already in the Library are not touched.
- New metals (7) bend for good: yield and tensile strength from the sheet, with illustrative hardening between them.
  Glass, ceramics, concrete (4) and plastics and fibres (5) spring back and can crack. Real HDPE bends for good;
  here it springs back, like the other soft materials.
- Heat data for the new metals is specific heat and the low end of the melting range, as given. No softening constants.
- Crack numbers for a new material are the sheet's toughness and tensile strength, as given (typed start, not a
  sourced estimate, where the sheet has no toughness: polyethylene fibre, aramid fibre).
- Stored but not used by any run yet: conductivity, expansion, glass transition, softening and decomposition
  temperatures, and all provenance columns (`MaterialProfile.sheetRecords`). "Calibrated failure strain" is empty on purpose.
- Energetics (TNT, C-4, Composition B, nitrocellulose propellant, thermite, Li-ion pack) are data only (density, energy released, and the unreacted heat, conductivity, melting and decomposition numbers the sheet gives; nothing for bulk modulus or shock data yet)
  (`MaterialProfile.energeticData`), not in the Library list; the gas pocket is the only intended consumer.
- Liquids and oak were not loaded, by decision.
