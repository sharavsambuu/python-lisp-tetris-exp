;;; rules/pipeline/garbage.scm — included by rules/pipeline.scm: the opponent's arrow.


    ;; ------------------------------------------------------------------ ;;
    ;;  Garbage — the opponent's arrow                                     ;;
    ;; ------------------------------------------------------------------ ;;

    ;; `n` rows of garbage enter from the bottom, each with one hole column
    ;; drawn off the match's own bag stream — one Lehmer step per row, the
    ;; same generator the pieces shuffle from, so a seeded match replays
    ;; through garbage too: the holes and every shuffle after them are one
    ;; deterministic future. The bag's deal is untouched; only its stream
    ;; position advances.
    ;;
    ;; On a cheese board the ordering is: new garbage always sits *below*
    ;; the old — it enters from the bottom and lifts the cheese up, holes
    ;; and all.
    ;;
    ;; It refuses nothing and flips no phase: garbage is weather, not a
    ;; command. The falling piece rides the shift — the whole world moves
    ;; up together, so nothing new collides, and a piece pushed past the
    ;; ceiling is simply above the matrix, which the board's own law calls
    ;; free. The only consequence garbage can ever trigger is the ordinary
    ;; one: the next spawn that does not fit is the over phase — one
    ;; game-over path for every death.
    (define (receive-garbage state n)
      (cond ((not (and (exact? n) (integer? n) (>= n 0)))
             (error "receive-garbage: n must be a nonnegative exact integer" n))
            ((= n 0)
             (ok state))
            (else
             (let* ((holes
                  (let loop ((seed (bag-seed (game-bag state))) (i 0) (acc '()))
                    (if (>= i n)
                        (reverse acc)
                        (let ((seed* (next-seed seed)))
                          (loop seed* (+ i 1)
                                (cons (modulo seed* matrix-width) acc))))))
                 (board (board-raise (game-board state) holes))
                 (p (game-active-piece state))
                 (active
                  (if p
                      (make-piece (piece-kind p) (piece-x p)
                                    (- (piece-y p) n) (piece-rot p))
                      #f))
                 (bag (bag-advance (game-bag state) n)))
            (ok (with-event
                 (game-with state board: board active-piece: active bag: bag)
                 (garbage n)))))))

