# 005 — The solo key legend shows all twelve rows

**Decision.** `draw-hint!` draws every row of `command->key` (twelve rows at
22 px pitch, 356..598 inside the 640 window) and takes the row list as a
`rows:` keyword; the duel passes its own eight-row table (`duel-command->key`).
Each row's second column is a locale key (`key-move`, `key-soft-drop`, …) that
`(tetris locale)` translates at display time — the table carries no English
label to rename, so a translation cannot be orphaned by a wording change.

**Why.** The old painter took an unused `st` argument and truncated the solo
table to its first eight rows with `(take … 8)`, hiding `g`, `r`, `return`
and `esc` from the player while the duel's eight-row table showed everything.
Fitting all twelve rows costs 2 px of pitch and removes the surprise.

**Pinned by.** `tests/scm/ui-tests.scm` — "the solo keys panel lists every
row" checks every row's translated label is drawn, and the Mongolian duel
frame still fits its column.
