# Freshwater ice values (2026-12-10)

Table supplied by Joseph from an outside model (Astra/Neon) citing civilian sources. **Not re-read from the papers**:
the cloud session cannot open paywalled sources. Not yet cross-checked against a second source (CLAUDE.md rule), so
treat every row as "reported, unchecked". Clear, low-porosity ice near -5 C and -1 C.

| Property | Value used | Range | Reliability | Source named |
|---|---|---|---|---|
| Density | 917 kg/m3 | 916.7-917.6 | well established | CRC Handbook (Harvey) |
| Young's modulus E | 9 GPa | 8.5-9.5 | well established, short-time elastic; slow loading softer (creep) | Leppäranta, Mechanics of Lake Ice, 5.2.1 |
| Poisson nu | 0.33 | 0.32-0.35 | well established | Leppäranta 5.2.1 |
| Tensile strength | 1 MPa | 1-2 | rough; cracked river/lake sheets lower | Gold, Eng. Properties of Fresh-Water Ice |
| Compressive strength | not used by the solver | 3-8 MPa (-5 C), 1-3 (-1 C) | rough, rate dependent | Eranti and Lee, Cold Region Structural Engineering |
| Fracture toughness K_Ic | 0.10 MPa sqrt(m) | 0.05-0.15 | rough | Hooke; Liu and Miller 1979 |
| Fracture energy G_c | 1 J/m2 | 0.25-2.2 | calculated, G=(1-nu^2)K^2/E (0.99 J/m2) | Ibrahim, Handbook of Structural Life Assessment |
| P / S wave speed | 3.8 / 1.9 km/s | 3.6-3.9 / 1.7-1.95 | well established | Podolskiy and Walter, Cryoseismology |
| Specific heat | 2.06 kJ/kg K (-5 C), 2.09 (-1 C) | | well established | CRC Handbook |
| Latent heat of melting | 333 kJ/kg | | well established; **no melting model in Impact Lab** | CRC Handbook |
| Ductile-brittle transition rate | not used | bending 1e-5 to 1e-4 /s; compression 1e-4 to 1e-3 /s | rough | Han et al.; Schulson and Renshaw |

## Second outside answer (Gemini Neon, 2026-12-10), cross-check
A second, independent table came back from another model. Neither was read from the papers by us, so this is two
outside answers agreeing, not a verified source check. Its named sources (unchecked): Petrenko and Whitworth, Physics of
Ice (1999); Gold, J. Glaciology 19(81) (1977); Ashton, River and Lake Ice Engineering (1986); Petrovic, J. Mater. Sci.
38 (2003); Schulson and Duval, Creep and Fracture of Ice (2009); Schulson, Eng. Fract. Mech. 68 (2001); Hobbs, Ice
Physics (1974); Cuffey and Paterson, The Physics of Glaciers (4th ed.).

| Property | First table | Second table (-5 C / -1 C) | Agree? |
|---|---|---|---|
| Density | 917 | 917.4-917.6 / 916.8-917.0 (bubbly river ice 870-917) | yes |
| Young's modulus | 9 GPa | dynamic 9.0-9.4 / 8.8-9.2; slow effective 5-8.5 / 3-7 | yes for dynamic; slow loading is softer |
| Poisson | 0.33 | 0.31-0.33 / 0.32-0.34 | yes |
| Tensile strength | 1-2 MPa | 0.7-1.2 (field scale) / 0.5-1.0; flawed river ice 0.4-1.0, candled 0.1-0.5 | yes; second leans lower, supports using 1 MPa |
| Compressive strength | 3-8 / 1-3 | 3-8 / 1.5-4 | yes |
| K_Ic | 0.05-0.15, use 0.10 | 80-140 kPa sqrt(m) | yes |
| G_c | about 1 J/m2 (0.25-2.2) | about 1.0 (0.6-2.2) | yes |
| P / S speed | 3.8 / 1.9 km/s | 3.78-3.87 / 1.88-1.96 | yes |
| Specific heat | 2.06 / 2.09 kJ/kg K | 2.06 / 2.09 | yes |
| Latent heat | 333 kJ/kg | 333.6 | yes |
| Pressure melting | about 60 MPa / 13.2 MPa | same | yes |
| Transition rate (compression) | 1e-4 to 1e-3 /s | 5e-4 to 3e-3 / 1e-3 to 1e-2 | same order |
| Transition rate (tension) | bending 1e-5 to 1e-4 | tension 1e-7 to 1e-6 / 1e-6 to 1e-5 | different loading mode; not used |

## Warnings from the second answer (model claims, not checked here)
- A tensile strength set too high gives "popcorn" shattering: the energy released at crack start scales as f_t^2/2E'
  while the characteristic length E'G/f_t^2 shrinks as f_t^-2. Keep field-scale strength about 1 MPa, not lab 3 MPa.
- Elements much larger than about 2x the characteristic length risk snap-back (hidden extra toughness). The example mesh
  (2 mm) is far below that by the 10 mm length; the app's own cracking rule uses the shorter 3.2 mm length, where 2 mm
  is not resolved. Both statements hold; the mesh-dependence finding above stands.

## What changed in the app
Nothing numeric. The ice-breakup job example and the ice-sheet showcase already used E 9 GPa, nu 0.33, rho 917,
strength 1 MPa, G 1 J/m2; those now cite the table above in the example's source note, limitations text and Credits.
There is no ice row in the Material Library (none exists in main), so nothing was changed there. Specific heat,
wave speed and latent heat are recorded here only; the ice examples do not heat or melt.

## Mesh check (from existing runs, not new ones)
Cracking length E'G/f^2 with E' = E/(1-nu^2) = 10.1 GPa is **10 mm**. The audit's l_c (research/breakup-audit) divides
by pi and gives 3.2 mm; both definitions are in use, the app's rule uses the 3.2 mm one. The job example's mesh is
2 mm (about 5 elements per 10 mm, 1.6 per 3.2 mm). The showcase uses 3 mm.
Measured earlier (BREAKUP_AUDIT.md, numerical only): local rule 2 mm gave 481 pieces; averaged rule with speed limit gave
245 pieces at 2 mm and 432 at 1.4 mm. So the ice example **is mesh dependent**: a quietly wrong result (piece count
follows the mesh), not a crash. Halved spacing and a rotated grid were **not** run for this PR.
