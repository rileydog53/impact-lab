# Material ids for AI-written scenes

Every id below can be written as `"material": "<id>"` in a scene file. The table is generated from the app's own Library (`ImpactCheck --list-materials --markdown`) and `ImpactCheck --ai-showcases` (run by the CI) fails if it drifts from the Library, so it is always current.

**Cracking in a file.** A new body made in the app starts with cracking on. A body in a scene file cracks only if its `fracture` setting is written. For a Library material, write the real-unit form with the two "crack start" numbers from the last two columns, which are what the app uses for a new body of that material:

```json
"material": "aluminum-6061-t6",
"fracture": { "strength": 3.1e8, "energy": 10880 }
```

These are the app's starting values: sourced where the Library has a source, otherwise typical placeholder values (energy 1000 J/m2 is the placeholder). They are not measured for your specimen. Round bodies, fixed supports and layered blocks that also have a notch cannot crack. A custom material (`young`, `density`, `poisson`) may use `"fracture": {}` (illustrative values: strength 3% of stiffness, energy 7 J/m2).

Numbers: E is Young's modulus, density in kg/m3, strength in pascals, energy in J/m2 (crack resistance).

**What every material is in the app (read before choosing one)**
- Every material is an **isotropic continuum**: one stiffness in all directions. Fibre, woven and grain directions are not modelled, so aramid, carbon fibre, G10, UHMWPE and wood behave as if they were uniform solids with their average stiffness. Treat such a scene as a demonstration of the layout, not of the fibre behaviour.
- "Bends for good" materials (metals) have a tabulated flow-stress curve (stress against plastic strain) and are elastic-plastic. "Springs back" materials (glass, ceramics, plastics, rubber, wood, fibre) stay elastic until they crack; no yielding, creep or melting.
- Crack numbers: strength is the stress at which a crack face starts to open and energy is the crack resistance (J/m2). Where the Library has a source they are sourced estimates; where the energy shows exactly 1000 it is the placeholder default (typical, unchecked). Values are the Library's own status; none is measured for your specimen.
- **Heating and rate data**: with the scene switch `heatSoftening` on, metals warm when they bend, hot metal is weaker, and faster hits make metal stronger, using per-material constants (some sourced, some class-typical placeholders). Non-metals have none: they do not warm, soften or melt. Melting is not modelled as a phase change: nothing melts, flows as liquid or burns away (except a charge's own release).
- Failure: cracking (cohesive, along mesh edges) if `fracture` is written; ductile tearing of metals if `heatSoftening` and `ductileTearing` are both true. No fibre pull-out; separation between layers only through a layered body's `bond`.
- Plastic strain-rate dependence exists only as the heating-and-rate data above. Round bodies, fixed supports and notched layered blocks cannot crack.

| Material id | Name | E (GPa) | Density (kg/m3) | Poisson | Crack start strength (Pa) | Crack start energy (J/m2) | What the app does with it | Heating and rate data |
|---|---|---|---|---|---|---|---|---|
| `structural-steel-a36` | Structural Steel (A36-like) | 200 | 7850 | 0.30 | 4.75e+08 | 8.918e+04 | bends for good; flow stress 250 MPa at start, 440 MPa at 12% strain | yes, when heatSoftening is true (warms, softens, strengthens at speed) |
| `stainless-304-annealed` | 304 Stainless Steel | 200 | 7900 | 0.29 | 6e+08 | 2.318e+05 | bends for good; flow stress 200 MPa at start, 560 MPa at 12% strain | yes, when heatSoftening is true (warms, softens, strengthens at speed) |
| `aluminum-6061-t6` | 6061-T6 Aluminum | 68.9 | 2700 | 0.33 | 3.1e+08 | 1.088e+04 | bends for good; flow stress 276 MPa at start, 345 MPa at 12% strain | yes, when heatSoftening is true (warms, softens, strengthens at speed) |
| `copper-c11000-annealed` | Annealed Copper (C11000) | 117 | 8910 | 0.33 | 2.25e+08 | 1000 | bends for good; flow stress 69 MPa at start, 225 MPa at 12% strain | yes, when heatSoftening is true (warms, softens, strengthens at speed) |
| `titanium-ti6al4v-annealed` | Titanium (Ti-6Al-4V) | 111 | 4450 | 0.34 | 9.38e+08 | 6.492e+04 | bends for good; flow stress 890 MPa at start, 938 MPa at 12% strain | yes, when heatSoftening is true (warms, softens, strengthens at speed) |
| `brass-c26000-annealed` | Brass (cartridge, C26000) | 110 | 8555 | 0.31 | 3.27e+08 | 1000 | bends for good; flow stress 107 MPa at start, 327 MPa at 12% strain | yes, when heatSoftening is true (warms, softens, strengthens at speed) |
| `steel-1045-hot-rolled` | Steel (medium carbon, 1045) | 190 | 7800 | 0.29 | 5.93e+08 | 1000 | bends for good; flow stress 320 MPa at start, 593 MPa at 12% strain | yes, when heatSoftening is true (warms, softens, strengthens at speed) |
| `aluminum-7075-t6` | Aluminium (strong, 7075-T6) | 71 | 2810 | 0.33 | 5.66e+08 | 7873 | bends for good; flow stress 491 MPa at start, 566 MPa at 12% strain | yes, when heatSoftening is true (warms, softens, strengthens at speed) |
| `aluminum-5052-h32` | Aluminium sheet (5052-H32) | 69.7 | 2680 | 0.33 | 2.29e+08 | 1000 | bends for good; flow stress 187 MPa at start, 229 MPa at 12% strain | yes, when heatSoftening is true (warms, softens, strengthens at speed) |
| `ductile-iron-65-45-12` | Cast iron, ductile (65-45-12) | 170 | 7100 | 0.29 | 4.9e+08 | 2850 | bends for good; flow stress 340 MPa at start, 490 MPa at 12% strain | yes, when heatSoftening is true (warms, softens, strengthens at speed) |
| `titanium-grade2-annealed` | Titanium, pure (Grade 2) | 103 | 4510 | 0.32 | 4.89e+08 | 1000 | bends for good; flow stress 400 MPa at start, 489 MPa at 12% strain | yes, when heatSoftening is true (warms, softens, strengthens at speed) |
| `soda-lime-glass` | Window glass (soda-lime) | 72 | 2500 | 0.23 | 4.1e+07 | 7.399 | springs back, cracks; never bends for good | none |
| `borosilicate-glass` | Lab glass (borosilicate) | 64 | 2230 | 0.20 | 5.15e+07 | 9.262 | springs back, cracks; never bends for good | none |
| `grey-iron-class30` | Cast iron, grey (class 30) | 98.5 | 7150 | 0.27 | 2.31e+08 | 2118 | springs back, cracks; never bends for good | none |
| `alumina-995` | Ceramic, alumina (99.5%) | 370 | 3940 | 0.22 | 2.645e+08 | 52.08 | springs back, cracks; never bends for good | none |
| `silicon-carbide-sintered` | Ceramic, silicon carbide | 418 | 3100 | 0.17 | 2.3e+08 | 41.89 | springs back, cracks; never bends for good | none |
| `zirconia-3y-tzp` | Ceramic, zirconia (tough) | 210 | 6020 | 0.28 | 4.5e+08 | 632 | springs back, cracks; never bends for good | none |
| `carbon-fibre-epoxy-fabric` | Carbon fibre (woven, epoxy) | 70 | 1600 | 0.10 | 6e+08 | 1000 | springs back, cracks; never bends for good | none |
| `epoxy-bulk` | Epoxy (hard glue/resin) | 2.86 | 1300 | 0.35 | 6.35e+07 | 150 | springs back, cracks; never bends for good | none |
| `polycarbonate` | Polycarbonate (clear tough plastic) | 2.4 | 1205 | 0.37 | 6.5e+07 | 1000 | springs back, cracks; never bends for good | none |
| `pvb-interlayer` | Safety-glass plastic (PVB) | 0.033 | 1070 | 0.48 | 2e+07 | 1000 | springs back, cracks; never bends for good | none |
| `natural-rubber` | Rubber (natural) | 0.003 | 930 | 0.48 | 2e+07 | 1000 | springs back, cracks; never bends for good | none |
| `oak-along-grain` | Oak wood (along the grain) | 12.2 | 756 | 0.37 | 5.1e+07 | 1000 | springs back, cracks; never bends for good | none |
| `steel-4340-hardened` | Steel, high-strength (4340) | 205 | 7850 | 0.29 | 9.5e+08 | 2.859e+04 | bends for good; flow stress 792 MPa at start, 950 MPa at 12% strain | yes, when heatSoftening is true (warms, softens, strengthens at speed) |
| `steel-very-hard-500` | Steel, very hard (wear plate) | 205 | 7850 | 0.29 | 1.55e+09 | 9047 | bends for good; flow stress 1300 MPa at start, 1550 MPa at 12% strain | yes, when heatSoftening is true (warms, softens, strengthens at speed) |
| `aluminum-5083-h131` | Aluminium (marine, 5083) | 70.3 | 2660 | 0.33 | 3.17e+08 | 1.83e+04 | bends for good; flow stress 228 MPa at start, 317 MPa at 12% strain | yes, when heatSoftening is true (warms, softens, strengthens at speed) |
| `tungsten-heavy-alloy-93` | Tungsten alloy (heavy) | 350 | 17600 | 0.28 | 9e+08 | 7965 | bends for good; flow stress 620 MPa at start, 900 MPa at 12% strain | yes, when heatSoftening is true (warms, softens, strengthens at speed) |
| `lead-pure` | Lead | 16 | 11340 | 0.44 | 1.8e+07 | 1.134e+04 | bends for good; flow stress 10 MPa at start, 18 MPa at 12% strain | yes, when heatSoftening is true (warms, softens, strengthens at speed) |
| `magnesium-az31b-h24` | Magnesium (AZ31) | 45 | 1770 | 0.35 | 2.9e+08 | 6318 | bends for good; flow stress 200 MPa at start, 290 MPa at 12% strain | yes, when heatSoftening is true (warms, softens, strengthens at speed) |
| `nickel-superalloy-718` | Nickel superalloy (718) | 200 | 8220 | 0.29 | 1.241e+09 | 4.21e+04 | bends for good; flow stress 1034 MPa at start, 1241 MPa at 12% strain | yes, when heatSoftening is true (warms, softens, strengthens at speed) |
| `boron-carbide-hot-pressed` | Ceramic, boron carbide | 449 | 2520 | 0.17 | 3.5e+08 | 22.15 | springs back, cracks; never bends for good | none |
| `sapphire-alumina-crystal` | Sapphire (crystal alumina) | 400 | 3980 | 0.25 | 4e+08 | 14.65 | springs back, cracks; never bends for good | none |
| `soda-lime-glass-tempered` | Window glass, tempered | 70 | 2500 | 0.22 | 1.6e+08 | 7.647 | springs back, cracks; never bends for good | none |
| `concrete-normal` | Concrete | 30 | 2400 | 0.20 | 3.5e+06 | 32 | springs back, cracks; never bends for good | none |
| `rock-salt-crystal` | Rock salt crystal (NaCl) | 36.7 | 2165 | 0.25 | 2.4e+06 | 1000 | springs back, cracks; never bends for good | none |
| `paraffin-wax` | Paraffin wax | 0.15 | 900 | 0.40 | 1.5e+06 | 1000 | springs back, cracks; never bends for good | none |
| `polyethylene-fibre-uhmwpe` | Polyethylene fibre (ultra-high strength) | 109 | 970 | 0.40 | 3e+09 | 1000 | springs back, cracks; never bends for good | none |
| `fibreglass-g10` | Fibreglass (G10, epoxy) | 24 | 1850 | 0.25 | 3.1e+08 | 8789 | springs back, cracks; never bends for good | none |
| `hdpe` | Plastic, HDPE | 1 | 955 | 0.42 | 3e+07 | 1853 | springs back, cracks; never bends for good | none |
| `acrylic-pmma` | Acrylic (PMMA) | 3.2 | 1190 | 0.37 | 7.2e+07 | 326.4 | springs back, cracks; never bends for good | none |
| `aramid-fibre` | Aramid fibre | 70.5 | 1440 | 0.36 | 2.92e+09 | 1000 | springs back, cracks; never bends for good | none |
| `silicone-rubber-clear` | Silicone rubber (clear, two-part) | 0.002 | 1030 | 0.48 | 6.7e+06 | 1000 | springs back, cracks; never bends for good | none |
