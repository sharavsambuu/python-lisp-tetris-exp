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

    (define (draw-opponent! game persona)
      (let* ((origin-x (lay duel-board-x:))
             (panel-x (lay duel-panel-x:)))
        (draw-panel! panel-x (tr 'hud-next))
        (let ((column (+ panel-x (quotient (lay panel-w:) 2))))
          (let loop ((names (bag-peek (game-bag game) 3)) (i 0))
            (if (null? names)
                #f
                (begin
                  (draw-preview! (car names)
                                 column
                                 (+ 80 (* i 52))
                                 preview-mini-next
                                 (piece-color (car names)))
                  (loop (cdr names) (+ i 1))))))
        ;; The name plate: who you are fighting, and their line count —
        ;; the one number a duel reads at a glance. The count lives in
        ;; the NEXT panel under the previews, not at the well's origin:
        ;; painted there it landed INSIDE the opponent's board and the
        ;; falling cells drew over it.
        (draw-text-fit! origin-x 26
                        (persona-name persona)
                        22 (color accent:)
                        (- duel-window-width origin-x 8))
        (draw-text-fit! panel-x 212
                        (tr-fmt 'overlay-lines (game-lines game))
                        18 (color dim:)
                        (- duel-window-width panel-x 8))
        (draw-playing-field! game origin-x (right-side))))

    (define (draw-duel! duel persona)
      (clear-screen! (color bg:))
      (let ((left (duel-left duel)))
        ;; The player's side is the whole solo picture: HOLD and NEXT both
        ;; tell them what the opponent's AI already knows.
        (draw-hold! left)
        (draw-next! left)
        (draw-stats! left)
        (draw-hint! rows: duel-command->key)
        (draw-playing-field! left (lay board-x:) (left-side)))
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
             (let* ((won (variant-match (duel-winner duel)
                            ((left-won) #t)
                            (else #f)))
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
