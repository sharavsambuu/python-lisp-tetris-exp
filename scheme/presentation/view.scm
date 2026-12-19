;;; presentation/view.scm — the painter (an edge module, not a library).
;;;
;;; This module is deliberately NOT a define-library: it speaks to the host's
;;; painter primitives, and a library's closed scope — the same fence that
;;; keeps the pure domain airtight — would refuse it. The pure contexts under
;;; ``domain/`` and ``rules/`` are real R7RS libraries; the edge is the edge.
;;;
;;; This module knows the game's shape and the host's painter primitives, and
;;; nothing else about either: it reduces a game state to rectangles and
;;; text, one host call at a time. Layout lives here as an SRFI 88 keyword
;;; table — ``cell:``, ``board-x:`` … — because a layout is a named-options
;;; thing and keywords are this dialect's atoms.
;;;
;;; The conductor draws only when something happened (the dirty flag), so the
;;; cost of a quiet frame is a few comparisons, not two hundred rectangles.
;;;
;;; Public names: window-width, window-height, duel-window-width, draw-game!,
;;; draw-duel!, draw-board!, view-reset!, show-ghost!, show-ghost?.
;;;
;;; Invariants: the painter reads state and never writes it (the one toggle,
;;; `show-ghost!`, is the player's own); a quiet frame is a few comparisons
;;; and nothing else; the included parts in `presentation/view/` share this
;;; scope (docs/decisions/008-module-and-test-shape.md).
;;;
;;; See also: presentation/fx.scm (the effects rail), conductor/arcade.scm.

(import (scheme base)
        (rename (srfi 1) (map srfi-1:map) (for-each srfi-1:for-each))
        (srfi 88)
        (srfi 89)
        (srfi 125)
        (srfi 158)
        (tetris geometry) (tetris board) (tetris bag) (tetris modes) (tetris game)
        (tetris duel) (tetris roster)
        (tetris rules) (tetris commands) (tetris locale))
  (begin
    (include "view/layout.scm")
    (include "view/board.scm")
    (include "view/panels.scm")
    (include "view/screens.scm")
    (include "view/duel.scm")
)
