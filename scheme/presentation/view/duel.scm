;;; presentation/view/duel.scm — included by presentation/view.scm: the duel: two wells, one window.

    ;; ---------------------------------------------------------------- ;;
    ;;  The duel — two wells, one fight, on one window                    ;;
    ;; ---------------------------------------------------------------- ;;
    ;;
    ;; The left board is the player's: hold, stats, keys, the popup — the
    ;; whole solo picture, at the solo origin. The right board is the
    ;; persona's: a next-only panel (the AI does not hold), a name plate
    ;; so the fight has a face, and the same field at the duel origin.
    ;; The rails are per side (beam, meter); the flash and the shake are
    ;; the window's — one veil, one thud.

    (define (draw-opponent! st persona)
      (let* ((ox (lay duel-board-x:))
             (px (lay duel-panel-x:)))
        (draw-panel! px (tr 'hud-next))
        (let ((cx (+ px (quotient (lay panel-w:) 2))))
          (let loop ((names (bag-peek (game-bag st) 3)) (i 0))
            (if (null? names)
                #f
                (begin
                  (draw-preview! (car names)
                                 cx
                                 (+ 80 (* i 52))
                                 preview-mini-next
                                 (piece-color (car names)))
                  (loop (cdr names) (+ i 1))))))
        ;; The name plate: who you are fighting, and their line count —
        ;; the one number a duel reads at a glance. The count lives in
        ;; the NEXT panel under the previews, not at the well's origin:
        ;; painted there it landed INSIDE the opponent's board and the
        ;; falling cells drew over it.
        (draw-text-fit! ox 26
                        (persona-name persona)
                        22 (color accent:)
                        (- duel-window-width ox 8))
        (draw-text-fit! px 212
                        (tr-fmt 'overlay-lines (game-lines st))
                        18 (color dim:)
                        (- duel-window-width px 8))
        (draw-playing-field! st ox 'right)))

    (define (draw-duel! duel persona)
      (clear-screen! (color bg:))
      (let ((l (duel-left duel)))
        ;; The player's side is the whole solo picture: HOLD and NEXT both
        ;; tell them what the opponent's AI already knows.
        (draw-hold! l)
        (draw-next! l)
        (draw-stats! l)
        (draw-hint! rows: duel-command->key)
        (draw-playing-field! l (lay board-x:) 'left))
      (draw-opponent! (duel-right duel) persona)
      (variant-match (game-phase (duel-left duel))
        ((paused)
         (draw-overlay-sized!
          duel-window-width window-height
          (list (list (tr 'overlay-paused) 34)
                (list (tr 'overlay-p-resume) 20)
                (list (tr 'overlay-esc-forfeit) 20))))
        (else
         (if (duel-over? duel)
             (let* ((won (eq? (duel-winner duel) 'left))
                    (headline (if won
                                  (tr 'overlay-duel-won)
                                  (tr-fmt 'overlay-duel-lost
                                          (persona-name persona)))))
               (draw-overlay-sized!
                duel-window-width window-height
                (append (list (list headline 34)
                              (list (tr-fmt 'overlay-score
                                            (game-score (duel-left duel)))
                                    22)
                              (list (tr-fmt 'overlay-lines
                                            (game-lines (duel-left duel)))
                                    22))
                        (list (list (tr 'overlay-return-menu) 20)))))
             #f)))
      (apply-fx!)
      (present!))
