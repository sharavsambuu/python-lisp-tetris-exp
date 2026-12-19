# Chapter 8 — The one-ply planner

*The files it dissects: `scheme/domain/plan.scm`, `best-placement` and
`ai-step!` in `scheme/conductor/arcade.scm`.*

> **Where you are.** The game is playable and visible. Part III begins:
> making it *smart*. This chapter also introduces the discipline the next
> two depend on — the frame budget.
>
> **By the end of this chapter you can** score placements on a height
> profile, spread a search across frames with a `'pending` protocol, and
> design a cache key that survives the hold-swap trap.
>
> **The running project.** Breakout's paddle learns to track the ball —
> budgeted, one command a frame, exactly like Tetris's planner.

An AI in an interpreted DSL has a budget problem Python games never feel: a
frame is ~16ms and every interpreter step costs. The AI here is a one-ply
placement evaluator — try all 40 placements, score each on the height profile
it would leave, steer toward the best — and the interesting engineering is
*how little of it runs per frame*.

## 8.1 The arithmetic: score a profile, not a board

`scheme/domain/plan.scm` never sees a game. It scores a **height profile** —
a vector of ten column heights:

```scheme
;; Weights: (cleared holes bumpiness wells). `cleared` is the height of
;; the *lowest* column after the placement — keeping the roofline low is
;; what keeps the game alive; the other three are penalties. They are
;; data, so a caller can publish its own.
(define (weights cleared holes bumpiness wells)
  (list cleared holes bumpiness wells))
```

The terms are tiny folds over the vector: `min-of` (the roofline after the
clear), `bumpiness` (the total rise between neighbors), `well-depth` (a column
lower than both neighbors — the term that saves the AI):

```scheme
;; A column lower than both neighbours is a well; its depth is what has
;; to be filled. This is the term that saves an AI: every placement adds
;; four cells, so the *sum* of heights is the same wherever the piece
;; lands — nothing in it rewards filling a low column. The well term
;; does, and without it one early gap becomes an unfillable tomb.
```

The profile is a **vector, deliberately**:

```scheme
;; `heights` is a *vector* — the stack height of each column — because the
;; planner scores forty placements per piece and a raise of a list profile
;; allocates a new ten-list per cell; on the vector the same raise is one
;; `vector-copy` plus one `vector-set!`, both single interpreter steps.
```

That is the chapter's first lesson: **in an interpreter, allocation is the
cost.** The same math on lists was visibly slower; on vectors it is two
primitive steps per candidate.

### One placement, scored by hand

The live weights are `(weights 2.0 2.5 0.5 0.6)` — cleared, holes, bumpiness,
wells. Take a nearly empty board whose profile is `#(0 0 0 0 0 0 0 0 0 0)`,
and drop a T piece flat at x=4, landing at row 19. The T's cells raise
columns 4, 5, 6 to height 1:

```scheme
#(0 0 0 0 1 1 1 0 0 0)     ; the raised profile
```

Now the terms, term by term:

- **cleared** = `min-of` raised = 0 — the lowest column is still the floor.
- **holes** = 0 — nothing is buried; the piece sits on the floor.
- **bumpiness** = |0−0| + |0−0| + |0−0| + |0−1| + |1−1| + |1−1| + |1−0| + …
  = 2 — two steps at the T's edges.
- **wells** = 0 — no column is lower than both neighbors.

```
score = 2.0×0 − (2.5×0 + 0.5×2 + 0.6×0) = −1.0
```

Every placement on an empty board scores small negatives like this; the
planner simply picks the least bad. The terms earn their keep later — drop
that same T *one column left* (x=3) and the raised profile is
`#(0 0 0 1 1 1 0 0 0 0)`: bumpiness is still 2, but now consider a board with
a hole at column 4. Covering it scores `holes = 1` → −2.5, a penalty no
bumpiness saving can justify. That asymmetry — holes are expensive, flatness
is cheap — is the whole personality of the AI, and it comes entirely from the
weights, which are data:

```scheme
;; the conductor's choice:
(define *ai-weights* (weights 2.0 2.5 0.5 0.6))
```

Because the weights are a value, chapter 9's tests can steer the planner, and
a designer can publish a "dumber" set without touching the arithmetic.

## 8.2 The search, budgeted by design

`best-placement` (in the conductor) walks 40 placements — 4 rotations × 10
columns — but scores at most `*best-per-frame*` (6) per call, remembering
where it stopped:

```scheme
(define *best-per-frame* 6)  ;; placements scored per call

(define (best-placement st ws)
  (let ((key (piece-key st)))
    (when (not (equal? key *search-key*))
      (set! *search-next-placement* 0)
      (set! *search-bx* 3)
      (set! *search-brot* 0)
      (set! *search-best* -1000000000)
      ;; The settled board and the shapes are fixed for this piece's
      ;; whole life — read them once, not four times a frame.
      (set! *search-hts* (column-heights (game-board st)))
      (set! *search-shapes*
            (map (lambda (rot) (piece-cells (piece-kind (game-active-piece st)) rot))
                 (list 0 1 2 3)))
      (set! *search-key* key))
    (let loop ((scored 0) (i *search-next-placement*))

## 8.3 The piece key: invalidating the plan

```scheme
(define (piece-key st)
  ;; The identity of the piece a plan belongs to: the lock count *and*
  ;; the kind. A count alone is not enough: a hold swaps the active
  ;; piece without locking one, so the key would stay the same and the
  ;; plan would steer the new piece with the old piece's shape.
  (list *pieces-locked*
        (if (game-active-piece st) (piece-kind (game-active-piece st)) #f)))
```

Caching a plan requires a cache key, and the *obvious* key (lock count) is
wrong the moment hold exists — a swap changes the piece without a lock. The
key is therefore `(locks, piece-name)`. **Every memo needs a wrongness story**:
know what would invalidate it, and make that thing part of the key.

## 8.4 Steering: one command a frame

`ai-step!` runs once per frame and issues **at most one command**:

```scheme
(define (ai-step!)
  (when (and *ai-enabled?* (playing? *game*) (game-active-piece *game*))
    (let ((key (piece-key *game*)))
      (when (not (equal? key *plan-key*))
        (set! *plan-key* key)
        (set! *plan-ready* #f))
      (when (not *plan-ready*)
        (let ((plan (best-placement *game* *ai-weights*)))
          (when (not (eq? plan 'pending))
            (set! *plan-x* (car plan))
            (set! *plan-rot* (cadr plan))
            (set! *plan-ready* #t))))
      (when *plan-ready*
        (steer-to! *game* *plan-x* *plan-rot*)))))
```

and `steer-to!` is a greedy walk: rotate until the rotation matches, move
until the column matches, then hard-drop. A refused move (a kick failed, a
shift hit a wall) falls through to `ai-drop!` — the AI never argues with the
board, it slams what it has.

Why one command per frame? Because the player can only press one key per
frame, and an AI that applies ten moves per frame is playing a different game
— and because it bounds the AI's cost to a few `apply-command` calls, keeping
the frame budget honest (see chapter 10).

## 8.5 The AI is just another player

The planner sits *on top of* the pipeline: it issues the same `(left)`,
`(rotate-cw)`, `(hard-drop)` commands a human's keys produce. It has no back
door into the board. That is why the purity fence holds with the AI on, and
why the "AI wins a sprint" test is a playthrough test, not a unit test — the
AI is exercised through exactly the surface a player uses.

## Exercises

0. ⟡ **Running project.** Teach your paddle to track the ball: score a few
   candidate paddle positions per frame under a `*best-per-frame*`-style
   budget, answer `'pending` when the budget runs out, and steer one command
   per frame. Your AI must issue the same left/right commands a player's keys
   produce — no back door.
1. Add a fifth weight, `holes-row` (holes higher in the stack are worse), to
   `placement-score`. The AI should stop digging under the ridge. Turn the
   weight knob up until you can *watch* it change behavior in `--headless`.
2. Make `*best-per-frame*` adaptive: 10 placements when the piece is high in
   the well, 3 when it is about to lock. Measure the sprint win rate change.
3. The `'pending` protocol is a hand-rolled coroutine. Rewrite `best-placement`
   as a real generator (or CPS) and argue which version a maintainer should
   meet first.

---

✓ **Checkpoint.** You can budget a search across frames, invalidate a memo
  with a key that knows its own wrongness, and keep an AI honest by giving
  it the player's input surface and nothing more.

*Next: [Testing a game with no mocks](09-testing.md) — the host as data.*

      (cond ((>= i 40)
             (set! *search-next-placement* i)
             (list *search-bx* *search-brot*))
            ((>= scored *best-per-frame*)
             (set! *search-next-placement* i)
             'pending)
            (else ...))))))
```

Read the three answers it can give:

- `(>= i 40)` → `(list bx brot)` — the plan is ready.
- budget spent → **`'pending`** — keep the partial best, resume next frame.
- otherwise → keep scoring.

`'pending` is the trick: the search is a *resumable computation* across
frames, with its progress in variables instead of a continuation. A piece
takes ~7 frames to fully plan (40 ÷ 6), which is free — the piece is falling
anyway.

The candidate generator the loop scores against is itself a pure probe from
the pipeline — `landing-row-at`, the same function the ghost reads:

```scheme
;; Where the piece would land if it were at column `x` in rotation `rot`
;; — the AI's pure probe. `#f` when that placement does not even fit at
;; the piece's current height (a rotation into a wall), which is how the
;; planner tells an impossible placement from a bad one.
(define (landing-row-at state x rot)
  (let* ((p (game-active-piece state))
         (name (piece-kind p)))
    (if (not (fits-at? state name rot x (piece-y p)))
        #f
        (let loop ((y (piece-y p)))
          (if (fits-at? state name rot x (+ y 1))
              (loop (+ y 1))
              y)))))
```

Notice the two answers it can give: a row, or `#f`. The `#f` is not an error —
it is how the planner *skips* a placement cheaply. In `best-placement`'s loop,
a refused placement "costs only the crossing" — it does not spend the frame's
score budget — so a wall-adjacent piece does not burn its planning frames on
positions that do not exist.
