# Validation and evidence model

FORJA-005 provides candidate-bound validation for PowerShell 7. The public implementation is in [`src/Forja.Validation`](../../src/Forja.Validation) and is deliberately separate from the existing configuration, trust, and native execution modules.

## Validation subject

`Invoke-ForjaValidation` requires an explicit expected subject from its trusted caller. The subject records the canonical repository root and common Git directory, registered worktree path, full branch ref, full candidate commit and tree, task ID, owner assertion, scope revision, configuration digest, plan digest, category, ordered required checks, and an authorization reference. A current observation is never promoted to the approved subject automatically.

The engine re-establishes the repository, worktree registration and actual checkout, exact candidate commit/tree, clean tracked/untracked/ignored/index state, configuration digest, effective plan identity, executable identity, and explicitly declared supported dependencies before and after each configured check. A later check is not started after a confirmed mismatch, unavailable required observation, authorization expiry, or unresolved execution outcome.

The supported dependency boundary is intentionally strict:

- the resolved executable and its SHA-256 are covered by the execution plan;
- repository-local or external file dependencies may be supplied explicitly with their absolute path, kind, and SHA-256;
- arbitrary interpreter imports, child processes, network state, external files not declared by the caller, generated artifacts, and continuous mutation monitoring are not comprehensively discovered.

Dirty, ignored, or relevant index state is not a candidate-bound PASS. Observation is point-in-time and is not atomic with native process execution.

## Evidence v1

`schemas/forja-evidence-v1.schema.json` and the runtime validator in `Forja.Evidence.psm1` define the versioned representation. Evidence has a stable schema version, run/evidence IDs, exact validation subject, environment/tool identities, ordered complete check inventory, per-check pre/post observations, native execution facts, aggregate verification, operation outcome, evidence validity, timestamps, diagnostics, limitations, unavailable dependencies, and a SHA-256 integrity digest over canonical `ForjaCanonicalJson/v1` content. Unknown fields, duplicate JSON keys, malformed scalar types, reordered/missing checks, contradictory identities, and digest mismatches are rejected.

The check outcomes remain distinct:

- `PASS`: the process started, exited with the defined success condition, and its subject observations were recorded;
- `FAIL`: the process started and did not meet its defined exit-based success condition;
- `NOT RUN`: the check was applicable but was not started, including blocked, unavailable, interrupted, or later-unreached checks;
- `NOT APPLICABLE`: supported only when a rule and rationale are recorded. The initial configured validation category treats every configured check as required, so it does not fabricate this outcome.

Aggregate `PASS` additionally requires a complete nonempty required set, `SUCCEEDED_VERIFIED` operation outcome, current pre/post subject observations, and no unresolved mutation. A native nonzero exit remains check `FAIL` even when the surrounding operation is `UNKNOWN` or `PARTIAL`. An empty category is structurally valid configuration but is blocked at plan and validation boundaries and can never produce `PASS`.

## Freshness and storage

`Test-ForjaEvidenceApplicability` compares a validated evidence record with the current subject and environment and applies a deterministic maximum age. Changed candidate, configuration, plan, dependency, or environment state makes evidence stale or inapplicable; historical evidence is not rewritten. `Save-ForjaEvidence` requires an absolute existing destination outside the validated repository and refuses to overwrite an existing file. The caller must pass the destination explicitly; publication is not performed.

Local evidence may retain bounded native diagnostics for investigation. `Get-ForjaEvidenceShareableSummary` exposes only an allowlisted summary: task/scope, candidate, category, check outcomes, aggregate state, timestamps, limitations, unavailable dependencies, and evidence digest. It does not expose raw arguments, environment values, native output, credentials, or local configuration/worktree paths.

## Reproducible verification

From the task worktree, use PowerShell 7.5 or newer and import the pinned dependency explicitly:

```powershell
Import-Module ./.test-dependencies/Pester/5.7.1/Pester.psd1 -Force
Invoke-Pester -Path ./tests -Output Detailed
```

The tests create disposable repositories only under Pester `TestDrive`. They do not execute FORJA against the development repository. ScriptAnalyzer is an optional static check and is reported as `NOT RUN` when unavailable.

## Limitations

Evidence is local integrity evidence, not authentication, human authorization, a signature, or tamper resistance against malicious local processes. Separate filesystem, Git, process, and provider observations are not atomic. Provider-authoritative evidence, publication, merge, release, risk-acceptance waivers, and destructive cleanup remain outside FORJA-005.
