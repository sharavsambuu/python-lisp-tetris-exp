;;; conductor/ai/score.scm — included by conductor/ai.scm: pass A/B: placements, candidates, lookahead, selection.

    ;; A fresh piece (or a board moved under it): the search opens again.
    ;; The settled columns, the shapes, the score vector — read or built
    ;; once, not forty times a frame. Whether the future gets priced is
    ;; decided here, once: a piece already near its landing spends its
    ;; frames steering, not speculating.
    (define (begin-search! st key)
      (clear-search!)
      (set! *search-next-placement* 0)
      (set! *search-scores* (make-vector *placements-per-piece* #f))
      (set! *search-lys* (make-vector *placements-per-piece* #f))
      (set! *search-unreachable* (make-vector *placements-per-piece* #f))
      (set! *search-future-scores* (make-vector *placements-per-piece* #f))
      (set! *search-post-clear-profiles* (make-vector *placements-per-piece* #f))
      (set! *search-first-holes* (make-vector *placements-per-piece* #f))
      (set! *search-first-rows* (make-vector *placements-per-piece* #f))
      (set! *search-hts* (column-heights (game-board st)))
      (set! *search-shapes*
            (map (lambda (rot) (piece-cells (piece-kind (game-active-piece st)) rot))
                 (list 0 1 2 3)))
      (set! *search-lookahead?*
            (and *ai-lookahead*
                 (>= (drop-distance st) *lookahead-min-fall*)))
      (set! *search-board* (game-board st))
      (set! *search-key* key))

    ;; Pass A: score placements into the vector until the budget is spent
    ;; (#f = still working) or the sweep is complete (#t). Refused and dead
    ;; placements cost only the crossing — they do not spend the budget.
    (define (score-placements! st ws budget)
      (let loop ((scored 0) (i *search-next-placement*))
        (cond ((>= i *placements-per-piece*)
               (set! *search-next-placement* i)
               #t)
              ((>= scored budget)
               (set! *search-next-placement* i)
               #f)
              ((vector-ref *search-unreachable* i)
               (loop scored (+ i 1)))
              (else
               (let* ((rot (quotient i matrix-width))
                      (x (remainder i matrix-width))
                      (shape (list-ref *search-shapes* rot))
                      (p (game-active-piece st))
                      ;; The heights form: the precondition still asks
                      ;; the real board (a wall kick can refuse a
                      ;; column), but the landing row reads off the
                      ;; cached columns — no per-row cell lists, no
                      ;; allocations, forty times a piece.
                      (ly (if (shape-fits-at? (game-board st)
                                              shape x (piece-y p))
                              (landing-row/from-heights shape x (piece-y p)
                                               *search-hts*
                                               rows: *search-rows*)
                              #f)))
                 (if (not ly)
                     (loop scored (+ i 1))
                     (let ((score (placement-score ws *search-hts*
                                                   shape
                                                   x ly *search-rows*)))
                       (vector-set! *search-scores* i score)
                       (vector-set! *search-lys* i ly)
                       (loop (+ scored 1) (+ i 1)))))))))

    ;; The board a candidate would truly leave, with the placement's own
    ;; ledger: the collapsed post-clear profile, the holes it buried, the
    ;; rows it completed. Built once per elite candidate, then cached —
    ;; the future's arithmetic reads all three.
    (define (candidate-profile i)
      (or (vector-ref *search-post-clear-profiles* i)
          (let* ((rot (quotient i matrix-width))
                 (x (remainder i matrix-width))
                 (shape (list-ref *search-shapes* rot))
                 ;; Pass A's landing row, reused: recomputing it from the
                 ;; heights with y=0 disagreed when the piece sat above
                 ;; the ceiling (garbage lifted it), and paid a scan.
                 (ly (vector-ref *search-lys* i))
                 (raised (raised-profile *search-hts* shape x ly *search-rows*))
                 (prof (collapsed-profile raised
                                          (completed-row-count *search-hts* raised))))
            (vector-set! *search-post-clear-profiles* i prof)
            (vector-set! *search-first-holes* i
                         (new-holes-count *search-hts* shape x ly *search-rows*))
            (vector-set! *search-first-rows* i
                         (completed-row-count *search-hts* raised))
            prof)))

    ;; The future's judgment, in the heuristic's own currency: the FINAL
    ;; board — this placement's collapse carrying the response piece —
    ;; priced exactly as the planner prices a leaf, with this
    ;; placement's holes and clears carried into the ledger. Priced once,
    ;; on the true final board: the additive form (own score + response
    ;; score) double-counts the level reward and re-pays height the
    ;; placement already banked.
    (define (joint-score ws i shape2 x2 ly2)
      (let* ((prof (candidate-profile i))
             (raised2 (raised-profile prof shape2 x2 ly2 *search-rows*))
             (attack2 (completed-row-count prof raised2))
             (final (collapsed-profile raised2 attack2))
             (holes2 (new-holes-count prof shape2 x2 ly2 *search-rows*)))
        (- (+ (* (w-cleared ws) (min-of final))
              (* (w-attack ws)
                 (+ (vector-ref *search-first-rows* i) attack2)))
           (+ (* (w-holes ws)
                 (+ (vector-ref *search-first-holes* i) holes2))
              (* (w-bumpiness ws) (bumpiness final))
              (* (w-wells ws) (wells-sum final *search-rows*))
              (* (w-roof ws) (roofline final))))))

    ;; The leaf the candidate alone leaves — the joint's answer when the
    ;; response piece has no legal placement anywhere. Same currency, so
    ;; a candidate with a priced future and one without compare fairly.
    (define (leaf-score ws i)
      (let ((prof (candidate-profile i)))
        (- (+ (* (w-cleared ws) (min-of prof))
              (* (w-attack ws) (vector-ref *search-first-rows* i)))
           (+ (* (w-holes ws) (vector-ref *search-first-holes* i))
              (* (w-bumpiness ws) (bumpiness prof))
              (* (w-wells ws) (wells-sum prof *search-rows*))
              (* (w-roof ws) (roofline prof))))))

    ;; The top-K scored, still-eligible placements, by score. Their
    ;; indices are the selection's domain; the ones without a priced
    ;; future become the pass-B work list.
    (define (choose-top-candidates!)
      (set! *search-candidates-revision* *search-unreachable-revision*)
      (let extract ((n 0) (elite '()) (used '()))
        (if (or (>= n *lookahead-candidates*) (>= (length used) *placements-per-piece*))
            (begin
              (set! *search-top-candidates* (reverse elite))
              (if *search-lookahead?*
                  (let ((work (filter (lambda (i)
                                        (not (vector-ref *search-future-scores* i)))
                                      (reverse elite))))
                    (set! *search-pending-futures* work)
                    (set! *search-next-response* 0)
                    (set! *search-best-response* #f)
                    (set! *search-phase*
                          (if (null? work) 'done 'futures)))
                  (begin
                    (set! *search-pending-futures* '())
                    (set! *search-phase* 'done))))
            (let scan ((i 0) (bi #f) (bs #f))
              (cond ((>= i *placements-per-piece*)
                     (if bi
                         (extract (+ n 1) (cons bi elite) (cons bi used))
                         (begin
                           (set! *search-top-candidates* (reverse elite))
                           (set! *search-pending-futures* '())
                           (set! *search-phase* 'done))))
                    ((and (vector-ref *search-scores* i)
                          (not (vector-ref *search-unreachable* i))
                          (not (member i used))
                          (or (not bs)
                              (> (vector-ref *search-scores* i) bs)))
                     (scan (+ i 1) i (vector-ref *search-scores* i)))
                    (else (scan (+ i 1) bi bs)))))))

    ;; Pass B: the head candidate's joint, budgeted — the next piece's
    ;; forty placements swept against the candidate's collapsed profile,
    ;; each priced as the final board it would leave. Refused responses
    ;; (out of bounds, poking out of the well) cost only the crossing. A
    ;; candidate with NO legal response keeps its own leaf as the joint:
    ;; the future taught it nothing, and the comparison stays fair.
    (define (score-lookahead! st ws budget)
      (if (null? *search-pending-futures*)
          'done
          (let ((i (car *search-pending-futures*)))
            (let loop ((scored 0) (j *search-next-response*))
              (cond ((>= j *placements-per-piece*)
                     (vector-set! *search-future-scores* i
                                  (or *search-best-response* (leaf-score ws i)))
                     (set! *search-pending-futures* (cdr *search-pending-futures*))
                     (set! *search-next-response* 0)
                     (set! *search-best-response* #f)
                     (if (null? *search-pending-futures*) 'done 'pending))
                    ((>= scored budget)
                     (set! *search-next-response* j)
                     'pending)
                    (else
                     (let* ((rot2 (quotient j matrix-width))
                            (x2 (remainder j matrix-width))
                            (bounds (list-ref *search-bounds2* rot2)))
                       (if (and (>= (+ x2 (car bounds)) 0)
                                (<= (+ x2 (cdr bounds))
                                    (- (vector-length *search-hts*) 1)))
                           (let* ((shape2 (list-ref *search-shapes2* rot2))
                                  (ly2 (landing-row/from-heights shape2 x2 0
                                                        (candidate-profile i)
                                                        rows: *search-rows*)))
                             (if (or (not ly2) (< ly2 0))
                                 (loop scored (+ j 1))
                                 (let ((s2 (joint-score ws i shape2
                                                        x2 ly2)))
                                   (when (or (not *search-best-response*)
                                             (> s2 *search-best-response*))
                                     (set! *search-best-response* s2))
                                   (loop (+ scored 1) (+ j 1)))))
                           (loop scored (+ j 1))))))))))

    ;; The plan. With the future priced, the best JOINT over the elite —
    ;; the final two-piece board each candidate leads to, priced once in
    ;; the heuristic's own currency. Without it, the best raw score,
    ;; exactly as the one-ply planner always chose. #f when nothing is
    ;; eligible: every placement refused or killed.
    (define (choose-plan!)
      (let ((pick (if *search-lookahead?*
                      (lambda (i) (vector-ref *search-future-scores* i))
                      (lambda (i) (vector-ref *search-scores* i)))))
        (let loop ((rest *search-top-candidates*) (best #f))
          (if (null? rest)
              (if best (list (car best) (cadr best)) #f)
              (let* ((i (car rest))
                     (v (pick i)))
                (loop (cdr rest)
                      (if (or (not best) (> v (caddr best)))
                          (list (remainder i matrix-width) (quotient i matrix-width) v)
                          best)))))))

    ;; The next piece's shapes and their lateral bounds — pass B sweeps
    ;; them against pure profiles, so the bounds check is the planner's
    ;; own (the real board never sees the response piece).
    (define (build-next-shapes! st)
      (let ((n2 (car (bag-peek (game-bag st) 1))))
        (set! *search-shapes2*
              (map (lambda (rot) (piece-cells n2 rot)) (list 0 1 2 3)))
        (set! *search-bounds2*
              (map (lambda (shape)
                     (let loop ((cs shape) (lo 100) (hi -100))
                       (if (null? cs)
                           (cons lo hi)
                           (let ((dx (car (car cs))))
                             (loop (cdr cs) (min lo dx) (max hi dx))))))
                   *search-shapes2*))))

