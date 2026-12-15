# Draft publication development boundary

FORJA-006 adds a publication policy and orchestration module at [`src/Forja.Publication/Forja.Publication.psm1`](../../src/Forja.Publication/Forja.Publication.psm1). It does not enable the experimental `scripts/forja-publish.ps1` entry point or approve operational dogfooding. No production GitHub write adapter or authenticated authorization store is supplied.

## Public functions

- `Get-ForjaPublicationMode` evaluates one fresh, complete provider observation against an explicit publication request. It returns `Initial`, `PrOnly`, `AlreadyPublished`, or `Update`, or a `BLOCKED`/`REFUSED` outcome. The result includes a digest over exact provider, task, scope revision, candidate/tree, base, mode, observed prior branch and PR heads, proposed title/body, disclosure scope, draft status, and effects.
- `Test-ForjaPublicationAuthorization` checks a human grant supplied by a trusted caller against that exact digest, mode, ordered effects, authority assertion, issue and expiry times, denial and revocation. This is a policy check; the module cannot authenticate the grantor or verify that the caller has preserved a grant securely.
- `Invoke-ForjaPublication` requires current applicable FORJA-005 PASS evidence, independently checks local repository/worktree/commit/tree identity through FORJA-004, observes provider state, checks the exact grant, and rechecks immediately before effects. The adapter argument contains bounded `Observe`, `CreateRef`, and `CreatePr` callbacks. The current implementation supports initial creation and PR-only continuation only when a trusted adapter can provide authoritative complete observations, including absence and no pending creation request. It independently observes branch and PR postconditions. A response alone never yields verified publication.
- `Resolve-ForjaPublicationAttempt` performs read-only reconciliation, preserving the prior attempt history. It distinguishes a matching publication, candidate branch without PR, authoritative absence, and unresolved state. It never retries a write.

The provider observation and adapter callback interfaces are development interfaces for deterministic tests. A string field claiming `ProviderAuthoritative` is not proof of provider authority by itself. A future adapter must bind the canonical GitHub repository ID and coordinates, exact refs and PR identity, authoritative zero-match results, freshness, and pending-request status to actual provider behavior. The caller must provide an authenticated human grant and fresh effective validation subject/environment. No caller-supplied Boolean by itself is human authorization.

## Mode behavior

| Mode | Required observed state | Current behavior |
| --- | --- | --- |
| Initial | Remote branch and PR authoritatively absent; no pending request | Creates the ref, verifies the candidate remotely, re-observes PR absence, creates one draft PR, then verifies repository/head/base/content. Available only through the injected development adapter. |
| PR only | Remote branch equals candidate; PR authoritatively absent; no pending request | Creates only the PR, then verifies its exact identity. Historical partial/unknown attempts remain separate. |
| Already published | Remote branch and one open draft PR match exact candidate, base, head repository/ref, and proposed content | Returns verified without a provider mutation. |
| Update | Remote branch and PR head equal the exact authorized prior candidate | Recognized but `BLOCKED`: the implementation has no supported atomic conditional non-force update primitive. |

Wrong repository, fork, branch, candidate, base, PR head repository/ref, PR state, content, or authorization target is refused. Incomplete, unavailable, stale, or pending observations are blocked. A branch ref creation followed by a verified PR failure is partial; an indeterminate PR request or unverified postcondition is unknown. Reconciliation is read-only, and PR-only continuation requires a separate exact grant.

## Unsupported guarantees and readiness

GitHub's ordinary non-force ref update does not compare the remote head with the exact previously observed commit. A remote advance that remains an ancestor of the new candidate could pass a fast-forward check after the observation. The module therefore blocks update mode. This is a deliberate unresolved F-005 boundary, not a claim that update publication is complete.

The development adapter mocks can establish authoritative absence and no pending PR request deterministically. This repository does not yet include a production mechanism that can establish those claims across process failures or timeouts. Initial and PR-only modes are therefore not operationally available. The `scripts/forja-publish.ps1` apply path stays disabled. F-005 and F-015 are partially implemented and remain open; F-001 and F-011 receive supporting tests but are not closed by this task alone.

The module is not a security sandbox. Local evidence integrity is not authentication. Provider and local observations are sequential rather than atomic. Historical outcome records are returned to the caller but are not durably stored by this module. Mocks and verified disposable Git fixtures are the only execution tests. Publication, merge, issue mutation, release, and cleanup against real repositories remain outside this development boundary.
