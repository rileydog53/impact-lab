# Scope: a real compressible gas solver coupled to tearing walls

Research report only. No Swift code is changed by this report. Written 2026-12-06 against `main` at `3acb60e`. Web sources were read on 2026-12-06 unless marked otherwise.

## Plain-language summary

**The question.** Impact Lab's gas pocket today is one number: the whole cavity has a single pressure and temperature, the walls feel that pressure, and once a crack breaks through, the pressure leaks away on a fixed guessed time (20 µs). What would it take to replace or extend that with a real gas solver: one where pressure waves travel, gas flows, and the gas pushes on walls that bend and tear?

**Short answer.** It is three different sizes of job.

| Rank | Path | What you would see | Rough effort |
|---|---|---|---|
| 1 | **Quick and honest:** keep the one-number pocket, but make venting depend on how wide the crack actually opened, let the gas push on crack faces before they break through, and show a note when the gas would really not be uniform | Same pocket, but narrow cracks leak slowly and wide ones dump fast; cracks get pushed open by the gas | **15 to 30 h** |
| 2 | **Middle:** a 1D gas solver along each cavity or crack path (pressure waves along a line) | A coloured strip along a long cavity or crack showing a pressure pulse running back and forth | **60 to 120 h** |
| 3 | **Full:** a 2D gas solver on a background grid, with the solid walls cutting through it | A pressure field filling the space in and around the bodies, moving shock fronts, gas jetting out of cracks | **250 to 500 h** |

Hours are my estimates for one person working in this codebase with an AI agent doing the typing. They are not measured, and Path 3 in particular could run longer.

**Recommendation.** Do Path 1 first. It removes the biggest honesty gap in the current pocket (the guessed 20 µs vent time) for a small cost, and it is needed by Path 3 anyway, because cracks in this app are far thinner than any gas grid cell. Treat Path 3 as a separate decision after that, and gate it on a gas-only prototype that passes the Sod tube and a rigid-wall 2D test before any coupling is attempted. Skip Path 2 unless long, thin, pipe-like cavities become a common scene.

**Libraries.** None of the open-source codes surveyed is a good thing to link into the app. The two families that fit best (Clawpack and AMReX) are BSD-licensed and fine to learn from or port, but one is Fortran/Python and the other is a large C++20 framework built for clusters. The practical route is to **write the gas solver in Swift**, following textbook methods (Godunov finite volume with an HLLC Riemann solver), and use those libraries and the papers below as references and test-answer sources. A 1D or 2D Euler solver of that kind is a few hundred lines; the hard part is the coupling, not the gas.

**What I could not check** is listed at the end.

---

## 1. What exists today (read from `main` at `3acb60e`)

| Piece | What it does | File |
|---|---|---|
| Gas pocket | One hole of an outline body is a sealed cavity of ideal gas. One uniform pressure and temperature. Adiabatic: `p V^γ` constant as the walls move. Wall force is `(p − p_out)` on every wall node | `Sources/ImpactPhysics/GasPocket.swift` |
| Release | Optional energy added over a set time (default 20 µs), a share into the gas, the rest booked as heat. Triggered by time or by wall stress | same file, `Release` |
| Breach | When failed crack faces form a chain from the pocket wall to any other surface, the pocket is "breached" | `GasPocketState.checkBreach` |
| Venting | After breach, gas energy above ambient decays as `exp(−dt / ventTime)`, `ventTime` = 20 µs, labelled in the code as a guess. No dependence on the opening size | `GasPocketState.advance` |
| Not modelled (code comment) | Gas flow or waves, gas pressure inside a crack before break-through, escape rate depending on the opening, heat flow from gas to walls, real-gas effects | top of `GasPocket.swift` |
| Time step | Explicit velocity Verlet. `dt = 0.8 / √(largest squared frequency)` over bodies, crack faces, contact and springs, with a bulk-viscosity factor | `AssemblySimulation.swift` ~line 641 |
| Crack faces | Cohesive faces with a traction–opening law; a face "fails" at a fixed opening (`tearOpening = 0.05 mm` for ductile tearing) | `MaterialFracture.swift`, `DuctileTearing.swift` |
| Energy ledger | Pocket gas energy, release, heat and vented energy are all in the ledger (`AssemblyEnergy.total`) | `AssemblySimulation.swift` ~line 145 |
| Checks | `GasPocketCheck`, `GasPocketDiag`, `VesselBurstCheck` in `ImpactCheck` | `Sources/ImpactCheck/` |

Facts that shape every path below:

- **2D plane strain.** Every quantity is per metre of depth. A gas solver must be too: a 2D gas grid in the same slice, or 1D lines inside it. A crack "opening area" is opening width × 1 m.
- **The crack opening is tiny.** A ductile tear face fails at 0.05 mm of opening. A gas grid fine enough to resolve flow through a 0.05 mm gap would need cells far smaller than the solid mesh. So **any** path needs a sub-grid "orifice" model for flow through a crack. This is why Path 1 is a building block of Path 3, not a throwaway.
- **The solid sets the time step, almost always.** Sound in air at room temperature is about 343 m/s; longitudinal waves in steel are about 5,900 m/s. On cells of similar size the gas can take a step roughly 10 to 17 times larger than the solid. Hot gas is faster (sound speed grows with √T: about 1,100 m/s at 3,000 K for air), still below metals. So an explicit gas solver can run on the solid's step without sub-stepping in most scenes. This is an inference from `c = √(γRT)`, not a measured result in this app.
- **The ledger must still close.** The app already books every joule. A finite-volume gas solver conserves mass and energy exactly inside the gas; the risk is at the moving wall, where the work the gas does on the solid must equal what the solid receives.

---

## 2. Methods and libraries surveyed

### 2.1 Ways to solve the gas itself

| Method | Plain description | Fit |
|---|---|---|
| Lumped (0D) cavity | One pressure per cavity, ideal-gas law. What exists today | Already in place |
| Quasi-1D finite volume | Gas flow along a line whose cross-section can vary (a pipe, a crack channel). Waves travel along the line | Good for long cavities and crack channels |
| 2D Godunov finite volume (Riemann solver) | Split space into cells, solve a tiny "two gases meet" problem at every cell face each step. Captures shocks sharply. The standard method for fast compressible flow | The core of Path 3 |
| HLLC approximate Riemann solver | A cheap, robust version of that tiny problem that keeps contact surfaces sharp. Toro, Spruce & Speares (1994), *Shock Waves* 4, 25–34, [doi:10.1007/BF01414629](https://doi.org/10.1007/BF01414629) | Recommended building block |
| Lagrangian hydro (gas moves with the mesh) | The gas has its own deforming mesh, like the solid. Laghos/MFEM does this at high order | Breaks down when gas swirls or jets; poor fit for venting through cracks |
| Particles (MPM/SPH) for the gas | Treat the gas as particles. The app has an MPM prototype for solids (`MPMPrototype.swift`) | Gas in MPM is known to be noisy; not surveyed in depth here |

### 2.2 Ways to couple gas to moving, tearing walls

| Method | Plain description | Key reference | Notes for this app |
|---|---|---|---|
| Lumped coupling | Wall feels one pressure; gas feels the cavity volume | (existing code) | Exact energy balance already |
| Orifice (choked flow) model | Flow through a narrow gap computed from a formula: at high pressure ratios the flow is "choked" (sonic at the gap) and the mass flow is `ṁ = A · p_t/√T_t · √(γ/R) · ((γ+1)/2)^(−(γ+1)/(2(γ−1)))` | NASA Glenn, *Mass Flow Choking* (secondary teaching page): <https://www.grc.nasa.gov/WWW/K-12/airplane/mflchk.html> | Needed by every path, because cracks are sub-grid |
| Ghost fluid method | The gas grid ignores the wall, but cells just behind the wall are filled with "ghost" values that make the wall act like a moving boundary | Fedkiw, Aslam, Merriman & Osher, *J. Comput. Phys.* (1999/2000), [doi:10.1006/jcph.1999.6236](https://doi.org/10.1006/jcph.1999.6236). Volume and pages printed elsewhere as 152, 457–492; I confirmed the DOI and title, not the page range | Simple to code. Not conservative at the wall, so the energy ledger will not close exactly |
| Embedded boundary with fluid–structure Riemann problems (Farhat group) | At each grid edge cut by the wall, solve a one-sided Riemann problem whose wall speed is the structure's speed. Loads go back to the structure by a reconstructed interface | Wang, Rallu, Gerbeau & Farhat (2011), *Int. J. Numer. Meth. Fluids*, "Algorithms for interface treatment and load computation in embedded boundary methods for fluid and fluid–structure interaction problems", DOI 10.1002/fld.2556 (taken from a search listing; not opened). Read from the authors' PDF: <https://multiphysics.aoe.vt.edu/publications_journal/IJNMF_2011.pdf> | Closest published match to this app's need. The paper says its load computation is first-order accurate at the interface and that intersection searches can dominate run time. It does not model cracking |
| Cut cells (Cartesian embedded boundary) | Cells cut by the wall are kept as partial cells. Conservative, but tiny cut cells force tiny time steps ("small-cell problem"); fixes include flux redistribution, cell merging and h-box methods | Berger group overview: <https://cs.nyu.edu/berger/embedbdry/embedbdry.html>; Helzel, Berger & LeVeque (2005), *SIAM J. Sci. Comput.* 26(3) (h-box, reference listed on that page, not read). Moving-wall example in AMReX: Natarajan, Grout, Zhang & Day (2021), [arXiv:2108.00126](https://arxiv.org/abs/2108.00126) (prescribed wall motion only, no structure coupling) | Most accurate and conservative; the hardest to code, especially with walls that move and split |
| Level-set coupling to fracturing shells | Cartesian gas grid; the structure's surface is turned into a distance field each step; the shell can fracture and fragment | Cirak, Deiterding & Mauch (2007), *Computers & Structures* 85(11–14), 1049–1065, [doi:10.1016/j.compstruc.2006.11.014](https://doi.org/10.1016/j.compstruc.2006.11.014). Read the abstract record only | The one published system found that couples a compressible gas solver to tearing, fragmenting walls. Its test cases are a copper plate loaded by a pressure wave and aluminium tubes rupturing under internal gas loading. Large research code, cluster-scale |
| Immersed boundary (Peskin) | Wall forces are spread onto the fluid grid as a smoothed force field | Peskin (2002), *Acta Numerica* 11, 479–517, [doi:10.1017/S0962492902000077](https://doi.org/10.1017/S0962492902000077) | Built for soft structures in slow (mostly incompressible) flow. Smears the wall over a few cells, which leaks gas through thin walls. Poor fit for shocks and tearing metal |
| 1D gas along a fracture, coupled to a fracturing pipe | Gas modelled as a 1D compressible flow along the pipe; the crack's opening area feeds the outflow; the gas pressure at the crack tip feeds the fracture model | Talemi, Cooreman, Mahgerefteh, Martynov & Brown (2019), "A fully coupled fluid–structure interaction simulation of three dimensional dynamic ductile fracture in a steel pipeline", author copy: <https://discovery.ucl.ac.uk/10073817/1/Talemi%20et%20al%202019.pdf> (journal and DOI not shown on that copy). Background: the Battelle two-curve method compares gas decompression against crack speed; Lu et al. (2014), *10th International Pipeline Conference*, ASME, record: <https://ro.uow.edu.au/eispapers/3859> | Engineering precedent for Path 2: 1D gas is enough when the cavity is long and thin. Their stated limits: 1D only, one validation test |

### 2.3 Open-source codes: licence and Swift/macOS fit

Licence as shown by the project's own page unless marked.

| Code | What it is | Licence | Language | Call from Swift on macOS? | Port to Swift? |
|---|---|---|---|---|---|
| **Clawpack** (incl. PyClaw, AMRClaw, the `riemann` solver collection) | Finite-volume wave-propagation methods for hyperbolic equations (LeVeque). Mandli, Ahmadia et al. (2016), "Clawpack: building an open source ecosystem for solving hyperbolic PDEs", *PeerJ Computer Science*, <https://peerj.com/articles/cs-68> (author list not shown on the page read) | BSD ("Berkeley Software Distribution (BSD) license", <https://www.clawpack.org/license.html>); `clawpack/riemann` repo shows **BSD-3-Clause** (<https://github.com/clawpack/riemann>) | Fortran core, Python front end | **No, not practically.** Xcode ships no Fortran compiler; Python cannot be embedded in the app sensibly | **Yes, as reference.** The 1D/2D Euler Riemann solvers are short and well documented. If code is translated closely, keep the BSD notice in Credits |
| **AMReX** | Block-structured adaptive mesh framework with embedded boundaries; moving-EB compressible solver exists (see 2.2) | **BSD-3-Clause** (repo page, <https://github.com/AMReX-codes/amrex>; read via a stored copy dated 2026-10-28). The SPDX variant `BSD-3-Clause-LBNL` is used by related LBNL codes; I did not confirm which exact variant the LICENSE file uses | C++20 (plus Fortran interfaces) | Possible in principle (SwiftPM can build C++ targets, as `CClipper2` already does), but it is a large CMake/MPI-oriented framework; wrapping it would be a project of its own | No: too large. Useful to read for cut-cell and redistribution details |
| **MFEM** | General finite element library | BSD (Wikipedia, <https://en.wikipedia.org/wiki/MFEM>); exact variant not confirmed (commonly BSD-3-Clause) | C++ | Possible but heavy; needs a C wrapper | No |
| **Laghos** | High-order Lagrangian hydrodynamics mini-app on MFEM | **BSD-2-Clause** (<https://github.com/CEED/Laghos>) | C++17; needs MFEM, hypre, MPI | Not practical (MPI, hypre) | No; also the wrong method for venting gas |
| **SU2** | Full CFD suite, compressible solvers, has FSI coupling | **LGPL-2.1** (Wikipedia, <https://en.wikipedia.org/wiki/SU2_code>) | C++ and Python | As a separate program only. LGPL allows dynamic linking from closed code, but SU2 is an application, not a library made for embedding | No |
| **OpenFOAM** (e.g. `rhoCentralFoam`) | Full CFD toolbox | **GPL-3.0-or-later** (Wikipedia, <https://en.wikipedia.org/wiki/OpenFOAM>) | C++ | Separate program only; macOS not listed as a native platform on that page. Linking GPL code into the app would make the app GPL if it is ever distributed | No |
| **Trixi.jl** | High-order solvers for conservation laws incl. compressible Euler | **MIT** (README of the `ranocha/Trixi.jl` repository, a fork by one of the main authors; main repo not opened) | Julia | No (Julia runtime) | As reference only |
| **Basilisk** | Adaptive solver with compressible and all-Mach modules | **Not confirmed**: the README I read (<https://basilisk.fr/src/README>) gives no licence. Its predecessor Gerris is GPL; I did not check Basilisk's own licence | Basilisk C (a C dialect with its own preprocessor) | No | No |

**Repo licence note.** `impact-lab` has no `LICENSE` file, so it is "all rights reserved" by default. That is compatible with reading and porting BSD/MIT code (with the notice kept in Credits), and incompatible with pulling in GPL code if the app is ever shared.

**Bottom line on libraries:** write the gas solver in Swift. Use Clawpack's `riemann` solvers and Toro's HLLC paper as the method source, and exact Riemann solutions as test answers.

---

## 3. The three paths

Each path lists what you would see, the work, the tests, and the main risks. Test problems are described in section 4.

### Path 1: quick and honest (lumped pocket, real vent and crack loading). 15 to 30 hours

**What you would see.**
- The pocket still has one pressure and one colour, as now.
- When a crack breaks through, how fast the gas escapes depends on how wide the crack has opened. A hairline crack hisses for a long time; a wide tear empties the pocket quickly. The guessed 20 µs disappears.
- Before break-through, the gas pushes on the inner faces of a crack that is opening from the pocket wall, so pressure helps drive the crack (today the faces feel nothing).
- A visible note appears when the event is faster than the time sound needs to cross the pocket ("gas treated as uniform; pressure waves inside the pocket are not modelled"). Warning only, nothing locked.
- A pressure-versus-time readout and the vented mass, with the vent rate labelled as calculated from the opening.

**Work.**
1. Opening area: for the breach chain, take the narrowest fully opened face's separation (already stored on `CrackFace.separation`) × 1 m depth as the throat area. 3–5 h.
2. Orifice flow: replace `exp(−dt/ventTime)` with choked/unchoked flow through that throat, with a discharge coefficient as a labelled, editable value. Mass and energy leave together, so the ledger still closes. 4–8 h.
3. Crack-face loading: apply `(p − p_out)` to crack faces that are connected to the pocket wall through opened faces. Reuses the breach union-find. 4–8 h.
4. Uniform-gas warning: compare the sound-crossing time `L/c` (L = largest cavity dimension) with the time over which pressure changes. 1–2 h.
5. `ImpactCheck` cases and docs. 3–7 h.

**Tests.** Gas spring (exact), blowdown through a fixed orifice (exact ODE), panel under step pressure (lumped version), VC-08 pipe section as a regression scene. Sod tube is **not** passable by design: Path 1 has no waves, and the report and the in-app note should say so.

**Main risks.**
- A crack's separation can jump while it fails, so the vent area may flicker. Needs smoothing or the "narrowest face" rule.
- Pressure on crack faces makes cracks open more, which opens more faces: a feedback loop that can make the time step shrink or cause runaway tearing. Needs a check run with and without it.
- Choked flow formula assumes a short, smooth nozzle. A ragged crack behaves differently; the discharge coefficient is a guess and must be labelled.

### Path 2: middle (1D gas along each cavity or crack channel). 60 to 120 hours

**What you would see.**
- Everything in Path 1, plus a coloured strip drawn along the middle of a long cavity (or along a crack channel) showing a pressure pulse running back and forth, reflecting from the ends.
- Squeezing one end of a long pocket raises the pressure there first; the far end catches up a moment later.
- Venting starts at the breach and a "pressure drop" wave runs back into the cavity.

**Work.**
1. 1D finite-volume Euler solver with variable cross-section (MUSCL-Hancock + HLLC), in Swift. Reflecting, moving-wall and orifice ends. 20–35 h.
2. Build the 1D line from the cavity shape: a centre line, and a width (cross-section per metre depth) read from the deformed wall at each station every step. Only sensible for cavities that are clearly long and thin. 15–30 h.
3. Wall loading from the 1D pressure profile, interpolated onto wall nodes; work exchanged booked in the ledger. 10–20 h.
4. Crack channel as a second 1D line attached to the cavity, ending in the Path 1 orifice. 10–20 h.
5. Tests, drawing, docs. 5–15 h.

**Tests.** Sod tube (exact), gas spring at low frequency (must match Path 1) and near the cavity's first acoustic resonance (organ-pipe frequency), blowdown, panel under step pressure with the gas behind it.

**Main risks.**
- Most cavities in the app are blobs, not pipes. For a round pocket a 1D line has no meaning, so the path helps only some scenes.
- Building a centre line from a wall that is deforming and tearing is fragile; it can fold or split.
- Two gas models (lumped and 1D) to keep consistent.
- Same crack-loading feedback risk as Path 1.

### Path 3: full (2D gas on a background grid, embedded moving walls). 250 to 500 hours

**What you would see.**
- A gas field drawn behind the bodies, coloured by pressure (or density), inside cavities and, if wanted, in the surrounding air.
- Shock fronts and expansion waves moving through it; gas jetting out of a crack into the outside air; the jet pushing on nearby fragments.
- Pressure waves inside a pocket of any shape, not just long ones.
- Labels saying which part is calculated (gas field, wall loads) and which is a sub-grid model (flow through the crack itself).

**Work (rough split).**
1. Gas-only 2D solver in Swift: finite volume, MUSCL-Hancock or similar second-order scheme, HLLC fluxes, positivity limits, outflow and wall boundaries. Must pass Sod and a 2D test on its own. 50–90 h.
2. Rigid embedded walls (gas grid cut by a fixed polygon): choose ghost-fluid (simpler, not conservative) or cut-cell (conservative, small-cell problem). Pass a gas-in-a-rigid-box and a reflecting-shock test. 50–100 h.
3. Moving, deforming walls with two-way coupling: wall speed into the gas, gas pressure back onto wall nodes, cells that are uncovered or covered as walls move, energy ledger closing within a stated tolerance. 70–150 h.
4. Tearing walls: when crack faces open, connect gas on both sides through the Path 1 orifice model (crack too thin to grid), switch to grid-resolved flow once the opening is wider than a few gas cells; handle fragments flying through the gas. 50–120 h.
5. Drawing the field, settings, checks, docs. 30–40 h.

**Tests.** Sod tube in 1D and rotated in 2D, gas spring (2D cavity, low frequency must match lumped), panel under step pressure (two-way coupled), shock reflecting off a rigid wall, VC-08 pipe section as a coupled burst scene, energy-ledger closure on every one.

**Main risks.**
- **Leakage through thin walls.** Gas can cross a wall that is thinner than a gas cell. Walls in the app can be a few elements thick, so the gas grid must be at least as fine near walls, or the coupling must be two-sided (the Farhat paper handles thin structures this way).
- **Small-cell instability or non-conservation**, depending on the method chosen (section 2.2).
- **Energy ledger.** Ghost-fluid methods do not conserve exactly at the wall; cut-cell methods do but are harder. Wang et al. report first-order load accuracy and loss of the zero-net-force property in some cases. The app's ledger would need a stated tolerance for gas–wall exchange.
- **Topology changes.** Cells switching from "inside the wall" to "gas" as walls move or split need a fill rule; Natarajan et al. use a volume-weighted average of neighbours.
- **Run time.** A 2D gas grid over the whole scene could cost as much as the solid. Limiting it to cavities plus a margin helps.
- **Scale.** The only published system found that does gas + fracturing walls (Cirak, Deiterding & Mauch 2007) is a large research code run on parallel machines. Doing a simplified 2D version here is plausible but not proven.

---

## 4. Test problems

| Test | Set-up | Exact or reference answer | Which paths |
|---|---|---|---|
| **Sod shock tube** | 1D tube, diaphragm in the middle, high-pressure gas on the left, low on the right, removed at t = 0 | Exact Riemann solution (shock, contact, rarefaction). Sod (1978), *J. Comput. Phys.* 27(1), 1–31, [doi:10.1016/0021-9991(78)90023-2](https://doi.org/10.1016/0021-9991(78)90023-2) (citation from Wikipedia's *Sod shock tube* page; I did not re-read the paper). Standard initial values are tabulated in Toro's textbook (not re-read today) | 2, 3 (Path 1 cannot pass it, by design) |
| **Gas spring** | Rigid piston or elastic wall closing a gas cavity, released from a small offset | Adiabatic stiffness per metre depth `k = γ p A_wall² / V` gives the oscillation frequency for a known moving mass. At higher frequency (cavity length ≈ quarter wavelength) the 1D/2D solvers must show the acoustic resonance `c/(4L)` or `c/(2L)` instead (standard acoustics; inference, not checked in a source today) | 1, 2, 3 |
| **Panel under step pressure** | Clamped elastic panel loaded by a pressure applied suddenly and held | Single-degree-of-freedom result: peak deflection = 2 × static deflection for a step load on a linear spring–mass (standard structural dynamics; textbook value, not re-read today). With gas behind the panel, the peak drops because the gas stiffens, giving a coupled check | 1, 2, 3 |
| **Blowdown through an orifice** | Pocket at high pressure, fixed opening | Choked-flow ODE solved by hand or with a small script (NASA Glenn formula above) | 1, 2, 3 |
| **Reflecting shock** | Shock running into a rigid wall | Exact reflected-shock jump conditions | 3 |
| **VC-08 pipe section** | 2D cross-section of a pipe pressurised to burst (`research/validation-cases/CASES.md`) | Measured burst pressures 66.5 and 99.1 MPa (Zhu 2025). Good plane-strain fit. **Caution:** I did not confirm whether these tests used a gas or a liquid fill; if liquid, they check the wall loading and tearing, not the gas venting | 1, 2, 3 |

---

## 5. Recommendation

1. **Do Path 1 now** (15–30 h). It replaces the labelled 20 µs guess with venting calculated from the real crack opening, adds gas pressure on crack faces, and adds a warning where the uniform-gas assumption is weak. It is also the sub-grid crack model that Paths 2 and 3 would need.
2. **Decide on Path 3 later, with a gate.** Before any coupling, build the gas-only 2D solver (step 1 of Path 3, 50–90 h) as a separate `ImpactCheck` mode. Go on only if it passes Sod and the rigid-box tests and its run time is acceptable on the Mac.
3. **Skip Path 2** unless long, thin cavities (pipes, channels) become common scenes. It helps those and little else.
4. **Do not link an external CFD code.** Port methods into Swift. Keep any closely translated BSD/MIT code credited in the Credits area.

---

## 6. What I could not verify

- **Effort hours** are my estimates, not measured. Path 3's upper bound could be exceeded.
- **AMReX licence variant:** the repo page shows BSD-3-Clause; I did not open the LICENSE file to see whether it is the LBNL variant. The page was read from a stored copy dated 2026-10-28.
- **MFEM licence variant:** confirmed only as "BSD" from Wikipedia.
- **Basilisk licence:** not found on the page read.
- **OpenFOAM on macOS:** not confirmed natively supported from the page read.
- **Wang et al. (2011) DOI** came from a search listing; the paper itself was read from the authors' PDF.
- **Fedkiw et al. page range** (152, 457–492) came from a reference list in another paper; the DOI and title were confirmed.
- **Talemi et al. (2019):** journal and DOI not shown on the author copy read.
- **Cirak, Deiterding & Mauch (2007):** only the abstract record was read, not the full paper, so the exact level-set and fracture coupling details are not confirmed.
- **Helzel, Berger & LeVeque (2005)** h-box paper: listed from a reference page, not read.
- **Sod initial values, gas-spring resonance and the step-load factor of 2:** standard textbook results, not re-read from a source today.
- **Whether VC-08 (Zhu 2025) used gas or liquid** to pressurise the pipes.
- **Nothing here was run.** No gas solver code was written or tested for this report. Statements about the time step (gas step larger than solid step) are inferences from sound speeds, not measurements in the app.
