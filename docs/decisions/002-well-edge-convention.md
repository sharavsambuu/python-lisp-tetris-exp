# 002 — The well's edge is a wall at `matrix-height`

**Decision.** Both well detectors treat the frame as a wall at
`matrix-height` (the profile's `rows`), not one above it:
`plan.scm`'s `well-depth` compares an edge column with `rows`, and
`telemetry.scm`'s `stack-wells` uses `matrix-height` as the wall. A full
column is never a well.

**Why.** `stack-wells` used `(+ matrix-height 1)` while its comment claimed
to match `well-depth`; the two read the same word differently. The
observable result is unchanged (a column can only be a well when it is
lower than its neighbour, which is already below the ceiling), but the
convention is now one sentence in both files.

**Pinned by.** `tests/scm/domain-tests.scm` — an edge column lower than its
single neighbour is a well, and `stack-wells` agrees with `wells-sum` on
the same profile.
