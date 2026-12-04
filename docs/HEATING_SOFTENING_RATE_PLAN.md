# Heat softening and rate hardening: implementation plan and recommendation

Drafted 2026-12-04. **Planning only. Joseph approved the pair in principle (2026-12-03); he has not approved implementation.** No solver code changes here. This file details stage H3 (record M3b) of [`HEATING_PLAN.md`](HEATING_PLAN.md); H2 (the display-only warming view, PR 65) is already on main.

Labels: **[code]** read in the repo, **[source]** read in a cited publication (via earlier docs), **[calc]** worked out here by hand, **[recall]** from memory, check before it ships, **[hypothesis]** untested. Nothing below was run. I did not re-read Google Doc sections 24-27 (too large to pull whole); I relied on the record quotes already reconciled in `HEATING_PLAN.md` section 2.

## 1. What this adds, in plain words
Two effects that pull in opposite directions, shipped together behind one switch:
- **Faster loading makes metal stronger** (rate hardening). Steel is already about 15-25% too soft in every impact the app runs [calc, `step8-design.md`].
- **Hot metal is weaker** (thermal softening). Bending for good makes heat, and at impact speeds the heat has nowhere to go.

Either alone makes results worse: rate hardening alone makes hot dents too stiff, softening alone makes steel even softer than today. Together they roughly cancel at modest speed, and softening wins as speed rises.

## 2. The model, exactly
Johnson-Cook, with the app's existing stress-strain table taking the place of `A + B·εⁿ` [source: Johnson and Cook 1983]:

`σ_flow = σ_table(α) · R(ε̇) · S(T)`

- `σ_table(α)`: today's flow stress at accumulated plastic strain α (room temperature, slow loading). Unchanged.
- **Rate factor** `R = 1 + C · ln(max(ε̇_p, ε̇0) / ε̇0)`. `ε̇_p = Δα / Δt` for the step. Below `ε̇0` there is no effect (so slow experiments stay as today).
- **Heat factor** `S = 1 − T*^m`, `T* = (T − T0) / (Tm_JC − T0)`, clamped to 0..1, with a floor on `S` (section 8).
- Temperature, per element: `T_{n+1} = T_n + dQ / (ρ0 · cp)`, using `S(T_n)` for the step (staggered; error checked by halving the step) [hypothesis].

### Where it plugs in [code: `J2Plasticity.swift`]
The solver does a radial return: it computes a trial stress, asks `plasticIncrement` how much plastic strain Δα brings it back to the flow stress, and updates. Today the flow stress depends only on α. With R and S it depends on Δα itself (through the rate), so the scalar equation becomes

`trial − 3G·Δα = σ_table(α + Δα) · R(Δα/Δt) · S(T_n)`

Left side falls with Δα, right side rises, so there is exactly one root. Solve it by a bracketed Newton/bisection (a few iterations, only in elements that yield). The rest of `update` (exponential map, stress, energies) stays as is. `J2History` gains `temperature`, `heat`, `stored`. `J2Model` gains optional rate and heat constants; when absent the existing code path runs untouched, which is what makes "off" bit-identical.

Cost: the iteration runs only in yielding elements; expected a few percent of run time [hypothesis, measure].

## 3. Avoiding double counting (the main trap)
Today the ledger books **dissipation = Y0·α** and **stored hardening energy H(α)** as closed forms of α [code]. Those closed forms are only valid when stress depends on α alone. With R and S they are wrong, so work must be accumulated step by step:

- Plastic work per step: `dW = σ_flow · Δα` (exact, incremental).
- **Stored first, rest is heat:** `dH = min(dW, (σ_table(α) − Y0) · Δα)`, `dQ = dW − dH`. Both are never negative and `dH + dQ = dW` exactly, so nothing is counted twice and the ledger closes.
- At room temperature and slow rate this gives `dQ = Y0·Δα`: identical to today's modelled dissipation and to option P1 in `HEATING_PLAN.md` (no new heat fraction, no 0.9). Rate hardening's extra stress is entirely heat (it is a viscous-like effect), which is the physically sensible direction.
- Elastic energy never heats. Total ledger: elastic + kinetic + stored + heat + (existing fracture and contact lines) closes to the existing gates.
- This partition is a modelling choice, not a measured Taylor-Quinney factor. In the app it stays "assumed heat share" (see section 6). An explicit beta stays open until independent calorimetry is sourced.
- When the switch is **off**, keep the closed-form code path so ledger numbers do not move.

## 4. Material data: what is usable first
| Material | cp | m | C | Verdict |
|---|---|---|---|---|
| **Copper C11000** | 385 sourced | 1.09 sourced | 0.025 sourced | **Go first.** Only metal with sourced constants cross-checked in two places (Johnson-Cook 1983, Banerjee 2005). Also the classic Taylor-impact material. |
| **Steel (A36 / 1045)** | 478 typical | 1.00 estimated | 0.022 estimated | **Go second.** Constants are 1006-steel values borrowed for A36; label "estimated". Biggest gain: it fixes the 15-25% too-soft error. |
| Ductile iron | 460 typical | 0.55 estimated | 0.060 estimated | Armco iron stand-in; iron is brittle in life, so low value. Later. |
| Brass C26000 | 377 sourced | 1.68 estimated | 0.009 estimated | One paper, not cross-checked. Later. |
| Aluminium 6061/7075/5052, stainless 304, titanium | cp present | not yet sourced | not yet sourced | **No softening or rate effect.** Show a visible note. 7075 values from the earlier plan were guessed and not shipped. |
| Glass, ceramics, polymers | none | none | none | Never apply. |

### Two traps found in the data (not yet in any doc)
1. **Two different melting temperatures.** The Library's "starts to melt" for steel is 1425 °C (1698 K). Johnson-Cook's `m` was fitted with its own `Tm` = 1811 K [source: JC 1983 table, 1006 steel]. Using the Library's number with JC's `m` changes T* and so the softening by about 10%. Copper is close (Library 1338 K, JC 1356 K). **Fix before any physics:** store the fit's own `Tm` and `T0` (294 K) next to `m`; keep the Library melting for display and the "past melting" note only. [calc]
2. **Reference rate of the tables.** JC's `ε̇0` is 1 per second. If the shipped stress-strain tables came from slow tests (about 0.001 per second), then rate factor against 1/s overstates strength by `C · ln(1000)`: 15% for steel, 17% for copper. I did not find a rate recorded with the tables. **Action:** record each table's source rate (data task). Default if unrecorded: treat the table as the 1/s curve and label it; this is the conservative choice (never inflates strength). [hypothesis]

## 5. Verification: what "verified" will mean here
**Numerical** (CI, minutes) before **physical** (Mac, longer). A numerical pass never claims real-world validity.
1. **Off is bit-identical.** Legacy replay fingerprints and every saved scene unchanged.
2. **Point tests** (single element, headless): elastic unload gives zero heat; constant-rate plastic loading gives `σ = σ_table·R`; adiabatic loading matches an independently integrated ODE (RK4 script, tolerance 1e-6); energy `elastic + stored + heat` closes to 1e-10 relative in pure bookkeeping.
3. **Convergence:** halve the time step (staggered-update error), refine the mesh (peak temperature and final shape), reported with the localisation caveat.
4. **Consistency with the source curves** (this is a check that the code matches its own formula, **not** a validation): single-element curves for copper and steel at 1, 1e3, 1e4 per second against the JC formula.
5. **Published physical benchmarks (the part that can speak to reality):**
   - **Taylor impact, OFHC copper** [recall: Wilkins and Guinan 1973, J. Appl. Phys. 44; Johnson and Cook 1983 also report Taylor tests]. The app is 2D plane strain, so it cannot match a round bar's final length. Use it two ways: (a) the existing `--taylor-trend` ordering (higher speed, shorter and more mushroomed) with heating on and off; (b) back out the dynamic flow stress from the final shape with Taylor's own estimate and compare with JC at the mean strain and rate. Both labelled **plane strain, not a round-bar match**. Expected strength of conclusion: trend and order of magnitude, not a few percent.
   - **Hopkinson-bar adiabatic curves** for copper [recall: JC 1983 figures]: the upturn and softening at large strain, qualitative.
   - **Infrared heating measurements** [source: Hodowany et al. 2000, aluminium and titanium; not copper or steel]. Cannot validate our heat share, and a beta fitted from one test cannot validate itself [record].
   - **Plate impact (LASL shock data, Marsh 1980)** stays the main check for pressure, not for heating; rerun it with the switch on to show nothing got worse.
6. **Speed-cap sweep with the switch on** (`--speed-limit` and the whole-app sweep). Report where results change, and whether any run that finished before now stops or finishes differently.

**What I will call "verified":** items 1-3 pass (numerically verified), item 4 agrees (consistent with source), item 5(a)/(b) agrees in trend and within a stated, pre-written tolerance (physically supported, plane-strain only). Anything else is "illustrative".

## 6. What changes for existing results, saved scenes and baselines
- **Nothing changes with the switch off.** Default off for every existing scene; no regression baseline, saved scene or fingerprint moves. This plan moves **no** baseline.
- Scene files gain optional fields (switch, constants). Old scenes load unchanged (schema version bump, additive).
- New "heating and speed effects on" results are **new** baselines in new files, added only after verification. Any change to an existing baseline needs Joseph's explicit OK first.
- The H2 warming view (PR 65, already merged) is read-only and stays; once the switch is on, the same colours become "simulated" with the assumption stated.
- MPM shares `J2Model` and would inherit the code; it stays unapproved as a production method and is not tested here.
- Fracture is not heated and its strength does not soften with temperature. That is a stated limit, not an error.

## 7. In-app wording (everyday words)
- One switch: **"Heat and speed effects"** (off by default). Tooltip: "Metal gets stronger the faster it is loaded, and weaker as it heats up from bending."
- Temperature view reads **"Simulated: assumes the work the model already counts as heat stays in place"** when on; **"Illustrative"** when off (today).
- Library: "Softens when hot" and "Stronger when fast", each tagged sourced / typical value / estimated / not yet sourced.
- Notes, never blocks:
  - Material without data: "No heat or speed effect is modelled for this metal, so results are less trustworthy as it heats or speeds up."
  - Above the tested range: "Beyond the speeds this has been compared with (up to about [set by section 5] m/s). Above about 10,000 per second real metals strengthen faster than this model says, and the shock effects are not modelled."
  - Past melting: "Past melting: the model stops being trustworthy here."
  - "Heat stays where it is made; no spreading."
- Relabel "Plastic dissipation" to **"Modelled bending heat (at yield strength)"** now; it is reporting only and the current name is misleading (open decision).
- Any glow or sparks stay a separate toggle: "effect, not simulated".

## 8. Risks: quietly wrong versus crash
| Risk | Kind | Mitigation |
|---|---|---|
| Elements near melting lose all strength, collapse, invert | **Crash** (inverted-element guard stops the run) | Floor `S` at about 0.02, say so, mark the cell "past melting". The floor itself is a **quietly wrong** choice, so it is labelled. |
| Table reference rate is wrong (section 4, trap 2) | **Quietly wrong** (10-20% strength) | Record rates; conservative default; label. |
| Library melting used with JC `m` (trap 1) | **Quietly wrong** (~10% softening) | Store fit's own Tm. |
| Estimated steel constants (1006 for A36/1045) | Quietly wrong, size unknown | "Estimated" tag; steel results labelled. |
| Rate computed per step is noisy | Quietly wrong (scatter) or instability | Test with and without a short lag/smoothing window; keep whichever passes the point tests. |
| Log rate law above about 1e4 per second | Quietly wrong (model too soft) | Range note; do not silently cap. |
| Constant specific heat (real cp rises with temperature) | Quietly wrong (temperature too high, softening overestimated) | Label; revisit with data. |
| Softening plus localisation: one-element-wide hot band, mesh dependent | Quietly wrong | Mesh test; label as qualitative. Rate hardening damps this somewhat [hypothesis]. |
| Staggered temperature update | Small, checkable | Step halving. |
| Heating and rate change existing numbers and a user mistakes the new for "more true" | Product risk | Off by default; "verified" defined as above. |
| Soft-layer stops (viscosity guard) and contact overlap at high speed are separate and unfixed | Existing loud/quiet issues | Not touched here; the cap stays tiered. |

## 9. Milestones, effort and Mac time
| # | What | Effort (thread) | Mac time | Joseph |
|---|---|---|---|---|
| **A** | Data fixes: store each fit's own Tm and T0 next to m and C; record table reference rates; rerate statuses; docs only | 0.5 day | none | none; PR with 10-min notice |
| **B** | Constitutive core behind the switch, off bit-identical; point tests 1-3 (CI) | 2-3 days | minutes | **approval to start implementation** |
| **C** | Incremental heat/stored ledger, relabel; closure tests | 1 day | minutes | relabel OK |
| **D** | Copper first, then steel: curve checks, Taylor plane-strain study, convergence | 2 days | about 2-4 h, detached (one Terminal line) | none |
| **E** | App: switch, notes, temperature "simulated" label, acceptance checklist, build on Desktop | 1-2 days | build + short app check | tests the build |
| **F** | Speed sweep rerun with switch on; evidence for cap tiers | 1 day | about 12 min per sweep, a few | cap decision |
| total | | about 8-10 working days | about 3-6 h | |

Models: B and the physics review of D on Opus, A, C and E on Sonnet. Starts after the SENB comparison and fracture write-up; A can start now.

## 10. Recommendation, default and what only Joseph decides
**Recommendation:** do it, in the order A, B+C, D (copper then steel), E, F. Copper first because its constants are sourced and cross-checked and it is the classic Taylor-impact metal. Steel second because it fixes the largest known error. Ship **off by default**; turn on for new metal experiments only after D passes. Metals without data keep today's behaviour with a visible note.

**Default action** (unless you object): I start **A** (data fixes, docs only) as soon as this PR lands. B-F wait for your approval to implement.

**Only Joseph can decide:**
1. **Start implementation (B-F)?** Recommend yes, copper then steel.
2. **After verification, switch on by default for new metal experiments?** Recommend yes for new scenes; saved scenes stay off so they reproduce.
3. **Relabel "Plastic dissipation" now?** Recommend yes (reporting only).
4. **Past-melting behaviour:** keep a small strength floor with a "past melting" label (recommended) or stop the run there?
5. **Mac time:** OK for 3-6 h of detached runs across D and F (one Terminal paste each)?

Engineering choices made without asking (logged in memory): stored-first partition, bracketed solve for the return map, staggered temperature update, floor on S, storing the fit's own Tm.

## 11. Not checked
- No code run; every size and tolerance above is a plan. Constants are from `docs/library-materials.md` and `HEATING_PLAN.md`; I did not re-open the Johnson-Cook scan or any Taylor-impact paper this session. The Taylor, Hopkinson and Hodowany references are **[recall]** until a worker reads them.
- Google Doc sections 24-27 not re-read in full; the milestone mapping (M3, M3b, M5) comes from `HEATING_PLAN.md`.
- The tables' reference loading rate: not found.
