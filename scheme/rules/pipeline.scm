;;; rules/pipeline.scm — (tetris rules)
;;;
;;; The transition layer, and the file the whole port exists to show. Every
;;; command a game receives is run through a *railway*: each step is a Kleisli
;;; arrow — state in, ``(ok state')`` or ``(err refusal)`` out — and the steps
;;; compose with the fish operator ``>=>``. There is no orchestrating if/else:
;;; the pipeline *is* the control flow, and it short-circuits in exactly one
;;; place, inside ``result-bind``.
;;;
;;; A refusal is data. The closed ``refusal`` variant names every way the game
;;; can say no — a wall, a hold already spent, a command with no game under
;;; it — so a caller can match on the reason instead of catching a bomb.
;;;
;;; Gravity and keys meet here on equal terms: a held key's command and a due
;;; gravity tick go through the same arrows, so there is exactly one lock
;;; path, one spawn path, one game-over path.
;;;
;;; Public names: apply-command, apply-commands, step-time, drop-distance,
;;; landing-row-at, landing-row-for/from-heights, landing-row/from-heights,
;;; shape-fits-at?, ghost-cells, ghost-cells/from-heights, active-cells,
;;; receive-garbage, lock-delay-ms, max-lock-resets.
;;;
;;; Invariants: every command is a railway arrow and a refusal is data (the
;;; closed `refusal` variant); one lock path, one spawn path, one game-over
;;; path; nothing here mutates a game — an arrow answers a new value.
;;;
;;; See also: docs/decisions/008-module-and-test-shape.md, rules/scoring.scm.

(define-library (tetris rules)
  (import (scheme base)
          (rename (srfi 1) (map srfi-1:map) (for-each srfi-1:for-each))
          (srfi 26)
          (srfi 89)
          (tetris result)
          (tetris contract)
          (tetris geometry) (tetris board) (tetris bag) (tetris modes) (tetris game)
          (tetris commands) (tetris kicks) (tetris scoring) (tetris gravity))
  (export apply-command
          apply-commands
          step-time
          drop-distance
          landing-row-at
          landing-row-for/from-heights
          landing-row/from-heights
          shape-fits-at?
          ghost-cells
          ghost-cells/from-heights
          active-cells
          receive-garbage
          lock-delay-ms
          max-lock-resets)

  ;; The body, split by concern: textual inclusion keeps one scope and one
  ;; namespace (the refusal variant, the arrows, the landing probes).
  ;; The `define/contract` macro, in this library's own scope, first.
  (include "../core/contract/macro.scm"
           "pipeline/gates.scm"
           "pipeline/probes.scm"
           "pipeline/arrows.scm"
           "pipeline/garbage.scm"
           "pipeline/gravity.scm"
           "pipeline/commands.scm")
)
