;;; rules/pipeline/probes.scm — included by rules/pipeline.scm: pure probes.

    ;; ------------------------------------------------------------------ ;;
    ;;  Pure probes — reads the view and the tests need, no transitions    ;;
    ;; ------------------------------------------------------------------ ;;

    ;; The row test, hoisted: the piece's relative shape is read once
    ;; from the rotation table, and each candidate row is four
    ;; `cell-free?` calls — no cell list is built per row. The scan
    ;; below used to rebuild the shape through `cells-at` for every
    ;; row of the fall: ~4 ms a ghost, twice a frame in a duel, and
    ;; the AI's placement probe paid the same tax 40 times a piece.
    (define (shape-fits-at? b shape x y)
      (let loop ((cells shape))
        (cond ((null? cells) #t)
              ((cell-free? b (+ x (car (car cells))) (+ y (cdr (car cells))))
               (loop (cdr cells)))
              (else #f))))

    ;; How many rows the active piece can still fall.
    (define (drop-distance state)
      (let ((p (game-active-piece state)))
        (if (not p)
            0
            (let ((shape (piece-cells (piece-kind p) (piece-rot p)))
                  (b (game-board state)))
              (let loop ((d 1))
                (if (shape-fits-at? b shape (piece-x p) (+ (piece-y p) d))
                    (loop (+ d 1))
                    (- d 1)))))))

    ;; Where the piece would land, as cells — the ghost's shadow.
    (define (ghost-cells state)
      (let ((p (game-active-piece state)))
        (if (not p)
            '()
            (cells-at (piece-kind p) (piece-rot p)
                      (piece-x p)
                      (+ (piece-y p) (drop-distance state))))))

    ;; Where the piece is right now.
    (define (active-cells state)
      (let ((p (game-active-piece state)))
        (if (not p)
            '()
            (cells-at (piece-kind p) (piece-rot p)
                      (piece-x p) (piece-y p)))))

