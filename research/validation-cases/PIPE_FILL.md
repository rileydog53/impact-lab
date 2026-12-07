# VC-08 · How fast to fill the steel pipe

The "Pressure tank bursts" example is a cross-section of the SCH-40 pipe Zhu burst at 66.5 MPa. PR 143
(`PIPE_GAP.md`) found that the gas fill was the biggest lever on the app's answer, and PR 144 slowed the ramp from
60 µs to 600 µs as a guess. This note grounds the fill in how the real test was run, sweeps it until the answer
stops moving, and sets the example to the result. **Numerical results from this solver only**: being close to the
measurement does not show the app predicts burst pressure.

## How the real pipe was pressurized

From Zhu, *Applied Mechanics* 6 (2025) 20, section 3.3 ([paper](https://doi.org/10.3390/applmech6010020), read at
[mdpi.com/2673-3161/6/1/20](https://mdpi.com/2673-3161/6/1/20) on 2026-12-07):

- The pipe was filled with water and pressurized by air over the water. Welded end plates closed it.
- **SCH-40 pipe 1 (66.5 MPa)**, Procedure 1: pressure raised continuously, "up to burst within three minutes".
- **SCH-40 pipe 2 (66.4 MPa)**, Procedure 3: steps of 1000 psi (6.9 MPa) while elastic and 500 psi (3.4 MPa) while
  plastic, each held until the strain settled.
- No pressure rate in psi per second is printed.

So the two pipes burst within 0.1 MPa of each other at very different loading histories, minutes against hours.
The real burst is quasi-static: it does not depend on how fast the pipe was filled in that range. A three-minute fill
cannot be calculated (the solver's steps are tens of nanoseconds), so the faithful choice is a fill slow enough that
the app's answer also stops depending on it.

## What was wrong with the old fill

The example started the gas at **50 MPa** in one step on an unloaded wall, then ramped energy in over 600 µs.

- A thin-wall estimate of the pressure that first yields the 1045 stand-in in plane strain is
  p = (2/√3) σy ln(ro/ri) = 1.155 × 320 MPa × ln(30.165/26.435) ≈ **48.8 MPa**. The slow runs below show the wall
  starting to bulge at about 48 MPa, which agrees. A sudden load overshoots its static response, so a 50 MPa step
  yields the wall at once. The real pipe was filled from zero.
- At the 600 µs ramp (nominal 0.4 MPa/µs) the wall keeps bulging after the pressure has peaked (73.6 MPa) and tears
  on the way down, at about 30% bore growth. The 70.3 MPa on the card was that falling pressure, not the highest
  pressure the wall held.

## The sweep

New diagnostic: `ImpactCheck --pipe-fill p0=<MPa> rate=<MPa/µs> mesh=<mm> [flow] [steel=zhu]`. The rate is the
nominal pressure rise with the bore held still, (γ − 1) × gas share × energy per kg × fill density ÷ ramp length;
the real rise is slower once the wall yields. Each run prints pressure and bore growth every 10 µs.

Run on Linux (Swift 6.1.3, 4-core cloud machine, this branch), 2026-12-07. Breach pressure is the gas pressure
when the first tear runs through the wall; "highest" is the highest pressure while still sealed. All runs finished
normally with energy books within 1e-6.

| Start | Fill rate (MPa/µs) | Mesh | Breach time | Breach | Highest while sealed |
|---|---|---|---|---|---|
| 50 MPa | 0.4 (old example) | 1.2 mm | 197 µs | 70.3 | 73.6 |
| 5 MPa | 0.4 | 1.2 mm | 309 µs | 68.7 | 74.2 |
| 50 MPa | 0.1 | 1.2 mm | 613 µs | 71.6 | 75.0 |
| 5 MPa | 0.2 | 1.2 mm | 542 µs | 75.1 | 75.2 |
| 5 MPa | 0.1 | 1.2 mm | 1018 µs | 71.3 | 71.9 |
| **20 MPa** | **0.1 (new example)** | **1.2 mm** | **867 µs** | **71.1** | **71.7** |
| 5 MPa | 0.05 | 1.2 mm | 1977 µs | 69.7 | 72.1 |
| 20 MPa | 0.05 | 1.2 mm | 1679 µs | 69.5 | 72.2 |
| 20 MPa | 0.025 | 1.2 mm | 3264 µs | 70.1 | 72.2 |

What it shows:

- **Start pressure:** at 0.1 and 0.05 MPa/µs, starting at 5 or 20 MPa gives the same answer within 0.2 MPa. Both
  stay below yield even with the overshoot of a sudden start. Starting at 50 MPa does not.
- **Fill rate:** from 0.1 MPa/µs down, the highest pressure the wall holds settles at 71.7 to 72.2 MPa, and the
  breach at 69.5 to 71.1 MPa, with no trend between 0.05 and 0.025. Faster fills (0.2, 0.4) scatter by ±3 MPa
  because the wall is still moving when it tears.
- **The pressure history** at slow fills: the wall starts to bulge near 48 MPa, the pressure keeps rising as the
  1045 stand-in hardens, and the wall tears at about 15 to 19% bore growth, close to the highest pressure. That is
  the same order of events as a real hydrostatic burst, where the burst is the highest pressure reached.

**Chosen:** start at 20 MPa, nominal 0.1 MPa/µs (a 2.4 ms ramp; the run is 1 ms and the wall opens near 0.87 ms).
It is the fastest fill inside the settled band, so the example still runs in a few minutes. Halving the rate twice
more moves the breach by about 1 MPa (1.5%).

## The new fill against 66.5 MPa

| Gas | Mesh | Breach time | Breach | vs 66.5 MPa | Highest while sealed |
|---|---|---|---|---|---|
| Uniform | 1.2 mm (example) | 867 µs | 71.1 | +7% | 71.7 |
| Uniform | 1.0 mm | 877 µs | 70.1 | +5% | 71.3 |
| Uniform | 0.7 mm | not run with the new fill | (64.7 with the old 600 µs fill, Mac, PR 143) | | |
| Flowing (experimental) | 1.2 mm | 863 µs | 70.7 | +6% | 71.3 |

- **Mesh:** 1.2 → 1.0 mm moves the breach down 1 MPa with the new fill (it moved 2.5 MPa with the old one). A 0.7 mm run with the new fill was started and stopped on Joey's call to save time; the only 0.7 mm number is the Mac's 64.7 MPa from PR 143, which used the old 600 µs fill from 50 MPa, so it is not a like-for-like point. The mesh trend with the new fill is therefore not known past 1.0 mm.
- **Flowing gas:** with a slow fill the gas has time to even out, so flowing and uniform gas agree within 0.4 MPa.
  With a fast fill they did not (129 against 105 MPa in STAGE6.md), which was the fill, not the gas model.
- **What is left:** the wall material. The Library's 1045 stand-in keeps hardening to 593 MPa at 12% plastic strain,
  so it holds the pressure through a large bulge, while the pipe's own A106 steel reaches its 470 MPa tensile
  strength near 5% strain (Zhu, Table 1 and Figure 5). With the pipe's own curve read from Figure 5 (the same approximate read-off as `--vessel-gap`, `steel=zhu`) and the new fill at 1.2 mm, the wall holds up to 74.1 MPa, then thins while the pressure falls and opens at 61.1 MPa (748 µs). So swapping the steel alone does not settle it: the result depends on whether the peak or the tear is compared with the test. Other candidates, not tested: stiffness of the coarse triangle mesh under plastic flow (`docs/VOLUMETRIC_LOCKING.md`) and plane strain having no end caps.

## Not changed

- The 1045 stand-in steel, the tearing rule, the 20 µs vent and the 1.2 mm mesh.
- The `--vessel-gap` diagnostic still starts at 50 MPa so it reproduces `PIPE_GAP.md`.
- `tests/regression/baseline.json` and `docs/legacy-replay-baseline.txt` (neither contains this example).
