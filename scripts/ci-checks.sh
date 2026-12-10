#!/bin/bash
# Run every CI check, CI_PARALLEL at a time (default 1). Longest checks start first.
# Each check writes its own log in ci-out/; timings go to ci-out/timings.txt (one line per check, unsorted) and
# ci-out/timings-sorted.txt (slowest first, with each check's share of the total). Exit 1 if any check fails.
set -u
N="${CI_PARALLEL:-1}"
mkdir -p ci-out/status
CHECKS=(
  "outline-fracture|ImpactCheck --outline-fracture quick"
  "bend-rig|ImpactCheck --bend-rig quick"
  "locking|ImpactCheck --locking"
  "regression|python3 tests/regression/run.py --out ci-out/regression --skip-build"
  "test-machine|ImpactCheck --test-machine"
  "legacy-replay|ImpactCheck --legacy-replay check docs/legacy-replay-baseline.txt"
  "spall|ImpactCheck --spall"
  "supports-gravity|ImpactCheck --supports-gravity"
  "lab-examples|ImpactCheck --lab-examples"
  "real-lab-bend|ImpactCheck --real-lab-examples bend"
  "real-lab-bench|ImpactCheck --real-lab-examples bench"
  "real-lab-hanging|ImpactCheck --real-lab-examples hanging"
  "real-lab-ball|ImpactCheck --real-lab-examples ball"
  "real-lab-strip|ImpactCheck --real-lab-examples strip"
  "scene-documents|ImpactCheck --scene-documents"
  "validate-scenes|ImpactCheck --validate-scene docs/scene-ai-examples/*.json docs/scene-ai-examples/showcases/*.json && ! ImpactCheck --validate-scene docs/scene-examples/invalid-example.json"
  "taylor-trend|ImpactCheck --taylor-trend"
  "plate-impact|ImpactCheck --plate-impact"
  "plasticity|ImpactCheck --plasticity"
  "assembly-replay|ImpactCheck --assembly-replay"
  "layered-bodies|ImpactCheck --layered-bodies quick"
  "materials|ImpactCheck --materials"
  "bulk-viscosity|ImpactCheck --bulk-viscosity"
  "heat-softening|ImpactCheck --heat-softening"
  "heat-audit|ImpactCheck --heat-audit copper"
  "ductile-tearing|ImpactCheck --ductile-tearing"
  "contact-speed|ImpactCheck --contact-speed copper-500"
  "friction-review|ImpactCheck --friction-review"
  "gas-pocket|ImpactCheck --gas-pocket"
  "triggered-fills|ImpactCheck --triggered-fills"
  "burn-front|ImpactCheck --burn-front"
  "run-log|ImpactCheck --run-log-check"
  "consumed-charge|ImpactCheck --consumed-charge"
  "charge-in-app|ImpactCheck --charge-in-app --timeout 900"
  "multibody-gas|ImpactCheck --multibody-gas"
  "solid-to-gas-transfer|ImpactCheck --solid-to-gas-transfer"
  "pocket-fills-split|ImpactCheck --pocket-fills only=split"
  "pocket-fills-bumper|ImpactCheck --pocket-fills only=bumper"
  "pocket-fills-bumper-flow|ImpactCheck --pocket-fills only=bumper-flow"
  "pocket-fills-actuator|ImpactCheck --pocket-fills only=actuator"
  "vessel-burst|ImpactCheck --vessel-burst quick"
  "fracture-guard|ImpactCheck --fracture-guard"
  "metal-profiles|ImpactCheck --metal-profiles"
  "showcases|ImpactCheck --showcases"
  "job-examples|ImpactCheck --job-examples"
  "ai-showcases|ImpactCheck --ai-showcases"
  "repeat-bodies|ImpactCheck --repeat-bodies"
  "multilayer-stack|ImpactCheck --multilayer-stack"
  "thin-layers|ImpactCheck --thin-layers"
  "thin-plate-mesh|ImpactCheck --thin-plate-mesh"
  "gas-replay|ImpactCheck --gas-replay"
  "workshop-improvements|ImpactCheck --workshop-improvements"
  "linked-chain|ImpactCheck run docs/scene-examples/linked-chain.json --out ci-out/headless/linked-chain --timeout 600"
  "metal-plate-vtk|ImpactCheck run docs/scene-examples/metal-plate-impact.json --out ci-out/headless/vtk-metal-plate-impact --timeout 600 --vtk && python3 tests/vtk/check_vtk.py ci-out/headless/vtk-metal-plate-impact"
)
# Known-failing checks (Joseph's decision per check, with the reason and date). They still run and print their log, and a
# failure is reported loudly as KNOWN-FAILING (warning + job summary), but it does not turn the run red. Nothing here is
# deleted or loosened: the check's own pass criteria are unchanged. Take a check off this list as soon as it passes again
# (the run says so when it does). Tracked in PLAN.md backlog.
#   multilayer-stack: 40-plate stack now stops at 17.7 us (expects 40 us) since near-square thin-plate cells (PR 231),
#     because the overlap stop scales with the smaller face edges. Joseph chose known-failing 2026-12-10.
KNOWN_FAILING=" multilayer-stack "
mkdir -p ci-out/known-failing
run_one() {
  local name="${1%%|*}" cmd="${1#*|}"
  local start=$SECONDS status=0
  bash -c "$cmd" > "ci-out/$name.log" 2>&1 || status=$?
  local took=$(( SECONDS - start ))
  echo "$cmd: $took s (exit $status)" >> ci-out/timings.txt
  case "$KNOWN_FAILING" in
    *" $name "*)
      echo "$status" > "ci-out/known-failing/$name"
      if [ "$status" -ne 0 ]; then
        echo "::warning title=KNOWN-FAILING $name::$name failed (exit $status) and is on the known-failing list in scripts/ci-checks.sh; not counted as a failure. See PLAN.md backlog."
      else
        echo "::notice title=$name passes again::$name is on the known-failing list but passed; take it off KNOWN_FAILING in scripts/ci-checks.sh."
      fi
      echo "0" > "ci-out/status/$name";;
    *) echo "$status" > "ci-out/status/$name";;
  esac
  echo "::group::$cmd (exit $status, $took s)"; tail -40 "ci-out/$name.log"; echo "::endgroup::"
}
# CI_TIER=quick (app-UI-only PRs): only the fast checks, a few minutes in all.
if [ "${CI_TIER:-full}" = pr ]; then
  # Fast PR set: sanity checks only (compile/concurrency is covered by the release build step). Full suite runs on main.
  CHECKS=(
    "materials|ImpactCheck --materials" "metal-profiles|ImpactCheck --metal-profiles" "fracture-guard|ImpactCheck --fracture-guard"
    "bulk-viscosity|ImpactCheck --bulk-viscosity" "scene-documents|ImpactCheck --scene-documents" "assembly-replay|ImpactCheck --assembly-replay"
    "plasticity|ImpactCheck --plasticity" "plate-impact|ImpactCheck --plate-impact" "taylor-trend|ImpactCheck --taylor-trend"
    "supports-gravity|ImpactCheck --supports-gravity" "layered-bodies|ImpactCheck --layered-bodies quick" "ductile-tearing|ImpactCheck --ductile-tearing quick"
    "validate-scenes|ImpactCheck --validate-scene docs/scene-ai-examples/*.json docs/scene-ai-examples/showcases/*.json"
    "ai-showcases|ImpactCheck --ai-showcases"
    "repeat-bodies|ImpactCheck --repeat-bodies"
    "thin-layers|ImpactCheck --thin-layers bend pad"
    "thin-plate-mesh|ImpactCheck --thin-plate-mesh bend"
    "gas-pocket|ImpactCheck --gas-pocket quick" "pocket-fills|ImpactCheck --pocket-fills quick"
    "triggered-fills|ImpactCheck --triggered-fills"
    "heat-softening|ImpactCheck --heat-softening" "heat-audit|ImpactCheck --heat-audit"
    "burn-front|ImpactCheck --burn-front"
    "run-log|ImpactCheck --run-log-check"
    "consumed-charge|ImpactCheck --consumed-charge"
    "charge-in-app|ImpactCheck --charge-in-app --timeout 900"
    "multibody-gas|ImpactCheck --multibody-gas"
    "solid-to-gas-transfer|ImpactCheck --solid-to-gas-transfer"
    "job-examples|ImpactCheck --job-examples"
    "gas-replay|ImpactCheck --gas-replay quick"
    "friction-review|ImpactCheck --friction-review quick"
    "linked-chain|ImpactCheck run docs/scene-examples/linked-chain.json --out ci-out/headless/linked-chain --timeout 600"
  )
elif [ "${CI_TIER:-full}" = quick ]; then
  CHECKS=(
    "materials|ImpactCheck --materials" "metal-profiles|ImpactCheck --metal-profiles" "fracture-guard|ImpactCheck --fracture-guard"
    "bulk-viscosity|ImpactCheck --bulk-viscosity" "showcases|ImpactCheck --showcases" "workshop-improvements|ImpactCheck --workshop-improvements"
    "assembly-replay|ImpactCheck --assembly-replay" "layered-bodies|ImpactCheck --layered-bodies quick" "scene-documents|ImpactCheck --scene-documents"
    "linked-chain|ImpactCheck run docs/scene-examples/linked-chain.json --out ci-out/headless/linked-chain --timeout 600"
  )
fi
# Platform split (CI_PLATFORM). Every physics check runs on Linux runners except the two that compare against
# baselines recorded bit for bit on macOS: on Linux their numbers differ in the last digits (different maths library
# and simd), which those comparisons count as a failure even though every physical criterion still passes.
# See research/linux-ci/LINUX_CI.md. linux: all but MAC_ONLY. mac-only: just MAC_ONLY. Unset or "all": everything.
MAC_ONLY=" regression legacy-replay "
if [ -n "${CI_PLATFORM:-}" ] && [ "${CI_PLATFORM}" != all ]; then
  kept=()
  for c in "${CHECKS[@]}"; do
    case "$MAC_ONLY" in *" ${c%%|*} "*) [ "$CI_PLATFORM" = mac-only ] && kept+=("$c");; *) [ "$CI_PLATFORM" = linux ] && kept+=("$c");; esac
  done
  CHECKS=("${kept[@]+"${kept[@]}"}")
  echo "Platform $CI_PLATFORM: ${#CHECKS[@]} checks"
  [ ${#CHECKS[@]} -eq 0 ] && { echo "Nothing to run here for tier ${CI_TIER:-full}"; exit 0; }
fi
# Each check is "id|command"; the id names its log and status file. Refuse duplicate or missing ids.
dups=$(printf '%s\n' "${CHECKS[@]}" | cut -d'|' -f1 | sort | uniq -d)
[ -n "$dups" ] && { echo "Duplicate check ids: $dups"; exit 1; }
for c in "${CHECKS[@]}"; do case "$c" in *"|"*) ;; *) echo "Check without id: $c"; exit 1;; esac; done
# Sharding: CI_SHARD=k of CI_SHARDS=n runs only its share. Checks are dealt longest-first to the
# least-loaded shard, using GitHub-hosted durations (seconds, median of 4 full runs on main, 2026-12-06; unknown = 5).
# real-lab-examples and pocket-fills used to be one check each (3188 s and 1110 s): they now run per example file / per slow run,
# the same assertions, so shards can be balanced. Their estimates are the 2026-12-07 CI times scaled by the per-step speedup
# measured on Linux for the friction table (re-measure from the Timings summary). 4 shards, not more: the account runs at most 5 GitHub-hosted Macs at once
# and every shard pays its own build (~2.5 min), so extra shards mostly queue behind other runs. Split estimates come from the per-file times printed in that log.
est() {
  case "$1" in
    real-lab-bend) echo 490;; real-lab-bench) echo 370;; real-lab-hanging) echo 185;; real-lab-ball) echo 85;; pocket-fills-split|pocket-fills-bumper|pocket-fills-bumper-flow|pocket-fills-actuator) echo 370;; outline-fracture) echo 373;; vessel-burst) echo 332;; job-examples) echo 300;; gas-replay) echo 120;; multilayer-stack) echo 60;;
    bend-rig) echo 300;; gas-pocket) echo 275;; locking) echo 237;; legacy-replay) echo 210;; test-machine) echo 154;;
    spall) echo 132;; heat-audit) echo 200;; regression) echo 129;; ductile-tearing) echo 102;; supports-gravity) echo 68;; contact-speed) echo 63;;
    lab-examples) echo 57;; taylor-trend) echo 38;; scene-documents) echo 24;; friction-review) echo 18;; metal-plate-vtk) echo 16;;
    plasticity) echo 13;; plate-impact) echo 11;; layered-bodies) echo 9;; assembly-replay) echo 7;; heat-softening|materials) echo 5;;
    *) echo 5;;
  esac
}
SHARDS="${CI_SHARDS:-1}"; SHARD="${CI_SHARD:-1}"
if [ "$SHARDS" -gt 1 ]; then
  sorted=$(for c in "${CHECKS[@]}"; do echo "$(est "${c%%|*}")	$c"; done | sort -t'	' -k1,1nr | cut -f2-)
  loads=(); for ((i=1; i<=SHARDS; i++)); do loads[$i]=0; done
  mine=()
  while IFS= read -r c; do
    best=1; for ((i=2; i<=SHARDS; i++)); do [ "${loads[$i]}" -lt "${loads[$best]}" ] && best=$i; done
    loads[$best]=$(( ${loads[$best]} + $(est "${c%%|*}") ))
    [ "$best" -eq "$SHARD" ] && mine+=("$c")
  done <<< "$sorted"
  echo "Shard $SHARD of $SHARDS: about ${loads[$SHARD]} s of checks"
  CHECKS=("${mine[@]+"${mine[@]}"}")
fi
# Longest-first (estimates above), so one slow check never starts last and leaves a long tail when N > 1.
# With N = 1 the order does not change the total; it just puts the slow checks (and their failures) first.
CHECKS=($(for c in "${CHECKS[@]}"; do echo "$(est "${c%%|*}")	${c//[[:space:]]/§}"; done | sort -t'	' -k1,1nr -s | cut -f2-))
for i in "${!CHECKS[@]}"; do CHECKS[$i]="${CHECKS[$i]//§/ }"; done
echo "Tier ${CI_TIER:-full}: ${#CHECKS[@]} checks, $N at a time"
for c in "${CHECKS[@]}"; do
  while [ "$(jobs -rp | wc -l)" -ge "$N" ]; do sleep 2; done
  run_one "$c" &
done
wait
# Sorted timing summary: slowest first, each check's share of the summed check time.
if [ -s ci-out/timings.txt ]; then
  total=$(awk -F': ' '{split($NF,a," "); t+=a[1]} END{print t+0}' ci-out/timings.txt)
  awk -F': ' -v total="$total" '{split($NF,a," "); printf "%6d s  %3.0f%%  %s\n", a[1], (total ? 100*a[1]/total : 0), $0}' ci-out/timings.txt \
    | sort -rn -s > ci-out/timings-sorted.txt
  echo "Check time, slowest first (sum of checks $total s, wall-clock with $N at a time is shorter if N > 1):"
  head -8 ci-out/timings-sorted.txt
fi
known=$(grep -lv '^0$' ci-out/known-failing/* 2>/dev/null | xargs -r -n1 basename | tr '\n' ' ')
if [ -n "$known" ]; then
  echo "KNOWN-FAILING (still failing, not counted): $known"
  [ -n "${GITHUB_STEP_SUMMARY:-}" ] && echo "**Known-failing checks still failing (not counted, see PLAN.md backlog):** $known" >> "$GITHUB_STEP_SUMMARY"
fi
fail=$(grep -lv '^0$' ci-out/status/* 2>/dev/null | wc -l | tr -d ' ')
echo "$fail check(s) failed"; [ "$fail" -eq 0 ]
