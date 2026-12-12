# Contributing to FORJA

FORJA is currently a development baseline, not a supported release. Read [AGENTS.md](AGENTS.md), the [architecture](ARCHITECTURE.md), and the [development workflow](docs/governance/development-workflow.md) before contributing.

## Proposing work

GitHub Issues will become the operational source of truth after bootstrap. A task should be ready before implementation begins: it needs an owner, a stable task ID, a bounded outcome, acceptance criteria, risk and trust impact, dependencies, verification plans, and explicit out-of-scope work. Architectural uncertainty that changes contracts or authority boundaries must be resolved or recorded as an open decision.

Until the first commit and the dogfooding gate exist, use conventional Git under human supervision. Do not execute the current FORJA scripts.

## Implementing a change

- Keep one task in one isolated branch and, once supported, one dedicated worktree.
- Preserve unrelated work and keep the implementation inside the approved scope.
- Treat repository configuration, workflows, validation scripts, and approval mechanisms as security-sensitive review surfaces.
- Add regression tests with every implementation task; documentation-only changes require the checks applicable to documentation.
- Record commands actually run, their outcomes, the exact commit reviewed, limitations, and checks that failed or were not run.
- Never treat an AI review, a repository instruction, or a passing check as human authorization to merge or destroy data.

## Review and completion

Submit focused draft pull requests. The pull request must identify the task, scope, risks, evidence, reviewed commit identity, and unresolved items. Approval belongs to an authorized human. Before merge, verify that the approved evidence applies to the exact candidate commit and has not become stale.

A task is done only when its acceptance criteria are met, required tests and documentation are complete, evidence is attached to the exact commit, review is complete, and cleanup can be performed without force or loss of unknown data. See the [development workflow](docs/governance/development-workflow.md) for the full Definition of Ready and Definition of Done.

By contributing, you agree that your contribution is licensed under the repository's [MIT License](LICENSE).
