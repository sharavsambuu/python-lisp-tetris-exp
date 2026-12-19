;;; main.scm — the program.
;;;
;;; Load the bounded contexts in dependency order (a define-library registers
;;; when its file is loaded; its body runs when first imported), then the two
;;; edge modules, and hand the whole game to Scheme's own loop. Python is
;;; already waiting underneath: it built this environment, installed the
;;; window's primitives, and will not touch the game again.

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

(arcade-main)

