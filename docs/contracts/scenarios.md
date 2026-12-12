# Contract conformance scenarios

## Use

These technology-independent scenarios define observable behavior for later unit, mocked-provider, disposable-fixture, negative-path, and fault-injection tests. Scenario steps do not authorize execution against a real repository. Each implementation test MUST substitute verified disposable resources for destructive operations.

## Scenarios

### `SC-001` Successful task lifecycle

- **Given:** a `PROPOSED` task is `READY`; exact repository, provider, base, intended branch, and new or policy-permitted existing task-context identities are established; the owner has authorized bounded implementation.
- **When:** start postconditions are verified; implementation selects candidate `C1`; all required checks PASS against `C1` and configuration `K1`; publication, review, merge, integration verification, and closure complete under their separate rules.
- **Expected outcome:** every operation is `SUCCEEDED_VERIFIED`; no transition requires its own postcondition before execution.
- **Resulting state dimensions:** task phases progress through `ACTIVE`, `INTEGRATION_PENDING`, `INTEGRATED`, then `CLOSED`; publication is `PUBLISHED`, review is `ACCEPTED`, merge authorization is `GRANTED`, and integration is `VERIFIED`. Cleanup is independently `COMPLETE`, `DEFERRED`, or `NOT_APPLICABLE`.
- **Evidence implications:** evidence binds each transition to exact identities, current configuration, actual outcomes, and verified postconditions.
- **Authorization implications:** publication and merge have distinct grants. Closure does not imply cleanup authority.

### `SC-002` Missing start prerequisite

- **Given:** a task has an owner and scope but no approved verification plan, so readiness is `NOT_READY`.
- **When:** task start is requested.
- **Expected outcome:** start is `BLOCKED` before branch/worktree mutation.
- **Resulting state dimensions:** task remains `PROPOSED`; readiness remains `NOT_READY`; candidate remains `NONE`.
- **Evidence implications:** record the missing readiness criterion and absence of side effects.
- **Authorization implications:** task-start authorization, if present, does not waive the prerequisite and remains usable only if its conditions stay valid.

### `SC-003` Invalid transition

- **Given:** a task is `ACTIVE`, has candidate `SELECTED`, and has no published PR, accepted review, or merge authorization.
- **When:** integration is requested.
- **Expected outcome:** the invalid transition is `REFUSED` before provider mutation; that established prohibition takes precedence over the missing prerequisites.
- **Resulting state dimensions:** task remains `ACTIVE` and integration remains `NOT_ATTEMPTED`.
- **Evidence implications:** report the invalid transition, unmet conditions, and absence of provider effects.
- **Authorization implications:** tool capability or owner identity does not make the transition valid or grant merge authority.

### `SC-004` Wrong repository

- **Given:** the task expects provider repository `A` and local repository object database `LA`, but the current directory resolves to repository `LB` associated with provider repository `B`.
- **When:** selection, publication, merge, or cleanup is requested for the task.
- **Expected outcome:** every mutation is `REFUSED`; the implementation MUST NOT retarget the task to `B` or modify either repository to manufacture a match.
- **Resulting state dimensions:** all task dimensions remain unchanged.
- **Evidence implications:** record expected and observed repository identities without rewriting either.
- **Authorization implications:** any grant for `A` is inapplicable to `B`.

### `SC-005` Wrong branch or worktree

- **Given:** the expected full branch ref is checked out in registered worktree `W1`, but the current path is `W2`, or the path spelling is `W1` while Git registration/branch/current commit differs.
- **When:** bounded implementation or candidate selection is requested.
- **Expected outcome:** the operation is `REFUSED` before file or ref mutation. The implementation MUST NOT switch, reset, delete, repurpose, or implicitly adopt the unexpected worktree.
- **Resulting state dimensions:** task and candidate dimensions remain unchanged.
- **Evidence implications:** record path, registration, repository, branch, and current commit observations.
- **Authorization implications:** the start grant applies only to the matching context; corrective mutation requires separate authority.

### `SC-006` Denied authorization

- **Given:** candidate `C1` is verified and publication prerequisites pass, but the accountable human explicitly denies publication.
- **When:** publication is requested again without a material change to the request.
- **Expected outcome:** publication is `REFUSED` and no provider write occurs.
- **Resulting state dimensions:** candidate remains `VERIFIED`; publication remains `UNPUBLISHED`.
- **Evidence implications:** preserve the denial and no-effect observation.
- **Authorization implications:** passing checks and AI recommendations do not override denial; repeated prompting is not a recovery path.

### `SC-007` Candidate changed after validation

- **Given:** all required checks PASS for candidate `C1` and review accepts `C1`.
- **When:** the task branch advances to `C2` before merge authorization or integration.
- **Expected outcome:** `C2` MUST be explicitly selected as a different candidate; validation and review for `C1` do not transfer, and merge is `BLOCKED` pending applicable work for `C2`.
- **Resulting state dimensions:** the current candidate becomes `SELECTED` for `C2`; prior candidate verification and review are `STALE`.
- **Evidence implications:** preserve PASS and review as historical evidence for `C1`; rerun applicable checks for `C2`.
- **Authorization implications:** candidate-bound publication or merge authorization for `C1` cannot authorize `C2`.

### `SC-008` Configuration changed after approval

- **Given:** candidate `C1` was validated and approved using trust-sensitive configuration `K1`.
- **When:** configuration changes to `K2` without changing the commit identifier used by an external system, or the execution source for validation otherwise differs.
- **Expected outcome:** execution dependent on `K2` is `BLOCKED` pending trust review and revalidation; `C1` is not treated as a new commit.
- **Resulting state dimensions:** candidate `C1` becomes `STALE`; review and authorization become `STALE` only where dependent.
- **Evidence implications:** record both configuration identities and the affected dependencies; explicit applicability rules MAY preserve proven-unaffected evidence.
- **Authorization implications:** general task approval MUST NOT silently trust `K2`; affected grants require reassessment.

### `SC-009` Missing required check

- **Given:** policy requires checks `A` and `B`; `A` passes, but the tool for `B` is unavailable.
- **When:** verification is aggregated.
- **Expected outcome:** verification is `BLOCKED`, not `FAILED`.
- **Resulting state dimensions:** candidate remains `SELECTED` or `STALE` and MUST NOT become `VERIFIED`.
- **Evidence implications:** `A` is `PASS`; `B` is `NOT RUN` with the unavailability reason; the outcomes remain distinct.
- **Authorization implications:** exact risk acceptance MAY affect a transition only if explicit policy permits it; it MUST NOT rewrite `NOT RUN` as PASS.

### `SC-010` Local and remote candidate mismatch

- **Given:** local selected candidate is `C2`, while a fresh provider observation shows remote or PR head `C1`, and the request does not identify `C1` as the authorized previous head of a safe update.
- **When:** publication update, review acceptance, or merge is requested as though the heads match.
- **Expected outcome:** the confirmed unexpected mismatch makes the operation `REFUSED`; no force update or implicit candidate substitution occurs.
- **Resulting state dimensions:** publication and review remain at their observed states; integration does not advance.
- **Evidence implications:** report both commit identities and keep local and provider evidence separate.
- **Authorization implications:** authorization for `C2` does not apply to merging `C1`, and review of `C1` does not apply to `C2`.

### `SC-011` PR changed after review

- **Given:** human review accepts PR head `C1`, base `B1`, and relevant content/configuration.
- **When:** the PR head changes to `C2`, the base changes, or trust-sensitive content changes before merge.
- **Expected outcome:** integration is `BLOCKED` pending affected revalidation and review.
- **Resulting state dimensions:** review becomes `STALE`; candidate verification and merge authorization become `STALE` where dependent.
- **Evidence implications:** retain the review for its original subject and identify each affected dependency.
- **Authorization implications:** a new review and any required reauthorization MUST identify the updated PR subject.

### `SC-012` Unsupported or unknown merge outcome

- **Given:** merge is authorized for candidate `C1`, but the provider reports completion with a history shape not supported by the configured verification strategy, or the resulting commit cannot be established.
- **When:** integration verification runs.
- **Expected outcome:** verification is `BLOCKED` when a supported proof is unavailable, or remains `UNKNOWN` where attempted effects cannot be determined; closure and cleanup do not proceed.
- **Resulting state dimensions:** task remains `INTEGRATION_PENDING`; integration is `UNVERIFIED` or `UNKNOWN`.
- **Evidence implications:** record the provider response and observations without claiming integration success.
- **Authorization implications:** the merge grant does not authorize destructive diagnosis, unsupported acceptance, closure, or cleanup.

### `SC-013` Partial cleanup failure

- **Given:** verified integration exists and a human authorizes deletion of exact clean resources `W1` and `R1`; deletion of one verified target succeeds but the other operation fails.
- **When:** cleanup reports its result.
- **Expected outcome:** the operation is `PARTIAL`; the whole cleanup MUST NOT be blindly repeated or force-completed.
- **Resulting state dimensions:** cleanup becomes `PARTIAL`; task phase and integration remain unchanged.
- **Evidence implications:** list completed and remaining effects and re-observe registration, refs, paths, and data before recovery.
- **Authorization implications:** a changed recovery action or target requires new authorization.

### `SC-014` Untracked data must be preserved

- **Given:** cleanup targets registered worktree `W1`, but the immediate pre-mutation observation finds untracked or otherwise unknown data.
- **When:** worktree removal is requested.
- **Expected outcome:** the confirmed unsafe condition makes cleanup `REFUSED` before deletion; the data is preserved.
- **Resulting state dimensions:** cleanup remains `NOT_STARTED` or becomes `DEFERRED`; other dimensions remain unchanged.
- **Evidence implications:** report the presence, not sensitive contents, of unknown data.
- **Authorization implications:** earlier cleanup authorization is invalid under the changed condition; a human must choose and authorize a preservation plan.

### `SC-015` Retry after ambiguous provider result

- **Given:** a publication request for candidate `C1` times out after transmission, and the client cannot determine whether a PR was created.
- **When:** the operation considers retrying.
- **Expected outcome:** the first attempt is `UNKNOWN`; no second create request occurs until authoritative reconciliation finds exactly one matching PR, confirms absence, or remains ambiguous.
- **Resulting state dimensions:** publication is `UNKNOWN`, then becomes `PUBLISHED` for one verified match or `UNPUBLISHED` for confirmed absence; ambiguity leaves it `UNKNOWN`.
- **Evidence implications:** preserve request identifiers and every reconciliation observation as separate evidence.
- **Authorization implications:** reuse is allowed only if the reconciled retry is the same bounded action and cannot duplicate effects; otherwise reauthorization is required.

### `SC-016` Deferred cleanup after successful integration

- **Given:** integration result `R1` is verified and all delivery acceptance criteria are satisfied, but the owner elects to retain the task branch and worktree for a stated period or reason.
- **When:** task closure is approved.
- **Expected outcome:** closure is `SUCCEEDED_VERIFIED`; retained resources and reason are recorded, and no deletion occurs.
- **Resulting state dimensions:** task becomes `CLOSED`; integration remains `VERIFIED`; cleanup becomes `DEFERRED`.
- **Evidence implications:** closure evidence identifies `R1` and the deferred disposition.
- **Authorization implications:** closure approval does not grant future cleanup; a later cleanup request requires fresh identities and explicit authorization.

### `SC-017` First task start with no existing branch or worktree

- **Given:** a `PROPOSED`, `READY` task has verified repository, scope, base ref and commit, intended branch and worktree location; both intended resources are confirmed absent and safe to create.
- **When:** the owner authorizes start and the implementation creates the task context.
- **Expected outcome:** start is `SUCCEEDED_VERIFIED` only after branch creation, worktree registration, repository and branch association, initial checkout, expected commit, and cleanliness are verified.
- **Resulting state dimensions:** task becomes `ACTIVE`; candidate is `NONE` or `DRAFT`; readiness remains `READY`.
- **Evidence implications:** record absence preconditions separately from created-resource postconditions.
- **Authorization implications:** the start grant covers only the exact intended context and bounded creation effects.

### `SC-018` Partial branch and worktree creation

- **Given:** a new-context start is authorized and its preconditions pass.
- **When:** branch creation succeeds but worktree creation or postcondition verification fails or becomes indeterminate.
- **Expected outcome:** start is `PARTIAL` when the created branch is known, or `UNKNOWN` when effects cannot be fully determined; recovery inventories actual state before any retry.
- **Resulting state dimensions:** task remains `PROPOSED`; candidate remains `NONE`; the partial resource is recorded outside successful activation.
- **Evidence implications:** preserve the successful branch effect, failure or ambiguity, and later reconciliation as separate facts.
- **Authorization implications:** the start grant does not imply deletion, repurposing, blind retry, or adoption of an unexpected resource.

### `SC-019` Initial publication with no remote task branch

- **Given:** candidate `C1` is `VERIFIED`; authoritative observation confirms the intended remote task branch and PR are absent; publication authorization covers creating both for exact repository, head, base, content, and draft status.
- **When:** initial publication executes.
- **Expected outcome:** absence is accepted as a precondition; publication succeeds only after remote branch and PR heads independently verify as `C1` with the expected base.
- **Resulting state dimensions:** publication becomes `PUBLISHED`; review becomes `PENDING` when requested; candidate remains `VERIFIED`.
- **Evidence implications:** record authoritative absence, provider effects, and verified remote and PR postconditions.
- **Authorization implications:** the grant covers the specified creations only and grants neither force update nor merge.

### `SC-020` Authorized update from a known previous remote candidate

- **Given:** local candidate `C2` is `VERIFIED`; fresh observations establish remote and PR head `C1`; policy permits the `C1` to `C2` relation; authorization explicitly covers that exact ref and PR update.
- **When:** candidate update publication executes without force.
- **Expected outcome:** `C1` is treated as the authorized previous state, not an unexpected mismatch; success requires remote and PR heads to verify as `C2`.
- **Resulting state dimensions:** publication remains `PUBLISHED`; review becomes `PENDING` or `STALE` according to policy; candidate remains `VERIFIED`.
- **Evidence implications:** record `C1`, the permitted update relation, mutation responses, and independent `C2` postconditions.
- **Authorization implications:** authorization is limited to the exact observed prior state and does not cover force or a different concurrent head.

### `SC-021` Unexpected concurrent remote branch movement

- **Given:** publication was authorized from remote head `C1` to candidate `C2`, but a fresh final observation establishes unexpected head `CX`, or state changes after the final observation.
- **When:** the update is about to execute or has begun.
- **Expected outcome:** before effects, confirmed `CX` makes the operation `REFUSED`; after possible effects, the outcome is `PARTIAL` or `UNKNOWN` and reconciliation precedes any retry.
- **Resulting state dimensions:** publication remains at its observed state or becomes `UNKNOWN`; review and merge do not advance.
- **Evidence implications:** record `C1`, `C2`, `CX`, observation times, and every possible effect.
- **Authorization implications:** the grant conditioned on `C1` is inapplicable to `CX`; force or overwrite is not implied.

### `SC-022` Remote ref updated but PR creation fails, is unknown, or later resumes

- **Given:** initial publication of `C1` is authorized and the remote ref update succeeds.
- **When:** PR creation returns a verified failure or an indeterminate response, and recovery later reconciles the remote ref, PR state, and any pending creation request.
- **Expected outcome:** the original attempt is `PARTIAL` for verified PR failure or `UNKNOWN` for indeterminate PR state. If fresh authoritative reconciliation establishes remote head `C1`, authoritative PR absence, and no pending creation request, an authorized continuation creates only the PR and verifies its repository, exact head `C1`, and base without repeating the ref update. Unreliable absence is `BLOCKED`; confirmed unexpected identity or policy violation is `REFUSED`.
- **Resulting state dimensions:** publication is `UNPUBLISHED` only after confirmed PR absence, remains `UNKNOWN` while reconciliation is incomplete, and becomes `PUBLISHED` after the PR-only continuation is verified; the remote ref effect remains recorded throughout.
- **Evidence implications:** preserve successful ref verification, PR request identifiers, the original failure or ambiguity, reconciliation observations, and PR-only postconditions as separate historical evidence.
- **Authorization implications:** continuation requires authority for the exact remaining PR creation and attributes; it MUST NOT imply a repeated remote-ref update. Existing authority may be reused only if it still covers that bounded non-duplicating action; otherwise a new grant is required.

### `SC-023` Unknown merge reconciled as having no integration effect

- **Given:** an attempted merge produced `UNKNOWN`; task is `INTEGRATION_PENDING`; later authoritative observations can establish provider processing and resulting base state.
- **When:** supported reconciliation proves no merge occurred, no processing remains pending, and no integration effect remains.
- **Expected outcome:** reconciliation records a separate `SUCCEEDED_VERIFIED` observation of absence; no blind merge retry occurs.
- **Resulting state dimensions:** task returns to `ACTIVE`; integration becomes `NOT_ATTEMPTED`; candidate, review, and merge authorization are reassessed and may remain current or become `STALE` independently.
- **Evidence implications:** preserve the original `UNKNOWN` attempt and append the absence proof and reassessment results.
- **Authorization implications:** retry is allowed only if policy permits it and merge authorization is independently shown valid for the current subject, or a new grant is obtained.

### `SC-024` Abandonment with unresolved integration effects

- **Given:** a merge attempt has unresolved possible effects and the owner decides not to continue implementation.
- **When:** abandonment and destructive cleanup are requested.
- **Expected outcome:** abandonment intent is recorded but does not replace the unresolved phase; destructive cleanup is `REFUSED` until authoritative reconciliation proves safety.
- **Resulting state dimensions:** task remains `INTEGRATION_PENDING`; integration remains `UNKNOWN`; cleanup remains `NOT_STARTED` or becomes `DEFERRED`.
- **Evidence implications:** preserve the attempt, abandonment intent, unresolved obligations, resources, and cleanup refusal.
- **Authorization implications:** abandonment authority and even cleanup authorization cannot waive unresolved integration effects.

### `SC-025` Confirmed identity mismatch versus unavailable observation

- **Given:** two otherwise identical mutation requests differ only in identity evidence: request A establishes an unexpected repository or head; request B cannot obtain a required authoritative identity observation.
- **When:** each request is preflighted.
- **Expected outcome:** A is `REFUSED` for confirmed mismatch; B is `BLOCKED` for the unavailable prerequisite; neither mutates state.
- **Resulting state dimensions:** all lifecycle dimensions remain unchanged for both requests.
- **Evidence implications:** A records expected and observed identities; B records the missing source and why identity remains unknown.
- **Authorization implications:** valid authorization cannot cure A's mismatch and remains insufficient for B until identity is established.

### `SC-026` Revalidation of an unchanged candidate with stale evidence

- **Given:** immutable candidate `C1` was verified under current configuration `K1`, but applicable evidence freshness expires while commit and relevant configuration remain unchanged.
- **When:** current `C1`, `K1`, trust conditions, and required check set are re-established and affected checks rerun.
- **Expected outcome:** revalidation is allowed without selecting a new candidate; success requires current acceptable evidence for every dependency.
- **Resulting state dimensions:** candidate moves from `STALE` back to `VERIFIED`; unaffected review or authorization remains current only where an explicit applicability rule proves independence.
- **Evidence implications:** preserve the earlier PASS as stale historical evidence and append new results; do not invalidate proven-unrelated evidence.
- **Authorization implications:** validation uses current configuration trust; transition grants are reassessed only where they depend on the stale evidence.

## Coverage map

| Contract concern | Scenarios |
| --- | --- |
| Happy path and separated lifecycle dimensions | `SC-001`, `SC-016`, `SC-017` |
| Missing prerequisites, invalid transitions, and deterministic outcomes | `SC-002`, `SC-003`, `SC-009`, `SC-025` |
| Repository, branch, worktree, candidate, and provider identity | `SC-004`, `SC-005`, `SC-010`, `SC-017`, `SC-018`, `SC-025` |
| Initial publication, safe update, concurrency, and partial publication | `SC-015`, `SC-019` through `SC-022` |
| Denied, stale, and distinct authorization | `SC-006` through `SC-008`, `SC-011`, `SC-020`, `SC-023`, `SC-026` |
| Evidence invalidation, applicability, and check outcomes | `SC-007` through `SC-012`, `SC-026` |
| Integration reconciliation and unresolved effects | `SC-012`, `SC-023`, `SC-024` |
| Unknown and partial effects, retry, and preservation | `SC-012` through `SC-015`, `SC-018`, `SC-021` through `SC-024` |
| Independent closure and cleanup | `SC-013`, `SC-014`, `SC-016`, `SC-024` |
