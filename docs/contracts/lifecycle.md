# Lifecycle contract

## Purpose

This contract defines the FORJA Solo task lifecycle without prescribing commands, storage, or provider APIs. The state dimensions and normative language are defined in the [contract index](README.md).

## Transition rules

For every operation, an implementation MUST:

1. identify the requested transition, action, and target;
2. observe the required identities and current dimension values;
3. evaluate prerequisites without changing state;
4. establish applicable authorization;
5. refuse or block before mutation when a required condition is absent, mismatched, stale, denied, or ambiguous;
6. perform only the bounded operation;
7. observe the actual result rather than infer it from intent or an intermediate response; and
8. record the outcome, resulting dimension values, and evidence implications.

The observation used at step 2 MUST be refreshed immediately before a mutation when concurrent change could alter its validity. If state changes between verification and execution, the operation MUST stop with `REFUSED`, `BLOCKED`, `PARTIAL`, or `UNKNOWN` as appropriate; it MUST NOT continue from the stale observation.

## Operation lifecycle

Each operation MUST preserve these conceptual phases, even if an implementation uses different internal names:

| Phase | Requirement |
| --- | --- |
| `REQUESTED` | Record the intended action, target, inputs, and expected postconditions without implying authority. |
| `PREFLIGHTED` | Observe identities and state, evaluate the transition and prerequisites, and produce no side effect. |
| `AUTHORIZED` | Establish that a valid grant covers the exact current action and target. Read-only operations with no authorization boundary MAY move directly from preflight to execution. |
| `EXECUTING` | Perform only the bounded effect. This is the first phase in which mutation may occur. |
| `VERIFYING` | Observe actual postconditions and reconcile local/provider results; an accepted request is not yet success. |
| `TERMINAL` | Record exactly one operation outcome: `SUCCEEDED_VERIFIED`, `REFUSED`, `BLOCKED`, `FAILED`, `PARTIAL`, or `UNKNOWN`. |

An operation MAY terminate as `REFUSED` or `BLOCKED` during preflight or authorization. Once execution begins, failures MUST be classified according to actual and possible side effects.

## Task transitions

The following table defines minimum transitions. “Owner” means the accountable human task owner. Each reference to evidence or authorization is subject to the [evidence](evidence.md) and [authorization](authorization.md) contracts.

| ID and operation | Prerequisites, identities, and authority | Successful outcome and required evidence | Refusal, stale state, and recovery |
| --- | --- | --- | --- |
| `L01 PROPOSE` | Input MUST include a stable task ID, owner, bounded objective, acceptance criteria, exclusions, dependencies, risks, approval boundaries, verification plan, and recovery expectations. | Task phase becomes `PROPOSED`; readiness is `NOT_ASSESSED`. Evidence records the task identity and scope revision. | Missing fields leave the task unready; no implementation authority is implied. The proposal MAY be corrected and reassessed. |
| `L02 ASSESS_READINESS` | The current task and scope revision MUST be identified. Architecture conflicts MUST be resolved or recorded as open decisions. | Readiness becomes `READY` only when every applicable Definition of Ready item is satisfied; otherwise it becomes `NOT_READY`. The assessment records each criterion and actual result. | A material scope, dependency, risk, trust-boundary, branch/worktree plan, or verification-plan change makes readiness `INVALIDATED`. Reassessment is required; prior readiness MUST NOT be reused silently. |
| `L03 START` | Task MUST be `PROPOSED` and `READY`. Repository, provider when relevant, task, approved scope, base commit/ref, branch ref, and registered worktree identities MUST match. The owner MUST authorize task start and bounded implementation. | Task phase becomes `ACTIVE`; candidate is `NONE` or `DRAFT`. Readiness remains the current independent assessment. Evidence binds the start observation and authorization to the exact identities. | Any mismatch, dirty/unknown reused context, stale base, or missing authority requires refusal. Recovery MUST re-observe and correct or obtain an explicitly approved task context; it MUST NOT retarget an unknown worktree. |
| `L04 IMPLEMENT` | Task MUST be `ACTIVE`; current repository, task, branch, and worktree identities MUST match the start context. Work MUST remain within approved scope. Harmless implementation steps MAY proceed under the bounded start authorization. | Bounded changes produce candidate state `DRAFT`; the task remains `ACTIVE`. Changed files and material decisions are recorded. | Scope expansion, unexpected data, identity change, or a new trust boundary blocks the affected work pending owner decision. An implementation error does not by itself cancel or abandon the task. |
| `L05 SELECT_CANDIDATE` | Task MUST be `ACTIVE`; an exact full candidate commit in the intended repository MUST be selected and the relevant configuration identity established. | Candidate becomes `SELECTED`. Evidence records repository, commit, configuration, worktree cleanliness policy result, and selection time. | A working-tree snapshot, branch name, short commit ID, or moving ref alone is insufficient. A changed selected commit makes dependent evidence stale and requires a new selection. |
| `L06 VALIDATE` | Candidate MUST be `SELECTED` or `STALE`; required check set and configuration MUST be identified and trusted as required. Validation authority MUST cover the checks, especially executable instructions. | Every check records `PASS`, `FAIL`, `NOT RUN`, or `NOT APPLICABLE`. Candidate becomes `VERIFIED` only when the verification policy is completely satisfied for the unchanged candidate and configuration. Task remains `ACTIVE`. | A failed or unavailable check does not fail the task, but blocks transitions requiring verification. Repository mutation during validation invalidates the run unless the check contract explicitly expected it and the final exact subject is re-established. Retry requires fresh state. |
| `L07 AUTHORIZE_PUBLICATION` | Candidate MUST be `VERIFIED`; publication target, repository-provider identity, branch/head, base, proposed PR content, and disclosure risks MUST be current. | A human publication authorization is recorded for the exact action and target. No lifecycle dimension changes solely because authorization exists. | Missing, denied, expired, revoked, or mismatched authorization blocks publication. Candidate or publication-target change requires reauthorization. Publication authorization MUST NOT be interpreted as merge authorization. |
| `L08 PUBLISH` | Valid publication authorization and fresh local/provider identities MUST exist. Local candidate and intended remote head MUST satisfy the publication policy. | Publication becomes `PUBLISHED`; the published PR identity, exact head/base, provider repository, actual provider response, and resulting state are recorded. Review becomes `PENDING` when review is requested. | Zero, ambiguous, stale, divergent, or mismatched preflight state requires refusal or blocking. A timeout after a provider request makes publication `UNKNOWN` until provider state is queried; blind retry is prohibited because it may duplicate effects. |
| `L09 REVIEW` | Published PR identity and exact candidate/head MUST be current. Reviewer independence requirements, when any, MUST be satisfied. | Review becomes `ACCEPTED` or `CHANGES_REQUESTED` for the exact subject. Review evidence records reviewer identity, subject, findings, and time. | AI review and automated checks MAY inform review but do not grant human authorization. A material candidate, configuration, PR base, or trust-sensitive content change makes review `STALE`. |
| `L10 REVISE_OR_RESELECT` | Task MUST be `ACTIVE`; requested changes MUST remain in scope or receive owner approval. | A new exact candidate becomes `SELECTED`; prior candidate verification, review, and candidate-bound merge authorization become `STALE`. Publication remains `PUBLISHED` only as a fact that the PR exists; its recorded head MUST be updated by observation. | The new candidate MUST pass applicable validation and review again. Prior PASS or acceptance MUST NOT be copied to the new commit without an explicit rule proving the evidence subject is unchanged. |
| `L11 AUTHORIZE_MERGE` | Candidate MUST be `VERIFIED`; review MUST be `ACCEPTED`; published PR, provider head/base, required checks, configuration, and risk acceptance MUST be current and mutually consistent. | Merge authorization becomes `GRANTED` for an exact provider repository, PR, head commit, base target, supported strategy, conditions, and time. | Denial becomes `DENIED`; revocation becomes `REVOKED`. Any material subject or condition change makes it `STALE`. Publication authorization or repository instructions cannot substitute for merge authorization. |
| `L12 INTEGRATE` | Merge authorization MUST be `GRANTED`; identities and provider state MUST be freshly re-observed immediately before execution. The strategy MUST be supported by policy. | After the provider reports a merge-like result, task phase becomes `INTEGRATION_PENDING` and integration becomes `UNVERIFIED`; evidence records the request and actual response. It MUST NOT yet become `INTEGRATED`. | Unsupported strategy is refused. A verified negative response with no effect is `FAILED` and leaves the task `ACTIVE`. Evidence of possible or actual effects makes the task `INTEGRATION_PENDING` with integration `UNKNOWN` and outcome `PARTIAL` or `UNKNOWN`. Recovery MUST query provider and repository state before any retry. |
| `L13 VERIFY_INTEGRATION` | The published PR, authorized head/base, provider outcome, and resulting base/ref identities MUST be observable using a strategy supported by FORJA-007. | Integration becomes `VERIFIED`, task phase becomes `INTEGRATED`, and evidence identifies the integrated result commit and verification strategy. | A provider “merged” label alone is insufficient. Unsupported or inconsistent history, stale refs, or unresolvable results leave integration `UNKNOWN` or `UNVERIFIED` and block closure. No cleanup is authorized. |
| `L14 CLOSE` | Task MUST be `INTEGRATED` with integration `VERIFIED`; acceptance criteria and required evidence MUST be complete; limitations and residual risks MUST be recorded. Cleanup MUST be `COMPLETE`, `DEFERRED`, or `NOT_APPLICABLE`. Owner closure approval MUST satisfy repository policy. | Task phase becomes `CLOSED`. Evidence records the final integrated result and the independent cleanup disposition. | Closure MUST NOT manufacture missing evidence or imply deletion. A required check that is `FAIL` or `NOT RUN` blocks closure unless policy explicitly permits documented human risk acceptance for that exact condition. |
| `L15 CANCEL` | Task MUST be `PROPOSED` or `ACTIVE`. The owner MUST identify the task and cancellation scope. Current side effects and preserved data MUST be inventoried. | Task phase becomes `CANCELLED`; reason, surviving resources, evidence, and cleanup disposition are recorded. | Cancellation does not undo effects or authorize cleanup. A task with possible integration effects MUST remain `INTEGRATION_PENDING` until reconciled rather than being normalized to cancellation. |
| `L16 ABANDON` | The owner MUST explicitly decide not to continue a non-closed task and record why recovery or completion is not planned. | Task phase becomes `ABANDONED`; known side effects, unknowns, retained resources, and obligations are recorded. | An automated timeout or failed operation MUST NOT silently abandon a task. Abandonment does not erase unknown integration obligations, and cleanup remains separate and separately authorized. |
| `L17 REOPEN` | Owner MUST identify a `CLOSED`, `CANCELLED`, or `ABANDONED` task and define renewed objective/scope. Existing repository and provider state MUST be freshly observed. | Task returns to `PROPOSED`; readiness becomes `INVALIDATED` or `NOT_ASSESSED`. Prior evidence remains historical and is not current by default. | Reopening MUST NOT reuse old authorization, review, or evidence unless each item is proven applicable to the new scope and exact subject. A new task ID SHOULD be used when the objective is materially different. |

## Resource cleanup operation

Cleanup is not a task-phase transition. It MAY occur after verified integration, cancellation, or abandonment only when repository policy permits it.

A cleanup operation MUST have all of the following: an exact repository and resource target; current worktree/branch/ref registration and commit observations; a cleanliness and unknown-data assessment; a recoverable plan where practical; and explicit human authorization for the destructive action and target. Unknown or untracked data MUST cause refusal unless an authorized preservation plan removes the risk without destroying it.

Successful cleanup changes only the cleanup dimension to `COMPLETE`. A decision to retain resources changes it to `DEFERRED`. Some completed effects with remaining resources produce `PARTIAL`. Ambiguous effects produce an operation outcome of `UNKNOWN`; the cleanup dimension MUST NOT be set to `COMPLETE` until verified.

## Validity constraints

- `READY` is required for `L03`. It MAY coexist with `ACTIVE` after start; a material prerequisite or scope change makes it `INVALIDATED` until reassessed.
- `VERIFIED` candidate status MUST identify exactly one candidate commit and one relevant configuration identity.
- `ACCEPTED` review and `GRANTED` merge authorization MUST identify the same candidate as the current verified candidate.
- Task phase `INTEGRATED` requires integration `VERIFIED`.
- Task phase `CLOSED` requires integration `VERIFIED` for a successfully delivered task, but cleanup MAY be `DEFERRED`.
- `CANCELLED` and `ABANDONED` MUST NOT be treated as successful integration.
- Operation outcomes are append-only facts about attempts; a later successful retry MUST NOT erase an earlier failure, partial effect, or unknown result.

Any requested transition not allowed by this contract MUST be refused before mutation and reported as an invalid transition with the observed dimensions and unmet rule.
