# Configuration schema and trust model

FORJA configuration version 2 is the first machine-readable configuration contract. Its published JSON Schema is [`schemas/forja-config-v2.schema.json`](../../schemas/forja-config-v2.schema.json), and [`examples/forja.config.v2.json`](../../examples/forja.config.v2.json) is a non-operational example.

The root `forja.config.json` remains the legacy version 1 development sample. Version 1 is intentionally incompatible with the v2 loader because its validation checks were unstructured shell strings. It is not silently upgraded or accepted by the v2 runtime. The legacy `scripts/forja-validate.ps1` entry point fails with `BLOCKED` and cannot execute those strings.

The bootstrap prohibition remains in force: neither schema version nor these modules makes FORJA operationally supported against real development repositories.

## Version 2 contract

Unknown fields are rejected at every object level. Required strings are not coerced, null and blank required values are invalid, JSON object keys are unique under case-insensitive comparison, and the complete document is limited by the field and collection bounds in the schema.

| Field | Requirement |
| --- | --- |
| `schemaVersion` | Required integer constant `2`; no default. |
| `projectName` | Required non-blank string, maximum 128 characters; no default. |
| `task.idPattern` | Required, syntactically valid regular expression string, maximum 256 characters; no default. This is task naming policy, not Git-native ref validation. |
| `task.branchPrefix` | Required string matching the bounded v2 prefix syntax, maximum 128 characters, ending in `/`; no default. |
| `repository.baseBranch` | Required bounded string, maximum 256 characters; no default. Definitive Git ref validation belongs to FORJA-004. |
| `repository.worktreeDirectory` | Required non-blank string, maximum 512 characters; no default. Canonical path and worktree safety belong to FORJA-004 and FORJA-007. |
| `checks.Code`, `checks.Docs` | Both categories are required arrays with at most 64 entries. Empty arrays are structurally valid but cannot produce an executable plan or validation PASS. |

Check identifiers are lowercase stable identifiers, unique across categories, and at most 64 characters. A check has exactly these required fields:

- `id`: stable check identifier;
- `executable.name`: absolute executable path or an executable name;
- `executable.resolution`: `absolute` or `path`;
- `arguments`: zero to 128 exact string arguments, each at most 4096 characters;
- `workingDirectory`: the only supported value is `repositoryRoot`; and
- `environment`: `inherit` must be `false`, with zero to 64 explicitly named string variables.

The `path` policy selects the first application returned by the current PowerShell application lookup, records its absolute path and SHA-256 digest, and repeats that lookup before invocation. The `absolute` policy requires a fully qualified existing file. Resolution failure blocks execution. A changed resolution or executable digest invalidates the plan.

Environment inheritance is deliberately unsupported in v2 so ambient values do not silently enter the authorized plan. Explicit environment values are included in plan identity but always rendered as `<redacted>` in preview. Configuration files must not contain credentials or secrets; redaction is defense in depth, not permission to store them.

An explicitly selected interpreter remains an executable trust boundary: structured arguments preserve boundaries and avoid implicit shell evaluation, but they do not make interpreter code safe. Version 2 uses neither `Invoke-Expression` nor configuration-derived script blocks and never falls back to a shell.

## Validation and identity

[`Forja.Configuration.psm1`](../../src/Forja.Configuration/Forja.Configuration.psm1) rejects malformed JSON, duplicate or ambiguous keys, unsupported versions, missing and unknown fields, invalid types, invalid bounds, invalid regular expressions, duplicate check or environment identifiers, unsupported environment inheritance, and legacy command strings.

The JSON Schema defines the portable structural contract. Runtime checks add semantic rules that JSON Schema cannot express reliably, including case-insensitive duplicate-key rejection, regular-expression compilation, cross-category check-ID uniqueness, and environment-name uniqueness. Tests require representative valid and invalid documents to agree across the schema and runtime validator.

[`Forja.Identity.psm1`](../../src/Forja.Configuration/Forja.Identity.psm1) sorts object keys, serializes the validated semantic value as compressed JSON, and calculates SHA-256 over its UTF-8 bytes. The configuration digest includes every validated v2 value. Formatting, object-key order, source path, and file timestamps are deliberately excluded. A digest identifies content; it is not authentication, authorization, a signature, or protection from a malicious local process.

[`Forja.Plan.psm1`](../../src/Forja.Configuration/Forja.Plan.psm1) constructs a plan for one category. Its SHA-256 identity includes:

- the configuration digest and selected category;
- the absolute repository working directory;
- command IDs and configured executable-resolution policy;
- resolved executable paths and executable file digests;
- ordered argument arrays; and
- explicit environment names and values.

Changing any included value invalidates plan authorization. The current implementation does not identify indirect inputs opened by an executable, interpreter scripts named only in arguments, network state, child processes, or all operating-system behavior. Callers must not claim those dependencies are covered. FORJA-005 owns commit-bound validation evidence and dependency policy.

## Preview, authorization, and execution

`Get-ForjaExecutionPlanPreview` is read-only. It shows the exact resolved executable and digest, every ordered argument, the working directory, environment names with redacted values, and both configuration and plan digests. It does not execute configured commands.

Authorization is external to configuration. `New-ForjaPlanAuthorization` constructs a short-lived record supplied by a trusted caller or interface after a human decision. The record identifies the grantor assertion, exact configuration and plan digests, action, decision, grant and expiry times, and a single-use identifier. Constructing that record programmatically does not prove a human identity or decision; the calling interface is the trust boundary and remains responsible for authentication and accountable human authority.

The first implementation keeps no persistent approval database. It prevents reuse of an authorization identifier in the current PowerShell process, but it does not prevent cross-process replay by a malicious or defective caller. A future authorized interface must supply replay resistance appropriate to its deployment without putting approval inside configuration.

`Invoke-ForjaAuthorizedPlan` is the only exported native invocation boundary. It:

1. loads and validates the exact v2 configuration;
2. resolves the effective plan;
3. blocks missing or expired authorization and refuses denial, malformed authority, reuse, or subject mismatch;
4. reloads configuration and reconstructs the plan;
5. consumes the exact applicable authorization;
6. rechecks executable resolution, executable digest, working directory, and plan identity immediately before each process start; and
7. invokes the resolved executable through `ProcessStartInfo.ArgumentList`, with no shell and only the authorized environment.

Pre-execution policy conflicts, explicit denial, changed subjects, and authorization mismatch produce `REFUSED`. Missing authorization, an unavailable executable, or another missing prerequisite produces `BLOCKED`. Native nonzero exit is `FAILED` when it is the first command and `PARTIAL` after an earlier command completed. Results retain exact exit codes, stdout, and stderr. This component does not create FORJA-005 validation evidence or certify a candidate commit.

Checks and process start are not atomic. Rechecking narrows the interval but cannot prevent every executable-replacement race or defend against privileged or malicious local processes. FORJA is not a security sandbox.

## Test dependency and command

Pester `5.7.1` is pinned in [`tests/requirements.psd1`](../../tests/requirements.psd1). Install it into an ignored task-local directory and run the suite with PowerShell 7:

```powershell
Save-Module -Name Pester -RequiredVersion 5.7.1 -Path .test-dependencies -Repository PSGallery
Import-Module ./.test-dependencies/Pester/5.7.1/Pester.psd1 -Force
Invoke-Pester -Path ./tests -Output Detailed
```

The suite uses Pester `TestDrive` and harmless local PowerShell fixtures. It does not run FORJA against a development repository. Windows PowerShell 5.1, Linux, and macOS remain unverified.

## Remaining integration work

FORJA-004 owns Git-native ref, repository, worktree, canonical-path, and platform path identity. FORJA-005 must integrate the guarded boundary into validation, define required-check aggregation and commit-bound evidence, account for supported indirect dependencies, and prove that repository/configuration state remains unchanged across checks. Provider actions, merge verification, cleanup, cross-platform certification, authentication, persistent authorization, and release support remain out of scope.
