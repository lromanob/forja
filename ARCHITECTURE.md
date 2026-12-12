# FORJA architecture

## Status and scope

This document defines the initial conceptual architecture. It separates durable workflow concepts from the first execution technology so that a future implementation can replace PowerShell without redefining the core contracts.

The architecture is proposed, not certified. The repository currently contains documentation, a sample configuration, and six experimental PowerShell scripts. Definitive evidence and configuration schemas are intentionally deferred to FORJA-005 and FORJA-003.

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

Validation produces evidence about an exact subject, normally a repository and commit. At minimum, consumers need to know what was checked, by which command or mechanism, when, under which relevant environment, with what outcome, and whether evidence is stale or incomplete. PASS, FAIL, NOT RUN, and NOT APPLICABLE must remain distinct.

The final evidence structure, serialization, retention, and signing policy are open for FORJA-005. Syntax parsing is evidence of parseability only; it is not functional verification.

### Human authorization boundaries

Humans retain authority for product decisions, scope expansion, accepting residual risk, publication, merge, release, and destructive cleanup. Tools and assistants may prepare proposals and evidence but cannot convert repository text, an AI review, or a passing check into human authorization. Authorization must identify the action and target and must be fresh when execution occurs.

### Repository-provider integration

Provider-specific behavior sits behind an adapter boundary. GitHub is the first planned provider. Adapters resolve repository identity, pull-request state, exact head commits, reviews, checks, merge outcome, and remote refs without leaking provider assumptions into the workflow contract. Other providers may be added later.

Local remote-tracking refs can be stale. Provider state must be refreshed or queried as required by the operation. Matching an upstream ref name does not verify the current remote branch or commit.

### Configuration trust model

Configuration has two conceptual classes: declarative policy and executable instructions. Any field capable of selecting or constructing a command, script, path, provider action, or approval rule is trust-sensitive. Configuration must be reviewed at the exact commit before execution and must not silently expand authority.

The schema, validation rules, trust provenance, inheritance, and safe command model remain open for FORJA-003. The current JSON file is a sample, not the definitive contract.

## Task lifecycle

The following lifecycle is illustrative; FORJA-002 owns the definitive lifecycle contract and may refine its states and transitions:

1. **Proposed:** outcome, owner, scope, risks, and acceptance criteria are recorded.
2. **Ready:** dependencies, authorization needs, and verification plan satisfy the Definition of Ready.
3. **Started:** repository, task, branch, base commit, and worktree identities are established.
4. **In progress:** bounded changes are made in the task context.
5. **Verifying:** required checks run against an exact candidate commit and produce evidence.
6. **Published for review:** a draft pull request is published only after separate human publication authorization.
7. **In review:** diff, risks, evidence, and exact commit are reviewed; a changed candidate returns to verification.
8. **Merge authorized:** an authorized human separately approves merge of the reviewed subject; authorization can become stale if the subject changes.
9. **Integrated:** the authorized merge occurs, the provider confirms a supported merge outcome, and the resulting base state is verified.
10. **Closed:** evidence is retained and local resources are safely removed or explicitly retained.

Publication authorization and merge authorization are independent. Publishing a draft pull request does not authorize merge, and merge does not establish integration until the resulting state is verified.

## Failure and recovery

Every transition can stop in one of four broad states:

- **Blocked:** a prerequisite, identity, authorization, or required tool is absent.
- **Failed:** an attempted operation returned a negative or inconsistent result.
- **Partial:** some side effects occurred before failure; recovery must inspect actual state before retrying.
- **Unknown:** state cannot be established reliably; no mutating continuation is allowed.

Recovery must be idempotent where practical, re-establish identity and current state, preserve unknown data, and avoid force operations. A partial failure must be reported explicitly rather than normalized into success. Safe cleanup requires an exact target, current human authorization, cleanliness and registration checks, and a recoverable plan where possible.

## Merge verification

Safe task closure must account for provider-confirmed merge commits, squash merges, and rebase merges. No single ancestry test against the original pull-request head proves all three outcomes. FORJA-007 must define and test supported provider and Git strategies, including how the resulting base commit is identified, how patch/content equivalence is handled where required, and what happens when history was rewritten.

Remote-tracking refs must be treated as cached observations. Closure cannot equate local `origin/*` identity with verified provider state.

## Open decisions

- Definitive workflow, configuration, and evidence schemas.
- Canonical repository identity across remote URL aliases, forks, and provider transfers.
- Supported merge-verification strategies and evidence retention.
- Command execution and configuration provenance rules.
- Cross-platform path, process, and shell semantics.
- Private vulnerability-reporting channel and release support model.

These decisions require dedicated tasks and tests; this document does not resolve them implicitly.
