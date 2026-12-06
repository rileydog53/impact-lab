# Reference data for sealed vessels and pressure-pocket splitting

`VESSEL_DATA.csv` collects cited engineering values for planned sandbox examples where a sealed vessel, or a block with a pressurised pocket inside it, fails: pressure-vessel bursting, ice-jam splitting and rock splitting. It is research data only. Nothing here is wired into the app.

All values were read on 2026-12-06. Scope is structural and material engineering only: burst pressure against geometry, material strength, toughness and density, and the operating pressures of non-explosive splitting tools used in quarrying and demolition. No brand names, and no injury or harm data.

## Columns

`item, material, geometry/condition, quantity, value, unit, source, source_type, confidence, notes`

- `value` is copied as printed. Where a source gives a range, the range is stored. Rows that pack two or three numbers (for example `UCS / K_IC / density`) keep the same order in `quantity`, `value` and `unit`.
- `source_type`: `primary paper` (the measuring paper or report was read), `standard/regulation` (the official text was read), `patent`, `thesis`, `encyclopedia`, `secondary` (read only as quoted by another source), or `derived` (computed in this PR from numbers in the cited source; the notes say how).
- `confidence`:
  - **sourced**: read in the primary source, regulation or standard, and a second independent source gives a value of the same order for the same kind of material. For code and regulation text, reading the official text counts.
  - **typical**: one source only, a secondary source, an abstract only, or a value with an important caveat in `notes`. Usable as a starting point inside its own conditions.
  - **guess**: not used. No row holds a guessed value.
  - **blank**: number cell empty on purpose; `notes` says why.

Count: 87 rows. 31 sourced, 54 typical, 2 blank.

Conflicting values were **not** averaged. Each row keeps its own grade, temperature, strain rate and test method, and disagreements are written in `notes`.

## 1. Burst pressure against wall thickness and diameter

Thin-wall hoop stress (Barlow): `P = 2 t σ / D`, with `t` the wall thickness, `D` the outside diameter and `σ` the material's ultimate tensile strength (UTS). It is meant for thin walls (D/t ≥ 20) and ignores plastic flow.

- **Measured against predicted.** Savannah River National Laboratory burst three sizes of 60.3 mm Grade B steel pipe (D/t 16, 11 and 7). Barlow, computed here from the paper's measured walls and UTS, came out **6 to 13% below** every measured burst. The paper's own Zhu–Leis flow solution was 2 to 4% high. The von Mises form of Barlow (`4 t σ / (√3 D)`) landed within 1 to 8% above. All three pipes are thicker than Barlow's intended range, so these rows show how far it drifts, not how it behaves on thin line pipe. A companion paper describes Barlow with UTS as roughly the average of 97 thin-wall line-pipe bursts.
- **Gas cylinders.** No measured burst for a named cylinder was readable, so the rows hold the design rules instead: DOT 3AA steel (test at 5/3 × service pressure, wall stress at test ≤ 67% of minimum UTS), ISO 9809-1 steel (test at 1.5 × working pressure, burst ≥ 1.6 × test pressure, so ≥ 2.4 × working) and DOT 3AL 6061-T6 aluminium (burst ≥ 2.5 × service pressure, must stay in one piece and split lengthwise, pressurised at ≤ 1.38 MPa/s).
- **Beverage cans.** The first thing to give is the domed bottom, which flips inside out (dome reversal) at about 89–96 psi (615–661 kPa) for 0.30 mm bottom stock and 105–113 psi for 0.32 mm stock. Bottlers commonly require 90 psi. The sidewall Barlow prediction is left blank because no readable source gave the finished sidewall thickness.

## 2. Ice, rock and concrete

**Freshwater ice.** Density 916.7 kg/m³ at 0 °C (IAPWS), rising slightly as it cools; bubbly ice is lower (899). Tensile strength is about 0.8–2 MPa and depends mainly on grain size (finer is stronger, 1.19 MPa at about 1 mm and 0.80 MPa at 7 mm at −10 °C) and only weakly on rate and temperature (+7 kPa per kelvin of cooling). Compressive strength is about 4–10 MPa at slow to moderate rates and rises to 10–30 MPa at −10 °C and 23–58 MPa at −30 °C in split Hopkinson bar tests at 60–1400 /s. Fracture toughness is about 0.09–0.15 MPa·m^0.5 at moderate to fast loading, higher (to 0.47) at very slow loading. Below about 10⁻⁷ to 10⁻⁶ /s ice creeps in tension rather than cracking.

**Granite.** Density 2600–2650 kg/m³. UCS 132 MPa at 10⁻⁵ /s, 177 MPa at 10⁻² /s (one building granite); tensile 6.6–8.6 MPa at slow rates, 11.8 at 10⁻² /s; K_IC 1.3–1.5 MPa·m^0.5.

**Limestone.** Varies hugely with porosity: dense Solnhofen 241 MPa UCS and K_IC 1.21; Indiana (20% porosity) 71 MPa and 0.94; porous Saint Maximin 10 MPa and 0.28. Indiana Brazilian tensile 4.2–6.0 MPa across four studies. Water saturation cuts UCS by about 28–35% and K_IC by up to 19% in the same study.

**Sandstone.** Also widely spread: densities 1990–2600 kg/m³, K_IC 0.34–1.1 MPa·m^0.5, Brazilian tensile 2.4–8.2 MPa. One stone gave 1.98 MPa in direct tension but 7.7–8.6 MPa in bending, so the test method matters as much as the rock.

**Concrete.** About 2400 kg/m³. Tensile strength from fib Model Code 2010, `fctm = 0.30 fck^(2/3)` (about 2.9 MPa for C30/37), and fracture energy `G_F = 73 fcm^0.18` (about 130–140 N/m). K_IC is left blank on purpose: concrete's apparent toughness grows with specimen size, so codes use G_F instead. Tension is very rate-sensitive (about 2× at 2 /s, over 12× above 100 /s in some tests).

## 3. Non-explosive splitting tools (generic)

- **Hydraulic wedge-and-feather splitters**: a 1987 U.S. Bureau of Mines lab unit ran at up to 16.5 MPa oil pressure for 254 kN radial force in a 22 mm hole; its full-scale design was 0–20.7 MPa for about 1.5 MN. A splitter patent claims 300 tons or more.
- **Borehole hydraulic splitting** (water between two packers): 23 MPa at 26 L/min split biotite granite about 2 m across.
- **Liquid-CO₂ gas-expansion tubes**: heated liquid CO₂ vents through a release plate. Measured outlet peaks were 5.1–5.8 MPa, reached in about 24–31 ms and gone in 52–75 ms, for 0.4–1.2 kg fills. Published estimates of stored energy are typically 0.5–1 MJ per tube (about 0.6–0.8 MJ per kg of CO₂).
- **Expansive cement**: the slow end of the range, closest to ice-jam loading. Pressure builds over hours to days, to 5–38 MPa in steel pipes at 10 °C and up to 83 MPa in a 38 mm hole; granite blocks first cracked after 7.5–23 h. Warmer cement builds pressure much faster.

## Caveats

- Several sources were read through a text extraction that garbled tables (Liu and Miller 1979 rate column, Vavro and Souček 2013 row order). The affected rows say so.
- Some values come from abstracts only (Litwin et al. 2012, Habib et al. 2023, the 2017 AGU packer abstract). They are marked typical.
- The Barlow predictions for the SRNL pipes are computed in this PR, not printed in the paper.
- Rock and ice values are lab-scale. Large natural bodies are usually weaker because they contain bigger flaws.
