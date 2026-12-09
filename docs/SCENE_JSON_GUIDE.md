# Writing an Impact Lab scene JSON (guide for AI assistants)

Short version of [`SCENE_FORMAT.md`](SCENE_FORMAT.md), written so another AI (for example ChatGPT, Gemini or Hydrogen) can produce a file the app opens. Checked by reading `Sources/ImpactPhysics/SceneDocument.swift` (the reader), `AssemblyScene.swift`, `SettingIssues.swift` and the in-app guide `SceneFormatGuide.swift`. Where the code and `SCENE_FORMAT.md` disagreed, this guide follows the code (the speed limit was one: it is **1000 m/s**, with notes above 150 and 300; SCENE_FORMAT.md is now corrected).

Tools for AI-written scenes:

- **Paste-ready prompt:** [`AI_SCENE_PROMPT.md`](AI_SCENE_PROMPT.md).
- **JSON Schema:** [`impact-lab-scene.schema.json`](impact-lab-scene.schema.json). It checks shape, key names and ranges. It cannot check overlap at the start, unique names or name references; the validator below does.
- **Validator:** `ImpactCheck --validate-scene file.json [more.json] [--json]` opens the file exactly as the app does (without running the solver) and says in plain words what is wrong, or "GOOD" with the app's own notes and a rough run time. `ImpactCheck --list-materials` prints every material id the file may use.
- **Examples:** [`scene-ai-examples/`](scene-ai-examples/) (alternating layers, spaced plates, a three-layer bar with gauges, a rubber ball drop) plus `generate_layers.py` for any number of layers.

What was and was not run: the schema was checked in Python against every existing example file (all valid ones pass, `invalid-example.json` fails). The validator and the four new example files are checked by CI (`validate-scenes`), which opens them the way the app does; **none of the four new examples has been run through the solver**, so their physical behaviour is unchecked. What the solver computes, and what is illustrative, is a separate question this file does not answer.

## Rules to give the AI

1. Output one JSON object only (no comments, no trailing commas, no markdown inside the file).
2. Use only the settings listed below. **Unknown or misspelled keys are errors, not ignored.**
3. SI units: metres, seconds, m/s, pascals, kg/m³. Angles in degrees. x points right, y up. 2-D plane strain.
4. Leave out anything you do not need. Omitted settings take workshop defaults.
5. Every body needs a unique `name` and a `size` (outline bodies may omit `size`).
6. Bodies must start apart: leave a clearance of at least 0.5 mm. Overlapping or touching bodies still open, but Calculate stays disabled.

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
| `wall` | enclosure wall thickness, m | 0.005 m up to 0.4 x the body's smaller side (the schema only checks the 0.005 floor and a 4 m ceiling) |
| `material` | see below | soft elastic (E 1 MPa, 1000 kg/m³, nu 0) |
| `plasticity` | custom materials only | see below |
| `fracture` | `{ "strengthFraction": 0.03, "energy": 7 }` or `{ "strength": Pa, "energy": J/m² }` (not both strength forms; `energy` required with `strength`); optional `meshPattern` `aligned`/`staggered` | fraction 0.005 to 0.08, energy 0.5 to 50 (fraction form); strength 1e4 to 4e9 Pa, energy 0.5 to 1e6 (real-unit form) |
| `refinement` | this body's mesh level, same values as `meshResolution` | scene mesh |
| `notch` | `{ "centerFraction", "widthFraction", "depthFraction" }` (defaults 0, 0.2, 0.2); not with `bondedLayer` | |
| `support` | `fixed` (rigid bench, never moves, ignores gravity, cannot have fracture or plasticity), `clampLeft`, `clampRight`, `clampBottom`, `clampTop` (aliases like `bench`, `ground` exist) | |
| `extraClamps` | list of more held edges (`clampLeft`, `clampRight`, `clampBottom`, `clampTop`) beside `support`; `support` must be a clamp, not `fixed` | none |
| `friction` | 0 to 2 | typical value for the material pair |
| `grip` | `{ "edge": "left/right/bottom/top", "velocity": [vx, vy], "ramp": s }`, all three required | speed at most 10 m/s, ramp 1e-7 to 10 s; not on a fixed support |
| `outline` | `{ "outer": [[x,y],...], "holes": [...], "meshSize": m }` | `outer` required; >= 3 points; see SCENE_FORMAT.md |
| `gasPocket` | passed through as written | Not covered here; do not write it (copy it from an app-saved scene if needed). |
| `id` | optional UUID or readable text used as an alias | generated |

At least one body must not be a `fixed` support.

## Materials: three ways

```json
"material": "aluminum-6061-t6"
"material": { "profile": "structural-steel-a36", "elasticOnly": true }
"material": { "young": 3e9, "density": 1200, "poisson": 0.35 }
```

- A library material is named by its **profile id** (lower-case, hyphenated); the reader also accepts the profile's display name, case-insensitive. An unknown name is an error that lists every available id, so one failed open tells you the full list.
- Ids (listed from `MaterialLibraryProfiles.swift`; run `ImpactCheck --list-materials` for the live list with numbers): `structural-steel-a36`, `stainless-304-annealed`, `aluminum-6061-t6`, `copper-c11000-annealed`, `acrylic-pmma`, `alumina-995`, `aluminum-5052-h32`, `aluminum-5083-h131`, `aluminum-7075-t6`, `aramid-fibre`, `boron-carbide-hot-pressed`, `borosilicate-glass`, `brass-c26000-annealed`, `carbon-fibre-epoxy-fabric`, `concrete-normal`, `ductile-iron-65-45-12`, `epoxy-bulk`, `fibreglass-g10`, `grey-iron-class30`, `hdpe`, `lead-pure`, `magnesium-az31b-h24`, `natural-rubber`, `nickel-superalloy-718`, `oak-along-grain`, `polycarbonate`, `polyethylene-fibre-uhmwpe`, `pvb-interlayer`, `sapphire-alumina-crystal`, `silicon-carbide-sintered`, `soda-lime-glass`, `soda-lime-glass-tempered`, `steel-1045-hot-rolled`, `steel-4340-hardened`, `steel-very-hard-500`, `titanium-grade2-annealed`, `titanium-ti6al4v-annealed`, `tungsten-heavy-alloy-93`, `zirconia-3y-tzp`. A misspelled id is an error that lists the real ones.
- A named profile on a **body** brings its plasticity unless `"elasticOnly": true`. A profile on a **bonded layer** is elastic unless `"elasticOnly": false`.
- Do not write both a profile with plasticity and a separate `plasticity` key (error).
- Custom material ranges: Young's modulus 0.5 MPa to 1200 GPa (`young`, Pa), density 100 to 25000 kg/m³, Poisson -0.9 to 0.48 (ranges per SCENE_FORMAT.md; the numeric constants are in `Material.assemblyYoungRange` etc., which I did not open). A custom `provenance` key is also accepted.
- Custom plasticity: `{ "response": "Elastoplastic", "yieldFraction": 0.02, "hardeningFraction": 0.3 }` or a `table` `{ "points": [[strain, stressPa], ...] }`. `response` also accepts `Elastic` (any letter case) and the aliases `plastic` and `j2`; table points may be `{ "strain": s, "stress": Pa }` objects. `fracture` also accepts an optional `energySource` note `{ status, citation, url, caution }` (free text, for sourced real-unit numbers).
- A material saved in the user's own Material Library cannot be named in a file.
- Fixed supports are rigid; use `"elasticOnly": true` for steel supports.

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

A layered body is **one block** with up to **three** layers (the body's own `material`, then `bondedLayer`, then `bondedLayer.third`). Layers are stacked along the block's **width (local x), starting at the left edge**. To stack layers vertically, write `size` as `[length along the layers, thickness]` and add `"angle": 90`: rotating counter-clockwise turns the left layer into the bottom layer (not run through the solver): `interfaceFraction` is where each layer ends as a fraction of the width. Each fraction must be 0.10 to 0.90, and `third` must be at least 0.10 beyond the first fraction.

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

This follows `docs/scene-examples/layered-panel.json` (gauges dropped). Layers can also carry `plasticity`, `fracture` and `bond` (a weaker interface to the previous layer); layer fracture and bond need `fracture` switched on for the body, and a layered block cannot have a `notch`. See `docs/layered-examples/` for sourced real-unit examples. A layer `fracture` on a layer with a library/provenance material must use the real-unit form (`strength` in Pa).

**Alternating thin layers (more than three):** one body holds at most three layers, so a longer stack is built from **separate bodies** placed side by side with a clearance of at least about 0.5 mm. They touch by contact only; they are **not bonded**, so say "stacked plates", not "laminate". The format allows **64 bodies in total** (including the striker), so "100 layers" is not possible as separate bodies: use at most 63, or put three bonded layers in each of several bodies. [`scene-ai-examples/alternating-layers-24.json`](scene-ai-examples/alternating-layers-24.json) is 24 layers, and `python3 scene-ai-examples/generate_layers.py 40 100 > layers.json` writes any count up to 63. Bodies under 25 mm get a note about small elements and long run times; thin layers are slow, so the validator's run-time estimate matters here. Only the validator-level opening of these files has been checked, not a solver run.

## Common mistakes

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
