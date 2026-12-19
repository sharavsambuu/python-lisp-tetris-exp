;;; domain/board.scm — (tetris board)
;;;
;;; The grid, and nothing but the grid. A board is an immutable value: a vector
;;; of rows, a row a vector of #f or a piece-name symbol. Nothing here mutates
;;; a board in place — "place" and "clear" answer a *new* board — because a
;;; whole session is a value you can hold, snapshot, and replay.
;;;
;;; Reads over the grid are folds (SRFI 1): full rows, column heights, the
;;; settled cells a painter wants. Collision knows the walls, the floor, and
;;; the *absence* of a ceiling: a cell above row 0 is free, which is what lets
;;; a piece spawn partly above the matrix.

(define-library (tetris board)
  (import (scheme base)
          (rename (srfi 1) (map srfi-1:map) (for-each srfi-1:for-each))
          (tetris contract) (tetris geometry))
  (export make-board
          board-ref
          cell-free?
          cells-fit?
          board-place
          full-rows
          board-clear
          garbage-row
          board-raise
          column-heights
          board-cells
          board-empty?)

  ;; The `define/contract` macro, in this library's own scope (a macro
  ;; defined in another library cannot expand here).
  (include "../core/contract/macro.scm")

  (begin
    (define (empty-row) (make-vector matrix-width #f))

    (define (make-board)
      ;; Distinct rows on purpose: `make-vector`'s fill would alias ONE
      ;; empty row across all twenty, and a future direct `vector-set!`
      ;; would write through every row at once. Writes still go through
      ;; `board-copy`, but the fresh value starts honest.
      (vector-map (lambda (_) (empty-row))
                  (make-vector matrix-height #f)))

    ;; A new board sharing nothing: every row is copied too, so a placement
    ;; can never leak into a previous snapshot.
    (define (board-copy board)
      (vector-map (lambda (row) (vector-copy row)) board))

    (define (board-ref board x y)
      (vector-ref (vector-ref board y) x))

    ;; The one occupancy question every other read reduces to. Outside the
    ;; side walls or below the floor is *not* free; above the ceiling is.
    (define (cell-free? board x y)
      (cond ((or (< x 0) (>= x matrix-width)) #f)
            ((>= y matrix-height) #f)
            ((< y 0) #t)
            (else (not (board-ref board x y)))))

    (define (cells-fit? board cells)
      (every (lambda (cell) (cell-free? board (car cell) (cdr cell))) cells))

    ;; The settled board with one piece merged in. Pure: rows are copied, the
    ;; input board is untouched.
    ;;
    ;; Contracted: the name is a piece (or the garbage mark `'g`), every
    ;; cell's column is inside the well — the two ways this function
    ;; could otherwise write outside a row — and the answer is always a
    ;; fresh board (never the input).
    (define/contract (board-place board name cells)
      (requires (memq name (cons 'g piece-names))
                (every (lambda (cell)
                         (and (exact-integer? (car cell))
                              (>= (car cell) 0)
                              (< (car cell) matrix-width)))
                       cells))
      (ensures r (not (eq? r board)))
      (let ((fresh (board-copy board)))
        (for-each
         (lambda (cell)
           (let ((x (car cell)) (y (cdr cell)))
             ;; Only settled rows take ink; above the ceiling and below the
             ;; floor there is nothing to write on.
             (if (and (>= y 0) (< y matrix-height))
                 (vector-set! (vector-ref fresh y) x name)
                 #f)))
         cells)
        fresh))

    ;; The indices of the full rows, oldest first — a fold that carries both
    ;; the index and the answer.
    (define (full-rows board)
      (reverse
       (cdr
        (fold (lambda (row acc)
                (let ((row-index (car acc)) (full (cdr acc)))
                  (if (every (lambda (cell) (not (eq? cell #f)))
                             (vector->list row))
                      (cons (+ row-index 1) (cons row-index full))
                      (cons (+ row-index 1) full))))
              (cons 0 '())
              (vector->list board)))))

    ;; The board with every full row collapsed away and empty rows added on
    ;; top. Answers two values: the new board, and how many rows went.
    ;;
    ;; `rows` may be passed when the caller already knows them (the lock
    ;; path computes `full-rows` for the journal): the row scan runs once,
    ;; and a board with no full rows comes back as the SAME value (`eq?`) —
    ;; no allocation for a sterile lock.
    (define (board-clear board . maybe-rows)
      (let* ((full (if (null? maybe-rows) (full-rows board) (car maybe-rows)))
             (cleared-count (length full)))
        (if (= cleared-count 0)
            (values board 0)
            (let* ((keep
                    (let loop ((i 0) (ys (vector->list board)) (acc '()))
                      (if (null? ys)
                          acc
                          (loop (+ i 1) (cdr ys)
                                (if (memv i full)
                                    acc
                                    (cons (car ys) acc))))))
                   (fresh (make-board)))
              (let loop ((rows* keep) (i (- matrix-height 1)))
                (if (null? rows*)
                    #t
                    (begin
                      (vector-set! fresh i (car rows*))
                      (loop (cdr rows*) (- i 1)))))
              (values fresh cleared-count)))))

    ;; A row of garbage: every column inked, one hole at `hole`. The 'g
    ;; name is the settled garbage cell every reader already speaks — the
    ;; cheese rows are 'g, and `garbage-count` folds over exactly it.
    (define (garbage-row hole)
      (let ((row (make-vector matrix-width 'g)))
        (vector-set! row hole #f)
        row))

    ;; The board with garbage pushed in from the bottom, one row per column
    ;; in `holes` (bottom-first). Everything settled shifts up by that many
    ;; rows; whatever the shift pushes past the ceiling falls off the top —
    ;; the caller reads a top-out from the next spawn refusal, not from
    ;; here. Pure like its siblings: the input board is untouched, and the
    ;; shifted rows are shared the way `board-clear` shares its keeps.
    (define (board-raise board holes)
      (let ((pushed-count (length holes))
            (fresh (make-board)))
        (let loop ((y 0))
          (if (< y matrix-height)
              (begin
                (if (< y pushed-count)
                    (vector-set! fresh (- matrix-height 1 y)
                                 (garbage-row (list-ref holes y)))
                    (vector-set! fresh (- y pushed-count)
                                 (vector-ref board y)))
                (loop (+ y 1)))))
        fresh))

    ;; The settled height of each column — the shape a score sees.
    (define (column-heights board)
      (let ((heights (make-vector matrix-width 0)))
        (let loop-y ((y 0))
          (if (< y matrix-height)
              (begin
                (let loop-x ((x 0))
                  (if (< x matrix-width)
                      (begin
                        ;; The first settled cell seen from the top is the
                        ;; column's height; later (lower) ones leave it be.
                        (when (and (not (eq? (board-ref board x y) #f))
                                 (= (vector-ref heights x) 0)) (vector-set! heights x (- matrix-height y)))
                        (loop-x (+ x 1)))))
                (loop-y (+ y 1)))))
        heights))

    ;; The settled cells as (x . y . name)... no — as ((x y) . name) pairs the
    ;; painter can destructure: the board flattened into data.
    (define (board-cells b)
      (let loop-y ((y 0) (acc '()))
        (if (>= y matrix-height)
            (reverse acc)
            (let loop-x ((x 0) (acc acc))
              (if (>= x matrix-width)
                  (loop-y (+ y 1) acc)
                  (loop-x (+ x 1)
                          (let ((cell (board-ref b x y)))
                            (if (eq? cell #f)
                                acc
                                (cons (cons (cons x y) cell) acc)))))))))

    (define (board-empty? b)
      (every (lambda (row)
               (every (lambda (cell) (eq? cell #f)) (vector->list row)))
             (vector->list b)))))
