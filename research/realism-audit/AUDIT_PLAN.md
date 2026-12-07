# Realism audit: ranked plan (2026-12-07)

Goal: find where the lab gives quietly wrong answers compared with reality and fix the high-value ones. Bar is "satisfactorily realistic", not certified. Every number below is from existing repo notes (RealExperimentResults.swift, research/*, docs/MATERIAL_CHECK.md). **Nothing new was run for this plan**: the cloud sandbox has no Swift compiler or Docker daemon, so new checks must compile and run in CI.

Labels: **Q** = quietly wrong (looks fine, is off), **C** = crash/stop (visible). Cost = agent wall-clock, dominated by CI (~15-19 min per full run) and Mac waits. "Papers" = what Joseph would fetch.

## Ranked items

| # | Item | Likely error now | Q or C | Cost | Papers / data needed |
|---|---|---|---|---|---|
| 1 | **Tearing is mesh-dependent** (copper plate: 16/25/37 pieces on x4/x5/x7; torn-metal energy trend mixed, +81/-5/-24 %). Piece counts and fragment heat follow the mesh, not the metal. | factor ~2 in piece count; hot-spot temps unverified | Q | 3-6 h (nonlocal/fracture-energy trials already failed gates; needs a new idea or acceptance as "illustrative") | Peerlings et al. 1996, Int. J. Numer. Meth. Eng. 39:3391; Bazant & Jirasek 2002, J. Eng. Mech. 128:1119; Borvik et al. 2001 Int. J. Impact Eng. 25:567 (ballistic perforation with JC damage) |
| 2 | **Fragment count vs strain rate (VC-09 ring)** never run. This is the one measured trend that can say whether item 1 matters. Needs AlSi10Mg (not in Library) or a labelled stand-in. | unknown | Q | 1-2 h to build and run on Linux CI | Nieto-Fuentes et al., Int. J. Impact Eng. 180 (2023) 104556 (engrXiv 2823; counts already in CASES.csv); Grady & Benson, Exp. Mech. 23 (1983) 393 (counts are in figures: Joseph to fetch full text) |
| 3 | **Taylor copper 0.666 vs 0.795 measured (-16 %)**; mesh moves it ~1 %. Likely annealed vs half-hard copper plus plane strain; both untested. | -16 % | Q | 30 min: re-run with a half-hard stand-in (raise yield to House's UTS 350 MPa) to see how much of the gap is the material | None (House 1989 already read). Optional: half-hard OFHC flow stress curve |
| 4 | **Pipe burst 70.9 vs 66.5 MPa (+7 %)** but fill ramp is a guess and the stand-in steel (1045) is not pipe steel. Closeness is partly luck (ramp 60 us gave 108 MPa). | +7 % now, +60 % with a fast ramp | Q | 1 h (A106/Grade B curve load, rerun 0.7 mm) | Zhu 2025 Fig. 5 true-stress curve as numbers (by-eye only so far); real fill rate |
| 5 | **Material flags** (PR 39 / docs/MATERIAL_CHECK.md): 304 crack resistance 231,800 J/m2 (derived from K=225 MPa sqrt(m), likely 1-2 orders too tough for a thin-sheet tear), carbon-fibre breaking strength 600 MPa (fabric vs laminate), natural rubber stiffness 3 MPa (source-dependent). 7 materials have no stored crack resistance and fall back to a typed 1000 J/m2. | up to 100x on 304 tearing; 2x on the others | Q | 1-2 h data pass, no solver change | Second source for each: ASTM E1820 J-integral values for 304; Toray T300 fabric datasheet; Gent 2001 rubber text |
| 6 | **Glass cone-crack start speed (VC-07)** never run: steel ball on 19 mm glass cracks at 17 m/s. Checks glass strength and brittle crack start; plane-strain cylinder will differ. | unknown | Q | 1-2 h scene + sweep on Linux CI | Wereszczak et al. ORNL/TM-2011/259 (already cited); soda-lime glass fracture energy second source |
| 7 | **Thin-sheet ballistic limit (VC-05, 78-90 m/s) and plate failure style (VC-04, petals to plug)**. Trend checks only (2D slice cannot petal). | unknown | Q | 1-2 h each, speed sweeps cost ~10 runs | Kpenyigba 2015, Pereira 2013 (already cited); Borvik 2002 full text for VC-06 |
| 8 | **Heat from tearing**: Cu peak ~+220 C after the realism choice, earlier +950 C. Taylor-Quinney share, rate extrapolation to 1e5-1e6 /s, and a 3 % floor past melting are guesses. | factor 2-4 either way | Q | 1 h once JC constants are loaded | JC constants CSV exists (research/jc-constants) but not all loaded; Johnson-Cook 1985 Eng. Fract. Mech. 21:31 for damage constants |
| 9 | **Ice crumb size and granite piece count follow mesh** (granite 1114 pieces with new gas; ice crumbs track element size). Piece sizes are decoration, not measured. | factor of several | Q | 2-4 h and needs a brittle fragment-size law | Grady (1982) J. Appl. Phys. 53:322 fragment size; Duet granite notes |
| 10 | **Gas actuator Mac vs Linux**: leftover kinetic 20.7 vs 44.4 J/m (released energy identical). A touchy scene, not a platform bug. | 2x on a small leftover | Q | 1 h: perturb inputs by 1e-6 and see if the spread matches | none |
| 11 | **Rate extrapolation of hardening beyond the fitted range** and speeds over 300 m/s (app already warns above 150 and 300 m/s). | unknown | Q | folded into 3, 8 | none |

## What the cheap checks need (VC-07, VC-09, VC-05, VC-04)

All four are new `ImpactCheck` cases next to `RealExperimentsCheck.swift`. They run headless on Linux CI (3 shards on a PR) with a hard 600 s cap per case and a 30-minute job cap, and print `RESULT` lines the same way. VC-09 and VC-07 need glass and a ring scene; AlSi10Mg is missing, so a labelled stand-in (6061 aluminium) is used and called out. They are numerical results, not real-world validity.

Not done in this thread yet: **the checks themselves**. This session has no compiler, so code written here would be unchecked until CI builds it. Recommended next step is one PR that adds VC-07, VC-09 and VC-05, using CI as the compiler, then records results in `RealExperimentResults.swift` only from a recorded run.

## Suggested order

1. Items 3 and 5 (cheap, no solver change, big quiet errors).
2. Items 2, 6, 7 (new reference runs, Linux CI).
3. Item 4, then 8 (tighten data behind the two numbers Joseph already sees).
4. Item 1 only after item 2 says how far off the count trend really is. Item 9 and 10 go to the backlog unless a check moves them.

## Papers Joseph can fetch (ready to paste)

- Peerlings, de Borst, Brekelmans, de Vree, Gradient enhanced damage for quasi-brittle materials, Int. J. Numer. Meth. Eng. 39 (1996) 3391-3403.
- Bazant & Jirasek, Nonlocal integral formulations of plasticity and damage: survey of progress, J. Eng. Mech. 128 (2002) 1119-1149.
- Borvik, Langseth, Hopperstad, Malo, Perforation of 12 mm thick steel plates by 20 mm diameter projectiles with flat, hemispherical and conical noses, Int. J. Impact Eng. 27 (2002) 19-35 (full text, for VC-06).
- Grady & Benson, Fragmentation of metal rings by electromagnetic loading, Exp. Mech. 23 (1983) 393-400, doi:10.1007/BF02330054.
- Johnson & Cook, Fracture characteristics of three metals subjected to various strains, strain rates, temperatures and pressures, Eng. Fract. Mech. 21 (1985) 31-48.
- Zhu 2025, Applied Mechanics 6(1) 20, doi:10.3390/applmech6010020: the Grade B pipe stress-strain data as a table.

Citations other than those already in research/validation-cases/CASES.md are from recall; check them before relying on them.
