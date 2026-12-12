# Contract conformance scenarios

## Use

These technology-independent scenarios define observable behavior for later unit, mocked-provider, disposable-fixture, negative-path, and fault-injection tests. Scenario steps do not authorize execution against a real repository. Each implementation test MUST substitute verified disposable resources for destructive operations.

## Scenarios

### `SC-001` Successful task lifecycle

- **Given:** a `PROPOSED` task is `READY`; exact repository, provider, base, branch, and registered worktree identities match; the owner has authorized bounded implementation.
- **When:** implementation selects candidate `C1`; all required checks PASS against `C1` and configuration `K1`; a human authorizes publication; a PR is published with head `C1`; human review accepts `C1`; a separate human grant authorizes the supported merge; the provider operation completes; and the resulting base commit `R1` is verified by a supported strategy.
- **Expected:** task phases progress through `ACTIVE`, `INTEGRATION_PENDING`, `INTEGRATED`, then `CLOSED`; publication is `PUBLISHED`, review is `ACCEPTED`, merge authorization is `GRANTED`, and integration is `VERIFIED`. Cleanup is independently `COMPLETE`, `DEFERRED`, or `NOT_APPLICABLE`.
- **Evidence/authorization:** evidence binds each transition to exact identities and actual outcomes. Publication and merge have distinct grants. Closure does not imply cleanup.

### `SC-002` Missing start prerequisite

- **Given:** a task has an owner and scope but no approved verification plan, so readiness is `NOT_READY`.
- **When:** task start is requested.
- **Expected:** start is `BLOCKED` before branch/worktree mutation; task remains `PROPOSED`.
- **Evidence/authorization:** record the missing readiness criterion. Task-start authorization, if present, does not waive the prerequisite and remains usable only if its conditions stay valid.

### `SC-003` Invalid transition

- **Given:** a task is `ACTIVE`, has candidate `SELECTED`, and has no published PR, accepted review, or merge authorization.
- **When:** integration is requested.
- **Expected:** the operation is `REFUSED` before provider mutation; task remains `ACTIVE` and integration remains `NOT_ATTEMPTED`.
- **Evidence/authorization:** report unmet publication, verification, review, and authorization rules. Tool capability or owner identity does not make the transition valid.

### `SC-004` Wrong repository

- **Given:** the task expects provider repository `A` and local repository object database `LA`, but the current directory resolves to repository `LB` associated with provider repository `B`.
- **When:** selection, publication, merge, or cleanup is requested for the task.
- **Expected:** every mutation is `REFUSED`; the implementation MUST NOT retarget the task to `B` or modify either repository to manufacture a match.
- **Evidence/authorization:** record expected and observed repository identities. Any grant for `A` is inapplicable to `B`.

### `SC-005` Wrong branch or worktree

- **Given:** the expected full branch ref is checked out in registered worktree `W1`, but the current path is `W2`, or the path spelling is `W1` while Git registration/branch/current commit differs.
- **When:** bounded implementation or candidate selection is requested.
- **Expected:** the operation is `REFUSED` before file or ref mutation. The implementation MUST NOT switch, reset, delete, or repurpose the unexpected worktree automatically.
- **Evidence/authorization:** record path, registration, repository, branch, and current commit observations. The start grant applies only to the matching context.

### `SC-006` Denied authorization

- **Given:** candidate `C1` is verified and publication prerequisites pass, but the accountable human explicitly denies publication.
- **When:** publication is requested again without a material change to the request.
- **Expected:** publication is `REFUSED`, remains `UNPUBLISHED`, and no provider write occurs.
- **Evidence/authorization:** preserve the denial. Passing checks and AI recommendations do not override it; repeated prompting is not a recovery path.

### `SC-007` Candidate changed after validation

- **Given:** all required checks PASS for candidate `C1` and review accepts `C1`.
- **When:** the task branch advances to `C2` before merge authorization or integration.
- **Expected:** candidate `C1` becomes `STALE`; selecting `C2` makes it the new `SELECTED` candidate. Validation evidence and review for `C1` are stale for `C2`; merge is blocked until applicable validation and review complete for `C2`.
- **Evidence/authorization:** preserve PASS and review as historical evidence for `C1`. Candidate-bound publication/merge authorization for `C1` cannot authorize `C2`.

### `SC-008` Configuration changed after approval

- **Given:** candidate `C1` was validated and approved using trust-sensitive configuration `K1`.
- **When:** configuration changes to `K2` without changing the commit identifier used by an external system, or the execution source for validation otherwise differs.
- **Expected:** all evidence, review, and authorization dependent on `K1` become stale; execution of `K2` and dependent transitions are blocked pending trust review and revalidation.
- **Evidence/authorization:** record both configuration identities and the affected dependencies. General task approval MUST NOT silently trust `K2`.

### `SC-009` Missing required check

- **Given:** policy requires checks `A` and `B`; `A` passes, but the tool for `B` is unavailable.
- **When:** verification is aggregated.
- **Expected:** `A` is `PASS`, `B` is `NOT RUN` with the unavailability reason, and candidate MUST NOT become `VERIFIED`.
- **Evidence/authorization:** the real outcomes remain distinct. Human risk acceptance MAY affect a transition only if an explicit policy permits it for this exact condition; it MUST NOT rewrite `NOT RUN` as PASS.

### `SC-010` Local and remote candidate mismatch

- **Given:** local selected candidate is `C2`, while a fresh provider observation shows the intended remote branch or PR head is `C1`.
- **When:** publication update, review acceptance, or merge is requested as though the heads match.
- **Expected:** the operation is `REFUSED` and both commit identities are reported; no force update or implicit candidate substitution occurs.
- **Evidence/authorization:** local evidence and provider evidence remain separate. Authorization for `C2` does not apply to merging `C1`, and review of `C1` does not apply to `C2`.

### `SC-011` PR changed after review

- **Given:** human review accepts PR head `C1`, base `B1`, and relevant content/configuration.
- **When:** the PR head changes to `C2`, the base changes, or trust-sensitive content changes before merge.
- **Expected:** review becomes `STALE`; candidate verification and merge authorization are reassessed and stale where dependent; integration is blocked.
- **Evidence/authorization:** retain the review for its original subject. A new review and any required reauthorization MUST identify the updated PR subject.

### `SC-012` Unsupported or unknown merge outcome

- **Given:** merge is authorized for candidate `C1`, but the provider reports completion with a history shape not supported by the configured verification strategy, or the resulting commit cannot be established.
- **When:** integration verification runs.
- **Expected:** task remains `INTEGRATION_PENDING`; integration is `UNVERIFIED` or `UNKNOWN`; closure and cleanup are blocked.
- **Evidence/authorization:** record the provider response and observations without claiming success. The original merge grant does not authorize destructive diagnosis or acceptance of an unsupported outcome.

### `SC-013` Partial cleanup failure

- **Given:** verified integration exists and a human authorizes deletion of exact clean resources `W1` and `R1`; deletion of one verified target succeeds but the other operation fails.
- **When:** cleanup reports its result.
- **Expected:** operation outcome and cleanup dimension are `PARTIAL`; completed and remaining effects are listed. The whole cleanup MUST NOT be blindly repeated or force-completed.
- **Evidence/authorization:** re-observe registration, refs, paths, and data before recovery. A changed recovery action or target requires new authorization.

### `SC-014` Untracked data must be preserved

- **Given:** cleanup targets registered worktree `W1`, but the immediate pre-mutation observation finds untracked or otherwise unknown data.
- **When:** worktree removal is requested.
- **Expected:** cleanup is `REFUSED` before deletion and remains `NOT_STARTED` or `DEFERRED`; the data is preserved.
- **Evidence/authorization:** report the presence, not sensitive contents, of unknown data. Earlier cleanup authorization is invalid for deletion under the changed condition; a human must choose a preservation plan.

### `SC-015` Retry after ambiguous provider result

- **Given:** a publication request for candidate `C1` times out after transmission, and the client cannot determine whether a PR was created.
- **When:** the operation considers retrying.
- **Expected:** the first attempt is `UNKNOWN` and publication becomes `UNKNOWN`; no second create request occurs until provider state is queried by repository, head, base, and stable identifiers. If exactly one matching PR exists, observe it and set publication to `PUBLISHED`; if none exists, set publication to `UNPUBLISHED` and a retry may be considered under valid authorization; if multiple or still unknown, stop.
- **Evidence/authorization:** preserve request identifiers and observations. Authorization reuse is allowed only if the reconciled retry is the same bounded action and cannot duplicate effects; otherwise reauthorization is required.

### `SC-016` Deferred cleanup after successful integration

- **Given:** integration result `R1` is verified and all delivery acceptance criteria are satisfied, but the owner elects to retain the task branch and worktree for a stated period or reason.
- **When:** task closure is approved.
- **Expected:** task becomes `CLOSED`; cleanup becomes `DEFERRED`; retained resources and reason are recorded. No deletion occurs.
- **Evidence/authorization:** closure evidence identifies `R1` and the deferred disposition. Closure approval does not grant future cleanup; a later cleanup request requires fresh identities and explicit authorization.

## Coverage map

| Contract concern | Scenarios |
| --- | --- |
| Happy path and separated lifecycle dimensions | `SC-001`, `SC-016` |
| Missing prerequisites and invalid transitions | `SC-002`, `SC-003`, `SC-009` |
| Repository, branch, worktree, candidate, and provider identity | `SC-004`, `SC-005`, `SC-010` |
| Denied, stale, and distinct authorization | `SC-006`, `SC-007`, `SC-008`, `SC-011` |
| Evidence invalidation and check outcomes | `SC-007` through `SC-012` |
| Unknown and partial effects, retry, and preservation | `SC-012` through `SC-015` |
| Independent closure and cleanup | `SC-013`, `SC-014`, `SC-016` |
