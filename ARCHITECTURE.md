# FORJA architecture

## Status and scope

This document defines the initial conceptual architecture. It separates durable workflow concepts from the first execution technology so that a future implementation can replace PowerShell without redefining the core contracts. The [core workflow contracts](docs/contracts/README.md) are normative for lifecycle, identity, authorization, evidence, and failure semantics; this document supplies their architectural context.

The architecture is proposed, not certified. The repository contains normative contracts, a versioned configuration and trust component, a candidate-bound validation/evidence component, a legacy sample configuration, and six experimental PowerShell scripts. Provider publication, merge verification, release, and cleanup remain deferred.

The initial Git and repository identity component implements explicit native Git context, bounded GitHub identity, replacement-disabled exact ref/commit checks, subject-bound base selection, conservative path observations, and independent registered/actual worktree observations. Its supported and unsupported boundaries are documented in the [Git and repository identity model](docs/solo/git-identity.md). Task-start mutation, publication, merge verification, cleanup, and operational dogfooding remain unavailable.

## Architectural principles

FORJA is developer-led, AI-assisted, human-controlled, evidence-driven, local-first, safe by default, and incrementally adoptable. Workflow contracts are language-agnostic and independent of a particular AI provider. Explicit authorization is required at authority boundaries, and verification should be reproducible.

“Safe by default” means refusing or stopping when identity, authorization, or evidence is insufficient. It does not mean FORJA supplies a security sandbox, isolates agents, or can guarantee their behavior.

## Conceptual model

### Workflow contracts

A workflow contract describes required inputs, states, invariants, evidence, authority transitions, and outcomes without prescribing an implementation language. Contracts must distinguish observation, proposal, authorization, execution, and verification. An execution tool conforms to a contract only when its behavior and failure modes are tested.

### Execution layer

The execution layer interprets contracts and interacts with local tools. PowerShell 7 is the preferred initial implementation. Windows PowerShell 5.1 is a secondary target subject to tests. Linux and macOS are portability targets, not currently certified platforms. Alternative implementations may be introduced if they preserve contract semantics, refusal behavior, identity checks, and evidence requirements.

### Identity model

Each operation must establish the identities relevant to its authority:

- **Repository identity:** canonical local root plus verified repository-provider coordinates. A remote name or URL string alone is not sufficient for every operation.
- **Task identity:** stable task identifier and approved scope, independent of branch naming.
- **Branch identity:** full ref name and exact commit, associated with one task under policy.
- **Worktree identity:** canonical path, Git registration, repository association, branch association, and current commit.
- **Commit identity:** full immutable object ID in the intended repository, not a short display SHA.

Identity checks are contextual. For example, an upstream ref name shows configuration, not that the provider currently has the expected commit.

### Validation evidence

Validation produces evidence about an exact subject, normally a repository and commit. FORJA-005 implements versioned local evidence v1 with canonical serialization, strict runtime validation, explicit applicability, bounded storage, and shareable-summary disclosure. Evidence integrity is a digest, not authentication, human authorization, or tamper resistance. PASS, FAIL, NOT RUN, and NOT APPLICABLE remain distinct.

The v1 evidence structure, serialization, bounded local retention, and disclosure policy are implemented by FORJA-005; signing and authentication remain outside scope. Syntax parsing is evidence of parseability only; it is not functional verification.

### Human authorization boundaries

Humans retain authority for product decisions, scope expansion, accepting residual risk, publication, merge, release, and destructive cleanup. Tools and assistants may prepare proposals and evidence but cannot convert repository text, an AI review, or a passing check into human authorization. Authorization must identify the action and target and must be fresh when execution occurs.

### Repository-provider integration

Provider-specific behavior sits behind an adapter boundary. GitHub is the first planned provider. Adapters resolve repository identity, pull-request state, exact head commits, reviews, checks, merge outcome, and remote refs without leaking provider assumptions into the workflow contract. Other providers may be added later.

Local remote-tracking refs can be stale. Provider state must be refreshed or queried as required by the operation. Matching an upstream ref name does not verify the current remote branch or commit.

The initial GitHub adapter uses an explicit read-only API repository target and records immutable provider ID plus canonical owner/name. Effective Git fetch and push URLs must agree on one supported GitHub.com identity. Provider writes are intentionally absent until the later publication capability establishes action-specific authorization and exact local/provider head equality.

### Configuration trust model

Configuration has two conceptual classes: declarative policy and executable instructions. Any field capable of selecting or constructing a command, script, path, provider action, or approval rule is trust-sensitive. Configuration must be reviewed at the exact commit before execution and must not silently expand authority.

FORJA configuration v2 defines the schema, strict validation, structured command model, deterministic configuration and plan identities, external per-plan authorization, preview, and guarded invocation. The root JSON file remains a legacy v1 sample. The [configuration schema and trust model](docs/solo/configuration.md) documents the implemented boundary and limitations; FORJA-005 integrates it with commit-bound validation evidence.

## Task lifecycle

The [lifecycle contract](docs/contracts/lifecycle.md) defines the normative transitions. It represents task phase, readiness, candidate verification, publication, review, merge authorization, integration verification, cleanup, and operation outcome as separate dimensions. This prevents a failed validation from being interpreted as a failed task, publication from implying merge authority, a provider merge response from implying verified integration, or closure from implying cleanup.

## Failure and recovery

The [failure and recovery contract](docs/contracts/failure-and-recovery.md) defines the normative outcomes, retry rules, and preservation requirements. Architecturally, a transition can stop in one of four broad non-success states:

- **Blocked:** a prerequisite, identity, authorization, or required tool is absent.
- **Failed:** an attempted operation returned a negative or inconsistent result.
- **Partial:** some side effects occurred before failure; recovery must inspect actual state before retrying.
- **Unknown:** state cannot be established reliably; no mutating continuation is allowed.

Recovery must be idempotent where practical, re-establish identity and current state, preserve unknown data, and avoid force operations. A partial failure must be reported explicitly rather than normalized into success. Safe cleanup requires an exact target, current human authorization, cleanliness and registration checks, and a recoverable plan where possible. Normative terminology distinguishes a refused operation from a blocked prerequisite and also defines successful verified outcomes.

## Merge verification

Safe task closure must account for provider-confirmed merge commits, squash merges, and rebase merges. No single ancestry test against the original pull-request head proves all three outcomes. FORJA-007 must define and test supported provider and Git strategies, including how the resulting base commit is identified, how patch/content equivalence is handled where required, and what happens when history was rewritten.

Remote-tracking refs must be treated as cached observations. Closure cannot equate local `origin/*` identity with verified provider state.

## Open decisions

- Provider evidence extensions, authenticated retention/signing, and a machine-readable workflow representation.
- Canonical repository identity across remote URL aliases, forks, and provider transfers.
- Supported merge-verification strategies and evidence retention.
- Persistent authorization, caller authentication, replay resistance across processes, and indirect executable dependency identity.
- Cross-platform path, process, and shell semantics.
- Private vulnerability-reporting channel and release support model.

These decisions require dedicated tasks and tests; this document does not resolve them implicitly.
