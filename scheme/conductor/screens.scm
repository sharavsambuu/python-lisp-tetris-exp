;;; conductor/screens.scm — the menu values, the screens, the menu input.
;;;
;;; An edge module, like the rest of the conductor: the screens paint through
;;; the view and the host, and the menus speak the locale. The *content* —
;;; the campaigns and the challenges they are built from — is data in
;;; ``(tetris campaign)``; a new campaign is a diff to a list, not to this
;;; file.
;;;
;;; Three layers, top to bottom:
;;;
;;; * the menu *value* — a cursor over labelled choices, functional on
;;;   purpose (`menu-move` answers a new menu);
;;; * the screens — which menu each screen shows, and how it paints;
;;; * the menu input — what a key means on each screen. The shell's whole
;;;   decision table is `choose!`.
;;;
;;; A level selection ends in one call, `(start-match! ...)` — defined in
;;; arcade.scm, resolved at run time (the conductor's files share one
;;; interaction environment). Escape means "back one step"; `back!` is the
;;; whole of that rule.

(import (scheme base)
        (rename (srfi 1) (map srfi-1:map) (for-each srfi-1:for-each)
                (list-index srfi-1:list-index))
        (srfi 28)
        (srfi 88)
        (srfi 152)
        (tetris campaign)
        (tetris locale)
        (tetris modes)
        (tetris roster))

(begin
    (define (as-text v)
      (cond ((string? v) v)
            ((symbol? v) (symbol->string v))
            ((number? v) (number->string v))
            (else ".")))

    ;; SRFI 152's string-join, over the as-text rendering the menus use.
    (define (join sep xs)
      (string-join (srfi-1:map as-text xs) sep))

    ;; The shell's screens, as one closed set: `*current-screen*` holds one
    ;; of these, and every dispatch on the screen is a variant-match over
    ;; exactly them. (The constructors are prefixed so they cannot shadow
    ;; the `title` *phase* constructor or the `campaign` record constructor
    ;; in the shared conductor scope.)
    (define-variant screen
      (title-screen) (campaign-screen) (mode-screen) (level-screen)
      (play-screen) (versus-screen) (duel-screen))

    ;; Is the shell on this screen? A variant compares by tag and fields,
    ;; so the question is one `equal?`.
    (define (showing? screen)
      (equal? *current-screen* screen))

    ;; What the selected menu entry means: `choose!` is one exhaustive
    ;; variant-match over exactly these. A payload is the thing the action
    ;; acts on " + D + " the campaign, the challenge, the persona, the mode, the
    ;; level.
    (define-variant menu-action
      (open-campaign target)
      (start-challenge target)
      (open-versus)
      (open-persona target)
      (open-free-play)
      (cycle-language)
      (choose-mode target)
      (choose-level target)
      (quit))
    ;; ---------------------------------------------------------------- ;;
    ;;  Menus — a cursor over labelled choices: data, and text             ;;
    ;; ---------------------------------------------------------------- ;;
    ;;
    ;; A menu is not a widget, it is a *value*: a list of (label value)
    ;; entries and an index. Functional on purpose: `menu-move` returns a
    ;; new menu rather than editing one. The record keeps the cursor from
    ;; being a raw `cadr` on a two-element list.

    (define-record-type menu
      (make-menu-record entries cursor)
      menu?
      (entries menu-entries)
      (cursor menu-cursor))

    (define (make-menu entries) (make-menu-record entries 0))
    (define (menu-count m) (length (menu-entries m)))
    (define (menu-at m i) (list-ref (menu-entries m) i))
    (define (menu-selected m)
      ;; The selected entry's *value* — the thing a screen acts on. The
      ;; label may carry decoration (a done-mark, a best); the value stays
      ;; the bare thing.
      (cadr (menu-at m (menu-cursor m))))
    (define (menu-label m)
      (car (menu-at m (menu-cursor m))))
    (define (menu-move menu delta)
      (let ((count (menu-count menu)))
        (if (= count 0)
            menu
            (let* ((raw (+ (menu-cursor menu) delta))
                   (index (cond ((< raw 0) (- count 1))
                                ((>= raw count) 0)
                                (else raw))))
              (make-menu-record (menu-entries menu) index)))))
    (define (menu-set m i)
      (if (and (>= i 0) (< i (menu-count m)))
          (make-menu-record (menu-entries m) i)
          m))

    ;; The menu as the lines the overlay draws: the cursor marked, the
    ;; labels padded to the widest so the cursor column does not wander.
    (define (spaces n)
      (if (<= n 0) "" (string-append " " (spaces (- n 1)))))

    (define (menu-width entries)
      (let loop ((rest entries) (widest 0))
        (if (null? rest)
            widest
            (loop (cdr rest)
                  (max widest (string-length (as-text (car (car rest)))))))))

    (define (menu-lines m)
      (let ((entries (menu-entries m))
            (cursor (menu-cursor m))
            (width (menu-width (menu-entries m))))
        (let build ((rest entries) (i 0) (acc '()))
          (if (null? rest)
              (reverse acc)
              (let* ((entry (car rest))
                     (label (as-text (car entry)))
                     (row (string-append (if (= i cursor) "> " "  ")
                                         label
                                         (spaces (- width (string-length label))))))
                (build (cdr rest) (+ i 1) (cons row acc)))))))

    ;; A screen's text as overlay specs: (string size) pairs.
    (define (menu-overlay menu title hint)
      (append (list (list title 30) (list "" 12))
              (map (lambda (line) (list line 22)) (menu-lines menu))
              (if (string=? hint "")
                  '()
                  (list (list "" 12) (list hint 18)))))
    ;; ---------------------------------------------------------------- ;;
    ;;  The screens                                                        ;;
    ;; ---------------------------------------------------------------- ;;

    ;; Content translates at the edge by its id: the campaign/challenge
    ;; libraries stay locale-blind, and the locale map owns the spellings.
    ;; `tr-or` answers the content's own string until a translation lands.
    (define (campaign-title-tr campaign)
      (tr-or (string->symbol (string-append "campaign-"
                                            (campaign-id campaign)))
             (campaign-title campaign)))
    (define (challenge-title-tr challenge)
      (tr-or (string->symbol (string-append "challenge-"
                                            (challenge-id challenge)))
             (challenge-title challenge)))
    (define (challenge-goal-tr challenge)
      (tr-or (string->symbol (string-append "goal-"
                                            (challenge-id challenge)))
             (challenge-goal challenge)))
    ;; A mode *symbol* ("free play picked sprint") in the locale's spelling.
    (define (mode-name-tr mode)
      (tr-or (string->symbol (string-append "mode-" (symbol->string mode)))
             (symbol->string mode)))

    ;; The title: the campaigns, then versus, free play, the language
    ;; setting, and the door out. The campaigns are ONE group at the top —
    ;; a ladder appended after QUIT reads as part of the exit (the two
    ;; extra campaigns did, once). The label decoration is a level count,
    ;; read from the content; the language row's label re-reads the live
    ;; locale, so the menu itself speaks the language it is about to
    ;; switch to.
    (define (title-menu)
      (let* ((cs (campaigns))
             (camp-row (lambda (c)
                         (list (string-append (campaign-title-tr c)
                                              "  ("
                                              (number->string
                                               (length (campaign-levels c)))
                                              " "
                                              (tr 'menu-levels-word)
                                              ")")
                               (open-campaign c)))))
        (make-menu
         (append
          (map camp-row cs)
          (list (list (tr 'menu-versus) (open-versus))
                (list (tr 'menu-free-play) (open-free-play))
                (list (string-append (tr 'menu-language)
                                     ": "
                                     (locale-label (current-locale)))
                      (cycle-language))
                (list (tr 'menu-quit) (quit)))))))

    ;; The campaign ladder: each rung shows its title, and a checkmark when
    ;; this session has already won it.
    (define (campaign-menu camp)
      (make-menu
       (map (lambda (challenge i)
              (let ((done? (level-done-at? *campaign-levels-won* (campaign-id camp) i
                                          (challenge-id challenge))))
                (list (format #f "~a. ~a~a"
                              i
                              (challenge-title-tr challenge)
                              (if done?
                                  (tr 'menu-done-mark)
                                  ""))
                      (start-challenge challenge))))
            (campaign-levels camp)
            (iota (length (campaign-levels camp)) 1))))

    ;; The versus ladder: the roster, in order, its position read from the
    ;; profile. Strict sequential — the accomplishment needs a gate — so
    ;; personas past the next rung wear the lock mark, and the beaten ones
    ;; wear their record.
    (define (ladder-rank)
      (profile-ref *profile* "ladder" default: 0))

    (define (versus-menu)
      (make-menu
       (let loop ((remaining roster) (i 0) (acc '()))
         (if (null? remaining)
             (reverse acc)
             (let* ((persona (car remaining))
                    (locked (> i (ladder-rank)))
                    (record (let ((entry (assoc (symbol->string (persona-id persona))
                                                (profile-ref *profile* "records" default: '()))))
                              (if entry (cdr entry) '())))
                    (wins (profile-ref record "wins" default: 0))
                    (losses (profile-ref record "losses" default: 0))
                    (label (string-append
                            (persona-name persona)
                            " — "
                            (persona-title persona)
                            (cond (locked (tr 'menu-locked))
                                  ((> (+ wins losses) 0)
                                   (format #f "  (~a/~a)" wins losses))
                                  (else "")))))
               (loop (cdr remaining) (+ i 1)
                     (cons (list label (open-persona persona)) acc)))))))

    ;; Free play: the four ways to play, in the locale's spelling, with the
    ;; session's best beside the one that has one. The values are the mode
    ;; *symbols* the domain's config-from spells; the BESTS TABLE stays
    ;; keyed by the domain's English label, so a locale switch cannot
    ;; orphan a score.
    (define (mode-menu)
      (make-menu
       (map (lambda (mode)
              (let ((best (best-for *best-scores* (symbol->string mode))))
                (list (if (> best 0)
                          (format #f "~a  ~a ~a"
                                  (mode-name-tr mode)
                                  (tr 'menu-best)
                                  best)
                          (mode-name-tr mode))
                      (choose-mode mode))))
            (mode-names))))

    ;; The level picker: one entry, moved with the arrows — the *value* is
    ;; the number itself, so the label and the truth cannot drift apart.
    (define (level-menu)
      (make-menu (list (list (tr-fmt 'menu-level-n *free-play-level*)
                             (choose-level *free-play-level*)))))

    (define (show-screen! screen menu)
      (set! *current-screen* screen)
      (set! *current-menu* menu)
      (view-reset!)   ; menus wear no match's flash or beam
      (set! *repaint-needed?* #t)
      ;; The screen change ends the frame's event batch (`with-batch-abort`): the
      ;; abort lands after the batch loop, so the rest of the poll is not
      ;; processed but the frame still paints the new screen. Outside a
      ;; frame (boot!, the tests' setup) there is no prompt and this is a
      ;; no-op — and an abort skips whatever follows this call, so callers
      ;; speak their sound BEFORE they change the screen.
      (abort-screen-change!))

    ;; Escape means "back one step": from the title it is the door out,
    ;; from any other screen it is the title again.
    (define (back!)
      (variant-match *current-screen*
        ((title-screen) (quit!))
        (else (show-screen! (title-screen) (title-menu)))))

    ;; The screen's own text, as overlay specs — the biggest type on the
    ;; window, centred line by line.
    (define (screen-overlay)
      (variant-match *current-screen*
        ((title-screen)
         (menu-overlay *current-menu* "SCHEME TETRIS" (tr 'hint-title)))
        ((campaign-screen)
         (menu-overlay *current-menu*
                       (campaign-title-tr *current-campaign*)
                       (string-append (challenge-goal-tr
                                       (start-challenge-target (menu-selected *current-menu*)))
                                      "   "
                                      (tr 'hint-esc-back))))
        ((mode-screen)
         (menu-overlay *current-menu* (tr 'title-free-play) (tr 'hint-mode)))
        ((versus-screen)
         (menu-overlay *current-menu* (tr 'title-versus) (tr 'hint-versus)))
        ((level-screen)
         (menu-overlay *current-menu*
                       (string-append (tr 'title-starting-level)
                                      " — "
                                      (mode-name-tr *free-play-mode*))
                       (tr 'hint-level)))
        ((play-screen) '())
        ((duel-screen) '())))

    (define (draw-screen!)
      (clear-screen! (color bg:))
      (draw-well!)
      (draw-panel! (lay left-x:) "SCHEME")
      (draw-panel! (lay right-x:) "TETRIS")
      (draw-overlay!
       (append (list (list "" 10)) (screen-overlay)))
      (apply-fx!)
      (present!))

    ;; ---------------------------------------------------------------- ;;
    ;;  Menu input                                                         ;;
    ;; ---------------------------------------------------------------- ;;

    ;; Menu keys are *strings* — the edge reports them by name — so the
    ;; dispatch is string=?, never `case` (whose eqv? would compare the
    ;; strings' identities, and two spellings of "down" are not one key).
    (define (menu-key! key)
      (match key
        ("up"   (set! *current-menu* (menu-move *current-menu* -1))
                (sfx! "menu-move") (set! *repaint-needed?* #t))
        ("down" (set! *current-menu* (menu-move *current-menu* 1))
                (sfx! "menu-move") (set! *repaint-needed?* #t))
        ("return" (choose!))
        ("escape" (sfx! "pause") (back!))
        ("q" (quit!))
        (,_ #f)))

    ;; What the selected entry *means*, per screen — the whole of the
    ;; shell's decisions, in one dispatch. A challenge's ladder position is
    ;; its index in the campaign, so the level key a win writes is the same
    ;; key the ladder screen read.
    (define (choose!)
      (variant-match (menu-selected *current-menu*)
        ((open-campaign campaign)
         (set! *current-campaign* campaign)
         (sfx! "menu-select")
         (show-screen! (campaign-screen) (campaign-menu campaign)))
        ((start-challenge challenge)
         ;; The ladder position: the menu stored the level object itself,
         ;; so identity is the match — list-index with an eq? PREDICATE
         ;; (its default equality would match an equal-but-distinct
         ;; alist), falling back to the first rung if never found.
         (let ((index (or (srfi-1:list-index (lambda (entry) (eq? entry challenge))
                                             (campaign-levels *current-campaign*))
                          0)))
           (start-match! (challenge-mode challenge) (challenge-options challenge)
                         (campaign-run) challenge
                         (level-key (campaign-id *current-campaign*) (challenge-id challenge))
                         (+ index 1))))
        ((open-versus) (sfx! "menu-select") (show-screen! (versus-screen) (versus-menu)))
        ((open-persona persona)
         ;; The ladder's gate: a persona past the next rung refuses --
         ;; the lock mark said so, the denied blip says it again.
         (let ((rank (let loop ((personas (persona-ids)) (i 0))
                       (cond ((null? personas) 0)
                             ((eq? (car personas) (persona-id persona)) i)
                             (else (loop (cdr personas) (+ i 1)))))))
           (if (<= rank (ladder-rank))
               (start-duel! persona)
               (begin (sfx! "denied") (set! *repaint-needed?* #t)))))
        ((open-free-play) (sfx! "menu-select") (show-screen! (mode-screen) (mode-menu)))
        ((cycle-language)
         ;; The setting IS the entry: RETURN cycles the locale, the menu
         ;; rebuilds (its labels are now in the new locale), and the
         ;; cursor stays on the language row so a second RETURN cycles
         ;; back. `menu-set` clamps, so the rebuild cannot walk the
         ;; cursor off the end.
         (cycle-locale!)
         (profile-record-locale!)
         (set! *current-menu* (menu-set (make-menu (menu-entries (title-menu)))
                                        (menu-cursor *current-menu*)))
         (sfx! "menu-move")
         (set! *repaint-needed?* #t))
        ((choose-mode mode)
         (set! *free-play-mode* mode)
         (sfx! "menu-select")
         (show-screen! (level-screen) (level-menu)))
        ((choose-level level)
         (start-match! *free-play-mode*
                       (list (list 'starting-level *free-play-level*))
                       (free-play) #f #f #f))
        ((quit) (quit!))))

    ;; The level picker's arrows: left/right step, up/down skip five — and
    ;; the menu re-renders because the label carries the number.
    (define (level-step! delta)
      (set! *free-play-level* (max 1 (min *level-count* (+ *free-play-level* delta))))
      (set! *current-menu* (level-menu))
      (set! *repaint-needed?* #t))

    (define (menu-key-with-level! key)
      (match key
        ("left"  (level-step! -1))
        ("right" (level-step! 1))
        ("up"    (level-step! 5))
        ("down"  (level-step! -5))
        (,_ (menu-key! key))))
)
