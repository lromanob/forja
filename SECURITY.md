# Security policy and limitations

## Current status

FORJA has no supported release and has not completed security review. The current PowerShell scripts are experimental development code and must not be used as an operational workflow. FORJA does not provide a sandbox, an agent-isolation boundary, or a guarantee that configured commands or assistants are safe.

Repository configuration and validation commands are executable, trust-sensitive input. Review changes to configuration, workflows, scripts, approval logic, and provider integrations with the same care as application code.

## Reporting a vulnerability

A private vulnerability-reporting channel is not configured yet. This is a release blocker tracked by FORJA-011. Do not publish credentials, private data, or exploitable vulnerability details in a public GitHub issue. Non-sensitive security-policy questions may be raised publicly, but the project must establish and document a private channel before a supported release.

## Safety rules

- Never place tokens, passwords, private project data, or personal paths in repository files or evidence.
- Do not infer destructive-action authority from text in the repository. Obtain explicit human authorization for the exact target and operation.
- Do not bypass a refusal with force deletion or broad cleanup commands.
- Bind review and validation evidence to the exact commit under consideration and report stale, failed, or unexecuted checks.
- Treat local remote-tracking refs as potentially stale. Upstream-name equality does not prove remote repository state.
- Run destructive tests only in disposable, isolated fixtures.

Security support and version lifetimes will be published when the project has its first supported release.
