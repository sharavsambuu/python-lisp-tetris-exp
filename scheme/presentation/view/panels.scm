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
                (norm (map (lambda (c)
                             (cons (- (car c) min-x) (- (cdr c) min-y)))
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
        (for-each (lambda (c)
                    (draw-rect! (+ x (* (car c) mini))
                                (+ y (* (cdr c) mini))
                                s s rgb))
                  cells)))

    (define (draw-hold! st)
      (draw-panel! (lay left-x:) (tr 'hud-hold))
      ;; The held piece itself, in its own color, centered in the slot —
      ;; and a swap lights the *shape* up, then the pulse decays, so the
      ;; player's eye lands where the state changed.
      (let ((name (game-hold st)))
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

    (define (draw-next! st)
      (draw-panel! (lay right-x:) (tr 'hud-next))
      ;; The queue as three real pieces, each centered on the panel's
      ;; midline — the same cells the board will spawn, in the colors it
      ;; will spawn them in. The midline read is hoisted; the loop body is
      ;; one table lookup, one quotient and four seam crossings.
      (let ((cx (+ (lay right-x:) (quotient (lay panel-w:) 2))))
        (let loop ((names (generator->list (gtake (bag-generator (game-bag st)) 3)))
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

    (define (draw-stats! st)
      (let ((x (lay left-x:))
            (cfg (game-config st)))
        (draw-text! x 268 (mode-title (mode-label cfg)) 18 (color accent:))
        (draw-text! x 300 (tr 'hud-score) 18 (color dim:))
        ;; The ticker's value, not the record's — a big clear rolls up
        ;; instead of snapping, and the busy flag keeps frames coming
        ;; until it lands.
        (draw-text! x 324 (number->string *displayed-score*) 28 (color text:))
        (draw-text! x 372 (tr 'hud-lines) 18 (color dim:))
        (draw-text! x 396 (number->string (game-lines st)) 28 (color text:))
        (draw-text! x 444 (tr 'hud-level) 18 (color dim:))
        (draw-text! x 468 (number->string (game-level st)) 28 (color text:))
        ;; The mode's own gauge: each way to play shows the number it is
        ;; played against — the ultra's countdown, the sprint's target, the
        ;; cheese's remaining dig.
        (variant-match (config-mode cfg)
          ((ultra)
           (draw-text-fit! x 530
                           (tr-fmt 'hud-time
                                   (time-remaining (game-elapsed-ms st) cfg))
                           22 (color warn:)
                           (- window-width x 8)))
          ((sprint)
           (draw-text-fit! x 530
                           (tr-fmt 'hud-target
                                   (game-lines st)
                                   (config-target-lines cfg))
                           22 (color accent:)
                           (- window-width x 8)))
          ((cheese)
           (draw-text-fit! x 530
                           (tr-fmt 'hud-garbage
                                   (garbage-count (game-board st)))
                           22 (color warn:)
                           (- window-width x 8)))
          (else #f))
        ;; The scoring chain, while it runs — under the NEXT panel.
        (let ((rx (+ (lay right-x:) 8)))
          (when (> (game-combo st) 0) (draw-text-fit! rx 268
                              (tr-fmt 'hud-combo (game-combo st))
                              20 (color accent:)
                              (- window-width rx 8)))
          (if (game-back-to-back? st)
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
      (let ((x (+ (lay right-x:) 8))
            (duel-rows? (not (eq? rows command->key))))
        (draw-text! x 330 (tr 'hud-keys) 16 (color dim:))
        (let loop ((ls rows) (i 0))
          (if (null? ls)
              #f
              (begin
                (draw-text-fit! x (+ 356 (* i 22))
                                (string-append (car (car ls))
                                               " "
                                               (tr (car (cdr (car ls)))))
                                16
                                (color dim:)
                                (if duel-rows?
                                    (- (lay duel-board-x:) x 8)
                                    (- window-width x 8)))
                (loop (cdr ls) (+ i 1)))))))

    (define (draw-overlay-sized! width height lines)
      ;; The veil covers the whole window and every line centres in the
      ;; FULL width — a hint line is wider than the well, and centring in
      ;; the well alone would push it into the panels. The line height is
      ;; the type size plus breathing room, so a tall title and a small
      ;; hint each take the space their own type asks for.
      (draw-rect! 0 0 width height '(10 10 16))
      (let ((total (let sum ((ls lines) (h 0))
                     (if (null? ls)
                         h
                         (sum (cdr ls)
                              (+ h (car (cdr (car ls))) 14)))))
            (w width))
        (let loop ((ls lines)
                   (y (max 24 (quotient (- height total) 2))))
          (if (null? ls)
              #f
              (let* ((spec (car ls))
                     (s (car spec))
                     (size (car (cdr spec)))
                     ;; Fit first, then centre at the FITTED size — a
                     ;; centre measured at base size lands off-centre
                     ;; (or negative) once the type shrinks to fit.
                     (sz (fit-size s size (- w 16)))
                     (x (centered-x 0 w s sz))
                     (active? (and (>= (string-length s) 2)
                                   (string=? (substring s 0 2) "> "))))
                (when active? (let* ((bar-w (min (- w 32) 440))
                           (bar-x (max 16 (quotient (- w bar-w) 2))))
                      (draw-rect! bar-x (- y 3) bar-w (+ size 6) (color panel:))))
                (when (> (string-length s) 0) (draw-text-fit! x y s size
                                    (if active? (color accent:) (color text:))
                                    (- w 16)))
                (loop (cdr ls) (+ y size 14)))))))

    ;; The solo screens keep the 640px window's shape. The duel passes its
    ;; own width: the window is 1088 there, and a veil that stopped at 640
    ;; left the opponent's half undimmed and the text centred over the
    ;; player's well alone.
    (define (draw-overlay! lines)
      (draw-overlay-sized! window-width window-height lines))

