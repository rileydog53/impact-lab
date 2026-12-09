# Run history (run log)

Every calculation appends one line to a plain file Joseph owns:

`~/Documents/Impact Lab/Run history/run-log.jsonl` (JSON lines: one run per line, opens in any text editor)

and refreshes a readable summary next to it, `run-log-summary.txt`. In the app: Help > Show Run History in Finder, or
Help > Open Run History Summary. Local only; nothing is sent anywhere.

Each record: scene name, start time (UTC), build label, mesh level, bodies, triangles, time step, simulated time
reached and the run length set, wall-clock seconds, steps, how it ended (`finished`, `cancelled`, `energy-stop`,
`stopped`, `timeout`), which physics was on (`cracking`, `heating`, `tearing`, `gas-pocket`, `gas-flow`, `charges`),
wall seconds per phase (`forces`, `contact`, `fracture`, `gas`, `heating`, `integration`, `checks`, `drawing_saving`),
the phase that took longest (`rateLimiting`), the slowest single step (ms, and the simulated time it happened at), CPU
count and OS. `source` tells who started it: `app` (a run in the app), `impactcheck-run`, `impactcheck-profile`.

- Measured, not estimated: the phase times are the solver's own step timers (the same ones the Compute Details
  popover uses). The slowest step runs from the start of a step to its commit and leaves out drawing and saving.
- Cancelled or stopped runs are logged with what they reached. A run continued after a pause logs only the new
  stretch (`resumed: true`), so totals are not counted twice. A run lost to the app quitting or crashing mid-run is not
  logged (nothing runs at that moment to write it).
- Reporting only: the timers were already on in the app; nothing in the solver reads the log, so results are
  unchanged. `ImpactCheck --run-log-check` runs a scene with and without timers and requires identical results.
- ImpactCheck logs to the same file on a person's own machine, silent on CI runners. `IMPACT_LAB_RUN_LOG=off` turns
  logging off, `IMPACT_LAB_RUN_LOG=/some/file.jsonl` moves the file.
- Summary from a terminal: `ImpactCheck --run-log-summary [file]`.
