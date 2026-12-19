;;; presentation/view/layout.scm — included by presentation/view.scm: layout, palette, fit cache, text helpers.

    ;; ---------------------------------------------------------------- ;;
    ;;  Layout and palette                                               ;;
    ;; ---------------------------------------------------------------- ;;

    (define layout
      (list (cons cell: 26)
            (cons board-x: 190)
            (cons board-y: 60)
            (cons left-x: 24)
            (cons right-x: 476)
            (cons panel-w: 140)
            ;; The duel's right well starts clear of the player's NEXT
            ;; panel (476 + 140 = 616): the frame's 2px lip begins at 622.
            (cons duel-board-x: 624)
            (cons duel-panel-x: 896)))

    ;; `lay` and `color` are assq walks over constant tables — and they
    ;; are called per cell, per shape, per text, on every repaint:
    ;; ~1.5k walks a duel frame, measured. One-entry memos: the hot
    ;; keys repeat within a frame (cell:, board-x:, text:), and a miss
    ;; is the walk the code always paid. The tables never change, so
    ;; the memos never go stale.
    (define *lay-memo* (cons #f #f))
    (define (lay key)
      (if (eq? (car *lay-memo*) key)
          (cdr *lay-memo*)
          (let ((value (cdr (assq key layout))))
            (set-car! *lay-memo* key)
            (set-cdr! *lay-memo* value)
            value)))

    (define *color-memo* (cons #f #f))
    (define (color key)
      (if (eq? (car *color-memo*) key)
          (cdr *color-memo*)
          (let ((value (cdr (assq key colors))))
            (set-car! *color-memo* key)
            (set-cdr! *color-memo* value)
            value)))

    ;; The piece's color is a string->keyword conversion plus the walk,
    ;; paid per settled cell on a board rebuild — the memo keeps the
    ;; last name, and piece names cluster (four cells of one piece).
    (define *piece-color-memo* (cons #f #f))
    (define (piece-color name)
      (if (eq? (car *piece-color-memo*) name)
          (cdr *piece-color-memo*)
          (let ((value (color (string->keyword (symbol->string name)))))
            (set-car! *piece-color-memo* name)
            (set-cdr! *piece-color-memo* value)
            value)))

    (define window-width 640)
    (define window-height 640)

    ;; The duel's window: two full-size wells and their panels do not fit
    ;; 640 — measured before this layout was committed (§ plan 5a): one
    ;; full board painted through `draw-rect!` crossings cost ~27ms, so
    ;; two boards needed the batch painter AND the wider window. The
    ;; conductor re-opens the window when a duel starts and when it ends;
    ;; solo play and the menus keep the original 640.
    (define duel-window-width 1088)

    (define colors
      (list (cons i: '(0 200 200))
            (cons o: '(210 200 40))
            (cons t: '(180 60 190))
            (cons s: '(60 200 60))
            (cons z: '(210 60 60))
            (cons j: '(60 90 220))
            (cons l: '(230 150 30))
            (cons g: '(120 120 132))
            (cons bg: '(16 16 22))
            (cons panel: '(32 32 44))
            (cons frame: '(110 110 135))
            (cons ghost: '(58 58 78))
            (cons text: '(232 232 232))
            (cons dim: '(150 150 165))
            (cons accent: '(90 220 200))
            (cons warn: '(240 120 90))))

    ;; The mode's display name: the domain's label is the stable *key* (the
    ;; bests table is keyed by it), the locale map owns the spelling shown.
    (define (mode-title label)
      (tr-or (string->symbol (string-append "mode-" label)) label))

    ;; A locale's spellings differ in length, and the panels do not move —
    ;; so the TYPE scales, never the text: shrink the size until the
    ;; string fits its budget (floored at 10, so a pathological string
    ;; degrades to small type, not to nothing). `text-width` is one
    ;; cached-font measurement; the loop runs only while the string still
    ;; overflows, and only on frames that paint it.
    ;; The fit cache: a hash table keyed by `(s size max-w)` (the cache was
    ;; an assoc list flushed wholesale past 48 entries; the table answers
    ;; in O(1) and is replaced, not mutated, when it outgrows its bound).
    (define *fit-cache* (make-hash-table equal?))
    (define (fit-size s size max-w)
      (let ((key (list s size max-w)))
        (or (hash-table-ref/default *fit-cache* key #f)
            (let ((sz (let loop ((cur size))
                        (if (or (<= cur 10) (<= (text-width s cur) max-w))
                            cur
                            (loop (- cur 1))))))
              (when (> (hash-table-size *fit-cache*) 48) (set! *fit-cache* (make-hash-table equal?)))
              (hash-table-set! *fit-cache* key sz)
              sz))))

    ;; `draw-text!` with a width budget: the type scales to fit, the
    ;; position and the string stay as asked.
    (define (draw-text-fit! x y s size rgb max-w)
      (draw-text! x y s (fit-size s size max-w) rgb))


    ;; Center a string of `size` in a span starting at `left`: half the
    ;; slack, then offset. (The chain placeholder substitutes at a step's
    ;; top level, so the slack is computed first.)
    (define (centered-x left width s size)
      (chain (quotient (- width (text-width s size)) 2)
             (+ left _)))

