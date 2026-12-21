# Chapter 27 — Contracts: the guardrail

*The files it dissects: `scheme/core/contract.scm`, `scheme/core/contract/macro.scm`,
`domain/board.scm` (`board-place`), `domain/telemetry.scm` (`pressure`),
`domain/plan.scm` (`placement-score`), `rules/pipeline/gravity.scm`
(`landing-row/from-heights*`).*

> **Where you are.** Every rule in the game can *refuse* at run time — `(err (wall))`,
> a raised list with irritants — and the vocabulary is closed, so a missing case is
> loud. What is still unchecked is the *caller's* half of a contract: a function
> that assumes its argument is a column of a profile, or promises its result is a
> row below the well, has no way to say so.
>
> **By the end of this chapter you can** attach a `requires` / `ensures` contract
> to a function, say what a violation reports and why it is a named condition,
> switch the checks off for a measured run, and say what a contract is *not*.

## 27.1 The idea, in one sentence

Rattle — Anthropic's Rust-like dependently-typed language — writes `requires` and
`ensures` on functions and **proves** them. A dynamic Scheme can't prove
anything; it can **check** the same clauses at the boundary, name the function
and the clause that broke, and be switched off for a measured run. This chapter
is that half — the guardrail without the proof (`docs/decisions/010-contracts.md`).

## 27.2 The form

```scheme
(define/contract (landing-row/from-heights* shape x y heights rows)
  (requires (and (exact-integer? x))
            (exact-integer? y)
            (and (exact-integer? rows) (> rows 0))
            (every (lambda (cell)
                     (and (>= (+ x (car cell)) 0)
                          (< (+ x (car cell)) (vector-length heights))))
                   shape))
  (ensures r (or (not r) (and (exact-integer? r) (>= r y) (< r rows))))
  ...)
```

- **`requires`** is checked before the body, **`ensures`** after it.
- **`r` is the result**, named by the *caller*: shslisp's `syntax-rules` is
  hygienic and has no `syntax-case`, so a macro cannot introduce an anaphoric
  binding — the name written in the clause is the name the `let` binds. The
  function's parameters are in scope in both clauses.
- Both clauses may be empty: `(requires)` and `(ensures r)` are legal, so a
  function can carry only the half it has.
- **A violation is a named condition**, the same list-of-irritants shape as the
  rest of the game: `("contract violated" name clause expression-text values)`.
  `describe-condition` renders it; a test can match it by name.

## 27.3 Why a snippet and not a library export

`(tetris contract)` is the **runtime** — the switch and the violation:

```scheme
(define contracts-enabled? (make-parameter #t))

(define (contract-violation name which expr args)
  (raise (list "contract violated" name which expr args)))
```

The **macro** lives in `core/contract/macro.scm`, an includable snippet, and
that is not a style choice: shslisp scopes `define-syntax` to the library that
writes it — a macro defined in one library cannot expand in another (its
template identifiers carry the defining library's marks; `core/rop.scm`'s
`result-do` carries the same note). So a library that wants the form includes
the snippet **in its own scope**:

```scheme
(define-library (tetris board)
  (import (scheme base) (rename (srfi 1) ...) (tetris contract) (tetris geometry))
  (export ...)
  (include "../core/contract/macro.scm")
  (begin
    (define/contract (board-place board name cells)
      (requires (memq name (cons 'g piece-names))
                (every (lambda (cell) ...) cells))
      (ensures r (not (eq? r board)))
      ...)))
```

and a top-level file (a test suite) loads it: `(load "core/contract/macro")`.

## 27.4 The switch

`contracts-enabled?` is a parameter, **on** by default. The suites and the game
run with checks on; a measured run turns them off:

```scheme
(parameterize ((contracts-enabled? #f))
  (broken-post 1))     ;; => -99: the ensures is skipped
```

That is Rattle's `--unproved` build in one line, and the tests pin both
directions: a violation is raised with the switch on, and skipped with it off —
for the test's own contract and for a library's.

## 27.5 Where the contracts are

| Function | `requires` | `ensures` |
|---|---|---|
| `board-place` (`domain/board.scm`) | the name is a piece or `'g`; every cell's column is inside the well | the answer is a fresh board (`not eq?`) |
| `pressure` (`domain/telemetry.scm`) | — | the documented range, 0 … 1 |
| `placement-score` (`domain/plan.scm`) | `x` a column of the profile, the cells on the profile, `ly` an integer row below the floor (above the ceiling is legal — garbage lifts a piece there), `rows` positive | the answer is a number |
| `landing-row/from-heights*` (`rules/pipeline/gravity.scm`) | every cell's column is inside the profile, `rows` positive | a row at or below `y` and below `rows`, or `#f` |
| `landing-row-at` (`rules/pipeline/gravity.scm`) | — | a row at or below the piece's current row and below `matrix-height`, or `#f` |
| `bag-peek` (`domain/bag.scm`) | `n` an exact non-negative integer | a list no longer than `n` |
| `receive-garbage` (`rules/pipeline/garbage.scm`) | `rows` a non-negative exact integer | the answer is `ok` — garbage never refuses |
| `director-pace` (`domain/director.scm`) | — | 1 (in the band) or inside `[low-pace, high-pace]` |
| `leash-throttle` (`domain/director.scm`) | — | 1 (in the band) or inside `[low-throttle, high-throttle]` |

The landing probe keeps its `rows:` keyword door (`landing-row/from-heights`);
the contracted core is the plain function behind it, because `define/contract`
wraps a `define`, not a `define*`.

## 27.6 What it is not

- **Not a proof.** A contract violation is a bug report; the clause is checked,
  not guaranteed. Rattle would prove it for every input.
- **Not static.** `variant-match` exhaustiveness is still checked at run time;
  the load-time lint runs in the suites and in CI (`SHS_LINT=strict`, §27.7) —
  a plain list shaped like a tagged value is indistinguishable from one, so
  the union is not always knowable.
- **Not free.** Every call pays the parameter read and the clause checks — which
  is why the contracts sit on boundary functions, not on the per-cell hot paths.

## 27.7 The other two rungs (`shslisp 0.3.3`)

The contract is the dynamic half of the guardrail; the rest landed in the
interpreter and in the test suite:

- **The lint.** `SHS_LINT=1` makes the evaluator warn when a `variant-match`
  over a declared union omits a tag; `SHS_LINT=strict` raises for a partial
  match with no `else`. The game runs with it on: `tests/conftest.py` sets it
  for the suites, both CI jobs set it, and
  `tests/test_scheme.py::test_partial_variant_match_raises_at_load` pins that a
  partial match with no `else` is a red load. A matcher that is partial by
  intent keeps its `else` (a predicate over one tag, a documented fallback);
  the complete ones — `mode-tag-of` among them — carry none, so a missing mode
  is a load error, not a silent fallthrough. The run-time refusal stays the
  guarantee.
- **The property suite.** `tests/scm/property-tests.scm` runs thirteen
  properties with SRFI 252 (`test-property`) over SRFI 194's generators — the
  first four are the boundary laws (the heights-form landing probe agrees
  with the scan form, a command never mutates the game it was handed, the bag
  deals a permutation every seven draws, `pressure` stays in 0 … 1); the rest
  are the invariant of the game value itself (`game-invariant?` — a live
  piece fits on free cells, the level is a function of the lines, the board is
  the well's shape, the journal is a paper trail, a spent hold still holds a
  piece, the lock delay and its reset budget stay inside their rules, the
  clock, the bank and the chain counters are counted things) checked after
  every step of a random run of commands *and* clock steps
  (`play-preserves-the-invariant` — `step-time` with a random `dt`, so
  gravity, lock delay, lock/spawn, survival garbage and victory are
  exercised), and the laws the comments state: the bank conserves time,
  garbage rides the world up without refusing, the duel's exchange lands the
  net on its loser, a decided duel stays decided. On a seeded random source,
  so a red run replays. It is wired as `test_scheme.py::test_property_checks`.
- **`assume` (SRFI 145).** `shslisp 0.3.3` preloads it: the assertion that
  compiles out unless `SHS_DEBUG` is set. The game's contracts cover the
  boundaries, so `assume` has no call site here yet — it is the tool for an
  invariant inside a per-cell loop, where a contract is too expensive.

## 27.8 Limits of the form

Four limits the form has on purpose, and the way round each:

- **One value.** `define/contract` wraps a single-value function: its `let`
  binds the result, so the multi-value functions — `board-clear`, `bag-next`,
  `advance-bank` — cannot carry a contract. Their postconditions ("no full
  rows remain", "the queue is topped back up", "the remainder stays in
  range") live in the property suite instead; a second `ensures` clause for
  multiple values would grow the one macro the game's libraries add
  (`docs/risks.md` R-05).
- **`define`, not `define*`.** The keyword-taking constructors keep their
  plain core contracted and their keyword door thin (`landing-row/from-heights`
  over `landing-row/from-heights*`), rather than adding a second form.
- **The result name is the caller's.** `(ensures r …)` names the result with
  the identifier you write; a name that is also a parameter shadows the
  parameter inside the clause — pick a fresh name.
- **The switch is one global cell.** `contracts-enabled?` is a parameter, and
  shslisp's `make-parameter` is a single global cell (chapter 25's quirks
  table), so the switch is dynamic extent, not fiber-local: a `parameterize`
  covers the forms it wraps on this thread — which is all the game does
  (chapter 9's main-thread frames).

## Exercises

1. `bag-peek` (`domain/bag.scm`) now carries the contract this exercise used
   to set: `n` an exact non-negative integer, the answer a list no longer than
   `n`. Read it — does the `ensures` cost anything the `take` did not already
   do?
2. Measure the switch: run the same seeded 900-frame headless match with
   `contracts-enabled?` on and off and report the difference. Which of the four
   contracts would you drop first if the difference were real?
3. Write the property test: for 100 seeded boards, all 4 rotations and all 10
   columns, `landing-row/from-heights*` and `landing-row-at` agree (or both
   refuse). What does that buy that the contract does not?

---

✓ **Checkpoint.** You can attach a contract, read a violation, flip the switch,
and say what a proof would add that a check cannot.

*Next: back to the [tutorial index](README.md) — or the [answers](answers.md).*
