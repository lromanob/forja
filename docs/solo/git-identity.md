# Git and repository identity

## Status and boundary

[`Forja.GitIdentity.psm1`](../../src/Forja.GitIdentity/Forja.GitIdentity.psm1) implements the initial reusable local Git, GitHub repository, reference, commit, base, path, and worktree identity boundary. It is development code, not an operational workflow, provider authorization system, cleanup engine, or security sandbox. PowerShell 7.6.9, Git 2.56.1, and Windows are the functionally tested environment. Windows PowerShell 5.1, Linux, and macOS remain unverified targets.

The module is separate from the FORJA-003 configurable-command boundary. Its native process helper is private to the module and supports only trusted implementation-controlled arguments. It is not a public generic command executor and does not authorize user-configured commands.

## Native invocation

Every repository-bound Git operation receives an explicit repository or worktree path and executes Git with `-C <path>`. Native arguments are passed through `ProcessStartInfo.ArgumentList`; there is no shell evaluation. The result retains process-start state, actual exit code, stdout, stderr, executable path, working directory, arguments, bounded exception identity, and observation time as separate fields.

Child processes remove repository redirection variables including `GIT_DIR`, `GIT_WORK_TREE`, `GIT_COMMON_DIR`, object/index overrides, namespaces, and discovery overrides without changing the parent environment. GitHub observations also remove `GH_REPO` and `GH_HOST`. Missing executables, unavailable working directories, invalid arguments, startup failures, nonzero exits, and successful exits remain distinct.

Detailed paths, URLs, arguments, and native diagnostics are marked or treated as local-sensitive information. The module does not define the FORJA-005 evidence format.

## Repository and provider identity

Local repository identity records:

- the explicit requested path and actual top-level root;
- the common Git directory and worktree-specific Git directory;
- bare or non-bare state;
- repository object format; and
- observation source and time.

Only SHA-1 repositories are supported initially. SHA-256 or unknown object formats block identity selection explicitly.

An explicitly selected remote is observed with `git remote get-url --all` for both effective fetch and push configuration, so Git URL rewrite rules are reflected. Exactly one fetch and one push target must resolve to the same canonical GitHub repository identity. Multiple, missing, conflicting, malformed, or unsupported targets are refused or blocked rather than selected implicitly.

Supported GitHub.com forms are deliberately bounded:

```text
https://github.com/<owner>/<repository>[.git]
git@github.com:<owner>/<repository>[.git]
ssh://git@github.com/<owner>/<repository>[.git]
```

User information other than `git`, ports, query strings, fragments, extra path components, non-GitHub hosts, and GitHub Enterprise are unsupported. Provider identity uses the explicit read-only REST target `gh api --hostname github.com --method GET repos/<owner>/<repository>`. The observation captures immutable provider repository ID, canonical owner/name, fork state, and parent ID when present. Canonical-name or immutable-ID mismatch is refused; a fork remains a distinct identity. No provider write operation is implemented.

## References, commits, and base selection

Literal branch and full-reference names are validated with `git check-ref-format` after rejecting empty, option-like, NUL-containing, revision-expression, shorthand, and unexpected-namespace inputs. Branch operations use `refs/heads/*`; callers can constrain exact full refs to heads, remotes, or tags.

Reference existence uses `git show-ref --verify --quiet`: exit `0` means present, exit `1` means absent, and every other result is an unavailable lookup. A present ref is read separately and must produce one full 40-character object identifier. Absence is never inferred from every nonzero exit.

Commit identity requires exactly 40 hexadecimal characters in the supported SHA-1 repository and verifies that the named object exists with type `commit`. Abbreviations, revision expressions, tags, trees, and blobs are not exact commit identities.

Two base policies are supported:

- `Pinned` selects an explicitly approved full commit that exists as a commit in the intended repository. It records the expected full ref for policy context but explicitly does not claim that the ref is current.
- `CurrentAuthoritative` additionally requires an unambiguous authoritative observation of the exact full ref and commit within a caller-supplied maximum age. The deterministic comparison accepts direct GitHub API or explicit `git ls-remote` observations and rejects stale, future-dated, malformed, missing, cached-only, or mismatched state.

`Get-ForjaRemoteBaseObservation` runs read-only `git ls-remote --exit-code --refs` against the exact effective fetch URL from a verified remote identity. Local remote-tracking refs remain cached local observations and cannot satisfy the authoritative policy. The approved commit must already exist locally; observation never silently fetches or substitutes another commit.

## Path and worktree observations

Path observations require an absolute path or an explicit absolute anchor. They reject NUL and explicit `..` traversal segments, normalize separators and full paths, record existence and the nearest existing ancestor, and inspect existing ancestors for symbolic links or Windows reparse points. Unknown link/reparse traversal is blocked. Windows UNC, device, and network paths are unsupported and blocked. Lexical normalization of a future target proves only the path below its verified existing ancestor, not future filesystem behavior.

Containment uses separator-bounded comparison, so sibling prefixes do not count as children. A candidate equal to its parent and a filesystem root used as the safety parent are refused. Windows currently uses ordinal case-insensitive comparison; Unix uses ordinal comparison. This is a conservative platform policy, not proof of per-volume case behavior or cross-platform certification.

Worktree registration uses `git worktree list --porcelain -z`. Parsing is field-based and independent of blank-line formatting. It records exact path, HEAD, branch or detached state, bare, locked, prunable, parse errors, and unknown fields. Unknown or duplicate structural fields block consumption.

An exact worktree observation compares canonical path, full branch ref, full HEAD commit, and common Git directory independently. Locked and prunable states remain blocked even when registration identity matches. File observations separately report tracked changes, untracked files, and ignored files; clean tracked state does not imply ignored data is absent. `FileSafety` is `CleanIncludingIgnored` only when all three observations are empty and otherwise is `BlockedByFileState`; this is an observation, not cleanup authorization. This task provides observation primitives only. FORJA-007 retains destructive cleanup policy, authorization, merge verification, and primary ownership of F-008 and F-016.

## Legacy entry points

The experimental start script now requires `-ExpectedBaseCommit`, verifies that exact pinned commit, validates the literal branch and target path, rechecks mutable prerequisites immediately before creation, and passes the exact commit to `git worktree add`. It rejects ambient Git repository redirects. A pinned start does not claim current remote-base state.

The experimental publish and close scripts fail closed before any provider or cleanup action. Safe draft publication belongs to FORJA-006; merge verification and authorized cleanup belong to FORJA-007. The legacy validator remains disabled, the v1 root configuration remains a legacy sample, and the bootstrap prohibition remains in force.

## Tests

Pester 5.7.1 is pinned in [`tests/requirements.psd1`](../../tests/requirements.psd1). The FORJA-004 suite creates real repositories, branches, objects, local bare remotes, and worktrees only under an asserted Pester `TestDrive`. It covers caller-directory and ambient-context redirection, provider mocks with exact targets, deterministic freshness, invalid and missing refs, path/reparse cases, multiple/detached/locked/prunable worktrees, and tracked/untracked/ignored state.

```powershell
Import-Module ./.test-dependencies/Pester/5.7.1/Pester.psd1 -Force
Invoke-Pester -Path ./tests -Output Detailed
```

Provider write tests, operational execution against development repositories, destructive cleanup, validation evidence, publication, merge, release, authentication, persistent authorization, and certified cross-platform behavior remain out of scope.
