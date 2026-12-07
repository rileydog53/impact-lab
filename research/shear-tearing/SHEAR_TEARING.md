# Shear tearing (outside review item 4): built, measured, left OFF (2026-12-07)

Joseph approved the plan for the next fixes and left the start to the coordinator; shear tearing was started first
because it barely depends on Giry. The switch is "Metal tears when sheared" in the experimental settings (scene key
`shearTearing`), **off by default**. Everything below is a numerical check of this solver on a 4-core Linux cloud
machine (Swift 6.1, several runs at once, so run times only compare within this page). Nothing here is checked against
a real test.

## Short version

- **It works as built, and it changes little on the two examples it was meant for.** The steel ball goes through the
  copper plate and the punch goes through the titanium plate on every mesh with the switch **off** as well as on. So
  in these two examples shear was not what stopped tearing.
- **The new rules do act.** In the titanium punch at 0.8 mm, about 11,400 element steps opened the crack band under
  shear or slight squeeze (none with the switch off), and 7 squeezed faces slid open; in the copper plate at x5,
  about 30,900 steps and 120 faces. But both plates already tear through by stretching near the back face, which is
  why the totals barely move.
- **Results move by a few percent** (tearing energy within 6%, torn faces within 10%, same pass-through on every
  mesh). The mesh trend is not better or worse: it is the same spread as without the switch.
- **The steel pressure tank, which tears by stretching, keeps its first tear and breach times** (to 0.1 µs at 1.4 and
  1.0 mm); its tearing energy moves by 3.4% at 1.4 mm and 0.3% at 1.0 mm.
- **Off, it is identical to main to the bit**: the 11 legacy replay scenes give the same fingerprints, and the copper
  rows print the same numbers.
- **Not built:** the third piece of the plan (cap the shear a squeezed torn element carries at friction × squeeze),
  and friction on faces once they are fully open. Given the small effect above, that is Joseph's call before spending
  6 to 10 more hours.

## What the switch does

1. **Shear counts toward tearing.** After an element's Johnson-Cook damage reaches 1, its crack band (damage
   softening, on by default since 2026-12-07) only grew while the element was pulled apart (triaxiality above 0).
   With the switch on it also grows under shear and mild squeeze, down to the −1/3 cutoff the damage sum already uses
   (`DuctileDamage.bandTriaxiality`, J2Plasticity.swift). Below −1/3 nothing changes. This follows how the Abaqus
   ductile damage evolution counts equivalent plastic displacement whatever the stress state [repo: plan; Abaqus
   manual, not opened here].
2. **A squeezed torn face can slide open.** A torn triangle's face used to open only if it was not pressed shut. With
   the switch on it also opens when the shear on it is at least friction × the squeeze (Coulomb's sliding condition).
   The new face starts with only the shear it carried, which it gives up with the tearing energy; the squeeze goes on
   being carried by contact between the two faces, as for any crack that closes (MaterialFracture.insert).
   Friction is the app's typical sliding value for the metal against itself (`ContactFriction.coefficient`, sources
   in ContactFriction.swift: typical values, not measured for fresh torn faces at high speed).

Limits, said plainly:
- Once fully open, the faces slide without friction (body self-contact has none), so no friction heat is booked on
  them.
- A torn element squeezed by more than 1% in volume still gets its full shear strength back (crack closure, a
  numerical guess). Capping that at friction × squeeze is the unbuilt third piece.
- Johnson-Cook ignores the Lode angle; newer models (Bai and Wierzbicki 2008) fail metals sooner in shear. Out of
  scope here.

## Point tests (numerically checked; `ImpactCheck --ductile-tearing`)

- **1d, one copper element sheared** with a 0.02% squeeze, 1.8 mm element size, triaxiality −0.32 to −0.08 (worked
  out from the returned stress, independently of the solver's own number): damage reaches 1 at shear about 17. With
  the switch off the crack band stays shut (as before); on, the answers are identical until onset, then the stress
  falls from 277 to 92 MPa (stiffness loss 0.50).
- **1e, a torn triangle's faces under squeeze and shear** (squeeze 200 MPa on both axes, shear 100 MPa): every face is
  squeezed, and the largest shear-to-squeeze ratio any face can have is 1/√3 (worked by hand: (½cos φ)/(1 − ½sin φ)
  peaks at sin φ = ½). Off: no face opens. Friction 0.8 (above 1/√3): none opens. Friction 0.2: faces open, and the
  hand check finds all 3 faces of that triangle pass Coulomb.

## Runs (numerical checks only)

Copper plate (8 × 60 mm) struck by a 10 mm steel ball at 500 m/s, damage softening on (the app default),
`ImpactCheck --tearing-mesh-trend copper soften [shear]`. Off / on:
- x4 (2.25 mm): torn faces 107 / 111, tearing energy 543.5 / 548.9 J/m, ball through both.
- x5 (1.80 mm): torn faces 152 / 167, tearing energy 981.5 / 1042.2 J/m, ball through both.
- x6 (1.50 mm): torn faces 312 / 313, tearing energy 935.9 / 932.3 J/m, ball through both.
- x7 (1.29 mm): torn faces 293 / 271, tearing energy 712.8 / 711.6 J/m, ball through both.
- Energy books 0.001 to 0.006% either way.

Titanium plate (4 × 60 mm) punched by a hard steel punch at 300 m/s (the app's plate punch example),
`ImpactCheck --tearing-mesh-trend punch soften [shear]`. Off / on:
- 1.10 mm: torn faces 82 / 82, tearing energy 315.2 / 318.7 J/m, punch through both.
- 0.80 mm: torn faces 92 / 94, tearing energy 192.2 / 193.6 J/m, punch through both.
- 0.55 mm: torn faces 191 / 190, tearing energy 273.0 / 267.2 J/m, punch through both.
- Energy books 0.001 to 0.004% either way.

Steel pressure tank (1045 steel, 60 mm pipe, 3.7 mm wall, gas ramp; it tears by stretching, so nothing should move),
`ImpactCheck --tearing-mesh-trend tank soften [shear]`. Off / on:
- 1.4 mm: first tear 816.8 / 816.8 µs, breach 861.2 / 861.2 µs, torn faces 48 / 48, tearing energy 141.1 / 136.3 J/m
  (-3.4%, all in the softening band: 88.7 / 84.0).
- 1.0 mm: first tear 853.7 / 853.7 µs, breach 881.3 / 881.3 µs, torn faces 79 / 79, tearing energy 158.8 / 159.2 J/m.
- 0.7 mm: not torn by the 20-minute limit either way (stopped at 398 / 391 µs).
- So the breach is unchanged, but at 1.4 mm the softening-band energy moves by a little more than the plan's 2% mark.
- The aluminium can was not run (it also tears by stretching; left for the Mac if wanted).

How often the new rules acted (a scratch build with rough counters, not committed): punch 0.8 mm, 11,427 band steps
under shear or squeeze and 7 sliding faces (off: 0 and 0, with 7,976 squeezed torn faces kept shut); copper x5,
30,858 and 120 (off: 0 and 0, 1,613 kept shut).

Switch off against main (commit 9e33347): `ImpactCheck --legacy-replay record` gives the same fingerprints, steps and
energies on all 11 scenes, and the copper x4 and x5 rows match main's to every printed digit.

## What is left (Joseph's call)

- The friction cap on squeezed torn metal (plan part c, 6 to 10 h) and friction heat on open faces. On these two
  examples the effect is likely as small as above, because the plates already tear through.
- A case where shear really is the blocker (a thicker plate, a slower or blunter punch) would show whether the
  switch matters at all. Not run.
