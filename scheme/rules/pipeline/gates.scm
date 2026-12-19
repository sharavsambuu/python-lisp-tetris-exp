;;; rules/pipeline/gates.scm — included by rules/pipeline.scm: the refusal set and the gates.

    ;; The closed set of ways the game says no.
    (define-variant refusal (wall) (hold-used) (inactive) (unknown-command))

    ;; The closed set of drops: a soft drop is a row at a time under the
    ;; player's hand, a hard drop is the slam to the ghost. The rate a row
    ;; pays is the mode's policy, read by kind.
    (define-variant drop-kind (soft) (hard))

    ;; A game that can take a falling-piece command: the right phase *and* a
    ;; piece under gravity. This gate is the first arrow on every such track.
    (define (falling state)
      (if (and (playing? state) (game-active-piece state))
          (ok state)
          (err (inactive))))

    (define (live-game state)
      (and (playing? state) (game-active-piece state)))

    (define (fits-at? state name rot x y)
      (cells-fit? (game-board state) (cells-at name rot x y)))

