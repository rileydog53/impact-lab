# Published impact experiments to use as reference checks

`CASES.csv` lists nine published experiments (78 rows) with their geometry, materials, input speed or pressure and measured outcome, so that Impact Lab runs can be compared against real tests. It is research data only. Nothing here is wired into the app, and no Swift was changed.

All sources were read on 2026-12-06. Scope is engineering impact and pressure testing only: rods hitting walls, strikers hitting plates, spheres hitting glass, pipes bursting, rings stretching apart. No weapon-effectiveness or injury data.

## The one thing to know first

Impact Lab is **2-D plane strain only** (`Sources/ImpactCheck/TestMachine.swift`, `VTKExport.swift`; there is no axisymmetric mode). A plane-strain run is a slice through something infinitely long in the third direction. So a "rod" in the app is really an endless flat slab, and a "sphere" is an endless cylinder lying on its side. Most classic impact tests are round (rods, spheres, round plates), which is why most cases below are graded **poor** for direct numeric comparison. They are still useful as **trend** checks (does the final length fall with speed, does the plate plug or petal, does glass crack at tens of m/s rather than hundreds), and they become **approx** or **good** if an axisymmetric mode is ever added.

`2D_fit` means fit to the app as it is today:

- **good**: the real test is itself close to plane strain, so numbers can be compared directly.
- **approx**: the 2-D slice captures the main mechanics, but some 3-D effect (plane stress instead of plane strain, how the load is applied) will shift numbers.
- **poor**: the real test is round. Use it for trends and failure mode only. Expect numbers to differ, and don't tune materials to close that gap.

## Columns

`case_id, setup, material, input, measured_output, value, unit, uncertainty, 2D_fit, source`

- `value` is copied as printed (converted to SI where the source used inches or ft/s; the original is kept in `uncertainty` or `setup`). Rows that pack two numbers use ` / ` in the same order as `measured_output`.
- A **blank** `value` is on purpose: the source shows the result only in a figure, or was not readable. The `source` cell says why.
- Conflicting values were not averaged. Each test keeps its own temper, size and speed.

## Cases

### VC-01 Taylor test, copper rod on a hard anvil
House (1989), Air Force Armament Laboratory report. Rods 7.595 mm across, lengths 11.43 to 76.20 mm, half-hard copper (OFHC and DPTE), 120 to 200 m/s. Two measured shots with error bands (final length 60.554 ± 0.025 mm from 76.20 mm at 166 m/s; 9.119 ± 0.025 mm from 11.43 mm at 168 m/s), plus the report's straight-line fits of final length against speed. Mushroom diameter is plotted only, so it is blank.
- **2D fit: poor.** A round rod mushrooms in all directions; a plane-strain slab can only spread sideways, so it shortens less. This matches the decision already in `docs/step8-design.md`: the app's Taylor check is a trend check only.
- **Material mismatch:** the Library's copper is annealed C11000, House's is half-hard. Half-hard copper is stronger, so the app's softer copper should shorten more, while plane strain makes it shorten less. The two effects pull in opposite directions.

### VC-02 Taylor test, aluminium rods
Same report: straight-line fits for 6061-T6 (valid to about 330 m/s) and 2024-T4 (to about 290 m/s) for final length and undeformed rear length. The fits are within about 1% on average for final length and 4% for undeformed length. Their intercepts are above 1, so they only hold inside the tested speed range (about 120 m/s and up), not near zero.
- **2D fit: poor**, same reason as VC-01. 6061-T6 is in the Library; 2024 is not.

### VC-03 Taylor test, 4340 steel (conditions only)
The classic 4340 shots (Johnson and Cook 1983, Rc 30, 208 to 343 m/s; Gust 1982, Rc 40) are listed with their conditions, but the outcomes are **blank**: they are printed only as figure dots, and the OCR copy of Johnson and Cook cannot be read for them. The OCR also reads the top speed as 348 m/s where Banerjee's table lists 343 m/s; not resolved.

### VC-04 Blunt cylinder into aluminium and titanium plates
NASA Glenn (Pereira et al. 2013), a jet-engine fan-containment study. 12.7 mm (one 19.05 mm) blunt titanium or tool-steel cylinders into clamped 381 mm square plates of 2024 aluminium (3.2 to 12.7 mm) and Ti-6Al-4V (2.3 to 12.7 mm). The CSV has the approximate penetration speed for all eight set-ups (191.7 to 243.8 m/s) and the full impact/exit speed pairs for the 6.35 mm titanium plate.
- **Failure modes (from the report):** thin titanium (2.3 and 3.6 mm) petals and flaps; 6.35 and 12.7 mm plates form a plug, tapered at the front. On 12.7 mm titanium a plug formed but stayed in place at about 176 to 182 m/s, and was pushed out at about 192 m/s.
- **Scatter:** on 6.35 mm titanium a 715 ft/s shot was stopped and a 710 ft/s shot went through, so the stopped and through results overlap there. The 12.7 mm aluminium plates had a wide overlap band that the authors put down to friction.
- **2D fit: poor.** The real plug is a round disc; a plane-strain plug is a strip with two shear edges instead of a ring. Use it to check that the failure mode changes from petals to plugs as the plate gets thicker, not for the speed itself.
- **Not read:** the fixture opening size (in a figure only) and the October 2014 erratum.

### VC-05 Rigid strikers into thin IF steel sheet
Kpenyigba et al. (2015). 13 mm, 30 g maraging-steel strikers with conical, hemispherical and two mixed noses, into 1 mm interstitial-free steel, 35 to 180 m/s. Ballistic limits 78 to 90 m/s from their fitted residual-speed curves. Hemispherical noses pushed out a plug; conical noses made petals.
- **2D fit: poor.** Petals are a 3-D tearing pattern. The paper gives both a 100 × 100 mm active area and a span-to-striker ratio of 3.85 (about 50 mm), which don't agree; not resolved. Test-by-test numbers are plotted only.

### VC-06 Strikers into 12 mm Weldox 460 E steel (abstract only)
Børvik et al. (2002), the standard steel plate plugging dataset. **Abstract only**: ballistic limit "close to 300 m/s" for hemispherical and conical noses, "considerably lower" for blunt noses (blunt value left blank). Plate size and striker mass come from secondary papers. Included because it is the case most other models are checked against, so it is worth reading in full later. Weldox 460 E is not in the Library.

### VC-07 Sphere onto thick glass: when cone cracks start
Wereszczak et al. (2011), Oak Ridge report. 12.7 mm spheres of five materials onto 19 mm thick float glass, 6.6 to 30.5 m/s. The lowest speed at which a cone crack appeared: 17 m/s for steel, 12 m/s for glass, borosilicate and silicon nitride spheres, 9.8 m/s for alumina. A second source (Chaudhri 2015) gives the upper end: 1 mm steel spheres still made cone cracks up to about 180 m/s in soda-lime glass, and splinter-type cracks above that.
- **2D fit: poor.** A cone crack is round. The plane-strain version (a cylinder on its side) makes two straight cracks and is loaded along a line, so its threshold speed will differ. Good for checking that glass cracks at tens of m/s, and that soda-lime glass is in the Library.

### VC-08 Thick-ish steel pipes burst by internal pressure
Zhu (2025), Savannah River National Laboratory. Same tests as `research/vessel-data/VESSEL_DATA.csv` (rows copied here so this file stands alone; the predictions and Barlow comparisons stay in the vessel file). 60.3 mm Grade B pipe, walls 3.73, 5.44 and 8.81 mm, burst at 66.5 and 99.1 MPa (the thickest failed at an end weld at 171.6 MPa, a lower bound).
- **2D fit: good.** A cross-section of a long pipe away from its ends is plane strain, which is exactly the app's model. This is the best numeric check in the set. The tear direction (along the pipe) can't be shown in a cross-section; only where around the ring it opens.
- Grade B pipe steel is close to, but not the same as, the Library's A36.

### VC-09 Rings stretched until they break into pieces
Nieto-Fuentes et al. (2023), gas-gun ring expansion of 3D-printed AlSi10Mg. 18 mm rings, 2 × 2 mm section, 197 to 385 m/s striker speed, hoop strain rates about 7,900 to 15,400 /s. Every test's fragment count is listed (4 to 11 seen on video, 3 to 10 recovered). The count rises with strain rate, and tests at nearly the same rate differ by up to about 3 fragments.
- The classic copper and 1100-O aluminium rings of Grady and Benson (1983) are listed with conditions only. Their counts are in figures and were not readable.
- **2D fit: approx.** The ring lies in the app's plane, which fits. But a thin ring is in plane stress, not plane strain, and the real ring is pushed by an expanding steel tube, not given a clean outward speed. So expect the app's counts to differ; which way was not checked.
- **Why it matters:** this is the measured fragment-count trend the three-mesh test in `research/mesh-regularization/REPORT.md` (section 6) has been missing. A settled mesh should give a count that rises with strain rate and lands in the same few-to-ten range, not a count that changes with mesh size.
- AlSi10Mg is not in the Library. The values were read from the engrXiv preprint; the journal version was not read.

## What couldn't be verified

- **Abstract only:** VC-06 Børvik (2002). **Not read at all:** Gust (1982), Grady and Benson (1983) full text, the NASA 2014 erratum.
- **Figures only, so left blank:** all Taylor mushroom diameters, the Johnson and Cook / Gust 4340 outcomes, Grady–Benson fragment counts, NASA fixture opening, Kpenyigba per-shot residual speeds.
- **Copper plates:** no open source with measured perforation data for copper plates was found, so there is no copper plate case.
- **Source quirks kept as printed:** NASA lists the 12.7 mm titanium striker as 126.3 g in Table 4 and 126.2 g in Table 7. House's OFHC max deviation reads 42.39% in Table 3 and 42.09% in the text (that row is not used). In VC-09 the fragment-count labels Nv (video) and Nr (recovered) are inferred from the same group's 2025 titanium paper. The preprint's table text also had some mass columns that look shifted, so only the counts and rates were used.
- House (1989) Table 5 does not say whether its two shots were OFHC or DPTE copper.
- **Speeds above 150 m/s:** the app shows a speed note above 150 m/s and a stronger one above 300 m/s. VC-02, VC-04, VC-06 and VC-09 sit above 150 m/s; VC-09 runs reach 385 m/s.

## Sources

- J. W. House, *Taylor Impact Testing*, AFATL-TR-89-41 (1989), https://apps.dtic.mil/sti/pdfs/ADA215018.pdf
- G. R. Johnson and W. H. Cook, Proc. 7th Int. Symp. on Ballistics (1983) 541–547, OCR at https://ia800406.us.archive.org/4/items/AConstitutiveModelAndDataForMetals/A%20constitutive%20model%20and%20data%20for%20metals_text.pdf; test list in S. Banerjee et al., https://arxiv.org/abs/1201.2476
- W. H. Gust, J. Appl. Phys. 53(5) (1982) 3566–3575 (not read)
- J. M. Pereira et al., NASA/TM-2013-217869 (2013), https://ntrs.nasa.gov/citations/20130013684
- K. M. Kpenyigba et al., Int. J. Impact Eng. 79 (2015) 83–94, https://doi.org/10.1016/j.ijimpeng.2014.10.007 (author copy https://bura.brunel.ac.uk/bitstream/2438/10681/3/FullText.pdf)
- T. Børvik et al., Int. J. Impact Eng. 27(1) (2002) 19–35 (abstract only)
- A. A. Wereszczak et al., ORNL/TM-2011/259 (2011), https://info.ornl.gov/sites/publications/files/Pub31450.pdf
- M. M. Chaudhri, Phil. Trans. R. Soc. A (2015), https://doi.org/10.1098/rsta.2014.0135 (copy https://core.ac.uk/download/42338289.pdf)
- X.-K. Zhu, Applied Mechanics 6(1) (2025) 20, https://doi.org/10.3390/applmech6010020
- D. E. Grady and D. A. Benson, Exp. Mech. 23(4) (1983) 393–400, https://doi.org/10.1007/BF02330054 (abstract only)
- J. C. Nieto-Fuentes et al., Int. J. Impact Eng. 180 (2023) 104556, https://doi.org/10.1016/j.ijimpeng.2023.104556 (preprint https://engrxiv.org/preprint/view/2823)
