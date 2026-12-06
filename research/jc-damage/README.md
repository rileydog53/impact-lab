# Johnson–Cook fracture (damage) constants for the metals that can tear

`JC_DAMAGE.csv` collects published Johnson–Cook fracture constants D1–D5 for the 11 metals the app now lets tear. It is research data only. Nothing here is wired into the app: the app still uses the constants in `Sources/ImpactPhysics/DuctileTearing.swift`.

All values were read on 2026-12-06.

## The model

    failure strain = [D1 + D2 exp(D3 η)] × [1 + D4 ln(ε̇ / ε̇₀)] × [1 + D5 T*]
    η  = mean stress / equivalent stress   (stress triaxiality)
    T* = (T − T_room) / (T_melt − T_room)

Damage adds up as plastic strain divided by the failure strain, and a piece tears when it reaches 1. This is the same form the app uses.

- `D1`, `D2`, `D3`: how failure strain depends on the stress state. Pulling apart (high η) usually fails sooner than shearing (η near 0).
- `D4`: rate term. `ref_rate_per_s` is the reference rate ε̇₀ the fit used.
- `D5`: temperature term. `T_room_K` and `T_melt_K` are the temperatures of the paired strength fit, copied from `research/jc-constants/JC_CONSTANTS.csv` where the damage source does not print its own.
- `paired_strength_fit`: the A, B, n, C, m set in `JC_CONSTANTS.csv` this row goes with, and whether it is the same temper and test data.

### Sign convention for D3

Papers print D3 two ways. Most write `exp(D3 η)` with a negative D3. Some write `exp(−D3 η)`, or print a positive D3 in a table, with the same meaning. **Every D3 in this CSV is stored in the app's form, `exp(D3 η)`, so a negative D3 means failure strain falls as η rises.** Where a source printed a positive D3, the sign was flipped and the row's notes say so (1045 steel and the Ti-6Al-4V cross-check).

## Confidence and source type

- **sourced**: read in the primary source and matched by a second, independent source.
- **typical**: one source only, a secondary source only, or a fit with an important gap. Usable as a starting point inside its own range.
- **guess**: not used. No row holds a guessed value.
- **BLANK ROW**: no readable published set was found. Number cells are empty and `notes` says what was searched and what came closest. A blank cell inside a filled row means the source did not give that number.

`source_type` is `primary paper` when the fit's own paper or report was read, and `secondary` when the values were read only as quoted by another paper. Where fits disagree, the row holds one and lists the others in `notes`. Fits were **not** averaged: the five constants of one fit only make sense together.

Count: 1 sourced, 6 typical, 4 blank.

## A general caveat

The fracture constants are much less settled than the strength constants. Fits for one alloy can differ several-fold, because the result depends on the specimen shapes, how triaxiality was worked out (initial value at the notch or averaged from a simulation), and the mesh used in the calibration. A fit calibrated with one mesh size will not give the same tearing point at another. Read every row inside its own stress-state, rate and temperature range.

## Materials

**Copper (OFHC).** Johnson and Cook (1985), the classic set. D1–D3 (0.54, 4.89, −3.03) were confirmed as quoted in a Los Alamos report (Thissell et al. 2002). D4 (0.014) and D5 (1.12) are the values the app already uses; no readable source printing them was found in this pass, so treat them as unchecked. The stock is assumed to match the Rockwell F 30 strength fit. The test types and ranges behind the 1985 fit were not re-read. Stress state: tension and shear. Confidence typical.

**Structural steel (A36).** BLANK ROW. No A36 damage calibration with readable numbers was found. The app currently borrows the Armco iron set (Johnson and Cook 1985), which is soft, very ductile iron rather than structural steel. A set for Q235, a related Chinese structural grade, exists but prints a D3 sign that contradicts its own text, so it was not used.

**Medium carbon steel (1045).** Duan et al. (2009), read only as quoted by Wuertemberger and Palazotto (2016). Condition not stated. The quoting table prints D3 as +1.96 and D4 as 0.002; D3 is stored as −1.96 here, and other papers give D4 as 0.0018. The set sits very close to the 1985 4340 set, so it may be an adaptation of it rather than an independent calibration. The paired strength constants come from metal-cutting tests, and Duan's original was not read, so its test range is unknown. Alternative: Murugesan and Jung (2019) calibrated their own sets from room-temperature slow tension on smooth and notched bars, but their strength fit is for hot forming. Confidence typical.

**Low alloy steel (4340).** Johnson and Cook (1985), read as quoted by Wuertemberger and Palazotto (2016). The same set the app already uses. Temper not printed in the quoting source; assumed Rockwell C 30 like the strength fit. Harder tempers fail at lower strain and need their own set. Confidence typical.

**High-hardness steel (quenched and tempered plate, about 500 HB).** Tria and Trębiński (2015), the same paper as the paired strength fit. Room-temperature tension on smooth and notched bars (notch radius 0.5–4 mm) at 10⁻⁴ to 1 /s; compression tests went to about 3500 /s. Modified Johnson–Cook form. D5 is 0 (no temperature term fitted), and D4 is slightly negative, so failure strain falls a little with rate. The authors report that a simpler energy-based criterion (Cockcroft–Latham) predicted break-up better than this fit. Fitted in tension only, at room temperature. Confidence typical.

**Austenitic stainless steel (304).** BLANK ROW. The paper behind the paired strength row (Pavlovic et al. 2026) adopts D1 = 0.04 with D4 = D5 = 0, but its D2 and D3 are in an image table that could not be read. The best lead is Seo et al. (2022, ASME PVP and Nuclear Engineering and Technology), who fitted smooth and notched bars at four triaxialities and six rates; its numbers were not readable here.

**Aluminium 6061-T6.** BLANK ROW. The set the app uses (−0.77, 1.45, −0.47, 0, 1.6) is credited in the app to Lesuer (2000), but that report covers only Ti-6Al-4V and 2024-T3, so the credit is wrong. The same numbers circulate on forums with no source and a report of poor results. Origin not traced.

**Aluminium 7075-T6.** Brar, Joshi and Harris (2009), the same work as the paired strength fit, read from the abstract only. The abstract prints the T6 constants in an order that gives a negative failure strain everywhere; the row uses the only sensible reading (D1 −0.068, D2 0.451, D3 −0.952), which is also how the set is usually repeated. That reordering is an inference. Fitted from smooth and notched tension at slow and high rates and raised temperatures; the exact ranges and reference rate are not in the abstract. Three alternatives (a T651 set from the same work, a Sandia T651 fit and a T73 fit) are in the notes. Confidence typical.

**Aluminium 5083.** Grytten et al. (2006), who fitted D1–D3 to the same Clausen et al. (2004) H116 test data as the paired strength fit and took D4 from Clausen. D5 was set to 0 by choice, not measured. D4 = 0.147 is large: failure strain rises noticeably with rate even though the strength barely changes with rate. The fit gives too little strain between η −1/3 and 0, so the authors capped it there. H116, not the app's H131. Confidence typical.

**Titanium alloy Ti-6Al-4V.** Lesuer (2000), the same report as the paired strength fit, cross-checked against a second paper quoting the same set. Confidence sourced, but with a strong caveat in Lesuer's own report: these constants do not match the measured failure strains well. Hopkinson bar tests near 5000 /s failed at about 0.2 strain regardless of pressure, so D2 = 0 would fit better, and the real failure is by shear banding. D5 = 3.87 is a large temperature effect. A slow-rate Sandia fit (Corona 2018) is in the notes.

**Cartridge brass (70Cu-30Zn).** BLANK ROW. The 1985 Johnson–Cook paper covers only copper, iron and 4340. The closest published work (Klosak et al. 2020, an unspecified brass) used a constant failure strain of 0.7 because rate and temperature effects on failure were small in their tests up to 2200 /s and 453 K.

## Things worth a second look

- The app credits its 6061-T6 set to Lesuer (2000), which has no 6061 data.
- The 7075-T6 abstract prints its constants in an impossible order.
- The common 1045 set is nearly the 1985 4340 set.
- The 5083 D4 is large compared with the alloy's almost rate-free strength.
- Copper D4 and D5 are the app's values but were not confirmed in a readable source.
