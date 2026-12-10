# Writing an Impact Lab scene JSON (guide for AI assistants)

Short version of [`SCENE_FORMAT.md`](SCENE_FORMAT.md), written so another AI (for example ChatGPT, Gemini or Hydrogen) can produce a file the app opens. Brought up to date with the app on 2026-12-09 (layered bodies, hollow-body walls, several clamped edges, Repeat Body, charges, "Gas reaches every body", cracking). Checked by reading `Sources/ImpactPhysics/SceneDocument.swift` (the reader), `AssemblyScene.swift`, `SettingIssues.swift` and the in-app guide `SceneFormatGuide.swift`. Where the code and `SCENE_FORMAT.md` disagreed, this guide follows the code (the speed limit was one: it is **1000 m/s**, with notes above 150 and 300; SCENE_FORMAT.md is now corrected).

Tools for AI-written scenes:

- **Paste-ready prompt:** [`AI_SCENE_PROMPT.md`](AI_SCENE_PROMPT.md).
- **JSON Schema:** [`impact-lab-scene.schema.json`](impact-lab-scene.schema.json). It checks shape, key names and ranges. It cannot check overlap at the start, unique names or name references; the validator below does.
- **Validator:** `ImpactCheck --validate-scene file.json [more.json] [--json]` opens the file exactly as the app does (without running the solver) and says in plain words what is wrong, or "GOOD" with the app's own notes and a rough run time. `ImpactCheck --list-materials` prints every material id the file may use.
- **Material ids and crack numbers:** [`SCENE_AI_MATERIALS.md`](SCENE_AI_MATERIALS.md), a table generated from the app's Library (a CI check fails if it goes stale).
- **Examples:** [`scene-ai-examples/`](scene-ai-examples/): alternating layers (with and without cracking), spaced plates, a three-layer bar with gauges, a rubber ball drop, a bar clamped at both ends, a hollow box drop, a three-layer plate with cracking, and a charge splitting an ice sheet with the "gas reaches every body" switch; plus `generate_layers.py` for any number of layers and [`showcases/`](scene-ai-examples/showcases/) (the five scenes shown on the app's start screen).

What was and was not run: every example in `scene-ai-examples/` is opened through the app's own strict scene reader by CI (`validate-scenes` and `--ai-showcases`), and the schema was checked in Python against them. **The examples added or changed on 2026-12-09 (clamped beam, hollow box, three-layer plate, ice sheet charge, 12-layer cracking stack) have only been opened, not run through the solver**, so their physical behaviour is unchecked. What the solver computes, and what is illustrative, is a separate question this file does not answer.

## Rules to give the AI

1. Output one JSON object only (no comments, no trailing commas, no markdown inside the file).
2. Use only the settings listed below. **Unknown or misspelled keys are errors, not ignored.**
3. SI units: metres, seconds, m/s, pascals, kg/m³. Angles in degrees. x points right, y up. 2-D plane strain.
4. Leave out anything you do not need. Omitted settings take workshop defaults.
5. Every body needs a unique `name` and a `size` (outline bodies may omit `size`).
6. Bodies must start apart: leave a clearance of at least 0.5 mm. Overlapping or touching bodies still open, but Calculate stays disabled.
7. **A body cracks only if its `fracture` is written.** The app switches cracking on for every new body; a file does not. For a Library material write `"fracture": { "strength": Pa, "energy": J/m² }` with the numbers from [`SCENE_AI_MATERIALS.md`](SCENE_AI_MATERIALS.md). Round bodies, fixed supports and the striker you want to stay in one piece should not carry one. See "Cracking" below.

## Top-level fields (only `parts` is required)

| Field | Value | Default / range |
|---|---|---|
| `parts` | list of bodies (this is the one required field) | max 64 bodies in total |
| `connections` | list of springs / breakable links | max 12 |
| `gauges` | list of measurement points | max 8 |
| `duration` | seconds | 0.12; 0.0001 to 2 |
| `gravity` | m/s² downward, or `true` (9.80665) | off; 0 to 50 |
| `bulkViscosity` | `true`, `false`, or `{ "linear": 0.06, "quadratic": 1.2 }` | off |
| `meshResolution` | `"standard"`, `"fine"`, `"extraFine"`, `"x4"` to `"x7"`, or integer 1 to 7 | standard |
| `monitor` | body name shown in the motion plot | first body |
| `relativeTo` | body name; must differ from the monitored body | none |
| `groups` | `[{ "members": ["A", "B"] }]` | none |
| `bodyOrder` | list of body names | file order |
| `heatSoftening` | `true` / `false` | off in a file. Metals warm when they bend, crush or rub, hot metal is weaker, faster hits make metal stronger. Needed for tearing. |
| `damageSoftening` | `true` / `false` | **on when the key is absent**: torn metal loses strength as it tears. Write `false` only to switch it off. |
| `shearTearing` | `true` / `false` | experimental, off when absent: torn metal can also split under shear and squeeze. |
| `averagedCracking` | `true` / `false` | experimental, off when absent: cracks start from stress averaged over a small patch, so crumb size follows the material, not the mesh. Leave out unless asked. |
| `ductileTearing` | `true` / `false` | off in a file. Metals that bend a lot can tear. Only acts when `heatSoftening` is also `true`. Slower runs. Write both for punch-through or tearing scenes; leave both out otherwise. |
| `assemblyVersion` | must be `1` if present | 1 |
| `description`, `$schema` | free text / editor hint | accepted. `description` is also accepted on each body. |

The timestep is never set by the file.

## Bodies (`parts[]`)

| Key | Meaning | Limits (from code) |
|---|---|---|
| `name` | required text | 1 to 48 characters, unique |
| `shape` | `block` (alias rectangle), `enclosure` (hollow, alias hollow), `round` (aliases circle, ellipse), `outline` (alias polygon) | default `block`, or `outline` if `outline` given |
| `size` | `[width, height]` in m; for `round`, the two diameters | each 0.0005 to 10 m accepted |
| `center` | `[x, y]` body centre, m | each -10 to 10 |
| `angle` | degrees, counter-clockwise | -360 to 360 |
| `velocity` | `[vx, vy]` m/s, uniform | each -1000 to 1000. Above 150 m/s the app adds a note, above 300 a stronger one (never a block). Faster runs are rougher and slower. |
| `wall` | hollow-body (`enclosure`) wall thickness, m. The `size` is the outside size; the walls grow inward. Ignored for other shapes. | 0.005 m up to 0.4 x the body's smaller side (the schema only checks the 0.005 floor and a 4 m ceiling) |
| `material` | see below | soft elastic (E 1 MPa, 1000 kg/m³, nu 0) |
| `plasticity` | custom materials only | see below |
| `fracture` | `{ "strengthFraction": 0.03, "energy": 7 }` or `{ "strength": Pa, "energy": J/m² }` (not both strength forms; `energy` required with `strength`); optional `meshPattern` `aligned`/`staggered` | fraction 0.005 to 0.08, energy 0.5 to 50 (fraction form); strength 1e4 to 4e9 Pa, energy 0.5 to 1e6 (real-unit form) |
| `refinement` | this body's mesh level, same values as `meshResolution` | scene mesh |
| `notch` | `{ "centerFraction", "widthFraction", "depthFraction" }` (defaults 0, 0.2, 0.2); not with `bondedLayer` | |
| `support` | `fixed` (rigid bench, never moves, ignores gravity, cannot have fracture or plasticity), `clampLeft`, `clampRight`, `clampBottom`, `clampTop` (aliases like `bench`, `ground` exist) | |
| `extraClamps` | list of more held edges (`clampLeft`, `clampRight`, `clampBottom`, `clampTop`) beside `support`; `support` must be a clamp, not `fixed` | none |
| `friction` | 0 to 2 | typical value for the material pair |
| `grip` | `{ "edge": "left/right/bottom/top", "velocity": [vx, vy], "ramp": s }`, all three required | speed at most 10 m/s, ramp 1e-7 to 10 s; not on a fixed support |
| `outline` | `{ "outer": [[x,y],...], "holes": [[[x,y],...], ...], "meshSize": m }`: any polygon with any number of holes, points in metres in the body's own frame (the outline's box is centred on `center`), at least 3 points per ring, no self-crossing, holes strictly inside the outer ring and apart from each other. Curves are written as many short straight segments (a 16-point ring is a rounded circle). `meshSize` is the target triangle edge, 0.00005 to 1 m (default 12 mm divided by the mesh level). One outline body has **one material**; a second material is a second body. | `outer` required |
| `bondedLayer` | a second (and `third`) material glued inside one **block**: `{ "interfaceFraction": 0.4, "material": ..., "fracture": {...}, "bond": {...}, "third": { "interfaceFraction": 0.7, ... } }`. See "Layered example". | blocks only (not `round`, `enclosure` or `outline`); no `notch` |
| `gasPocket` | a sealed gas cavity in one hole of an `outline` body, optionally with a charge | See "Gas pockets and charges" below. Unknown keys inside it are errors in the validator. |
| `charge` | this body **is** a charge: it is made of one of the five fills and burns away into gas | See "A charge body" below. Unknown keys inside it are errors. |
| `id` | optional UUID or readable text used as an alias | generated |

At least one body must not be a `fixed` support.

## Materials: three ways

```json
"material": "aluminum-6061-t6"
"material": { "profile": "structural-steel-a36", "elasticOnly": true }
"material": { "young": 3e9, "density": 1200, "poisson": 0.35 }
```

- A library material is named by its **profile id** (lower-case, hyphenated); the reader also accepts the profile's display name, case-insensitive. An unknown name is an error that lists every available id, so one failed open tells you the full list.
- The full list of ids, with each material's stiffness, density and the app's starting crack numbers, is [`SCENE_AI_MATERIALS.md`](SCENE_AI_MATERIALS.md) (kept equal to the Library by a CI check; `ImpactCheck --list-materials` prints the same live). Common ones: `structural-steel-a36`, `steel-4340-hardened`, `steel-very-hard-500`, `aluminum-6061-t6`, `aluminum-5083-h131`, `copper-c11000-annealed`, `tungsten-heavy-alloy-93`, `concrete-normal`, `soda-lime-glass`, `acrylic-pmma`, `natural-rubber`, `aramid-fibre`, `polyethylene-fibre-uhmwpe`. A misspelled id is an error that lists the real ones.
- Ice, water and other materials that are not in the Library: use a custom material (`young`, `density`, `poisson`) and say in `description` that the numbers are typical values you chose.
- A named profile on a **body** brings its plasticity unless `"elasticOnly": true`. A profile on a **bonded layer** is elastic unless `"elasticOnly": false`.
- Do not write both a profile with plasticity and a separate `plasticity` key (error).
- Custom material ranges: Young's modulus 0.5 MPa to 1200 GPa (`young`, Pa), density 100 to 25000 kg/m³, Poisson -0.9 to 0.48 (ranges per SCENE_FORMAT.md; the numeric constants are in `Material.assemblyYoungRange` etc., which I did not open). A custom `provenance` key is also accepted.
- Custom plasticity: `{ "response": "Elastoplastic", "yieldFraction": 0.02, "hardeningFraction": 0.3 }` or a `table` `{ "points": [[strain, stressPa], ...] }`. `response` also accepts `Elastic` (any letter case) and the aliases `plastic` and `j2`; table points may be `{ "strain": s, "stress": Pa }` objects. `fracture` also accepts an optional `energySource` note `{ status, citation, url, caution }` (free text, for sourced real-unit numbers).
- A material saved in the user's own Material Library cannot be named in a file.
- Fixed supports are rigid; use `"elasticOnly": true` for steel supports.

## Cracking

- A body cracks only if the file gives it a `fracture` setting. The app turns cracking on for every new body, so a scene drawn in the app cracks by default and a scene from a file does **not**: leave `fracture` out and the body stays in one piece however hard it is hit. `ImpactCheck --validate-scene` prints a note for every body that could crack but has no `fracture`.
- **Library material:** use the real-unit form with the app's starting numbers from [`SCENE_AI_MATERIALS.md`](SCENE_AI_MATERIALS.md), for example `"fracture": { "strength": 3.1e8, "energy": 10880 }` for 6061-T6. The fraction form (`strengthFraction`) is rejected with a library material. **Custom material:** `"fracture": {}` takes the illustrative values (strength 3% of stiffness, energy 7 J/m²), or give `strengthFraction` and `energy`.
- **Cannot crack:** `round` bodies, `fixed` supports, and a layered block that also has a `notch`. A `meshPattern` is for blocks, not outlines.
- **Mesh size matters.** A crack needs triangles smaller than the material's crack zone (`E × energy ÷ strength²`: about 0.2 mm for acrylic, about 8 mm for 6061 aluminium). The validator prints a note when the mesh is too coarse; a coarse mesh does not stop the file opening, it makes cracks start late, stop early or not at all, without saying so in the run. Where the validator says cracking is not resolved, say so in the scene's `description`.
- **Metal tearing** is separate: `heatSoftening` and `ductileTearing` (both `true`) let ductile metals tear, and `damageSoftening` (on unless you write `false`) makes torn metal lose strength. Metals need no `fracture` for that.

## Hollow bodies and held edges

- **Hollow box:** `"shape": "enclosure"` with `size` (the outside size) and `wall` (thickness, m; 0.005 up to 0.4 x the smaller side). The walls grow inward and are all one thickness. See [`hollow-box-drop.json`](scene-ai-examples/hollow-box-drop.json). An enclosure cannot hold a gas pocket; for that, draw the walls as an `outline` with a hole (below).
- **Several held edges:** `support` names one clamped edge and `extraClamps` lists more (`"support": "clampLeft", "extraClamps": ["clampRight"]` is a bar held at both ends). `support` must be a clamp, not `fixed`, when `extraClamps` is used. Round bodies cannot be clamped. See [`clamped-beam-weight-drop.json`](scene-ai-examples/clamped-beam-weight-drop.json).

## Gas pockets and charges

A gas pocket is one **hole** of an `outline` body, treated as a sealed cavity of gas (air by default). Draw the body as an `outline` whose `holes` list has the cavity; `hole` (default 0) says which one. Without a `release` it is a gas spring (squeezing the walls raises the pressure). With a `release` it holds a **charge** that, once triggered, adds energy and gas over a short time and pushes the walls. Everything is in 2-D plane strain. See [`charge-splits-ice-block-gas-everywhere.json`](scene-ai-examples/charge-splits-ice-block-gas-everywhere.json) and `showcases/`.

```json
"gasPocket": {
  "release": { "trigger": "time", "triggerValue": 0, "fill": "fast-charge", "fillFraction": 0.01 },
  "flow": { "allBodies": true }
}
```

| Key | Meaning |
|---|---|
| `hole` | which hole of the outline is the cavity, from 0 |
| `pressure`, `temperature` | starting absolute pressure (Pa, default 101325) and gas temperature (K, default 293.15) |
| `release.fill` | the charge: one of the five neutral categories below. **Write only these.** No product, brand or weapon names, in the file or in `description`. |
| `release.fillFraction` | share of the cavity area packed with the charge, above 0 up to 1; the rest stays air |
| `release.trigger`, `release.triggerValue` | `time` (seconds from the start; 0 = at the start), `wallStress` (Pa in the wall next to the cavity), `temperature` (K, gas or wall), `shock` (a hard hit: Pa of pressure in the wall) or `neighbor` (metres to another charge that has gone off; needs a second pocket). Leave `triggerValue` out for the category's typical value. The heat and hard-hit values are typical, unchecked numbers, not measured sensitivities. |
| `release.duration`, `energyPerKilogram`, `fillDensity`, `gasPerKilogram`, `gasShare` | knobs that default from the category; leave them out unless asked |
| `flow` | an object (even `{}`) switches on the **flowing-gas model**: gas moves on a grid, pressure waves cross the cavity, and gas escapes through cracks. Experimental. Without it the cavity has one uniform pressure. |
| `flow.allBodies` | `true` = **gas reaches every body** in the scene: every wall is pushed by the gas next to it and a body standing in the gas is pushed. Without it the gas sees only the body that holds the cavity. Experimental; set it together with `flow`. |

Charge categories (typical, rounded values; none is a measured value for a named product):

| `fill` | what it stands for | typical release time |
|---|---|---|
| `fast-charge` | fast high-pressure pulse | 20 µs |
| `slow-propellant` | sustained gas push | 0.5 ms |
| `thermite-type` | high heat, almost no gas | 1 ms |
| `battery-pack` | thermal-runaway cell pack | 2 ms |
| `gas-generator` | rapid gas inflator | 2 ms |

Rules and traps:

- `fillFraction` is a share of the **hole's area**, so a 4 mm hole at 1% holds very little charge; raise it (the tank showcase uses 6%) when the walls should give. Pressure only builds if the walls hold it for a while.
- A misspelled key inside `gasPocket` is silently dropped by the app (the rest of the file is checked strictly). `ImpactCheck --validate-scene` checks them and rejects the file with a "did you mean" hint, so use it.
- A pocket needs a body with an `outline`; a `fixed` support cannot hold one; do not write `meshPattern` on an outline's `fracture`.
- Leave out `ventTime`, `ventModel`, `dischargeCoefficient`, `molarMass`, `crackLoading` and `gamma` unless asked: they belong to the older uniform-gas model and do nothing once `flow` is on.
- The charge is an **illustrative cause with real energy accounting**: the energy and gas numbers are typical values per category and the release is a steady burn, not a detonation-wave model. Say in `description` that the numbers are typical values you chose and that the flowing gas is not checked against experiments. Scenes must be engineering jobs (breaking ice, bursting a test vessel, an actuator, venting a cell pack); name them by the job.
- Older materials-sheet ids (two showcase files carry one) still open, but new scenes use only the five categories.

### A charge body (`charge`)

A body with a `charge` is a charge made of one of the five fills (the same names as `release.fill`). Once set off, the body itself burns away and its gas spreads around the bodies. Give it an `outline` (or a block) the size of the charge; its `material` is used only by the app's own runs, see below.

```json
{ "name": "Buried charge", "shape": "outline", "center": [0, 0],
  "outline": { "outer": [[-0.0015, -0.0015], [0.0015, -0.0015], [0.0015, 0.0015], [-0.0015, 0.0015]], "meshSize": 0.0005 },
  "material": { "young": 5e9, "density": 1600, "poisson": 0.3 },
  "charge": { "fill": "slow-propellant", "trigger": "time", "triggerValue": 0 } }
```

| Key | Meaning |
|---|---|
| `charge.fill` | one of `fast-charge`, `slow-propellant`, `thermite-type`, `battery-pack`, `gas-generator`. **Write only these.** |
| `charge.trigger`, `charge.triggerValue` | what sets it off: `time` (seconds; 0 = at the start), `shock` (a hard hit, Pa), `temperature` (heat, K) or `neighbor` (a nearby charge, metres). Leave `triggerValue` out for the category's typical value. `wallStress` is for cavity fills only. |
| `charge.frontSpeed` | how fast the burning front moves, m/s. Leave it out for the category's typical value: 4,000 m/s for `fast-charge` (a large charge's speed: it sits between the widest measured charge, 3.68 km/s at 154 mm across, and the calculated ideal speed of 4.78 to 4.94 km/s in Bohanek et al., Energies 16 (2023) 1744, a civilian mining-engineering study, https://doi.org/10.3390/en16041744. Real small charges run slower, and narrow ones, below about 63 to 75 mm across, may not keep up a steady front at all; the app uses the one speed whatever the size), 10, 5, 2.5 and 2.5 m/s for the other four (illustrative, sped up: real surface burn rates are millimetres to centimetres per second). It does not depend on the burn time or the charge's size. |
| `charge.sweepDirection` | `fast-charge` only: `[x, y]`, which way the front sweeps across the body (body frame). Default `[1, 0]`, from the body's lowest-x point. The other fills burn inward from every exposed edge. |

Rules and traps for a charge body:

- Keep a gap between a charge and every other body (the gas fills it); for a **buried** charge draw a hole in the host body a little larger than the charge and put the charge in it. See [`buried-charge-splits-ice-block.json`](scene-ai-examples/buried-charge-splits-ice-block.json).
- Do not put a `gasPocket` on a charge body, and do not make it a `fixed` support.
- Once set off, a charge body burns away in the app's own run: its gas flows around and pushes every body, and those bodies crack, bend and touch as usual. The charge itself never cracks and stops touching other bodies once set off. The `temperature` trigger reacts to hot gas reaching the charge only. The slice is per metre of depth and sealed out of plane (gas cannot leave through the front and back faces), and the gas is ideal: treat results as qualitative. Bodies that crack into many pieces make runs slow; keep scenes small and short (tens of microseconds to 0.1 ms).

## Connections and gauges

```json
"connections": [{ "first": "A", "second": "B", "kind": "spring", "stiffness": 20000, "preload": 0.004 }],
"gauges": [{ "name": "Rear", "body": "Plate", "location": [-0.9, 0], "usesBodyFractions": true }]
```

Connection keys: `id, first, second, firstAnchor, secondAnchor, kind (spring | breakable), stiffness, criticalExtension, span, preload`. `first` and `second` are body names. Defaults: anchors `[1,0]` and `[-1,0]` (fractions of half-size), stiffness 12000, criticalExtension 0.006. Ranges per SCENE_FORMAT.md: stiffness 500 to 250000, criticalExtension 0.0005 to 0.04, span 0 to 1.9, preload -0.05 to 0.05 m (springs only). Gauge `location` must lie inside the body. With `usesBodyFractions: true` it is `[x, y]` as fractions of the body's half-width and half-height, each -1 to 1, measured from the body's centre in the body's own unrotated frame (so `[-1, 0]` is the middle of the left edge). Without it, it is metres from the centre in that same frame (not world coordinates).

`span` is how much of the touching edge a link is spread along (0 = one point, up to 1.9); a link with `span` becomes several strands. `preload` is the spring's starting stretch in metres: positive starts it stretched (pulls the bodies together), negative starts it compressed. A body's `center` defaults to `[0, 0]`. `ductileTearing` works without any `fracture` setting on the body (it needs `heatSoftening`, not `fracture`).

## Minimal working example

```json
{
  "parts": [
    { "name": "Target",  "size": [0.10, 0.03] },
    { "name": "Striker", "size": [0.03, 0.03], "center": [0.07, 0], "velocity": [-5, 0] }
  ]
}
```

(Target right edge at 0.05 m, striker left edge at 0.055 m: 5 mm clearance.)

## Realistic example: steel ball on an aluminium plate

```json
{
  "duration": 0.001,
  "meshResolution": "fine",
  "parts": [
    { "name": "Plate", "size": [0.11, 0.025], "material": "aluminum-6061-t6" },
    { "name": "Ball", "shape": "round", "size": [0.03, 0.03],
      "center": [0.072, 0], "velocity": [-40, 0],
      "material": { "profile": "structural-steel-a36", "elasticOnly": true } }
  ],
  "monitor": "Plate"
}
```

This is the example in the in-app guide. Speed and mesh fineness drive run time: a stiff metal body in a long scene can take minutes.

## Layered example

A layered body is **one block** with up to **three** layers (the body's own `material`, then `bondedLayer`, then `bondedLayer.third`). Layers are stacked along the block's **width, `size[0]` (local x), starting at the left edge**: `size[0]` is the total thickness of the stack and `size[1]` is the length of each layer. A striker coming from the left meets the first layer (the body's own `material`) first. To stack layers vertically instead, write `size` as `[total stack thickness, length of each layer]` and add `"angle": 90`: rotating counter-clockwise turns the left layer into the bottom layer (not run through the solver): `interfaceFraction` is where each layer ends as a fraction of the width. Each fraction must be 0.10 to 0.90, and `third` must be at least 0.10 beyond the first fraction.

```json
{
  "duration": 0.0004,
  "meshResolution": "fine",
  "parts": [
    { "name": "Layered panel", "size": [0.2, 0.04], "center": [0, 0],
      "material": { "young": 3e9, "density": 1200, "poisson": 0.35 },
      "bondedLayer": {
        "interfaceFraction": 0.4,
        "material": "aluminum-6061-t6",
        "third": { "interfaceFraction": 0.7, "material": "structural-steel-a36" }
      } },
    { "name": "Striker", "size": [0.04, 0.04], "center": [-0.1205, 0], "velocity": [10, 0],
      "material": { "young": 3e9, "density": 1200, "poisson": 0.35 } }
  ],
  "monitor": "Layered panel"
}
```

This follows `docs/scene-examples/layered-panel.json` (gauges dropped). Layers can also carry `plasticity`, `fracture` and `bond`. **`bond`** is the glue between a layer and the layer before it. It takes the same keys as `fracture` (`strength` in Pa with `energy` in J/m², or `strengthFraction` with `energy`; not both strength forms). Leave `bond` out and that interface never fails; the app's starting bond is half the strength and half the energy of the weaker neighbour, so write that, or a weaker value to make the layers peel apart. A bond is real only if the body itself also has a `fracture` setting (without it nothing in the body cracks or peels); layer fracture and bond need `fracture` switched on for the body, and a layered block cannot have a `notch`. See `docs/layered-examples/` for sourced real-unit examples. A layer `fracture` on a layer with a library/provenance material must use the real-unit form (`strength` in Pa).

**Repeat Body.** The app's Repeat Body tool copies one body N times in a row with a chosen gap and can swap every second copy to another material (copies are named "Plate 2", "Plate 3", ...). A file has no repeat setting: it simply lists the bodies, so write each copy out (or run `generate_layers.py`). The copies are separate bodies, they count towards the 64-body limit, and the gap between them must stay at least 0.5 mm.

**Alternating thin layers (more than three):** one body holds at most three layers, so a longer stack is built from **separate bodies** placed side by side with a clearance of at least about 0.5 mm. They touch by contact only; they are **not bonded**, so say "stacked plates", not "laminate". The format allows **64 bodies in total** (including the striker), so "100 layers" is not possible as separate bodies: use at most 63, or put three bonded layers in each of several bodies. [`scene-ai-examples/alternating-layers-24.json`](scene-ai-examples/alternating-layers-24.json) is 24 layers, and `python3 scene-ai-examples/generate_layers.py 40 100 > layers.json` writes any count up to 63 (add `--cracking` to give every layer its `fracture`; [`alternating-layers-12-cracking.json`](scene-ai-examples/alternating-layers-12-cracking.json) is an example). Bodies under 25 mm get a note about small elements and long run times; thin layers are slow, so the validator's run-time estimate matters here. Only the validator-level opening of these files has been checked, not a solver run.

## Mesh levels and element size

`meshResolution` (or a body's `refinement`) is a level n: `standard` = 1, `fine` = 2, `extraFine` = 3, then `x4` to `x7` (or the integers 1 to 7). Approximate triangle edge length (the app's own figures, rounded):

| Level | Block / round / hollow box (9 mm ÷ n) | Outline body without `meshSize` (12 mm ÷ n) |
|---|---|---|
| standard (1) | 9 mm | 12 mm |
| fine (2) | 4.5 mm | 6 mm |
| extraFine (3) | 3 mm | 4 mm |
| x4 | 2.25 mm | 3 mm |
| x5 | 1.8 mm | 2.4 mm |
| x6 | 1.5 mm | 2 mm |
| x7 | 1.3 mm | 1.7 mm |

- A body is always at least 3 cells across; a body thinner than about 3 elements gets smaller triangles than the table, which slows the run (the validator says so). A hollow box has 2n element layers across its wall.
- An outline's `meshSize` overrides the table for that body.
- **To judge whether cracking is resolved**, compare the triangle edge with the material's crack zone `E × energy ÷ strength²` (E in Pa, energy in J/m², strength in Pa; use the numbers in `SCENE_AI_MATERIALS.md`). Alumina (370 GPa, 52 J/m², 2.6e8 Pa) gives 0.28 mm, so even `x7` (1.3 mm) is about 5 times too coarse; 6061 aluminium gives about 8 mm, which `fine` already resolves. If the triangle is bigger than the crack zone the validator prints "cracking is not resolved": the file still opens, but cracks may start late, stop early or not appear. Say so in `description` rather than raising the mesh blindly: finer meshes cost much more (more elements and a shorter time step), so read the validator's run-time estimate first.

## Building complicated things: what a file can and cannot do

- **One material per body.** An outline body, a block, a hollow box or a round body has one material. The only way to put several materials in one body is `bondedLayer` (at most three layers, along one axis of a block).
- **Bonded versus touching.** Layers inside one `bondedLayer` body are bonded (and can peel apart through `bond`). Separate bodies are never bonded: they touch by contact and friction only, however close they sit. So a coating, a core inside a shell or a plate glued on another plate is either a `bondedLayer` (flat layers on a block) or separate bodies that touch (call them "touching", not "bonded"). A continuous coating all the way round a core cannot be bonded in a file.
- **A body inside a hole.** A body may sit in a hole of an outline body (a scene with a 20 mm block in a 20 mm square hole opens). Keep the usual 0.5 mm clearance from the hole's wall; contact inside holes has only been opened, not checked in a solver run. Nested several deep works the same way, one body per hole.
- **Curves and concave shapes.** Write a curve as many short segments. Concave outlines and several holes are fine ([`perforated-plate-multi-hole.json`](scene-ai-examples/perforated-plate-multi-hole.json)); sharp inward corners are flagged by the validator because stress there rises as the mesh is refined. The start-up overlap check is not a simple bounding-box test (a block that exactly fits a hole was accepted), so do not rely on it: leave 0.5 mm yourself.
- **Gas.** One `gasPocket` per body, in one chosen `hole`. Other holes of the same body stay empty and open to nothing. Several cavities need several bodies, each with its own pocket (a `neighbor` trigger links charges between bodies). Flowing gas (`flow`) is experimental.
- **Opening versus checking.** The app rejects unknown keys everywhere except inside `gasPocket`, where it silently drops them. `ImpactCheck --validate-scene` checks both. If you cannot run it, spell gas keys exactly as in the table above.

## How long runs take (rule of thumb)

Nobody knows exactly until it runs, and that is part of the point. Use these as a plan, not a promise. Any estimate here, and the one `ImpactCheck --validate-scene` prints, can be **2 times off either way, and for scenes with gas it can be 5 to 15 times too low**.

| Size of scene | What it looks like | Typical wall-clock |
|---|---|---|
| Small | 1 to 3 bodies, standard or fine mesh, up to 0.5 ms, contact and bending, maybe heating or tearing | a few seconds to 2 minutes |
| Typical | 2 to 10 bodies, fine to x4 mesh, cracking on, 0.3 to 1 ms | 1 to 10 minutes |
| Large | 40 or more bodies, or a gas charge or pressurised tank, or cracking at a mesh near the crack zone | 5 to 20 minutes |
| Extreme | flowing gas with cracking at a fine mesh, x6 or x7 mesh, several ms of gas burn, more than 40 thin bodies at a fine mesh | tens of minutes to hours |

How resizing changes it:
- **Mesh:** halving the triangle size means about 4 times the triangles and about 2 times the steps, so **about 8 times slower** in a plain contact scene. One cracking and flowing-gas run got 5.5 times slower with triangles only 1.4 times smaller, so refine in small steps and read the new estimate.
- **Simulated time:** doubling `duration` doubles the time.
- **Bodies:** every pair of bodies is checked for touching, so doubling the bodies costs more than double. Thin bodies get smaller triangles than the mesh level, which costs more again.
- **Gas, cracking:** each adds cost on top; gas scenes also stop early more often, with a message, which is the safe outcome.
- **Fast is possible:** a 2-body metal impact can finish in seconds, so start small and enlarge.

Measured anchors from the app's own example scenes (cloud Linux runner; a Mac may be faster or slower; no element counts were recorded):

| Scene | Bodies | Mesh | Simulated time | Physics switched on | Validator estimate | Measured |
|---|---|---|---|---|---|---|
| 40 thin plates hit at 300 m/s (`showcases/alternating-aluminium-rubber-40-plates`) | 41 | standard (thin plates get finer triangles) | 0.3 ms | contact only | 2 to 6 min | about 6 min |
| Notched concrete drop (`showcases/notched-concrete-drop-on-wear-plate`) | 2 | x4 | 0.4 ms | cracking | 46 s to 3 min | about 2 min |
| Ice sheet split by a charge (`showcases/ice-sheet-split-over-water`) | 2 | fine | 0.5 ms | cracking, uniform gas | 30 s to 2 min | about 15 min |
| Sealed tank, slow-burn fill (`showcases/sealed-tank-slow-burn-fill`) | 1 | x4 | 2.6 ms | tearing, uniform gas | 4 to 17 min | about 11 min |
| Granite block on flowing gas, 300 µs (an app example, not a kit file) | 1 | 2.8 mm triangles | 0.3 ms | cracking, flowing gas | not printed | about 3.5 min; about 19 min at 2 mm triangles |
| Copper plate hit at 400 m/s (`showcases/copper-plate-off-centre-400ms`) | 2 | fine | 0.3 ms | heating, tearing | about 4 s | quick (not timed) |

## What a gauge reads

A gauge is a point inside one body, placed with `location` (and `usesBodyFractions`). It is anchored to the material element that contains the point, so it **moves with the material as the body deforms** (it is not a fixed spot in space). At every output time it reports, for that element and point:

| Quantity | Meaning |
|---|---|
| position | where the point is now (m) |
| velocity | its velocity (m/s) |
| strain | a strain measure of the element it sits in |
| pressure | the element's pressure (mean stress, Pa; sign convention as the app shows it) |
| equivalent stress | von Mises stress of the element (Pa) |
| plastic strain | permanent strain so far, for bodies that bend for good (0 for springs-back materials) |
| damage | how far the element has cracked, 0 to 1 |

Not reported by a gauge: temperature (the heat colour view shows it for the whole body), gas pressure, force. Because the gauge stays with its element, a gauge in a body that cracks keeps following whichever piece that element ends up in; this is how the code is built, but it has not been tested through a break-up, so do not rely on it for a quantity that matters. Up to 8 gauges per scene. A scene with no gauge still shows motion, stress and heat fields in the app.

## Common mistakes

- Expecting a body to crack without a `fracture` setting (the app does that for new bodies; files do not), or putting `fracture` on a round body or a fixed support.
- A misspelled key inside `gasPocket` (silently dropped by the app, caught by the validator), or a charge named by a product name instead of one of the five categories.

- Putting a key the reader does not know (for example `radius`, `position`, `width`, `E`): `radius`/`diameter` mean use `size`; `position` means use `center`; `rotation` means `angle`; `youngsModulus`/`E` mean `material.young`.
- Missing `name` ("every body needs a name") or missing `size`.
- Duplicate body names (references become ambiguous), or a reference to a name that does not exist.
- Units in mm or GPa instead of metres and pascals.
- Bodies overlapping at the start.
- Writing `fixed`, `pinned`, `constraints` as body keys: use `"support"`.
- `strength` and `strengthFraction` together; `strength` without `energy`.
- `fracture` or `plasticity` on a `fixed` support, or `fracture` on a block that also has a `notch` with layers.
- `relativeTo` equal to the monitored body.
- Trailing commas, comments, or a top level that is an array.

## Not supported (rejected with an error)

Pinned points and partial constraints; applied loads, forces or pressure (only `gravity`); `restLength`/`pretension` (use `preload`); friction as `mu`/`frictionCoefficient` (use `friction`); `restitution`; `angularVelocity`/`spin`; `temperature`/`strainRate`; `timestep`/`dt`; `mass`; metal failure (`failureStrain`); `yieldStress` (use a profile or plasticity table). The in-app guide also says fracture on a metal profile uses the illustrative or real-unit forms above; SCENE_FORMAT.md says metal fracture is illustrative and calibrated for no real metal.

## Errors you will see

All problems are listed together as `path: message`, for example `parts[1] "Ball".velocty: unknown setting; did you mean "velocity"?`, `parts[0].size: give the body's size [width, height] in metres`, `...: unknown material profile "x". Available: ...`, and `The file is not valid JSON: ...`. Out-of-range values read like `Plate: width is 0.1 mm; allowed 0.5 mm to 1e+04 mm.`

## Checking a file

First `ImpactCheck --validate-scene scene.json` (seconds, no solver run). Then `ImpactCheck run scene.json --out <dir> --timeout N` (headless), or open it in the app. A file that opens is not a validated experiment: results are numerical and, apart from checks in `ImpactCheck`, only plausible.
