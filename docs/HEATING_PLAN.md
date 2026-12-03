# Heating during impacts: plan

Drafted 2026-12-03. **Planning only. Joseph approved planning, not implementation.** No solver code changes here.
Labels: **[code]** read in the repo, **[source]** from a cited publication, **[calc]** worked out here, **[recall]** from memory and still to be checked before it ships, **[hypothesis]** untested.
Not read for this draft: the Google Doc engineering record, sections 24-27 (too large to pull in this session). The milestone names M3, M3b and M5 come from the coordinator's note; reconcile this plan with those sections before approval.

## 1. What this is, in plain words
When metal bends for good, the work done on it turns mostly into heat. At impact speeds the heat has no time to escape, so a dent gets hot, and hot metal is weaker. Today Impact Lab has no heat at all: the temperature channel is reserved and empty [code: `MaterialState.swift`]. The lab also has no "faster pull makes steel stronger" effect, which pushes the opposite way. `docs/step8-design.md` already estimates the sizes: about 30-60 K local at 150 m/s (2-5% softer), over 10% softer from roughly 220-300 m/s in steel and 340-450 m/s in aluminium [calc, rough]. So **at today's 150 m/s cap heating is a small correction, and it becomes the main missing physics only as the cap rises.** Heating is also a good thing to show on its own: a glowing dent is the Kerbal-style payoff.

## 2. Physics model (staged, each stage useful alone)
**Stage A, adiabatic plastic-work heating.** Per element, per step: `dW = sigma_eq * d_alpha` (flow stress times equivalent plastic strain increment), `dT = beta * dW / (rho0 * cp)`. Taylor-Quinney factor beta about 0.9 as default [source: Taylor and Quinney 1934; Hodowany, Ravichandran, Rosakis, Rosakis 2000, Exp. Mech. 40(2); used as 0.9 in Banerjee 2005]. Measured beta changes with strain, so it is a per-material number with an "assumed" label, not a law. Heat stays in the element that made it (adiabatic).
**Stage B, thermal softening.** Multiply the flow stress by `1 - T*^m`, `T* = (T - 298)/(Tmelt - 298)`, the thermal term of Johnson-Cook [source: Johnson and Cook 1983, 7th Int. Symp. on Ballistics]. The existing stress-strain tables stay as the room-temperature curve, so with heating off the code path and results are unchanged.
**Stage C, rate hardening (Johnson-Cook C term).** `1 + C ln(rate / 1 per s)`. Not strictly "heating", but it must ship with B: heating alone makes steel *more* wrong, because steel is already 15-25% too soft from missing rate hardening [calc: step8-design.md]. The two errors partly cancel today. Recommendation: ship B and C together as one "hot and fast metal" step.
**Stage D, conduction (optional, later).** Explicit diffusion between neighbouring elements. Diffusion length is `sqrt(alpha_th * t)`: steel (about 1.2e-5 m^2/s [recall]) over 1 ms is about 0.1 mm [calc], under one element, so impacts are adiabatic and conduction only matters for slow or long experiments. Low priority.
**Out of scope for now:** thermal expansion, melting and latent heat, friction heating at contacts, fracture-surface heating, adiabatic shear bands (a one-element-wide, mesh-dependent band is what a plain FEM would produce; label, do not pretend) [hypothesis, needs a mesh test].

## 3. Material data needed
Per material: heat capacity cp, melting temperature, Taylor-Quinney beta, and for B and C the Johnson-Cook m and C. Density is already there.
| Material | cp J/kg K | T melt K | JC m | JC C | Status |
|---|---|---|---|---|---|
| Steel (1006 / A36-like) | 452 | 1811 | 1.00 | 0.022 | [source: JC 1983 Table 1, per step8-design.md] |
| Aluminium 6061-T6 | 896 | 925 | 1.34 | 0.002 | [recall], verify |
| Copper (OFHC-like) | 383 | 1356 | 1.09 | 0.025 | [recall], verify |
| The other Library metals (titanium, iron, brass, others) | MatWeb / MakeItFrom for cp and melting range | | | | JC constants are published for few alloys: use generic values and label "estimated" |
Sourcing bar stays as set: Wikipedia, MatWeb, MakeItFrom and data sheets, cross-checked, journals last. cp and melting point are easy and mainstream. m, C and beta are the soft spots: they are fits to specific test conditions, and the app should say "typical value" rather than "measured for this alloy". Glass, ceramics and polymers get no heating (not plastic-flow materials) and say so.

## 4. How it plugs into the solver
- `J2Plasticity.swift`: `J2History` gains `temperature` (and keeps `equivalentStrain`). In `plasticIncrement`, the table lookup uses the stress scaled by the thermal (and rate) factor of the *start-of-step* temperature, so the return map stays a scalar radial return. Then `T += beta * sigma_avg * d_alpha / (rho0 cp)` after the update. This is a staggered scheme [hypothesis: error is small at the step sizes used; check by halving the step].
- The closed forms `plasticWork(at:)` and `storedEnergy` assume stress depends on alpha only [code]. They stop being valid with softening; work must be accumulated incrementally per step. Design note 01 lists the same point.
- **Energy ledger** (design note 01): add explicit `plasticWork` and split it into heat (`beta * W`) and stored cold work (`(1 - beta) * W`). Add a "thermal energy" line so `elastic + stored + heat + kinetic + ...` still closes to the existing gates. Relabel "Plastic dissipation" honestly: today it is yield-level dissipation, undercounting true work by 5-60% for hardening metals [code/calc: note 01]. This relabel is reporting only and can go first, on its own.
- MPM prototype shares `J2Model`; it gets the change for free but stays unapproved as a production path.
- Material state: `temperature` channel moves from reserved to active; scene-file schema needs a version bump with old scenes loading unchanged.
- Cost: one extra scalar per element and a few flops per plastic element; expected under a few percent [hypothesis, measure].

## 5. Verification, in order, numerical before physical
1. Heating off is bit-identical: legacy replay fingerprints unchanged on the existing scene set.
2. Point test: adiabatic uniaxial plastic strain gives `dT = beta * W / (rho cp)` to rounding; and with softening on, matches a hand-integrated ODE.
3. Ledger closes to the existing 1% gates and a tight point-test tolerance (1e-10 for the pure bookkeeping).
4. Time-step and mesh convergence of peak temperature (halve step, refine mesh), reported with the localisation caveat.
5. Published-behaviour checks (physical, labelled as such): adiabatic stress-strain trend for steel at high rate [source: JC 1983 / Hopkinson-bar data, to select]; Taylor-impact final length and temperature rise vs published Johnson-Cook simulations, labelled **plane strain, not a round-bar match** as the existing `--taylor-trend` already does.
6. Interaction with the speed-cap sweep: rerun `--speed-limit` scenes with B and C on; report where results change materially. Not yet coordinated with that thread (no output seen yet).

## 6. How it shows up in the app, plain words
- A Run setting: **"Heating: on / off"** (plain words, technical term in the tooltip).
- A colour mode for the replay: **Temperature** beside stress, with a scale in degrees C, and a readout **"Hottest spot: 214 C at 0.12 ms"**.
- Material Library gains "Heats up by (specific heat)", "Melts at", with "typical value" or "estimated" tags.
- A visible note whenever a result is outside tested range, replacing the current no-heating warning: "Heat is modelled as staying where it is made, no spreading." Above melting the cell is marked "past melting: the model stops being trustworthy here" rather than the run being blocked.
- **Simulated vs illustrative:** the temperature colours are solver output. Any glow, haze or sparks added for looks must be a separate toggle and labelled "effect, not simulated".
- Credits area: Johnson-Cook, Taylor-Quinney and data sources.

## 7. Milestones and effort (one focused thread each, rough)
| Step | What | Effort | Needs Joseph |
|---|---|---|---|
| H0 | Ledger relabel and true-plastic-work line, reporting only | 0.5-1 day | No, can go as docs/reporting |
| H1 | Material heat data and Library fields, no physics | 1 day | No |
| H2 | Adiabatic heating plus temperature display, softening **off** | 2-3 days | Solver change, yes |
| H3 | Thermal softening and rate hardening together, behind a toggle | 3-4 days | Yes (changes results) |
| H4 | Speed sweep with H3, evidence for raising the cap | 1-2 days (about 12 min per sweep) | Cap decision |
| H5 | Conduction, shear-band study | open-ended | Later |

## 8. Decisions for Joseph
1. **Ship heating and rate hardening together (recommended), or heating alone?** Heating alone would make steel results less accurate than today. Recommend together, behind one "Heating and speed effects" toggle.
2. **Default.** Recommend off for saved scenes (results stay reproducible), on for new metal experiments once H3 is verified in the app.
3. **Show heat first, soften later?** Recommend yes: H2 displays temperature without changing any result, so he sees the idea before it changes physics.
4. **Relabel "Plastic dissipation" now (H0) or with H2?** Recommend now: the number is misleading today.

## 9. Open items and risks
- Sections 24-27 of the engineering record not reconciled with this plan.
- JC constants marked [recall] need checking before use.
- Local softening can trigger localisation, which is mesh-dependent; results at high strain are qualitative.
- Numerical regression passing does not mean the heating is real-world valid; only the benchmark comparisons in section 5 speak to that.
