# Identity contract

## Identity assertions

An identity assertion states what an observed object is. It MUST include the identity elements relevant to the operation, the observation source, and the observation time. An expected identity states what the task or authorization requires. Comparing an observation with an expectation produces a match, mismatch, or unknown result; absence of proof MUST NOT be treated as a match. A confirmed mismatch is an established conflict and requires `REFUSED` for the bound mutation. An identity that cannot yet be observed is an unavailable prerequisite and requires `BLOCKED` before execution.

Identity equality is contextual. Implementations MUST NOT assume a provider URL string, path spelling, remote name, branch name, short object ID, or local tracking ref is globally canonical. The algorithms and serialization used to normalize these values are deferred, but the semantic distinctions below are mandatory.

## Identity elements

| Identity | Required semantics | Stability and permitted change |
| --- | --- | --- |
| Repository | The intended Git object database and working repository, including a canonical local root and sufficient association to the intended provider repository when provider actions are involved. | Local location MAY change without changing provider identity; provider ownership/name MAY change through an observed transfer. Either change invalidates path- or provider-bound observations until re-established. |
| Repository-provider | The provider, provider instance/host, and immutable or provider-authoritative repository identity when available; owner/name coordinates are contextual attributes. | Coordinates MAY be renamed or transferred. A configured remote URL is only an input to resolution, not proof of current provider identity. |
| Task | A stable task ID plus accountable owner and approved scope revision. | Task ID is stable. Scope MAY change only through owner decision and MUST create a new scope revision that invalidates readiness and scope-bound authority as applicable. A task ID is not a branch name. |
| Base ref and base commit | The intended base ref and the exact full commit selected as the task start point, in the intended repository. | Ref target MAY move; the recorded base commit is immutable. A local remote-tracking ref is a cached observation, not current provider proof. |
| Task branch | The full branch ref in the intended repository and its observed exact commit, associated by policy with the task. | Ref name is stable for the task unless explicitly changed; its target normally changes during implementation. Branch naming does not establish task identity. |
| Worktree | Canonical location, Git worktree registration, repository association, checked-out branch or detached state, current commit, and relevant cleanliness/unknown-data state. | Location or registration MAY change only through an authorized operation. A filesystem path alone is insufficient proof. |
| Candidate commit | One full immutable object ID, verified as a commit in the intended repository and selected for review or integration, plus relevant configuration identity. | Immutable. Replacing it creates a new candidate and makes candidate-bound evidence, review, and authorization stale. A branch ref is not a candidate identity because it can move. |
| Published PR | Provider repository identity and provider-authoritative PR identifier, with observed head repository/ref/commit, base repository/ref/commit where available, state, and observation time. | PR identifier is stable within its provider repository; head, base target, content, and state MAY change and MUST be freshly observed when material. |
| Integrated result | Provider repository, PR or authorized change, merge strategy/outcome, resulting base ref, exact resulting commit, and the supported verification relation to the authorized candidate. | The recorded result commit is immutable; the base ref MAY advance later. Later base movement does not rewrite the recorded result but can affect current-state claims. |

Relevant configuration identity is not fully defined until FORJA-003, but any configuration that can affect identity, commands, checks, provider actions, paths, or approval rules MUST be treated as part of the subject for trust, evidence, and authorization decisions.

## Observation freshness

An observation MUST be labelled with its source and time and classified as sufficiently fresh or not sufficiently fresh for the requested operation. Freshness is an operation-specific validity condition, not a universal duration.

- An immutable commit object observed in the correct repository remains stable, but the claim that a ref points to it can become stale immediately.
- A local branch or remote-tracking ref establishes only local state at the time observed.
- Provider repository, PR, check, review, branch, and merge state require a provider-authoritative observation or another explicitly supported verification source.
- Cached provider responses MAY support diagnostics but MUST NOT support a mutation after their freshness condition has expired or a relevant change is detected.

An implementation MUST observe again immediately before publication, merge, release, destructive cleanup, credential/permission mutation, or any other operation whose target could have changed since authorization. It MUST also re-observe after a timeout, concurrent update, process that may mutate relevant repository state, or partial/unknown outcome.

## Match and refusal rules

| Condition | Required result |
| --- | --- |
| Repository object database or canonical root is not the expected repository. | Refuse every repository mutation. |
| Provider repository cannot be established. | Provider mutation is `BLOCKED`; local read-only analysis MAY continue if separately safe. |
| Provider repository is established and differs from the authorized target. | Refuse provider mutation. |
| Task ID matches but approved scope revision, owner, or objective does not. | Treat as a task mismatch; reassess readiness and authority. |
| Branch name resembles the task but full ref or repository differs. | Refuse branch-bound mutation. |
| Worktree path matches but registration, repository, branch, or current commit differs. | Refuse; do not repair, remove, or repurpose the worktree without separate authorization. |
| Exact base identity cannot be observed or the observation is stale. | Base-bound mutation is `BLOCKED` until a sufficiently fresh identity is established. |
| Exact base commit is established and differs from the expected commit. | Refuse base-bound mutation. |
| Short commit prefix is ambiguous or full object ID cannot be verified in the intended repository. | Identity is unknown; subject-bound mutation is `BLOCKED`. |
| Intended remote task branch is authoritatively absent during authorized initial publication. | Absence is a valid precondition, not a mismatch; creation still requires exact publication authorization and verified postconditions. |
| Remote task branch is authoritatively established at the exact selected and verified candidate, while the intended PR is authoritatively absent and no creation request remains pending. | This is a valid PR-only publication or recovery precondition; do not repeat or alter the remote-ref update, and verify the created PR's repository, exact head, and base. |
| Local candidate differs from a known previous remote head during an explicitly authorized update. | Apply the authorized update relation and expected-head conditions; do not treat the known prior head alone as a mismatch or imply force authority. |
| Local candidate differs from an unexpected remote or PR head, or review acceptance or merge is requested while heads differ. | Refuse and report both identities. |
| Required PR identity observation is unavailable or ambiguous. | Provider mutation is `BLOCKED`; zero matches is valid only where the selected publication mode requires authoritative absence and any prior creation request has been reconciled. |
| PR identifier is established in another repository or has an unexpected head/base/state. | Refuse provider action. |
| Integrated result cannot be related to the authorized candidate with a supported strategy. | Integration remains `UNVERIFIED` or `UNKNOWN`; refuse closure and cleanup. |

Identity mismatches MUST be reported with the expected and observed identity elements that are safe to disclose. An implementation MUST NOT automatically rewrite the expected target, switch repositories, reset refs, delete worktrees, or use force to make a mismatch disappear.

## Identity relationships

The following relationships MUST be maintained:

1. A task selects a base ref/commit and a distinct task branch/worktree context; none of those names substitutes for the task ID.
2. A worktree belongs to exactly one observed repository registration and has one current checkout state at an observation time.
3. A candidate commit belongs to the intended repository and is reachable or otherwise associated with the task branch according to later FORJA-004 policy; reachability alone does not establish authorization or task scope.
4. A published PR is bound to a provider repository and observed head/base identities. The local candidate and provider head MUST be compared explicitly when equality is required. Publication preconditions MAY instead identify an absent remote head or an exact known previous head when the authorized operation is responsible for creating or safely updating it; postconditions then require equality with the authorized candidate.
5. An integrated result is a new identity, not an alias for the original candidate. Squash and rebase strategies may create different commits; FORJA-007 owns the supported proof strategies.

## Deferred implementation choices

FORJA-004 owns provider URL alias handling, forks, transfers, case and path semantics, symlink/reparse handling, canonical worktree locations, ref validation, object-format support, and serialization. Those choices MUST implement this contract without weakening refusal behavior. FORJA-006 and FORJA-007 own provider-specific publication and integration observations respectively.
