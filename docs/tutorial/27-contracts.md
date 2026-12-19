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
  (ensures r (or (not r) (and (exact-integer? r) (< r rows))))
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
| `placement-score` (`domain/plan.scm`) | `x` a column of the profile, the cells on the profile, `rows` positive | the answer is a number |
| `landing-row/from-heights*` (`rules/pipeline/gravity.scm`) | every cell's column is inside the profile, `rows` positive | a row below `rows`, or `#f` |

The landing probe keeps its `rows:` keyword door (`landing-row/from-heights`);
the contracted core is the plain function behind it, because `define/contract`
wraps a `define`, not a `define*`.

## 27.6 What it is not

- **Not a proof.** A contract violation is a bug report; the clause is checked,
  not guaranteed. Rattle would prove it for every input.
- **Not static.** `variant-match` exhaustiveness is still checked at run time;
  the load-time lint is opt-in in `shslisp 0.3.3` (`SHS_LINT`, §27.7) — a plain
  list shaped like a tagged value is indistinguishable from one, so the union
  is not always knowable.
- **Not free.** Every call pays the parameter read and the clause checks — which
  is why the contracts sit on boundary functions, not on the per-cell hot paths.

## 27.7 The other two rungs (`shslisp 0.3.3`)

The contract is the dynamic half of the guardrail; the rest landed in the
interpreter and in the test suite:

- **The lint.** `SHS_LINT=1` makes the evaluator warn when a `variant-match`
  over a declared union omits a tag; `SHS_LINT=strict` raises for a partial
  match with no `else`. It is opt-in, and the run-time refusal stays the
  guarantee.
- **The property suite.** `tests/scm/property-tests.scm` runs four properties
  with SRFI 252 (`test-property`) over SRFI 194's generators — the heights-form
  landing probe agrees with the scan form, a command never mutates the game it
  was handed, the bag deals a permutation every seven draws, `pressure` stays
  in 0 … 1 — on a seeded random source, so a red run replays. It is wired as
  `test_scheme.py::test_property_checks`.
- **`assume` (SRFI 145).** `shslisp 0.3.3` preloads it: the assertion that
  compiles out unless `SHS_DEBUG` is set. The game's contracts cover the
  boundaries, so `assume` has no call site here yet — it is the tool for an
  invariant inside a per-cell loop, where a contract is too expensive.

## Exercises

1. Add a contract to `bag-peek` (`domain/bag.scm`): `n` is an exact non-negative
   integer, and the answer is a list no longer than `n`. Does the `ensures`
   cost anything the `take` did not already do?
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
