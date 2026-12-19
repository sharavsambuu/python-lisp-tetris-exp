# 003 — Why the Python kernel duplicates the planner, and how parity is pinned

**Decision.** `host/ai_kernel.py` re-implements the placement scoring of
`domain/plan.scm` and the landing probe of `rules/pipeline.scm` in Python.
It is the production fast path (`host-best-placement`); the frame-budgeted
Scheme search in `conductor/ai.scm` stays as the fallback and is what the
Scheme suites exercise (the fake host deliberately omits the kernel
primitive). Policy — weights, the lookahead toggle, the hold gate, the
drop-distance floor, the steering tabu, pacing — stays in Scheme and
travels with the request.

**Why.** Interpreting forty placements per piece is the planner's cost
centre; native arithmetic is ~0.2 ms against tens of milliseconds. The
duplication is a measured trade, not an accident.

**How parity is pinned.**
- `test_kernel_scoring_matches_scheme_placement_score` — the original
  single-piece check.
- `test_kernel_parity_sweep_all_pieces_rotations_boards` — all seven
  pieces × four rotations over five boards (empty, well, jagged, cavity,
  cheese): identical fitted placements, landing rows, and scores, and the
  same refusals.
- `test_hold_probe_parity_between_kernel_and_scheme` — the hold gate's two
  numbers agree between `_sweep_1ply` (xs = 2, 5, 7) and Scheme's
  `best-one-ply-score`.

**Known asymmetry.** The kernel's `budget` caps lookahead *candidates*;
the Scheme search spends the same number as *frames*. Both start from the
same budget formula (`conductor/duel.scm`'s `duel-ai-budget`, exact).
