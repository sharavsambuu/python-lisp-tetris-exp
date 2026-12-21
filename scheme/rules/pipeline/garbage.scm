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
    ;;
    ;; Contracted: `rows` is a nonnegative exact count — a caller typo, not
    ;; a domain refusal — and the answer is always ok: garbage never refuses.
    (define/contract (receive-garbage state rows)
      (requires (and (exact? rows) (integer? rows) (>= rows 0)))
      (ensures r (result-ok? r))
      (if (= rows 0)
          (ok state)
          (let* ((holes (garbage-holes (bag-seed (game-bag state)) rows))
                 (board (board-raise (game-board state) holes))
                 (piece (game-active-piece state))
                 (active
                  (if piece
                      (make-piece (piece-kind piece) (piece-x piece)
                                  (- (piece-y piece) rows) (piece-rot piece))
                      #f))
                 (bag (bag-advance (game-bag state) rows)))
            (ok (with-event
                 (game-with state board: board active-piece: active bag: bag)
                 (garbage rows))))))

    ;; The hole column of each of `rows` garbage rows: one Lehmer step per
    ;; row off the match's own bag stream, so the holes are drawn from the
    ;; same deterministic future the pieces are.
    (define (garbage-holes seed rows)
      (let loop ((seed seed) (i 0) (acc '()))
        (if (>= i rows)
            (reverse acc)
            (let ((seed* (next-seed seed)))
              (loop seed* (+ i 1) (cons (modulo seed* matrix-width) acc))))))

