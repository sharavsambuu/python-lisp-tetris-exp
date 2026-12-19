;;; conductor/ai.scm — the AI: budgeted search, steering, hold probe (edge).
;;;
;;; Purpose: drive the player's own match through the same keymap a player
;;; uses — a frame-budgeted coroutine search picks a placement, then one
;;; command a frame steers to it. Included parts hold the body:
;;; `ai/search.scm` (state, reset, coroutine), `ai/score.scm` (pass A/B),
;;; `ai/steer.scm` (plan state, steering, hold probe), `ai/step.scm` (one
;;; frame).
;;;
;;; Public names: reset-ai!, clear-search!, clear-plan!, ai-step!,
;;; ai-step-match!, ai-should-hold?, best-one-ply-score, steer-toward,
;;; slam-piece!, mark-plan-unreachable!.
;;;
;;; Invariants: the search never mutates a game — it reads the board through
;;; pure probes and steers through `apply-command`; a plan is keyed by
;;; (lock count, piece kind) and a board move re-opens it; the kernel
;;; fast-path is probed once and must agree with the pure planner.
;;;
;;; See also: docs/decisions/008-module-and-test-shape.md, domain/plan.scm.

(import (scheme base)
        (rename (srfi 1) (map srfi-1:map) (for-each srfi-1:for-each))
        (srfi 88)
        (srfi 158)
        (srfi 190)
        (tetris result)
        (tetris geometry) (tetris board) (tetris bag) (tetris modes) (tetris game)
        (tetris duel) (tetris roster)
        (tetris plan) (tetris telemetry) (tetris director) (tetris campaign) (tetris locale)
        (tetris commands) (tetris gravity) (tetris rules))
  (begin
    (include "ai/search.scm")
    (include "ai/score.scm")
    (include "ai/steer.scm")
    (include "ai/step.scm")
)
