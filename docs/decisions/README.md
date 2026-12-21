# Decision records

Short records of choices the code makes on purpose, so a later reader can
tell a decision from an accident. Each one is referenced from a `;; Why:`
comment in the code it governs.

| # | Decision | Governs |
|---|---|---|
| [001](001-b2b-attack-semantics.md) | The back-to-back attack bonus rides the `cleared` fact's flag, on every link | `rules/pipeline.scm`, `versus/duel.scm` |
| [002](002-well-edge-convention.md) | The well's edge is a wall at `matrix-height` | `domain/telemetry.scm`, `domain/plan.scm` |
| [003](003-kernel-duplication-and-parity.md) | Why the Python kernel duplicates the planner, and how parity is pinned | `host/ai_kernel.py`, `tests/test_kernel_and_fences.py` |
| [004](004-srfi-adoption.md) | Which SRFIs the project uses, and which it deliberately does not | `scheme/` |
| [005](005-solo-key-legend.md) | The solo key legend shows all twelve rows | `presentation/view.scm`, `rules/commands.scm` |
| [006](006-api-renames.md) | The exported API renames (`playing?`, `started-game`, `piece-*`, `game-*`) | all libraries |
| [007](007-optional-features.md) | Optional features not adopted (SRFI 180 profile JSON, attract mode) | `conductor/`, `host/` |
| [008](008-module-and-test-shape.md) | `include` parts, SRFI 64 test kit, generator-driven self-play | `presentation/`, `rules/`, `conductor/`, `tests/` |
| [009](009-main-thread-frames.md) | Frames stay on the main thread — the SRFI 226 prompt became a raised sentinel | `conductor/arcade.scm`, `conductor/duel.scm`, `host/` |
| [010](010-contracts.md) | Runtime contracts: `define/contract`, the switch, the eight contracted boundary functions, the property suite's game invariant | `core/contract.scm`, `core/contract/macro.scm`, `domain/`, `rules/`, `tests/scm/property-tests.scm` |

Open items deferred: the profile's JSON stays in Python (decision 007), and
the attract-mode fiber stays optional (decision 007).
