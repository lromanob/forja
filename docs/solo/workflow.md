# FORJA Solo workflow concept

FORJA Solo is the planned first workflow implementation. One developer orchestrates the task; AI assistants may help analyze, implement, or review, but they do not own product decisions, approve risk, merge, release, or authorize deletion.

> **Not operational:** the current PowerShell scripts are experimental development artifacts. Do not execute them. This page describes the proposed lifecycle, not a quickstart or supported procedure.

## Proposed lifecycle

**PLAN → START → BUILD → VERIFY → REVIEW → AUTHORIZE → INTEGRATE → CLOSE**

- **PLAN:** define task identity, owner, bounded outcome, acceptance criteria, risk, verification, and exclusions.
- **START:** establish repository, base commit, branch, and worktree identities from sufficiently fresh state.
- **BUILD:** change only the approved task scope in its isolated context.
- **VERIFY:** run applicable checks against an exact candidate commit and retain real results.
- **REVIEW:** inspect diff, identities, risk, evidence, and limitations; AI review remains advisory.
- **AUTHORIZE:** an accountable human approves the specific next action and current candidate.
- **INTEGRATE:** use a supported publication and merge strategy, then verify the resulting provider and base state.
- **CLOSE:** retain evidence and clean only exact, known local resources under separate human authorization.

Failure, partial completion, stale evidence, and unknown state are first-class outcomes. The workflow must stop rather than guess. The [core workflow contracts](../contracts/README.md) define normative lifecycle, identity, authorization, evidence, and recovery semantics. The [development workflow](../governance/development-workflow.md) governs delivery, and the [architecture](../../ARCHITECTURE.md) explains the conceptual structure.

## Capability gate

FORJA Solo becomes eligible for dogfooding only after its configuration trust, identity, validation evidence, draft publication, supported merge verification, safe closure, and recovery paths have automated tests and human approval. A version or target date alone is insufficient.
