;;; conductor/ai/score.scm — included by conductor/ai.scm: pass A/B: placements, candidates, lookahead, selection.

    ;; A fresh piece (or a board moved under it): the search opens again.
    ;; The settled columns, the shapes, the score vector — read or built
    ;; once, not forty times a frame. Whether the future gets priced is
    ;; decided here, once: a piece already near its landing spends its
    ;; frames steering, not speculating.
    (define (begin-search! game piece-key)
      (clear-search!)
      (set! *search-next-placement* 0)
      (set! *search-scores* (make-vector *placements-per-piece* #f))
      (set! *search-lys* (make-vector *placements-per-piece* #f))
      (set! *search-unreachable* (make-vector *placements-per-piece* #f))
      (set! *search-future-scores* (make-vector *placements-per-piece* #f))
      (set! *search-post-clear-profiles* (make-vector *placements-per-piece* #f))
      (set! *search-first-holes* (make-vector *placements-per-piece* #f))
      (set! *search-first-rows* (make-vector *placements-per-piece* #f))
      (set! *search-hts* (column-heights (game-board game)))
      (set! *search-shapes*
            (map (lambda (rotation) (piece-cells (piece-kind (game-active-piece game)) rotation))
                 (list 0 1 2 3)))
      (set! *search-lookahead?*
            (and *ai-lookahead*
                 (>= (drop-distance game) *lookahead-min-fall*)))
      (set! *search-board* (game-board game))
      (set! *search-key* piece-key))

    ;; Pass A: score placements into the vector until the budget is spent
    ;; (#f = still working) or the sweep is complete (#t). Refused and dead
    ;; placements cost only the crossing — they do not spend the budget.
    (define (score-placements! game weights budget)
      (let loop ((scored 0) (candidate-index *search-next-placement*))
        (cond ((>= candidate-index *placements-per-piece*)
               (set! *search-next-placement* candidate-index)
               #t)
              ((>= scored budget)
               (set! *search-next-placement* candidate-index)
               #f)
              ((vector-ref *search-unreachable* candidate-index)
               (loop scored (+ candidate-index 1)))
              (else
               (let* ((rotation (quotient candidate-index matrix-width))
                      (column (remainder candidate-index matrix-width))
                      (shape (list-ref *search-shapes* rotation))
                      (piece (game-active-piece game))
                      ;; The heights form: the precondition still asks
                      ;; the real board (a wall kick can refuse a
                      ;; column), but the landing row reads off the
                      ;; cached columns — no per-row cell lists, no
                      ;; allocations, forty times a piece.
                      (ly (if (shape-fits-at? (game-board game)
                                              shape column (piece-y piece))
                              (landing-row/from-heights shape column (piece-y piece)
                                               *search-hts*
                                               rows: *search-rows*)
                              #f)))
                 (if (not ly)
                     (loop scored (+ candidate-index 1))
                     (let ((score (placement-score weights *search-hts*
                                                   shape
                                                   column ly *search-rows*)))
                       (vector-set! *search-scores* candidate-index score)
                       (vector-set! *search-lys* candidate-index ly)
                       (loop (+ scored 1) (+ candidate-index 1)))))))))

    ;; The board a candidate would truly leave, with the placement's own
    ;; ledger: the collapsed post-clear profile, the holes it buried, the
    ;; rows it completed. Built once per elite candidate, then cached —
    ;; the future's arithmetic reads all three.
    (define (candidate-profile candidate-index)
      (or (vector-ref *search-post-clear-profiles* candidate-index)
          (let* ((rotation (quotient candidate-index matrix-width))
                 (column (remainder candidate-index matrix-width))
                 (shape (list-ref *search-shapes* rotation))
                 ;; Pass A's landing row, reused: recomputing it from the
                 ;; heights with y=0 disagreed when the piece sat above
                 ;; the ceiling (garbage lifted it), and paid a scan.
                 (ly (vector-ref *search-lys* candidate-index))
                 (raised (raised-profile *search-hts* shape column ly *search-rows*))
                 (profile (collapsed-profile raised
                                          (completed-row-count *search-hts* raised))))
            (vector-set! *search-post-clear-profiles* candidate-index profile)
            (vector-set! *search-first-holes* candidate-index
                         (new-holes-count *search-hts* shape column ly *search-rows*))
            (vector-set! *search-first-rows* candidate-index
                         (completed-row-count *search-hts* raised))
            profile)))

    ;; The future's judgment, in the heuristic's own currency: the FINAL
    ;; board — this placement's collapse carrying the response piece —
    ;; priced exactly as the planner prices a leaf, with this
    ;; placement's holes and clears carried into the ledger. Priced once,
    ;; on the true final board: the additive form (own score + response
    ;; score) double-counts the level reward and re-pays height the
    ;; placement already banked.
    (define (joint-score weights candidate-index shape2 next-column next-landing-row)
      (let* ((profile (candidate-profile candidate-index))
             (raised2 (raised-profile profile shape2 next-column next-landing-row *search-rows*))
             (attack2 (completed-row-count profile raised2))
             (final (collapsed-profile raised2 attack2))
             (holes2 (new-holes-count profile shape2 next-column next-landing-row *search-rows*)))
        (- (+ (* (w-cleared weights) (min-of final))
              (* (w-attack weights)
                 (+ (vector-ref *search-first-rows* candidate-index) attack2)))
           (+ (* (w-holes weights)
                 (+ (vector-ref *search-first-holes* candidate-index) holes2))
              (* (w-bumpiness weights) (bumpiness final))
              (* (w-wells weights) (wells-sum final *search-rows*))
              (* (w-roof weights) (roofline final))))))

    ;; The leaf the candidate alone leaves — the joint's answer when the
    ;; response piece has no legal placement anywhere. Same currency, so
    ;; a candidate with a priced future and one without compare fairly.
    (define (leaf-score weights candidate-index)
      (let ((profile (candidate-profile candidate-index)))
        (- (+ (* (w-cleared weights) (min-of profile))
              (* (w-attack weights) (vector-ref *search-first-rows* candidate-index)))
           (+ (* (w-holes weights) (vector-ref *search-first-holes* candidate-index))
              (* (w-bumpiness weights) (bumpiness profile))
              (* (w-wells weights) (wells-sum profile *search-rows*))
              (* (w-roof weights) (roofline profile))))))

    ;; The indices of the top-K scored, still-eligible placements: K scans
    ;; of the score vector, each taking the best not yet taken. Answers
    ;; `(values elite complete?)` — complete? is #f when the scan ran
    ;; out before K were found (fewer than K placements are eligible).
    (define (top-k-indices k)
      (let extract ((n 0) (elite '()) (used '()))
        (if (or (>= n k) (>= (length used) *placements-per-piece*))
            (values (reverse elite) #t)
            (let scan ((candidate-index 0) (bi #f) (bs #f))
              (cond ((>= candidate-index *placements-per-piece*)
                     (if bi
                         (extract (+ n 1) (cons bi elite) (cons bi used))
                         (values (reverse elite) #f)))
                    ((and (vector-ref *search-scores* candidate-index)
                          (not (vector-ref *search-unreachable* candidate-index))
                          (not (member candidate-index used))
                          (or (not bs)
                              (> (vector-ref *search-scores* candidate-index) bs)))
                     (scan (+ candidate-index 1) candidate-index (vector-ref *search-scores* candidate-index)))
                    (else (scan (+ candidate-index 1) bi bs)))))))

    ;; The top-K scored, still-eligible placements, by score. Their
    ;; indices are the selection's domain; the ones without a priced
    ;; future become the pass-B work list. Fewer than K eligible
    ;; placements ends the search at once — nothing to look ahead to.
    (define (choose-top-candidates!)
      (set! *search-candidates-revision* *search-unreachable-revision*)
      (let-values (((elite complete?) (top-k-indices *lookahead-candidates*)))
        (set! *search-top-candidates* elite)
        (if (and complete? *search-lookahead?*)
            (let ((work (filter (lambda (candidate-index)
                                  (not (vector-ref *search-future-scores* candidate-index)))
                                elite)))
              (set! *search-pending-futures* work)
              (set! *search-next-response* 0)
              (set! *search-best-response* #f)
              (set! *search-phase* (if (null? work) (done) (futures))))
            (begin
              (set! *search-pending-futures* '())
              (set! *search-phase* (done))))))

    ;; Pass B: the head candidate's joint, budgeted — the next piece's
    ;; forty placements swept against the candidate's collapsed profile,
    ;; each priced as the final board it would leave. Refused responses
    ;; (out of bounds, poking out of the well) cost only the crossing. A
    ;; candidate with NO legal response keeps its own leaf as the joint:
    ;; the future taught it nothing, and the comparison stays fair.
    ;; One response placement, priced: the joint it would leave, or #f when
    ;; the response is refused (out of bounds, poking out of the well).
    (define (score-one-response! weights candidate-index response-index)
      (let* ((next-rotation (quotient response-index matrix-width))
             (next-column (remainder response-index matrix-width))
             (bounds (list-ref *search-bounds2* next-rotation)))
        (if (and (>= (+ next-column (car bounds)) 0)
                 (<= (+ next-column (cdr bounds))
                     (- (vector-length *search-hts*) 1)))
            (let* ((shape2 (list-ref *search-shapes2* next-rotation))
                   (next-landing-row (landing-row/from-heights shape2 next-column 0
                                         (candidate-profile candidate-index)
                                         rows: *search-rows*)))
              (if (or (not next-landing-row) (< next-landing-row 0))
                  #f
                  (joint-score weights candidate-index shape2 next-column next-landing-row)))
            #f)))

    ;; Pass B: the head candidate's joint, budgeted — the next piece's
    ;; forty placements swept against the candidate's collapsed profile,
    ;; each priced as the final board it would leave. Refused responses
    ;; (out of bounds, poking out of the well) cost only the crossing. A
    ;; candidate with NO legal response keeps its own leaf as the joint:
    ;; the future taught it nothing, and the comparison stays fair.
    ;;
    ;; #t when every pending future is priced, #f when the budget ran out
    ;; and the work list still owes.
    (define (score-lookahead! game weights budget)
      (if (null? *search-pending-futures*)
          #t
          (let ((candidate-index (car *search-pending-futures*)))
            (let loop ((scored 0) (response-index *search-next-response*))
              (cond ((>= response-index *placements-per-piece*)
                     (vector-set! *search-future-scores* candidate-index
                                  (or *search-best-response* (leaf-score weights candidate-index)))
                     (set! *search-pending-futures* (cdr *search-pending-futures*))
                     (set! *search-next-response* 0)
                     (set! *search-best-response* #f)
                     (if (null? *search-pending-futures*) #t #f))
                    ((>= scored budget)
                     (set! *search-next-response* response-index)
                     #f)
                    (else
                     (let ((joint (score-one-response! weights candidate-index response-index)))
                       (if (not joint)
                           (loop scored (+ response-index 1))
                           (begin
                             (when (or (not *search-best-response*)
                                       (> joint *search-best-response*))
                               (set! *search-best-response* joint))
                             (loop (+ scored 1) (+ response-index 1)))))))))))

    ;; The plan. With the future priced, the best JOINT over the elite —
    ;; the final two-piece board each candidate leads to, priced once in
    ;; the heuristic's own currency. Without it, the best raw score,
    ;; exactly as the one-ply planner always chose. #f when nothing is
    ;; eligible: every placement refused or killed.
    (define (choose-plan!)
      (let ((pick (if *search-lookahead?*
                      (lambda (candidate-index) (vector-ref *search-future-scores* candidate-index))
                      (lambda (candidate-index) (vector-ref *search-scores* candidate-index)))))
        (let loop ((rest *search-top-candidates*) (best #f))
          (if (null? rest)
              (if best (list (car best) (cadr best)) #f)
              (let* ((candidate-index (car rest))
                     (value (pick candidate-index)))
                (loop (cdr rest)
                      (if (or (not best) (> value (caddr best)))
                          (list (remainder candidate-index matrix-width) (quotient candidate-index matrix-width) value)
                          best)))))))

    ;; The next piece's shapes and their lateral bounds — pass B sweeps
    ;; them against pure profiles, so the bounds check is the planner's
    ;; own (the real board never sees the response piece).
    (define (build-next-shapes! game)
      (let ((next-piece (car (bag-peek (game-bag game) 1))))
        (set! *search-shapes2*
              (map (lambda (rotation) (piece-cells next-piece rotation)) (list 0 1 2 3)))
        (set! *search-bounds2*
              (map (lambda (shape)
                     (let loop ((cs shape) (lo 100) (hi -100))
                       (if (null? cs)
                           (cons lo hi)
                           (let ((dx (car (car cs))))
                             (loop (cdr cs) (min lo dx) (max hi dx))))))
                   *search-shapes2*))))

