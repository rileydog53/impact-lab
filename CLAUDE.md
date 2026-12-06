# Impact Lab, agent instructions

## Local build and disk policy (Joseph, 2026-11-25)

The Mac has 16 GB of RAM and a small disk. Build clutter nearly ended the project once, so:

- Prefer cloud CI (GitHub Actions on the PR) over local builds. Build locally only for app smoke tests or when CI cannot answer the question.
- One shared local build location: the main checkout's `.build`. Always build with `scripts/build.sh` (wraps `swift build/test/run --scratch-path <main>/.build` with a lock so concurrent tasks do not corrupt it). Never run a bare `swift build` inside a worktree, and never create `.build-*` copies.
- Worktrees hold source only. Remove a worktree (`git worktree remove`) as soon as its branch is pushed.
- If an isolated build is truly needed, use `ISOLATED=1 scripts/build.sh ...`; it builds in a temp dir that is deleted on exit, including after a failure. Say in your report why it was needed.
- No review clones, test copies or extra `.app` bundles. Keep one current app build. Delete scratch/temp output before ending the task.

## M1 builder (Joseph, 2026-12-06)

A second Mac (M1 MacBook Air, 8 GB, Swift 6.3, repo at `~/impact-lab`) builds and checks branches so the main Mac stays light. On the main Mac run `~/bin/il-m1-build <pushed-branch> build|check <scene.json>|test|sanity`. It fetches the branch on the M1, takes a lock so jobs queue, keeps the M1 awake with `caffeinate`, and bounds every command with a timeout (`IL_TIMEOUT`, default 25 min). The branch must be pushed first. Use it for release builds and `ImpactCheck run` instead of building locally. Only one job runs at a time and the M1 has little RAM, so do not use it for the full `test` suite unless needed. If it says the M1 is unreachable, it is asleep or off the network, so fall back to cloud CI. Swift 6.3 is stricter than 6.2 about slow-to-type-check expressions, so a build that passes on the main Mac can fail there; fix by splitting the expression.

## WORKER RULES

Every worker (subagent or thread) inherits these rules. They sit alongside the build and disk policy above and do not replace it.

### Honest science and labelling
- Keep three things apart in every report and UI string: what the solver computed, what is an illustrative effect, and what is generated art or decoration. Never present generated art as solver output.
- Say whether a result is numerically checked (tests, `ImpactCheck`, hand calculation) or only plausible. Do not claim real-world validity from a numerically correct run.
- Where a model's valid range is incomplete, show a visible in-app note saying so. Never lock a user out of a scene, material or setting because the range is incomplete. The note is a warning, not a gate.

### Material data sourcing
- Source material properties in this order: Wikipedia, MatWeb, MakeItFrom, then manufacturer or standard datasheets. Cross-check any value against a second source before it goes into the Library.
- Journal articles are the last resort, used only when the sources above do not give the value.
- Record the source and date for every value added, and mark values still unchecked.

### Licences and credits
- Every imported image, font, dataset or material record that carries a licence or credit requirement gets an entry in the Credits area.
- The Credits area lives outside the main workflow (for example in a menu or an about screen). Do not add credit text to the working screens.

### UI wording
- Use everyday words for labels and controls (for example "Heat" or "Speed" rather than solver terms), and keep technical names in tooltips or the Credits/help text.
- Reuse the tooltip pattern already in the top bar and inspector for new hover help.

### Build and verification mechanics
- Build only with `scripts/build.sh` (see the build policy above). Never run a bare `swift build` in a worktree.
- Headless check of a scene: `ImpactCheck run scene.json --out <dir> --timeout N`. Use it before any app-level check.
- Capture a window with `screencapture -l <windowid>`. Drive the app with `osascript` only when the headless check cannot answer the question.
- The shared test build is "Impact Lab (test build)" on the Desktop. Refresh it only from `origin/main`, by building in a temporary worktree and swapping it in atomically. Never overwrite it from a feature branch.
- Dev builds stay separate from the shared test build and are deleted when the task ends.
- Quit any app you launched once testing is done.
- Before killing a process, confirm it belongs to this task (check its parent and its launch path). Never kill a process you did not start.

### Git and PRs for workers
- Work on the branch named in the task. Push with `git push -u origin <branch>`.
- Open pull requests as drafts unless the coordinator says otherwise, and follow the PR template.
- Tag `main` before any merge so the change can be rolled back. If the tag push fails through the proxy, record the rollback commit SHA in the PR.
- Merge only when CI is green and the coordinator confirms Joseph was notified under the 10-minute grace rule. Otherwise report "green and ready" with the PR link.
- Never weaken or delete tests or safety checks, never touch saved scenes or accepted regression baselines, and never force-push. These are hard stops that need Joseph's explicit approval.
