;;; presentation/view/screens.scm — included by presentation/view.scm: the whole solo picture, per phase.

    ;; ---------------------------------------------------------------- ;;
    ;;  The whole picture, per phase                                     ;;
    ;; ---------------------------------------------------------------- ;;

    ;; Ghost visibility is the player's toggle (G), owned here because it is
    ;; presentation. The conductor flips it; the painter reads it.
    (define *ghost-visible?* #t)

    (define (show-ghost! on) (set! *ghost-visible?* on))
    (define (show-ghost?) *ghost-visible?*)

    (define (draw-playing-field! st ox side)
      (draw-well-at! ox)
      ;; Danger breathes on the frame: a stack four rows from the ceiling
      ;; pulses the well's border toward warn, faster as the end nears.
      ;; Painting re-arms the repaint gate (see `view-busy?`): the pulse
      ;; is sampled at ~15 fps, and the frames between are free.
      (when (danger-tint? st) (begin
            (set! *danger-paint-ms* 66)
            (draw-frame! (- ox 2) (- (lay board-y:) 2)
                         (+ (* matrix-width (lay cell:)) 3)
                         (+ (* matrix-height (lay cell:)) 3)
                         (mix-rgb (color frame:) (color warn:)
                                  (* 0.5 (+ 1.0 (sin (* 8 *effect-seconds*))))))))
      (draw-board-at! st ox)
      ;; The clear beam: bright bars across the rows the last clear took —
      ;; they decay with the flash, so a tetris burns longer than a single.
      ;; Each side wears its own beam.
      (let* ((beam-rows (if (eq? side 'right) *clear-beam-r-rows* *clear-beam-rows*))
             (beam-ms (if (eq? side 'right) *clear-beam-r-ms* *clear-beam-ms*))
             (trail-ms (if (eq? side 'right) *drop-trail-r-ms* *drop-trail-l-ms*))
             (trail-d (if (eq? side 'right) *drop-trail-r-rows* *drop-trail-l-rows*))
             (lock-ms (if (eq? side 'right) *lock-flash-r-ms* *lock-flash-l-ms*)))
        (when (and (> trail-ms 0) (> trail-d 0)) (let* ((t (/ trail-ms 160.0))
                   (cells (let ((tc (if (eq? side 'right)
                                        *drop-trail-r-cells*
                                        *drop-trail-l-cells*)))
                            (if (null? tc)
                                (if (game-active-piece st) (active-cells st) '())
                                tc)))
                   (tcol (mix-rgb (color bg:)
                                  (if (eq? side 'right)
                                      *drop-trail-r-color*
                                      *drop-trail-l-color*)
                                  (* 0.45 t)))
                   (csz (cell-size))
                   (cell-px (lay cell:)))
              (for-each
               (lambda (c)
                 (let* ((cx (car c))
                        (cy (max 0 (cdr c)))
                        (ey (min (- matrix-height 1) (+ cy trail-d)))
                        (span-px (* (max 1 (+ (- ey cy) 1)) cell-px)))
                   (draw-rect! (+ ox (* cx cell-px) 3)
                               (+ (lay board-y:) (* cy cell-px))
                               (max 2 (- csz 6))
                               span-px
                               tcol)))
               cells)))
        (when (> lock-ms 0) (draw-frame! (- ox 3) (- (lay board-y:) 3)
                         (+ (* matrix-width (lay cell:)) 5)
                         (+ (* matrix-height (lay cell:)) 5)
                         (color accent:)))
        (if (and (> beam-ms 0) (not (null? beam-rows)))
            (let ((w (* matrix-width (lay cell:)))
                  (psize (max 3 (quotient (* 6 beam-ms) 200))))
              (for-each (lambda (r)
                          (let ((ry (py r)))
                            (draw-rect! ox ry (- w 1) (cell-size) '(235 245 255))
                            (draw-rect! (+ ox 12) (+ ry 4) psize psize (color accent:))
                            (draw-rect! (+ ox (quotient w 2)) (+ ry 6) psize psize '(255 255 255))
                            (draw-rect! (+ ox (- w 18)) (+ ry 4) psize psize (color accent:))))
                        beam-rows))
            #f))
      (when (game-active-piece st) (let ((cells (active-cells st))
                (col (piece-color (piece-kind (game-active-piece st)))))
            (if (eq? side 'right)
                (begin (set! *last-drawn-r-cells* cells) (set! *last-r-color* col))
                (begin (set! *last-drawn-l-cells* cells) (set! *last-l-color* col)))
            (if *ghost-visible?* (draw-ghost-at! st ox) #f)
            (draw-cells-at! cells col ox)))      ;; The garbage meter, under the well: what just landed on this side,
      ;; while the warning burns.
      (let* ((g-ms (if (eq? side 'right) *garbage-r-ms* *garbage-l-ms*))
             (g-n (if (eq? side 'right) *garbage-r-n* *garbage-l-n*)))
        (if (and (> g-ms 0) (> g-n 0))
            (draw-text-fit! ox
                            (+ (lay board-y:) (* matrix-height (lay cell:)) 12)
                            (tr-fmt 'hud-garbage g-n)
                            20 (color warn:)
                            (- duel-window-width ox 8))
            #f))
      ;; The popup, over everything — the PLAYER's runs only: one
      ;; headline per side, and the opponent's combos read through their
      ;; beam and the garbage they send, not through text over their
      ;; well. Pops in big during the first fifth of its life, then fades
      ;; toward the veil's dark. The combo's type escalates with the run
      ;; — a five-link combo shouts larger than a two — so the size
      ;; itself reads how deep the run is; the b2b chain wears its own
      ;; color at its own size.
      (if (and (eq? side 'left) (> *combo-popup-ms* 0))
          (let* ((total (if (eq? *combo-popup-kind* 'b2b)
                            1100
                            (+ *combo-pop-ms* (* 100 (min 4 (- *combo-depth* 1))))))
                 (t (- 1.0 (/ *combo-popup-ms* total)))
                 (pop (max 0.0 (- 1.0 (* t 5.0))))
                 (base (if (eq? *combo-popup-kind* 'b2b)
                           24
                           (+ 20 (* 6 (min 4 (- *combo-depth* 1))))))
                 (size (min 44 (exact (round (* base (+ 1.0 (* 0.6 pop)))))))
                 (s (if (eq? *combo-popup-kind* 'b2b)
                        (tr 'popup-b2b)
                        (tr-fmt 'popup-combo *combo-depth*)))
                 (hot (if (eq? *combo-popup-kind* 'b2b) (color warn:) (color accent:)))
                 (rgb (mix-rgb '(16 16 24) hot (max 0.0 (- 1.0 (* t t)))))
                 (x (centered-x (lay board-x:)
                                (* matrix-width (lay cell:))
                                s size)))
            (draw-text! x (+ (lay board-y:) (cell-size) 4) s size rgb))
          #f))

    (define (draw-game! st)
      (clear-screen! (color bg:))
      (draw-hold! st)
      (draw-next! st)
      (draw-stats! st)
      (draw-hint!)
      (variant-match (game-phase st)
        ((title)
         (draw-well!)
         (draw-board! st)
         (draw-overlay!
          (list (list "SCHEME TETRIS" 34)
                (list "shs-python-scheme-dsl" 18)
                (list "" 12)
                (list (tr 'overlay-return-start) 22))))
        ((paused)
         (draw-playing-field! st (lay board-x:) 'left)
         (draw-overlay!
          (list (list (tr 'overlay-paused) 34)
                (list (tr 'overlay-p-resume) 20)
                (list (tr 'overlay-r-restart) 20)
                (list (tr 'overlay-esc-menu) 20))))
        ((won)
         (draw-playing-field! st (lay board-x:) 'left)
         (draw-overlay!
          (append (list (list (tr 'overlay-level-clear) 34)
                        (list (tr-fmt 'overlay-score (game-score st)) 22))
                  (if *new-best?*
                      (list (list (tr 'overlay-new-best) 20))
                      '())
                  (list (list (tr 'overlay-return-onward) 20)
                        (list (tr 'overlay-r-replay) 20)
                        (list (tr 'overlay-esc-menu) 20)))))
        ((over)
         (draw-playing-field! st (lay board-x:) 'left)
         (draw-overlay!
          (append (list (list (tr 'overlay-game-over) 34)
                        (list (tr-fmt 'overlay-score (game-score st)) 22)
                        (list (tr-fmt 'overlay-lines (game-lines st)) 22))
                  (if *new-best?*
                      (list (list (tr 'overlay-new-best) 20))
                      '())
                  (list (list (tr 'overlay-r-again) 20)
                        (list (tr 'overlay-esc-menu) 20)))))
        ((playing)
         (draw-playing-field! st (lay board-x:) 'left)))
      (apply-fx!)
      (present!))

