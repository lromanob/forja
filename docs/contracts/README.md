# FORJA core workflow contracts

## Status and scope

This directory defines the normative, implementation-independent workflow contracts for FORJA Solo. It governs lifecycle transitions, identity, authorization, evidence, and failure handling. Governance documents define contributor policy and responsibility; the contracts define behavior that an implementation must preserve. If conceptual architecture text conflicts with these contracts, these contracts control workflow semantics. Human authority and repository policy continue to control whether an action may be performed.

These contracts do not certify the current scripts, define an operational procedure, or select a configuration schema, evidence serialization, provider adapter, filesystem canonicalization algorithm, or merge-verification strategy. Those decisions remain assigned to later roadmap tasks.

## Normative language

The key words **MUST**, **MUST NOT**, **SHOULD**, **SHOULD NOT**, and **MAY** are normative:

- **MUST** and **MUST NOT** express unconditional requirements for conformance.
- **SHOULD** and **SHOULD NOT** express requirements that may be departed from only when the reason and consequences are recorded.
- **MAY** expresses an allowed choice.

Text labelled as an example or implementation recommendation is non-normative. A statement that an operation is permitted does not grant authorization to perform it.

## Contract model

FORJA MUST represent related concerns as separate dimensions rather than as one monolithic state machine:

| Dimension | Required conceptual values | Purpose |
| --- | --- | --- |
| Task phase | `PROPOSED`, `ACTIVE`, `INTEGRATION_PENDING`, `INTEGRATED`, `CLOSED`, `CANCELLED`, `ABANDONED` | The durable progress of the task. |
| Readiness | `NOT_ASSESSED`, `NOT_READY`, `READY`, `INVALIDATED` | Whether the task currently meets its prerequisites. This assessment remains independent of whether work has started. |
| Candidate | `NONE`, `DRAFT`, `SELECTED`, `VERIFIED`, `STALE` | Whether an exact candidate commit exists and has current verification evidence. |
| Publication | `UNPUBLISHED`, `PUBLISHED`, `UNKNOWN` | Whether a provider review object exists for an exact head. |
| Review | `NOT_REQUESTED`, `PENDING`, `ACCEPTED`, `CHANGES_REQUESTED`, `STALE` | Human review status for an exact subject. |
| Merge authorization | `NOT_GRANTED`, `GRANTED`, `DENIED`, `STALE`, `REVOKED` | Authority to merge an exact reviewed subject. |
| Integration | `NOT_ATTEMPTED`, `UNVERIFIED`, `VERIFIED`, `UNKNOWN` | Whether the resulting base/provider state has been established. |
| Cleanup | `NOT_STARTED`, `DEFERRED`, `PARTIAL`, `COMPLETE`, `NOT_APPLICABLE` | Disposition of local task resources, independent of closure. |
| Operation outcome | `SUCCEEDED_VERIFIED`, `REFUSED`, `BLOCKED`, `FAILED`, `PARTIAL`, `UNKNOWN` | The result of one attempted operation, not the task's phase. |

An implementation MAY use different internal names or a more detailed representation, but it MUST preserve these distinctions and their invariants. In particular:

- readiness is an assessment, not proof that work started;
- a failed validation is an operation or check result, not a failed task phase;
- publication does not grant merge authorization;
- review and authorization apply to an exact candidate and become stale when that subject materially changes;
- a provider-reported merge is not verified integration until the resulting identities and state are established;
- task closure does not imply cleanup completion; and
- cancellation or abandonment does not authorize deletion.

## Global invariants

Every conforming implementation MUST enforce these invariants:

1. A mutating operation MUST have established current identities, satisfied prerequisites, and valid authorization for its action and target before its first side effect.
2. Observations MUST be associated with their source and time. Cached local state MUST NOT be presented as fresh provider state.
3. Authorization, review, and evidence MUST be bound to their subjects. A subject change MUST invalidate or make stale every dependent item unless its rules explicitly prove continued applicability.
4. Missing, denied, ambiguous, stale, partial, or unknown information MUST NOT be converted to success.
5. Publication, merge, release, risk acceptance, and destructive cleanup MUST remain independently authorized human actions.
6. Unknown or untracked data MUST be preserved. Destructive cleanup MUST NOT be the default recovery action.
7. Multi-step operations MUST expose partial and unknown outcomes and MUST NOT claim atomicity that their underlying systems do not provide.
8. A successful transition MUST record enough evidence to establish its inputs, exact subject, outcome, and resulting state.
9. Cancellation, abandonment, closure, or another administrative task-phase change MUST NOT erase unresolved possible effects, satisfy a missing reconciliation obligation, or grant destructive cleanup authority.

When more than one pre-execution condition applies, an established prohibition, confirmed identity mismatch, explicit human denial, invalid transition, or confirmed policy violation takes precedence and produces `REFUSED`. Otherwise, a missing or unavailable prerequisite, authorization, sufficiently fresh evidence, tool, or identity observation produces `BLOCKED`. After execution begins, actual or possible side effects control classification as `FAILED`, `PARTIAL`, or `UNKNOWN`; a prerequisite defect discovered later MUST NOT conceal those effects.

## Contract index

- [Lifecycle](lifecycle.md): dimensions, transitions, prerequisites, and resulting state.
- [Identity](identity.md): repository, task, ref, worktree, commit, pull-request, and integrated-result identity.
- [Authorization](authorization.md): human authority, action/target scope, validity, denial, revocation, and reauthorization.
- [Evidence](evidence.md): evidence content, outcomes, completeness, freshness, and invalidation.
- [Failure and recovery](failure-and-recovery.md): outcome taxonomy, retry, partial effects, concurrency, and preservation.
- [Conformance scenarios](scenarios.md): concrete cases intended to become later automated tests.

Conformance requires satisfying all applicable documents. Passing the scenarios alone is not certification; implementation conformance requires tests at the layers defined by the testing strategy.

## Deferred design decisions

The following are deliberately not fixed here:

- configuration schema, trust provenance, inheritance, and command representation (FORJA-003);
- provider and filesystem canonicalization and identity implementation (FORJA-004);
- evidence schema, serialization, storage, retention, and signing (FORJA-005);
- provider publication mechanics (FORJA-006);
- supported merge verification and cleanup mechanics (FORJA-007); and
- diagnostic representation (FORJA-008).
