;;; conductor/ai/steer.scm — included by conductor/ai.scm: plan state and steering: toward, slam, hold probe.

    ;; Plan state, then steering: one plan per piece, one command a frame.
    (define *plan-key* #f)
    (define *plan-board* #f)  ;; the board the ready plan was made for
    (define *plan-ready* #f)
    (define *plan-give-up?* #f)  ;; no placement anywhere: end this piece
    (define *plan-x* 3)
    (define *plan-rot* 0)
    (define *pieces-locked* 0)   ;; edge-side counter, fed by the journal
    (define *opponent-pieces-locked* 0) ;; the duel's right side keeps its own

    ;; One step toward the plan. A rotation takes the SHORTER way around
    ;; (CW when that is within two steps, CCW otherwise) and tries the
    ;; other direction when the first refuses — a tight slot does not
    ;; care which way the hand came from. A refused step answers #f: the
    ;; caller kills the plan, it never hard-drops a healthy piece.
    ;;
    ;; The slides are QUIET (`loud: #f`): this is the machine's hand, and one
    ;; column a frame is a tick, not a gesture — the same rule the host's repeat
    ;; pump keeps for the player's held keys. The rotate and the slam keep their
    ;; voices: they are one-shot facts of this piece's life, and a watcher who
    ;; pressed `a` should hear the AI *decide*, not hear it *glide*.
    (define (steer-toward game column rotation)
      (let* ((piece (game-active-piece game))
             (px (piece-x piece))
             (pr (piece-rot piece)))
        (cond ((not (= pr rotation))
               (let* ((dcw (modulo (- rotation pr) 4))
                      (cw? (<= dcw 2)))
                 (let ((result (apply-command game
                                         (if cw? (rotate-cw) (rotate-ccw)))))
                   (if (result-ok? result)
                       (ok-value result)
                       (let ((r2 (apply-command game
                                                (if cw?
                                                    (rotate-ccw)
                                                    (rotate-cw)))))
                         (if (result-ok? r2) (ok-value r2) #f))))))
              ((< px column)
               (let ((result (apply-command game (right) loud: #f)))
                 (if (result-ok? result) (ok-value result) #f)))
              ((> px column)
               (let ((result (apply-command game (left) loud: #f)))
                 (if (result-ok? result) (ok-value result) #f)))
              (else (slam-piece! game)))))

    (define (slam-piece! game)
      (let ((result (apply-command game (hard-drop))))
        (if (result-ok? result) (ok-value result) game)))

    ;; The steering proved the plan's target unreachable from where
    ;; gravity has let the piece fall to (a ledge slid under it, a kick
    ;; refused). The target dies — skipped by every later selection for
    ;; this piece, without spending the score budget — and the search
    ;; re-plans around it. The old steering hard-dropped here instead:
    ;; the planner's right answer executed as a buried hole.
    (define (mark-plan-unreachable!)
      (when *search-unreachable*
        (vector-set! *search-unreachable* (+ (* *plan-rot* matrix-width) *plan-x*) #t)
        (set! *search-unreachable-revision* (+ *search-unreachable-revision* 1)))
      ;; The fast path has no dead vector — it never runs the search
      ;; that builds one — so the tabu travel separately: this piece's
      ;; unreachable targets, consulted before a kernel plan is accepted.
      (set! *kernel-unreachable* (cons (cons *plan-x* *plan-rot*) *kernel-unreachable*))
      (set! *plan-ready* #f))

    ;; One AI step against an ARBITRARY match, answering the new match:
    ;; the solo path drives the player's board, the duel drives the
    ;; persona's. One AI runs at a time — the player is human in a duel —
    ;; so the search state above stays shared; the lock count and the
    ;; weights and the placement budget travel with the side.
    (define (best-one-ply-score board heights rows name weights)
      (let ((sy spawn-y))
        (let rot-loop ((result 0) (best #f))
          (if (>= result 4)
              best
              (let ((shape (piece-cells name result)))
                (let x-loop ((xs *hold-probe-columns*) (best* best))
                  (if (null? xs)
                      (rot-loop (+ result 1) best*)
                      (let ((column (car xs)))
                        (if (not (shape-fits-at? board shape column sy))
                            (x-loop (cdr xs) best*)
                            (let* ((ly (landing-row/from-heights shape column sy heights
                                                                 rows: rows))
                                   (sc (and ly (placement-score weights heights shape column ly rows)))
                                   (next-best (if (and sc (or (not best*) (> sc best*))) sc best*)))
                              (x-loop (cdr xs) next-best)))))))))))

    (define (ai-should-hold? game weights cur-best)
      (and (game-hold-available? game)
           cur-best
           (< cur-best *hold-gate*)
           *search-hts*
           (let ((alt (or (game-hold game) (car (bag-peek (game-bag game) 1)))))
             (and alt
                  (not (eq? alt (piece-kind (game-active-piece game))))
                  (let ((alt-best (best-one-ply-score (game-board game)
                                                   *search-hts*
                                                   *search-rows*
                                                   alt
                                                   weights)))
                    (and alt-best (> alt-best (+ cur-best *hold-margin*))))))))

