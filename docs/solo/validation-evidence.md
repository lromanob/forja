# Validation and evidence model

FORJA-005 provides candidate-bound validation for PowerShell 7. The public implementation is in [`src/Forja.Validation`](../../src/Forja.Validation) and is deliberately separate from the existing configuration, trust, and native execution modules.

## Validation subject

`Invoke-ForjaValidation` requires an explicit expected subject from its trusted caller. The subject records the canonical repository root and common Git directory, registered worktree path, full branch ref, full candidate commit and tree, task ID, owner assertion, scope revision, configuration digest, plan digest, category, ordered required checks, and an authorization reference. A current observation is never promoted to the approved subject automatically.

The engine re-establishes the repository, worktree registration and actual checkout, exact candidate commit/tree, clean tracked/untracked/ignored/index state, configuration digest, effective plan identity, executable identity, and explicitly declared supported dependencies before and after each configured check. A later check is not started after a confirmed mismatch, unavailable required observation, authorization expiry, or unresolved execution outcome.

The supported dependency boundary is intentionally strict:

- the resolved executable and its SHA-256 are covered by the execution plan;
- a complete dependency array is required, including an explicit empty array when no file dependencies apply;
- PowerShell `-File`/`-f` inputs must be named with an absolute path, `RepositoryFile` or `ExternalFile` kind, and SHA-256; repository files must resolve inside the selected task worktree;
- only the exact `-NoLogo`, `-NoProfile`, and `-NonInteractive` startup switches, followed by either a final `--version` or `-File`/`-f` with an absolute script path, are supported; duplicate, abbreviated, alternate, inline, encoded, and ambiguously placed startup inputs are refused;
- arguments after the `-File`/`-f` script path belong to the script and are not interpreted as PowerShell startup switches;
- `-File` inputs must be explicitly declared, and undeclared file inputs block validation;
- arbitrary interpreter imports, child processes, network state, generated artifacts, and continuous mutation monitoring are not comprehensively discovered.

Dirty, ignored, or relevant index state is not a candidate-bound PASS. Observation is point-in-time and is not atomic with native process execution.

## Evidence v1

`schemas/forja-evidence-v1.schema.json` and the runtime validator in `Forja.Evidence.psm1` define the versioned representation. Evidence has a stable schema version, run/evidence IDs, exact validation subject including the supported dependency inventory, environment/tool identities, ordered complete check inventory, optional pre/post observations for unreached checks, native execution facts, aggregate verification, operation outcome, evidence validity, timestamps, diagnostics, limitations, unavailable dependencies, and a SHA-256 integrity digest over canonical `ForjaCanonicalJson/v1` content. Unknown fields, duplicate JSON keys, malformed scalar types, reordered/missing checks, contradictory identities, and digest mismatches are rejected.

The check outcomes remain distinct:

- `PASS`: the process started, exited with the defined success condition, and its subject observations were recorded;
- `FAIL`: the process started and did not meet its defined exit-based success condition;
- `NOT RUN`: the check was applicable but was not started, including blocked, unavailable, interrupted, or later-unreached checks;
- `NOT APPLICABLE`: supported only when a rule and rationale are recorded. The initial configured validation category treats every configured check as required, so it does not fabricate this outcome.

Aggregate `PASS` additionally requires a complete nonempty required set, a matching nonnull authorization reference, `SUCCEEDED_VERIFIED` operation outcome, successful repository/worktree/commit observations, clean tracked/untracked/ignored/index state, current pre/post/final subject observations, and no unresolved mutation. A native nonzero exit remains check `FAIL` even when the surrounding operation is `UNKNOWN` or `PARTIAL`. A missing declared dependency retains its expected identity and ordered `NOT RUN` checks in blocked evidence. An empty category is structurally valid configuration but is blocked at plan and validation boundaries and can never produce `PASS`.

## Freshness and storage

`Test-ForjaEvidenceApplicability` compares a validated evidence record with the current subject and environment and applies a deterministic maximum age. Changed candidate, configuration, plan, dependency, or environment state makes evidence stale or inapplicable; historical evidence is not rewritten. `Save-ForjaEvidence` requires an absolute existing destination outside every verified registered checkout and the common Git directory, rejects reparse-point ancestors, refuses to overwrite an existing file, and verifies the persisted bytes before reporting durable evidence. If worktree registration or repository identity cannot be established, storage is blocked. The caller must pass the destination explicitly; publication is not performed. A failed write is not retried or deleted, so any possible partial persistence remains for inspection.

## Public API compatibility

Executable `Code` or `Docs` categories with no checks now cause `New-ForjaExecutionPlan` to throw instead of returning an empty plan. `Get-ForjaExecutionResultShareableSummary` now returns the allowlisted `ReasonCode` field in place of `Reason`; consumers of that summary must read the new field. These changes apply to the existing configuration and execution APIs as used by FORJA-005.

Local evidence may retain bounded native diagnostics for investigation. `Get-ForjaEvidenceShareableSummary` exposes only an allowlisted summary: a validated task identifier, candidate, category, check order/outcome codes, aggregate state, timestamps, bounded controlled limitations, unavailable-dependency count, and evidence digest. Caller-controlled scope text, check identifiers, reasons, raw arguments, environment values, native output, credentials, and local configuration/worktree paths are omitted or reduced to controlled codes.

## Reproducible verification

From the task worktree, use PowerShell 7.5 or newer and import the pinned dependency explicitly:

```powershell
Import-Module ./.test-dependencies/Pester/5.7.1/Pester.psd1 -Force
Invoke-Pester -Path ./tests -Output Detailed
```

The tests create disposable repositories only under Pester `TestDrive`. They do not execute FORJA against the development repository. ScriptAnalyzer is an optional static check and is reported as `NOT RUN` when unavailable.

## Limitations

Evidence is local integrity evidence, not authentication, human authorization, a signature, or tamper resistance against malicious local processes. Separate filesystem, Git, process, and provider observations are not atomic. Provider-authoritative evidence, publication, merge, release, risk-acceptance waivers, and destructive cleanup remain outside FORJA-005.
