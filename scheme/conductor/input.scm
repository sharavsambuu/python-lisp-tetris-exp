;;; conductor/input.scm — the key dispatch: events, keys, repeats.
;;;
;;; An edge module, like the rest of the conductor. The host pumps events;
;;; this file decides what each one means. Two doors:
;;;
;;; * `apply-event!` — a polled event against a LIVE match: state in, state
;;;   out, held-key state left in the host. The repeats it honors are the
;;;   ones `repeat-able` allows (the host owns the repeat clock; see
;;;   policies/gravity.scm for the division of the feel). The `!` is the
;;;   repaint flag it sets (`*repaint-needed?*`): a key press is a visible moment.
;;; * `play-key!` / `dispatch-key!` — a keypress at a *decision point* (a
;;;   paused or finished match, or any menu screen), dispatched by screen.
;;;
;;; Match lifecycle calls (`start-match!`, `next-challenge`, `reset-ai!`)
;;; and the session state live in arcade.scm; the screens and their menus
;;; live in screens.scm — resolved at run time, one shared environment.

(import (scheme base)
        (srfi 88)
        (tetris result)
        (tetris game)
        (tetris modes)
        (tetris commands)
        (tetris campaign)
        (tetris rules))

(begin
    ;; ---------------------------------------------------------------- ;;
    ;;  The play screen — one frame of live match                          ;;
    ;; ---------------------------------------------------------------- ;;
    ;;
    ;; The order is the discipline: events first (a key press lands *before*
    ;; the gravity of the frame it happened in), then the AI's one step,
    ;; then the repeat policy, then gravity, then the draw. A frame draws
    ;; only when something happened.

    ;; The keys a *held* key may repeat — one-shots (rotate, hard drop,
    ;; hold, restart) stay one per physical press. The host pumps the
    ;; repeats; this table is only the conductor's "which repeats mean
    ;; anything" decision.
    (define repeat-able '("left" "right" "down"))

    ;; A command's answer, taken down off the railway: the new state, or the old
    ;; one — voiced. The refusal is data the pipeline refused to act on, and the
    ;; edge still owes the player an answer; effects.scm owns which refusals are
    ;; worth a sound (a wall is not).
    ;;
    ;; A successful command also *repaints*. That is not tidiness: a repeat is
    ;; silent now (see the repeat arm below), so the journal can no longer be
    ;; the paint gate's only witness to a glide — the very trap chapter 16
    ;; names, one channel over (silence in the speaker forced a spokesman in
    ;; the paint gate, and the idle piece froze). The spokesman is `*repaint-needed?*`.
    (define (command-outcome! result fallback)
      (if (result-ok? result)
          (begin (set! *repaint-needed?* #t) (ok-value result))
          (begin (refusal-sfx! result) fallback)))

    ;; One polled event against the live match. This runs ONLY while the
    ;; phase is playing — a paused or finished match is a *decision point*,
    ;; and its keys go through `play-key!` instead. The state after the
    ;; event is the answer; held-key state lives in the host.
    (define (apply-event! game event)
      (let ((event-type (cadr (assq type: event))))
        (case event-type
          ((quit)
           (quit!)
           game)
          ((key-down)
           (let ((key (cadr (assq key: event))))
             (match key
               ;; The toggles: the AI and the ghost are the player's.
               ("a"
                (set! *ai-enabled?* (not *ai-enabled?*))
                (reset-ai!)
                (sfx! "menu-move")
                (set! *repaint-needed?* #t)   ; the toggle must show at once
                game)
               ("d"
                (set! *director-enabled?* (not *director-enabled?*))
                (set! *director-last-ms* 0)   ; a fresh turn of the cooldown
                (sfx! "menu-move")
                (set! *repaint-needed?* #t)   ; the toggle must show at once
                game)
               ("g"
                (show-ghost! (not (show-ghost?)))
                (sfx! "menu-move")
                (set! *repaint-needed?* #t)   ; the ghost must show at once
                game)
               ;; Escape from a live match pauses rather than leaves — a
               ;; stray keypress should cost a keypress, not a game.
               ("escape"
                (sfx! "pause")
                (set! *repaint-needed?* #t)   ; the veil must paint this frame
                (game-with game phase: (paused)))
               ("p"
                (sfx! "pause")
                (set! *repaint-needed?* #t)   ; the veil must paint this frame
                (game-with game phase: (paused)))
               ("q"
                (quit!)
                game)
               ;; Everything else goes through the keymap, once. The
               ;; blip, if any, is the journal's — the frame's drain
               ;; speaks for the move.
               (,_
                (let ((command (key->command key)))
                  (if command
                      (command-outcome! (apply-command game command) game)
                      game))))))
          ((key-repeat)
           ;; The host says a key is still down. Only the repeatable
           ;; commands glide, and a repeat is the pump's *tick*, not a moment:
           ;; the move happens and the wage is paid, but nothing is journaled
           ;; (a blip every 40ms is a buzz, not feedback — the press already
           ;; spoke, and the paint gate has its own spokesman now).
           (let ((key (cadr (assq key: event))))
             (if (member key repeat-able)
                 (let ((command (key->command key)))
                   (if command
                       (command-outcome! (apply-command game command loud: #f) game)
                       game))
                 game)))
          (else game))))

    (define (apply-events! game events)
      (if (null? events)
          game
          (apply-events! (apply-event! game (car events)) (cdr events))))
    ;; The key a live match answers, by phase: steering keys while it runs,
    ;; the onward keys once it is a result. Reached from `result-step!` (a
    ;; paused or finished match is a decision point) — and a batch can carry
    ;; "resume from pause, then another key", so the live-match arm below is
    ;; reachable from a result frame whose first key resumed the match.
    (define (play-key! key)
      (cond
        ;; From a live match, escape pauses rather than leaves — a stray
        ;; keypress should cost a keypress, not a game.
        ((and (string=? key "escape") (playing? *game*))
         (set! *game* (game-with *game* phase: (paused)))
         (sfx! "pause"))
        ;; A result is a decision point: onward, again, or out.
        ((or (over? *game*) (won? *game*))
         (match key
               ("return"
                (if (won? *game*)
                    (let ((next (next-challenge)))
                      (if next
                          (start-match! (challenge-mode next)
                                        (challenge-options next)
                                        (campaign-run) next
                                        (level-key (campaign-id *current-campaign*)
                                                   (challenge-id next))
                                        (+ 1 *campaign-level-index*))
                          (show-screen! (title-screen) (title-menu))))
                    (show-screen! (title-screen) (title-menu))))
               ("r"
                ;; The replay round trip: config -> name -> options -> config.
                ;; `config-mode->name` spells the name the *menus* use — a
                ;; string — but `start-match!` validates against the domain's
                ;; closed symbol set, so the name crosses back as a symbol.
                ;; A raw string here reads as an unknown mode and the guard
                ;; dumps the player at the title with only a console message.
                (start-match! (string->symbol (config-mode->name (game-config *game*)))
                              (config-options (game-config *game*))
                              *match-origin* *current-challenge* *campaign-level-key* *campaign-level-index*))
               ("escape"
                (sfx! "pause")
                (show-screen! (title-screen) (title-menu)))
               ("q" (quit!))
               (,_ #f)))
        ;; A paused match: resume, replay, or leave.
        ((paused? *game*)
         (match key
               ("p"
                (set! *game* (game-with *game* phase: (playing)))
                (set! *repaint-needed?* #t)   ; back to the live picture at once
                (sfx! "pause"))
               ("r"
                ;; The replay's own `(restarted)` fact is the sound: the drain
                ;; speaks it on the frame the fresh match first paints. Asking
                ;; for a blip here as well rang "start" twice for one press.
                (set! *game* (ok-value (apply-command *game* (restart))))
                (set! *outcome-recorded?* #f))
               ("escape"
                (sfx! "pause")
                (show-screen! (title-screen) (title-menu)))
               ("q" (quit!))
               (,_ #f)))
        ;; A live match: the keymap owns it.
        (else
         (let ((command (key->command key)))
           (if command
               (begin
                 (set! *game* (command-outcome! (apply-command *game* command) *game*))
                 (set! *repaint-needed?* #t))
               #f)))))

    ;; Menu screens only: `menu-step!` is the one caller, and it runs only
    ;; when the screen is neither `play` nor `duel` — a live match and a duel
    ;; route their keys through `play-key!` / `duel-key!` in their own frame.
    (define (dispatch-key! key)
      (variant-match *current-screen*
        ((title-screen) (menu-key! key))
        ((campaign-screen) (menu-key! key))
        ((versus-screen) (menu-key! key))
        ((mode-screen) (menu-key! key))
        ((level-screen) (menu-key-with-level! key))
        ((play-screen) #f)
        ((duel-screen) #f)))

    ;; The host pumps key-repeat for held keys; the menus honor it for the
    ;; MOVEMENT keys only — a held RETURN must not start match after match,
    ;; and a held ESC must not fly back through every screen at once.
    (define (menu-repeat! key)
      (match key
        ("up" (menu-key! key))
        ("down" (menu-key! key))
        (,_ #f)))

    (define (dispatch-repeat! key)
      (variant-match *current-screen*
        ((title-screen) (menu-repeat! key))
        ((campaign-screen) (menu-repeat! key))
        ((versus-screen) (menu-repeat! key))
        ((mode-screen) (menu-repeat! key))
        ((level-screen)
         (match key
           ("left" (menu-key-with-level! key))
           ("right" (menu-key-with-level! key))
           ("up" (menu-key-with-level! key))
           ("down" (menu-key-with-level! key))
           (,_ #f)))
        ((play-screen) #f)
        ((duel-screen) #f)))

)
