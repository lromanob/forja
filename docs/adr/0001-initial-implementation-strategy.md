# ADR 0001: Initial implementation strategy

- **Status:** Accepted for the development baseline
- **Date:** 2026-12-12

## Context

FORJA needs a practical first execution layer without coupling its workflow contracts to one shell, operating system, AI provider, or repository provider. The repository currently contains six PowerShell scripts, but they have not been functionally certified and contain audit findings assigned to future tasks.

## Decision

FORJA will define language-agnostic workflow contracts and place execution technologies behind those contracts.

PowerShell 7 is the preferred initial implementation because it matches the existing development artifacts and supports structured cross-platform scripting. Windows PowerShell 5.1 is a secondary compatibility target only if dedicated tests pass. Linux and macOS are portability targets, not presently certified platforms.

GitHub is the first planned repository-provider integration. Provider-specific repository, pull-request, review, check, and merge behavior will be isolated behind an adapter boundary so that other providers can be added later.

The current scripts will remain unchanged during the foundation task to preserve traceability. They are experimental code, not a reference certification. Configuration and evidence formats will receive separate contracts in FORJA-003 and FORJA-005 rather than being frozen in this decision.

Human authorization remains mandatory at publication, merge, release, and destructive-cleanup boundaries. No execution layer may claim sandboxing, agent isolation, or absolute safety unless a future, independently reviewed design actually supplies and tests those properties.

## Consequences

- Contract work must precede certification of the scripts.
- PowerShell-specific details cannot become implicit requirements of the core lifecycle.
- Compatibility and platform support claims require maintained test evidence.
- Provider integrations need explicit identity and freshness checks.
- The bootstrap repository uses conventional Git under human supervision until capability gates pass.

## Alternatives considered

- **Treat current scripts as the specification:** rejected because unverified implementation behavior would freeze defects into the contract.
- **Require Windows PowerShell 5.1 first:** deferred because compatibility has not been tested and would constrain the initial implementation.
- **Build a provider-neutral integration before GitHub:** deferred; a first adapter is needed to validate the boundary, and GitHub is the initial target.
- **Start with an autonomous agent runtime:** rejected for the initial scope; FORJA Agents remains future design work.

## Open follow-up decisions

Configuration trust and command execution, evidence schemas, canonical repository identity, supported merge-verification strategies, and cross-platform process semantics require dedicated ADRs or task decisions after testing.
