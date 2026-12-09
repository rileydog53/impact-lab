# Material ids for AI-written scenes

Every id below can be written as `"material": "<id>"` in a scene file. The table is generated from the app's own Library (`ImpactCheck --list-materials --markdown`) and `ImpactCheck --ai-showcases` (run by the CI) fails if it drifts from the Library, so it is always current.

**Cracking in a file.** A new body made in the app starts with cracking on. A body in a scene file cracks only if its `fracture` setting is written. For a Library material, write the real-unit form with the two "crack start" numbers from the last two columns, which are what the app uses for a new body of that material:

```json
"material": "aluminum-6061-t6",
"fracture": { "strength": 3.1e8, "energy": 10880 }
```

These are the app's starting values: sourced where the Library has a source, otherwise typical placeholder values (energy 1000 J/m2 is the placeholder). They are not measured for your specimen. Round bodies, fixed supports and layered blocks that also have a notch cannot crack. A custom material (`young`, `density`, `poisson`) may use `"fracture": {}` (illustrative values: strength 3% of stiffness, energy 7 J/m2).

Numbers: E is Young's modulus, density in kg/m3, strength in pascals, energy in J/m2 (crack resistance).

| Material id | Name | E (GPa) | Density (kg/m3) | Poisson | Crack start strength (Pa) | Crack start energy (J/m2) |
|---|---|---|---|---|---|---|
| `structural-steel-a36` | Structural Steel (A36-like) | 200 | 7850 | 0.30 | 4.75e+08 | 8.918e+04 |
| `stainless-304-annealed` | 304 Stainless Steel | 200 | 7900 | 0.29 | 6e+08 | 2.318e+05 |
| `aluminum-6061-t6` | 6061-T6 Aluminum | 68.9 | 2700 | 0.33 | 3.1e+08 | 1.088e+04 |
| `copper-c11000-annealed` | Annealed Copper (C11000) | 117 | 8910 | 0.33 | 2.25e+08 | 1000 |
| `titanium-ti6al4v-annealed` | Titanium (Ti-6Al-4V) | 111 | 4450 | 0.34 | 9.38e+08 | 6.492e+04 |
| `brass-c26000-annealed` | Brass (cartridge, C26000) | 110 | 8555 | 0.31 | 3.27e+08 | 1000 |
| `steel-1045-hot-rolled` | Steel (medium carbon, 1045) | 190 | 7800 | 0.29 | 5.93e+08 | 1000 |
| `aluminum-7075-t6` | Aluminium (strong, 7075-T6) | 71 | 2810 | 0.33 | 5.66e+08 | 7873 |
| `aluminum-5052-h32` | Aluminium sheet (5052-H32) | 69.7 | 2680 | 0.33 | 2.29e+08 | 1000 |
| `ductile-iron-65-45-12` | Cast iron, ductile (65-45-12) | 170 | 7100 | 0.29 | 4.9e+08 | 2850 |
| `titanium-grade2-annealed` | Titanium, pure (Grade 2) | 103 | 4510 | 0.32 | 4.89e+08 | 1000 |
| `soda-lime-glass` | Window glass (soda-lime) | 72 | 2500 | 0.23 | 4.1e+07 | 7.399 |
| `borosilicate-glass` | Lab glass (borosilicate) | 64 | 2230 | 0.20 | 5.15e+07 | 9.262 |
| `grey-iron-class30` | Cast iron, grey (class 30) | 98.5 | 7150 | 0.27 | 2.31e+08 | 2118 |
| `alumina-995` | Ceramic, alumina (99.5%) | 370 | 3940 | 0.22 | 2.645e+08 | 52.08 |
| `silicon-carbide-sintered` | Ceramic, silicon carbide | 418 | 3100 | 0.17 | 2.3e+08 | 41.89 |
| `zirconia-3y-tzp` | Ceramic, zirconia (tough) | 210 | 6020 | 0.28 | 4.5e+08 | 632 |
| `carbon-fibre-epoxy-fabric` | Carbon fibre (woven, epoxy) | 70 | 1600 | 0.10 | 6e+08 | 1000 |
| `epoxy-bulk` | Epoxy (hard glue/resin) | 2.86 | 1300 | 0.35 | 6.35e+07 | 150 |
| `polycarbonate` | Polycarbonate (clear tough plastic) | 2.4 | 1205 | 0.37 | 6.5e+07 | 1000 |
| `pvb-interlayer` | Safety-glass plastic (PVB) | 0.033 | 1070 | 0.48 | 2e+07 | 1000 |
| `natural-rubber` | Rubber (natural) | 0.003 | 930 | 0.48 | 2e+07 | 1000 |
| `oak-along-grain` | Oak wood (along the grain) | 12.2 | 756 | 0.37 | 5.1e+07 | 1000 |
| `steel-4340-hardened` | Steel, high-strength (4340) | 205 | 7850 | 0.29 | 9.5e+08 | 2.859e+04 |
| `steel-very-hard-500` | Steel, very hard (wear plate) | 205 | 7850 | 0.29 | 1.55e+09 | 9047 |
| `aluminum-5083-h131` | Aluminium (marine, 5083) | 70.3 | 2660 | 0.33 | 3.17e+08 | 1.83e+04 |
| `tungsten-heavy-alloy-93` | Tungsten alloy (heavy) | 350 | 17600 | 0.28 | 9e+08 | 7965 |
| `lead-pure` | Lead | 16 | 11340 | 0.44 | 1.8e+07 | 1.134e+04 |
| `magnesium-az31b-h24` | Magnesium (AZ31) | 45 | 1770 | 0.35 | 2.9e+08 | 6318 |
| `nickel-superalloy-718` | Nickel superalloy (718) | 200 | 8220 | 0.29 | 1.241e+09 | 4.21e+04 |
| `boron-carbide-hot-pressed` | Ceramic, boron carbide | 449 | 2520 | 0.17 | 3.5e+08 | 22.15 |
| `sapphire-alumina-crystal` | Sapphire (crystal alumina) | 400 | 3980 | 0.25 | 4e+08 | 14.65 |
| `soda-lime-glass-tempered` | Window glass, tempered | 70 | 2500 | 0.22 | 1.6e+08 | 7.647 |
| `concrete-normal` | Concrete | 30 | 2400 | 0.20 | 3.5e+06 | 32 |
| `rock-salt-crystal` | Rock salt crystal (NaCl) | 36.7 | 2165 | 0.25 | 2.4e+06 | 1000 |
| `paraffin-wax` | Paraffin wax | 0.15 | 900 | 0.40 | 1.5e+06 | 1000 |
| `polyethylene-fibre-uhmwpe` | Polyethylene fibre (ultra-high strength) | 109 | 970 | 0.40 | 3e+09 | 1000 |
| `fibreglass-g10` | Fibreglass (G10, epoxy) | 24 | 1850 | 0.25 | 3.1e+08 | 8789 |
| `hdpe` | Plastic, HDPE | 1 | 955 | 0.42 | 3e+07 | 1853 |
| `acrylic-pmma` | Acrylic (PMMA) | 3.2 | 1190 | 0.37 | 7.2e+07 | 326.4 |
| `aramid-fibre` | Aramid fibre | 70.5 | 1440 | 0.36 | 2.92e+09 | 1000 |
| `silicone-rubber-clear` | Silicone rubber (clear, two-part) | 0.002 | 1030 | 0.48 | 6.7e+06 | 1000 |
