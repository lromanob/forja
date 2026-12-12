# Configuration concept

The current `forja.config.json` is a development sample, not a stable or supported schema. Do not use it to drive the experimental scripts.

The sample illustrates project label, task-ID convention, branch prefix, base branch, worktree parent, and validation-command categories. These fields are subject to change when FORJA-003 defines the configuration contract.

## Trust boundary

Configuration that can select commands, paths, refs, provider operations, or approval behavior is executable or authority-sensitive input. Review it as code at the exact commit before any future execution. Configuration must not contain secrets, private data, personal paths, or implicit permission to perform destructive work.

The definitive design must address:

- schema versioning, required fields, types, and unknown fields;
- ref, task ID, path, and platform validation;
- canonical path containment and collision behavior;
- command representation, shell selection, and execution provenance;
- trusted source, inheritance, and change-review policy;
- safe diagnostics that do not execute configured commands;
- redaction and evidence requirements.

No configuration value grants human authorization. The trust model and schema are owned by FORJA-003; evidence binding is owned by FORJA-005.
