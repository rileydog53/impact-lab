# Can the gas be coupled to the solid? (2026-12-06)

Research only. Nothing here touches the app. The coupled code lives in this prototype folder.

## The answer in plain words

Yes, I think full two-way coupling can be made to work, tearing included. I found no showstopper.

- **Published work has done it:** at least one group has coupled a gas solver like this one to a solid that
  bends and breaks apart, with mass, momentum and energy all conserved across the wall (Puscas and Monasse,
  below). Their tests include a steel cylinder breaking up under internal pressure, with gas flowing out
  through the opening cracks.
- **The parts I could test in 1D work:** I added a small coupled test to the prototype. The gas pushes an
  elastic or rigid wall, and the wall pushes back. All three checks pass against exact answers.
- **Light walls are solved:** a very light wall in contact with gas makes the usual scheme go unstable. That
  risk is real: the usual scheme went wrong at 0.27 g/m² and blew up at 2.7 mg/m². A known fix, which takes
  the gas's push-back into the wall's own update, stayed stable and accurate at every mass I tried, down to
  near weightless.
- **What is still untested is 2D geometry:** making a triangle mesh that moves and tears carve a fixed gas
  grid cleanly, without leaks or tiny-cell blow-ups. That is the hard engineering part. The literature has
  answers for it, but none of it is built or tested here yet.

Cost: about 200 to 420 more hours to reach the app, in stages, each with a pass/fail gate. That is in line
with the 250 to 500 hours that `research/gas-solver-scope/SCOPE.md` gave for Path 3. Speed should be
workable: the gas can take its own longer step while the solid takes several short steps inside it. In the
test below this ran 3.4 to 4 times faster than forcing the gas down to the solid's step, with the same answer.

## What I built and ran (verified vs plausible)

Files: `Sources/GasProto/Coupled1D.swift` (the coupled solver), `Sources/GasProto/CoupledTests.swift` (the
three tests). Run with `swift run -c release GasProto couple-spring | couple-light | couple-bar`. Full output:
`results/run-linux-coupled.txt` (Linux, Swift 6.1.3; macOS untested). All 45 checks in `all` pass,
including the original gas-only tests, which are unchanged.

How the coupling works:

1. **The wall sits inside a fixed gas grid.** The last gas cell runs from a fixed grid line to the moving
   wall. It is kept between 1 and 2 cells long by splitting it or merging it with its neighbour, so no cell
   ever gets tiny.
2. **Wall pressure comes from the exact one-sided Riemann problem** (the "piston problem") between the gas
   next to the wall and the wall's speed. This is the same idea as Wang, Rallu, Gerbeau and Farhat (2011),
   below.
3. **The gas sets the coupling step.** The solid takes as many of its own shorter steps as it needs inside
   each gas step (27 steel sub-steps per gas step in `couple-spring`).
4. **Exact hand-over.** The impulse and work the solid receives are added up sub-step by sub-step and taken
   out of the gas exactly. Mass, momentum and energy therefore balance across the wall by construction, not
   by luck.
5. **Two schemes:**
   - traditional: wall pressure frozen for the whole step;
   - impedance-corrected: wall pressure = piston pressure minus the gas's resistance times any extra wall
     speed, applied implicitly to the front node. This is the idea behind Banks, Henshaw and Sjögreen's
     light-body scheme, in my own simplified form, not their exact algorithm.

Results (Linux VM, all tolerances set in the code before the run, except the one change noted):

- **couple-spring** (2 mm steel wall, elastic, on a 10 cm air column, natural sloshing mode):
  - The period matches the exact answer within 0.003% (21.067 ms against 21.0675 ms) with both schemes.
  - The energy ledger (gas plus wall) closes to 4e-6 of the motion's energy with the traditional scheme and
    2e-8 with the impedance-corrected one. Gas mass is conserved to 3e-15.
  - Verified: numerically checked against the exact linear answer.
- **couple-light** (rigid walls from 2.7 kg/m² down to 2.7e-6 kg/m², same air column):
  - Traditional scheme: right answer down to 2.7e-3 kg/m². At 2.7e-4 kg/m² the wall chatters every step and
    the answer is wrong, quietly, with no crash. At 2.7e-6 kg/m² it blows up within 2 steps. The switch
    happens where the wall gets lighter than the gas it shoves in one step (about 4.8e-4 kg/m² here), as
    the theory says.
  - Impedance-corrected scheme: stable at every mass. Periods are within 0.003% of exact (the weightless
    limit is the quarter-wave pipe), and the ledger closes to 2e-10.
  - Verified.
- **couple-bar** (air at 10 MPa suddenly loads the end of a 20 cm bar, steel and a 100 MPa soft plastic;
  exact answer from the gas expansion wave meeting the solid stress wave):
  - Steel: gas pressure at the wall within 0.1% of exact on the 10 kPa drop; bar stress within 0.02%.
  - Soft plastic: gas side within 0.6%; bar stress within 0.02%. The wall moves 11 gas cells, splitting the
    wall cell as it goes.
  - Ledger closes to 3 to 5e-4 of the energy put into the bar. That is the solid integrator's own error, not
    the hand-over.
  - Sub-cycled and gas-locked-to-solid runs agree, and sub-cycling was 3.4 to 4x faster.
  - Verified.
  - **One test change, said plainly:** my first version judged the pressure drop from the bar's stress. For
    steel it failed (-15%) because the drop is only 0.1% of the load, and the bar's normal ringing behind
    the wave front shifts its average by about that much. The gas side was right (0.04%) all along. I changed
    the check to compare the drop on the gas side and the stress on the solid side. The first run's numbers
    are still printed in the output.

What these tests do NOT show:

- Anything in 2D or with real geometry: a slanted wall cutting cells, curved walls, corners, a triangle mesh.
- Cracks, venting, or gas getting through a wall that is opening. That is the next real risk.
- Thin walls with gas on both sides (leakage through a wall only one cell thick).
- Large deformation, contact, or hot gas, and speed at app scale.
- They are gentle cases: long waves, small motions, one dimension. Passing them removes three specific risks
  (moving-wall conservation, sub-cycling, light walls). It does not prove the full system.

## What the literature says

Read in full (or a full companion version):

- **Monasse, Daru, Mariotti, Piperno and Tenaud (2012),** arXiv 1012.5479: explicit coupling of a gas solver
  on a fixed grid with a moving solid. It conserves mass, momentum and energy exactly across the wall. The
  solid is built from particles, and fracture is modelled by breaking the links between them. *Established
  in their tests.*
- **Puscas and Monasse,** hal-00974602v2: the same approach in 3D. One time step set by the gas, with
  energy only nearly conserved in 3D.
- **Puscas, PhD thesis, Université Paris-Est (2014),** tel-01111912: extends this to deformable and breaking
  solids, conserving mass, momentum and energy. Two points match ours: the time step is not limited by the
  solid when the solid is denser than the gas, and near-vacuum gas inside cracks gets a more robust flux.
  Tests include a steel cylinder breaking up under internal pressure, gas flowing through opening cracks,
  and a cube with moving walls. *This is the closest precedent to what the app would need.*
- **Puscas, Monasse, Ern, Tenaud and Mariotti (2015),** "A conservative Embedded Boundary method for an inviscid
  compressible flow coupled with a fragmenting structure", Int. J. Numer. Meth. Engng 103(13), 970-995,
  doi 10.1002/nme.4921 (HAL hal-01071619v2; PDF from Joey).
  - This is the most direct precedent for the app's case.
  - Gas grid and cut cells: a fixed gas grid with cut cells. Small cut cells are mixed with neighbours, so
    the time step stays normal.
  - Solid: made of particles, and a link breaks past a set stretch (1% in their steel-cylinder test).
  - Conservation: the exchange of momentum and energy across the wall balances exactly, apart from
    round-off. Measured errors were mass 0.003% and energy 0.01 to 0.1% of the energy exchanged, mostly
    from round-off in cut-cell geometry.
  - Vacuum inside cracks is the new point that matters here:
    - A crack can open faster than gas can rush in. Air's escape speed is about 1,700 m/s against about
      3,000 m/s crack speed in their example, so new cracks start empty.
    - They switch to a very robust (Lax–Friedrichs) flux only in those near-vacuum cells, until the gas
      fills them.
    - Our gas-only `stress` test showed near-vacuum cells come out too hot with the normal flux, so this is
      the fix to copy.
  - Limits to note:
    - Every solid piece must be at least 2 gas cells thick, and the wall may move at most 1 gas cell per
      step. The app's slivers are thinner than that, so slivers need the orifice model or must be left out
      of the gas wall.
    - Gas and solid take the same step (the smaller of the two). They do not sub-cycle the solid, so our
      tested sub-cycling with exact hand-over goes a step beyond them.
    - They assume added-mass effects are small, which is our light-wall case.
    - No fragment contact.
  - Tests:
    - Gas rushing into an opening gap converged across three grids, and the crack stayed partly empty
      until about 0.06 s.
    - A 2D steel cylinder (5 m radius, 0.2 m wall) burst by internal pressure: the cracks formed in the
      same areas at 50, 100 and 200 particles.
    - A cube with moving walls leaking through the gaps.
    - No comparison with experiment.
- **Cirak, Deiterding and Mauch (2007),** Computers & Structures 85, doi 10.1016/j.compstruc.2006.11.014.
  I read the authors' preprint of the journal paper (link from Joey), plus a companion report by the same
  group with Meiron.
  - A fixed gas grid, with the shell marked by a distance function. The shell is thickened to its own
    thickness, and ghost cells mirror the gas at the wall. Pressure difference across the shell drives it.
  - They say plainly that this wall treatment is non-conservative, and they use mesh refinement to limit the
    staircase error.
  - The solid takes 5 sub-steps per gas step for the plate and venting cases, and 20 for the fracture case.
    This is the same "gas sets the step, solid sub-cycles" order as here.
  - Glued cohesive links between elements break to make cracks. Gas gets through because the gas grid is
    rebuilt from the torn shell each step.
  - They give no rule for narrow cracks, and they call their fracture run "preliminary".
  - Checked against experiment: a water-loaded copper plate gave 14.4 mm peak bulge, against 16.1 mm from
    an analytic estimate. Tube venting matched photographs only "reasonably", with no numbers given. The
    tube fracture had no quantitative check.
  - Takeaway: tearing with venting has been done this way, but the narrow-crack stage and conservation are
    where our plan (orifice model, then conservative cut cells) has to do better than this paper.
- **Lea, Farhat and Wang (2015),** "A fluid-structure coupled computational framework for fluid-induced failure
  and fracture", draft of an ASME OMAE2015 conference paper (OMAE2015-41331), from a link Joey sent.
  - Uses the same embedded-wall family as Wang et al., with a shell solid that fails.
  - Compares two ways to make a crack: deleting failed elements, and splitting elements along the crack.
  - The finding that matters here: with deletion, the opening is a whole element wide the moment it fails
    (0.01 to 0.11 m depending on grid). The paper says this lets too much fluid through. Splitting starts
    from a zero-width opening.
  - On the finest grids the two methods' pressure readings agreed within 1%, but the coarse grid was off by
    up to 7.5%. There is no comparison with experiment. Coupling steps, stability and conservation of the
    coupled system are not described.
  - Takeaway for the app: its tearing removes or opens whole triangles, which is close to deletion. So gas
    venting should follow the real crack width through the orifice model, not the size of the missing
    triangle, or vents will flow too much at first.
- **Colella, Graves, Keen and Modiano,** "A Cartesian grid embedded boundary method for hyperbolic
  conservation laws". I read the LBNL preprint (2004, eScholarship, link from Joey). I believe it was
  published in J. Comput. Phys. 211 (2006), but that is from memory.
  - Gas only, with fixed walls. This is the standard answer to the 2D tiny cut-cell problem (stage 2 below).
  - Cells are full, cut or covered, described by volume and face fractions.
  - Cut cells take a blend of a conservative and a non-conservative update, weighted by how full they are.
    The mass that the blend misses is handed to neighbouring cells, so conservation still holds exactly.
  - Wall fluxes come from a boundary Riemann solver.
  - Accuracy is about second order away from walls and first order at them. On smooth flow the measured
    L1 order is 1.8 to 2.3.
  - It assumes covered (solid) regions have a minimum thickness. Walls thinner than a grid cell are left as
    possible future work, so thin walls need the two-sided treatment in our plan.
  - Takeaway: stage 2 can use either this blend-and-redistribute method or our 1D merge-small-cells
    approach. Both conserve.
- **Rallu, PhD thesis, Stanford (2009),** "A multiphase fluid-structure computational framework for
  underwater implosion problems". Full PDF from Joey. I read chapter 5, the gas-solid stepping.
  - Setting: the gas mesh bends to follow the solid (ALE, body-fitted), with an explicit gas step (RK2) and
    an explicit solid step (central difference). It covers the early stage before any cracking; cracks are
    out of scope.
  - The usual "move wall, step gas, pass load, step solid" loop is only first-order accurate in time where
    the two meet.
  - The fix that makes it second order:
    - Run the gas half a step offset from the solid.
    - Predict the wall's position at the half step from its last two speeds:
      u(n+½) ≈ u(n) + 7Δt/8·v(n−½) − 3Δt/8·v(n−3/2).
    - Give the solid the average of the gas loads at n−½ and n+½.
  - Measured orders of accuracy:
    - Full method: 1.85 to 2.07, also with geometric nonlinearity.
    - No predictor and no corrector: first order in the gas, though the solid stays second order.
    - Wrong corrector: first order in both.
  - Limits:
    - Gas and solid use the same step (no sub-cycling).
    - There is no stability analysis for the nonlinear case, and no light-wall (added-mass) treatment.
    - The load transfer is energy-conserving by construction, the same goal as our exact hand-over.
  - Takeaway: our 1D loop is the plain first-order kind. The tests still came out within 0.003% at these
    step sizes, but the predictor plus averaged-load corrector is a cheap upgrade to try in stage 3. It
    has to be checked against our sub-cycling and impedance correction, which this thesis does not
    combine with it.
  - The thesis says this builds on Farhat, van der Zee and Geuzaine (2006), which used implicit
    integrators. It is very likely the derivation behind Farhat, Rallu, Wang and Belytschko (2010), but I
    could not confirm that paper's contents.
- **Wang, Rallu, Gerbeau and Farhat (2011),** Int. J. Numer. Meth. Fluids, "Algorithms for interface treatment
  and load computation in embedded boundary methods":
  - The one-sided Riemann problem is solved where grid edges cross the wall, which is what our wall
    pressure does.
  - Their loads are conservative: the work done on the structure equals the work done on the fluid.
  - Thin structures are handled by doing this on each side.
  - Cracks are not modelled.
- **Banks, Henshaw and Sjögreen,** arXiv 1208.3511 (light rigid bodies in compressible flow): the usual
  scheme is stable only if its step shrinks as the body gets lighter. Their scheme uses the gas's impedance
  at the wall to stay stable even for zero mass. Our `couple-light` result reproduces the problem and the
  cure.
- **Pasquariello et al.,** arXiv 1511.06571:
  - Cut-cell gas grid coupled to a finite element solid by explicit staggered steps.
  - Conditionally stable, with a small energy error at the wall.
  - The solid took 71 to 98% of the run time.
  - A panel's flutter period came out at 2.85 ms against 2.87 ms exact.

Papers I could not read in full (Joey may be able to get them with a university login):

1. Farhat, Rallu, Wang & Belytschko (2010), "Robust and provably second-order explicit–explicit and
   implicit–explicit staggered time-integrators for highly non-linear compressible fluid–structure
   interaction problems", Int. J. Numer. Meth. Engng 84, doi 10.1002/nme.2883 (citation from memory).
   Optional now: Rallu's thesis chapter 5 covers the second-order stepping. This paper would only add its
   stability ("robust") results, which matter by stage 4.

## How it would fit the app (proposal, not approved)

- **Gas grid:** the gas lives on a fixed square grid over the gas region only, like `Euler2D`. The solid
  stays triangles.
- **Step order:** the gas sets the coupling step. The solid takes its own steps inside it. Hot gas at 0.25 mm
  steps about every 3 to 4 steel steps; room-temperature air about every 17.
- **Each coupling step:**
  1. Mark grid cells as gas, solid, or cut from the triangles' boundary edges.
  2. Merge small cut pieces into neighbours, as the 1D wall cell does.
  3. Get each boundary edge's pressure from the piston problem, using its normal speed.
  4. Hand the impulse and work over exactly, so the ledger closes.
  5. Use the impedance correction on boundary nodes, so thin or light pieces (foil, slivers) stay stable.
- **Cracks:**
  - While a crack is narrower than about 2 gas cells, gas leaks through it by the Path 1 orifice (choked
    flow) model, sized by the real crack width.
  - Once it is wider, the grid resolves the flow through it.
  - Near-vacuum cells in fresh cracks get the robust Lax–Friedrichs flux until gas fills them, as in Puscas
    et al. 2015. Their result says fresh cracks really do start empty.
  - Pieces thinner than 2 gas cells are not cut into the gas grid; they count only through the orifice
    model.
- **Thin walls:**
  - A wall thinner than about 2 gas cells needs both sides handled separately, as Wang et al. do, or it
    leaks.
  - At 0.25 mm gas cells, a 1 mm wall is 4 cells, so most scenes are fine. Foil-thin parts need the
    two-sided treatment.
- **Speed:**
  - Gas cost was about 1.6 ms per solid step for hot gas filling a 6 cm square on this VM, and 0.28 ms for
    cold air, against 0.1 to 0.3 ms for the solid alone.
  - So coupled runs would be several times slower than solid-only runs at first.
  - Ways down: grid only where gas is, a coarser gas grid (0.5 mm is about 8x cheaper), and threads.
  - The Mac is untested.

## Staged plan with gates

Each stage stays in this prototype folder until its gate passes. Nothing goes into the app without your word.

1. **Done tonight, 1D coupling:** moving-wall conservation, sub-cycling and the light-wall fix are all
   verified.
2. **Fixed solid shapes in 2D, about 20 to 40 h.** Done 2026-12-06, gate passed; see `STAGE2.md`.
   - Gas grid with solid cells inside it: a closed rigid box with an inner block, and a slanted wall.
   - Gate: mass conserved to 1e-12; a shock reflecting off a 30° wall matches the exact answer within 1%; no
     small-cell blow-up.
3. **One moving rigid body in 2D, about 30 to 60 h.** Done 2026-12-06; see `STAGE3.md` for the gate result.
   - A lid pushed by pressure, a piston in a channel.
   - Gate: reproduces this 1D test's answers; the ledger closes; stable at foil masses.
4. **Deforming triangle mesh, about 60 to 120 h.** Done 2026-12-06 with a standalone solver: the ring part of
   the gate passes; the pipe burst reads 6 to 7% high, outside the 5% band I set, while matching its own
   model's exact answer within 0.7%. With the paper's measured steel curve it is +4.7%, the von Mises rule
   reading high; closed on that basis by your decision. See `STAGE4.md`.
   - A standalone copy of a simple triangle solver, or the app's solver behind a thin adapter, which would
     need your approval.
   - Gate: an expanding pressurised ring matches thin-ring theory, and the pipe-burst validation case from
     PR 94 is within its stated band.
5. **Tearing and venting, about 60 to 120 h.** Done 2026-12-06; closed by your decision; see `STAGE5.md`.
   The crack opens by the orifice model then by flow on the grid, the orifice blowdown matches the choked
   formula within 0.23%, and a closed crack leaks 2e-14. A thin slit checked against published theory reads
   within 0.9% (after two disclosed fixes to that test). The orifice uses the papers' sharp-slit coefficient
   (0.849 choked down to 0.611) up to a crack 6 cells across, and the grid carries the flow above that (your
   call; the width was judgment, chosen because a wider cutoff bends the crack wrongly). The wide crack on
   the grid reads high and comes down with finer cells toward about 0.83 (side thread, draft PR 137);
   recorded, with the ring test's extra 7% left open. Torn walls in the app (stage 6) start from draft
   PR 136, not a second copy. Later on Dec 6, at your word ("Build the fix"): once the gap opens on the
   grid, the flow through it is held to the papers' value until 24 cells across and blended to the grid's
   own flow by 48, which removes the step at the switch (see `STAGE5.md`, "The fix").
   - A crack opens, first by the orifice model, then by resolved flow.
   - Gate: the outflow through the crack matches the choked-flow formula, and no gas gets through closed
     walls (mass check).
6. **App integration, labels and speed, about 40 to 80 h.**
   - Gate: an example vessel scene runs, with a visible note on what is computed against what is
     illustrative.

Total about 210 to 420 h after tonight. These are rough estimates, not measured.

Time spent on this coupling round: about 1.5 hours (reading plus building and running the tests).
