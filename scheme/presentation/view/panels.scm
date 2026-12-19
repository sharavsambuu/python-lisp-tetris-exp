;;; presentation/view/panels.scm — included by presentation/view.scm: panels: hold, next, stats, keys, overlays.

    ;; ---------------------------------------------------------------- ;;
    ;;  Panel previews — real pieces, not spellings                      ;;
    ;; ---------------------------------------------------------------- ;;
    ;;
    ;; The HOLD and NEXT panels draw the piece itself: the same spawn cells
    ;; the board paints, at a smaller scale. The per-piece data is derived
    ;; once at load — the same discipline as geometry's `rotation-table`:
    ;; each piece's spawn cells normalized to a 0-anchored bounding box,
    ;; paired with the box width so centering is one quotient per repaint,
    ;; never a min/max scan per cell (§13.3: pay per epoch, not per frame).
    ;; A preview is at most 4 cells and there are four of them, so a
    ;; repaint pays ≤16 seam crossings here — a rounding error beside
    ;; `draw-board!`'s two hundred.
    (define preview-mini-hold 16)        ; the hold slot's cell size
    (define preview-mini-next 14)        ; the queue slots' cell size

    (define preview-shapes
      (map
       (lambda (name)
         (let* ((cells (piece-cells name 0))
                (min-x (let scan ((ls cells) (m 10))
                         (if (null? ls) m (scan (cdr ls) (min m (car (car ls)))))))
                (min-y (let scan ((ls cells) (m 10))
                         (if (null? ls) m (scan (cdr ls) (min m (cdr (car ls)))))))
                (max-x (let scan ((ls cells) (m 0))
                         (if (null? ls) m (scan (cdr ls) (max m (car (car ls)))))))
                (norm (map (lambda (cell)
                             (cons (- (car cell) min-x) (- (cdr cell) min-y)))
                           cells)))
           (cons name (cons (+ (- max-x min-x) 1) norm))))
       piece-names))

    ;; One mini piece: its normalized spawn cells at `mini` px, centered on
    ;; the panel midline `cx`, top edge at `y`, in `rgb`. Plain arithmetic
    ;; and hoisted reads — the panels repaint on every repaint, and a
    ;; `chain` or a per-cell `lay` in this loop would be §13.2 all over
    ;; again (the board paid 289ms for exactly that once).
    (define (draw-preview! name cx y mini rgb)
      (let* ((entry (cdr (assq name preview-shapes)))
             (w (car entry))
             (cells (cdr entry))
             (s (- mini 1))
             (x (- cx (quotient (* w mini) 2))))
        (for-each (lambda (cell)
                    (draw-rect! (+ x (* (car cell) mini))
                                (+ y (* (cdr cell) mini))
                                s s rgb))
                  cells)))

    (define (draw-hold! game)
      (draw-panel! (lay left-x:) (tr 'hud-hold))
      ;; The held piece itself, in its own color, centered in the slot —
      ;; and a swap lights the *shape* up, then the pulse decays, so the
      ;; player's eye lands where the state changed.
      (let ((name (game-hold game)))
        (if name
            (draw-preview! name
                           (+ (lay left-x:) (quotient (lay panel-w:) 2))
                           96
                           preview-mini-hold
                           (if (> *hold-pulse-ms* 0)
                               (mix-rgb (piece-color name)
                                        (color accent:)
                                        (min 1.0 (/ *hold-pulse-ms* 150)))
                               (piece-color name)))
            #f)))

    (define (draw-next! game)
      (draw-panel! (lay right-x:) (tr 'hud-next))
      ;; The queue as three real pieces, each centered on the panel's
      ;; midline — the same cells the board will spawn, in the colors it
      ;; will spawn them in. The midline read is hoisted; the loop body is
      ;; one table lookup, one quotient and four seam crossings.
      (let ((cx (+ (lay right-x:) (quotient (lay panel-w:) 2))))
        (let loop ((names (generator->list (gtake (bag-generator (game-bag game)) 3)))
                   (i 0))
          (if (null? names)
              #f
              (begin
                (draw-preview! (car names)
                               cx
                               (+ 80 (* i 52))
                               preview-mini-next
                               (piece-color (car names)))
                (loop (cdr names) (+ i 1)))))))

    (define (draw-stats! game)
      (let ((panel-x (lay left-x:))
            (config (game-config game)))
        (draw-text! panel-x 268 (mode-title (mode-label config)) 18 (color accent:))
        (draw-text! panel-x 300 (tr 'hud-score) 18 (color dim:))
        ;; The ticker's value, not the record's — a big clear rolls up
        ;; instead of snapping, and the busy flag keeps frames coming
        ;; until it lands.
        (draw-text! panel-x 324 (number->string *displayed-score*) 28 (color text:))
        (draw-text! panel-x 372 (tr 'hud-lines) 18 (color dim:))
        (draw-text! panel-x 396 (number->string (game-lines game)) 28 (color text:))
        (draw-text! panel-x 444 (tr 'hud-level) 18 (color dim:))
        (draw-text! panel-x 468 (number->string (game-level game)) 28 (color text:))
        ;; The mode's own gauge: each way to play shows the number it is
        ;; played against — the ultra's countdown, the sprint's target, the
        ;; cheese's remaining dig.
        (variant-match (config-mode config)
          ((ultra)
           (draw-text-fit! panel-x 530
                           (tr-fmt 'hud-time
                                   (time-remaining (game-elapsed-ms game) config))
                           22 (color warn:)
                           (- window-width panel-x 8)))
          ((sprint)
           (draw-text-fit! panel-x 530
                           (tr-fmt 'hud-target
                                   (game-lines game)
                                   (config-target-lines config))
                           22 (color accent:)
                           (- window-width panel-x 8)))
          ((cheese)
           (draw-text-fit! panel-x 530
                           (tr-fmt 'hud-garbage
                                   (garbage-count (game-board game)))
                           22 (color warn:)
                           (- window-width panel-x 8)))
          (else #f))
        ;; The scoring chain, while it runs — under the NEXT panel.
        (let ((rx (+ (lay right-x:) 8)))
          (when (> (game-combo game) 0) (draw-text-fit! rx 268
                              (tr-fmt 'hud-combo (game-combo game))
                              20 (color accent:)
                              (- window-width rx 8)))
          (if (game-back-to-back? game)
              (draw-text-fit! rx 296 (tr 'hud-b2b) 18 (color warn:)
                              (- window-width rx 8))
              #f))))

    ;; The duel's keys: the match controls the player actually owns there.
    ;; The solo-only rows (the AI and pacing-director toggles, restart) are
    ;; inert during a fight, so advertising them would lie — the same reason
    ;; the event filter drops them before they reach the left match.
    (define duel-command->key
      '(("left/right" key-move)
        ("down" key-soft-drop)
        ("up / x" key-rotate-cw)
        ("z" key-rotate-ccw)
        ("space" key-hard-drop)
        ("shift / c" key-hold)
        ("g" key-ghost-on-off)
        ("p" key-pause)))

    (define* (draw-hint! (rows: rows command->key))
      ;; The keys, as data — every row of the table is drawn: the solo table
      ;; is twelve rows at 22px pitch (356 .. 598, inside the 640 window),
      ;; and the duel's own eight-row list uses the same pitch. A row's
      ;; second column is its LOCALE KEY (commands.scm carries it), so the
      ;; translation is one `tr` at display time; the key column stays the
      ;; host's key names in every locale. The duel passes its own row list
      ;; (`duel-command->key`) so the panel never advertises a control the
      ;; fight ignores — and its own width: the player's panel ends where
      ;; the opponent's well begins, so a long Mongolian label must shrink,
      ;; not paint across the right board.
      (let ((panel-x (+ (lay right-x:) 8))
            (duel-rows? (not (eq? rows command->key))))
        (draw-text! panel-x 330 (tr 'hud-keys) 16 (color dim:))
        (let loop ((remaining rows) (i 0))
          (if (null? remaining)
              #f
              (begin
                (draw-text-fit! panel-x (+ 356 (* i 22))
                                (string-append (car (car remaining))
                                               " "
                                               (tr (car (cdr (car remaining)))))
                                16
                                (color dim:)
                                (if duel-rows?
                                    (- (lay duel-board-x:) panel-x 8)
                                    (- window-width panel-x 8)))
                (loop (cdr remaining) (+ i 1)))))))

    ;; The overlay's total height: each line takes its type size plus
    ;; breathing room (14), so a tall title and a small hint each take the
    ;; space their own type asks for.
    (define (overlay-height lines)
      (let sum ((remaining lines) (total 0))
        (if (null? remaining)
            total
            (sum (cdr remaining) (+ total (cadr (car remaining)) 14)))))

    ;; One overlay line at `y`: its backing bar when it is the cursor line
    ;; (the "> " mark), then the text, fitted to the window and centred.
    (define (draw-overlay-line! spec y fit-width)
      (let* ((text (car spec))
             (size (cadr spec))
             ;; Fit first, then centre at the FITTED size — a centre
             ;; measured at base size lands off-centre (or negative) once
             ;; the type shrinks to fit.
             (fitted-size (fit-size text size (- fit-width 16)))
             (centered (centered-x 0 fit-width text fitted-size))
             (active? (and (>= (string-length text) 2)
                           (string=? (substring text 0 2) "> "))))
        (when active?
          (let* ((bar-w (min (- fit-width 32) 440))
                 (bar-x (max 16 (quotient (- fit-width bar-w) 2))))
            (draw-rect! bar-x (- y 3) bar-w (+ size 6) (color panel:))))
        (when (> (string-length text) 0)
          (draw-text-fit! centered y text size
                          (if active? (color accent:) (color text:))
                          (- fit-width 16)))))

    (define (draw-overlay-sized! width height lines)
      ;; The veil covers the whole window and every line centres in the
      ;; FULL width — a hint line is wider than the well, and centring in
      ;; the well alone would push it into the panels. The line height is
      ;; the type size plus breathing room, so a tall title and a small
      ;; hint each take the space their own type asks for.
      (draw-rect! 0 0 width height '(10 10 16))
      (let ((fit-width width))
        (let loop ((remaining lines)
                   (y (max 24 (quotient (- height (overlay-height lines)) 2))))
          (if (null? remaining)
              #f
              (begin
                (draw-overlay-line! (car remaining) y fit-width)
                (loop (cdr remaining) (+ y (cadr (car remaining)) 14)))))))

    ;; The solo screens keep the 640px window's shape. The duel passes its
    ;; own width: the window is 1088 there, and a veil that stopped at 640
    ;; left the opponent's half undimmed and the text centred over the
    ;; player's well alone.
    (define (draw-overlay! lines)
      (draw-overlay-sized! window-width window-height lines))

