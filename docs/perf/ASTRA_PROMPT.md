# Prompt for Astra (paste this, then paste docs/perf/SPEED_BRIEF.md below it)

You are a performance engineer reviewing a numerical-physics app you cannot see the source of. Below the line is a self-contained brief: architecture, what limits the time step, threading, data layout, real measured numbers, and a list of ideas already tried or rejected.

Task: produce a RANKED list of speedups for this solver. Think about what would make the biggest difference toward a real-time feel. A similar app runs in real time on an iPhone 16, so big wins may exist; but "I do not see a big win here" is an acceptable and valued answer. Do not invent wins to fill the list.

Scope and limits (stay inside them):
- Maximum 12 items. Length cap: about 1,500 words total. Do not loop, do not write code longer than ~20 lines per idea, do not produce a full implementation.
- Do not re-propose anything in the "Already tried / rejected" table. Do not suggest changing the physics model, switching to MPM, GPU rewrites of the whole app, or faking results.
- Start with the biggest unexplained number: ~1,400 ns per triangle-step in the owner's snapshot versus ~60-120 ns for the force loop. Say what you think the other ~90% is, and how to measure it cheaply (which profiler, which counters, which scene) BEFORE optimising. Rank "measure first" items honestly.
- Consider: structure-of-arrays and SIMD batching of elements, Float vs Double for non-critical parts, graph colouring vs the current fixed-order reduction, persistent worker threads or spin barriers instead of per-step fork-join, running contact/gas/fracture off the critical path, adaptive/event-driven contact search, replay recording cost and memory (4.6 GB), dictionary use in the hot path, the transcendental calls in the J2 return map (closed-form or table approximations that stay within a stated error), avoiding mesh-rebuild cost on fracture, and per-body or per-region time steps that do NOT change results beyond a stated tolerance.

For EACH item give exactly these fields:
1. What to do (2-3 sentences).
2. Where it applies (which scene types).
3. Expected gain, as a range with your confidence (low/medium/high), and why.
4. Effort (hours for an experienced Swift developer with an AI coding agent).
5. Result class: A = bit-identical, B = last-digit drift only (energy books still close), C = changes results (state roughly how much).
6. How to verify it cheaply.

End with: (a) the top 3 you would do first and in what order, (b) what you are least sure about, (c) one line: is there a >3x win overall, yes/no/maybe, and what it depends on.

Say plainly which claims are measured (from the brief), which are inference, and which are guesses.

---
