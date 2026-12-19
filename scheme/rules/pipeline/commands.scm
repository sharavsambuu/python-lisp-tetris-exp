;;; rules/pipeline/commands.scm — included by rules/pipeline.scm: the dispatcher: every command onto its track.

    ;; ------------------------------------------------------------------ ;;
    ;;  The dispatcher — every command onto its track                      ;;
    ;; ------------------------------------------------------------------ ;;

    ;; One command, one railway. Movement commands pass the falling gate
    ;; first; restart is always welcome; the closed command set means the
    ;; else arm is a named refusal, never a guess.
    ;;
    ;; `loud?` (a keyword, defaulting to #t because a hand's press is the
    ;; normal case) rides the three commands a *held* key can repeat — the two
    ;; slides and the soft drop. One-shot commands ignore it: a rotate, a slam,
    ;; a hold and a restart have no repeat to be quiet about, and the pump
    ;; never delivers one. The edge is what knows whether an event was a press
    ;; or a repeat, so the edge is what answers the question.
    ;; The arrows, built once at load: a dispatch used to compose a fresh
    ;; `>=>`/`cut` closure per command. The three repeatable commands have a
    ;; loud and a quiet arm (a press announces, a repeat is the pump's tick);
    ;; the rest are one arrow each.
    (define left-loud         (>=> falling (cut try-shift <> -1 0 #t)))
    (define left-quiet        (>=> falling (cut try-shift <> -1 0 #f)))
    (define right-loud        (>=> falling (cut try-shift <> 1 0 #t)))
    (define right-quiet       (>=> falling (cut try-shift <> 1 0 #f)))
    (define down-loud         (>=> falling (cut soft-fall <> #t)))
    (define down-quiet        (>=> falling (cut soft-fall <> #f)))
    (define rotate-cw-arrow   (>=> falling (cut try-rotate <> 1)))
    (define rotate-ccw-arrow  (>=> falling (cut try-rotate <> -1)))
    (define hard-drop-arrow   (>=> falling hard-drop!))
    (define hold-arrow        (>=> falling hold-swap))

    (define* (apply-command state command (loud: loud? #t))
      (variant-match command
        ((left)       ((if loud? left-loud left-quiet) state))
        ((right)      ((if loud? right-loud right-quiet) state))
        ((down)       ((if loud? down-loud down-quiet) state))
        ((rotate-cw)  (rotate-cw-arrow state))
        ((rotate-ccw) (rotate-ccw-arrow state))
        ((hard-drop)  (hard-drop-arrow state))
        ((hold-piece) (hold-arrow state))
        ((restart)    (ok (restart-match state)))
        (else         (err (unknown-command)))))

    ;; A burst of commands: fold them through, and on a refusal *keep the
    ;; last good state and go on* — a wall does not cancel the rest of the
    ;; frame's input. The railway runs per command; the fold runs always.
    ;; A burst is a frame's worth of one hand's intents, so each command keeps
    ;; the default voice.
    (define (apply-commands state commands)
      (fold (lambda (command acc)
              (let ((result (result-bind acc (cut apply-command <> command))))
                (if (result-ok? result) result acc)))
            (ok state)
            commands))
