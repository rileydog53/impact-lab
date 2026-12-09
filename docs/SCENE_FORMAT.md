# Impact Lab scene files (JSON)

You can describe an experiment as a plain text file, by hand or with a script, then open it in Impact Lab. From there you can see it, change it in the workshop, run it, and save or export the revised version. The app's own saved files use this same format. There is only one scene format.

- **Open:** Assembly → **Open** (⌘O)
- **Save the revised scene:** **Save** / **Save As…**, or **⋯ → Export Scene JSON Copy…**, which writes a copy and keeps the current file open.
- **Edit outside, then refresh:** **⋯ → Reload from Disk** (⇧⌘R) re-reads the open file, for example after a script rewrote it.
- **Quick reference inside the app:** **⋯ → Scene JSON Format…**
- **Formal schema:** [`scene-format.schema.json`](scene-format.schema.json) (JSON Schema 2020-12), for editors and generators.
- **Examples:** [`scene-examples/`](scene-examples/)

## The smallest useful scene

```json
{
  "parts": [
    { "name": "Target",  "size": [0.10, 0.03] },
    { "name": "Striker", "size": [0.03, 0.03], "center": [0.07, 0], "velocity": [-5, 0] }
  ]
}
```

Everything not written takes the workshop default: block shape, centre [0, 0], no rotation, at rest, a soft elastic material (E 1 MPa, 1,000 kg/m³, ν 0), standard mesh and 0.12 s of simulated time.

## Units and directions

SI throughout: **metres, seconds, m/s, pascals (Pa), kg/m³**. Angles are in **degrees**, counter-clockwise. x points right and y points up. `center` is the middle of a body. The model is 2-D plane strain, so energies and forces are per metre of depth.

## Scene settings

| Setting | Meaning | Default and limits |
|---|---|---|
| `parts` | The bodies (below) | up to 64; above 8 an advisory note reports the run-time cost |
| `connections` | Springs and breakable links between bodies | up to 12 |
| `gauges` | Measurement points inside bodies | up to 8 |
| `duration` | Simulated time, s | 0.12; 0.0001–2 |
| `gravity` | Downward acceleration (−Y) on every free body, m/s². `true` means 9.80665 | off; 0–50 |
| `bulkViscosity` | Artificial bulk viscosity (shock smoothing): a numerical pressure added only while an element is compressed, q = ρ l (b1 c \|ε̇v\| + b2² l ε̇v²). `true` uses the Abaqus defaults b1 = 0.06, b2 = 1.2; or give `{ "linear": b1, "quadratic": b2 }`. The energy it removes is reported as its own term. Numerical, not a material property | off; b1 0–0.5, b2 0–3 |
| `meshResolution` | Mesh for bodies without their own `refinement`: `standard` (≈9 mm), `fine` (4.5), `extraFine` (3), `x4`–`x7` (2.25–1.29 mm), or 1–7 | `standard` |
| `monitor` | Body shown in the motion plot | first body |
| `relativeTo` | Plot motion relative to this body | none |
| `groups` | Workshop selection groups: `[{"members": ["A", "B"]}]` | none |
| `bodyOrder` | Workshop list order (no physical effect) | file order |
| `description`, `$schema` | Free text and editor hints. Accepted, but not kept on save | — |

The timestep is not a setting. The solver chooses the largest stable step from the mesh and materials. Use a finer mesh to resolve more detail. The stiffest, smallest element sets the step for the whole scene, so a single metal body in a long scene of soft materials can make a run take minutes. Keep metal scenes to milliseconds, and soft-material scenes to tens of milliseconds.

## Body settings (`parts`)

| Setting | Meaning | Default and limits |
|---|---|---|
| `name` | Required, unique if other entries refer to it | 1–48 characters |
| `id` | Optional. A UUID, or readable text like `"striker"` used for references | generated |
| `shape` | `block`, `enclosure` (hollow box), `round` (ellipse) or `outline` (any polygon, see `outline`) | `block`, or `outline` when an `outline` is given |
| `size` | `[width, height]`, or the two diameters of a round body, m. Required except for outline bodies, whose size defaults to the outline's box (giving it stretches the outline to fit) | each 0.0005–10 m accepted; below 25 mm ÷ n on a ×n mesh or above 0.30 m an advisory note explains the cost, nothing is blocked |
| `outline` | General body shape: `{ "outer": [[x, y], …], "holes": [[[x, y], …]], "meshSize": 0.003 }`. Points in metres in the body's own frame; the outline's box is centred on `center`. At least 3 points per ring, no self-crossing, holes strictly inside and apart. `meshSize` is the target triangle edge (0.00005–1 m), default 12 mm ÷ n on the ×n mesh. Meshed by the built-in quality mesher (Delaunay refinement). Fracture works on outline bodies (cracks open along the generated mesh's element edges; `meshPattern` is for blocks only), checked by `ImpactCheck --outline-fracture` | none |
| `center` | `[x, y]`, m | `[0, 0]`; each −10 to 10 |
| `angle` | Rotation, degrees | 0; −360 to 360 |
| `velocity` | Initial uniform velocity `[vx, vy]`, m/s | `[0, 0]`; each −1000 to 1000 (the app adds a note above 150 m/s and a stronger one above 300 m/s) |
| `wall` | Enclosure wall thickness, m | 0.012; 0.005 to 0.4 × the smaller size |
| `refinement` | This body's own mesh level, same values as `meshResolution` | assembly mesh |
| `material` | See below | soft elastic |
| `plasticity` | Custom-material plasticity, see below | elastic |
| `fracture` | Illustrative cracking: `{ "strengthFraction": 0.03, "energy": 7 }` (energy in J/m²; optional `meshPattern` `aligned` or `staggered`) | off |
| `fracture` (real units) | `{ "strength": 3.1e8, "energy": 10877 }`: strength in pascals, energy in J/m² up to 1000000, both required. Allowed on library metal profiles. Optional `energySource` `{status, citation, url, caution}` records where an estimated energy came from. Files that use `strengthFraction` behave exactly as before. | off |
| `notch` | V-notch on a block's local bottom edge: `{ "depthFraction": 0.2, "widthFraction": 0.2, "centerFraction": 0 }` | none |
| `support` | `fixed` (rigid bench, floor, roller or fixture: never moves or deforms, ignores gravity, its material sets only contact stiffness) or `clampLeft`, `clampRight`, `clampBottom`, `clampTop` (that local edge is held, the rest deforms). Supported bodies start at rest. A clamped body can use fracture (a crack that reaches the held edge stays held on both sides); a fixed support cannot; fixed supports are elastic and may be up to 1.0 m wide. | free |
| `extraClamps` | A list of more held edges besides `support`, for example `["clampRight", "clampTop"]` with `support: "clampLeft"` holds three sides. `support` must be a clamp (not `fixed`). A grip's own edge cannot also be clamped. | none |
| `friction` | Sliding friction coefficient of this body's surface, 0 (frictionless) to 2. Between two bodies that both set it the pair uses √(a·b); if one sets it, that value is used. Friction falls off at fast sliding either way (docs/CONTACT_FAST_HITS.md). | typical dry value for the two materials (0.3 to 0.7) |
| `grip` | `{ "edge": "right", "velocity": [0.4, 0], "ramp": 0.0002 }`: a moving grip, the crosshead of a virtual test machine. Every node on that local edge (`left`, `right`, `bottom`, `top`) moves together; the velocity (m/s, at most 10) is reached smoothly over `ramp` seconds and then held. The grip force, its displacement and the work it does are recorded, and the work enters the energy ledger. The body starts at rest; a clamp, if any, must be on the opposite edge. `ImpactCheck --test-machine` checks tension and compression coupons against theory. | none |
| `bondedLayer` | Bonded second (and `third`) material along the block: `{ "interfaceFraction": 0.5, "material": …, "third": { "interfaceFraction": 0.75, "material": … } }`. Each layer may also take `plasticity`, `fracture` and `bond`, see [Layered blocks](#layered-blocks). | none |

Bodies must start at least slightly apart. If two bodies overlap or touch, the scene still opens so you can fix it in the workshop, but **Calculate** explains the problem and stays disabled until you do.

## Materials

There are three ways to write a material:

```json
"material": "aluminum-6061-t6"
"material": { "profile": "structural-steel-a36", "elasticOnly": true }
"material": { "young": 3e9, "density": 1200, "poisson": 0.35 }
```

- **Reference profiles** come with their source, evidence notes and tabulated J2 plasticity. The four profiles are `structural-steel-a36`, `stainless-304-annealed`, `aluminum-6061-t6` and `copper-c11000-annealed`. `elasticOnly: true` keeps the elastic constants and turns off yielding.
- **Custom materials** take Young's modulus (0.5 MPa – 1,200 GPa), density (100 – 25,000 kg/m³) and Poisson's ratio (−0.9 – 0.48). For a custom material you can add:

```json
"plasticity": { "response": "Elastoplastic",
                "table": { "points": [[0, 2.0e8], [0.02, 2.4e8], [0.10, 3.0e8]] } }
```

Each table point is `[equivalent plastic strain, flow stress in Pa]`. Strains start at 0 and increase up to 1. Stresses never decrease. Without a table, `yieldFraction` (0.010–0.035 × E) and `hardeningFraction` (0.25–0.45 × E) give linear hardening.

Custom profiles you save in the app's Material Library live in the app's own library and cannot be named in a file. Assign one in the app, then **Save**: the file then holds its full values and provenance.

## Layered blocks

A block with `bondedLayer` is one body whose layers share nodes along each interface. The first layer is the body's own `material`, `plasticity` and `fracture`. Each further layer can carry its own settings:

```json
"fracture": { "strength": 3.1e8, "energy": 10877 },
"bondedLayer": {
  "interfaceFraction": 0.5,
  "material": { "young": 3e9, "density": 1200, "poisson": 0.35 },
  "plasticity": { "response": "Elastoplastic", "yieldFraction": 0.02, "hardeningFraction": 0.3 },
  "fracture": { "strengthFraction": 0.03, "energy": 7 },
  "bond": { "strengthFraction": 0.01, "energy": 2 },
  "third": { "interfaceFraction": 0.75, "material": "aluminum-6061-t6" }
}
```

- `plasticity` is J2 plasticity for that layer only (same keys as a body's). A reference profile named as a layer `material` stays elastic unless it says `"elasticOnly": false`, which keeps older files unchanged.
- `fracture` is that layer's own crack strength and fracture energy (same keys as a body's, without `meshPattern`). Leave it out and that layer never cracks.
- `bond` is the interface between this layer and the one before it, usually weaker than either layer, so the layers can come apart (delaminate). A `strengthFraction` bond is measured against the softer side's Young's modulus. Leave it out and the bond never fails.
- Layer `fracture` and `bond` need fracture switched on for the body (`parts[].fracture`). A layered block cannot also have a `notch`, and a `fixed` support must be elastic.
- Cracks open between existing triangles with a linear-softening cohesive law (Camacho and Ortiz 1996; Ortiz and Pandolfi 1999), so crack paths follow the mesh. The bond and layer values are illustrative unless you give sourced real-unit numbers.

## Connections and gauges

```json
"connections": [
  { "first": "Block A", "second": "Block B", "kind": "breakable",
    "stiffness": 20000, "criticalExtension": 0.002, "span": 0.6 }
],
"gauges": [
  { "name": "Rear face", "body": "Plate", "location": [-0.9, 0], "usesBodyFractions": true }
]
```

- **Connections.** Anchors are in fractions of each body's half-size. The defaults are the right edge of `first` (`[1, 0]`) and the left edge of `second` (`[-1, 0]`). `stiffness` is in N/m² (shown as kN/m² in the app), from 500 to 250,000. A `breakable` link fails at `criticalExtension` (0.0005–0.04 m). `span` (0–1.9) spreads the link along the edge.
- **Preload.** `"preload": 0.004` starts a spring stretched by 4 mm (it pulls the bodies together from the first instant); a negative value starts it compressed. The rest length becomes the starting distance minus the preload and must stay above 0.5 mm. Springs only; breakable links always start unloaded. Range −0.05 to 0.05 m.
- **Gauges.** A gauge location is in the body's own unrotated frame: metres from its centre, or half-size fractions with `usesBodyFractions: true`. It must lie inside material.

Bodies are referred to by `name` (or `id`) everywhere: in `connections`, `gauges`, `monitor`, `relativeTo`, `groups` and `bodyOrder`.

## What the solver cannot represent, and so cannot be written

Impact Lab rejects these with an explanation instead of silently ignoring them:

| If you write… | Why it is rejected |
|---|---|
| `fixed`, `pinned`, `clamped`, `constraints` … | Use `support` (a held edge) or `grip` (an edge moved at a set speed) instead (see Body settings). Pinned points and partial constraints are not available. |
| `force`, `load`, `pressure`, `bodyForce` … | No applied loads or body forces other than `gravity`. Motion comes from initial velocities, gravity, contact and connections. |
| `restLength`, `pretension` | Use a spring's `preload`. |
| `frictionCoefficient`, `mu` | Use a body's `friction` (see Body settings). |
| `restitution` | Rebound is computed from the materials, contact and friction, not prescribed. |
| `angularVelocity`, `spin` | Bodies start with one uniform velocity, without rotation. |
| `temperature`, `strainRate` | No thermal or rate-dependent material behavior. |
| `timestep`, `dt` | The stable step is computed automatically. |
| `mass` | Mass follows from size and density. |
| `fracture` on a metal profile | The crack model is illustrative and calibrated for no real metal. |
| anything misspelled | Reported with a suggestion, e.g. *`parts[1] "Ball".velocty: unknown setting; did you mean "velocity"?`* |

Values out of range are reported with their location, value and allowed range. For example: *`parts[0] "A".size[0] (width) is 0.0001 m; allowed 0.0005 m to 10 m.`* All problems in a file are listed together. [`scene-examples/invalid-example.json`](scene-examples/invalid-example.json) shows this.

## Saved files

**Save** and **Export** write the complete form. That form lists every setting, gives bodies UUID ids, and expands profiles into their constants, provenance and hardening table. It opens back unchanged, bit for bit, and is still ordinary JSON, so scripts can read and modify it. Hand-written short forms and saved complete forms can be mixed freely.

## Examples

Lab examples with supports, gravity and preload are in [`lab-examples/`](lab-examples/): `block-on-bench.json`, `drop-test.json`, `cantilever-sag.json`, `three-point-bend.json` and `hanging-springs.json`. Each file's `description` says what to check. `ImpactCheck --lab-examples` runs them all, and `ImpactCheck --supports-gravity` compares gravity, supports and preload against closed-form results.

Everyday lab examples with real Library materials (steel benches, ceiling and rollers, natural-rubber bodies) are in [`lab-examples-real/`](lab-examples-real/): `rubber-block-on-bench.json`, `rubber-ball-drop.json`, `rubber-strip-sag.json`, `rubber-bar-three-point-bend.json` and `hanging-rubber-blocks.json`. They are listed under **New / Examples** and built into the app (`RealLabExample`). Every number in a description comes from `ImpactCheck --real-lab-examples`, which also says where the app misses beam theory (the near-incompressible rubber makes coarse meshes a little stiff). Fixed supports are rigid, so steel there needs `"elasticOnly": true`.

Layered examples (ordinary bonded laminates, each hit by a steel ball as in a ball-drop test) are in [`layered-examples/`](layered-examples/): `coated-steel-plate.json` (plasma-sprayed alumina on steel), `laminated-glass-on-aluminium.json` (glass, PVB, epoxy, aluminium) and `carbon-skin-aluminium-panel.json` (carbon-fibre skin bonded to aluminium). They are also in the app under **New / Examples ▸ Layered examples (laminates)**. Values and sources are in [`laminate-material-profiles.md`](laminate-material-profiles.md); what the presets show and what they leave out is in [`LAYERED_EXAMPLES.md`](LAYERED_EXAMPLES.md). `ImpactCheck --layered-examples` runs them.

| File | What it shows | Physical behavior to look for |
|---|---|---|
| `metal-plate-impact.json` | Profiles, a round striker, a backing block, gauges | The plate dents permanently. Swap the plate to copper and compare. |
| `layered-panel.json` | Three bonded materials in one block, gauges in each layer | The pulse partly reflects and partly transmits at each bond. |
| `linked-chain.json` | Rotated bodies, a spring and a breakable link, `relativeTo`, a group | The spring holds and the breakable link snaps (the app shows Broken connections 5, because a link with `span` is spread over five strands). Raise `criticalExtension` to keep it intact. |
| `notched-beam-fracture.json` | Notch and illustrative fracture, supports | The beam cracks from the notch. Raise `fracture.energy` to toughen it. |
| `generated-stack.json` | Output of `generate_stack.py` | A steel ball drives into five plates of four different metals. |
| `invalid-example.json` | Deliberately broken | Shows how errors are explained. |

Generate your own:

```bash
python3 docs/scene-examples/generate_stack.py 6 30 > ~/Desktop/stack.json
```

`ImpactCheck --scene-documents` checks all of this. It confirms that every built-in scene reopens identically, that explanations appear exactly when the solver rejects a setting, that the specific error messages are correct, and that each example loads, runs with under 2% energy drift, and re-imports its own export identically.
