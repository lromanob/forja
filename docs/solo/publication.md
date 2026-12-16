# Draft publication development boundary

FORJA-006 provides a publication policy and orchestrator at [`src/Forja.Publication/Forja.Publication.psm1`](../../src/Forja.Publication/Forja.Publication.psm1), an implementation owned [GitHub.com adapter](../../src/Forja.Publication/Forja.GitHubAdapter.ps1), and [persistent attempt events](../../src/Forja.Publication/Forja.Attempts.ps1). The experimental `scripts/forja-publish.ps1` entry point remains blocked. The bootstrap dogfooding gate has not been approved.

## Public functions

- `Get-ForjaPublicationMode` checks the attempt directory, obtains production observations, and proposes `Initial`, `PrOnly`, `AlreadyPublished`, or `Update`. It does not accept caller supplied provider flags. The plan digest binds the repository, worktree, remote, owner, task, scope, candidate/tree, base, mode, prior heads, proposed PR content, disclosure scope, draft status, and ordered effects.
- `Test-ForjaPublicationAuthorization` checks an exact human grant against the plan, effect list, issue and expiry times, denial, revocation, and consumption state. A trusted caller supplies the named human authority. The module does not authenticate that caller.
- `Invoke-ForjaPublication` is the public mutation boundary. It accepts no adapter or arbitrary native command. It requires a named owner, an identified unconsumed grant, applicable FORJA-005 PASS evidence, FORJA-004 local identity, a safe external attempt directory, fresh production observations, and a final recheck before each effect. It returns an attempt ID for reconciliation.
- `Resolve-ForjaPublicationAttempt` reads an identified stored attempt and fresh production state, appends a reconciliation event, and never retries a write. An empty PR list after a possible PR request remains `UNKNOWN`.

Development callbacks remain private to the module and are used only by tests. A string field claiming `ProviderAuthoritative` or `PendingRequestState` does not establish production proof. The public mutation command constructs the production adapter itself. It checks the immutable GitHub repository ID, canonical owner/name, nonfork identity, effective fetch/push URLs, configured base, task ref, and every relevant PR page. An unavailable or malformed response, incomplete pagination, or ambiguous PR identity blocks or refuses the operation.

## Mode behavior

| Mode | Required observed state | Effect and verification |
| --- | --- | --- |
| Initial | Remote branch and PR authoritatively absent; no unresolved request | Creates one ref with an empty expected-head lease, observes it, creates one draft PR, then independently verifies ref and PR. |
| PR only | Remote branch equals candidate; PR authoritatively absent; no unresolved request | Creates only the draft PR and independently verifies its identity. |
| Already published | Remote branch and one open draft PR match exact candidate, base, head repository/ref, and proposed content | Reobserves provider state, then rechecks local identity, current validation evidence, and authorization before returning verified without mutation. |
| Update | Remote branch and PR head equal the exact authorized previous commit | Proves strict ancestry, updates one ref with the expected-head lease, then independently verifies the resulting remote ref and PR head. No separate PR write is needed. |

Wrong repository, fork, branch, candidate, base, PR head repository/ref, PR state, content, or authorization target is refused. Incomplete, unavailable, stale, or pending observations are blocked. A branch ref creation followed by a verified PR failure is partial; an indeterminate PR request or unverified postcondition is unknown. PR-only continuation requires a separate exact grant.

## Conditional Git update

The approved native Git mechanism uses `--force-with-lease=refs/heads/<task>:` for creation and `--force-with-lease=refs/heads/<task>:<expected-oid>` for updates. The lease is a conditional update mechanism and does not authorize history rewriting. Before an update, replacement-disabled Git checks require the exact previous commit to be a strict ancestor of the candidate. Missing objects, shallow history, grafts, divergent and behind candidates are refused or blocked before push. One explicit refspec and `--no-follow-tags` constrain the push to one ref. Lease rejection or an uncertain native response is never treated as success. The orchestrator independently reads the remote ref and PR after acceptance.

The push uses the exact verified URL in a temporary bare Git context that reads candidate objects from the verified repository. Its local and global configuration and template are isolated from later changes to the task repository's remote and URL rewrite settings; system configuration and inherited Git configuration overrides are disabled for that process. Verified GitHub HTTPS URLs use GitHub CLI as the explicit credential helper and disable HTTP redirects. If the isolated context or required helper cannot be prepared, the operation stops before push. This boundary does not defend against an arbitrary malicious local process or a compromised transport or credential provider.

Native push status and temporary context cleanup are recorded separately. A cleanup failure preserves the exact residual context for local recovery and stops the publication attempt before further writes. A successful native push with failed cleanup is `PARTIAL`; a failed or uncertain push with failed cleanup remains `UNKNOWN`. Attempt events keep the cleanup status and residual path as local-sensitive evidence, and no push retry follows cleanup failure.

## Attempts, authority, and readiness

The caller supplies an existing, dedicated directory outside every verified checkout and Git common directory. Its exact path is part of the authorized request and cannot change during invocation or reconciliation. A store lock serializes attempts. Each attempt writes new, flushed event files with the attempt and authorization IDs, exact request and plan digests, mode, previous and candidate OIDs, ordered effects, stage, transmission status, response/request IDs, observed effects, and reconciliation history. A pre-effect write failure prevents that effect. Incomplete or malformed histories block new attempts. A possible PR creation with no later matching PR remains `UNKNOWN` and needs human reconciliation; it cannot be retried from an empty list. Credentials and PR body text are excluded from stored events.

Attempt scanning includes hidden event files and treats an enumeration error as unavailable store state. A PR-only local identity failure before any effect blocks that attempt; a verified ref creation followed by the same failure remains partial.

The human grant is bound to the named owner, exact plan and effects, expiry, revocation, and single-use ID. The trusted caller remains responsible for establishing the human grantor and preserving revocation state. No cryptographic authorization store is required or supplied. Publication grants do not authorize validation, merge, release, or cleanup. Local evidence integrity is not authentication, and separate Git, filesystem, and provider steps are not atomic. Only mocked GitHub transport and verified disposable Git fixtures are used for write tests. No real GitHub write, operational publication, merge, issue mutation, release, or retained-worktree cleanup is authorized by this implementation.
