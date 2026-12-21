;;; domain/modes.scm — (tetris modes)
;;;
;;; The six ways to play, as data. A *free-play-mode* is a closed variant — the set of
;;; ways a match can be scored and won — and a *mode config* is the record a
;;; menu hands to `new-game`: which mode, where the level starts, what the
;;; target is. Nothing here knows a key, a screen, or the host; the conductor
;;; reads a finished match and asks this library whether it was a win.
;;;
;;; The option parser is where a menu typo is refused by name — an unknown
;;; mode, an unknown option, or an out-of-range value is refused BY NAME —
;;; a condition raised with the valid set in the irritants. The conductor
;;; catches it with `guard` and shows the message; the tests assert the
;;; message names the fix.

(define-library (tetris modes)
  (import (scheme base)
          (rename (srfi 1) (map srfi-1:map) (for-each srfi-1:for-each))
          (srfi 28)
          (srfi 89)
          (srfi 152)
          (tetris geometry) (tetris board) (tetris bag))
  (export mode-names
          marathon sprint ultra cheese survival zen
          config-mode
          config-starting-level
          config-target-lines
          config-time-limit
          config-cheese-rows
          default-config
          config-from
          cheese-config?
          config-mode->name
          config-options
          mode-label
          cheese-board
          garbage-count
          victory?
          time-remaining
          clock-limit)

  (begin
    ;; The closed six. Every dispatch on a mode anywhere in the program is a
    ;; variant-match over exactly these; a fifth way to play is a diff here
    ;; and nothing else.
    (define-variant mode (marathon) (sprint) (ultra) (cheese) (survival) (zen))

    (define (mode-names) '(marathon sprint ultra cheese survival zen))

    ;; The match recipe: which mode, and the three knobs a menu may tune.
    ;; The defaults are the classic match: endless marathon from level 1.
    (define-record-type mode-config
      (make-mode-config mode starting-level target-lines time-limit cheese-rows)
      mode-config?
      (mode config-mode)
      (starting-level config-starting-level)
      (target-lines config-target-lines)
      (time-limit config-time-limit)
      (cheese-rows config-cheese-rows))

    ;; The updater, `game-with`'s little sibling: name only what changes.
    (define* (config-with c
                          (mode: m (config-mode c))
                          (starting-level: sl (config-starting-level c))
                          (target-lines: tl (config-target-lines c))
                          (time-limit: tl2 (config-time-limit c))
                          (cheese-rows: cr (config-cheese-rows c)))
      (make-mode-config m sl tl tl2 cr))

    ;; Every default is an *integer*: seconds, lines and levels are counted, not
    ;; measured, and an inexact default (120.0) leaked a decimal point into the
    ;; ultra's countdown — `time-remaining` subtracts whole seconds from it.
    (define (default-config)
      (make-mode-config (marathon) 1 40 120 10))

    ;; ---------------------------------------------------------------- ;;
    ;;  The option parser — where a menu typo is refused by name          ;;
    ;; ---------------------------------------------------------------- ;;

    ;; The knobs a menu may set, with their sane ranges. A *presentation*
    ;; guard, not a rule: the domain decides what a level means, but a menu
    ;; should not be able to ask for level 0 or 4000 rows of garbage.
    (define option-limits
      '((starting-level  (1 999))
        (target-lines    (1 999))
        (time-limit      (1 9999))
        ;; A dig needs at least one row: 0 garbage rows made `victory?`
        ;; true on the first read — an instant win.
        (cheese-rows     (1 20))))

    (define (option-setter key)
      (case key
        ((starting-level) (lambda (config value) (config-with config starting-level: value)))
        ((target-lines)   (lambda (config value) (config-with config target-lines: value)))
        ((time-limit)     (lambda (config value) (config-with config time-limit: value)))
        ((cheese-rows)    (lambda (config value) (config-with config cheese-rows: value)))
        (else #f)))

    (define (unknown-mode-error name)
      (raise (list "unknown mode" name
                   (string-append "try one of: "
                                  (string-join (map symbol->string (mode-names))
                                               ", ")))))

    (define (mode-from-name name)
      (if (not (symbol? name))
          (unknown-mode-error name)
          (case name
            ((marathon) (marathon))
            ((sprint) (sprint))
            ((ultra) (ultra))
            ((cheese) (cheese))
            ((survival) (survival))
            ((zen) (zen))
            (else (unknown-mode-error name)))))

    ;; One option's value, checked against its bound. Out of range is a typo,
    ;; and a typo is named.
    (define (checked-option config key value)
      (let ((limits (assq key option-limits)))
        (cond ((not limits)
               (raise (list "unknown mode option" key
                            (string-append "try one of: "
                                           (string-join (map symbol->string
                                                             (map car option-limits))
                                                        ", ")))))
              ((not (and (exact? value) (integer? value)))
               (raise (list "mode option expects an exact integer" key value)))
              (else
               (let ((low (car (cadr limits))) (high (cadr (cadr limits))))
                 (if (and (>= value low) (<= value high))
                     ((option-setter key) config value)
                     (raise (list "mode option out of range" key
                                  (format #f "between ~a and ~a" low high) value))))))))

    ;; A mode name and an options alist — `((starting-level 5) …)` — become
    ;; the config `new-game` starts from. Every refusal is a raised condition
    ;; naming the fix; the conductor's `guard` turns one into a message.
    (define (config-from name options)
      (let loop ((config (config-with (default-config) mode: (mode-from-name name)))
                 (opts options))
        (if (null? opts)
            config
            (let ((option (car opts)))
              (if (not (and (pair? option)
                            (symbol? (car option))
                            (pair? (cdr option))
                            (null? (cddr option))))
                  (raise (list "mode option is not a (key value) pair" option))
                  (loop (checked-option config (car option) (cadr option))
                        (cdr opts)))))))

    ;; One dispatch over the closed six: the mode's tag symbol. The label
    ;; and the name are its spellings, so the six cases live in one place.
    ;; No `else`: the union is complete, so the exhaustiveness lint names a
    ;; missing mode at load (`SHS_LINT=strict`) instead of a fallback hiding
    ;; it — the one matcher in the game that is total by construction.
    (define (mode-tag-of m)
      (variant-match m
        ((marathon) 'marathon)
        ((sprint) 'sprint)
        ((ultra) 'ultra)
        ((cheese) 'cheese)
        ((survival) 'survival)
        ((zen) 'zen)))

    ;; The label a menu shows.
    (define (mode-label c)
      (symbol->string (mode-tag-of (config-mode c))))

    ;; Whether a match is a cheese dig — the question new-game and the
    ;; restart ask about their own recipe. The mode is the closed variant
    ;; itself: callers dispatch with `variant-match`, never on a symbol.
    ;; The `else` is partial by intent: a dig is one of six.
    (define (cheese-config? c)
      (variant-match (config-mode c)
        ((cheese) #t)
        (else #f)))

    ;; The config's mode as the name the menus spell — the round trip a
    ;; replay takes: config -> name -> options -> config.
    (define (config-mode->name c)
      (symbol->string (mode-tag-of (config-mode c))))

    ;; The config's tunables as the options alist a fresh match takes —
    ;; everything a replay needs to be the same match again.
    (define (config-options c)
      (list (list 'starting-level (config-starting-level c))
            (list 'target-lines (config-target-lines c))
            (list 'time-limit (config-time-limit c))
            (list 'cheese-rows (config-cheese-rows c))))

    ;; ---------------------------------------------------------------- ;;
    ;;  Cheese seeding                                                    ;;
    ;; ---------------------------------------------------------------- ;;

    ;; The Lehmer generator itself is the bag's (tetris bag) next-seed —
    ;; one definition, so a generator change can never desynchronise a
    ;; cheese board's holes from the bag's replay stream.

    ;; `rows` garbage rows at the bottom, each with one hole. The hole's
    ;; column is drawn off the generator — a fold, one row at a time.
    (define (cheese-board seed rows)
      (let loop ((i 0) (seed seed) (board (make-board)))
        (if (>= i rows)
            board
            (let* ((seed* (next-seed seed))
                   (hole (modulo seed* matrix-width))
                   (y (- matrix-height 1 i))
                   (row (garbage-row hole)))
              (vector-set! board y row)
              (loop (+ i 1) seed* board)))))

    ;; How much garbage is left — the number a cheese HUD shows and the win
    ;; condition watches. A fold over the settled grid.
    (define (garbage-count board)
      (let loop-y ((y 0) (n 0))
        (if (>= y matrix-height)
            n
            (loop-y (+ y 1)
                    (+ n (let loop-x ((x 0) (m 0))
                           (if (>= x matrix-width)
                               m
                               (loop-x (+ x 1)
                                       (if (eq? (board-ref board x y) 'g)
                                           (+ m 1)
                                           m)))))))))

    ;; ---------------------------------------------------------------- ;;
    ;;  The win conditions                                                ;;
    ;; ---------------------------------------------------------------- ;;

    ;; A finished match is read, not asked twice: the mode dispatches, and
    ;; each way to play owns its own victory. The arguments are the reads the
    ;; pipeline already has in hand — the line count, the match clock, the
    ;; settled board, the recipe — so this stays a pure function of data.
    (define (victory? game-lines game-elapsed-ms board config)
      (variant-match (config-mode config)
        ((sprint) (>= game-lines (config-target-lines config)))
        ((ultra) (>= game-elapsed-ms (clock-limit config)))
        ((cheese) (= (garbage-count board) 0))
        (else #f)))

    ;; The countdown an ultra HUD shows, in whole seconds (never negative).
    (define (time-remaining game-elapsed-ms config)
      (max 0 (- (config-time-limit config)
                (quotient game-elapsed-ms 1000))))

    ;; The clock an ultra match runs against, in milliseconds.
    (define (clock-limit config) (* 1000 (config-time-limit config)))))
