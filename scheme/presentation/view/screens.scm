;;; presentation/view/screens.scm — included by presentation/view.scm: the whole solo picture, per phase.

    ;; ---------------------------------------------------------------- ;;
    ;;  The whole picture, per phase                                     ;;
    ;; ---------------------------------------------------------------- ;;

    ;; Ghost visibility is the player's toggle (G), owned here because it is
    ;; presentation. The conductor flips it; the painter reads it.
    (define *ghost-visible?* #t)

    (define (show-ghost! on) (set! *ghost-visible?* on))
    (define (show-ghost?) *ghost-visible?*)

    ;; The danger pulse: a stack four rows from the ceiling breathes the
    ;; well's border toward warn, faster as the end nears. Painting re-arms
    ;; the repaint gate (see `view-busy?`): the pulse is sampled at ~15 fps,
    ;; and the frames between are free.
    (define (draw-danger-tint! game ox)
      (when (danger-tint? game)
        (set! *danger-paint-ms* 66)
        (draw-frame! (- ox 2) (- (lay board-y:) 2)
                     (+ (* matrix-width (lay cell:)) 3)
                     (+ (* matrix-height (lay cell:)) 3)
                     (mix-rgb (color frame:) (color warn:)
                              (* 0.5 (+ 1.0 (sin (* 8 *effect-seconds*))))))))

    ;; The clear beam: bright bars across the rows the last clear took --
    ;; they decay with the flash, so a tetris burns longer than a single.
    ;; Each side wears its own beam.
    (define (draw-clear-beam! ox rail)
      (let ((beam-ms (rail-beam-ms rail))
            (beam-rows (rail-beam-rows rail)))
        (when (and (> beam-ms 0) (not (null? beam-rows)))
          (let ((width (* matrix-width (lay cell:)))
                (psize (max 3 (quotient (* 6 beam-ms) 200))))
            (for-each (lambda (beam-row)
                        (let ((ry (py beam-row)))
                          (draw-rect! ox ry (- width 1) (cell-size) '(235 245 255))
                          (draw-rect! (+ ox 12) (+ ry 4) psize psize (color accent:))
                          (draw-rect! (+ ox (quotient width 2)) (+ ry 6) psize psize '(255 255 255))
                          (draw-rect! (+ ox (- width 18)) (+ ry 4) psize psize (color accent:))))
                      beam-rows)))))

    ;; The drop trail: the last-drawn cells stretched downward by how far the
    ;; piece fell, fading over 160 ms.
    (define (draw-drop-trail! game ox rail)
      (let ((trail-ms (rail-drop-trail-ms rail))
            (trail-d (rail-drop-trail-rows rail)))
        (when (and (> trail-ms 0) (> trail-d 0))
          (let* ((fade (/ trail-ms 160.0))
                 (cells (let ((trail-cells (rail-drop-trail-cells rail)))
                          (if (null? trail-cells)
                              (if (game-active-piece game) (active-cells game) '())
                              trail-cells)))
                 (tcol (mix-rgb (color bg:)
                                (rail-drop-trail-color rail)
                                (* 0.45 fade)))
                 (csz (cell-size))
                 (cell-px (lay cell:)))
            (for-each
             (lambda (cell)
               (let* ((column (car cell))
                      (cell-row (max 0 (cdr cell)))
                      (end-row (min (- matrix-height 1) (+ cell-row trail-d)))
                      (span-px (* (max 1 (+ (- end-row cell-row) 1)) cell-px)))
                 (draw-rect! (+ ox (* column cell-px) 3)
                             (+ (lay board-y:) (* cell-row cell-px))
                             (max 2 (- csz 6))
                             span-px
                             tcol)))
             cells)))))

    ;; The lock flash: one accent frame around the well for a moment after a
    ;; piece settles.
    (define (draw-lock-flash! ox rail)
      (when (> (rail-lock-flash-ms rail) 0)
        (draw-frame! (- ox 3) (- (lay board-y:) 3)
                     (+ (* matrix-width (lay cell:)) 5)
                     (+ (* matrix-height (lay cell:)) 5)
                     (color accent:))))

    ;; The active piece (ghost first, then the cells), remembering what was
    ;; drawn: the drop trail copies exactly these cells.
    (define (draw-active-piece! game ox side)
      (when (game-active-piece game)
        (let* ((cells (active-cells game))
               (col (piece-color (piece-kind (game-active-piece game))))
               (rail (side-rail side)))
          (set-rail-last-drawn-cells! rail cells)
          (set-rail-last-color! rail col)
          (if *ghost-visible?* (draw-ghost-at! game ox) #f)
          (draw-cells-at! cells col ox))))

    ;; The garbage meter, under the well: what just landed on this side,
    ;; while the warning burns.
    (define (draw-garbage-meter! ox side rail)
      (let ((g-ms (rail-garbage-ms rail))
            (g-n (rail-garbage-n rail)))
        (when (and (> g-ms 0) (> g-n 0))
          (draw-text-fit! ox
                          (+ (lay board-y:) (* matrix-height (lay cell:)) 12)
                          (tr-fmt 'hud-garbage g-n)
                          20 (color warn:)
                          (- duel-window-width ox 8)))))

    ;; The popup, over everything — the PLAYER's runs only: one headline per
    ;; side, and the opponent's combos read through their beam and the
    ;; garbage they send, not through text over their well. Pops in big
    ;; during the first fifth of its life, then fades toward the veil's
    ;; dark. The combo's type escalates with the run — a five-link combo
    ;; shouts larger than a two — so the size itself reads how deep the run
    ;; is; the b2b chain wears its own color at its own size.
    (define (draw-combo-popup! side)
      (when (and (left-side? side) (> *combo-popup-ms* 0))
        (let* ((b2b? (variant-match *combo-popup-kind*
                       ((b2b-popup) #t)
                       (else #f)))
               (total (if b2b?
                          1100
                          (+ *combo-pop-ms* (* 100 (min 4 (- *combo-depth* 1))))))
               (fade (- 1.0 (/ *combo-popup-ms* total)))
               (pop (max 0.0 (- 1.0 (* fade 5.0))))
               (base (if b2b?
                         24
                         (+ 20 (* 6 (min 4 (- *combo-depth* 1))))))
               (size (min 44 (exact (round (* base (+ 1.0 (* 0.6 pop)))))))
               (s (if b2b?
                      (tr 'popup-b2b)
                      (tr-fmt 'popup-combo *combo-depth*)))
               (hot (if b2b? (color warn:) (color accent:)))
               (rgb (mix-rgb '(16 16 24) hot (max 0.0 (- 1.0 (* fade fade)))))
               (x (centered-x (lay board-x:)
                              (* matrix-width (lay cell:))
                              s size)))
          (draw-text! x (+ (lay board-y:) (cell-size) 4) s size rgb))))

    ;; One side's well, whole: the frame, the settled cells, the effects that
    ;; ride on it, the piece and its ghost, the meters and the popup.
    (define (draw-playing-field! game ox side)
      (let ((rail (side-rail side)))
        (draw-well-at! ox)
        (draw-danger-tint! game ox)
        (draw-board-at! game ox)
        (draw-drop-trail! game ox rail)
        (draw-lock-flash! ox rail)
        (draw-clear-beam! ox rail)
        (draw-active-piece! game ox side)
        (draw-garbage-meter! ox side rail)
        (draw-combo-popup! side)))

    (define (draw-game! game)
      (clear-screen! (color bg:))
      (draw-hold! game)
      (draw-next! game)
      (draw-stats! game)
      (draw-hint!)
      (variant-match (game-phase game)
        ((title)
         (draw-well!)
         (draw-board! game)
         (draw-overlay!
          (list (list "SCHEME TETRIS" 34)
                (list "shs-python-scheme-dsl" 18)
                (list "" 12)
                (list (tr 'overlay-return-start) 22))))
        ((paused)
         (draw-playing-field! game (lay board-x:) (left-side))
         (draw-overlay!
          (list (list (tr 'overlay-paused) 34)
                (list (tr 'overlay-p-resume) 20)
                (list (tr 'overlay-r-restart) 20)
                (list (tr 'overlay-esc-menu) 20))))
        ((won)
         (draw-playing-field! game (lay board-x:) (left-side))
         (draw-overlay!
          (append (list (list (tr 'overlay-level-clear) 34)
                        (list (tr-fmt 'overlay-score (game-score game)) 22))
                  (if *new-best?*
                      (list (list (tr 'overlay-new-best) 20))
                      '())
                  (list (list (tr 'overlay-return-onward) 20)
                        (list (tr 'overlay-r-replay) 20)
                        (list (tr 'overlay-esc-menu) 20)))))
        ((over)
         (draw-playing-field! game (lay board-x:) (left-side))
         (draw-overlay!
          (append (list (list (tr 'overlay-game-over) 34)
                        (list (tr-fmt 'overlay-score (game-score game)) 22)
                        (list (tr-fmt 'overlay-lines (game-lines game)) 22))
                  (if *new-best?*
                      (list (list (tr 'overlay-new-best) 20))
                      '())
                  (list (list (tr 'overlay-r-again) 20)
                        (list (tr 'overlay-esc-menu) 20)))))
        ((playing)
         (draw-playing-field! game (lay board-x:) (left-side))))
      (apply-fx!)
      (present!))

