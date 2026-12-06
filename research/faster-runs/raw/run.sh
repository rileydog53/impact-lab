#!/bin/bash
# Final measurement pass. A = main + bench command, B = + step 1, C = + step 3 (threads opt-in).
set -u
S1="docs/scene-examples/metal-plate-impact.json docs/scene-examples/generated-stack.json docs/lab-examples/three-point-bend.json"
FULL="docs/scene-examples/metal-plate-impact.json docs/scene-examples/notched-beam-fracture.json docs/scene-examples/linked-chain.json docs/scene-examples/generated-stack.json docs/scene-examples/layered-panel.json docs/lab-examples/three-point-bend.json"
TS="research/faster-runs/scenes/metal-plate-fine.json research/faster-runs/scenes/deep-bar-large.json docs/lab-examples/three-point-bend.json"
out=/tmp/bench/final; mkdir -p $out
echo "== step 1: 20000 steps, best of 5, interleaved A B C, 3 rounds" 
for round in 1 2 3; do for b in A B C; do
  (cd /tmp/il-$b && .build/release/ImpactCheck --faster-runs-bench 20000 5 $S1) > $out/s1-$b-r$round.txt 2>&1; echo "round $round $b done"
done; done
echo "== full runs (to scene end), hashes"
for b in A B C; do (cd /tmp/il-$b && .build/release/ImpactCheck --faster-runs-bench 100000000 1 $FULL) > $out/full-$b.txt 2>&1; echo "full $b done"; done
(cd /tmp/il-C && .build/release/ImpactCheck --faster-runs-bench 100000000 1 4 $FULL) > $out/full-C-t4.txt 2>&1; echo "full C t4 done"
echo "== headless run fingerprints"
for b in A B C; do for sc in metal-plate-impact notched-beam-fracture linked-chain; do
  (cd /tmp/il-$b && rm -rf /tmp/hr-$b-$sc && .build/release/ImpactCheck run docs/scene-examples/$sc.json --out /tmp/hr-$b-$sc --timeout 900 >/dev/null 2>&1; python3 -I -c 'import json,sys; m=json.load(open(sys.argv[1])); print(sys.argv[2], sys.argv[3], {k:m.get(k) for k in ("replay_fingerprint","fingerprint","steps","outcome") if k in m})' /tmp/hr-$b-$sc/manifest.json $b $sc) >> $out/headless.txt 2>&1
done; done
echo "== thread scaling on C, best of 3, 2 rounds"
for round in 1 2; do for t in 1 2 3 4; do
  (cd /tmp/il-C && .build/release/ImpactCheck --faster-runs-bench 1500 3 $t $TS) > $out/ts-t$t-r$round.txt 2>&1; echo "ts round $round t$t done"
done; done
echo ALLDONE
