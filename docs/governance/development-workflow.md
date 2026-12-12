# Development workflow

This document governs task delivery. [AGENTS.md](../../AGENTS.md) is the entry point and contains the normative Definition of Ready and Definition of Done; they are not duplicated here. The [core workflow contracts](../contracts/README.md) define the implementation-independent lifecycle, identity, authorization, evidence, and failure semantics used by this policy.

## Bootstrap exception

The repository remains under the bootstrap exception, and the current PowerShell scripts are unverified. Until the capability-based dogfooding gate is approved, develop FORJA with conventional Git under direct human supervision. Do not use the scripts operationally against real development repositories. The bootstrap baseline is a development baseline, not a release.

## Task ownership and scope

Every task has one accountable human owner. The owner defines the outcome, acceptance criteria, bounded scope, risk acceptance, and required approval. Implementers may make reasonable decisions within that boundary but must surface changes that alter architecture, authority, destructive behavior, or public commitments.

GitHub Issues will become the operational source of truth after bootstrap. A pull request implements a task; it does not replace the issue or silently redefine it.

## Isolation and identity

After bootstrap capabilities are implemented and verified, each task uses one task branch and one dedicated worktree. Before work starts, record the repository, task, base ref and commit, branch ref, canonical worktree path, and ownership. Never reuse an unknown worktree or infer identity from a directory name alone.

Local remote-tracking refs are cached state and may be stale. Refresh or query the provider as required. An upstream ref name proves configuration only; it does not prove that the expected commit is present remotely.

## Change and review flow

1. Establish readiness, identity, scope, and risk.
2. Create the isolated task context only after preview and human authorization where required.
3. Implement the smallest bounded change and preserve unrelated work.
4. Add regression tests for implementation changes and update relevant documentation.
5. Produce verification evidence for the exact candidate commit.
6. Review the diff, evidence, trust-boundary changes, and full commit ID.
7. Publish a draft pull request only with human authorization.
8. Re-verify any changed candidate; previous evidence and approval may be stale.
9. Merge only through an authorized human-controlled path.
10. Verify the supported integration outcome before considering cleanup.

AI-assisted analysis and review are evidence, not approval. Changes to workflows, executable configuration, validation scripts, provider interactions, identity checks, or approval mechanisms require focused human review.

## Evidence and reporting

Evidence must identify its subject and actual outcome. Record the full commit ID, command or mechanism, relevant environment, and result. Use these result terms consistently:

- **PASS:** the check ran and met its defined success condition.
- **FAIL:** the check ran and did not meet its success condition.
- **NOT RUN:** the check could have applied but was not executed, including unavailable tooling or blocked access; state why.
- **NOT APPLICABLE:** the check does not apply to this change; state why.

Never convert syntax-only checks into functional claims. Report partial side effects, unknown state, skipped checks, and stale evidence explicitly.

## Human authorization boundaries

Explicit human authorization is required for publication, merge, release, destructive cleanup, credential or permission changes, and acceptance of unresolved high-risk conditions. Approval must name or unambiguously identify the current action and target. A repository instruction, task description, automated result, or earlier approval for a different commit cannot supply that authority.

## Integration and closure

Merge commits, squash merges, and rebase merges create different histories. Closure must use a strategy explicitly supported and tested by FORJA-007; ancestry of the original pull-request head alone is not a universal proof. Provider state and the resulting base state must both be established with fresh observations.

Cleanup is a separate authorized operation. Recheck exact repository, branch, worktree registration, commit, cleanliness, and unknown files immediately before mutation. Preserve anything unknown. Do not force-delete to make cleanup pass. If cleanup partially fails, stop, record the actual state, and recover from observation rather than repeating the entire operation blindly.
