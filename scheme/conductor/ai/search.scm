;;; conductor/ai/search.scm — included by conductor/ai.scm: the search state, reset, coroutine, plan lookup.

    ;; ---------------------------------------------------------------- ;;
    ;;  The AI — plan (frame-budgeted), then steer one step                ;;
    ;; ---------------------------------------------------------------- ;;
    ;;
    ;; The search cannot clone the world, so the domain lends it pure probes
    ;; — `landing-row/from-heights` and `column-heights` — and the planner scores the
    ;; 40 placements from the *shape they would leave*, never rebuilding the
    ;; board. Even so the enumeration is more than one frame should pay at
    ;; once, so the search is a stepper: each call scores a few placements
    ;; and answers the symbol `pending` until it is done. The board's
    ;; settled columns do not move while a piece is airborne, so scoring
    ;; across frames is scoring the same board.
    ;;
    ;; The stepper has three phases. Pass A scores the forty placements of
    ;; the falling piece into a cached score vector. Pass B — the
    ;; lookahead, on unless `--no-lookahead` says otherwise — prices the
    ;; FUTURE: the top few candidates each get the next piece swept
    ;; against the board their placement would truly leave (clears
    ;; collapsed away), and the joint — the final two-piece board, priced
    ;; once in the heuristic's own currency — picks the plan. A candidate
    ;; whose own fall leaves little room (a low drop distance) skips
    ;; pass B — a piece about to land needs the fast 1-ply answer, not a
    ;; deep one. Selection reads the cached vectors, so killing one
    ;; candidate never re-scores another.

    ;; The AI's policy constants, named: one placement is one
    ;; (rotation, column) cell of a 4 x matrix-width sweep, the lookahead's
    ;; shape, and the hold gate's numbers (the kernel mirrors them in
    ;; host/ai_kernel.py).
    (define *placements-per-frame* 6)  ;; placements scored per call
    (define *placements-per-piece* (* 4 matrix-width))  ;; 40: rotation x column
    (define *lookahead-budget-multiplier* 3)  ;; the frame budget when pricing futures

    ;; The lookahead's knobs: how many top candidates get their future
    ;; priced, and how many rows of fall a piece needs before the future
    ;; is worth its budget.
    (define *ai-lookahead* #t)
    (define *lookahead-candidates* 2)
    (define *lookahead-min-fall* 6)

    ;; The hold gate: a piece scoring under the gate may be swapped for a
    ;; sampled alternate (the probe columns) that beats it by the margin.
    (define *hold-gate* 0.5)
    (define *hold-margin* 1.5)
    (define *hold-probe-columns* '(2 5 7))

    ;; The stepper's three phases, as a closed set: scoring this piece's
    ;; placements (sweep), pricing the top candidates' futures (futures),
    ;; and the answer ready (done).
    (define-variant search-phase (sweep) (futures) (done))

    (define (search-futures?)
      (variant-match *search-phase* ((futures) #t) (else #f)))

    (define (search-done?)
      (variant-match *search-phase* ((done) #t) (else #f)))

    (define *search-key* #f)     ;; piece key (lock count + kind) the search opened for
    (define *search-board* #f)   ;; the board identity the cache was read from
    (define *search-phase* (sweep)) ;; (sweep) | (futures) | (done)
    (define *search-next-placement* *placements-per-piece*)       ;; next placement index to score (40 = settled)
    (define *search-scores* #f)  ;; the pass-A score per placement (#f = refused)
    (define *search-lys* #f)     ;; the pass-A landing row per placement (#f = refused)
    (define *search-hts* #f)     ;; the settled profile, as a vector
    (define *search-rows* 20)
    (define *search-shapes* #f)  ;; the four cell lists, one per rotation
    (define *search-shapes2* #f) ;; the same, for the NEXT piece (pass B)
    (define *search-bounds2* #f) ;; each next-shape's (dx-min . dx-max)
    (define *search-lookahead?* #f)   ;; does this piece's future get priced?
    (define *search-unreachable* #f)    ;; placements steering proved unreachable
    (define *search-unreachable-revision* 0)
    (define *search-candidates-revision* -1)
    (define *search-top-candidates* '())  ;; the top-K indices selection reads
    (define *search-pending-futures* '())  ;; elite indices still missing their future
    (define *search-next-response* 0)     ;; next response index inside the head candidate
    (define *search-best-response* #f) ;; the head candidate's best joint so far
    (define *search-future-scores* #f) ;; the joint score per elite index
    (define *search-post-clear-profiles* #f)   ;; each elite index's collapsed post-clear profile
    (define *search-first-holes* #f)  ;; the holes each elite placement buried
    (define *search-first-rows* #f) ;; the rows each elite placement completed
    (define *kernel-unreachable* '())     ;; (x . rot) the fast path must not re-accept

    ;; The native AI kernel is a host primitive: present in production,
    ;; absent in the Scheme suites (the fake host omits it). Probe ONCE —
    ;; the primitive set does not change during a session — instead of
    ;; running a `guard` over an unbound name on every plan.
    (define *kernel-probed?* #f)
    (define *kernel-procedure* #f)
    (define (kernel-procedure)
      (unless *kernel-probed?*
        (set! *kernel-procedure* (guard (ex (#t #f)) host-best-placement))
        (set! *kernel-probed?* #t))
      *kernel-procedure*)

    (define *search-coro* #f)

    ;; One place that clears the search state: every `*search-*` field and
    ;; the coroutine go back to their cold values. `reset-ai!` clears the
    ;; search AND the plan; `begin-search!` clears the search and opens it
    ;; for the new piece. (The two hand-written resets used to drift:
    ;; `reset-ai!` missed the coroutine, `begin-search!` missed the
    ;; candidate stamp.)
    (define (clear-search!)
      (set! *search-key* #f)
      (set! *search-board* #f)
      (set! *search-phase* (sweep))
      (set! *search-next-placement* *placements-per-piece*)
      (set! *search-scores* #f)
      (set! *search-lys* #f)
      (set! *search-hts* #f)
      (set! *search-rows* matrix-height)
      (set! *search-shapes* #f)
      (set! *search-shapes2* #f)
      (set! *search-bounds2* #f)
      (set! *search-lookahead?* #f)
      (set! *search-unreachable* #f)
      (set! *search-unreachable-revision* 0)
      (set! *search-candidates-revision* -1)
      (set! *search-top-candidates* '())
      (set! *search-pending-futures* '())
      (set! *search-future-scores* #f)
      (set! *search-post-clear-profiles* #f)
      (set! *search-first-holes* #f)
      (set! *search-first-rows* #f)
      (set! *kernel-unreachable* '())
      (set! *search-coro* #f))

    ;; The plan belongs to the piece it was made for. A toggle or a new
    ;; match must not inherit the last board's answer.
    (define (clear-plan!)
      (set! *plan-key* #f)
      (set! *plan-board* #f)
      (set! *plan-ready* #f)
      (set! *plan-give-up?* #f)
      (set! *plan-x* 3)
      (set! *plan-rot* 0))

    (define (reset-ai!)
      (clear-search!)
      (clear-plan!))

    (define-coroutine-generator (make-search-coro game weights budget)
      (let sweep-loop ()
        (if (not (score-placements! game weights budget))
            (begin (yield 'pending) (sweep-loop))
            #f))
      (choose-top-candidates!)
      (when (and (search-futures?)
                 *search-lookahead?*
                 (not *search-shapes2*))
        (build-next-shapes! game))
      (let futures-loop ()
        (when (not (= *search-unreachable-revision* *search-candidates-revision*))
          (choose-top-candidates!))
        (when (search-futures?)
          (if (not (score-lookahead! game weights budget))
              (begin (yield 'pending) (futures-loop))
              #f)))
      (yield (choose-plan!)))

    (define (best-placement game weights budget locks)
      (if (not (game-active-piece game))
          #f
          (let ((piece-key (list locks (piece-kind (game-active-piece game)))))
            (when (or (not (equal? piece-key *search-key*))
                      (not (eq? (game-board game) *search-board*))
                      (not *search-coro*))
              (begin-search! game piece-key)
              (set! *search-coro* (make-search-coro game weights budget)))
            ;; Re-pick if steering invalidated a candidate after futures finished.
            (when (and (search-done?)
                       (not (= *search-unreachable-revision* *search-candidates-revision*)))
              (choose-top-candidates!)
              (if (search-futures?)
                  (set! *search-coro* (make-search-coro game weights budget))
                  #f))
            (if (search-done?)
                (choose-plan!)
                (let ((value (*search-coro*)))
                  (if (eof-object? value) (choose-plan!) value))))))

