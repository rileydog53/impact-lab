# Heating during impacts: plan

Drafted 2026-12-03, revised the same day after reconciling with the engineering record (Google Doc sections 24-27). **Planning only. Joseph approved planning, not implementation.** No solver code changes here.
Labels: **[code]** read in the repo, **[record]** from the engineering record, **[source]** read in a cited publication, **[calc]** worked out here, **[recall]** from memory and not yet checked, **[hypothesis]** untested.

## 1. In plain words
When metal bends for good, much of the work done on it becomes heat. At impact speeds the heat has no time to escape, so a dent gets hot, and hot metal is weaker. Today Impact Lab has no heat: the temperature channel is reserved and empty [code: `MaterialState.swift`]. It also has no "pulled faster, stronger" effect, which pushes the other way.
`docs/step8-design.md` estimates the size [calc, rough]: about 30-60 K local at 150 m/s (2-5% softer), over 10% softer from about 220-300 m/s in steel and 340-450 m/s in aluminium. **At today's cap heating is a small correction. It becomes the main missing physics only as the cap rises.**

## 2. Reconciliation with the engineering record (sections 24-27)
The record already names the milestones; this plan follows them and does not replace them.
| Record | What it says | How this plan fits |
|---|---|---|
| **M3** (26.x) | Adiabatic thermomechanics: specific internal energy per point, heat source beta x plastic work, cold-work and heat ledger channels, temperature field and gauges, **off by default** | Stages H2 below |
| **M3b** | Temperature-dependent flow stress (Johnson-Cook) with sourced parameters | Stage H3 below |
| **M5** | Thermal expansion and conduction on the same mesh, analytic gates first, then scoping of a quasi-static or implicit path for slow thermal experiments | Stage H5 below |
| 27.6 D2 | Correct the terminology now, **defer changing the heat partition**; withhold a universal beta | H0 below; changes my first draft |
| 27.6 D5 | Fracture verification (25.5) comes first; **defer heating until that yields evidence** | Heating sits behind it; see section 8 |
| 27.6 D3 | Leave the primary thermal variable open; each model defines state, reference temperature, units; test an elastic unload and an independent plastic path first | Adopted, section 4 |

**Conflicts found with my first draft, now fixed:**
1. **Double counting.** My draft said "heat = beta x W_p, rest stored". The record shows the solver already keeps the hardening part H as stored energy. Adding 0.9 x W_p as heat on top overspends the work: at 2% strain for the shipped copper table, W_p = 2.0475 MJ/m3, H = 0.6675, D = 1.3800, and 0.9 x W_p overspends by 0.46275 MJ/m3 [record 27.5]. So the partition cannot just be bolted on.
2. **"A universal 0.9 is incorrect"** [record 27.5]. Beta is a labelled experimental assumption over a stated range, and mechanical stress-strain data alone do not identify it. The sources behind 0.9 are specific metals (2024-T3 aluminium, alpha-titanium infrared tests).
3. **The copper drop-weight demonstration is under-specified** [record 27.5]: the workshop supports only an initial velocity, and a free equal-mass platen at 3 m/s supplies about 4.5 J/kg, which heats copper by about 0.012 K. The "about 40 K" figure applied to an assumed stress and strain, not to that fixture. A different demonstration is proposed in section 7.
4. **Predictive temperatures need prerequisites** [record 27.5/27.6]: an independent work-conjugate material-point test and separately sourced calorimetry before the app shows temperatures as predictions.
5. **Elastic energy must not heat.** Dividing total internal energy by heat capacity would turn reversible elastic storage into spurious heating.

## 3. Physics model (stages, each useful alone)
- **H2 / M3, adiabatic heating.** Heat source from plastic work in each element, heat stays where it is made. Two ways to settle the partition (decision 2 below):
  - **Option P1, use the model's own split.** Heat = the existing modelled dissipation D = Y0 x alpha; the stored hardening H stays stored. No new constant, no double counting, ledger unchanged. Implied heat share is Y0/Y per increment (69/130 = 0.53 for the shipped copper table), which is a consequence of the table, not a measured beta. [record 27.5]
  - **Option P2, an explicit beta.** Heat = beta x W_p, stored = (1 - beta) x W_p, which replaces today's partition and changes the model's stored-energy assumption; beta becomes a sourced, labelled input per material. The old convention stays behind a version flag for legacy replay.
  Recommendation: P1 first (cheap, honest, matches the record's "defer"), P2 only after an independent calorimetry source is chosen.
- **H3 / M3b, thermal softening.** Multiply flow stress by 1 - T*^m, T* = (T - T0)/(Tm - T0) [source: Johnson and Cook 1983; Banerjee 2005 uses T0 = 294 K]. Existing tables stay as the room-temperature curve, so off means unchanged.
- **H3 companion, rate hardening (JC C term).** Not in the record's M3b wording; my addition. Steel is already 15-25% too soft without it [calc: step8-design.md] and heating alone would widen that. Recommend H3 ship both behind one switch, or at minimum warn that heating alone makes steel results less accurate. Needs Joseph's call.
- **H5 / M5, conduction and expansion.** Explicit diffusion on the same mesh. The record quotes diffusivity about 1.4e-5 m2/s for steel and 7e-5 for aluminium ("to be re-sourced") [record 26.x]; over 50 ms heat moves only 1-2 mm, so impacts are effectively adiabatic and conduction matters for slow experiments only.
- **Not in scope:** melting and latent heat, contact friction heating, fracture heating (report fracture work separately until a partition is justified [record]), shear bands (a one-element-wide, mesh-dependent band is what plain FEM would show; label it) [hypothesis, needs a mesh test].

## 4. Solver hooks
- State: per-element sensible thermal energy or temperature, whichever is chosen, with reference temperature and units stated; start by evolving sensible heat or T for an uncoupled adiabatic model and audit the conversion independently [record 27.6 D3]. Material-state `temperature` channel becomes active; scene schema gets a version bump, old scenes load unchanged.
- `J2Plasticity.swift`: the closed forms `plasticWork(at:)` and `storedEnergy` assume stress depends on alpha only [code]. With softening they stop being valid; work must be accumulated incrementally, `W_p += sigma_eq x d_alpha`. Table lookup uses the start-of-step temperature, so the return map stays a scalar radial return. Staggered update, error to be checked by halving the step [hypothesis].
- Ledger: add heat and cold-work lines; do not re-sum the diagnostic plastic-work subtotal in the total-energy ledger [record 27.6 D2]. Fracture work reported separately.
- The MPM prototype calls the same `J2Model`, so it would inherit the change; it stays unapproved as a production method.
- Cost: one scalar per element; expected small [hypothesis, measure].

## 5. Material data, with sources
Needed per metal: specific heat cp, melting temperature, and for H3 the JC constants m and C (A, B, n only if a JC curve is used; the shipped tables are not JC). Sources read this session:
| Material | cp J/kg K | Tmelt K | m | C | Source / status |
|---|---|---|---|---|---|
| 1006 steel (A36-like proxy) | 452 | 1811 | 1.00 | 0.022 | [source] Johnson and Cook 1983 Table 1, row "1006 STEEL ... 7890 452 1811 350 275 .36 .022 1.00" |
| OFHC copper (C11000 proxy) | 383 | 1356 | 1.09 | 0.025 | [source] same table, row "OFHC COPPER ... 383 1356 90 292 .31 .025 1.09"; **cross-check:** Banerjee 2005 Table 4 repeats 90, 292, 0.025, 0.31, 1.09, T0 294 K, Tm 1356 K |
| Armco iron | 452 | 1811 | 0.55 | 0.060 | [source] same table; usable as the pure-iron / cast-iron stand-in with an "estimated" tag |
| Aluminium 2024-T351 | see note | 775 as extracted (OCR unclear) | 1.00 | 0.015 | [source, OCR garbled] same table; verify the row by eye |
| Aluminium 7039 | 875 | 877 | not legible | 0.010 | [source, OCR garbled] same table |
| **Aluminium 6061-T6** | **not yet sourced** | **not yet sourced** | **not yet sourced** | **not yet sourced** | A search found no 6061-T6 JC row in a page I could read (the PMC page found is a 7075 table: m 1.61, C 0.017). My earlier 6061 numbers (896, 925, 1.34, 0.002) were from memory and are **withdrawn** until cross-checked. |
| Titanium, brass, others | | | | | Cartridge brass is in the 1983 table (m 1.68, C 0.009, cp illegible). Others: cp and melting from MakeItFrom / MatWeb; JC constants "estimated, typical" or heating off |
Taylor-Quinney beta: 0.9 is what Banerjee 2005 assumes ("assumed to be 0.9 in all our simulations") and what Hodowany et al. 2000 support for 2024-T3 aluminium over a wide rate range; it is not a universal constant [record 27.5]. Sourcing bar stays: mainstream sources first, cross-checked; the 1983 paper and Banerjee are journal-level, used because no mainstream table lists JC constants. The reference temperature in Johnson-Cook's T* was not legible in the OCR text; Banerjee gives T0 = 294 K. Glass, ceramics and polymers: no heating, and the app says so.

## 6. Verification, numerical before physical
1. Heating off is bit-identical: legacy replay fingerprints unchanged on the existing scene set.
2. **Point tests first** [record 27.6 D3]: elastic unload (zero heat), an independently integrated plastic loading path, the zero-plastic-work limit, and adiabatic uniform compression giving dT = heat / (rho cp) to round-off.
3. Ledger closure to the existing 1% gates and under 1e-10 relative in the pure bookkeeping, with no double counting (P1 or P2 as chosen).
4. Time-step and mesh convergence of peak temperature, reported with the localisation caveat.
5. Method independence: the MPM prototype through the same constitutive interface, total heat compared with a tolerance fixed in advance (the 50 m/s comparison already agrees on plastic work to 0.6% [record]).
6. Physical validation, limited and stated as such: published infrared results (Hodowany et al. 2000, Rosakis group) and a Taylor-impact comparison labelled **plane strain, not a round-bar match**. A beta fitted from one experiment cannot validate heat computed from that beta [record].

## 7. How it shows up, plain words
- Run setting **"Heating: on / off"**, off by default, technical term in the tooltip.
- A **Temperature** colour mode beside stress, scale in degrees C, readout "Hottest spot: 214 C at 0.12 ms".
- Library fields "Heats up by (specific heat)", "Melts at", tagged "typical value" or "estimated".
- Until the section 6 prerequisites are met, temperatures carry the label **"illustrative: depends on an assumed heat share"** and appear only as relative heating, not as predictions. After H3 they are labelled "simulated, assumed heat share X".
- A visible note over untested ranges: "Heat stays where it is made; no spreading." Past melting: "past melting, results unreliable", never a blocked run.
- Any glow or sparks added for looks are a separate toggle labelled "effect, not simulated". Credits go in the Credits area.
- **Replacement demonstration** for the under-specified copper drop test: a copper block struck by a heavier, faster steel striker (for example the existing 150 m/s steel-on-copper style scenes), where available work and strain are large enough to give a measurable local rise; requirement from the record: check available work, attainable strain and diffusion first.

## 8. Order, effort, hook for the speed-cap sweep
Record order: fracture verification (25.5) first, then M2 (material definition seam), then M3 [record]. Heating needs M2's material-state slot in practice.
| Step | What | Effort (rough) | Needs Joseph |
|---|---|---|---|
| H0 | Relabel "Plastic dissipation" and "Recoverable", add a plastic-work subtotal line, no double sum; reporting only | 0.5-1 day | Record D2 recommends now |
| H1 | Heat data fields in Library, no physics | 1 day | No |
| H2 (M3) | Adiabatic heating, partition P1, temperature display, results unchanged | 2-3 days | Solver change: yes |
| H3 (M3b) | Thermal softening with rate hardening, behind a switch | 3-4 days | Yes, changes results |
| H4 | Speed sweep with H3 on, evidence for raising the cap | 1-2 days | Cap decision |
| H5 (M5) | Conduction and expansion, slow-experiment scoping | open | Later |
**Hook for the speed-cap sweep thread (running now):** its findings feed section 1 and H4. Items to take from it: (a) where runs stop being numerically clean per material; (b) peak plastic strain by speed per material, to replace the rough rho v^2 / sigma scaling used above for "10% softer from about 220-300 m/s"; (c) whether any quietly-wrong results appear that heating would change. **[Placeholder, to be filled when that thread reports: peak strain and speed table, per material.]**

## 9. Decisions for Joseph
**DECIDED 2026-12-03 (Joseph), two decisions:** (1) Order: heating comes after fracture verification (section 25.5), as the engineering record orders it. (2) Heating and rate hardening ship together as a pair, behind one switch (new physics approved in principle; implementation not yet approved).
**DECIDED 2026-12-03 (coordinator, technical and reversible, not Joseph):** heat share starts as the model's existing modelled dissipation (option P1), with no new heat fraction. An explicit beta (P2) stays open for later with sourced calorimetry.
**OPEN:** the display decision (temperature shown first as an illustrative picture, and the "Plastic dissipation" relabel).

1. **Order.** Do heating after the fracture-verification work the record puts first (recommended), or bring it forward because he wants it? Planning is done either way.
2. **Heat share.** Start by treating the work the model already counts as dissipated as the heat (P1, recommended: no new made-up constant), or adopt a fixed fraction like 0.9 now (P2, changes how the model stores energy and needs a sourced fraction per metal).
3. **Speed effects together.** Make "heat softens metal" and "faster loading strengthens metal" arrive together behind one switch (recommended: heating alone would make steel less accurate than today).
4. **What the user sees.** Show temperature first as an illustrative picture with its assumption stated, then turn on softening once the point tests and one published comparison pass (recommended); and relabel "Plastic dissipation" now.
Also open: record decisions D3 (thermal variable) and D7 (slow thermal experiments) are left to the implementer and later.

## 10. Not checked
- No code was run. Heating sizes are the repo's own rough estimates.
- OCR text of Johnson-Cook 1983 has garbled cells (density, some m, 4340 B, the T* definition); rows used for steel and copper were confirmed by Banerjee's Table 4 for copper and by two matching steel/iron rows. The 6061-T6 constants remain unsourced.
- Section 26.x body text on M3/M3b/M5 was read via keyword extraction, not line by line.
