;;; presentation/view/board.scm — included by presentation/view.scm: the well: cells, board rects cache, ghost.

    ;; ---------------------------------------------------------------- ;;
    ;;  The pieces of the picture                                        ;;
    ;; ---------------------------------------------------------------- ;;

    (define (draw-cells-at! cells rgb ox)
      (let ((cell-px (cell-size)))
        (for-each (lambda (cell) (draw-rect! (+ ox (* (car cell) (lay cell:)) (shake-offset))
                                          (py (cdr cell)) cell-px cell-px rgb))
                  cells)))

    (define (draw-cells! cells rgb)
      (draw-cells-at! cells rgb (lay board-x:)))

    ;; The board, batched: one `draw-rects!` crossing for every settled
    ;; cell. Measured before the duel's layout was committed — 200 cells
    ;; as 200 `draw-rect!` crossings cost ~27ms (the crossing overhead,
    ;; not the paint); batched, ~2ms. The duel doubled the board count,
    ;; and a two-board worst case at the old rate was an 18fps frame.
    ;;
    ;; The batch bought the crossing; the *build* was the next tax: the
    ;; flat list is ~200 interpreted iterations per board per repaint,
    ;; and a duel repaints every frame. Boards are immutable values that
    ;; change only on a lock, a clear, or garbage — so the flat list is
    ;; cached against the board's identity (`eq?`, never `equal?`: a
    ;; deep compare would cost more than the rebuild), plus the origin.
    ;; A hit is one host crossing; a miss is the rebuild, and misses are
    ;; the game's events, not the frames.
    ;;
    ;; The shake is NOT in the key, and that is the lesson this cache
    ;; teaches twice. The first version keyed on the shake too — and the
    ;; shake decays through ~7 rounded values after every thud, so every
    ;; lock, clear, and garbage landing rebuilt both boards for the ~7
    ;; frames of the decay: measured, a live Blitz duel drew at 44ms a
    ;; frame, all of it rebuilds, all of it exactly when the fighting
    ;; was most intense. A uniform offset is not part of what a board
    ;; *is*; it rides the draw — `draw-rects!` takes the (dx dy) and
    ;; shifts while it paints, and the cache answers the board alone.
    (define *board-rects-cache-cap* 8)
    (define *board-rects-cache* '())

    (define (build-board-rects! game ox)
      (let* ((cell (lay cell:))
             (rect-size (- cell 1))
             (oy (lay board-y:)))
        (let loop ((entries (board-cells (game-board game))) (acc '()))
          (if (null? entries)
              (reverse acc)
              (let* ((entry (car entries))
                     (pos (car entry))
                     (rgb (piece-color (cdr entry)))
                     (x (+ ox (* (car pos) cell)))
                     (y (+ oy (* (cdr pos) cell))))
                ;; Push each entry BACKWARDS — (b g r h w y x) — so the
                ;; final `reverse` restores both the cell order and the
                ;; field order to (x y w h r g b). Pushing x before y here
                ;; transposed every settled cell: a horizontal I painted as
                ;; a vertical one, the whole board rotated ninety degrees.
                (loop (cdr entries)
                      (cons (caddr rgb)
                            (cons (cadr rgb)
                                  (cons (car rgb)
                                        (cons rect-size (cons rect-size (cons y (cons x acc)))))))))))))

    (define (board-rects! game ox)
      (let ((board (game-board game)))
        (let hit ((entries *board-rects-cache*))
          (cond ((null? entries)
                 (let ((flat (build-board-rects! game ox)))
                   (set! *board-rects-cache*
                         (cons (list board ox flat)
                               (if (>= (length *board-rects-cache*)
                                       *board-rects-cache-cap*)
                                   (cache-without-oldest *board-rects-cache*)
                                   *board-rects-cache*)))
                   flat))
                ((and (eq? (car (car entries)) board)
                      (= (cadr (car entries)) ox))
                 (caddr (car entries)))
                (else (hit (cdr entries)))))))

    (define (draw-board-at! game ox)
      (draw-rects! (board-rects! game ox)
                   (shake-x) (shake-y)))

    (define (draw-board! game)
      (draw-board-at! game (lay board-x:)))

    (define (draw-well-at! ox)
      (draw-frame! (- ox 2)
                   (- (lay board-y:) 2)
                   (+ (* matrix-width (lay cell:)) 3)
                   (+ (* matrix-height (lay cell:)) 3)
                   (color frame:)))

    (define (draw-well!)
      (draw-well-at! (lay board-x:)))

    ;; The ghost, from cached column heights: the drop scan costs ~3 ms
    ;; of interpreted calls and runs every frame on every board — the
    ;; O(cells) form reads the landing row off the heights, and the
    ;; heights are cached against the board's identity (a miss is a
    ;; lock, a clear, or garbage; a hit is an eq? test).
    (define *heights-cache* '())

    (define (cached-heights game)
      (let ((board (game-board game)))
        (let hit ((entries *heights-cache*))
          (cond ((null? entries)
                 (let ((hts (column-heights board)))
                   (set! *heights-cache*
                         (cons (cons board hts)
                               (if (> (length *heights-cache*) 4)
                                   (cache-without-oldest *heights-cache*)
                                   *heights-cache*)))
                   hts))
                ((eq? (car (car entries)) board) (cdr (car entries)))
                (else (hit (cdr entries)))))))

    (define (draw-ghost-at! game ox)
      ;; The heights form answers '() when the piece does not fit where it
      ;; stands (a transient), OR when the landing it computes is above the
      ;; piece (a pocket under an overhang: the column profile cannot see
      ;; the pocket). The scan form is the definition — fall back to it
      ;; whenever the piece actually fits at its current spot.
      (let* ((fast (ghost-cells/from-heights game (cached-heights game)))
             (cells (if (null? fast)
                        (let ((piece (game-active-piece game)))
                          (if (and piece
                                   (shape-fits-at?
                                    (game-board game)
                                    (piece-cells (piece-kind piece) (piece-rot piece))
                                    (piece-x piece) (piece-y piece)))
                              (ghost-cells game)
                              '()))
                        fast)))
        (if (null? cells)
            #f
            (draw-cells-at! cells (color ghost:) ox))))

    ;; A side panel: a dim slab and a label — the one shape the hold slot and
    ;; the queue share.
    (define (draw-panel! left label)
      (draw-rect! left 40 (lay panel-w:) 200 (color panel:))
      (draw-text! (+ left 8) 48 label 20 (color dim:)))

