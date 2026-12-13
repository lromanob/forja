# Git and repository identity

## Status and boundary

[`Forja.GitIdentity.psm1`](../../src/Forja.GitIdentity/Forja.GitIdentity.psm1) implements the initial reusable local Git, GitHub repository, reference, commit, base, path, and worktree identity boundary. It is development code, not an operational workflow, provider authorization system, cleanup engine, or security sandbox. PowerShell 7.6.9, Git 2.56.1, and Windows are the functionally tested environment. Windows PowerShell 5.1, Linux, and macOS remain unverified targets.

The module is separate from the FORJA-003 configurable-command boundary. Its native process helper is private to the module and supports only trusted implementation-controlled arguments. It is not a public generic command executor and does not authorize user-configured commands.

## Native invocation

Every repository-bound Git operation receives an explicit repository or worktree path and executes Git with `-C <path>`. Native arguments are passed through `ProcessStartInfo.ArgumentList`; there is no shell evaluation. The result retains process-start state, actual exit code, stdout, stderr, executable path, working directory, arguments, bounded exception identity, and observation time as separate fields.

Child processes remove repository redirection variables including `GIT_DIR`, `GIT_WORK_TREE`, `GIT_COMMON_DIR`, object/index overrides, namespaces, discovery overrides, configuration-source overrides, indexed `GIT_CONFIG_KEY_n`/`GIT_CONFIG_VALUE_n` injection, and transport overrides without changing the parent environment. GitHub observations also remove `GH_REPO` and `GH_HOST`. Missing executables, unavailable working directories, invalid arguments, startup failures, post-start observation failures, nonzero exits, and successful exits remain distinct. A post-start observation failure does not imply that the process had no side effects.

Detailed paths, URLs, arguments, and native diagnostics are marked or treated as local-sensitive information. The module does not define the FORJA-005 evidence format.

## Repository and provider identity

Local repository identity records:

- the explicit requested path and actual top-level root;
- the common Git directory and worktree-specific Git directory;
- bare or non-bare state;
- repository object format; and
- observation source and time.

Only SHA-1 repositories are supported initially. SHA-256 or unknown object formats block identity selection explicitly.

An explicitly selected remote is observed with `git remote get-url --all` for both effective fetch and push configuration. Exactly one fetch and one push target must resolve to the same canonical GitHub repository identity. An applicable `url.*.insteadOf` or `pushInsteadOf` rewrite is unsupported and refused; unrelated rewrites do not block the selected remote. Repository/global SSH command, Git proxy, HTTP proxy, and remote proxy configuration is also outside the supported authoritative transport boundary. Multiple, missing, conflicting, malformed, redirected, or unsupported targets are refused or blocked rather than selected implicitly.

Supported GitHub.com forms are deliberately bounded:

```text
https://github.com/<owner>/<repository>[.git]
git@github.com:<owner>/<repository>[.git]
ssh://git@github.com/<owner>/<repository>[.git]
```

User information other than `git`, ports, query strings, fragments, extra path components, non-GitHub hosts, and GitHub Enterprise are unsupported. Provider identity uses the explicit read-only REST target `gh api --hostname github.com --method GET repos/<owner>/<repository>`. A single-object response must contain a positive integer ID, a bounded canonical owner/name, and an actual Boolean fork value. Non-forks need not contain a parent property; forks must contain a valid parent ID and canonical name. The observation captures immutable provider repository ID, canonical owner/name, fork state, and parent identity when applicable. Canonical-name or immutable-ID mismatch is refused; a fork remains a distinct identity. No provider write operation is implemented.

## References, commits, and base selection

Literal branch and full-reference names are validated with `git check-ref-format` after rejecting empty, option-like, NUL-containing, revision-expression, shorthand, and unexpected-namespace inputs. Branch operations use `refs/heads/*`; callers can constrain exact full refs to heads, remotes, or tags.

Reference existence uses `git show-ref --verify --quiet`: exit `0` means present, exit `1` means absent, and every other result is an unavailable lookup. A present ref is read separately and must produce one full 40-character object identifier. Absence is never inferred from every nonzero exit.

Commit identity requires exactly 40 hexadecimal characters in the supported SHA-1 repository and verifies that the named object exists with type `commit`. Identity-sensitive Git invocations use `--no-replace-objects`, so replacement refs cannot change the tree interpreted for the approved object ID. Abbreviations, revision expressions, tags, trees, blobs, unknown object types, and malformed native output are not exact commit identities.

Two base policies are supported:

- `Pinned` selects an explicitly approved full commit that exists as a commit in the intended repository. It records the expected full ref for policy context but explicitly does not claim that the ref is current.
- `CurrentAuthoritative` additionally requires an unambiguous authoritative observation of the exact full ref and commit within a caller-supplied maximum age. The observation is bound to the exact local repository root, common Git directory, object format, selected remote, effective fetch and push URLs, provider host, canonical coordinates, and immutable provider ID. Selection re-establishes the effective remote before consumption and rejects stale, future-dated, malformed, missing, cached-only, changed-subject, or mismatched state.

`Get-ForjaRemoteBaseObservation` is the trusted observation-producer boundary: it re-establishes local and effective remote identity, verifies the explicit read-only GitHub repository identity, and obtains the exact ref through the read-only GitHub ref API. For URI safety, the helper accepts only validated `refs/heads/` names whose branch portion contains ASCII letters, digits, dot, underscore, hyphen, and slash; other valid Git ref names are refused at this provider endpoint. The local `git ls-remote --exit-code --refs` observation remains retained as a transport consistency observation, not the authoritative provider claim. Its typed record is not a signature and does not create a cross-process trust service; the separate provider requests are not atomic. At consumption, the provider repository identity and GitHub ref observation are re-established and must still match. Local bare repositories remain valid transport fixtures in tests but are not represented as verified GitHub identities by the public producer. Local remote-tracking refs remain cached local observations and cannot satisfy the authoritative policy. The approved commit must already exist locally; observation never silently fetches or substitutes another commit.

## Path and worktree observations

Path observations require an unambiguous fully qualified path or a relative path with an explicit fully qualified anchor. They reject NUL, explicit `..` traversal segments, Windows drive-relative and rooted-only forms, and unsupported provider/network/device forms. They record lexical normalization separately from inspected existing paths and ancestors, preserve native path output whitespace, and inspect the root and every existing ancestor for inaccessible state, symbolic links, or Windows reparse points. Unknown link/reparse traversal is blocked. Lexical normalization of a future target proves only a path below its inspected existing ancestor, not universal physical object identity or future filesystem behavior.

Containment uses separator-bounded ordinal comparison, so sibling prefixes and case-only aliases do not count as proven children. A candidate equal to its parent and a filesystem root used as the safety parent are refused. Results distinguish existing paths and inspected ancestors from lexical future paths below an inspected ancestor. This conservative policy does not certify universal physical object identity, per-volume alias behavior, or cross-platform semantics.

Worktree registration uses `git worktree list --porcelain -z`. Parsing is field-based and independent of blank-line formatting. It records exact path, HEAD, branch or detached state, bare, locked, prunable, parse errors, and unknown fields. A new record before proper NUL termination, unknown or duplicate structural fields, or malformed rechecked registration blocks consumption.

An exact worktree observation first consumes a strict, completely NUL-framed registration record, then independently establishes the actual repository root, worktree-specific Git directory, common Git directory, full symbolic HEAD or detached state, and full HEAD commit at the expected path. Registered, actual, and expected identities must agree. Registration is re-read after file observations to detect a changed identity, including unknown and malformed structural fields. Locked and prunable states remain blocked even when registration identity matches. File observations separately report tracked changes, untracked files, ignored files, and relevant index flags from machine-readable `git ls-files -v -z` output; clean ordinary Git status does not hide assume-unchanged or skip-worktree entries. `FileSafety` is `CleanIncludingIgnored` only when all four observations are empty and otherwise is blocked; this is an observation, not cleanup authorization. This task provides observation primitives only. FORJA-007 retains destructive cleanup policy, authorization, merge verification, and primary ownership of F-008 and F-016.

## Legacy entry points

The experimental start script retains preview, literal branch, path, and exact pinned-base checks, but `-Apply` fails closed before branch or worktree mutation. Preview reports that no supported apply mode exists. This is the review's Option B: the reusable primitives do not yet constitute a fully verified task-start workflow. The script rejects ambient repository, configuration, and transport overrides. A preview does not claim current remote-base state or operational support.

The experimental publish and close scripts fail closed before any provider or cleanup action. Safe task start belongs to a later fully verified workflow; safe draft publication belongs to FORJA-006; merge verification and authorized cleanup belong to FORJA-007. The legacy validator remains disabled, the v1 root configuration remains a legacy sample, and the bootstrap prohibition remains in force.

## Module organization

The public API remains the single `Forja.GitIdentity.psm1` facade with the existing exported function names, plus the bounded parameter changes described above for authoritative observation production and selection. Private helpers remain grouped in the file by native invocation, paths, repositories/references, provider/base observations, and worktrees. Physical extraction into additional script files was evaluated but deferred: it would add loading and review surface during a focused trust-boundary correction without changing the public contract. A later maintainability-only change can extract these private groups with behavior-preserving tests.

## Tests

Pester 5.7.1 is pinned in [`tests/requirements.psd1`](../../tests/requirements.psd1). The FORJA-004 suite creates real repositories, branches, replacement objects, local bare remotes, and worktrees only under an asserted Pester `TestDrive`. It covers caller-directory and ambient-context redirection, applicable URL rewrites, provider mocks with exact targets and malformed shapes, deterministic freshness and subject binding, invalid and missing refs, path/reparse cases, actual-versus-registered and changed worktree identities, multiple/detached/locked/prunable worktrees, tracked/untracked/ignored state, native process outcome accuracy, and the fail-closed legacy start behavior.

```powershell
Import-Module ./.test-dependencies/Pester/5.7.1/Pester.psd1 -Force
Invoke-Pester -Path ./tests -Output Detailed
```

Provider write tests, operational execution against development repositories, destructive cleanup, validation evidence, publication, merge, release, authentication, persistent authorization, and certified cross-platform behavior remain out of scope.
