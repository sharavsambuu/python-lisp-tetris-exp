# 001 — The back-to-back attack bonus rides the `cleared` fact's flag

**Decision.** The `cleared` event is `(cleared rows back-to-back?)`. The
flag is true when the clear is a Tetris that continued a live chain
(`(and (is-b2b? n) (game-back-to-back? s1))`). The duel's `journal-attack` adds
`b2b-attack-bonus` (1 row) for every `cleared` fact whose flag is true.
The separate `(b2b)` fact stays what it always was — the *chain-opening*
announcement the effects rail turns into a popup and a sound.

**Why.** Before, only the chain's opening carried the bonus: the duel read
`(b2b)`, which the pipeline journaled only when the chain started, so a
Tetris on the heels of a Tetris sent no extra row — even though the duel's
own comment promised "a Tetris on the heels of a Tetris sends one extra
row". The fact now carries the state it describes; the edge keeps its own
policy (announce the opening, stay quiet on the links).

**Pinned by.** `tests/scm/domain-tests.scm` (a linked Tetris sends its
bonus on every link) and `tests/scm/gameplay-tests.scm` (the linked
Tetris's `cleared` fact carries the flag; a continued chain says nothing
new on the `(b2b)` rail).
