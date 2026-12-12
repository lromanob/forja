# Testing strategy

FORJA uses layered, incremental tests. Pester `5.7.1` is the exact version selected for the initial PowerShell configuration and trust-boundary suite and is pinned in [`tests/requirements.psd1`](../../tests/requirements.psd1). That selection does not certify other components, PowerShell versions, or platforms.

## Test layers

1. **Unit tests:** pure parsing, normalization, state transitions, and refusal rules with deterministic inputs.
2. **Mocked Git and GitHub CLI interactions:** argument construction, exit codes, malformed output, stale data, ambiguous identity, authentication failure, and provider error handling.
3. **Disposable repository fixtures:** real Git repositories, remotes, branches, commits, and worktrees created only inside isolated temporary roots.
4. **Negative-path tests:** invalid refs and paths, dirty worktrees, missing tools, mismatched repositories, stale evidence, absent authorization, and unsupported states.
5. **Fault injection:** failures before and after each mutation to verify partial-state reporting and safe recovery.
6. **End-to-end workflow tests:** complete supported lifecycle paths, including publication boundaries and each supported merge strategy.
7. **Cross-platform CI:** a declared matrix that distinguishes PowerShell versions and operating systems actually tested.

## Safety and isolation

Any test that creates or deletes branches, refs, worktrees, remotes, files, pull-request substitutes, or provider fixtures must operate exclusively in a disposable isolated fixture. Tests must resolve and assert fixture roots before destructive actions. They must never target a developer repository, home directory, workspace root, or unresolved path.

Provider write tests require dedicated test resources and explicit authorization. Mocks are preferred until those resources and cleanup guarantees exist. Secrets must come from the CI secret store and must not enter logs or evidence.

## Regression policy

Every future implementation task must add tests for its acceptance criteria and for the defect or risk it addresses. A bug fix includes a test that fails before the fix when practical. Trust-boundary changes require negative paths and failure injection, not only a happy path.

Documentation-only tasks use static review and link checking as appropriate. JSON parsing and PowerShell AST parsing can verify structure and syntax, but neither proves functional correctness.

## Evidence and CI claims

CI reports must bind results to the exact commit and disclose matrix exclusions, skipped tests, allowed failures, and unavailable external services. A platform is supported only to the level demonstrated by maintained CI and release evidence. Windows PowerShell 5.1, Linux, and macOS remain unverified targets until their matrices pass.

## Initial sequence

- Build reusable disposable Git fixtures and command wrappers.
- Test configuration and identity contracts before allowing mutations.
- Add evidence tests and deterministic provider mocks.
- Add publication and cleanup fault injection.
- Add end-to-end tests for merge-commit, squash, and rebase strategies selected by FORJA-007.
- Expand the CI matrix only when behavior and support ownership are defined.
