# Johnson–Cook constants for the Library metals

`JC_CONSTANTS.csv` collects published Johnson–Cook flow-stress constants for the metals in the Impact Lab Library. It is research data only. Nothing here is wired into the app yet: the app still uses its own values in `Sources/ImpactPhysics/MaterialHeatData.swift`, and only copper has heat softening switched on.

All values were read on 2026-12-05.

## The model

    flow stress = (A + B ε^n) × (1 + C ln(ε̇ / ε̇₀)) × (1 − T*^m)
    T* = (T − T_room) / (T_melt − T_room)

- `A_MPa`, `B_MPa`, `n`: yield stress, hardening modulus and hardening exponent at the reference rate and temperature.
- `C`: strain-rate constant. `ref_rate_per_s` is the reference rate ε̇₀ the fit used. A different ε̇₀ changes what C means, so the two always go together.
- `m`: thermal softening exponent. `T_room_K` and `T_melt_K` are the temperatures **the fit used**, which can differ from the Library's own melting value.
- `temper/condition`: heat treatment or hardness of the tested material. A different temper of the same alloy needs its own fit.

## Confidence and source type

- **sourced**: read in the primary paper and matched by a second, independent source.
- **typical**: one primary paper only, a secondary source only, or a fit over a narrow range of rate or temperature. Usable as a starting point, with the caveats below.
- **guess**: not used. No row holds a guessed value.
- **BLANK ROW**: no readable published set was found. These rows have empty number cells and say what was searched in `notes`. A blank cell inside a filled row means the source did not give that number.

`source_type` is `primary paper` when the fit's own paper or report was read, and `secondary` when the values were read only as quoted by another paper. Where several fits exist, the row holds one and the others are listed in `notes`. Conflicting fits were **not** averaged: the constants of one fit only make sense together.

Valid range matters more than the numbers. A fit made at slow rates says little about fast loading, and a fit made at room temperature says nothing about softening. Every fit below should be read inside its own range.

## Materials

**Structural steel (ASTM A36).** From Schwer (2007), who quotes a 2005 Battelle report on hot-rolled A36 that was not found. The row uses Schwer's set with a reference rate of 1 /s (values converted from ksi). The same paper gives a second set calibrated at quasi-static rate (1.9e-4 /s), which Schwer recommends; it is in the notes. The test rate and temperature ranges behind the fit are in the Battelle report, which was not read, so treat the range as unknown. Secondary source only.

**Medium carbon steel (AISI 1045).** Jaspers and Dautzenberg (2002), read only as quoted by Burns et al. (2012). The fit was made for metal-cutting conditions, so it targets high rates and raised temperatures; the exact test range was not checked because the original paper was not read. No reference rate is given in the quoting paper, so that cell is blank. Burns et al. suggest m near 1.7 instead of 1.0 near 600 °C, from one pulse-heated test at 3600 /s. A hot-forming fit (Murugesan and Jung 2019) is in the notes, but its reference temperature is 1223 K, so it does not describe room-temperature behaviour. Secondary source only.

**Low alloy steel (AISI 4340).** Johnson and Cook (1983), for a Rockwell C 30 temper, from torsion and Hopkinson bar tests. Cross-checked against Bertarelli (2016) and Banerjee (2005). B is illegible in the scanned 1983 paper, so B = 510 MPa rests on the Bertarelli table. Banerjee notes a phase change near 1040 K, above which a different m applies. Harder tempers are stronger and need their own fits.

**High-hardness steel (quenched and tempered plate, about 500 HB).** Tria and Trębiński (2015), compression and tension tests from about 2e-4 /s to Hopkinson bar rates at room temperature. m = 1 is an assumed linear softening, not a measured one, and the paper does not print the temperatures used. The same paper's table quotes sets for three similar plate grades (originals not read); they are listed in the notes to show the spread.

**Austenitic stainless steel (AISI 304).** Jiang et al. (2024), Scientific Reports, 40 mm rod with the condition not stated. The constants were found by a genetic algorithm that matched turning-force measurements from 27 cutting runs, not by tension, compression or Hopkinson bar tests, so they describe metal-cutting conditions (rates up to about 10^5 /s) and have not been checked against direct flow-stress curves. The paper prints the melting point as 1400 °C and gives no room temperature. Published 304 sets disagree widely: the same paper's Table 4 lists fits from Zhang et al. (2018), Zou et al. (2023) and Ling et al. (2012), and credits the often-repeated set A 310, B 1000, n 0.65, C 0.07, m 1.0 to Laakso, Agmell and Ståhl (2018). None of those originals was read. All of them are also machining-based, so no single set should be treated as the answer; the notes column lists them without averaging. Confidence typical.

**Aluminium alloy 6061-T6.** Liu (2024), room-temperature tensile tests at quasi-static rates only. No m was fitted, and C rests on a narrow range of slow rates, so it should not be used for fast loading. The paper prints decimal commas; values were read accordingly.

**Aluminium alloy 7075-T6.** Brar, Joshi and Harris (2009), read from the conference abstract only. Tension tests from room temperature to 250 °C. The abstract does not give the reference rate or the temperatures used, so those cells are blank. A T651 set from the same work and a secondary table that quotes it with a different B are in the notes.

**Aluminium alloy 5052.** Al-Khafaji, Davoodi and Niknam (2024), Applied Mechanics, 5052-H34. Their Table 3 is an image, which was read in a browser. A, B and n come from the authors' tensile test at 0.001 /s and C from their split Hopkinson pressure bar tests, all at room temperature. m = 1 is not backed by any test at temperature, and the table gives no room or melting temperature. The temper does not match: H34 is harder than the H32 the app uses, so A in particular will run high for H32. A 2019 Key Engineering Materials paper by Song, Li and Wang covers several temperatures and rates but was not read. Confidence typical.

**Aluminium alloy 5083.** Clausen et al. (2004), 5083-H116, read only as quoted by Rusinek and Rodríguez-Martínez (2009) and cross-checked against Grujicic et al. (2010), so this row is secondary. Clausen's fit is a modified Johnson–Cook form: the rate term is (1 + strain rate / reference rate)^C rather than 1 + C ln(strain rate / reference rate). With C = 0.001 the alloy is treated as almost rate-insensitive, so the difference in form matters little. The tests reach about 1000 /s and run from room temperature upward; Rusinek et al. say the fit matches well only around 300–1500 /s. Grujicic et al. give the same A, B, n and C but m 1.0 with slightly different temperatures and no citation. The temper does not match: H116 is not the H131 the app uses, though both are strain-hardened. Confidence typical.

**Titanium alloy Ti-6Al-4V.** Lesuer (2000), annealed material, fitted to Hopkinson bar data near 10^3–10^4 /s. Cross-checked against Kay (2003), which repeats the set in ksi. Lesuer warns that the logarithmic rate term misses the steep strength rise above about 10^3 /s. T_melt is the solidus, 1605 °C. An older set for softer material is in the notes.

**Commercially pure titanium (grade 2).** Siegel, Laporte and Sauter-Starace (2021), room temperature, 0.008–0.08 /s. The rate range was too small to identify C, and no temperature tests were run, so C and m are blank. A, B and n describe slow loading at room temperature only.

**Nickel superalloy 718.** Iturbe et al. (2017), solution treated and double aged, compression tests from 21 to 1050 °C at 1–100 /s. The fit's melting temperature was not given in what was read. The authors note C would be close to zero if fitted from room-temperature dynamic tests alone. Several other published sets, including the one most often repeated in machining papers, are in the notes; they differ widely, so the temper and test range should guide the choice.

**Tungsten alloy (90W-7Ni-3Fe).** Johnson and Cook (1983), Rockwell C 47, cross-checked against Bertarelli (2016). Fit from torsion tests only, with linear softening assumed (m = 1) rather than measured. The Library's alloy is 93% tungsten, so this is a close relative, not the same alloy. A fit for a 95W-Ni-Cu alloy over 10^-3 to 10^3 /s and up to 1000 °C (Scapin 2015) is in the notes.

**Lead.** BLANK ROW. One paper on pure lead fits a modified Johnson–Cook form, but its constants were not available in what could be read. Another set found was for a lead-antimony alloy, not pure lead.

**Magnesium alloy AZ31B.** Murugesan et al. (2023), sheet, rolling direction, tension at 50–250 °C and 0.005–0.0167 /s. This is a warm, slow range: the rate term says nothing about fast loading, and the reference temperature is 50 °C, not room temperature. C and m came through a page summary and should be checked against the paper's Table 1. A high-rate fit for AZ31B-H24 sheet exists in a 2010 University of Waterloo thesis (Hasenpouth) that could not be read; it would match the Library's sheet better.

**Cartridge brass (70Cu-30Zn).** Johnson and Cook (1983), Rockwell F 67, cross-checked against Bertarelli (2016). This is the same alloy as the Library's C26000 and the same m and C the app already uses (marked "estimated" there). T_room is not printed. A high-rate fit for a different brass is in the notes.

**Ductile (nodular) cast iron.** LLNL report LLNL-TR-522091, read from the abstract. Hopkinson bar compression with a mean rate of 2312 /s, which is the reference rate; rescaling C to a 1 /s reference is not a simple swap. No temperature tests, so m is blank. The iron grade is not named; the Library's is 65-45-12. The app currently borrows Armco iron constants instead.

**Copper (OFHC).** Johnson and Cook (1983), Rockwell F 30, cross-checked against Bertarelli (2016). Confirmed: the app's values (m 1.09, C 0.025, fit melting 1356 K) match. The paper does not print T_room; the app's 294 K comes from Banerjee (2005), which was not re-read here. Fit from torsion tests up to about 400 /s plus Hopkinson bar tension over a range of temperatures.
