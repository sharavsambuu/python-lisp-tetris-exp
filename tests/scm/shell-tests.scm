;;; tests/scm/shell-tests.scm — the whole shell's screen transitions, in Scheme.
;;;
;;; The Python suite `test_menu_transitions.py` walks the same map through
;;; the REAL host (pygame events, real keymap); this one walks it through
;;; the fake host, so the conductor's transition table is checked twice —
;;; once against pygame's event shape, once against the fake's. The two
;;; suites disagree only where the hosts do, and that is the point.
;;;
;;; The map under test:
;;;
;;;   title ──enter──▶ campaign ──esc──▶ title
;;;     └──enter──▶ mode ──esc──▶ title; mode ──enter──▶ level ──esc──▶ title
;;;   play (live) ──esc──▶ paused ──esc──▶ title
;;;   play (over) ──esc/return──▶ title; ──r──▶ a fresh match, same recipe
;;;   play (won)  ──esc/return──▶ title; ──r──▶ a fresh match, same recipe
;;;   title ──esc──▶ quit
;;;
;;; The `r` checks are the regression fence for the replay bug: the replay
;;; hands `start-match!` a mode NAME that must cross back as a SYMBOL — a
;;; string here read as an unknown mode, and the guard dumped the player
;;; at the title with only a console message.

(load "core/rop")
(load "core/contract")

(load "domain/geometry")
(load "domain/board")
(load "domain/bag")
(load "domain/modes")
(load "domain/game")
(load "domain/plan")
(load "domain/telemetry")
(load "domain/director")

(load "rules/commands")
(load "rules/kicks")
(load "rules/scoring")
(load "policies/gravity")
(load "rules/pipeline")

(load "versus/duel")

(load "content/campaign")
(load "content/roster")
(load "content/locale")
(load "conductor/profile")
(load "presentation/fx")
(load "presentation/view")
(load "conductor/effects")
(load "conductor/screens")
(load "conductor/input")
(load "conductor/duel")
(load "conductor/ai")
(load "conductor/arcade")

(load "testkit")
(load "fake-host")

;; The kit's sugar, local to this suite — define-syntax does not cross a
;; file boundary in this loader. `tk-check` is `test-equal`-backed (the
;; failure diff is the runner's); `tk-assert` is `test-assert`-backed.
(define-syntax tk-check
  (syntax-rules ()
    ((_ label expr expected)
     (tk-check-equal! label (lambda () expr) expected))))
(define-syntax tk-assert
  (syntax-rules ()
    ((_ label expr)
     (tk-assert-true! label (lambda () expr)))))

(import (scheme base)
        (rename (srfi 1) (map srfi-1:map) (for-each srfi-1:for-each))
        (srfi 26)
        (srfi 88)
        (tetris result)
        (tetris geometry) (tetris board) (tetris bag) (tetris modes) (tetris plan)
        (tetris game)
        (tetris commands) (tetris kicks) (tetris scoring) (tetris gravity)
        (tetris rules)
        (tetris campaign))

(tk-reset!)

;; --------------------------------------------------------------------- ;;
;;  helpers                                                                 ;;
;; --------------------------------------------------------------------- ;;

(define (screen) (tag-of *current-screen*))
(define (phase) (tag-of (game-phase *game*)))

;; A fresh shell with the window open — the same ritual arcade-main does.
(define (boot-fresh!)
  (host-reset!)
  (open-window! window-width window-height "test")
  (boot!))

;; Boot fresh and start a free-play match.
(define (boot-into! mode-name options)
  (boot-fresh!)
  (start-match! mode-name options (free-play) #f #f #f))

;; Walk the title cursor to the row that answers `row` — the value's tag:
;; 'campaign, 'versus, 'free-play, 'language, or 'quit. A test names the
;; door it wants instead of counting downs, so a new campaign row cannot
;; silently re-point a traversal at the wrong screen.
(define (title-goto! row)
  (let loop ((n 0))
    (cond ((eq? (tag-of (menu-selected *current-menu*)) row) #t)
          ((>= n (menu-count *current-menu*)) (error "title row not found" row))
          (else (host-tap! "down") (loop (+ n 1))))))

;; Slam pieces into the spawn column until top-out: no steering, a fat
;; clock so gravity drops a row a frame. The clamp caps the repeat pump's
;; share; gravity gets the honest (clamped) dt, and the well fills.
(define (play-until-over!)
  (host-clock! 1000 2000)
  (host-run-while-playing! 2000)
  (if (eq? (phase) 'over)
      #t
      (error "shell-tests: slamming never topped out")))

;; Force the other terminal phase: a victory with the match's recipe kept.
(define (win-now!)
  (set! *game* (game-with *game* phase: (won))))

;; --------------------------------------------------------------------- ;;
;;  the forward walks                                                       ;;
;; --------------------------------------------------------------------- ;;

(tk-section "forward walks")

(boot-fresh!)
(tk-check "boot lands on the title" (screen) 'title-screen)

(host-tap! "return")
(tk-check "enter opens the campaign ladder" (screen) 'campaign-screen)

(boot-fresh!)
(title-goto! 'open-free-play)
(host-tap! "return")
(tk-check "free play opens the mode list" (screen) 'mode-screen)
(host-tap! "return")
(tk-check "a mode pick opens the level picker" (screen) 'level-screen)
(host-tap! "return")
(tk-check "the level pick starts a match" (screen) 'play-screen)
(tk-assert "the match is live" (eq? (phase) 'playing))

;; --------------------------------------------------------------------- ;;
;;  the back walks — ESC is "back one step" from every screen               ;;
;; --------------------------------------------------------------------- ;;

(tk-section "back walks")

(boot-fresh!)
(host-tap! "return")
(host-tap! "escape")
(tk-check "esc on the ladder goes back" (screen) 'title-screen)

(boot-fresh!)
(title-goto! 'open-free-play) (host-tap! "return")   ; -> mode
(host-tap! "escape")
(tk-check "esc on the mode screen goes back" (screen) 'title-screen)

(boot-fresh!)
(title-goto! 'open-free-play) (host-tap! "return") (host-tap! "return")  ; -> level
(host-tap! "escape")
(tk-check "esc on the level picker goes back" (screen) 'title-screen)

(boot-into! 'marathon '())
(host-tap! "escape")
(tk-assert "esc in a live match pauses" (eq? (phase) 'paused))
(tk-check "a pause keeps the play screen" (screen) 'play-screen)
(host-tap! "escape")
(tk-check "esc from a paused match goes back" (screen) 'title-screen)

(boot-fresh!)
(host-tap! "escape")
(tk-assert "esc on the title asks to quit" *host-quit?*)

;; --------------------------------------------------------------------- ;;
;;  the finished match — a decision point with its own keymap               ;;
;; --------------------------------------------------------------------- ;;

(tk-section "a finished match")

(boot-into! 'marathon '())
(play-until-over!)
(tk-check "top-out keeps the play screen" (screen) 'play-screen)
(host-tap! "escape")
(tk-check "esc after a game over reaches the title" (screen) 'title-screen)

(boot-into! 'marathon '())
(play-until-over!)
(host-tap! "return")
(tk-check "return after a game over reaches the title" (screen) 'title-screen)

;; The replay: r must start a FRESH match, not bounce to the title.
(boot-into! 'marathon '())
(play-until-over!)
(host-tap! "r")
(tk-check "r after a game over restarts" (screen) 'play-screen)
(tk-assert "the replayed match is live" (eq? (phase) 'playing))

;; The other terminal phase: a win answers the same keys.
(boot-into! 'sprint '((target-lines 1)))
(win-now!)
(host-tap! "escape")
(tk-check "esc after a victory reaches the title" (screen) 'title-screen)

(boot-into! 'sprint '((target-lines 1)))
(win-now!)
(host-tap! "return")
(tk-check "return after a victory reaches the title" (screen) 'title-screen)

(boot-into! 'sprint '((target-lines 1)))
(win-now!)
(host-tap! "r")
(tk-check "r after a victory restarts" (screen) 'play-screen)
(tk-assert "the replayed match is live" (eq? (phase) 'playing))
(tk-check "the replay kept its recipe"
          (config-target-lines (game-config *game*)) 1)

;; The result screen reads the journal exactly once: a terminal fact is
;; announced on the frame it lands and never again, however long the
;; result sits. The journal must actually DRAIN — a dropped
;; `drain-journal!` return value here repainted the screen and replayed
;; the victory every frame, machine-gun style.
(boot-into! 'sprint '((target-lines 1)))
(set! *game* (with-event (game-with *game* phase: (won)) (victory)))
(host-run-frames! 10)
(tk-check "the victory is heard exactly once"
          (count (cut string=? "victory" <>) (host-sfx-names)) 1)
(tk-assert "the result journal drained" (null? (game-journal *game*)))

;; The over screen's movers are return, r and escape (q quits — see above).
(boot-into! 'marathon '())
(play-until-over!)
(host-tap! "down") (host-tap! "space") (host-tap! "p") (host-tap! "left")
(tk-check "dead keys keep the over screen" (screen) 'play-screen)
(tk-check "dead keys keep the over phase" (phase) 'over)

;; q is the quit key everywhere else (title, menus, live match) — the
;; decision points answer it too.
(boot-into! 'marathon '())
(host-tap! "escape")
(host-tap! "q")
(tk-assert "q on a paused match asks to quit" *host-quit?*)

(boot-into! 'marathon '())
(play-until-over!)
(host-tap! "q")
(tk-assert "q on the over screen asks to quit" *host-quit?*)

;; --------------------------------------------------------------------- ;;
;;  the paint, not just the decision                                        ;;
;; --------------------------------------------------------------------- ;;
;;
;; *current-screen* can be right while the window shows the old match: the leaving
;; frame used to repaint the result screen and SPEND the dirty flag, so the
;; title never painted — and a second ESC, landing on a logically-title
;; screen, quit the app. These checks read the fake host's draw log — the
;; frame the player actually sees, not the decision the conductor made.

(tk-section "the paint, not just the decision")

(boot-into! 'sprint '((target-lines 1)))
(win-now!)
(host-run-frames! 1)                      ; the result paints once
(define before-leave (length (host-ops 'text)))
(define before-leave-presents (host-frame-count))
(host-tap! "escape")
(tk-check "esc after a victory reaches the title" (screen) 'title-screen)
(tk-assert "the leaving frame presents nothing"
           (= (host-frame-count) before-leave-presents))
(tk-assert "the leaving frame owes the title its paint" *repaint-needed?*)
(host-run-frames! 1)
(tk-assert "the next frame paints the title"
           (member "SCHEME TETRIS"
                   (list-tail (host-text-strings) before-leave)))
(tk-assert "the title's paint is paid" (not *repaint-needed?*))
(define quiet-presents (host-frame-count))
(host-run-frames! 3)
(tk-assert "idle frames on the title paint nothing"
           (= (host-frame-count) quiet-presents))

;; The same through RETURN, from the over screen.
(boot-into! 'marathon '())
(play-until-over!)
(define before-return (length (host-ops 'text)))
(host-tap! "return")
(tk-check "return after a game over reaches the title" (screen) 'title-screen)
(tk-assert "return's leaving frame owes the paint too" *repaint-needed?*)
(host-run-frames! 1)
(tk-assert "the title painted after the over screen"
           (member "SCHEME TETRIS"
                   (list-tail (host-text-strings) before-return)))

;; --------------------------------------------------------------------- ;;
;;  effects belong to their match                                           ;;
;; --------------------------------------------------------------------- ;;

(tk-section "effects belong to their match")

(boot-into! 'marathon '())
(view-clear-beam! (left-side) '(1 2 3 4))     ; the award, by hand: the unit under
(view-flash! '(255 255 0) 300)    ; test is the RESET, not the award
(tk-assert "the beam is burning" (> (rail-beam-ms (side-rail (left-side))) 0))
(show-screen! (title-screen) (title-menu))        ; leave within the flash window
(tk-assert "leaving to a menu douses the flash" (= *flash-ms* 0))
(tk-assert "leaving to a menu douses the beam" (= (rail-beam-ms (side-rail (left-side))) 0))
(start-match! 'marathon '() (free-play) #f #f #f)
(tk-assert "a new match starts clean" (and (= *flash-ms* 0) (= (rail-beam-ms (side-rail (left-side))) 0)))
(host-run-frames! 2)
(tk-check "the fresh match is live" (phase) 'playing)

;; --------------------------------------------------------------------- ;;
;;  a refused match leaves a healthy title                                  ;;
;; --------------------------------------------------------------------- ;;

(tk-section "a refused match leaves a healthy title")

(boot-fresh!)
(start-match! 'bogus '() (free-play) #f #f #f)
(tk-check "the refusal lands on the title" (screen) 'title-screen)
(tk-assert "the title menu was rebuilt" (> (menu-count *current-menu*) 0))
(tk-assert "the title will paint" *repaint-needed?*)
(host-tap! "return")
(tk-check "return on the rebuilt title answers" (screen) 'campaign-screen)

;; The cold-boot version: a bad --mode, the very first frames of the app.
(host-reset!)
(set! *host-boot-config* '((autostart . #t) (mode . "bogus")))
(open-window! window-width window-height "cold-refused")
(boot!)
(tk-check "a refused cold boot lands on the title" (screen) 'title-screen)
(tk-assert "the cold-boot title has a menu" (> (menu-count *current-menu*) 0))
(host-tap! "return")
(tk-check "return on the cold-boot title answers" (screen) 'campaign-screen)

;; --------------------------------------------------------------------- ;;
;;  menus honor held arrows                                                 ;;
;; --------------------------------------------------------------------- ;;

(tk-section "menus honor held arrows")

(boot-fresh!)
(host-type! "return")             ; title -> the ladder (8 rungs)
(tk-check "return opened the ladder" (screen) 'campaign-screen)
(host-type! "down")               ; one move: the cursor to 1
(host-clock! 16 12)               ; twelve more frames of the held key:
(host-run-frames! 12)             ; DAS burns, then the repeats fire
(tk-assert "a held arrow moved the cursor more than once"
           (> (menu-cursor *current-menu*) 1))

;; One-shots stay one-shots: a held RETURN must not re-pick.
(boot-fresh!)
(host-type! "return")             ; title -> the ladder
(tk-check "return opened the ladder" (screen) 'campaign-screen)
(host-clock! 16 12)
(host-run-frames! 12)
(tk-assert "a held return does not re-pick" (eq? (screen) 'campaign-screen))

;; --------------------------------------------------------------------- ;;
;;  the campaign ladder from a won rung                                     ;;
;; --------------------------------------------------------------------- ;;

(tk-section "a won campaign rung")

(boot-fresh!)
(host-tap! "return") (host-tap! "return")   ; ladder -> first rung
(tk-check "the first rung starts" (screen) 'play-screen)
(win-now!)
(host-tap! "return")
(tk-check "a won rung's return starts the next challenge" (screen) 'play-screen)
(tk-assert "the next match is live" (eq? (phase) 'playing))

(boot-fresh!)
(host-tap! "return") (host-tap! "return")
(win-now!)
(host-tap! "escape")
(tk-check "esc on a won rung goes back" (screen) 'title-screen)

;; --------------------------------------------------------------------- ;;
;;  the round trip — the shell still answers after a whole session          ;;
;; --------------------------------------------------------------------- ;;

(tk-section "round trip")

(boot-fresh!)
;; Free play is the door the round trip takes: name it, do not count rows.
(title-goto! 'open-free-play) (host-tap! "return") (host-tap! "return") (host-tap! "return")
(tk-check "the first match starts" (screen) 'play-screen)
(play-until-over!)
(host-tap! "escape")
(tk-check "esc after game over reaches the title" (screen) 'title-screen)
(title-goto! 'open-free-play) (host-tap! "return")
(tk-check "the mode screen reopens" (screen) 'mode-screen)
(host-tap! "return")
(tk-check "the level picker reopens" (screen) 'level-screen)
(host-tap! "return")
(tk-check "a second match starts" (screen) 'play-screen)
(tk-assert "the second match is live" (eq? (phase) 'playing))

;; --------------------------------------------------------------------- ;;
;;  one batch, one screen — the batch abort                          ;;
;; --------------------------------------------------------------------- ;;

;; A poll can carry several events. The first key that changes the screen
;; ends the batch: `show-screen!` aborts the batch, so the rest of
;; the poll belongs to the next screen's frame. Without the abort the second
;; RETURN would be read by the ladder's screen and start a match in the very
;; frame the ladder opened.
(tk-section "one batch, one screen")

(boot-fresh!)
(host-press! "return")            ; title -> the ladder
(host-press! "return")            ; must NOT reach the ladder's choose!
(arcade-step!)
(tk-check "a batch stops at the screen change" (screen) 'campaign-screen)

;; The abort's guard belongs to the batch: armed by `with-batch-abort` around
;; the event loop, disarmed outside it (so boot! and the tests' setup calls
;; never abort — a screen change there has nothing to end).
(tk-assert "no batch guard outside a frame" (= *batch-depth* 0))
(let ((seen #f)
      (real-menu-key menu-key!))
  (set! menu-key! (lambda (key)
                    (set! seen (= *batch-depth* 1))
                    (real-menu-key key)))
  (host-press! "down")
  (arcade-step!)
  (set! menu-key! real-menu-key)
  (tk-assert "the batch guard is armed inside a frame" seen))

(tk-report! "shell")
