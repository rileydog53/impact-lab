# Making ductile tearing mesh-independent: a survey for Impact Lab

Research report only. No Swift code is changed by this report. Written 2026-12-06. Sources were read on 2026-12-06 unless noted.

## Plain-language summary

**The problem.** When a metal tears in Impact Lab, the number of pieces changes with the mesh: the copper plate hit by a steel ball at 500 m/s breaks into 16, 25 or 37 pieces on the coarse, medium and fine meshes. A result that changes every time you refine the mesh is not a result yet.

**Why it happens (two reasons, both visible in the code).**

1. The tearing rule has no built-in length. Each triangle decides on its own when it has stretched too far. Smaller triangles feel sharper strain peaks at a crack tip and fail sooner, and the energy a tear costs is "plastic work in one row of triangles", which shrinks as the triangles shrink. So a fine mesh tears more cheaply and more often. This is the textbook problem every method below is meant to fix.
2. When a triangle fails, every one of its faces that is not being squeezed is opened (`MaterialFracture.insert`, the `torn[face.a] || torn[face.b]` test). That usually cuts the failed triangle loose as its own little sliver. More, smaller triangles along a tear means more slivers, so the piece count goes up with refinement even before reason 1 is counted. This is my reading of the code, not a measured result.

**Recommendation, in one line.** Keep Johnson–Cook damage to decide *where and when* a tear starts, but make each tear cost a fixed amount of energy per square metre of new crack (a per-material "fracture energy", the Hillerborg idea), paid on **one** crack face per failed triangle, using the cohesive crack faces the app already has. Add averaging of the damage over a fixed small radius (nonlocal damage) only if the three-mesh test below still drifts.

**Why this one.** It reuses machinery Impact Lab already has (cohesive crack faces with a traction–opening law and an energy ledger). It gives the model a real physical length, `E × G_f / σ²`, without needing a second field solve or very fine meshes. Phase-field fracture is the most "modern" option, but it needs many elements across a small length, smears cracks instead of making flying pieces, and would be a rewrite. It is not a good fit for a small 2D sandbox.

**How big a change.** About 100 lines of Swift for the first two steps (one-face opening rule, fracture energy per material) plus a data pass for the fracture energies. About 200–300 more lines if nonlocal averaging turns out to be needed. A test plan with a clear "settled" rule is at the end.

**Honest limits of this report.** The convergence evidence in the literature is mostly for brittle materials, 1D rings, or quasi-static tests. Nobody has shown that a fragment *count* in a 2D ductile impact converges in the way this app needs; the papers that come closest are cited below. The fracture energy that the face should carry is not a handbook number for most of the app's metals (see "Material data").

---

## 1. How Impact Lab tears today (read from `main` at `14cfe4f`)

| Piece | What it does | File |
|---|---|---|
| Elements | Linear 3-node triangles, one integration point, 2D plane strain, explicit time stepping | `Physics.swift`, `J2Plasticity.swift` |
| Damage | `dD = dε_p / ε_f(η, ε̇, T*)`, Johnson–Cook (1985) form, no damage below η = −1/3, ε_f floored at 0.02 | `DuctileTearing.swift` |
| Coupling | **Uncoupled**: the stress does not soften as D grows. At D = 1 the element "fails" in one step | `J2Plasticity.swift` lines ~197–203 |
| Failure | Every face of a failed element that is not in compression is turned into a crack face | `MaterialFracture.swift` `insert` |
| Crack face law | Starts at the traction the face carried, falls to zero over a fixed guessed opening `tearOpening = 0.05 mm`, so energy per face area = ½ × T × 0.05 mm | `MaterialFracture.swift` ~line 400, `DuctileTearing.swift` |
| Time step | Can be set by crack-face stiffness (at least 30·E/h) | `AssemblyCost.swift` |
| Mesh study | `ImpactCheck --ductile-tearing` runs the copper case at x4, x5, x7 | `DuctileTearingCheck.swift` |

What this means for the methods below:

- **No hourglassing risk.** One-point linear triangles have no hourglass modes, so the hourglass pitfalls that matter for reduced-integration quads do not apply here. They would matter only if the element type changed.
- **Possible volumetric locking.** Linear triangles in plane strain with incompressible plastic flow are known to lock (act too stiff). I found no anti-locking treatment in `Sources/` (searched for F-bar, selective or mean-dilatation terms). Locking changes strain peaks with mesh size, so it can look like a regularization failure. This is a known property of the element type, not something I measured here.
- **The tear energy is already a cohesive law.** The face law already has a traction, an opening and an energy. Only the energy is a guess. That is the cheapest place to put a physical length scale.
- **Element-wise damage is easy to average.** Damage lives on elements, so averaging it over neighbours (nonlocal) needs a neighbour list and a weighted sum, no new solver.

## 2. Ranking for a small solo codebase

Lower is better for "code change" and "cost per step".

| Rank | Method | Code change | Cost per step | Fixes onset | Fixes energy | Makes discrete pieces | Fit with Impact Lab |
|---|---|---|---|---|---|---|---|
| 0 (prerequisite) | Open one face per failed element; small random mesh jitter | ~30–60 lines | none | no | partly | yes | Needed by every option below |
| 1 | **Damage-to-cohesive transition with a fracture energy (Hillerborg/crack band on the crack face)** | ~50 lines + data | none | partly | **yes** | yes | Reuses existing crack faces |
| 2 | **Nonlocal integral damage** (average the damage increment over radius ℓ) | ~200–300 lines | small (neighbour sum) | **yes** | partly | yes (with rank 1) | Good add-on to rank 1 |
| 3 | Element-size-scaled failure strain (GISSMO-style) | ~20 lines | none | compensates | compensates | yes | Quick interim, needs calibration per material |
| 4 | Gradient-enhanced damage (Peerlings) | ~400+ lines | extra field solve | yes | yes | needs a damage-to-crack step | Awkward in explicit dynamics |
| 5 | Phase-field ductile fracture | rewrite (1000+ lines) | high (fine mesh, extra field) | yes | yes | no (smeared cracks) | Poor fit |

Detail for each follows.

---

## 3. The methods

### 3.0 Prerequisite: one crack face per failed element, and mesh jitter

**What it is.** When an element reaches D = 1, open only the face that best matches the tear: for example the face whose normal is closest to the maximum principal stress direction, or the face shared with the most-damaged neighbour. Optionally jitter interior nodes by a few percent of the element size when meshing.

**Why.** Opening every non-compressed face of a failed triangle cuts it loose, so the count of tiny pieces scales with the number of failed elements, i.e. with crack length divided by element size. No regularization of damage can fix a count that the opening rule itself multiplies.

**Evidence.**
- Molinari, Gazonas, Raghupathy, Rusinek, Zhou (2007), *The cohesive element approach to dynamic fragmentation: the question of energy convergence*, Int. J. Numer. Methods Eng. 69:484–503, https://doi.org/10.1002/nme.1777. In 1D cohesive fragmentation, uniform meshes over-constrain fragment sizes, giving too many fragments and too much dissipated energy; random node shifts of up to ±0.4 h gave monotonic convergence up to two orders of magnitude faster, and even a 5% shift cut the fragment count at one strain rate from 2723 to 1093 (their Table I). They suggest elements about one-tenth of the average fragment size.
- Zhou and Molinari (2004), *Dynamic crack propagation with cohesive elements: a methodology to address mesh dependency*, Int. J. Numer. Methods Eng. 59(1):1–24, https://doi.org/10.1002/nme.857. Giving each potential crack face a random strength from a size-dependent (weakest-link) Weibull distribution reduced mesh dependency in a ceramic ring and PMMA branching problem; a plain Weibull distribution did not. (Read from the EPFL abstract record, not the full paper.)

**Pitfalls.** Jitter makes runs depend on a random seed, so any test must report a spread over seeds (see test plan). Choosing "the best face" needs a rule that is stable when two faces are nearly tied; a tie-break by element order keeps runs bit-reproducible.

### 3.1 Damage-to-cohesive transition with a fracture energy (recommended)

**How it works.** Damage (local, as now) decides when an element can no longer carry load. At that moment a cohesive crack face is inserted on one face. The face's traction falls from its starting value `T₀` to zero, and the area under that curve is a material fracture energy `G_f` (J/m²) instead of today's `½ × T₀ × 0.05 mm`:

    linear softening:   T(δ) = T₀ (1 − δ/δ_f),     δ_f = 2 G_f / T₀
    energy per area:    ∫ T dδ = G_f     (same on every mesh)

This is Hillerborg's "fictitious crack" idea (Hillerborg, Modéer, Petersson 1976, *Analysis of crack formation and crack growth in concrete by means of fracture mechanics and finite elements*, Cem. Concr. Res. 6(6):773–782, https://doi.org/10.1016/0008-8846(76)90007-7) applied to the face, and it is the same energy rule as Bažant and Oh's crack band (1983, *Crack band theory for fracture of concrete*, Matériaux et Constructions 16, https://doi.org/10.1007/BF02486267), where the energy is spread over one element width h instead of a face:

    crack band (bulk version):  ε_softening,final = ε_onset + 2 G_f / (σ₀ h)

Because the face is a line in 2D, putting the energy on the face avoids the `1/h` factor entirely: each metre of new crack costs `G_f`, whatever the triangle size. The model also gains a physical length, the cohesive (Hillerborg) characteristic length

    l_ch = E G_f / T₀²

which should span several elements for the face law to be resolved (Molinari et al. 2007 above).

The bulk version is what commercial codes do for ductile metals: Abaqus "damage evolution for ductile metals" uses an effective plastic displacement `u_pl = L × ε_pl` after damage onset, with L the element's characteristic length, so the dissipated energy per area is mesh-independent; it warns that some mesh sensitivity remains and that elements with aspect ratio close to 1 are recommended (Abaqus 2017 documentation, *Damage evolution and element removal for ductile metals*, https://abaqus-docs.mit.edu/2017/English/SIMACAEMATRefMap/simamat-c-damageevolductile.htm; vendor documentation, secondary).

A thermodynamically careful version of "damage zone → equivalent crack" exists: Cazes, Coret, Combescure, Gravouil (2009), *A thermodynamic method for the construction of a cohesive law from a nonlocal damage model*, Int. J. Solids Struct. (HAL record https://hal.archives-ouvertes.fr/hal-00391628; DOI not checked, the HAL page refused automated access), and Cazes, Simatos, Coret, Combescure, *A cohesive zone model which is energetically equivalent to a gradient-enhanced coupled damage-plasticity model*, Eur. J. Mech. A/Solids, https://doi.org/10.1016/j.euromechsol.2009.11.003 (year and pages not checked). These build the cohesive law from a regularized continuum model; for Impact Lab the simple linear law is enough to start.

**What it touches in Impact Lab.** The `InsertedLaw(... energy: 0.5 * T * DuctileDamage.tearOpening ...)` line in `MaterialFracture.insert`, one new number per material in `DuctileDamage` (with source and date), and the face-selection rule from 3.0.

**Material data needed.** `G_f` per metal (J/m²). See section 4. Same E and the traction the face already records.

**Cost per step.** None extra. The face law already exists.

**Time step.** Unchanged if the face keeps today's stiffness. A very small `G_f` gives a very short `δ_f`; keep the existing stiffness floor rather than deriving stiffness from `δ_f`, so the time step stays set by `30·E/h` as now.

**Pitfalls.**
- **Double counting.** The plastic work before failure is already booked as heat and stored work. `G_f` on the face should be the *separation* energy after onset, which is smaller than a handbook J_Ic (J_Ic includes the crack-tip plastic zone the bulk elements already dissipate). Treat `G_f` as bracketed between a small value and J_Ic, not as J_Ic itself.
- **Onset is still local.** The moment a crack face is inserted still comes from the element's own strain, which peaks harder on finer meshes at a crack tip. If propagation is energy-limited (G_f large compared with plastic work in one element), this matters less; if not, add 3.2.
- **Unresolved cohesive zone.** If `l_ch` is smaller than a few elements, results become mesh dependent again (Molinari et al. 2007; Tomar, Zhai, Zhou 2004, *Bounds for element size in a variable stiffness cohesive finite element model*, Int. J. Numer. Methods Eng. 61:1894–1920, https://doi.org/10.1002/nme.1138).

**Convergence evidence.**
- Pandolfi, Krysl, Ortiz (1999), *Finite element simulation of ring expansion and fragmentation: the capturing of length and time scales through cohesive models of fracture*, Int. J. Fract. 95:279–297, https://doi.org/10.1023/A:1018672922734. 3D explicit, cohesive faces in a ductile metal (aluminium 1100-O ring, Grady–Benson tests). Reports predicted neck counts, fragmentation patterns, fragment number versus expansion speed and fragment size distribution in agreement with experiments. This is the closest published case to "ductile fragment counts from cohesive faces"; it used adaptive remeshing, which Impact Lab does not have.
- Molinari et al. (2007), above: dissipated energy converges, non-monotonically, once elements are about ten times smaller than the mean fragment.

### 3.2 Nonlocal integral damage (add-on if 3.1 is not enough)

**How it works.** Each element's damage increment uses a weighted average of a driving quantity over neighbours within a fixed radius ℓ, measured in the reference shape:

    ε̄_p(x) = Σ_j w(|x − x_j|) A_j ε_p,j  /  Σ_j w(|x − x_j|) A_j,      w(r) = exp(−r²/ℓ²)   (or a bell function)
    dD = dε̄_p / ε_f(η, ε̇, T*)

Average the damage *driver* (plastic strain increment, or damage increment), not the stress. That is the variant Pijaudier-Cabot and Bažant introduced (1987, *Nonlocal damage theory*, J. Eng. Mech. 113(10):1512, https://doi.org/10.1061/(ASCE)0733-9399(1987)113:10(1512)); the survey by Bažant and Jirásek (2002, *Nonlocal integral formulations of plasticity and damage: survey of progress*, J. Eng. Mech. 128(11):1119–1149, https://doi.org/10.1061/(ASCE)0733-9399(2002)128:11(1119)) reviews the options. For porous ductile metals, Tvergaard and Needleman (1995, *Effects of nonlocal damage in porous plastic solids*, Int. J. Solids Struct. 32(8–9):1063–1077; DOI not checked) averaged the void-growth rate and report that it removes mesh dependence of failure predictions.

**What it touches.** A neighbour list per body (built once from reference positions; crack insertion duplicates nodes but keeps elements), a weighted sum before the damage update in `J2Plasticity`, and a rule that drops neighbours across an opened crack face (otherwise damage "leaks" across a crack and the far side never unloads properly).

**Material data needed.** One length ℓ per material. It is not a measured property: papers fit it to notched-bar tests. Ahad et al. used about 0.5 mm for 6061-T6 (below). For Impact Lab it is more honest to call ℓ a numerical setting, fixed in millimetres, at least 2–3 times the coarsest element size you want to support.

**Cost per step.** One pass over neighbours: with ℓ ≈ 3h about 20–40 neighbours per element in 2D. Small compared with contact and crack insertion. No time-step change.

**Pitfalls.**
- **Boundaries and notches.** Plain averaging near a free edge or notch pulls in low-strain material and over-strengthens the corner, which overestimates peak load and dissipation; stress-based, distance-based or "local complement" averaging reduce this (Grassl, Xenos, Jirásek, Horák, *Evaluation of nonlocal approaches for modelling fracture near nonconvex boundaries*, arXiv:1406.3381, https://arxiv.org/abs/1406.3381; preprint, published version not checked).
- **Delayed failure.** Averaging delays the first tear and smooths it, so ε_f fits made with local models may need re-fitting (noted by Ahad et al., below).
- **ℓ must exceed the element size** in the impact zone or it does nothing (Ahad et al.).
- **Thin parts.** If ℓ is comparable to a plate's thickness, averaging spans the whole thickness. In the copper case (8 mm plate) ℓ ≈ 0.5–1 mm is fine.

**Convergence evidence.**
- Ahad, Enakoutsa, Solanki, Bammann, *Nonlocal modeling in high-velocity impact failure of 6061-T6 aluminum*, arXiv:1309.4536, https://arxiv.org/abs/1309.4536 (preprint; journal version not checked). Explicit LS-DYNA plate impact with a plasticity-damage model, nonlocal average of damage with ℓ ≈ 0.5 mm. Local model: damage in one element row and plug size changing with mesh (0.24 to 0.08 mm). Nonlocal: damage zone "quasi-similar" on all four meshes. Qualitative only, no numbers.
- Tvergaard and Needleman (1995), above.

### 3.3 Element-size-scaled failure strain (quick interim)

**How it works.** Multiply the failure strain by a factor that depends on element size, fitted so that a coarse mesh fails at the same overall stretch as a fine reference mesh:

    ε_f,used(η, h) = ε_f(η) × R(h, η),    R(h_ref) = 1

In practice R falls as elements get bigger, because a big element averages the strain of a neck over its whole width and never sees the peak.

LS-DYNA's GISSMO model does this with a regularization curve (`LCREGD`) and newer triaxiality-dependent tables.

**What it touches.** One function in `DuctileDamage`. ~20 lines.

**Material data needed.** A reference fine-mesh run (or tests) per material and stress state to fit R. No handbook source.

**Pitfalls (from the vendor's own material).** "Simple regularization strategies do not solve the underlying problem of spurious mesh dependence but compensate for its effects." The right factor depends on stress state; one factor gave contradictory results across materials, which is why triaxiality-dependent tables were added (Andrade, Ansys, *Stress state dependent regularization*, LS-DYNA slides, https://lsdyna.ansys.com/wp-content/uploads/2023/12/Stress-state-dependent-regularization-Filipe-Andrade-Ansys.pdf; vendor slides, secondary). It also does nothing about the face-opening rule in 3.0.

**Evidence.** Körgesaar and Romanoff (2014), *Influence of mesh size, stress triaxiality and damage induced softening on ductile fracture of large-scale shell structures*, Mar. Struct. 38(1):1–17, https://doi.org/10.1016/j.marstruc.2014.05.001 (citation checked; I could not read the abstract, so I do not quote their findings).

**Verdict.** Fine as a stopgap while 3.0 and 3.1 are built, not a final answer.

### 3.4 Gradient-enhanced damage (not recommended here)

**How it works.** Solve an extra field equation for a smoothed strain each step:

    ε̄ − c ∇²ε̄ = ε_p     (c = ℓ², natural boundary condition ∇ε̄·n = 0)

and drive damage with ε̄ (Peerlings, de Borst, Brekelmans, de Vree 1996, *Gradient enhanced damage for quasi-brittle materials*, Int. J. Numer. Methods Eng. 39(19):3391–3403, https://doi.org/10.1002/(SICI)1097-0207(19961015)39:19<3391::AID-NME7>3.0.CO;2-D).

**Why not here.** It is an implicit (Helmholtz) solve inside an explicit code: either a linear solve every step or an explicit pseudo-time relaxation with its own stability limit (roughly `Δt ≤ h²/(2c)` in pseudo-time) and several sub-iterations. It needs a new nodal field, new boundary handling at every new crack face, and still needs a damage-to-crack switch to make flying pieces. Same physics as 3.2 for much more code. Evidence in the original paper is for quasi-brittle materials, not impact.

### 3.5 Phase-field ductile fracture (not recommended here)

**How it works.** A smooth crack field `s` (1 = intact, 0 = broken) degrades the elastic energy, with plasticity steering when it develops. Ambati, Gerasimov, De Lorenzis (2015, *Phase-field modeling of ductile fracture*, Comput. Mech. 55(5):1017–1040, https://doi.org/10.1007/s00466-015-1151-4) use a degradation `g(s, p) = s^(2p/p_crit)` so cracks wait for plastic strain. Miehe, Hofacker, Schänzel, Aldakheel (*Phase field modeling of fracture in multi-physics problems. Part II*, Comput. Methods Appl. Mech. Eng., https://doi.org/10.1016/j.cma.2014.11.017; published 2015, volume and pages not re-checked) and Borden, Hughes, Landis, Anvari, Lee (2016, ICES Report 16-15, https://www.oden.utexas.edu/media/reports/2016/1615.pdf, later in Comput. Methods Appl. Mech. Eng.; journal DOI not checked) add thermal coupling and a triaxiality-dependent threshold. Dynamic brittle phase field: Borden, Verhoosel, Scott, Hughes, Landis (2012), *A phase-field description of dynamic brittle fracture*, Comput. Methods Appl. Mech. Eng. 217–220:77–95, https://doi.org/10.1016/j.cma.2012.01.008.

**Why not here.**
- **Mesh must resolve ℓ.** Borden et al. 2016 used ℓ/h ≈ 2.2 at the smallest elements of a notched bar and did not show a mesh-convergence study. A sub-millimetre ℓ in an 8 mm plate means many more elements than x7.
- **Smeared cracks, no pieces.** The crack is a band of soft material, not a cut. Turning it into flying fragments needs an extra cut-and-separate step, which is exactly what Impact Lab already does better with discrete faces. "Matter in slow motion" with real pieces is the app's identity.
- **Material data.** Needs G_c, a plastic threshold and triaxiality constants (Borden et al. tuned W₀ and d₁–d₃ to match a test); none are handbook values.
- **Code size.** A new field, its own update and stability limit, coupling into the stress update and crack insertion: a rewrite, not a patch.
- **Evidence mostly quasi-static** (Ambati 2015) or implicit dynamics (Borden 2016).

### 3.6 Other simple engineering tricks

- **Count fragments by a physical mass cutoff,** not "any piece". A one-element sliver is a mesh artefact by definition. Count fragments above a fixed mass (for example 1% of the plate) that is at least ~10 elements on the coarsest mesh. This changes the *measure*, not the physics; do it alongside the real fix so the test is fair.
- **Random face strength** (Zhou and Molinari 2004, above): a size-dependent Weibull spread on onset. Cheap, but adds a statistical parameter with no source for these metals.
- **Fragment-size sanity check.** Energy-balance fragment-size estimates (the Grady and Mott family) give an expected order of magnitude to compare against. Not cited here because I did not read a primary source in this pass.

## 4. Material data for the fracture energy G_f

What 3.1 needs is the energy per area to separate a crack face after damage onset. No handbook prints that. The usual bracket:

- **Upper bound:** plane-strain fracture toughness converted to energy, `J ≈ K_Ic² (1 − ν²) / E`. This includes crack-tip plasticity the bulk elements already dissipate, so it overestimates the face share.
- **Lower bound:** today's guess, `½ × T₀ × 0.05 mm` (about 7.5 kJ/m² for T₀ = 300 MPa).

Values checked in this pass (one source each, MatWeb; per the project's sourcing rule they still need a second source before going into the Library):

- **7075-T6:** K_Ic 20 (S-L), 25 (T-L), 29 (L-T) MPa·m½, E 71.7 GPa, ν 0.33 (https://asm.matweb.com/search/specificmaterial.asp?bassnum=ma7075t6). So J ≈ 5.0, 7.8, 10.4 kJ/m².
- **Ti-6Al-4V (annealed):** K_Ic 75 MPa·m½, E 113.8 GPa, ν 0.342 (https://asm.matweb.com/search/specificmaterial.asp?bassnum=mtp641). So J ≈ 44 kJ/m².

Where to look next, in the project's source order:

- **Aluminium (6061-T6, 5083):** MatWeb/ASM datasheets list K_Ic for 6061-T6 (the page did not load in this pass); 5083-O/H-tempers are tough enough that valid K_Ic is rare, use J_Ic from ASM Handbook Vol. 19 or journal J–R curves.
- **Steels (A36, 1045, 4340, very hard 500 HB plate):** hardened 4340 and armour plate have K_Ic on MatWeb and maker datasheets; A36 and 1045 are too tough for valid K_Ic at room temperature, so J_Ic from journal tests is the last-resort route.
- **Copper (OFHC / C11000):** no valid K_Ic exists (too ductile). J_Ic needs journal sources. Treat as a tuned value inside the bracket until then, and label it.

Illustrative cohesive lengths (assumed traction, for scale only, not data): 7075-T6 with G_f = 7.8 kJ/m² and T₀ = 500 MPa gives `l_ch = E G_f / T₀² ≈ 2.2 mm`; Ti-6Al-4V with 44 kJ/m² and 900 MPa gives about 6 mm. Both are several elements at x5 in an 8 mm plate, which is what the face law needs. A much smaller G_f would shrink l_ch below the element size and bring mesh dependence back.

Related data already on `main`: `research/jc-damage/` (D1–D5 per metal) and `research/jc-constants/`. A fragment-heat report may land in `research/fragment-heat/`.

## 5. Recommendation

1. **Prerequisite (3.0):** open one face per failed element; add an optional mesh jitter seed.
2. **Main fix (3.1):** replace `tearOpening` with a per-material `G_f` on the face, `δ_f = 2 G_f / T₀`, with a sourced bracket per metal and a visible in-app note where it is tuned rather than sourced.
3. **Only if the test below still drifts (3.2):** nonlocal averaging of the damage driver over a fixed ℓ (start at 0.5–1 mm), skipping neighbours across opened faces.
4. **Optional stopgap (3.3)** while 1–2 are built: element-size factor on ε_f, labelled as compensation.

Not recommended: gradient-enhanced damage (same physics as 3.2, far more code in an explicit solver) and phase field (needs a much finer mesh, makes smeared cracks instead of pieces, and is a rewrite).

The current approach should not be kept as is: the fixed 0.05 mm opening and the all-faces opening rule are both mesh-dependent by construction. The Johnson–Cook onset itself can stay.

Rough size: steps 1–2 about 100 lines of Swift plus a data pass; step 3 about 200–300 more lines plus tests.

## 6. Minimal test plan

**Scene.** The existing copper case (`ImpactCheck --ductile-tearing`, 10 mm steel ball, 8 mm × 60 mm copper plate, 500 m/s) at x4, x5 and x7, plus a simple notched strip pulled in tension (one crack, easy to measure).

**Runs.** Each mesh with 3 jitter seeds (9 runs per method variant). Headless only; no app build needed.

**What to record per run.**
- Large pieces (≥ 5% of plate mass), as now.
- Fragments above a fixed mass cutoff (for example 1% of plate mass; check it is ≥ 10 elements on x4).
- Total crack length per metre of depth and total fracture energy (face energy plus plastic work in failed elements).
- First-tear time, ball rebound or exit speed, energy closure error (must stay as today).

**What "settled" means.**
- **Notched strip:** fracture energy per metre of new crack equals `G_f` within ±5% on all three meshes. This is a unit-level check that the face carries the energy it should.
- **Copper case, between the two finest meshes (x5 and x7):**
  - large-piece count the same in at least 2 of 3 seeds;
  - fragment count above the cutoff within ±15%;
  - total fracture energy and first-tear time within ±10%;
  - and the x5→x7 change smaller than the x4→x5 change (the result is moving toward a limit, not just landing near).
- **Mesh effect smaller than seed scatter:** the difference between mesh means is less than the spread across seeds on the finest mesh. If seeds scatter more than meshes, the remaining variation is physical-looking randomness, not mesh dependence.

If these pass with step 2 alone, stop there. If onset time or crack length still drifts by more than 10%, add step 3 and re-run the same nine runs.

Whether results are right for real copper is a separate question. A passing test shows the numbers stop depending on the mesh; it does not show they match an experiment.

## Sources (checked 2026-12-06)

Primary, DOI or citation checked:
- Johnson, Cook (1985), Eng. Fract. Mech. 21:31, https://doi.org/10.1016/0013-7944(85)90052-9
- Hillerborg, Modéer, Petersson (1976), Cem. Concr. Res. 6(6):773–782, https://doi.org/10.1016/0008-8846(76)90007-7
- Bažant, Oh (1983), Matériaux et Constructions 16, https://doi.org/10.1007/BF02486267
- Pijaudier-Cabot, Bažant (1987), J. Eng. Mech. 113(10):1512, https://doi.org/10.1061/(ASCE)0733-9399(1987)113:10(1512)
- Bažant, Jirásek (2002), J. Eng. Mech. 128(11):1119–1149, https://doi.org/10.1061/(ASCE)0733-9399(2002)128:11(1119)
- Peerlings, de Borst, Brekelmans, de Vree (1996), Int. J. Numer. Methods Eng. 39(19):3391–3403, https://doi.org/10.1002/(SICI)1097-0207(19961015)39:19<3391::AID-NME7>3.0.CO;2-D
- Tvergaard, Needleman (1995), Int. J. Solids Struct. 32(8–9):1063–1077 (DOI not checked)
- Pandolfi, Krysl, Ortiz (1999), Int. J. Fract. 95:279–297, https://doi.org/10.1023/A:1018672922734
- Zhou, Molinari (2004), Int. J. Numer. Methods Eng. 59(1):1–24, https://doi.org/10.1002/nme.857
- Tomar, Zhai, Zhou (2004), Int. J. Numer. Methods Eng. 61:1894–1920, https://doi.org/10.1002/nme.1138
- Molinari, Gazonas, Raghupathy, Rusinek, Zhou (2007), Int. J. Numer. Methods Eng. 69:484–503, https://doi.org/10.1002/nme.1777
- Cazes, Simatos, Coret, Combescure, Eur. J. Mech. A/Solids, https://doi.org/10.1016/j.euromechsol.2009.11.003
- Körgesaar, Romanoff (2014), Mar. Struct. 38(1):1–17, https://doi.org/10.1016/j.marstruc.2014.05.001
- Ambati, Gerasimov, De Lorenzis (2015), Comput. Mech. 55(5):1017–1040, https://doi.org/10.1007/s00466-015-1151-4
- Miehe, Hofacker, Schänzel, Aldakheel (2015), Comput. Methods Appl. Mech. Eng., https://doi.org/10.1016/j.cma.2014.11.017
- Borden, Verhoosel, Scott, Hughes, Landis (2012), Comput. Methods Appl. Mech. Eng. 217–220:77–95, https://doi.org/10.1016/j.cma.2012.01.008

Preprints and reports (not the journal versions):
- Borden, Hughes, Landis, Anvari, Lee (2016), ICES Report 16-15, https://www.oden.utexas.edu/media/reports/2016/1615.pdf
- Ahad, Enakoutsa, Solanki, Bammann, arXiv:1309.4536, https://arxiv.org/abs/1309.4536
- Grassl, Xenos, Jirásek, Horák, arXiv:1406.3381, https://arxiv.org/abs/1406.3381
- Cazes, Coret, Combescure, Gravouil (2009), HAL record https://hal.archives-ouvertes.fr/hal-00391628 (journal DOI not checked)

Secondary (vendor documentation and slides):
- Abaqus 2017 documentation, damage evolution for ductile metals, https://abaqus-docs.mit.edu/2017/English/SIMACAEMATRefMap/simamat-c-damageevolductile.htm
- Andrade (Ansys), stress-state-dependent regularization slides, https://lsdyna.ansys.com/wp-content/uploads/2023/12/Stress-state-dependent-regularization-Filipe-Andrade-Ansys.pdf

Material data (single source each, needs a second source):
- MatWeb/ASM 7075-T6, https://asm.matweb.com/search/specificmaterial.asp?bassnum=ma7075t6
- MatWeb/ASM Ti-6Al-4V, https://asm.matweb.com/search/specificmaterial.asp?bassnum=mtp641
