# Sample project scenario

This directory is documentation only. It is not a sample application, an installation test, or an operational walkthrough.

A future supported FORJA Solo onboarding flow should demonstrate this scenario in a disposable repository fixture:

1. A human creates a task with a bounded outcome and real verification requirements.
2. Read-only diagnostics establish tools, configuration, authentication, and repository identity.
3. The workflow previews a task branch and isolated worktree from a verified base commit.
4. The human authorizes creation, and implementation remains within that task context.
5. Project-specific checks produce evidence bound to the exact candidate commit.
6. The human reviews the diff and evidence and separately authorizes draft publication.
7. After human-authorized integration through a supported merge strategy, the workflow verifies the resulting provider and base state.
8. The human separately authorizes conservative cleanup of the exact local task resources.

This scenario must become an automated end-to-end fixture before it is converted into user instructions. The current PowerShell scripts must not be executed for this example.
