[CmdletBinding()]
param([ValidateSet('Code', 'Docs')][string]$Mode = 'Code')

throw "BLOCKED: the legacy validation script is disabled because schemaVersion 1 command strings are untrusted. Use the FORJA configuration v2 preview, external authorization, and guarded execution APIs. Requested category: $Mode"
