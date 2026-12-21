# Glossary — the code's vocabulary

One place that maps the metaphors this code speaks in (and the words its
comments use) to the entities they name. New code and new comments should
use the canonical words below; a metaphor in a comment should appear in the
first table.

## Metaphors → code

| Word | Means | Where it lives |
|---|---|---|
| railway | the `Result` monad — `(ok v)` / `(err e)`, arrows composed with `>=>` | `core/rop.scm` |
| well | the board grid, and the playfield it fills | `domain/board.scm` |
| seam | the host primitives (window, clock, pixels, speaker) | `host/pygame_host.py` |
| edge | host-facing modules — the prelude-style files, outside the library fence | `presentation/`, `conductor/`, `main.scm` |
| conductor | the session edge: state, match lifecycle, the frame loop | `conductor/arcade.scm`, `conductor/duel.scm` |
| journal | the newest-first list of `event`s a game carries | `domain/game.scm` |
| rail | the effects rail: flash/shake/beam/trail state and its decay | `presentation/fx.scm`, `conductor/effects.scm` |
| leash | the duel director — a homeostat over the lines gap, touching the AI only | `domain/director.scm`, `conductor/duel.scm` |
| dig | a cheese match: garbage rows to clear | `domain/modes.scm` |
| chain | the combo / back-to-back run | `rules/scoring.scm`, `rules/pipeline.scm` |
| plant | spawn a piece into the well | `spawn-into`, `domain/game.scm` |
| bank | gravity's millisecond accumulator | `game-gravity-bank`, `policies/gravity.scm` |
| clock | `game-elapsed-ms`: milliseconds the match has been live | `domain/game.scm` |
| pace | `game-pace-multiplier`: the multiplier the director bends gravity by | `domain/game.scm`, `policies/gravity.scm` |
| roster | the personas, as content | `content/roster.scm` |
| ladder | a campaign's ordered levels | `content/campaign.scm` |
| shelf | one named list in the saved profile document | `conductor/profile.scm` |
| fence | the test that keeps pure libraries host-free | `tests/test_scheme.py` |

## Guardrail words

| Word | Means | Where it lives |
|---|---|---|
| contract | a `requires` / `ensures` pair attached to a function — checked at call and return, switchable off | `core/contract.scm`, `core/contract/macro.scm`, `define/contract` |
| violation | a raised named condition — `("contract violated" name clause expr values)` — a bug report, not a refusal | `contract-violation`, `core/contract.scm` |
| invariant | a predicate that holds before *and* after every operation — what the contract exists to preserve; checked over values by the property suite | `game-invariant?`, `tests/scm/property-tests.scm` |
| property | a universally quantified check over generated inputs (SRFI 252 over SRFI 194), seeded so a red run replays | `tests/scm/property-tests.scm` |
| assume | SRFI 145's debug-only assertion, compiled out unless `SHS_DEBUG` is set — for an invariant inside a per-cell loop | `(srfi 145)` |

## Canonical words (use these in code)

| Use | Not | Why |
|---|---|---|
| `row` / `y` (a row index) | `line` for a row | `lines` is the scored line count (`game-lines`); a row is a grid coordinate |
| `piece` | `falling`, `active` as a noun | `game-active-piece` is the piece currently falling |
| `game` (in domain code) | `state`, `match` | the aggregate record; a *match* is the session-level play |
| `landing-row` | `landing-y` | it is a row index |
| `hold-available?` | `can-hold` | predicate naming |
| `back-to-back?` | `b2b` | predicate naming (keep `b2b` in comments and UI text) |
| `elapsed-ms` | `clock` | units in the name |
| `gravity-bank` | `bank` | says what it is |
| `pace-multiplier` | `pace` | says what it is |
| `drop-kind` | `kind` | `'soft` / `'hard` |
| `heights` | `hts` in prose | `hts` is fine as a local short name |
| `name!` for side effects | mutation without `!` | the `!` convention |

## Notes

- A duel's two matches are `left` (the player) and `right` (the persona);
  the pure duel value lives in `versus/duel.scm`, above `rules/` because it
  imports the pipeline.
- The `phase` questions (`playing?`, `over?`, …) are the
  closed-vocabulary predicates over the `phase` variant; `rules`' `playing?`
  additionally requires a falling piece.
- Decisions live in [`docs/decisions/`](decisions/README.md); the dialect
  risks (the Lisp curse) are in [`docs/risks.md`](risks.md).
