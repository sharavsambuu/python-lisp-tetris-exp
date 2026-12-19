;;; conductor/ai/step.scm — included by conductor/ai.scm: one frame of the AI.

    (define (ai-step-match! st ws budget locks)
      (let ((key (list locks
                       (if (game-active-piece st) (piece-kind (game-active-piece st)) #f)))
            (held-now? #f))
        (when (or (not (equal? key *plan-key*))
                  (not (eq? (game-board st) *plan-board*)))
          (set! *plan-key* key)
          (set! *plan-board* (game-board st))
          (set! *plan-ready* #f)
          (set! *plan-give-up?* #f)
          (set! *kernel-unreachable* '()))
        (when (not *plan-ready*)
          (let ((fast-ai (kernel-procedure)))
            (if (procedure? fast-ai)
                (let* ((p (game-active-piece st))
                       (nxt (car (bag-peek (game-bag st) 1)))
                       (ws-list (list (w-cleared ws) (w-holes ws)
                                      (w-bumpiness ws) (w-wells ws)
                                      (w-attack ws) (w-roof ws)))
                       (res (and p
                                 (fast-ai
                                  (game-board st)
                                  (piece-kind p)
                                  (piece-y p)
                                  nxt
                                  (game-hold st)
                                  (game-hold-available? st)
                                  ws-list
                                  ;; The search's own gates travel with
                                  ;; the request: lookahead only past
                                  ;; the drop-distance floor, and the
                                  ;; side's budget as the kernel's work
                                  ;; cap (persona speed survives the
                                  ;; fast path as fewer priced futures).
                                  (if (and *ai-lookahead*
                                           (>= (drop-distance st)
                                               *lookahead-min-fall*))
                                      *lookahead-candidates*
                                      0)
                                  budget))))
                  (cond ((not res) (set! *plan-give-up?* #t))
                        ((caddr res) (set! held-now? #t))
                        ;; A target steering already proved unreachable
                        ;; this piece: do not re-accept it frame after
                        ;; frame — slam, like the search's #f plan.
                        ((member (cons (car res) (cadr res)) *kernel-unreachable*)
                         (set! *plan-give-up?* #t))
                        (else
                         (set! *plan-x* (car res))
                         (set! *plan-rot* (cadr res))
                         (set! *plan-ready* #t))))
                (let ((plan (best-placement st ws budget locks)))
                (when (not (eq? plan 'pending))
                  (let* ((cur-idx (and plan (+ (* (cadr plan) matrix-width) (car plan))))
                         (cur-best (and cur-idx (vector-ref *search-scores* cur-idx))))
                    (if (ai-should-hold? st ws cur-best)
                        (set! held-now? #t)
                        ;; #f: every placement is refused or dead — the piece has
                        ;; nowhere good to go, and the fastest kind thing is the
                        ;; slam that brings the next one.
                        (if plan
                            (begin
                              (set! *plan-x* (car plan))
                              (set! *plan-rot* (cadr plan))
                              (set! *plan-ready* #t))
                            (set! *plan-give-up?* #t)))))))))
        (cond (held-now?
               (result-unwrap-or (apply-command st (hold-piece)) st))
              (*plan-give-up?* (slam-piece! st))
              (*plan-ready*
               (or (steer-toward st *plan-x* *plan-rot*)
                   (begin (mark-plan-unreachable!) st)))
              (else st))))

    (define (ai-step!)
      (when (and *ai-enabled?* (playing? *game*) (game-active-piece *game*))
        ;; The lookahead's price is not wall time — the budget bounds the
        ;; frame either way — it is LATENCY: a plan that needs 160
        ;; scorings at 6 a frame lands ~27 frames into a piece's life,
        ;; and a race feels that. With the future priced, the solo AI
        ;; spends its budget three times as fast: the plan lands in ~9
        ;; frames — the one-ply plan's own cadence — for triple the
        ;; per-frame interpreter cost, which the frame budget has the
        ;; headroom for and the race cannot feel.
        (set! *game* (ai-step-match! *game* *ai-weights*
                                   (if *ai-lookahead*
                                       (* *lookahead-budget-multiplier* *placements-per-frame*)
                                       *placements-per-frame*)
                                   *pieces-locked*))))
